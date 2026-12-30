// SPDX-License-Identifier: LicenseRef-MITNC-1.0
//! Exhaustive Decoded Disassembly Oracle (`objdump -d -M intel`), ELF64 `ET_REL` Relocation
//! Verification (`R_X86_64_PLT32`, addend `-4`, `SHN_UNDEF`), and Fail-Closed CLI Audit (`X86-001`).

#[cfg(test)]
mod oracle_tests {
    use std::fs;
    use std::path::PathBuf;
    use std::process::Command;

    use crate::asm_x86::{Cond, CpuTarget, Reg, X86Asm};
    use crate::elf64::{emit_elf64_exec, emit_elf64_obj};
    use crate::lower_x86::{compile_module_x86, CompiledFnInfo, CompiledModule};
    use crate::{parse_build_args, parse_check_args, parse_prove_args};
    use raisin_core::compile_to_mir;
    use raisin_prove_opt::{optimize_module, prove_module, OptLevel};

    const ALL_GPRS: [Reg; 16] = [
        Reg::Rax, Reg::Rcx, Reg::Rdx, Reg::Rbx,
        Reg::Rsp, Reg::Rbp, Reg::Rsi, Reg::Rdi,
        Reg::R8, Reg::R9, Reg::R10, Reg::R11,
        Reg::R12, Reg::R13, Reg::R14, Reg::R15,
    ];

    fn gpr_name64(r: Reg) -> &'static str {
        match r {
            Reg::Rax => "rax", Reg::Rcx => "rcx", Reg::Rdx => "rdx", Reg::Rbx => "rbx",
            Reg::Rsp => "rsp", Reg::Rbp => "rbp", Reg::Rsi => "rsi", Reg::Rdi => "rdi",
            Reg::R8 => "r8", Reg::R9 => "r9", Reg::R10 => "r10", Reg::R11 => "r11",
            Reg::R12 => "r12", Reg::R13 => "r13", Reg::R14 => "r14", Reg::R15 => "r15",
        }
    }

    fn find_objdump() -> String {
        for cand in ["objdump", "llvm-objdump"] {
            if let Ok(out) = Command::new(cand).arg("--version").output() {
                if out.status.success() {
                    return cand.to_string();
                }
            }
        }
        panic!("system disassembler (objdump / llvm-objdump) is required for X86-001 oracle");
    }

    fn temp_path(tag: &str, ext: &str) -> PathBuf {
        let mut p = std::env::temp_dir();
        let pid = std::process::id();
        p.push(format!("raisin_x86_oracle_{}_{}.{}", pid, tag, ext));
        p
    }

    /// Disassemble an ELF64 `ET_REL` object via `objdump -d -M intel` and return every decoded
    /// instruction text (stripped of address & hex bytes), failing immediately on any `(bad)`,
    /// `<unknown>`, or `.byte` decode artifact.
    fn disassemble_and_check_clean(obj_bytes: &[u8], tag: &str) -> Vec<String> {
        let objdump = find_objdump();
        let path = temp_path(tag, "o");
        fs::write(&path, obj_bytes).expect("write temp .o");
        let out = Command::new(&objdump)
            .args(["-d", "-M", "intel", "--no-show-raw-insn"])
            .arg(&path)
            .output()
            .expect("invoke objdump");
        let _ = fs::remove_file(&path);
        assert!(
            out.status.success(),
            "objdump failed: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        let stdout = String::from_utf8_lossy(&out.stdout);
        let mut insns = Vec::new();
        for line in stdout.lines() {
            // With `--no-show-raw-insn`, both Apple llvm-objdump and GNU objdump emit strictly
            // one line per decoded instruction: "<hex_addr>:\t<mnemonic> <operands>"
            let trimmed = line.trim_start();
            let Some((addr_part, rest)) = trimmed.split_once(':') else { continue };
            if addr_part.is_empty() || !addr_part.chars().all(|c| c.is_ascii_hexdigit()) {
                continue;
            }
            let insn = rest.trim().to_ascii_lowercase();
            if insn.is_empty() {
                continue;
            }
            assert!(
                !insn.contains("(bad)")
                    && !insn.contains("<unknown>")
                    && !insn.starts_with(".byte")
                    && !insn.starts_with("db "),
                "disassembler rejected emitted bytes at line `{}`",
                line
            );
            insns.push(insn);
        }
        assert!(!insns.is_empty(), "objdump produced zero instructions:\n{}", stdout);
        insns
    }

    fn wrap_asm_as_obj(asm: X86Asm, fn_name: &str) -> Vec<u8> {
        let len = asm.code.len();
        let cm = CompiledModule {
            code: asm.code,
            rodata: Vec::new(),
            rodata_offsets: Vec::new(),
            funcs: vec![CompiledFnInfo {
                name: fn_name.to_string(),
                export_sym: fn_name.to_string(),
                is_exported: true,
                offset: 0,
                size: len,
                vectorized_loops: 0,
                used_avx: true,
            }],
            main_offset: Some(0),
            main_sig_err: None,
            main_returns_void: false,
            reloc_calls: asm.reloc_calls,
            reloc_rodata: asm.reloc_rodata,
            reloc_bss: asm.reloc_bss,
            line_entries: Vec::new(),
            source_files: Vec::new(),
        };
        emit_elf64_obj(&cm)
    }

    fn norm_ws(s: &str) -> String {
        s.split_whitespace().collect::<Vec<_>>().join(" ")
    }

    #[test]
    fn oracle_decodes_all_gprs_addressing_modes_and_sib_edges() {
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, String)> = Vec::new();

        // 1. Every GPR rax..r15 as base with disp=0, disp8=-128, disp8=+127, disp32=+0x1234, disp32=-0x1234
        for &base in &ALL_GPRS {
            let bname = gpr_name64(base);
            // mov_load64(rax, base, 0) — critically checks rbp/r13 disp0 (NOT RIP-relative!) and rsp/r12 SIB!
            a.mov_load64(Reg::Rax, base, 0);
            expected.push(("mov", format!("[{}]", bname)));

            // mov_store64(base, -128, r15)
            a.mov_store64(base, -128, Reg::R15);
            expected.push(("mov", format!("r15")));

            // mov_load64(r14, base, 127)
            a.mov_load64(Reg::R14, base, 127);
            expected.push(("mov", format!("r14")));

            // lea_disp(r13, base, 0x1234)
            a.lea_disp(Reg::R13, base, 0x1234);
            expected.push(("lea", format!("r13")));

            // mov_load64(rbx, base, -0x1234)
            a.mov_load64(Reg::Rbx, base, -0x1234);
            expected.push(("mov", format!("rbx")));
        }

        // 2. SIB addressing with tricky bases (rsp, rbp, r12, r13) and indices (r12, r13, r15, rcx) across scales 1, 2, 4, 8
        for &(base, idx, scale, eb) in &[
            (Reg::Rsp, Reg::R12, 1u8, 1u32),
            (Reg::Rbp, Reg::R13, 4u8, 4u32),
            (Reg::R12, Reg::R15, 8u8, 8u32),
            (Reg::R13, Reg::Rcx, 4u8, 4u32),
            (Reg::Rdi, Reg::R12, 8u8, 8u32),
        ] {
            a.mov_load_sib(Reg::R11, base, idx, scale, eb);
            expected.push((if eb == 1 { "movzx" } else { "mov" }, gpr_name64(base).to_string()));
            a.mov_store_sib(base, idx, scale, Reg::R10, eb);
            expected.push(("mov", gpr_name64(base).to_string()));
        }

        // 3. Core scalar ALU / shift / div / cmov / setcc / movsxd / crc32 / syscall / ud2
        a.add_rr(Reg::R12, Reg::R15); expected.push(("add", "r12".into()));
        a.sub_rr(Reg::R13, Reg::Rbp); expected.push(("sub", "r13".into()));
        a.imul_rr(Reg::R14, Reg::R11, true); expected.push(("imul", "r14".into()));
        a.imul_rri32(Reg::R9, Reg::R8, 1000, true); expected.push(("imul", "r9".into()));
        a.movsxd(Reg::R10, Reg::R12); expected.push(("movsxd", "r10".into()));
        a.cmovcc(Cond::Le, Reg::R15, Reg::R14); expected.push(("cmovle", "r15".into()));
        a.shift_cl(4, Reg::R13, true); expected.push(("shl", "r13".into()));
        a.shift_imm(7, Reg::R11, 3, true); expected.push(("sar", "r11".into()));
        a.crc32c_u8(Reg::Rax, Reg::R12); expected.push(("crc32", "eax".into()));
        a.crc32c_u64(Reg::R14, Reg::R15); expected.push(("crc32", "r14".into()));
        a.crc32c_u64_disp(Reg::R13, Reg::R12, 64); expected.push(("crc32", "r13".into()));
        a.crc32c_u64_disp(Reg::R9, Reg::Rbp, 0); expected.push(("crc32", "r9".into()));
        a.pclmulqdq_xmm(15, 14, 0x11); expected.push(("pclmul", "xmm15".into()));
        a.pclmulqdq_xmm(8, 3, 0x00); expected.push(("pclmul", "xmm8".into()));
        a.syscall(); expected.push(("syscall", String::new()));
        a.ud2(); expected.push(("ud2", String::new()));
        a.ret(); expected.push(("ret", String::new()));

        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_gprs");
        let insns = disassemble_and_check_clean(&obj, "gprs");
        assert_eq!(
            insns.len(),
            expected.len(),
            "decoded instruction count mismatch (possible merged/garbled encoding!)\ngot:\n{}",
            insns.join("\n")
        );
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(
                g.starts_with(exp_mnem),
                "insn #{}: expected mnemonic `{}`, got `{}`",
                i, exp_mnem, g
            );
            // Critical check: disp=0 on rbp/r13 MUST NOT decode as RIP-relative!
            assert!(
                !g.contains("rip"),
                "insn #{}: unexpected RIP-relative decode `{}` (rbp/r13 disp0 bug!)",
                i, g
            );
            if !exp_sub.is_empty() {
                assert!(
                    g.contains(exp_sub.as_str()) || (exp_sub == "[rbp]" && g.contains("[rbp")) || (exp_sub == "[r13]" && g.contains("[r13")),
                    "insn #{}: expected operand substring `{}`, got `{}`",
                    i, exp_sub, g
                );
            }
        }
    }

    #[test]
    fn oracle_decodes_sse_vex_avx2_and_evex_avx512_zmm0_to_zmm31_k1_to_k7() {
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();

        // Scalar SSE FP including xmm8..xmm15 & f64/f32 conversions
        a.movd_x_r(15, Reg::R14); expected.push(("movd", "xmm15"));
        a.movq_x_r(12, Reg::R13); expected.push(("movq", "xmm12"));
        a.movq_r_x(Reg::R11, 12); expected.push(("movq", "r11"));
        a.movss_load(10, Reg::R13, 0); expected.push(("movss", "xmm10"));
        a.movss_store(Reg::R12, -16, 10); expected.push(("movss", "xmm10"));
        a.movsd_load_sib(9, Reg::Rbp, Reg::R12); expected.push(("movsd", "xmm9"));
        a.movsd_store_sib(Reg::R13, Reg::R15, 9); expected.push(("movsd", "xmm9"));
        a.addss(11, 15); expected.push(("addss", "xmm11"));
        a.mulsd(8, 14); expected.push(("mulsd", "xmm8"));
        a.ucomiss(12, 13); expected.push(("ucomiss", "xmm12"));
        a.ucomisd(14, 15); expected.push(("ucomisd", "xmm14"));
        a.cvtss2sd(9, 10); expected.push(("cvtss2sd", "xmm9"));
        a.cvtsd2ss(10, 9); expected.push(("cvtsd2ss", "xmm10"));
        a.cvtsi2sd64(13, Reg::R15); expected.push(("cvtsi2sd", "xmm13"));
        a.cvttsd2si64(Reg::R14, 13); expected.push(("cvttsd2si", "r14"));
        a.vfmadd231ss(15, 14, 13); expected.push(("vfmadd231ss", "xmm15"));

        // VEX AVX2 (ymm0..ymm15)
        a.vbroadcastss_ymm(15, 12); expected.push(("vbroadcastss", "ymm15"));
        a.vmov_load_sib_scale_ymm(14, Reg::R13, Reg::R12, 4, 32).unwrap(); expected.push(("vmovups", "ymm14"));
        a.vmov_store_sib_scale_ymm(Reg::Rbp, Reg::R15, 8, -32, 14).unwrap(); expected.push(("vmovups", "ymm14"));
        a.vmovups_load_disp_ymm(11, Reg::R12, 0); expected.push(("vmovups", "ymm11"));
        a.vmovups_store_disp_ymm(Reg::R13, 0, 11); expected.push(("vmovups", "ymm11"));
        a.vps_bin_ymm(0x58, 13, 14, 15); expected.push(("vaddps", "ymm13"));
        a.vfmadd231ps_ymm(12, 13, 14); expected.push(("vfmadd231ps", "ymm12"));
        a.vsqrtps_ymm(10, 11); expected.push(("vsqrtps", "ymm10"));
        a.vpi32_bin_ymm(0xFE, 9, 10, 11); expected.push(("vpaddd", "ymm9"));
        a.vpmulld_ymm(8, 9, 10); expected.push(("vpmulld", "ymm8"));
        a.vextractf128(14, 15, 1); expected.push(("vextractf128", "ymm15"));

        // EVEX AVX-512 opmasks k1..k7 + zmm0..zmm31 in reg, vvvv, AND rm!
        for k in 1u8..=7u8 {
            a.kmovw_kr(k, Reg::R11); expected.push(("kmovw", "r11d"));
            a.kmovw_rk(Reg::R12, k); expected.push(("kmovw", "r12d"));
        }
        // EVEX compressed disp8*64 (`+64` = 0x40, `-64`, `+8128` = 0x1fc0) vs disp32 (`+4`, `+68`, `+8192`)
        a.vmovups_load_disp_zmm(29, Reg::R13, 0); expected.push(("vmovups", "zmm29"));
        a.vmovups_load_disp_zmm(30, Reg::R12, 64); expected.push(("vmovups", "zmm30"));
        a.vmovups_load_disp_zmm(31, Reg::Rsp, 68); expected.push(("vmovups", "zmm31"));
        a.vmovups_store_disp_zmm(Reg::Rbp, -64, 24); expected.push(("vmovups", "zmm24"));
        a.vmovups_store_disp_zmm(Reg::R13, 8192, 16); expected.push(("vmovups", "zmm16"));

        // Masked SIB load/store across zmm16..zmm31 and k1..k7 with zeroing & aligned/unaligned
        a.vmov_load_sib_scale_zmm(28, Reg::R12, Reg::R15, 4, 64, false, 3, true).unwrap(); expected.push(("vmovups", "zmm28"));
        a.vmov_load_sib_scale_zmm(19, Reg::Rbp, Reg::R13, 8, 128, true, 5, false).unwrap(); expected.push(("vmovaps", "zmm19"));
        a.vmov_store_sib_scale_zmm(Reg::R13, Reg::R12, 4, 0, 27, false, 7).unwrap(); expected.push(("vmovups", "zmm27"));
        a.vmovdqu32_load_sib_zmm(26, Reg::R13, Reg::R14, 4, true); expected.push(("vmovdqu32", "zmm26"));
        a.vmovdqu32_store_sib_zmm(Reg::R12, Reg::R15, 25, 6); expected.push(("vmovdqu32", "zmm25"));

        // Register-register EVEX testing high ZMMs (16..31) in dst, src1 (vvvv), AND src2 (rm / EVEX.X)!
        a.vbroadcastss_zmm(31, 22); expected.push(("vbroadcastss", "zmm31"));
        a.vps_bin_zmm(0x58, 31, 25, 19); expected.push(("vaddps", "zmm19"));
        a.vps_bin_zmm(0x59, 17, 30, 29); expected.push(("vmulps", "zmm29"));
        a.vfmadd231ps_zmm(28, 21, 31); expected.push(("vfmadd231ps", "zmm31"));
        a.vsqrtps_zmm(23, 27); expected.push(("vsqrtps", "zmm27"));
        a.vcmpps_k_zmm(5, 24, 30, 1); expected.push(("vcmpps", "k5"));
        a.vmovaps_masked_zmm(29, 18, 5); expected.push(("vmovaps", "zmm18"));
        a.vpi32_bin_zmm(0xFE, 20, 26, 31); expected.push(("vpaddd", "zmm31"));
        a.vpmulld_zmm(22, 16, 28); expected.push(("vpmulld", "zmm28"));
        // X86-005: FMA/FMSUB/FNMADD 132/213/231 (ZMM, YMM, SS), VPCLMULQDQ, VPXORQ, VBROADCASTI32X4, VMOVDQU64!
        a.vfmadd132ps_zmm(20, 21, 22); expected.push(("vfmadd132ps", "zmm20"));
        a.vfmadd213ps_zmm(23, 24, 25); expected.push(("vfmadd213ps", "zmm23"));
        a.vfmsub132ps_zmm(26, 27, 28); expected.push(("vfmsub132ps", "zmm26"));
        a.vfmsub213ps_zmm(29, 30, 31); expected.push(("vfmsub213ps", "zmm29"));
        a.vfmsub231ps_zmm(16, 17, 18); expected.push(("vfmsub231ps", "zmm16"));
        a.vfnmadd132ps_zmm(19, 20, 21); expected.push(("vfnmadd132ps", "zmm19"));
        a.vfnmadd231ps_zmm(22, 23, 24); expected.push(("vfnmadd231ps", "zmm22"));
        a.vfmsub132ps_ymm(10, 11, 12); expected.push(("vfmsub132ps", "ymm10"));
        a.vfmsub213ps_ymm(13, 14, 15); expected.push(("vfmsub213ps", "ymm13"));
        a.vfmsub231ps_ymm(8, 9, 10); expected.push(("vfmsub231ps", "ymm8"));
        a.vfnmadd231ps_ymm(11, 12, 13); expected.push(("vfnmadd231ps", "ymm11"));
        a.vfmsub231ss(14, 15, 13); expected.push(("vfmsub231ss", "xmm14"));
        a.vfnmadd132ss(12, 11, 10); expected.push(("vfnmadd132ss", "xmm12"));
        a.vpclmulqdq_zmm(4, 0, 12, 0x00); expected.push(("vpclmul", "zmm4"));
        a.vpclmulqdq_zmm(24, 16, 28, 0x11); expected.push(("vpclmul", "zmm24"));
        a.vpxorq_zmm(3, 3, 11); expected.push(("vpxorq", "zmm3"));
        a.vbroadcasti32x4_zmm(12, Reg::Rsp, 64); expected.push(("vbroadcasti32x4", "zmm12"));
        a.vmovdqu64_load_disp_zmm(8, Reg::Rdi, 192); expected.push(("vmovdqu64", "zmm8"));
        a.vmovdqu64_store_disp_zmm(Reg::Rsp, 0, 3); expected.push(("vmovdqu64", "zmm3"));
        // Regression check for our EVEX.X fix on vextractf32x4 with dst_xmm >= 16!
        a.vextractf32x4(23, 29, 3); expected.push(("vextractf32x4", "xmm23"));
        a.vzeroupper(); expected.push(("vzeroupper", ""));
        a.ret(); expected.push(("ret", ""));

        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_simd");
        let insns = disassemble_and_check_clean(&obj, "simd");
        assert_eq!(
            insns.len(),
            expected.len(),
            "SIMD decoded instruction count mismatch!\ngot:\n{}",
            insns.join("\n")
        );
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(
                g.starts_with(exp_mnem) || (*exp_mnem == "vcmpps" && g.starts_with("vcmpltps")),
                "simd insn #{}: expected mnemonic `{}`, got `{}`",
                i, exp_mnem, g
            );
            if !exp_sub.is_empty() {
                assert!(
                    g.contains(exp_sub),
                    "simd insn #{}: expected operand `{}` in `{}`",
                    i, exp_sub, g
                );
            }
        }
        // Explicitly assert EVEX compressed disp8*64 decoded to exact byte offset 0x40 and disp32 to 0x44 / 0x2000!
        let joined = insns.join("\n");
        assert!(joined.contains("+ 0x40]") || joined.contains("+0x40]"), "EVEX disp8*64 (+64) missing:\n{}", joined);
        assert!(joined.contains("+ 0x44]") || joined.contains("+0x44]"), "EVEX disp32 (+68) missing:\n{}", joined);
        assert!(joined.contains("+ 0x2000]") || joined.contains("+0x2000]"), "EVEX disp32 (+8192) missing:\n{}", joined);
        assert!(
            joined.contains("{k3}{z}") || joined.contains("{k3} {z}"),
            "EVEX opmask+zeroing missing:\n{}",
            joined
        );
        assert!(joined.contains("{k7}"), "EVEX store opmask k7 missing:\n{}", joined);
    }

    #[test]
    fn oracle_verifies_et_rel_relocations_and_cpu_target_distinction() {
        let src_ext = r#"
module m_reloc;
extern fn ext_mul3(x: u64) -> u64 effect(io);
fn call_ext(x: u64) -> u64 effect(io) {
    return ext_mul3(x) +% 7u64;
}
"#;
        let mut mir = compile_to_mir(src_ext).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O3);
        let compiled = compile_module_x86(&mir, CpuTarget::Avx2, OptLevel::O3).unwrap();
        assert!(emit_elf64_exec(&compiled).is_err());
        let obj = emit_elf64_obj(&compiled);

        // Verify clean disassembly AND objdump -r relocation entry R_X86_64_PLT32 with addend -4
        let _ = disassemble_and_check_clean(&obj, "reloc_disasm");
        let objdump = find_objdump();
        let path = temp_path("reloc_check", "o");
        fs::write(&path, &obj).unwrap();
        let rel_out = Command::new(&objdump).args(["-r"]).arg(&path).output().unwrap();
        assert!(rel_out.status.success());
        let rel_txt = String::from_utf8_lossy(&rel_out.stdout);
        assert!(
            rel_txt.contains("R_X86_64_PLT32")
                && rel_txt.contains("ext_mul3")
                && (rel_txt.contains("-0x4") || rel_txt.contains("-0x0000000000000004")),
            "missing expected R_X86_64_PLT32 ext_mul3-0x4 relocation:\n{}",
            rel_txt
        );

        // On Linux x86-64, actually link this ET_REL with a C driver defining `ext_mul3` and execute it!
        #[cfg(all(target_os = "linux", target_arch = "x86_64"))]
        {
            let c_path = temp_path("reloc_driver", "c");
            let exe_path = temp_path("reloc_driver", "bin");
            fs::write(
                &c_path,
                "#include <stdint.h>\n#include <stdio.h>\nuint64_t ext_mul3(uint64_t x){return x*3ULL;}\nextern uint64_t call_ext(uint64_t x);\nint main(void){uint64_t r=call_ext(11ULL); if(r!=40ULL){fprintf(stderr,\"got %llu\\n\",(unsigned long long)r); return 1;} return 0;}\n",
            ).unwrap();
            let cc_st = Command::new("cc")
                .args(["-O2", "-no-pie"])
                .arg(&c_path)
                .arg(&path)
                .arg("-o")
                .arg(&exe_path)
                .status()
                .expect("cc link ET_REL");
            assert!(cc_st.success(), "cc failed to link ET_REL with R_X86_64_PLT32");
            let run_st = Command::new(&exe_path).status().expect("run linked bin");
            assert!(run_st.success(), "C-linked ET_REL execution returned wrong value");
            let _ = fs::remove_file(&c_path);
            let _ = fs::remove_file(&exe_path);
        }
        let _ = fs::remove_file(&path);

        // Verify Scalar vs AVX2 vs AVX-512 produce byte-distinct ET_REL outputs with clean disassembly
        let src_vec = r#"
