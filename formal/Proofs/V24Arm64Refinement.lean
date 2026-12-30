-- SPDX-License-Identifier: LicenseRef-MITNC-1.0
import Specs.Contracts.V24Arm64Contracts
import Proofs.V21ExtentAndSlabAbi

/-!
# Wave-24 (`VER-025`) Native AArch64 (`arm64`), MikroTik 128 MB Flash & Apple Silicon Mach-O Proofs

Proves `RaisinFormal.Contracts.V24Arm64.W24Arm64ContractProp` from frozen read-only
`formal/Specs/Contracts/V24Arm64Contracts.lean` without modifying or weakening any contract.

Pure Lean 4.29 (`Init`-only, zero Mathlib, `0 sorry`, `0 axiom`, standard axioms only).
-/

namespace Proofs.V24Arm64Refinement

open RaisinFormal.Contracts.V20_22
open RaisinFormal.Contracts.V24Arm64

-- ============================================================================
-- 1. AAPCS64 Register & Frame Discipline (SP % 16 == 0, x18 Never Clobbered)
-- ============================================================================

/-- Apple Silicon Darwin / Android platform register `x18` is strictly outside Raisin's
    allocatable GPR pool. -/
theorem x18_darwin_platform_reg_never_clobbered :
    DARWIN_PLATFORM_REG ∉ allocatableGprs := by
  decide

/-- `x18` is never treated as a callee-saved register to spill/restore. -/
theorem x18_not_callee_saved :
    isCalleeSavedGpr DARWIN_PLATFORM_REG = false := rfl

/-- Every allocatable GPR in Raisin ARM64 is strictly `< 31` (never `SP`/`XZR`) and `≠ 18`. -/
theorem allocatable_gprs_exclude_x18_and_sp :
    ∀ r ∈ allocatableGprs, r ≠ 18 ∧ r < 31 := by
  decide

/-- `alignFrame16` rounds up to a multiple of 16 bytes without under-allocating. -/
theorem aapcs64_alignFrame16_sound (localBytes : Nat) :
    localBytes ≤ alignFrame16 localBytes ∧ alignFrame16 localBytes % 16 = 0 := by
  unfold alignFrame16
  omega

/-- AAPCS64 hardware SP alignment invariant: subtracting any `alignFrame16` frame from a
    16-byte-aligned SP keeps `SP % 16 = 0`. -/
theorem aapcs64_sp_16byte_alignment_preserved (sp localBytes : Nat)
    (hsp : sp % 16 = 0) (hle : alignFrame16 localBytes ≤ sp) :
    (sp - alignFrame16 localBytes) % 16 = 0 := by
  unfold alignFrame16 at hle ⊢
  omega

/-- `prologueSp` preserves `SP % 16 = 0` for any well-sized AAPCS64 call frame. -/
theorem aapcs64_prologue_sp_aligned (f : Aapcs64Frame)
    (hsp : f.initialSp % 16 = 0) (hle : alignFrame16 f.localBytes ≤ f.initialSp) :
    prologueSp f % 16 = 0 := by
  exact aapcs64_sp_16byte_alignment_preserved f.initialSp f.localBytes hsp hle

/-- Callee-saved register pool (`x19..x28`, `x29=FP`, `x30=LR`) has exact cardinality 12. -/
theorem aapcs64_callee_saved_bounds (r : A64Reg) :
    isCalleeSavedGpr r = true ↔ (19 ≤ r ∧ r ≤ 30) := by
  unfold isCalleeSavedGpr
  simp

/-- Negative counterexample: an unaligned 8-byte stack deduction violates AAPCS64 `SP % 16 = 0`. -/
theorem aapcs64_unaligned_sp_counterexample :
    ¬ ((4096 - 8) % 16 = 0) := by
  omega

-- ============================================================================
-- 2. ARMv8.0-A Baseline No-LSE Safety (MikroTik Cortex-A53/A72) & HWCAP Dispatch
-- ============================================================================

/-- Baseline ARMv8.0-A mode unconditionally emits LL/SC (`ldaxr`/`stlxr`), NEVER ARMv8.1 LSE,
    guaranteeing `0-SIGILL` on MikroTik RB5009 / CCR2004 / hAP ax3 Cortex-A53/A72 routers. -/
theorem arm64_ll_sc_v80_baseline_no_lse_sigill (hwcap : Nat) :
    selectAtomicLowering hwcap true = .llScLdaxrStlxr := rfl

