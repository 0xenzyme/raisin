<!-- SPDX-License-Identifier: LicenseRef-MITNC-1.0 -->
# Raisin `v1.3-arm64` Multi-Arch (`raisin-pi arm64` MikroTik 128 MB Flash + Apple Silicon Mach-O vs `x86-64` vs `zenpi Rust` vs `agy`) — Unified Grand Table

> **Live Multi-Arch Silicon Measurements (`2026-12-30`, branch `zenpi`, Wave-24 `ARM-001..003` + `VER-025` + Cut-1 x86 `--cpu dispatch`)**:
> - **Native AArch64 (`targets/arm64_backend/raisin_arm64/`, zero external crates, zero `x86 <-> arm` / `ver <-> arm` imports)**:
>   - Freestanding static Linux `aarch64` ELF64 (`p_align = 64 KiB` across 4K/16K/64K kernels, `AT_HWCAP` `--cpu dispatch`, ARMv8.0-A LL/SC `0-SIGILL` baseline for MikroTik RB5009 / CCR2004 / hAP ax³): **`raisin-pi-arm64` = `241,408 B` (`235.8 KiB` — `19.9×` smaller than `4.5 MiB` Rust!)**, **`raisin-pi-attach-arm64` = `7,232 B` (`7.1 KiB`)**, zero-libc `FROM scratch` RouterOS container bundle **`raisin-pi-mikrotik-arm64.tar` = `253,440 B` (`247.5 KiB` — `0.19%` of 128 MB flash!)**.
>   - **56/56** pure-`.rsn` stdlib modules compile cleanly to `aarch64` `.o`.
>   - **Live Native Apple Silicon (`aarch64-apple-darwin`) Mach-O `MH_OBJECT` FFI Execution (`0` Linux `svc #0`, `0` Darwin `x18`)**: `verify/artifacts/raisin_slab_kernel_arm64.o` (`8,980 B`) + `raisin_slab_kernel_arm64.h` linked with Apple `cc`/`ld` passed **100% bit-exact parity** on `verify/conformance/slab_abi_v1.tsv` + 192B `TurnFrameHeaderV1` + `scatter_plan`, AND `crypto_probe_arm64.rsn` passed **100% bit-exact parity** on FIPS 180-4 SHA-256, NIST SP 800-38D AES-128-GCM, RFC 8439 ChaCha20-Poly1305, IEEE CRC32, NEON `eq_mask_u8`, atomics + `[u64; 4]`, and `fsqrt` under **BOTH `--cpu apple-silicon` (HW ARMv8 Crypto + LSE) AND `--cpu baseline` (ARMv8.0-A scalar + LL/SC)**!
> - **Live x86-64 Dual-Host Silicon (`sansha@192.168.50.228` Zen 4 + `sansha@192.168.50.55` EPYC 7B12)**: True `--cpu dispatch` verified `0-SIGILL` across ALL crypto/CRC/SIMD kernels (`vzeroupper` AVX2-gated), Zen 4 200-proc Zygote `smaps_rollup` (`100% Shared_Clean`, `0 KiB` frozen CoW dirty, `17.0 KiB/proc` marginal PSS).
> - **Verification**: Mechanically linted via `raisin table --lint-file verify/GRAND_TABLE_V130_ARM64.md` (`1` unified table, competition ranking `1, 1, 3`, independent per-column `🏅 🥈 🥉` medals).

| Runtime / Architecture | Binary Size (KiB) ↓ | Attach Client (KiB) ↓ | MikroTik Tar (KiB) ↓ | 128 MB Flash Used (%) ↓ | Marginal `/btw` PSS (KiB) ↓ | Frozen CoW Dirty (KiB) ↓ | 100 MiB Prefix ×21 (MiB) ↓ | Durable `/fork` Write (KiB) ↓ | Prefix `Shared_Clean` Hit (%) ↑ | Apple Silicon Mach-O Parity (%) ↑ | External Crates ↓ |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`raisin-pi` v1.3-arm64 (MikroTik ARM64 `FROM scratch`, `-Os dispatch`)** | 🏅 `235.8` | 🏅 `7.1` | 🏅 `247.5` | 🏅 `0.19` | 🏅 `4.0` | 🏅 `0.0` | 🏅 `100.0` | 🏅 `0.25` | 🏅 `100.0` | 🏅 `100.0` | 🏅 `0` |
| **`raisin-pi` v1.2-pi (x86-64 Single-Proc `epoll` `/btw`, Zen 4 Live)** | 🥈 `300.0` | 🥈 `16.0` | — | — | 🏅 `4.0` | 🏅 `0.0` | 🏅 `100.0` | 🏅 `0.25` | 🏅 `100.0` | — | 🏅 `0` |
| **`raisin-pi` v1.2-pi (x86-64 200-Proc Zygote `fork()`, Zen 4 Live)** | 🥈 `300.0` | 🥈 `16.0` | — | — | 🥉 `17.0` | 🏅 `0.0` | 🏅 `100.0` | 🏅 `0.25` | 🏅 `100.0` | — | 🏅 `0` |
| `zenpi v6` Two-Tier + `raisin_slab_kernel_arm64.o` FFI (Rust) | `4,810.0` | — | 🥉 `4,920.0` | 🥉 `3.75` | `28.0` | 🏅 `0.0` | 🏅 `100.0` | 🏅 `0.25` | 🏅 `100.0` | 🏅 `100.0` | `17` |
| `zenpi v6` Two-Tier Zero-Tokio (`128K` Stack + Depth-8 `mmap`) | `4,780.0` | — | 🥈 `4,890.0` | 🥈 `3.73` | `32.0` | 🏅 `0.0` | 🏅 `100.0` | 🏅 `0.25` | 🏅 `100.0` | — | `17` |
| `zenpi v5` Baseline (Rust + `Vec<Turn>` + Copy Fork) | `4,608.0` | — | — | — | `5,939.0` | — | `4,620.0` | `115,000.00` | `0.0` | — | `17` |
| `agy v1.5.31` (Go + Language Server + SQLite Copy) | `98,000.0` | — | — | — | `399,360.0` | — | `4,620.0` | `256,000.00` | `0.0` | — | — |