module m_targets;
struct Particle { x: f32, vx: f32 }
fn step_vec(n: u64, dt: f32, p: inout Table<Particle>) -> void
    effect(pure)
    requires(p.len >= n)
{
    for i in 0..n {
        p[i].x = p[i].x + p[i].vx * dt;
    }
}
"#;
        let mut mir_s = compile_to_mir(src_vec).unwrap();
        prove_module(&mut mir_s).unwrap();
        optimize_module(&mut mir_s, OptLevel::O3);
        let obj_scalar = emit_elf64_obj(&compile_module_x86(&mir_s, CpuTarget::Scalar, OptLevel::O3).unwrap());
        let obj_avx2 = emit_elf64_obj(&compile_module_x86(&mir_s, CpuTarget::Avx2, OptLevel::O3).unwrap());
        let obj_avx512 = emit_elf64_obj(&compile_module_x86(&mir_s, CpuTarget::Avx512, OptLevel::O3).unwrap());
        assert_ne!(obj_scalar, obj_avx2, "scalar and avx2 ET_REL must differ");
        assert_ne!(obj_avx2, obj_avx512, "avx2 and avx512 ET_REL must differ");
        let dis_avx2 = disassemble_and_check_clean(&obj_avx2, "targets_avx2").join("\n");
        let dis_avx512 = disassemble_and_check_clean(&obj_avx512, "targets_avx512").join("\n");
        assert!(dis_avx2.contains("ymm") && !dis_avx2.contains("zmm"), "AVX2 output must use ymm and never zmm:\n{}", dis_avx2);
        assert!(dis_avx512.contains("zmm"), "AVX-512 output must use zmm:\n{}", dis_avx512);
    }

    #[test]
    fn cli_parser_fails_closed_on_unknown_and_malformed_flags() {
        let s = |v: &[&str]| -> Vec<String> { v.iter().map(|x| x.to_string()).collect() };

        // Valid forms: both `--flag val` and `--flag=val`
        let b1 = parse_build_args(&s(&["foo.rsn", "--cpu=avx2", "--opt=O2", "--emit=obj", "-o", "out.o", "--xray"])).unwrap();
        assert_eq!(b1.cpu, CpuTarget::Avx2);
        assert_eq!(b1.opt, OptLevel::O2);
        assert!(b1.emit_obj);
        assert!(b1.xray);

        let b2 = parse_build_args(&s(&["foo.rsn", "--cpu", "scalar", "--opt", "O0", "--emit", "bin", "-o=a.out"])).unwrap();
        assert_eq!(b2.cpu, CpuTarget::Scalar);
        assert_eq!(b2.opt, OptLevel::O0);
        assert!(!b2.emit_obj);

        // P1-01: Unknown / malformed flags MUST return Err (never silently ignored!)
        assert!(parse_build_args(&s(&["foo.rsn", "--bogus"])).is_err());
        assert!(parse_build_args(&s(&["foo.rsn", "--cpu=avx999"])).is_err());
        assert!(parse_build_args(&s(&["foo.rsn", "--cpu"])).is_err());
        assert!(parse_build_args(&s(&["foo.rsn", "--opt=O9"])).is_err());
        assert!(parse_build_args(&s(&["foo.rsn", "--emit=wasm"])).is_err());
        assert!(parse_build_args(&s(&["a.rsn", "b.rsn"])).is_err());

        assert!(parse_check_args(&s(&["foo.rsn", "--json"])).is_ok());
        assert!(parse_check_args(&s(&["foo.rsn", "--unknown"])).is_err());

        assert!(parse_prove_args(&s(&["foo.rsn", "--threads=4", "--export-lean=out.lean"])).is_ok());
        assert!(parse_prove_args(&s(&["--bench=100", "--threads", "2"])).is_ok());
        assert!(parse_prove_args(&s(&["--threads=0"])).is_err());
        assert!(parse_prove_args(&s(&["--unknown-flag"])).is_err());
    }

    #[test]
    fn oracle_verifies_v03_three_segment_elf_and_rodata_pc32_reloc() {
        let src = r#"
module m_ro;
fn msg_len() -> u64 effect(pure) {
    let s: Slice<u8> = b"hello_raisin_v03";
    return s.len +% (s[0] as u64);
}
fn main() -> u64 effect(pure) {
    return msg_len();
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O3);
        let compiled = compile_module_x86(&mir, CpuTarget::Avx512, OptLevel::O3).unwrap();
        assert!(!compiled.rodata.is_empty());
        assert!(!compiled.reloc_rodata.is_empty());

        // 1. Verify 3-segment ET_EXEC (`e_phnum == 3`)
        let exec = emit_elf64_exec(&compiled).unwrap();
        let e_phnum = u16::from_le_bytes([exec[56], exec[57]]);
        assert_eq!(e_phnum, 3, "v0.3 ET_EXEC must emit 3 PT_LOAD segments (.text, .rodata, .bss)");

        // 2. Verify ET_REL has `.rodata`, LOCAL STT_SECTION before STB_GLOBAL, and `R_X86_64_PC32`
        let obj = emit_elf64_obj(&compiled);
        let insns = disassemble_and_check_clean(&obj, "v03_rodata");
        assert!(insns.iter().any(|l| l.contains("lea") && l.contains("rip")), "expected RIP-relative lea:\n{}", insns.join("\n"));
        let objdump = find_objdump();
        let p = temp_path("v03_ro_reloc", "o");
        fs::write(&p, &obj).unwrap();
        let rel_out = Command::new(&objdump).args(["-r"]).arg(&p).output().unwrap();
        let _ = fs::remove_file(&p);
        assert!(rel_out.status.success());
        let rel_txt = String::from_utf8_lossy(&rel_out.stdout);
        assert!(
            rel_txt.contains("R_X86_64_PC32") && rel_txt.contains(".rodata"),
            "missing expected R_X86_64_PC32 .rodata relocation:\n{}",
            rel_txt
        );
    }

    #[test]
    fn oracle_verifies_v04_tui_syscalls_inout_scalar_abi_and_stdlib_cli() {
        let s = |v: &[&str]| -> Vec<String> { v.iter().map(|x| x.to_string()).collect() };
        assert_eq!(
            parse_check_args(&s(&["foo.rsn", "--stdlib", "/opt/raisin/stdlib"])).unwrap().stdlib,
            Some(PathBuf::from("/opt/raisin/stdlib"))
        );
        assert_eq!(
            parse_build_args(&s(&["foo.rsn", "--stdlib=/opt/raisin/stdlib"])).unwrap().stdlib,
            Some(PathBuf::from("/opt/raisin/stdlib"))
        );
        assert_eq!(
            parse_prove_args(&s(&["foo.rsn", "--stdlib=/opt/raisin/stdlib"])).unwrap().stdlib,
            Some(PathBuf::from("/opt/raisin/stdlib"))
        );
        assert_eq!(
            crate::test_runner::parse_test_args(&s(&["tests", "--stdlib", "/opt/raisin/stdlib"])).unwrap().stdlib,
            Some(PathBuf::from("/opt/raisin/stdlib"))
        );

        let src = r#"
module m_v04_oracle;
fn inc(x: inout u64) -> void effect(pure) { x = x +% 1u64; }
fn add_f64(x: inout f64, d: f64) -> void effect(pure) { x = x + d; }
fn tui_probe() -> i64 effect(io) {
    let mut c: u64 = 10u64;
    inc(c);
    let mut f: f64 = 1.5f64;
    add_f64(f, 2.5f64);
    let t0: u64 = os::monotonic_ms();
    let _s: i64 = os::sleep_ms(1u64);
    let r0: i64 = os::stdin_raw(true);
    let r1: i64 = os::stdin_raw(false);
    arena a(4096u64) {
        let mut buf: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        let n: i64 = os::stdin_read_timeout(5u64, buf);
        return (t0 as i64) +% (c as i64) +% r0 +% r1 +% n;
    }
}
fn main() -> i32 effect(io) {
    let _v: i64 = tui_probe();
    return 0i32;
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O3);
        let compiled = compile_module_x86(&mir, CpuTarget::Avx512, OptLevel::O3).unwrap();
        assert!(!compiled.reloc_bss.is_empty(), "stdin_raw must reference .bss saved termios");
        let exec = emit_elf64_exec(&compiled).unwrap();
        assert_eq!(&exec[0..4], b"\x7fELF");
        let obj = emit_elf64_obj(&compiled);
        let insns = disassemble_and_check_clean(&obj, "v04_tui_inout");
        let joined = insns.join("\n");
        let syscall_count = insns.iter().filter(|l| l.starts_with("syscall")).count();
        assert!(syscall_count >= 7, "expected >=7 syscalls (mmap + clock_gettime + nanosleep + ioctl*3 + ppoll + read), got {}:\n{}", syscall_count, joined);
        assert!(joined.contains("lea") && joined.contains("rip"), "expected RIP-relative lea for .bss termios:\n{}", joined);
    }

    #[test]
    fn oracle_verifies_v05_exact_byte_encodings_16bit_sib_rot_bswap_mul() {
        // 1. Exact byte-level checks (catching Carbon P0 trap: 0x66 MUST precede REX on 16-bit ops!)
        {
            let mut a = X86Asm::new();
            a.movzx_load16_sib(Reg::Rax, Reg::Rdi, Reg::Rsi);
            assert_eq!(a.code, vec![0x0F, 0xB7, 0x04, 0x37]);
        }
        {
            let mut a = X86Asm::new();
            a.movzx_load16_sib(Reg::R11, Reg::R13, Reg::R14);
            assert_eq!(a.code, vec![0x47, 0x0F, 0xB7, 0x5C, 0x35, 0x00]);
        }
        {
            let mut a = X86Asm::new();
            a.movzx_load16_sib(Reg::Rax, Reg::Rbp, Reg::Rcx);
            assert_eq!(a.code, vec![0x0F, 0xB7, 0x44, 0x0D, 0x00]);
        }
        {
            let mut a = X86Asm::new();
            a.mov_store16_sib(Reg::Rdi, Reg::Rsi, Reg::Rax);
            assert_eq!(a.code, vec![0x66, 0x89, 0x04, 0x37]);
        }
        {
            let mut a = X86Asm::new();
            a.mov_store16_sib(Reg::R13, Reg::R12, Reg::R15);
            // CRITICAL Carbon P0: 0x66 MUST come BEFORE REX (0x47)!
            assert_eq!(a.code, vec![0x66, 0x47, 0x89, 0x7C, 0x25, 0x00]);
        }
        {
            let mut a = X86Asm::new();
            a.mov_store16_sib(Reg::R8, Reg::R9, Reg::R10);
            assert_eq!(a.code, vec![0x66, 0x47, 0x89, 0x14, 0x08]);
        }
        {
            let mut a = X86Asm::new();
            a.mov_store16_disp(Reg::R13, 2, Reg::R15);
            assert_eq!(a.code, vec![0x66, 0x45, 0x89, 0x7D, 0x02]);
        }
        {
            let mut a = X86Asm::new();
            a.rol_imm(Reg::Rax, 13, true);
            assert_eq!(a.code, vec![0x48, 0xC1, 0xC0, 13]);
        }
        {
            let mut a = X86Asm::new();
            a.ror_imm(Reg::R11, 16, false);
            assert_eq!(a.code, vec![0x41, 0xC1, 0xCB, 16]);
        }
        {
            let mut a = X86Asm::new();
            a.rol_cl(Reg::R14, true);
            assert_eq!(a.code, vec![0x49, 0xD3, 0xC6]);
        }
        {
            let mut a = X86Asm::new();
            a.ror_cl(Reg::Rdx, false);
            assert_eq!(a.code, vec![0xD3, 0xCA]);
        }
        {
            let mut a = X86Asm::new();
            a.rol16_imm8(Reg::Rax, 8);
            assert_eq!(a.code, vec![0x66, 0xC1, 0xC0, 8]);
        }
        {
            let mut a = X86Asm::new();
            a.rol16_imm8(Reg::R9, 8);
            assert_eq!(a.code, vec![0x66, 0x41, 0xC1, 0xC1, 8]);
        }
        {
            let mut a = X86Asm::new();
            a.bswap32(Reg::Rax);
            assert_eq!(a.code, vec![0x0F, 0xC8]);
        }
        {
            let mut a = X86Asm::new();
            a.bswap32(Reg::R15);
            assert_eq!(a.code, vec![0x41, 0x0F, 0xCF]);
        }
        {
            let mut a = X86Asm::new();
            a.mul_r(Reg::Rcx);
            assert_eq!(a.code, vec![0x48, 0xF7, 0xE1]);
        }
        {
            let mut a = X86Asm::new();
            a.mul_r(Reg::R12);
            assert_eq!(a.code, vec![0x49, 0xF7, 0xE4]);
        }

        // 2. Full objdump -d -M intel decode verification across low/high regs & rbp/r13/rsp/r12 edges!
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();
        for &(dst, base, idx) in &[
            (Reg::Rax, Reg::Rdi, Reg::Rsi),
            (Reg::R11, Reg::R13, Reg::R14),
            (Reg::R15, Reg::Rbp, Reg::R12),
            (Reg::R8, Reg::Rsp, Reg::R9),
            (Reg::Rdx, Reg::R12, Reg::R13),
        ] {
            a.movzx_load16_sib(dst, base, idx);
            expected.push(("movzx", gpr_name64(base)));
            a.mov_store16_sib(base, idx, dst);
            expected.push(("mov", gpr_name64(base)));
        }
        a.mov_load32(Reg::R10, Reg::Rsp, 56); expected.push(("mov", "r10d"));
        a.mov_store32(Reg::R13, 0, Reg::R14); expected.push(("mov", "r14d"));
        a.movzx_load16_disp(Reg::R9, Reg::Rbp, 2); expected.push(("movzx", "r9d"));
        a.mov_store16_disp(Reg::R12, 48, Reg::R11); expected.push(("mov", "r11w"));
        a.rol_imm(Reg::Rax, 13, true); expected.push(("rol", "rax"));
        a.rol_imm(Reg::R12, 7, false); expected.push(("rol", "r12d"));
        a.ror_imm(Reg::R15, 32, true); expected.push(("ror", "r15"));
        a.ror_imm(Reg::Rbx, 16, false); expected.push(("ror", "ebx"));
        a.rol_cl(Reg::R14, true); expected.push(("rol", "r14"));
        a.rol_cl(Reg::Rsi, false); expected.push(("rol", "esi"));
        a.ror_cl(Reg::R8, true); expected.push(("ror", "r8"));
        a.ror_cl(Reg::R11, false); expected.push(("ror", "r11d"));
        a.rol16_imm8(Reg::Rax, 8); expected.push(("rol", "ax"));
        a.rol16_imm8(Reg::R13, 8); expected.push(("rol", "r13w"));
        a.bswap32(Reg::Rcx); expected.push(("bswap", "ecx"));
        a.bswap32(Reg::R15); expected.push(("bswap", "r15d"));
        a.mul_r(Reg::Rcx); expected.push(("mul", "rcx"));
        a.mul_r(Reg::R14); expected.push(("mul", "r14"));
        a.ret(); expected.push(("ret", ""));

        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_v05_ops");
        let insns = disassemble_and_check_clean(&obj, "v05_ops");
        assert_eq!(
            insns.len(),
            expected.len(),
            "v0.5 instruction count mismatch!\ngot:\n{}",
            insns.join("\n")
        );
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(
                g.starts_with(exp_mnem),
                "v0.5 insn #{}: expected mnemonic `{}`, got `{}`",
                i, exp_mnem, g
            );
            assert!(
                !g.contains("rip"),
                "v0.5 insn #{}: unexpected RIP-relative decode `{}`",
                i, g
            );
            if !exp_sub.is_empty() {
                assert!(
                    g.contains(exp_sub),
                    "v0.5 insn #{}: expected operand `{}` in `{}`",
                    i, exp_sub, g
                );
            }
        }
    }

    #[test]
    fn oracle_verifies_v05_elf_emission_for_byte_mem_rot_net_and_all_11_syscalls() {
        // 1. Compile main-less library/test modules stdlib/net.rsn + tests/v05/pos_byte_mem_rot.rsn:
        //    v0.9 (#10) requires ET_EXEC to fail cleanly with E_NO_MAIN while ET_REL disassembles cleanly!
        let repo_root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../..");
        for rel in ["stdlib/net.rsn", "tests/v05/pos_byte_mem_rot.rsn"] {
            let p = repo_root.join(rel);
            let src = fs::read_to_string(&p).unwrap_or_else(|e| panic!("read {:?}: {}", p, e));
            let mut mir = compile_to_mir(&src).unwrap_or_else(|e| panic!("MIR {:?}: {:?}", p, e));
            prove_module(&mut mir).unwrap_or_else(|e| panic!("prove {:?}: {:?}", p, e));
            optimize_module(&mut mir, OptLevel::O3);
            let compiled = compile_module_x86(&mir, CpuTarget::Avx2, OptLevel::O3)
                .unwrap_or_else(|e| panic!("codegen {:?}: {}", p, e));
            let err = emit_elf64_exec(&compiled).expect_err("main-less module must fail ET_EXEC with E_NO_MAIN");
            assert!(err.contains("E_NO_MAIN"), "expected E_NO_MAIN for {}, got: {}", rel, err);
            let obj = emit_elf64_obj(&compiled);
            let insns = disassemble_and_check_clean(&obj, &rel.replace(['/', '.'], "_"));
            let joined = insns.join("\n");
            assert!(
                joined.contains("rol") || joined.contains("ror"),
                "expected hardware rol/ror in {}:\n{}",
                rel, joined
            );
            if rel.ends_with("pos_byte_mem_rot.rsn") {
                assert!(joined.contains("movzx"), "expected movzx for load_u16_le in {}", rel);
                assert!(joined.contains("ud2"), "expected ud2 trap for @verify(checked) ByteLoadLe/ByteStoreLe");
            }
        }

        // 2. Compile a comprehensive standalone module exercising ALL 11 new v0.5 OsOps + runtime BitRot aliasing!
        let src_all11 = r#"
module m_v05_all11;
fn rot_alias(x: u32, k: u32) -> u32 effect(pure) {
    let mut a: u32 = bit::rotl32(x, k);
    a = bit::rotr32(a, 7u32);
    return a;
}
fn main() -> i32 effect(io) {
    let t0: u64 = os::monotonic_ns();
    let r: u32 = rot_alias(0x12345678u32, (t0 & 31u64) as u32);
    let sfd: i64 = os::udp_bind(0x7F000001u32, 0u32, 65536u32, true);
    let port: i64 = os::udp_local_port(sfd);
    let peer: u64 = (0x7F000001u64 << 32u64) | ((port as u64) & 0xFFFFu64);
    arena ws(16384u64) {
        let mut tx: MutSlice<u8> = ws.alloc_slice::<u8>(256u64);
        let mut rx: MutSlice<u8> = ws.alloc_slice::<u8>(256u64);
        let mut lens: MutSlice<u64> = ws.alloc_slice::<u64>(4u64);
        let mut peers: MutSlice<u64> = ws.alloc_slice::<u64>(4u64);
        let mut opeer: MutSlice<u64> = ws.alloc_slice::<u64>(1u64);
        mem::store_u16_le(tx, 0u64, r & 0xFFFFu32);
        mem::store_u32_le(tx, 2u64, r);
        mem::store_u64_le(tx, 6u64, t0);
        lens[0u64] = 14u64;
        peers[0u64] = peer;
        let _s1: i64 = os::udp_sendto(sfd, tx, 14u64, peer);
        let _p: i64 = os::udp_poll(sfd, 1000u64);
        let _r1: i64 = os::udp_recvfrom(sfd, rx, opeer);
        let _sm: i64 = os::udp_sendmmsg(sfd, tx, 64u64, lens, peers, 1u64);
        let _rm: i64 = os::udp_recvmmsg(sfd, rx, 64u64, lens, peers, 1u64);
    }
    let _c: i64 = os::fd_close(sfd);
    let pid: i64 = os::fork();
    if pid > 0i64 {
        let _w: i64 = os::waitpid(pid);
    }
    return 0i32;
}
"#;
        for opt in [OptLevel::O0, OptLevel::O3] {
            let mut mir = compile_to_mir(src_all11).unwrap();
            prove_module(&mut mir).unwrap();
            optimize_module(&mut mir, opt);
            let compiled = compile_module_x86(&mir, CpuTarget::Avx2, opt).unwrap();
            let exec = emit_elf64_exec(&compiled).unwrap();
            assert_eq!(&exec[0..4], b"\x7fELF");
            let obj = emit_elf64_obj(&compiled);
            let insns = disassemble_and_check_clean(&obj, &format!("v05_all11_{:?}", opt));
            let joined = insns.join("\n");
            let syscalls = insns.iter().filter(|l| l.starts_with("syscall")).count();
            // clock_gettime + socket + setsockopt*4 + bind + close + getsockname + sendto + ppoll + recvfrom + sendmmsg + recvmmsg + close + fork + wait4 + mmap
            assert!(syscalls >= 16, "expected >=16 syscalls across all 11 OsOps, got {}:\n{}", syscalls, joined);
            assert!(joined.contains("bswap"), "expected bswap for IPv4 htonl/ntohl:\n{}", joined);
            assert!(joined.contains("mul"), "expected unsigned mul for mmsg stride*count overflow check:\n{}", joined);
        }
    }

    #[test]
    fn oracle_decodes_v07_shani_avx512_chacha_and_memcopy_ops() {
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();

        // SHA-NI & SSE2/SSSE3 ops (including xmm8..xmm15 REX edges + NO 0x66 on SHA-NI!)
        a.movdqu_load_disp_xmm(10, Reg::R10, 256); expected.push(("movdqu", "xmm10"));
        a.movdqu_store_disp_xmm(Reg::Rdi, 16, 9); expected.push(("movdqu", "xmm9"));
        a.movdqu_load_sib_disp_xmm(3, Reg::Rsi, Reg::Rcx, -16); expected.push(("movdqu", "xmm3"));
        a.movdqu_store_sib_disp_xmm(Reg::Rdi, Reg::Rcx, -32, 2); expected.push(("movdqu", "xmm2"));
        a.movdqa_rr_xmm(8, 1); expected.push(("movdqa", "xmm8"));
        a.pshufb_xmm(3, 10); expected.push(("pshufb", "xmm10"));
        a.pshufd_xmm(1, 7, 0xB1); expected.push(("pshufd", "xmm1"));
        a.palignr_xmm(7, 5, 4); expected.push(("palignr", "xmm7"));
        a.paddd_xmm(0, 3); expected.push(("paddd", "xmm0"));
        a.punpcklqdq_xmm(7, 1); expected.push(("punpcklqdq", "xmm7"));
        a.punpckhqdq_xmm(2, 1); expected.push(("punpckhqdq", "xmm2"));
        a.sha256rnds2_xmm(2, 1); expected.push(("sha256rnds2", "xmm2"));
        a.sha256rnds2_xmm(9, 8); expected.push(("sha256rnds2", "xmm9"));
        a.sha256msg1_xmm(3, 4); expected.push(("sha256msg1", "xmm3"));
        a.sha256msg1_xmm(11, 12); expected.push(("sha256msg1", "xmm11"));
        a.sha256msg2_xmm(6, 5); expected.push(("sha256msg2", "xmm6"));
        a.sha256msg2_xmm(14, 15); expected.push(("sha256msg2", "xmm14"));

        // AVX2 YMM unaligned integer loads/stores (incl. negative SIB disp)
        a.vmovdqu_load_disp_ymm(0, Reg::Rsi, 0); expected.push(("vmovdqu", "ymm0"));
        a.vmovdqu_load_sib_disp_ymm(1, Reg::Rsi, Reg::Rcx, -32); expected.push(("vmovdqu", "ymm1"));
        a.vmovdqu_store_disp_ymm(Reg::Rdi, 0, 0); expected.push(("vmovdqu", "ymm0"));
        a.vmovdqu_store_sib_disp_ymm(Reg::Rdi, Reg::Rcx, -32, 1); expected.push(("vmovdqu", "ymm1"));

        // AVX-512 ChaCha20 & MemCopy ops across zmm0..zmm31 (testing EVEX.V', EVEX.X, EVEX.B, EVEX.R'!)
        a.vmovdqa64_rr_zmm(15, 22); expected.push(("vmovdqa64", "zmm22"));
        a.vmovdqu64_load_sib_disp_zmm(3, Reg::Rsi, Reg::Rcx, -64); expected.push(("vmovdqu64", "zmm3"));
        a.vmovdqu64_store_sib_disp_zmm(Reg::Rdi, Reg::Rcx, -128, 2); expected.push(("vmovdqu64", "zmm2"));
        a.vprold_zmm(3, 3, 16); expected.push(("vprold", "zmm3"));
        a.vprold_zmm(15, 15, 12); expected.push(("vprold", "zmm15"));
        a.vprold_zmm(19, 25, 8); expected.push(("vprold", "zmm19"));
        a.vprold_zmm(28, 31, 7); expected.push(("vprold", "zmm28"));
        a.vpshufd_zmm(1, 1, 0x39); expected.push(("vpshufd", "zmm1"));
        a.vpshufd_zmm(26, 29, 0x93); expected.push(("vpshufd", "zmm26"));
        a.vshufi32x4_zmm(25, 0, 1, 0x44); expected.push(("vshufi32x4", "zmm25"));
        a.vshufi32x4_zmm(28, 14, 15, 0xEE); expected.push(("vshufi32x4", "zmm28"));
        a.vshufi32x4_zmm(3, 27, 28, 0xDD); expected.push(("vshufi32x4", "zmm3"));
        // AVX-512 8-way Poly1305 radix-2^26 ops across zmm0..zmm31
        a.vpmuludq_zmm(19, 0, 10); expected.push(("vpmuludq", "zmm19"));
        a.vpmuludq_zmm(23, 4, 28); expected.push(("vpmuludq", "zmm23"));
        a.vpaddq_zmm(19, 19, 29); expected.push(("vpaddq", "zmm29"));
        a.vpandq_zmm(0, 19, 5); expected.push(("vpandq", "zmm5"));
        a.vporq_zmm(28, 28, 6); expected.push(("vporq", "zmm28"));
        a.vpunpcklqdq_zmm(26, 24, 25); expected.push(("vpunpcklqdq", "zmm26"));
        a.vpunpckhqdq_zmm(27, 24, 25); expected.push(("vpunpckhqdq", "zmm27"));
        a.vpsrlq_imm_zmm(29, 19, 26); expected.push(("vpsrlq", "zmm29"));
        a.vpsllq_imm_zmm(30, 27, 12); expected.push(("vpsllq", "zmm30"));
        a.vpbroadcastq_zmm_r64(10, Reg::Rax); expected.push(("vpbroadcastq", "zmm10"));
        a.vpbroadcastq_zmm_r64(18, Reg::R11); expected.push(("vpbroadcastq", "zmm18"));

        // Scalar SIB+disp helpers for MemCopy
        a.mov_load64_sib_disp(Reg::R10, Reg::Rsi, Reg::Rcx, -8); expected.push(("mov", "r10"));
        a.mov_store64_sib_disp(Reg::Rdi, Reg::Rcx, -16, Reg::R11); expected.push(("mov", "r11"));
        a.mov_load32_sib_disp(Reg::Rdx, Reg::Rsi, Reg::Rcx, -4); expected.push(("mov", "edx"));
        a.mov_store32_sib_disp(Reg::Rdi, Reg::Rcx, -4, Reg::Rdx); expected.push(("mov", "edx"));
        a.movzx_load16_sib_disp(Reg::Rax, Reg::Rsi, Reg::Rcx, -2); expected.push(("movzx", "eax"));
        a.mov_store16_sib_disp(Reg::Rdi, Reg::Rcx, -2, Reg::Rax); expected.push(("mov", "ax"));
        // Poly1305 MUL+ADC & immediate bitwise ALU helpers
        a.adc_rr(Reg::R9, Reg::Rdx); expected.push(("adc", "r9"));
        a.adc_ri32(Reg::R10, 0); expected.push(("adc", "r10"));
        a.add_rm64(Reg::R8, Reg::Rsi, 0); expected.push(("add", "r8"));
        a.adc_rm64(Reg::R9, Reg::Rsi, 8); expected.push(("adc", "r9"));
        a.adc_rm64(Reg::R10, Reg::Rsp, 40); expected.push(("adc", "r10"));
        a.lea_mul5(Reg::Rdx, Reg::Rax); expected.push(("lea", "rdx"));
        a.or_ri32(Reg::R12, 0x10); expected.push(("or", "r12"));
        a.xor_ri32(Reg::R13, 0xFF); expected.push(("xor", "r13"));
        a.alu_ri_w(4, Reg::R14, 0xFFFF, false); expected.push(("and", "r14d"));
        a.vzeroupper(); expected.push(("vzeroupper", ""));
        a.ret(); expected.push(("ret", ""));

        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_v07_crypto");
        let insns = disassemble_and_check_clean(&obj, "v07_crypto");
        assert_eq!(
            insns.len(),
            expected.len(),
            "v0.7 crypto instruction count mismatch!\ngot:\n{}",
            insns.join("\n")
        );
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(
                g.starts_with(exp_mnem),
                "v0.7 insn #{}: expected mnemonic `{}`, got `{}`",
                i, exp_mnem, g
            );
            if !exp_sub.is_empty() {
                assert!(
                    g.contains(exp_sub),
                    "v0.7 insn #{}: expected operand `{}` in `{}`",
                    i, exp_sub, g
                );
            }
        }
    }

    #[test]
    fn oracle_decodes_v08_webrtc_stun_ops() {
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();

        // AVX-512BW masked byte ops (`kmovq`, `vmovdqu8 {k1}{z}`, `vmovdqu8 {k1}`) + SSE2 IEEE PCLMUL ops
        a.kmovq_kr(1, Reg::Rax); expected.push(("kmovq", "k1"));
        a.kmovq_kr(3, Reg::R11); expected.push(("kmovq", "r11"));
        a.vmovdqu8_load_disp_zmm_k(25, Reg::Rsi, 0, 1, true); expected.push(("vmovdqu8", "zmm25"));
        a.vmovdqu8_load_disp_zmm_k(25, Reg::Rsi, 64, 1, true); expected.push(("vmovdqu8", "0x40"));
        a.vmovdqu8_store_disp_zmm_k(Reg::Rdi, 192, 3, 1); expected.push(("vmovdqu8", "0xc0"));
        a.pxor_xmm(0, 1); expected.push(("pxor", "xmm0"));
        a.pand_xmm(0, 3); expected.push(("pand", "xmm3"));
        a.psrldq_xmm(1, 8); expected.push(("psrldq", "xmm1"));
        a.pslldq_xmm(2, 4); expected.push(("pslldq", "xmm2"));
        a.vmovd_x_r(4, Reg::Rax); expected.push(("vmovd", "xmm4"));
        a.vmovq_x_r(12, Reg::R10); expected.push(("vmovq", "xmm12"));
        a.vmovq_r_x(Reg::Rdx, 3); expected.push(("vmovq", "rdx"));
        a.vpinsrq_r64(12, 12, Reg::R11, 1); expected.push(("vpinsrq", "xmm12"));
        a.vpsrldq_xmm(3, 3, 8); expected.push(("vpsrldq", "xmm3"));
        a.movq_load_xmm(1, Reg::Rdi, 0); expected.push(("movq", "xmm1"));
        a.movq_store_xmm(Reg::Rdi, 16, 7); expected.push(("movq", "xmm7"));
        a.pinsrq_r64_xmm(2, Reg::R9, 1); expected.push(("pinsrq", "xmm2"));
        a.pinsrq_load_xmm(1, Reg::Rdi, 8, 1); expected.push(("pinsrq", "xmm1"));
        a.pextrq_store_xmm(Reg::Rdi, 24, 7, 1); expected.push(("pextrq", "xmm7"));
        a.crc32c_u32_disp(Reg::Rax, Reg::Rdi, 0); expected.push(("crc32", "eax"));
        a.rep_stosb(); expected.push(("rep stos", ""));
        a.vzeroupper(); expected.push(("vzeroupper", ""));
        a.ret(); expected.push(("ret", ""));

        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_v08_ops");
        let insns = disassemble_and_check_clean(&obj, "v08_ops");
        assert_eq!(insns.len(), expected.len(), "v0.8 op count mismatch:\n{}", insns.join("\n"));
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(g.starts_with(exp_mnem), "v0.8 insn #{}: expected `{}`, got `{}`", i, exp_mnem, g);
            if !exp_sub.is_empty() {
                assert!(g.contains(exp_sub), "v0.8 insn #{}: expected `{}` in `{}`", i, exp_sub, g);
            }
        }

        // Full module lowering check across all 3 CPU targets (`Scalar`, `Avx2`, `Avx512`)!
        let src_v08 = r#"
