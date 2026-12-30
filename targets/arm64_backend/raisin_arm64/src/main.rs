// SPDX-License-Identifier: LicenseRef-MITNC-1.0
//! Standalone Zero-Crate `raisin-arm64` CLI (`ARM-001` / `ARM-002` / `ARM-003`):
//! - Linux `aarch64` freestanding static ELF64 (`p_align = 64 KiB`, `AT_HWCAP`+`AT_PAGESZ` `_start`)
//! - Linux `aarch64` PIE `ET_REL` `.o` (`EM_AARCH64 = 183`)
//! - Apple Silicon `aarch64-apple-darwin` Mach-O 64-bit `MH_OBJECT` `.o` FFI emission
//! - Arch-neutral C99 `--emit header` (shared from `raisin_core::codegen_common`)
//! - MikroTik RouterOS `FROM scratch` 128 MB flash tar packager (`<= 512 KiB`)

mod asm_arm64;
mod elf64_arm64;
mod lower_arm64;
mod macho_arm64;
mod mikrotik_pkg;
mod neon_crypto;
mod regalloc_arm64;

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process;

use raisin_core::codegen_common::{emit_c_header, ArmCpuFeatures};
use raisin_core::{compile_file_to_mir_with_stdlib, render_diagnostics};
use raisin_prove_opt::{optimize_module, optimize_module_with_config, prove_module, OptLevel, PassConfig};
use elf64_arm64::{emit_arm64_elf64_exec, emit_arm64_elf64_obj};
use lower_arm64::compile_module_arm64;
use macho_arm64::emit_arm64_macho_obj;
use mikrotik_pkg::build_mikrotik_arm64_tar;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum EmitKind {
    Exec,
    Obj,
    MachoObj,
    Header,
}

fn usage() -> ! {
    eprintln!(
        "raisin-arm64 — Native Ring-0 AArch64 Compiler & MikroTik Packager\n\
         Usage:\n\
           raisin-arm64 build <input.rsn> [--stdlib <dir>] [--cpu baseline|dispatch|crypto|apple-silicon]\n\
                              [--emit exec|obj|macho-obj|header] [--symbols] [--debug-info] [-o <out>]\n\
           raisin-arm64 mikrotik-pkg --pi <elf> --attach <elf> [--catalog <roslab>] -o <out.tar>"
    );
    process::exit(2);
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        usage();
    }
    match args[0].as_str() {
        "build" => cmd_build(&args[1..]),
        "mikrotik-pkg" => cmd_mikrotik_pkg(&args[1..]),
        _ => usage(),
    }
}

fn cmd_build(args: &[String]) {
    if args.is_empty() {
        usage();
    }
    let mut input: Option<PathBuf> = None;
    let mut stdlib: Option<PathBuf> = None;
    let mut out_path: Option<PathBuf> = None;
    let mut cpu = ArmCpuFeatures::dispatch();
    let mut emit = EmitKind::Exec;
    let mut with_symbols = false;
    let mut with_debug_info = false;
    let mut opt_size = false;

    let mut i = 0usize;
    while i < args.len() {
        match args[i].as_str() {
            "--opt-size" | "-Os" => opt_size = true,
            "--stdlib" => {
                i += 1;
                stdlib = Some(PathBuf::from(args.get(i).unwrap_or_else(|| usage())));
            }
            "--cpu" => {
                i += 1;
                let s = args.get(i).unwrap_or_else(|| usage());
                cpu = ArmCpuFeatures::from_cpu_flag(s).unwrap_or_else(|e| {
                    eprintln!("error: {}", e);
                    process::exit(1);
                });
            }
            "--emit" => {
                i += 1;
                let s = args.get(i).unwrap_or_else(|| usage());
                emit = match s.as_str() {
                    "exec" => EmitKind::Exec,
                    "obj" => EmitKind::Obj,
                    "macho-obj" => EmitKind::MachoObj,
                    "header" => EmitKind::Header,
                    _ => {
                        eprintln!("error: unknown --emit `{}`", s);
                        process::exit(1);
                    }
                };
            }
            "--symbols" => with_symbols = true,
            "--debug-info" | "-g" => {
                with_debug_info = true;
                with_symbols = true;
            }
            "-o" => {
                i += 1;
                out_path = Some(PathBuf::from(args.get(i).unwrap_or_else(|| usage())));
            }
            tok if tok.starts_with('-') => {
                eprintln!("error: unknown flag `{}`", tok);
                process::exit(1);
            }
            tok => {
                if input.is_none() {
                    input = Some(PathBuf::from(tok));
                } else {
                    eprintln!("error: unexpected positional arg `{}`", tok);
                    process::exit(1);
                }
            }
        }
        i += 1;
    }

    let in_path = input.unwrap_or_else(|| usage());
    let (mut mir, smap) = compile_file_to_mir_with_stdlib(&in_path, stdlib.as_deref()).unwrap_or_else(|(errs, sm)| {
        eprintln!("{}", render_diagnostics(&errs, &sm));
        process::exit(1);
    });
    let ps = prove_module(&mut mir).unwrap_or_else(|errs| {
        eprintln!("{}", render_diagnostics(&errs, &smap));
        process::exit(1);
    });
    if ps.unproven_ops > 0 {
        eprintln!("error: {} unproven safety obligations", ps.unproven_ops);
        process::exit(1);
    }
    if opt_size {
        optimize_module_with_config(
            &mut mir,
            PassConfig { inline: false, ..PassConfig::for_level(OptLevel::O2) },
        );
    } else {
        optimize_module(&mut mir, OptLevel::O2);
    }

    if emit == EmitKind::Header {
        let hdr = emit_c_header(&mir).unwrap_or_else(|e| {
            eprintln!("error: {}", e);
            process::exit(1);
        });
        let out = out_path.unwrap_or_else(|| in_path.with_extension("h"));
        fs::write(&out, hdr).unwrap_or_else(|e| {
            eprintln!("error writing {}: {}", out.display(), e);
            process::exit(1);
        });
        return;
    }

    let mut compiled = compile_module_arm64(&mir, cpu, OptLevel::O2).unwrap_or_else(|e| {
        eprintln!("error: {}", e);
        process::exit(1);
    });
    compiled.source_files = smap.files.iter().map(|sf| sf.path.clone()).collect();

    let bytes = match emit {
        EmitKind::Exec => emit_arm64_elf64_exec(&compiled, with_symbols, with_debug_info),
        EmitKind::Obj => emit_arm64_elf64_obj(&compiled, with_debug_info),
        EmitKind::MachoObj => emit_arm64_macho_obj(&compiled),
        EmitKind::Header => unreachable!(),
    }
    .unwrap_or_else(|e| {
        eprintln!("error: {}", e);
        process::exit(1);
    });

    let out = out_path.unwrap_or_else(|| match emit {
        EmitKind::Exec => in_path.with_extension("arm64"),
        EmitKind::Obj | EmitKind::MachoObj => in_path.with_extension("o"),
        EmitKind::Header => unreachable!(),
    });
    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() {
            let _ = fs::create_dir_all(parent);
        }
    }
    fs::write(&out, &bytes).unwrap_or_else(|e| {
        eprintln!("error writing {}: {}", out.display(), e);
        process::exit(1);
    });
}

