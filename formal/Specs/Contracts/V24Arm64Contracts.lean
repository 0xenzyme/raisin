-- SPDX-License-Identifier: LicenseRef-MITNC-1.0
import Specs.Contracts.V20_22Contracts

/-!
# Frozen Read-Only Wave-24 ARM64 / MikroTik / Apple Silicon Formal Contracts (`M-026`)

Strictly read-only specification file frozen by Master (`M-026`) OUTSIDE `VER-025`
`owned_paths`. Verification leaf `formal/Proofs/V24Arm64Refinement.lean` MUST import
and prove `W24Arm64ContractProp` cleanly with `0 sorry`, `0 axiom`, standard axioms
only, verified by external `leanchecker`.

Pure Lean 4.29 (`Init`-only, zero Mathlib).
-/

namespace RaisinFormal.Contracts.V24Arm64

open RaisinFormal.Contracts.V20_22

-- ============================================================================
-- 1. AAPCS64 Register & Frame Discipline (SP % 16 == 0, x18 Never Clobbered)
-- ============================================================================

/-- Architectural AArch64 GPR index (`0..30` = `x0..x30`, `31` = `SP`/`XZR`). -/
abbrev A64Reg := Nat

/-- Apple Silicon Darwin / Android platform register (`x18`) MUST NEVER be clobbered. -/
def DARWIN_PLATFORM_REG : A64Reg := 18

/-- Callee-saved GPRs in AAPCS64 (`x19..x28`, plus `x29=FP`, `x30=LR`). -/
def isCalleeSavedGpr (r : A64Reg) : Bool :=
  19 ≤ r && r ≤ 30

/-- Allocatable GPR pool in Raisin ARM64 backend: excludes `x18` (platform reg) and `sp` (`31`). -/
def allocatableGprs : List A64Reg :=
  [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28]

/-- Round frame size up to a 16-byte multiple (AAPCS64 hardware SP alignment invariant). -/
def alignFrame16 (bytes : Nat) : Nat :=
  ((bytes + 15) / 16) * 16

structure Aapcs64Frame where
  initialSp : Nat
  localBytes : Nat
  savedRegs : List A64Reg
  clobberedRegs : List A64Reg
  deriving DecidableEq, Repr

def prologueSp (f : Aapcs64Frame) : Nat :=
  f.initialSp - alignFrame16 f.localBytes

-- ============================================================================
-- 2. ARMv8.0-A Baseline No-LSE Safety (MikroTik Cortex-A53 / Cortex-A72)
-- ============================================================================

inductive A64AtomicLowering where
  | llScLdaxrStlxr     -- ARMv8.0-A universal baseline (0-SIGILL on MikroTik RB5009/CCR/hAP ax3)
  | lseLdaddalCasal    -- ARMv8.1-A LSE (ONLY legal when AT_HWCAP HWCAP_ATOMICS bit 8 is set)
  deriving DecidableEq, Repr

inductive A64CryptoLowering where
  | constTimeScalar    -- ARMv8.0-A universal fallback (0-SIGILL everywhere)
  | armv8AesPmull      -- ONLY legal when AT_HWCAP AES (bit 3) & PMULL (bit 4) are set
  deriving DecidableEq, Repr

def HWCAP_AES : Nat := 1 <<< 3
def HWCAP_PMULL : Nat := 1 <<< 4
def HWCAP_SHA2 : Nat := 1 <<< 6
def HWCAP_CRC32 : Nat := 1 <<< 7
def HWCAP_ATOMICS : Nat := 1 <<< 8

def selectAtomicLowering (hwcap : Nat) (baselineOnly : Bool) : A64AtomicLowering :=
  if baselineOnly then .llScLdaxrStlxr
  else if (hwcap &&& HWCAP_ATOMICS) != 0 then .lseLdaddalCasal
  else .llScLdaxrStlxr

def selectCryptoLowering (hwcap : Nat) (baselineOnly : Bool) : A64CryptoLowering :=
  if baselineOnly then .constTimeScalar
  else if ((hwcap &&& HWCAP_AES) != 0) && ((hwcap &&& HWCAP_PMULL) != 0) then .armv8AesPmull
  else .constTimeScalar

-- ============================================================================
-- 3. Multi-Page `AT_PAGESZ` (`4K`/`16K`/`64K`) & `64 KiB` ELF `p_align`
-- ============================================================================

def ELF_ARM64_PALIGN : Nat := 65536

def supportedPageSize (p : Nat) : Prop :=
  p = 4096 ∨ p = 16384 ∨ p = 65536

def alignUpPage (len pageSz : Nat) : Nat :=
  if pageSz == 0 then len else ((len + pageSz - 1) / pageSz) * pageSz

-- ============================================================================
-- 4. Linux `aarch64` `asm-generic` Syscall Numbers (0 Legacy x86 Numbers!)
-- ============================================================================