module m_v08_webrtc;
fn main() -> i32 effect(io) {
    let _p: i64 = os::pin_cpu(0u32);
    arena ws(4096u64) {
        let mut k: MutSlice<u8> = ws.alloc_slice::<u8>(32u64);
        let mut n: MutSlice<u8> = ws.alloc_slice::<u8>(12u64);
        let mut aad: MutSlice<u8> = ws.alloc_slice::<u8>(12u64);
        let mut pt: MutSlice<u8> = ws.alloc_slice::<u8>(1200u64);
        let mut ct: MutSlice<u8> = ws.alloc_slice::<u8>(1200u64);
        let mut dec: MutSlice<u8> = ws.alloc_slice::<u8>(1200u64);
        let mut tag: MutSlice<u8> = ws.alloc_slice::<u8>(16u64);
        let c1: u32 = crc::crc32c_slice(0xFFFFFFFFu32, pt, 0u64, 1200u64);
        let c2: u32 = crc::crc32_ieee(0xFFFFFFFFu32, pt, 0u64, 88u64);
        let _s: i64 = crypto::aead_chacha20_poly1305_seal(k, 0u64, n, 0u64, aad, 0u64, 12u64, pt, 0u64, 1200u64, ct, 0u64, tag, 0u64);
        let _o: i64 = crypto::aead_chacha20_poly1305_open(k, 0u64, n, 0u64, aad, 0u64, 12u64, ct, 0u64, 1200u64, tag, 0u64, dec, 0u64);
        if (c1 ^ c2) == 0u32 { return 1i32; }
    }
    return 0i32;
}
"#;
        for cpu in [CpuTarget::Scalar, CpuTarget::Avx2, CpuTarget::Avx512] {
            let mut mir = compile_to_mir(src_v08).unwrap();
            prove_module(&mut mir).unwrap();
            optimize_module(&mut mir, OptLevel::O3);
            let compiled = compile_module_x86(&mir, cpu, OptLevel::O3).unwrap();
            let exec = emit_elf64_exec(&compiled).unwrap();
            assert_eq!(&exec[0..4], b"\x7fELF");
            let obj = emit_elf64_obj(&compiled);
            let insns = disassemble_and_check_clean(&obj, &format!("v08_webrtc_{:?}", cpu));
            let joined = insns.join("\n");
            assert!(joined.contains("syscall"), "expected SYS_sched_setaffinity syscall for {:?}", cpu);
            if cpu == CpuTarget::Avx512 {
                assert!(joined.contains("kmovq"), "expected kmovq for AVX-512 masked tail");
                assert!(joined.contains("vmovdqu8"), "expected vmovdqu8 for AVX-512 masked tail");
                assert!(joined.contains("vpclmulqdq"), "expected vpclmulqdq for AVX-512 CRC32C slice");
                assert!(joined.contains("pclmulqdq"), "expected pclmulqdq for IEEE CRC32");
            }
        }
    }

    #[test]
    fn oracle_verifies_v09_avx2_chacha_isa_decoupling_pure_scalar_and_issue19_multiuse() {
        use crate::asm_x86::CpuFeatures;
        use crate::lower_x86::compile_module_x86_with_features;

        // 1. Decode every new v0.9 VEX.256 YMM & VEX.128 XMM ChaCha20 encoder directly!
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();
        a.vpshufb_ymm(3, 3, 10); expected.push(("vpshufb", "ymm10"));
        a.vpshufb_xmm(3, 3, 11); expected.push(("vpshufb", "xmm11"));
        a.vpslld_imm_ymm(8, 5, 12); expected.push(("vpslld", "ymm8"));
        a.vpsrld_imm_ymm(9, 5, 20); expected.push(("vpsrld", "ymm9"));
        a.vpslld_imm_xmm(8, 1, 7); expected.push(("vpslld", "xmm8"));
        a.vpsrld_imm_xmm(9, 1, 25); expected.push(("vpsrld", "xmm9"));
        a.vpshufd_ymm(6, 6, 0x4E); expected.push(("vpshufd", "ymm6"));
        a.vpshufd_xmm(2, 2, 0x39); expected.push(("vpshufd", "xmm2"));
        a.vbroadcasti128_ymm(12, Reg::R11, 0); expected.push(("vbroadcasti128", "ymm12"));
        a.vbroadcasti128_ymm(14, Reg::R8, 16); expected.push(("vbroadcasti128", "ymm14"));
        a.vperm2i128_ymm(8, 0, 1, 0x20); expected.push(("vperm2i128", "ymm8"));
        a.vperm2i128_ymm(4, 4, 5, 0x31); expected.push(("vperm2i128", "ymm4"));
        a.vinserti128_ymm(7, 7, 3, 1); expected.push(("vinserti128", "ymm7"));
        a.vpi32_bin_xmm(0xFE, 0, 0, 12); expected.push(("vpaddd", "xmm12"));
        a.vpi32_bin_xmm(0xEF, 3, 3, 0); expected.push(("vpxor", "xmm3"));
        a.vpi32_bin_xmm(0xEB, 1, 8, 9); expected.push(("vpor", "xmm9"));
        a.vmovdqa_rr_ymm(4, 12); expected.push(("vmovdqa", "ymm12"));
        a.vmovdqa_rr_xmm(2, 14); expected.push(("vmovdqa", "xmm14"));
        a.vmovdqu_load_disp_xmm(15, Reg::Rsp, 240); expected.push(("vmovdqu", "xmm15"));
        a.vmovdqu_store_disp_xmm(Reg::Rdi, 48, 3); expected.push(("vmovdqu", "xmm3"));
        a.vzeroupper(); expected.push(("vzeroupper", ""));
        a.ret(); expected.push(("ret", ""));
        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_v09_avx2_ops");
        let insns = disassemble_and_check_clean(&obj, "v09_avx2_ops");
        assert_eq!(insns.len(), expected.len(), "v0.9 AVX2 op count mismatch:\n{}", insns.join("\n"));
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(g.starts_with(exp_mnem), "v0.9 insn #{}: expected `{}`, got `{}`", i, exp_mnem, g);
            if !exp_sub.is_empty() {
                assert!(g.contains(exp_sub), "v0.9 insn #{}: expected `{}` in `{}`", i, exp_sub, g);
            }
        }

        // 2. #7 ISA decoupling matrix across Skylake-SP, Zen2/3 EPYC, and Pure Baseline Scalar!
        let src_crypto = r#"