fn cmd_mikrotik_pkg(args: &[String]) {
    let mut pi_path: Option<PathBuf> = None;
    let mut attach_path: Option<PathBuf> = None;
    let mut cat_path: Option<PathBuf> = None;
    let mut out_path: Option<PathBuf> = None;
    let mut i = 0usize;
    while i < args.len() {
        match args[i].as_str() {
            "--pi" => { i += 1; pi_path = Some(PathBuf::from(args.get(i).unwrap_or_else(|| usage()))); }
            "--attach" => { i += 1; attach_path = Some(PathBuf::from(args.get(i).unwrap_or_else(|| usage()))); }
            "--catalog" => { i += 1; cat_path = Some(PathBuf::from(args.get(i).unwrap_or_else(|| usage()))); }
            "-o" => { i += 1; out_path = Some(PathBuf::from(args.get(i).unwrap_or_else(|| usage()))); }
            _ => usage(),
        }
        i += 1;
    }
    let pi_bytes = fs::read(pi_path.unwrap_or_else(|| usage())).expect("read --pi");
    let att_bytes = fs::read(attach_path.unwrap_or_else(|| usage())).expect("read --attach");
    let cat_bytes = cat_path.map(|p| fs::read(p).expect("read --catalog"));
    let tar = build_mikrotik_arm64_tar(&pi_bytes, &att_bytes, cat_bytes.as_deref()).unwrap_or_else(|e| {
        eprintln!("error: {}", e);
        process::exit(1);
    });
    let out = out_path.unwrap_or_else(|| Path::new("raisin-pi-mikrotik-arm64.tar").to_path_buf());
    fs::write(&out, &tar).expect("write tar");
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::Command;
    use raisin_core::compile_to_mir;

    fn disasm_obj(bytes: &[u8], tag: &str) -> String {
        let mut p = std::env::temp_dir();
        p.push(format!("raisin_arm64_oracle_{}_{}.o", std::process::id(), tag));
        fs::write(&p, bytes).unwrap();
        let tool = if Command::new("llvm-objdump").arg("--version").output().is_ok() {
            "llvm-objdump"
        } else {
            "objdump"
        };
        let out = Command::new(tool).args(["-d", "--no-show-raw-insn"]).arg(&p).output().unwrap();
        let _ = fs::remove_file(&p);
        assert!(out.status.success(), "disasm failed: {}", String::from_utf8_lossy(&out.stderr));
        let txt = String::from_utf8_lossy(&out.stdout).to_string();
        assert!(!txt.contains("<unknown>") && !txt.contains(".word"), "bad A64 encoding:\n{}", txt);
        txt
    }

    fn has_reg_x18(disasm: &str) -> bool {
        disasm
            .split(|c: char| !c.is_ascii_alphanumeric())
            .any(|tok| tok == "x18" || tok == "w18")
    }

    #[test]
    fn arm64_baseline_no_lse_no_x18_and_64k_palign() {
        let src = r#"
module m_arm64_base;
@verify(checked)
fn main() -> u64 effect(io) {
    arena a(4096u64) {
        let mut ctr: MutSlice<u64> = a.alloc_slice::<u64>(4u64);
        let mut buf: MutSlice<u8> = a.alloc_slice::<u8>(64u64);
        atomic::store_u64(ctr, 0u64, 10u64);
        let old: u64 = atomic::fetch_add_u64(ctr, 0u64, 5u64);
        let prev: u64 = atomic::cas_u64(ctr, 0u64, 15u64, 42u64);
        let c: u32 = crc::crc32c_slice(0u32, buf, 0u64, 64u64);
        let m: u64 = simd::eq_mask_u8(buf, 0u64, 0u8);
        a.freeze();
        return old +% prev +% (c as u64) +% m;
    }
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O2);

        // 1. Baseline ARMv8.0-A: ZERO LSE (`ldaddal`/`casal`), ZERO `x18`, ZERO `SYS_mseal` (462), `p_align == 65536`!
        let cm_base = compile_module_arm64(&mir, ArmCpuFeatures::baseline_v80(), OptLevel::O2).unwrap();
        let obj_base = emit_arm64_elf64_obj(&cm_base, true).unwrap();
        let dis_base = disasm_obj(&obj_base, "base").to_ascii_lowercase();
        assert!(dis_base.contains("ldaxr") && dis_base.contains("stlxr"), "baseline missing LL/SC:\n{}", dis_base);
        assert!(!dis_base.contains("ldaddal") && !dis_base.contains("casal"), "baseline leaked ARMv8.1 LSE:\n{}", dis_base);
        assert!(!has_reg_x18(&dis_base), "leaked Darwin x18:\n{}", dis_base);
        assert!(!dis_base.contains("crc32c"), "baseline leaked HW crc32c:\n{}", dis_base);

        let exec_base = emit_arm64_elf64_exec(&cm_base, true, false).unwrap();
        assert_eq!(&exec_base[0..4], b"\x7fELF");
        assert_eq!(u16::from_le_bytes([exec_base[18], exec_base[19]]), 183); // EM_AARCH64
        // Verify PT_LOAD #0 p_align == 65536 (at offset 64 + 48)
        let p_align = u64::from_le_bytes(exec_base[64 + 48..64 + 56].try_into().unwrap());
        assert_eq!(p_align, 65536, "arm64 ELF p_align must be 64 KiB");

        // 2. Dispatch mode: emits BOTH HW (`ldaddal`, `casal`, `crc32cx`) AND LL/SC (`ldaxr`, `stlxr`), ZERO `x18`!
        let cm_dp = compile_module_arm64(&mir, ArmCpuFeatures::dispatch(), OptLevel::O2).unwrap();
        let dis_dp = disasm_obj(&emit_arm64_elf64_obj(&cm_dp, false).unwrap(), "dispatch").to_ascii_lowercase();
        for tok in ["ldaxr", "stlxr", "ldaddal", "casal", "crc32cx", "cmeq"] {
            assert!(dis_dp.contains(tok), "dispatch missing `{}`:\n{}", tok, dis_dp);
        }
        assert!(!has_reg_x18(&dis_dp), "dispatch leaked x18!");
    }

    #[test]
    fn arm64_macho_obj_decodes_clean_with_zero_svc_and_zero_x18() {
        let src = r#"
module m_macho_pure;
@export("arm64_crc_test")
@verify(checked)
fn arm64_crc_test(buf: Slice<u8>, off: u64, len: u64) -> u32 effect(pure) {
    if off > buf.len || len > buf.len - off { return 0u32; }
    return crc::crc32c_slice(0xFFFFFFFFu32, buf, off, len) ^ 0xFFFFFFFFu32;
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O2);
        let cm = compile_module_arm64(&mir, ArmCpuFeatures::apple_silicon(), OptLevel::O2).unwrap();
        let macho = emit_arm64_macho_obj(&cm).unwrap();
        assert_eq!(u32::from_le_bytes(macho[0..4].try_into().unwrap()), 0xFEED_FACF);
        // Must NOT set MH_SUBSECTIONS_VIA_SYMBOLS (0x2000) while intra-section bl calls are pre-resolved.
        assert_eq!(u32::from_le_bytes(macho[24..28].try_into().unwrap()), 0);
        let dis = disasm_obj(&macho, "macho_crc").to_ascii_lowercase();
        assert!(dis.contains("crc32cx"), "apple silicon macho missing crc32cx:\n{}", dis);
        assert!(!dis.contains("svc"), "macho FFI must have 0 Linux svc:\n{}", dis);
        assert!(!has_reg_x18(&dis), "macho leaked x18:\n{}", dis);
    }
}
