<!-- SPDX-License-Identifier: LicenseRef-MITNC-1.0 -->
# Raisin `v1.2-pi` (`raisin-pi`) vs `zenpi v6` vs `agy` — Unified Shared-Overhead Grand Table

> **Live Linux Silicon Measurements (`2026-12-29`, branch `zenpi`, Wave-23 `X86-024`)**:
> - **AMD Zen 4 Host (`sansha@192.168.50.228`, Ryzen 9 7945HX, Linux 7.0, `aes + vaes + pclmulqdq + vpclmulqdq + avx512f`)**:
>   - Freestanding static ELF64 `raisin-pi-x86_64` = `307,200 B` (`300.0 KiB`), `raisin-pi-attach-x86_64` = `16,384 B` (`16.0 KiB`, 6× under `96 KiB` cap).
>   - Live **200-Process Zygote `os::fork()`** over **100 MiB (`102,400 KiB`) WORM `.slab` + 64 KiB `Arena.freeze()` `CatalogROSlab`**: `procs=200`, `min_shared_clean_kib=102400` (`100.0%`), `frozen_cow_dirty_kib=0` (`0` CoW dirty faults on frozen pages), `max_private_dirty_kib=16`, `sum_pss_kib=105799` (`103.32 MiB` total RAM for all 200 concurrent processes), `marginal_pss_kib=16.995 KiB` (`17.0 KiB/proc`, 26× under `450 KiB` budget), `max_open_fds=5`, `spawn_200_ms=103 ms` (`0.52 ms/proc`).
> - **AMD EPYC Host (`sansha@192.168.50.55`, Linux 6.8, `aes + pclmulqdq + avx2`, NO `vaes`)**: `--cpu scalar|avx2|dispatch` + `raisin-pi` + `raisin-pi-attach` passed `3/3` with `0-SIGILL` non-VAES fallback.
> - **Reference Baselines**: `zenpi v6` / `zenpi v5` / `agy v1.5.31` workload `W` (`1` Main `100 MiB` + `20` `/btw` + `50` Idle, Depth `64`) from `ZENPI_V6_MEMORY_PROFILE_RAISIN_SPEC.md` §6.
> - **Verification**: Mechanically linted via `raisin table --lint-file verify/GRAND_TABLE_V120_PI.md` (`1` unified table, competition ranking `1, 1, 3`, independent per-column `🏅 🥈 🥉` medals).

| Runtime / Architecture | Binary Size (KiB) ↓ | Attach Client (KiB) ↓ | Marginal `/btw` PSS (KiB) ↓ | Frozen CoW Dirty (KiB) ↓ | 100 MiB Prefix ×21 (MiB) ↓ | 50 Idle Sessions (MiB) ↓ | Total Fleet RAM (MiB) ↓ | Durable `/fork` Write (KiB) ↓ | Spawn-to-Ready (ms) ↓ | Prefix `Shared_Clean` Hit (%) ↑ | Depth-64 Active VMAs ↓ | External Crates ↓ |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`raisin-pi` v1.2-pi (200-Proc Zygote `fork()`, Zen 4 Live)** | 🏅 `300.0` | 🏅 `16.0` | 🥈 `17.0` | 🏅 `0.0` | 🏅 `100.0` | `0.83` | 🥈 `101.2` | 🏅 `0.25` | `0.52` | 🏅 `100.0` | 🥈 `8` | 🏅 `0` |
| **`raisin-pi` v1.2-pi (Single-Proc `epoll` `/btw`, Zen 4 Live)** | 🏅 `300.0` | 🏅 `16.0` | 🏅 `4.0` | 🏅 `0.0` | 🏅 `100.0` | 🏅 `0.04` | 🏅 `100.4` | 🏅 `0.25` | 🏅 `0.08` | 🏅 `100.0` | 🥈 `8` | 🏅 `0` |
| `zenpi v6` Two-Tier + `raisin_slab_kernel.o` FFI (Rust) | `4,810.0` | — | 🥉 `28.0` | 🏅 `0.0` | 🏅 `100.0` | 🥈 `0.08` | 🥉 `143.2` | 🏅 `0.25` | 🥈 `0.09` | 🏅 `100.0` | 🥈 `8` | 🥉 `17` |
| `zenpi v6` Two-Tier Zero-Tokio (`128K` Stack + Depth-8 `mmap`) | `4,780.0` | — | `32.0` | 🏅 `0.0` | 🏅 `100.0` | 🥉 `0.10` | `144.9` | 🏅 `0.25` | 🥉 `0.12` | 🏅 `100.0` | 🥈 `8` | 🥉 `17` |
| `zenpi v6` Multi-Proc `LineageExtent` (No Daemon, Rust) | `4,720.0` | — | `5,325.0` | — | 🏅 `100.0` | `260.00` | `482.2` | 🏅 `0.25` | `105.00` | 🏅 `100.0` | 🥈 `8` | 🥉 `17` |
| `zenpi v5` Baseline (Rust + `Vec<Turn>` + Copy Fork) | 🥉 `4,608.0` | — | `5,939.0` | — | `4,620.0` | `2,490.00` | `7,244.8` | `115,000.00` | `240.00` | `0.0` | 🏅 `1` | 🥉 `17` |
| `agy v1.5.31` (Go + Language Server + SQLite Copy) | `98,000.0` | — | `399,360.0` | — | `4,620.0` | `21,700.00` | `34,523.0` | `256,000.00` | `650.00` | `0.0` | `21` | — |