module m_v09_isa;
fn main() -> i32 effect(pure) {
    arena ws(4096u64) {
        let mut st: MutSlice<u8> = ws.alloc_slice::<u8>(32u64);
        let mut msg: MutSlice<u8> = ws.alloc_slice::<u8>(1024u64);
        let mut k: MutSlice<u8> = ws.alloc_slice::<u8>(32u64);
        let mut n: MutSlice<u8> = ws.alloc_slice::<u8>(12u64);
        let mut aad: MutSlice<u8> = ws.alloc_slice::<u8>(12u64);
        let mut out: MutSlice<u8> = ws.alloc_slice::<u8>(1024u64);
        let mut tag: MutSlice<u8> = ws.alloc_slice::<u8>(16u64);
        let _h: i64 = crypto::sha256_compress(st, msg, 0u64, 2u64);
        let _x: i64 = crypto::chacha20_xor(k, n, 1u32, msg, 0u64, out, 0u64, 1024u64);
        let _a: i64 = crypto::aead_chacha20_poly1305_seal(k, 0u64, n, 0u64, aad, 0u64, 12u64, msg, 0u64, 1024u64, out, 0u64, tag, 0u64);
        let c1: u32 = crc::crc32c_slice(0xFFFFFFFFu32, msg, 0u64, 1024u64);
        let c2: u32 = crc32c_u8(c1, 0xABu8);
        let c3: u32 = crc::crc32_ieee(c2, msg, 0u64, 128u64);
        if c3 == 0u32 { return 1i32; }
    }
    return 0i32;
}
"#;
        let mut mir = compile_to_mir(src_crypto).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O3);

        // (a) Skylake-SP profile: AVX-512 without SHA-NI and without VPCLMUL
        let mut f_skx = CpuFeatures::from_target(CpuTarget::Avx512);
        f_skx.apply_spec("-sha,-vpclmul").unwrap();
        let c_skx = compile_module_x86_with_features(&mir, f_skx, OptLevel::O3).unwrap();
        let d_skx = disassemble_and_check_clean(&emit_elf64_obj(&c_skx), "v09_skx").join("\n");
        assert!(d_skx.contains("zmm"), "Skylake-SP must still use AVX-512 ZMM");
        assert!(!d_skx.contains("sha256rnds2"), "Skylake-SP (-sha) MUST NOT emit sha256rnds2!");
        assert!(!d_skx.contains("vpclmulqdq"), "Skylake-SP (-vpclmul) MUST NOT emit vpclmulqdq!");

        // (b) EPYC Zen 2/3 profile: AVX2 + SHA-NI (unlocks both SHA-NI AND AVX2 4-block ChaCha20!)
        let mut f_epyc = CpuFeatures::from_target(CpuTarget::Avx2);
        f_epyc.apply_spec("+sha").unwrap();
        let c_epyc = compile_module_x86_with_features(&mir, f_epyc, OptLevel::O3).unwrap();
        let d_epyc = disassemble_and_check_clean(&emit_elf64_obj(&c_epyc), "v09_epyc").join("\n");
        assert!(d_epyc.contains("sha256rnds2"), "AVX2 +sha MUST emit hardware SHA-NI sha256rnds2!");
        assert!(d_epyc.contains("vpshufb") && d_epyc.contains("ymm"), "AVX2 MUST emit 256-bit YMM ChaCha20!");
        assert!(!d_epyc.contains("zmm"), "AVX2 MUST NOT emit ZMM instructions!");

        // (c) Pure Baseline x86-64 Scalar profile: ZERO AVX/AVX-512/SHA-NI/PCLMUL/CRC32 instructions!
        let f_sc = CpuFeatures::from_target(CpuTarget::Scalar);
        let c_sc = compile_module_x86_with_features(&mir, f_sc, OptLevel::O3).unwrap();
        let d_sc = disassemble_and_check_clean(&emit_elf64_obj(&c_sc), "v09_scalar").join("\n");
        assert!(!d_sc.contains("crc32"), "Pure --cpu scalar MUST NOT emit SSE4.2 crc32!");
        assert!(!d_sc.contains("pclmulqdq"), "Pure --cpu scalar MUST NOT emit pclmulqdq!");
        assert!(!d_sc.contains("sha256rnds2"), "Pure --cpu scalar MUST NOT emit sha256rnds2!");
        assert!(!d_sc.contains("ymm") && !d_sc.contains("zmm"), "Pure --cpu scalar MUST NOT emit AVX/AVX-512!");

        // 3. #19: Multi-use comparison flag across branches AND CMOV diamonds MUST NOT elide `setcc`!
        let src_issue19 = r#"