/-- Dispatch mode falls back to LL/SC whenever `AT_HWCAP` lacks `HWCAP_ATOMICS` (bit 8). -/
theorem arm64_dispatch_zero_hwcap_uses_ll_sc :
    selectAtomicLowering 0 false = .llScLdaxrStlxr := rfl

/-- Dispatch mode enables LSE `ldaddal`/`casal` ONLY when `HWCAP_ATOMICS` bit 8 is present. -/
theorem arm64_dispatch_lse_requires_hwcap_atomics :
    selectAtomicLowering HWCAP_ATOMICS false = .lseLdaddalCasal := rfl

/-- Negative counterexample: emitting LSE when `hwcap = 0` (ARMv8.0-A Cortex-A53) is strictly
    forbidden by `selectAtomicLowering`. -/
theorem arm64_lse_on_v80_sigill_counterexample :
    selectAtomicLowering 0 false ≠ .lseLdaddalCasal := by
  decide

/-- Baseline ARMv8.0-A crypto always selects constant-time scalar fallback (`0-SIGILL`). -/
theorem arm64_hwcap_crypto_baseline_scalar (hwcap : Nat) :
    selectCryptoLowering hwcap true = .constTimeScalar := rfl

/-- Partial HWCAP (`AES` without `PMULL`) fails closed to constant-time scalar GHASH/AES. -/
theorem arm64_hwcap_crypto_dispatch_fallback_sound :
    selectCryptoLowering HWCAP_AES false = .constTimeScalar ∧
    selectCryptoLowering HWCAP_PMULL false = .constTimeScalar := by
  decide

/-- Both `HWCAP_AES` and `HWCAP_PMULL` unlock hardware `aese`/`aesmc`/`pmull` acceleration. -/
theorem arm64_hwcap_crypto_aes_pmull_enabled :
    selectCryptoLowering (HWCAP_AES ||| HWCAP_PMULL) false = .armv8AesPmull := rfl

-- ============================================================================
-- 3. Multi-Page `AT_PAGESZ` (`4K`/`16K`/`64K`) & `64 KiB` ELF `p_align`
-- ============================================================================

/-- `ELF_ARM64_PALIGN = 65536` is divisible by ALL supported Linux & Darwin ARM64 page sizes
    (`4 KiB`, `16 KiB`, `64 KiB`), ensuring a single static binary loads across every kernel. -/
theorem arm64_page_align_64k_elf_loads_on_4k_16k_64k (p : Nat) (hp : supportedPageSize p) :
    ELF_ARM64_PALIGN % p = 0 := by
  unfold ELF_ARM64_PALIGN
  rcases hp with rfl | rfl | rfl <;> omega

/-- Runtime `AT_PAGESZ` `alignUpPage` produces page-aligned `SYS_mprotect` lengths `>= len`
    for `ArenaFreeze` on `4 KiB`, `16 KiB`, and `64 KiB` ARM64 kernels. -/
theorem arm64_at_pagesz_arena_freeze_align_sound (len p : Nat) (hp : supportedPageSize p) :
    len ≤ alignUpPage len p ∧ alignUpPage len p % p = 0 := by
  have hp_pos : p ≠ 0 := by rcases hp with rfl | rfl | rfl <;> omega
  have hbeq : (p == 0) = false := by simp [hp_pos]
  unfold alignUpPage
  rw [hbeq]
  simp only [Bool.false_eq_true, ↓reduceIte]
  rcases hp with rfl | rfl | rfl <;> omega

/-- Negative counterexample: `4 KiB` ELF `p_align` fails to align on `16 KiB` / `64 KiB` ARM64 kernels. -/
theorem arm64_4k_palign_fails_on_64k_kernel_counterexample :
    ¬ (4096 % 65536 = 0) := by
  omega

-- ============================================================================
-- 4. Linux `aarch64` `asm-generic` Syscall Table Injectivity & No x86 Legacy Overlap
-- ============================================================================

private def arm64SyscallFromNr : Nat → Option Arm64LinuxSyscall
  | 19  => some .eventfd2
  | 20  => some .epollCreate1
  | 35  => some .unlinkat
  | 37  => some .linkat
  | 56  => some .openat
  | 57  => some .close
  | 63  => some .read
  | 64  => some .write
  | 74  => some .signalfd4
  | 80  => some .fstat
  | 85  => some .timerfdCreate
  | 86  => some .timerfdSettime
  | 94  => some .exitGroup
  | 98  => some .futex
  | 135 => some .rtSigprocmask
  | 208 => some .setsockopt
  | 209 => some .getsockopt
  | 211 => some .sendmsg
  | 212 => some .recvmsg
  | 215 => some .munmap
  | 220 => some .clone
  | 222 => some .mmap
  | 226 => some .mprotect
  | 233 => some .madvise
  | 278 => some .getrandom
  | 279 => some .memfdCreate
  | 462 => some .mseal
  | _   => none