inductive Arm64LinuxSyscall where
  | epollCreate1 | eventfd2 | unlinkat | linkat | openat | close | read | write
  | signalfd4 | fstat | timerfdCreate | timerfdSettime | exitGroup | futex
  | rtSigprocmask | setsockopt | getsockopt | sendmsg | recvmsg | munmap
  | clone | mmap | mprotect | madvise | getrandom | memfdCreate | mseal
  deriving DecidableEq, Repr

def arm64SyscallNr : Arm64LinuxSyscall → Nat
  | .eventfd2      => 19
  | .epollCreate1  => 20
  | .unlinkat      => 35
  | .linkat        => 37
  | .openat        => 56
  | .close         => 57
  | .read          => 63
  | .write         => 64
  | .signalfd4     => 74
  | .fstat         => 80
  | .timerfdCreate => 85
  | .timerfdSettime => 86
  | .exitGroup     => 94
  | .futex         => 98
  | .rtSigprocmask => 135
  | .setsockopt    => 208
  | .getsockopt    => 209
  | .sendmsg       => 211
  | .recvmsg       => 212
  | .munmap        => 215
  | .clone         => 220
  | .mmap          => 222
  | .mprotect      => 226
  | .madvise       => 233
  | .getrandom     => 278
  | .memfdCreate   => 279
  | .mseal         => 462

def allArm64Syscalls : List Arm64LinuxSyscall :=
  [ .eventfd2, .epollCreate1, .unlinkat, .linkat, .openat, .close, .read, .write,
    .signalfd4, .fstat, .timerfdCreate, .timerfdSettime, .exitGroup, .futex,
    .rtSigprocmask, .setsockopt, .getsockopt, .sendmsg, .recvmsg, .munmap,
    .clone, .mmap, .mprotect, .madvise, .getrandom, .memfdCreate, .mseal ]

/-- MikroTik 128 MB Flash budget contract: static binary `<= 256 KiB` & container tar `<= 512 KiB`. -/
def MIKROTIK_FLASH_BYTES : Nat := 128 * 1024 * 1024
def MAX_RAISIN_PI_ARM64_BYTES : Nat := 256 * 1024
def MAX_MIKROTIK_TAR_BYTES : Nat := 512 * 1024

-- ============================================================================
-- 5. Master Wave-24 Frozen Contract Proposition
-- ============================================================================

def W24Arm64ContractProp : Prop :=
  -- (1) AAPCS64: `x18` is strictly outside the allocatable GPR pool, and `alignFrame16` preserves SP % 16 == 0
  (DARWIN_PLATFORM_REG ∉ allocatableGprs) ∧
  (∀ (sp localBytes : Nat), sp % 16 = 0 → alignFrame16 localBytes ≤ sp →
    (sp - alignFrame16 localBytes) % 16 = 0) ∧
  (∀ (localBytes : Nat), localBytes ≤ alignFrame16 localBytes ∧ alignFrame16 localBytes % 16 = 0) ∧
  -- (2) ARMv8.0-A baseline no-LSE & no-Crypto SIGILL safety (MikroTik Cortex-A53/A72)
  (∀ (hwcap : Nat), selectAtomicLowering hwcap true = .llScLdaxrStlxr) ∧
  (selectAtomicLowering 0 false = .llScLdaxrStlxr) ∧
  (∀ (hwcap : Nat), selectCryptoLowering hwcap true = .constTimeScalar) ∧
  (selectCryptoLowering HWCAP_AES false = .constTimeScalar) ∧
  (selectCryptoLowering (HWCAP_AES ||| HWCAP_PMULL) false = .armv8AesPmull) ∧
  -- (3) 64 KiB ELF `p_align` is divisible by ALL Linux/Darwin ARM64 page sizes (`4K`, `16K`, `64K`),
  --     and runtime `AT_PAGESZ` `alignUpPage` produces page-aligned `mprotect` sizes `>= len`
  (∀ (p : Nat), supportedPageSize p → ELF_ARM64_PALIGN % p = 0) ∧
  (∀ (len p : Nat), supportedPageSize p →
    len ≤ alignUpPage len p ∧ alignUpPage len p % p = 0) ∧
  -- (4) Linux aarch64 asm-generic syscall table is strictly injective (0 collisions, 0 x86 legacy overlap)
  (∀ s1 s2 : Arm64LinuxSyscall, arm64SyscallNr s1 = arm64SyscallNr s2 → s1 = s2) ∧
  (arm64SyscallNr .openat = 56 ∧ arm64SyscallNr .mmap = 222 ∧ arm64SyscallNr .exitGroup = 94) ∧
  -- (5) MikroTik 128 MB flash budget (`<= 512 KiB` tar is `< 0.4%`, i.e., `tar * 250 < 128 MiB`)
  (MAX_MIKROTIK_TAR_BYTES * 250 < MIKROTIK_FLASH_BYTES) ∧
  -- (6) Shared `SlabABI v1` Little-Endian parity: exact 32B zero-padding `SpineEntryV1` round-trip
  (∀ e : SpineEntryV1, e.wellFormed →
    (encodeSpineEntryV1 e).length = 32 ∧ decodeSpineEntryV1 (encodeSpineEntryV1 e) = some e)

end RaisinFormal.Contracts.V24Arm64