module m_issue19;
fn multiuse_branch(n: u64) -> u64 effect(pure) {
    let flag: bool = n < 5u64;
    if flag {}
    if flag { return 1u64; }
    return 0u64;
}
fn multiuse_cmov(a: u64, b: u64) -> u64 effect(pure) {
    let flag: bool = a == b;
    let mut r: u64 = 0u64;
    if flag { r = 10u64; } else { r = 20u64; }
    if flag { r = r +% 5u64; }
    return r;
}
"#;
        for opt in [OptLevel::O0, OptLevel::O2, OptLevel::O3] {
            let mut m19 = compile_to_mir(src_issue19).unwrap();
            prove_module(&mut m19).unwrap();
            optimize_module(&mut m19, opt);
            let c19 = compile_module_x86(&m19, CpuTarget::Avx2, opt).unwrap();
            let insns19 = disassemble_and_check_clean(&emit_elf64_obj(&c19), &format!("v09_i19_{:?}", opt));
            let joined19 = insns19.join("\n");
            assert!(
                joined19.contains("setb") && joined19.contains("sete"),
                "#19 ({:?}): multi-use comparison flags MUST materialize setb + sete (never elided!):\n{}",
                opt, joined19
            );
        }
    }

    #[test]
    fn oracle_verifies_v010_minimalist_encodings_prologue_and_width_exact_inout() {
        use crate::asm_x86::CpuFeatures;
        use crate::lower_x86::compile_module_x86_with_features;

        // 1. Direct objdump decode of every new v0.10 instruction encoder (`cmp_rm64`, `bsf64`, `tzcnt64`,
        //    `prefetcht0_sib`, AVX2/AVX-512 `eq_mask_u8` encoders across low/high regs & r12/r13/rbp/rsp edges).
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();
        a.cmp_rm64(Reg::Rax, Reg::Rbp, -8); expected.push(("cmp", "rax"));
        a.cmp_rm64(Reg::R11, Reg::Rbp, -88); expected.push(("cmp", "r11"));
        a.cmp_rm64(Reg::R14, Reg::R12, 16); expected.push(("cmp", "r14"));
        a.cmp_rm64(Reg::R8, Reg::R13, 0); expected.push(("cmp", "r8"));
        a.bsf64(Reg::Rax, Reg::Rdi); expected.push(("bsf", "rax"));
        a.bsf64(Reg::R12, Reg::R15); expected.push(("bsf", "r12"));
        a.tzcnt64(Reg::Rax, Reg::Rdi); expected.push(("tzcnt", "rax"));
        a.tzcnt64(Reg::R13, Reg::R14); expected.push(("tzcnt", "r13"));
        a.prefetcht0_sib(Reg::Rdi, Reg::Rsi); expected.push(("prefetcht0", "rdi"));
        a.prefetcht0_sib(Reg::R12, Reg::R13); expected.push(("prefetcht0", "r12"));
        a.prefetcht0_sib(Reg::Rbp, Reg::Rax); expected.push(("prefetcht0", "rbp"));
        a.vpbroadcastb_zmm_r32(1, Reg::Rax); expected.push(("vpbroadcastb", "zmm1"));
        a.vpbroadcastb_zmm_r32(25, Reg::R11); expected.push(("vpbroadcastb", "zmm25"));
        a.vpcmpeqb_k_zmm_rr(1, 0, 1); expected.push(("vpcmpeqb", "k1"));
        a.vpcmpeqb_k_zmm_rr(3, 24, 25); expected.push(("vpcmpeqb", "k3"));
        a.kmovq_rk(Reg::Rax, 1); expected.push(("kmovq", "k1"));
        a.kmovq_rk(Reg::R14, 3); expected.push(("kmovq", "r14"));
        a.vpbroadcastb_ymm_xmm(2, 0); expected.push(("vpbroadcastb", "ymm2"));
        a.vpbroadcastb_ymm_xmm(10, 9); expected.push(("vpbroadcastb", "ymm10"));
        a.vpcmpeqb_ymm_rr(0, 0, 2); expected.push(("vpcmpeqb", "ymm0"));
        a.vpcmpeqb_ymm_rr(11, 8, 10); expected.push(("vpcmpeqb", "ymm11"));
        a.vpmovmskb_r32_ymm(Reg::Rax, 0); expected.push(("vpmovmskb", "eax"));
        a.vpmovmskb_r32_ymm(Reg::R10, 11); expected.push(("vpmovmskb", "r10d"));
        a.vzeroupper(); expected.push(("vzeroupper", ""));
        a.ret(); expected.push(("ret", ""));
        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_v010_ops");
        let insns = disassemble_and_check_clean(&obj, "v010_ops");
        assert_eq!(insns.len(), expected.len(), "v0.10 op count mismatch:\n{}", insns.join("\n"));
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(g.starts_with(exp_mnem), "v0.10 insn #{}: expected `{}`, got `{}`", i, exp_mnem, g);
            if !exp_sub.is_empty() {
                assert!(g.contains(exp_sub), "v0.10 insn #{}: expected `{}` in `{}`", i, exp_sub, g);
            }
        }

        // 2. P-06 ISA lowering (`simd::eq_mask_u8`, `bit::ctz64`, `mem::prefetch_r0`) + P-05 (`cmp_rm64`) +
        //    A4 (width-exact `inout i32` `dword ptr` store) + A12 (`STB_LOCAL` vs `STB_GLOBAL` in ET_REL)!
        let src_v010 = r#"