private theorem arm64SyscallFromNr_left_inv (s : Arm64LinuxSyscall) :
    arm64SyscallFromNr (arm64SyscallNr s) = some s := by
  cases s <;> rfl

/-- Every syscall in Raisin's Linux `aarch64` `asm-generic` table maps to a distinct kernel number. -/
theorem arm64_linux_syscall_asm_generic_sound (s1 s2 : Arm64LinuxSyscall)
    (h : arm64SyscallNr s1 = arm64SyscallNr s2) : s1 = s2 := by
  have h1 := congrArg arm64SyscallFromNr h
  rw [arm64SyscallFromNr_left_inv, arm64SyscallFromNr_left_inv] at h1
  exact Option.some.inj h1

/-- Anchor checks for critical `aarch64` `asm-generic` numbers (`openat=56`, `mmap=222`, `exit_group=94`). -/
theorem arm64_linux_syscall_anchors :
    arm64SyscallNr .openat = 56 ∧
    arm64SyscallNr .mmap = 222 ∧
    arm64SyscallNr .exitGroup = 94 := by
  decide

/-- Negative counterexample: Linux `aarch64` has no x86-64 legacy `SYS_open = 2` (`openat = 56 ≠ 2`). -/
theorem arm64_no_x86_legacy_open_nr_counterexample :
    arm64SyscallNr .openat ≠ 2 ∧ arm64SyscallNr .mmap ≠ 9 := by
  decide

-- ============================================================================
-- 5. MikroTik 128 MB Flash Budget & Shared `SlabABI v1` Little-Endian Parity
-- ============================================================================

/-- MikroTik `FROM scratch` tar budget (`<= 512 KiB`) occupies strictly `< 0.4%` of 128 MiB flash. -/
theorem arm64_mikrotik_128mb_flash_budget_lt_04pct :
    MAX_MIKROTIK_TAR_BYTES * 250 < MIKROTIK_FLASH_BYTES := by
  unfold MAX_MIKROTIK_TAR_BYTES MIKROTIK_FLASH_BYTES
  omega

/-- Static `raisin-pi` ARM64 binary budget (`<= 256 KiB`) fits strictly inside the `512 KiB` container tar. -/
theorem arm64_mikrotik_binary_fits_in_tar :
    MAX_RAISIN_PI_ARM64_BYTES * 2 = MAX_MIKROTIK_TAR_BYTES := by
  unfold MAX_RAISIN_PI_ARM64_BYTES MAX_MIKROTIK_TAR_BYTES
  omega

/-- Shared `SlabABI v1` Little-Endian cross-arch parity (`aarch64` == `x86-64` == Lean 4 spec):
    exact 32-byte zero-padding `SpineEntryV1` encode/decode round-trip. -/
theorem arm64_slab_abi_v1_le_parity (e : SpineEntryV1) (hwf : e.wellFormed) :
    (encodeSpineEntryV1 e).length = 32 ∧ decodeSpineEntryV1 (encodeSpineEntryV1 e) = some e :=
  ⟨Proofs.V21ExtentAndSlabAbi.spine_entry_encode_length_32 e,
   Proofs.V21ExtentAndSlabAbi.spine_entry_roundtrip_injective e hwf⟩

-- ============================================================================
-- 6. Master Wave-24 Contract Closure Theorem (`v24_all_sound`)
-- ============================================================================

theorem v24_all_sound : W24Arm64ContractProp := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · exact x18_darwin_platform_reg_never_clobbered
  · exact aapcs64_sp_16byte_alignment_preserved
  · exact aapcs64_alignFrame16_sound
  · exact arm64_ll_sc_v80_baseline_no_lse_sigill
  · exact arm64_dispatch_zero_hwcap_uses_ll_sc
  · exact arm64_hwcap_crypto_baseline_scalar
  · exact arm64_hwcap_crypto_dispatch_fallback_sound.1
  · exact arm64_hwcap_crypto_aes_pmull_enabled
  · exact arm64_page_align_64k_elf_loads_on_4k_16k_64k
  · exact arm64_at_pagesz_arena_freeze_align_sound
  · exact arm64_linux_syscall_asm_generic_sound
  · exact arm64_linux_syscall_anchors
  · exact arm64_mikrotik_128mb_flash_budget_lt_04pct
  · exact arm64_slab_abi_v1_le_parity

end Proofs.V24Arm64Refinement