module m_v010_oracle;
fn private_scan(buf: Slice<u8>, off: u64, needle: u8) -> u64 effect(pure)
    requires(off + 64 <= buf.len)
{
    mem::prefetch_r0(buf, off);
    let m: u64 = simd::eq_mask_u8(buf, off, needle);
    return bit::ctz64(m);
}
@verify(checked)
fn checked_load(buf: Slice<u64>, idx: u64) -> u64 effect(pure) {
    return buf[idx];
}
@export("inc_i32_exact")
fn inc_i32_exact(x: inout i32) -> i32 effect(pure) {
    x = x +% 1i32;
    return x;
}
fn main() -> i32 effect(pure) { return 0i32; }
"#;
        let mut mir = compile_to_mir(src_v010).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O3);

        // AVX-512 profile: ZMM vpbroadcastb + vpcmpeqb k1 + kmovq + tzcnt + prefetcht0 + cmp_rm64 + dword ptr!
        let c512 = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Avx512), OptLevel::O3).unwrap();
        let obj512 = emit_elf64_obj(&c512);
        let d512 = disassemble_and_check_clean(&obj512, "v010_avx512").join("\n");
        assert!(d512.contains("vpbroadcastb") && d512.contains("zmm"), "AVX-512 must emit zmm vpbroadcastb:\n{}", d512);
        assert!(d512.contains("vpcmpeqb") && d512.contains("kmovq"), "AVX-512 must emit vpcmpeqb+kmovq:\n{}", d512);
        assert!(d512.contains("tzcnt"), "AVX-512 (bmi1) must emit tzcnt:\n{}", d512);
        assert!(d512.contains("prefetcht0"), "must emit prefetcht0:\n{}", d512);
        assert!(d512.contains("cmp") && d512.contains("qword ptr [rbp -"), "P-05 must emit compact cmp_rm64:\n{}", d512);
        assert!(d512.contains("dword ptr ["), "A4 width-exact inout i32 must emit 32-bit dword ptr access:\n{}", d512);

        // AVX2 profile: YMM vpbroadcastb + vpcmpeqb + vpmovmskb + tzcnt, ZERO zmm!
        let c2 = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Avx2), OptLevel::O3).unwrap();
        let d2 = disassemble_and_check_clean(&emit_elf64_obj(&c2), "v010_avx2").join("\n");
        assert!(d2.contains("vpbroadcastb") && d2.contains("vpmovmskb") && d2.contains("ymm"), "AVX2 must emit ymm vpmovmskb:\n{}", d2);
        assert!(!d2.contains("zmm"), "AVX2 must not emit zmm:\n{}", d2);

        // Pure Scalar profile: bsf (ZERO tzcnt, ZERO ymm/zmm) + prefetcht0!
        let csc = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Scalar), OptLevel::O3).unwrap();
        let dsc = disassemble_and_check_clean(&emit_elf64_obj(&csc), "v010_scalar").join("\n");
        assert!(dsc.contains("bsf"), "Pure scalar must emit bsf for ctz64:\n{}", dsc);
        assert!(!dsc.contains("tzcnt") && !dsc.contains("ymm") && !dsc.contains("zmm"), "Pure scalar must not emit tzcnt/ymm/zmm:\n{}", dsc);
    }

    #[test]
    fn oracle_verifies_v011_x86_013_vector_regalloc_licm_cmp_dispatch_and_dwarf_line() {
        use crate::asm_x86::CpuFeatures;
        use crate::elf64::{emit_elf64_exec_full_opts, emit_elf64_obj_opts};
        use crate::lower_x86::compile_module_x86_with_features;

        // 1. Exact byte-encoding oracle for every new v0.11 x86-64/AVX2/AVX-512 instruction + CPUID/XGETBV probe!
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();
        a.sqrtsd(4, 15); expected.push(("sqrtsd", "xmm4"));
        a.cpuid(); expected.push(("cpuid", ""));
        a.xgetbv(); expected.push(("xgetbv", ""));
        a.vmovaps_rr_zmm(28, 17); expected.push(("vmovaps", "zmm28"));
        a.vmovapd_masked_zmm(29, 18, 1); expected.push(("vmovapd", "zmm29"));
        a.vbroadcastsd_zmm(24, 5); expected.push(("vbroadcastsd", "zmm24"));
        a.vpd_bin_zmm(0x58, 25, 24, 19); expected.push(("vaddpd", "zmm25"));
        a.vfmadd231pd_zmm(26, 24, 25); expected.push(("vfmadd231pd", "zmm26"));
        a.vsqrtpd_zmm(27, 26); expected.push(("vsqrtpd", "zmm27"));
        a.vcmppd_k_zmm(2, 24, 25, 0x0E); expected.push(("vcmp", "k2"));
        a.vbroadcastsd_ymm(6, 5); expected.push(("vbroadcastsd", "ymm6"));
        a.vpd_bin_ymm(0x59, 7, 6, 8); expected.push(("vmulpd", "ymm7"));
        a.vfmadd231pd_ymm(9, 6, 7); expected.push(("vfmadd231pd", "ymm9"));
        a.vsqrtpd_ymm(10, 9); expected.push(("vsqrtpd", "ymm10"));
        a.vcmpps_ymm(11, 6, 7, 0x01); expected.push(("vcmp", "ymm11"));
        a.vmovmskps_ymm(Reg::Rax, 11); expected.push(("vmovmskps", "eax"));
        a.vcmppd_ymm(12, 6, 7, 0x0D); expected.push(("vcmp", "ymm12"));
        a.vmovmskpd_ymm(Reg::R10, 12); expected.push(("vmovmskpd", "r10d"));
        a.vpmovzxbd_ymm(2, 2); expected.push(("vpmovzxbd", "ymm2"));
        a.vpmovzxbq_ymm(3, 2); expected.push(("vpmovzxbq", "ymm3"));
        a.vpcmpeqd_ymm(4, 2, 3); expected.push(("vpcmpeqd", "ymm4"));
        a.vpcmpeqq_ymm(5, 2, 3); expected.push(("vpcmpeqq", "ymm5"));
        a.vblendvps_ymm(6, 7, 8, 2); expected.push(("vblendvps", "ymm6"));
        a.vblendvpd_ymm(6, 7, 8, 2); expected.push(("vblendvpd", "ymm6"));
        a.hsum_f64_ymm(1, 9, 2);
        a.hmax_f64_ymm(1, 9, 2);
        a.hsum_f64_zmm(1, 26, 2, 3);
        a.hmax_f64_zmm(1, 26, 2, 3);
        a.emit_runtime_cpuid_probe();
        a.vzeroupper();
        a.ret();
        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_v011_ops");
        let insns = disassemble_and_check_clean(&obj, "v011_ops");
        assert!(insns.len() > expected.len());
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(g.starts_with(exp_mnem), "v0.11 insn #{}: expected `{}`, got `{}`", i, exp_mnem, g);
            if !exp_sub.is_empty() {
                assert!(g.contains(exp_sub), "v0.11 insn #{}: expected `{}` in `{}`", i, exp_sub, g);
            }
        }
        let all_d = insns.join("\n");
        assert!(all_d.contains("cpuid") && all_d.contains("xgetbv") && all_d.contains("vunpckhpd"));

        // 2. #47 Regression: BOTH CMOV-folded AND non-CMOV empty `if`/`else` merge preheader before a `while` loop!
        let src_47 = r#"
module m_issue47;
fn hash_after_branch(flag: u64, n: u64, out: inout MutSlice<u64>) -> u64
    effect(pure)
    requires(out.len >= 1)
{
    let mut h: u64 = 1u64;
    if flag == 0u64 {
        out[0u64] = 10u64;
        h = 10u64;
    } else {
        out[0u64] = 20u64;
        h = 20u64;
    }
    let mut i: u64 = 0u64;
    while i < n {
        h = (h ^ i) *% 0x517CC1B727220A95u64;
        i = i +% 1u64;
    }
    return h;
}
"#;
        let mut mir47 = compile_to_mir(src_47).unwrap();
        prove_module(&mut mir47).unwrap();
        optimize_module(&mut mir47, OptLevel::O3);
        let c47 = compile_module_x86(&mir47, CpuTarget::Avx2, OptLevel::O3).unwrap();
        let d47 = disassemble_and_check_clean(&emit_elf64_obj(&c47), "issue47").join("\n");
        assert!(
            d47.contains("movabs") && d47.contains("517cc1b727220a95"),
            "#47 LICM must emit reachable movabs 0x517CC1B727220A95 in non-CMOV empty if-merge preheader:\n{}",
            d47
        );

        // 3. Zero-spill vector register allocation (`X86-013`): AVX-512 12x32 (`24` ZMM accumulators!)
        //    AND AVX2 4x8 (`f64`, `8` YMM accumulators!) MUST have 0 `[rbp-` stack spills inside the K-loop!
        let src_gemm_zmm = r#"
module m_gemm_zmm;
fn kernel_12x32(
    a: Slice<f32>, b: Slice<f32>, c: inout MutSlice<f32>, kc: u64
) -> void
    effect(pure)
    requires(kc <= 1024)
    requires(a.len >= kc * 12)
    requires(b.len >= kc * 32)
    requires(c.len >= 384)
{
    let mut c00: v16f32 = simd::load::<v16f32>(c, 0u64);   let mut c01: v16f32 = simd::load::<v16f32>(c, 16u64);
    let mut c10: v16f32 = simd::load::<v16f32>(c, 32u64);  let mut c11: v16f32 = simd::load::<v16f32>(c, 48u64);
    let mut c20: v16f32 = simd::load::<v16f32>(c, 64u64);  let mut c21: v16f32 = simd::load::<v16f32>(c, 80u64);
    let mut c30: v16f32 = simd::load::<v16f32>(c, 96u64);  let mut c31: v16f32 = simd::load::<v16f32>(c, 112u64);
    let mut c40: v16f32 = simd::load::<v16f32>(c, 128u64); let mut c41: v16f32 = simd::load::<v16f32>(c, 144u64);
    let mut c50: v16f32 = simd::load::<v16f32>(c, 160u64); let mut c51: v16f32 = simd::load::<v16f32>(c, 176u64);
    let mut c60: v16f32 = simd::load::<v16f32>(c, 192u64); let mut c61: v16f32 = simd::load::<v16f32>(c, 208u64);
    let mut c70: v16f32 = simd::load::<v16f32>(c, 224u64); let mut c71: v16f32 = simd::load::<v16f32>(c, 240u64);
    let mut c80: v16f32 = simd::load::<v16f32>(c, 256u64); let mut c81: v16f32 = simd::load::<v16f32>(c, 272u64);
    let mut c90: v16f32 = simd::load::<v16f32>(c, 288u64); let mut c91: v16f32 = simd::load::<v16f32>(c, 304u64);
    let mut ca0: v16f32 = simd::load::<v16f32>(c, 320u64); let mut ca1: v16f32 = simd::load::<v16f32>(c, 336u64);
    let mut cb0: v16f32 = simd::load::<v16f32>(c, 352u64); let mut cb1: v16f32 = simd::load::<v16f32>(c, 368u64);
    for p in 0..kc {
        let pa: u64 = p * 12u64;
        let pb: u64 = p * 32u64;
        let b0: v16f32 = simd::load::<v16f32>(b, pb);
        let b1: v16f32 = simd::load::<v16f32>(b, pb +% 16u64);
        let mut av: v16f32 = simd::broadcast::<v16f32>(a[pa +% 0u64]);
        c00 = simd::fma(av, b0, c00); c01 = simd::fma(av, b1, c01);
        av = simd::broadcast::<v16f32>(a[pa +% 1u64]);
        c10 = simd::fma(av, b0, c10); c11 = simd::fma(av, b1, c11);
        av = simd::broadcast::<v16f32>(a[pa +% 2u64]);
        c20 = simd::fma(av, b0, c20); c21 = simd::fma(av, b1, c21);
        av = simd::broadcast::<v16f32>(a[pa +% 3u64]);
        c30 = simd::fma(av, b0, c30); c31 = simd::fma(av, b1, c31);
        av = simd::broadcast::<v16f32>(a[pa +% 4u64]);
        c40 = simd::fma(av, b0, c40); c41 = simd::fma(av, b1, c41);
        av = simd::broadcast::<v16f32>(a[pa +% 5u64]);
        c50 = simd::fma(av, b0, c50); c51 = simd::fma(av, b1, c51);
        av = simd::broadcast::<v16f32>(a[pa +% 6u64]);
        c60 = simd::fma(av, b0, c60); c61 = simd::fma(av, b1, c61);
        av = simd::broadcast::<v16f32>(a[pa +% 7u64]);
        c70 = simd::fma(av, b0, c70); c71 = simd::fma(av, b1, c71);
        av = simd::broadcast::<v16f32>(a[pa +% 8u64]);
        c80 = simd::fma(av, b0, c80); c81 = simd::fma(av, b1, c81);
        av = simd::broadcast::<v16f32>(a[pa +% 9u64]);
        c90 = simd::fma(av, b0, c90); c91 = simd::fma(av, b1, c91);
        av = simd::broadcast::<v16f32>(a[pa +% 10u64]);
        ca0 = simd::fma(av, b0, ca0); ca1 = simd::fma(av, b1, ca1);
        av = simd::broadcast::<v16f32>(a[pa +% 11u64]);
        cb0 = simd::fma(av, b0, cb0); cb1 = simd::fma(av, b1, cb1);
    }
    simd::store(c, 0u64, c00);   simd::store(c, 16u64, c01);
    simd::store(c, 32u64, c10);  simd::store(c, 48u64, c11);
    simd::store(c, 64u64, c20);  simd::store(c, 80u64, c21);
    simd::store(c, 96u64, c30);  simd::store(c, 112u64, c31);
    simd::store(c, 128u64, c40); simd::store(c, 144u64, c41);
    simd::store(c, 160u64, c50); simd::store(c, 176u64, c51);
    simd::store(c, 192u64, c60); simd::store(c, 208u64, c61);
    simd::store(c, 224u64, c70); simd::store(c, 240u64, c71);
    simd::store(c, 256u64, c80); simd::store(c, 272u64, c81);
    simd::store(c, 288u64, c90); simd::store(c, 304u64, c91);
    simd::store(c, 320u64, ca0); simd::store(c, 336u64, ca1);
    simd::store(c, 352u64, cb0); simd::store(c, 368u64, cb1);
}
"#;
        let mut mir_z = compile_to_mir(src_gemm_zmm).unwrap();
        prove_module(&mut mir_z).unwrap();
        optimize_module(&mut mir_z, OptLevel::O3);
        let cz = compile_module_x86(&mir_z, CpuTarget::Avx512, OptLevel::O3).unwrap();
        let dz = disassemble_and_check_clean(&emit_elf64_obj(&cz), "gemm_zmm_12x32");
        let fma_count = dz.iter().filter(|l| l.starts_with("vfmadd231ps")).count();
        let zmm_spills = dz.iter().filter(|l| l.contains("zmm") && (l.contains("[rbp -") || l.contains("[rbp-"))).count();
        assert_eq!(fma_count, 24, "12x32 ZMM GEMM must emit 24 vfmadd231ps:\n{}", dz.join("\n"));
        assert_eq!(zmm_spills, 0, "12x32 ZMM GEMM MUST have 0 ZMM stack spills:\n{}", dz.join("\n"));
        assert!(dz.iter().any(|l| l.contains("zmm31")), "12x32 ZMM GEMM must utilize upper zmm16..zmm31:\n{}", dz.join("\n"));

        // 4. #37 AVX2 compares + #38 sqrtss/sqrtsd + AVX2 f64 4x8 zero-spill GEMM!
        let src_avx2 = r#"
module m_avx2_v011;
fn cmp_and_sqrt(a: Slice<f32>, b: Slice<f32>, c: Slice<f64>, d: Slice<f64>) -> u64
    effect(pure)
    requires(a.len >= 8) requires(b.len >= 8) requires(c.len >= 4) requires(d.len >= 4)
{
    let va: v8f32 = simd::load::<v8f32>(a, 0u64);
    let vb: v8f32 = simd::load::<v8f32>(b, 0u64);
    let m1: u64 = va < vb;
    let m2: u64 = va > vb;
    let vc: v4f64 = simd::load::<v4f64>(c, 0u64);
    let vd: v4f64 = simd::load::<v4f64>(d, 0u64);
    let m3: u64 = vc >= vd;
    let m4: u64 = vc != vd;
    let s1: f32 = intrinsic::sqrt_f32(a[0u64]);
    let s2: f64 = intrinsic::sqrt_f64(c[0u64]);
    let sel: v4f64 = simd::select(m3, vc, vd);
    let s3: f64 = simd::hsum(sel);
    return m1 +% m2 +% m3 +% m4 +% (s1 as u64) +% (s2 as u64) +% (s3 as u64);
}
"#;
        let mut mir_a2 = compile_to_mir(src_avx2).unwrap();
        prove_module(&mut mir_a2).unwrap();
        optimize_module(&mut mir_a2, OptLevel::O3);
        let ca2 = compile_module_x86(&mir_a2, CpuTarget::Avx2, OptLevel::O3).unwrap();
        let da2 = disassemble_and_check_clean(&emit_elf64_obj(&ca2), "avx2_cmp_sqrt").join("\n");
        assert!(da2.contains("vcmp") && da2.contains("vmovmskps") && da2.contains("vmovmskpd"), "#37 AVX2 compares missing:\n{}", da2);
        assert!(da2.contains("sqrtss") && da2.contains("sqrtsd"), "#38 hardware sqrtss/sqrtsd missing:\n{}", da2);
        assert!(da2.contains("vblendvpd"), "AVX2 SimdSelect vblendvpd missing:\n{}", da2);
        assert!(!da2.contains("zmm"), "AVX2 target must not emit zmm:\n{}", da2);

        // 5. #7 `--cpu dispatch` single portable binary + #9 `--debug-info` DWARF v4 `.debug_line`!
        let src_disp = r#"
module m_disp;
fn dot_dispatch(a: Slice<f32>, b: Slice<f32>) -> f32
    effect(pure)
    requires(a.len >= 16) requires(b.len >= 16)
{
    let caps: u64 = cpu::runtime_caps();
    if (caps & 2u64) != 0u64 {
        let va: v16f32 = simd::load::<v16f32>(a, 0u64);
        let vb: v16f32 = simd::load::<v16f32>(b, 0u64);
        return simd::hsum(va * vb);
    }
    if (caps & 1u64) != 0u64 {
        let va: v8f32 = simd::load::<v8f32>(a, 0u64);
        let vb: v8f32 = simd::load::<v8f32>(b, 0u64);
        return simd::hsum(va * vb);
    }
    return a[0u64] * b[0u64];
}
fn main() -> i32 effect(pure) {
    let c: u64 = cpu::runtime_caps();
    return (c & 1u64) as i32;
}
"#;
        let mut mir_d = compile_to_mir(src_disp).unwrap();
        prove_module(&mut mir_d).unwrap();
        optimize_module(&mut mir_d, OptLevel::O3);
        let mut cd = compile_module_x86_with_features(&mir_d, CpuFeatures::dispatch(), OptLevel::O3).unwrap();
        cd.source_files = vec!["dispatch_test.rsn".to_string()];
        assert!(!cd.line_entries.is_empty(), "#9 line_entries must be populated");

        let obj_dbg = emit_elf64_obj_opts(&cd, true);
        let d_disp = disassemble_and_check_clean(&obj_dbg, "disp_obj").join("\n");
        assert!(d_disp.contains("cpuid") && d_disp.contains("xgetbv"), "#7 dispatch must emit cpuid+xgetbv:\n{}", d_disp);
        assert!(d_disp.contains("zmm") && d_disp.contains("ymm"), "#7 dispatch must lower both zmm & ymm paths:\n{}", d_disp);

        let exec_dbg = emit_elf64_exec_full_opts(&cd, true, true).unwrap();
        assert!(exec_dbg.windows(11).any(|w| w == b".debug_line"), "#9 ET_EXEC missing .debug_line");
        assert!(obj_dbg.windows(11).any(|w| w == b".debug_line"), "#9 ET_REL missing .debug_line");
        assert!(obj_dbg.windows(16).any(|w| w == b".rela.debug_line"), "#9 ET_REL missing .rela.debug_line");

        // Verify DWARF v4 `.debug_line` parses cleanly via system DWARF decoder (`dwarfdump` on macOS / `objdump` on GNU Linux)!
        let objdump = find_objdump();
        for (bytes, ext, tag) in [(&exec_dbg, "elf", "dbg_exec"), (&obj_dbg, "o", "dbg_obj")] {
            let p = temp_path(tag, ext);
            fs::write(&p, bytes).unwrap();
            let out = if let Ok(o) = Command::new("dwarfdump").args(["--debug-line"]).arg(&p).output() {
                if o.status.success() { o } else {
                    Command::new(&objdump).args(["--dwarf=decodedline"]).arg(&p).output().unwrap()
                }
            } else {
                Command::new(&objdump).args(["--dwarf=decodedline"]).arg(&p).output().unwrap()
            };
            let _ = fs::remove_file(&p);
            let s = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
            assert!(out.status.success(), "DWARF .debug_line decoder failed on {}: {}", tag, s);
            assert!(
                s.contains("dispatch_test.rsn") && !s.contains("error:") && !s.contains("warning:"),
                "DWARF v4 .debug_line ({}) must decode cleanly with `dispatch_test.rsn`:\n{}",
                tag, s
            );
        }
    }

    #[test]
    fn oracle_verifies_quake3_fast_inv_sqrt_movd_movq_no_sqrt_div() {
        use crate::asm_x86::CpuFeatures;
        use crate::lower_x86::compile_module_x86_with_features;
        let src = r#"
module m_quake3;
fn q_rsqrt_f32(x: f32) -> f32 effect(pure) {
    let x2: f32 = x * 0.5f32;
    let i: u32 = bit::f32_to_bits(x);
    let j: u32 = 0x5f3759dfu32 -% (i >> 1u32);
    let mut y: f32 = bit::bits_to_f32(j);
    y = y * (1.5f32 - (x2 * y * y));
    return y;
}
fn q_rsqrt_f64(x: f64) -> f64 effect(pure) {
    let x2: f64 = x * 0.5;
    let i: u64 = bit::f64_to_bits(x);
    let j: u64 = 0x5fe6eb50c7b537a9u64 -% (i >> 1u64);
    let mut y: f64 = bit::bits_to_f64(j);
    y = y * (1.5 - (x2 * y * y));
    return y;
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        prove_module(&mut mir).unwrap();
        optimize_module(&mut mir, OptLevel::O3);
        for (tag, feat) in [
            ("quake3_scalar", CpuFeatures::from_target(CpuTarget::Scalar)),
            ("quake3_avx2", CpuFeatures::from_target(CpuTarget::Avx2)),
            ("quake3_avx512", CpuFeatures::from_target(CpuTarget::Avx512)),
        ] {
            let cm = compile_module_x86_with_features(&mir, feat, OptLevel::O3).unwrap();
            let obj = emit_elf64_obj(&cm);
            let dis = disassemble_and_check_clean(&obj, tag).join("\n");
            assert!(dis.contains("movd"), "{} missing movd:\n{}", tag, dis);
            assert!(dis.contains("movq"), "{} missing movq:\n{}", tag, dis);
            assert!(dis.contains("5f3759df"), "{} missing Quake III 0x5f3759df magic:\n{}", tag, dis);
            assert!(dis.contains("5fe6eb50c7b537a9"), "{} missing 64-bit 0x5fe6eb50c7b537a9 magic:\n{}", tag, dis);
            assert!(
                !dis.contains("sqrtss") && !dis.contains("sqrtsd") && !dis.contains("divss") && !dis.contains("divsd"),
                "{} must NOT emit sqrt/div in Quake III Q_rsqrt:\n{}",
                tag, dis
            );
        }
    }

    #[test]
    fn oracle_verifies_v012_rodata_align64_and_complex_fma() {
        use crate::asm_x86::CpuFeatures;
        use crate::lower_x86::compile_module_x86_with_features;

        // 1. Decode new Wave-13 v0.12 complex FMA & rsqrtss encoders
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();
        a.vfmaddsub231ps_ymm(4, 5, 6); expected.push(("vfmaddsub231ps", "ymm6"));
        a.vfmaddsub231pd_ymm(8, 9, 10); expected.push(("vfmaddsub231pd", "ymm10"));
        a.vfmaddsub231ps_zmm(16, 17, 18); expected.push(("vfmaddsub231ps", "zmm18"));
        a.vfmaddsub231pd_zmm(20, 21, 22); expected.push(("vfmaddsub231pd", "zmm22"));
        a.rsqrtss(0, 1); expected.push(("rsqrtss", "xmm1"));
        a.vzeroupper(); expected.push(("vzeroupper", ""));
        a.ret(); expected.push(("ret", ""));
        a.finalize().unwrap();
        let obj_ops = wrap_asm_as_obj(a, "oracle_v012_ops");
        let insns = disassemble_and_check_clean(&obj_ops, "v012_ops");
        assert_eq!(insns.len(), expected.len(), "v0.12 op count mismatch:\n{}", insns.join("\n"));
        for (i, ((exp_mnem, exp_sub), got)) in expected.iter().zip(insns.iter()).enumerate() {
            let g = norm_ws(got);
            assert!(g.starts_with(exp_mnem), "v0.12 insn #{}: expected `{}`, got `{}`", i, exp_mnem, g);
            if !exp_sub.is_empty() {
                assert!(g.contains(exp_sub), "v0.12 insn #{}: expected `{}` in `{}`", i, exp_sub, g);
            }
        }

        // 2. #39: 64-byte aligned `.rodata` numeric const slices in both ET_EXEC and ET_REL + vmovaps/vmovapd
        let src = r#"
module m_v012_rodata;
const TAB_F32: Slice<f32> = [0.0f32, 0.5f32, 1.0f32, 1.5f32, 2.0f32, 2.5f32, 3.0f32, 3.5f32, 4.0f32, 4.5f32, 5.0f32, 5.5f32, 6.0f32, 6.5f32, 7.0f32, 7.5f32];
const TAB_F64: Slice<f64> = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0];
fn sum_tables() -> f64 effect(pure) {
    let v: v16f32 = simd::load::<v16f32>(TAB_F32, 0u64);
    let w: v8f64 = simd::load::<v8f64>(TAB_F64, 0u64);
    return (simd::hsum(v) as f64) + simd::hsum(w);
}
fn main() -> i32 effect(pure) {
    let s: f64 = sum_tables();
    if s > 90.0 { return 0i32; }
    return 1i32;
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        let ps = prove_module(&mut mir).unwrap();
        assert_eq!(ps.unproven_ops, 0, "#39 const numeric slices must prove 0 unproven ops");
        assert!(ps.aligned64_ops >= 2, "#39 const numeric slices must prove Aligned64 for SIMD loads");
        optimize_module(&mut mir, OptLevel::O3);
        let cm = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Avx512), OptLevel::O3).unwrap();
        assert!(!cm.rodata.is_empty(), "#39 .rodata must hold numeric table bytes");
        assert!(!cm.rodata_offsets.is_empty(), "#39 .rodata_offsets must be populated");
        assert!(cm.rodata_offsets.iter().all(|&off| off % 64 == 0), "#39 numeric rodata entries must be 64B aligned: {:?}", cm.rodata_offsets);
        let exec = emit_elf64_exec(&cm).unwrap();
        assert_eq!(&exec[0..4], b"\x7fELF");
        let obj = emit_elf64_obj(&cm);
        let dis = disassemble_and_check_clean(&obj, "v012_rodata").join("\n");
        assert!(dis.contains("vmovaps") || dis.contains("vmovups"), "#39 AVX-512 load from .rodata missing:\n{}", dis);
    }

    #[test]
    fn oracle_verifies_v013_atomics_threads_f16c_vnni_bf16() {
        use crate::asm_x86::CpuFeatures;
        use crate::lower_x86::compile_module_x86_with_features;

        // 1. Decode new Wave-14 v0.13 atomics + F16C + AVX512_VNNI + AVX512_BF16 encoders
        let mut a = X86Asm::new();
        let mut expected: Vec<(&'static str, &'static str)> = Vec::new();
        a.mfence(); expected.push(("mfence", ""));
        a.pause(); expected.push(("pause", ""));
        a.lock_xadd_m32(Reg::R8, 0, Reg::Rax); expected.push(("lock xadd", "eax"));
        a.lock_xadd_m64(Reg::R8, 8, Reg::Rax); expected.push(("lock xadd", "rax"));
        a.lock_cmpxchg_m32(Reg::R8, 0, Reg::Rcx); expected.push(("lock cmpxchg", "ecx"));
        a.lock_cmpxchg_m64(Reg::R8, 16, Reg::Rcx); expected.push(("lock cmpxchg", "rcx"));
        a.vcvtph2ps_ymm_xmm(4, 5); expected.push(("vcvtph2ps", "ymm4"));
        a.vcvtps2ph_xmm_ymm(6, 7, 0); expected.push(("vcvtps2ph", "ymm7"));
        a.vpdpbusd_zmm(16, 17, 18); expected.push(("vpdpbusd", "zmm18"));
        a.vdpbf16ps_zmm(20, 21, 22); expected.push(("vdpbf16ps", "zmm22"));
        a.vzeroupper(); expected.push(("vzeroupper", ""));
        a.ret(); expected.push(("ret", ""));
        a.finalize().unwrap();
        let obj_ops = wrap_asm_as_obj(a, "oracle_v013_ops");
        let insns = disassemble_and_check_clean(&obj_ops, "v013_ops");
        let joined_ops = insns.join("\n");
        for tok in ["mfence", "pause", "lock", "xadd", "cmpxchg", "vcvtph2ps", "vcvtps2ph", "vpdpbusd", "vdpbf16ps", "vzeroupper", "ret"] {
            assert!(joined_ops.contains(tok), "v0.13 disasm missing `{}`:\n{}", tok, joined_ops);
        }
        let lock_cnt = insns.iter().filter(|l| l.contains("lock")).count();
        assert_eq!(lock_cnt, 4, "expected 4 lock prefixes (2 xadd + 2 cmpxchg), got {}:\n{}", lock_cnt, joined_ops);

        // 2. Full module lowering of atomic::* + os::futex_* + os::thread_spawn_raw/exit + extended CPUID
        let src = r#"
module m_v013_sync;
fn main() -> i32 effect(io) {
    let caps: u64 = cpu::runtime_caps();
    arena ws(16384u64) {
        let mut st: MutSlice<u8> = ws.alloc_slice::<u8>(8192u64);
        let mut tid: MutSlice<u32> = ws.alloc_slice::<u32>(4u64);
        let mut ctr: MutSlice<u64> = ws.alloc_slice::<u64>(4u64);
        atomic::store_u64(ctr, 0u64, 10u64);
        let old: u64 = atomic::fetch_add_u64(ctr, 0u64, 5u64);
        let prev: u64 = atomic::cas_u64(ctr, 0u64, 15u64, 42u64);
        let v: u64 = atomic::load_u64(ctr, 0u64);
        atomic::fence();
        let _fw: i64 = os::futex_wait(tid, 0u64, 1u32, 10u64);
        let _fk: i64 = os::futex_wake(tid, 0u64, 1u32);
        let t: i64 = os::thread_spawn_raw(st, tid);
        if t == 0i64 { os::thread_exit(0i32); }
        if old == 10u64 && prev == 15u64 && v == 42u64 && (caps & 1u64) <= 1u64 { return 0i32; }
    }
    return 1i32;
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        let ps = prove_module(&mut mir).unwrap();
        assert_eq!(ps.unproven_ops, 0, "#8 atomic+thread module must prove 0 unproven ops");
        optimize_module(&mut mir, OptLevel::O3);
        let cm = compile_module_x86_with_features(&mir, CpuFeatures::dispatch(), OptLevel::O3).unwrap();
        let exec = emit_elf64_exec(&cm).unwrap();
        assert_eq!(&exec[0..4], b"\x7fELF");
        let obj = emit_elf64_obj(&cm);
        let dis = disassemble_and_check_clean(&obj, "v013_sync").join("\n");
        assert!(dis.contains("lock") && dis.contains("xadd"), "missing lock xadd:\n{}", dis);
        assert!(dis.contains("cmpxchg"), "missing lock cmpxchg:\n{}", dis);
        assert!(dis.contains("mfence"), "missing mfence:\n{}", dis);
        assert!(dis.contains("syscall"), "missing SYS_clone/SYS_futex/SYS_exit:\n{}", dis);
        assert!(dis.contains("cpuid"), "missing extended CPUID:\n{}", dis);
    }

    #[test]
    fn oracle_verifies_v120_wave23_aesni_vaes_vpclmul_and_scalar_hygiene() {
        use crate::asm_x86::CpuFeatures;
        use crate::elf64::emit_elf64_obj;
        use crate::lower_x86::compile_module_x86_with_features;

        // 1. Exact byte-encoding oracle for Wave-23 (#7) AES-NI + 4-block VAES + PCLMUL/VPCLMUL instructions
        let mut a = X86Asm::new();
        a.aesenc_xmm(0, 1);
        a.aesenclast_xmm(2, 3);
        a.aeskeygenassist_xmm(4, 5, 0x01);
        a.vaesenc_zmm(0, 0, 1);
        a.vaesenclast_zmm(2, 2, 3);
        a.pclmulqdq_xmm(4, 7, 0x01);
        a.vpclmulqdq_zmm(0, 0, 1, 0x00);
        a.por_xmm(0, 2);
        a.psllq_imm_xmm(0, 1);
        a.psrlq_imm_xmm(4, 63);
        a.vzeroupper();
        a.ret();
        a.finalize().unwrap();
        let obj = wrap_asm_as_obj(a, "oracle_v120_aes");
        let dis = disassemble_and_check_clean(&obj, "v120_aes").join("\n");
        for tok in ["aesenc", "aesenclast", "aeskeygenassist", "vaesenc", "vaesenclast", "pclmulqdq", "vpclmulqdq", "psllq", "psrlq"] {
            assert!(dis.contains(tok), "Wave-23 disasm missing `{}`:\n{}", tok, dis);
        }

        // 2. End-to-end ISA hygiene across scalar / avx2 / avx512 / dispatch
        let src = r#"
module m_v120_aes;
@verify(checked)
fn test_ops() -> i64 effect(pure) {
    arena a(4096u64) {
        let mut st: MutSlice<u8> = a.alloc_slice::<u8>(64u64);
        let mut rk: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        let mut rk2: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        let _r0: i64 = crypto::aes_keygen(rk, 0u64, rk2, 0u64, 1u8);
        let _r1: i64 = crypto::aes_enc(st, 0u64, rk2, 0u64);
        let _r2: i64 = crypto::aes_enc_last(st, 0u64, rk2, 0u64);
        let _r3: i64 = crypto::vaes_enc4(st, 0u64, rk2, 0u64);
        let _r4: i64 = crypto::vaes_enc4_last(st, 0u64, rk2, 0u64);
        let _r5: i64 = crypto::ghash_mul(st, 0u64, rk2, 0u64);
        return _r0 +% _r1 +% _r2 +% _r3 +% _r4 +% _r5;
    }
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        let ps = prove_module(&mut mir).unwrap();
        assert_eq!(ps.unproven_ops, 0);
        optimize_module(&mut mir, OptLevel::O2);

        let cm_sc = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Scalar), OptLevel::O2).unwrap();
        let d_sc = disassemble_and_check_clean(&emit_elf64_obj(&cm_sc), "aes_scalar").join("\n");
        for bad in ["aesenc", "vaes", "pclmul", "ymm", "zmm"] {
            assert!(!d_sc.contains(bad), "scalar AES leaked `{}`:\n{}", bad, d_sc);
        }

        let cm_a2 = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Avx2), OptLevel::O2).unwrap();
        let d_a2 = disassemble_and_check_clean(&emit_elf64_obj(&cm_a2), "aes_avx2").join("\n");
        assert!(d_a2.contains("aesenc") && d_a2.contains("aeskeygenassist") && d_a2.contains("pclmulqdq"));
        assert!(!d_a2.contains("zmm") && !d_a2.contains("vaesenc"), "avx2 AES must not emit ZMM/VAES:\n{}", d_a2);

        let cm_512 = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Avx512), OptLevel::O2).unwrap();
        let d_512 = disassemble_and_check_clean(&emit_elf64_obj(&cm_512), "aes_avx512").join("\n");
        assert!(d_512.contains("vaesenc") && d_512.contains("vaesenclast") && d_512.contains("vpclmulqdq"));

        let cm_dp = compile_module_x86_with_features(&mir, CpuFeatures::dispatch(), OptLevel::O2).unwrap();
        let d_dp = disassemble_and_check_clean(&emit_elf64_obj(&cm_dp), "aes_dispatch").join("\n");
        assert!(d_dp.contains("cpuid") && d_dp.contains("vaesenc") && d_dp.contains("aesenc") && d_dp.contains("vpclmulqdq") && d_dp.contains("pclmulqdq"));
    }

    #[test]
    fn oracle_verifies_true_dispatch_all_kernels_and_zero_unguarded_vzeroupper() {
        use crate::asm_x86::CpuFeatures;
        use crate::elf64::emit_elf64_obj;
        use crate::lower_x86::compile_module_x86_with_features;

        let src = r#"
module m_true_dispatch;
@verify(checked)
fn test_all() -> u64 effect(pure) {
    arena a(16384u64) {
        let mut st: MutSlice<u8> = a.alloc_slice::<u8>(64u64);
        let mut rk: MutSlice<u8> = a.alloc_slice::<u8>(32u64);
        let mut nonce: MutSlice<u8> = a.alloc_slice::<u8>(12u64);
        let mut aad: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        let mut buf: MutSlice<u8> = a.alloc_slice::<u8>(2048u64);
        let mut out: MutSlice<u8> = a.alloc_slice::<u8>(2048u64);
        let mut tag: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        let mut poly: MutSlice<u8> = a.alloc_slice::<u8>(48u64);
        let r0: i64 = crypto::sha256_compress(st, buf, 0u64, 2u64);
        let r1: i64 = crypto::chacha20_xor(rk, nonce, 1u32, buf, 0u64, out, 0u64, 256u64);
        let r2: i64 = crypto::poly1305_blocks(poly, buf, 0u64, 32u64, 1u64);
        let r3: i64 = crypto::aead_chacha20_poly1305_seal(rk, 0u64, nonce, 0u64, aad, 0u64, 12u64, buf, 0u64, 256u64, out, 0u64, tag, 0u64);
        let r4: i64 = crypto::aead_chacha20_poly1305_open(rk, 0u64, nonce, 0u64, aad, 0u64, 12u64, out, 0u64, 256u64, buf, 0u64, tag, 0u64);
        let c1: u32 = crc::crc32c_slice(0u32, buf, 0u64, 1024u64);
        let c2: u32 = crc::crc32_ieee(0u32, buf, 0u64, 128u64);
        let c3: u32 = crc32c_u64(c1, 0x123456789abcdef0u64);
        let m: u64 = simd::eq_mask_u8(buf, 0u64, 0u8);
        let r5: i64 = crypto::vaes_enc4(st, 0u64, rk, 0u64);
        let r6: i64 = crypto::ghash_mul(st, 0u64, rk, 0u64);
        return (r0 +% r1 +% r2 +% r3 +% r4 +% r5 +% r6) as u64 +% (c1 as u64) +% (c2 as u64) +% (c3 as u64) +% m;
    }
}
"#;
        let mut mir = compile_to_mir(src).unwrap();
        let ps = prove_module(&mut mir).unwrap();
        assert_eq!(ps.unproven_ops, 0);
        optimize_module(&mut mir, OptLevel::O2);

        // 1. `--cpu scalar`: ZERO SSE4.2 / AVX / AVX-512 / SHA-NI / AES-NI / PCLMUL / vzeroupper!
        let cm_sc = compile_module_x86_with_features(&mir, CpuFeatures::from_target(CpuTarget::Scalar), OptLevel::O2).unwrap();
        let d_sc = disassemble_and_check_clean(&emit_elf64_obj(&cm_sc), "true_dispatch_scalar").join("\n");
        for bad in ["sha256", "crc32", "pclmul", "aesenc", "vaes", "vprold", "vpmuludq", "vpcmpeqb", "vzeroupper", "ymm", "zmm"] {
            assert!(!d_sc.contains(bad), "scalar leaked `{}`:\n{}", bad, d_sc);
        }

        // 2. `--cpu dispatch`: MUST emit ALL hardware fast-paths AND keep `used_avx == false` (no unguarded epilogue vzeroupper!)
        let cm_dp = compile_module_x86_with_features(&mir, CpuFeatures::dispatch(), OptLevel::O2).unwrap();
        for fi in &cm_dp.funcs {
            assert!(!fi.used_avx, "dispatch fn `{}` must not set used_avx (each AVX arm does its own vzeroupper!)", fi.name);
        }
        let d_dp = disassemble_and_check_clean(&emit_elf64_obj(&cm_dp), "true_dispatch_all").join("\n");
        for want in ["cpuid", "sha256rnds2", "vprold", "vpmuludq", "vpclmulqdq", "pclmulqdq", "crc32", "vaesenc", "aesenc", "vpmovmskb", "vpcmpeqb", "vzeroupper"] {
            assert!(d_dp.contains(want), "dispatch missing hardware fast-path `{}`!", want);
        }
    }
}
