-- SPDX-License-Identifier: LicenseRef-MITNC-1.0
import Specs.Contracts.V20_22Contracts

/-!
# Wave-23 (`VER-024`) AES-128-GCM Counter Non-Wrap, `tls13_seal_gather` KV-Cache Prefix
Equivalence, `.roslab` SPKI Fail-Closed Pinning & Zygote Post-`os::fork()` Zero-CoW / FD /
Nonce Isolation Formal Proofs

Proves `RaisinFormal.Contracts.V20_22.W23ContractProp` from the frozen read-only
`formal/Specs/Contracts/V20_22Contracts.lean` contract file without modifying or weakening
any contract definitions.

Pure Lean 4.29 (`Init`-only, zero Mathlib, `0 sorry`, `0 axiom`, standard axioms only).
-/

namespace Proofs.V22AesAndZygote

open RaisinFormal.Contracts.V20_22

-- ============================================================================
-- 1. AES-128-GCM 32-Bit Counter Non-Overlap, VAES 4-Block Chunking & TLS 1.3 Keys (#7)
-- ============================================================================

/-- NIST SP 800-38D §5.2.1.1: any plaintext of length `<= 2^36 - 32` bytes uses strictly
    fewer than `2^32 - 2` counter blocks, so the 32-bit block counter starting at `2`
    never wraps around to `0` or `J0 = 1`. -/
theorem aes128_gcm_ctr32_non_overlap (lenBytes : Nat) (h : lenBytes ≤ 2 ^ 36 - 32) :
    (lenBytes + 15) / 16 + 1 < 2 ^ 32 := by
  omega

theorem aes128_gcm_ctr32_j0_disjoint (blockIdx : Nat) :
    1 < blockIdx + 2 := by
  omega

theorem aes128_gcm_ctr32_block_injective (i j lenBytes : Nat)
    (hlen : lenBytes ≤ 2 ^ 36 - 32)
    (hi : i < (lenBytes + 15) / 16) (hj : j < (lenBytes + 15) / 16)
    (heq : (i + 2) % 2 ^ 32 = (j + 2) % 2 ^ 32) :
    i = j := by
  have h1 : i + 2 < 2 ^ 32 := by omega
  have h2 : j + 2 < 2 ^ 32 := by omega
  rw [Nat.mod_eq_of_lt h1, Nat.mod_eq_of_lt h2] at heq
  omega

/-- 4-block VAES loop counter safety: for every 64-byte VAES chunk `q` inside the NIST limit,
    all 4 parallel lanes `lane ∈ {0, 1, 2, 3}` stay strictly below `2^32`. -/
theorem aes128_gcm_vaes4_chunk_no_wrap (q lane : Nat)
    (hchunk : 64 * (q + 1) ≤ 2 ^ 36 - 32) (hlane : lane < 4) :
    4 * q + lane + 2 < 2 ^ 32 := by
  omega

/-- Negative counterexample: exceeding the NIST SP 800-38D plaintext limit (`2^36 - 16` bytes,
    i.e. `2^32 - 1` blocks) causes the final block counter `N + 1` to reach/wrap `2^32`. -/
theorem aes128_gcm_counter_wrap_counterexample :
    ¬ ((2 ^ 36 - 16 + 15) / 16 + 1 < 2 ^ 32) := by
  decide

inductive Tls13CipherSuite where
  | aes128GcmSha256      -- 0x1301
  | chacha20Poly1305Sha256 -- 0x1303
  deriving DecidableEq, Repr

def tls13KeyLen : Tls13CipherSuite → Nat
  | .aes128GcmSha256 => 16
  | .chacha20Poly1305Sha256 => 32

theorem tls13_cipher_key_len_aes128_16 :
    tls13KeyLen .aes128GcmSha256 = 16 := rfl

theorem tls13_cipher_key_len_chacha_32 :
    tls13KeyLen .chacha20Poly1305Sha256 = 32 := rfl

theorem tls13_cipher_key_len_distinct :
    tls13KeyLen .aes128GcmSha256 ≠ tls13KeyLen .chacha20Poly1305Sha256 := by
  decide

/-- RFC 8446 §5.3 per-record nonce derivation: XORing the 64-bit sequence number into the
    12-byte static IV tail is injective (`seq1 ≠ seq2 → nonce1 ≠ nonce2`). -/
theorem tls13_nonce_xor_injective (ivLo seq1 seq2 : BitVec 64)
    (h : ivLo ^^^ seq1 = ivLo ^^^ seq2) :
    seq1 = seq2 := by
  have h2 := congrArg (fun v => ivLo ^^^ v) h
  simpa [BitVec.xor_assoc, BitVec.xor_self, BitVec.zero_xor] using h2

theorem tls13_seq_limit_no_wrap (seq : Nat) (h : seq < 2 ^ 64 - 1) :
    seq + 1 < 2 ^ 64 := by
  omega

-- ============================================================================
-- 2. `tls13_seal_gather` KV-Cache Prefix Equivalence & 16 KiB Record Framing
-- ============================================================================

private theorem splitIntoRecords_go_flatten (maxRec : Nat) (hpos : 0 < maxRec) :
    ∀ (fuel : Nat) (cur : List UInt8),
      cur.length < fuel →
      (splitIntoRecords.go maxRec fuel cur).flatten = cur
  | 0, cur, hlt => by omega
  | fuel + 1, cur, hlt => by
      unfold splitIntoRecords.go
      cases cur with
      | nil => simp
      | cons b bs =>
          simp only [List.isEmpty_cons, Bool.false_eq_true, ↓reduceIte, List.flatten_cons]
          have hdrop_lt : ((b :: bs).drop maxRec).length < fuel := by
            simp only [List.length_drop, List.length_cons] at hlt ⊢
            omega
          rw [splitIntoRecords_go_flatten maxRec hpos fuel ((b :: bs).drop maxRec) hdrop_lt]
          exact List.take_append_drop maxRec (b :: bs)

theorem splitIntoRecords_flatten_eq (maxRec : Nat) (bytes : List UInt8) (hpos : 0 < maxRec) :
    (splitIntoRecords maxRec bytes).flatten = bytes := by
  unfold splitIntoRecords
  have hne : (maxRec == 0) = false := by
    cases maxRec with
    | zero => omega
    | succ _ => rfl
  simp only [hne, Bool.false_eq_true, ↓reduceIte]
  exact splitIntoRecords_go_flatten maxRec hpos (bytes.length + 1) bytes (Nat.lt_succ_self _)

/-- Master `tls13_seal_gather` plaintext equivalence theorem:
    gathering immutable `TurnFrame` slices + dynamic `cache_control` suffix into `<= maxRec`
    TLS 1.3 plaintext records and concatenating the decrypted records recovers the exact
    input byte stream (`100%` upstream LLM KV-cache prefix identity!). -/
theorem tls13_seal_gather_plaintext_equivalence (maxRec : Nat) (chunks : List (List UInt8))
    (hpos : 0 < maxRec) :
    (splitIntoRecords maxRec chunks.flatten).flatten = chunks.flatten :=
  splitIntoRecords_flatten_eq maxRec chunks.flatten hpos

/-- Appending a dynamic `cache_control` suffix after an immutable prefix never alters a single
    prefix byte after `tls13_seal_gather` record splitting and reassembly. -/
theorem tls13_seal_gather_kv_prefix_preserved (maxRec : Nat) (prefixBytes suffixBytes : List UInt8)
    (hpos : 0 < maxRec) :
    ((splitIntoRecords maxRec (prefixBytes ++ suffixBytes)).flatten).take prefixBytes.length =
      prefixBytes := by
  rw [splitIntoRecords_flatten_eq maxRec (prefixBytes ++ suffixBytes) hpos]
  exact List.take_left

private theorem splitIntoRecords_go_bound (maxRec : Nat) :
    ∀ (fuel : Nat) (cur : List UInt8) (r : List UInt8),
      r ∈ splitIntoRecords.go maxRec fuel cur → r.length ≤ maxRec
  | 0, _, _, hmem => by simp [splitIntoRecords.go] at hmem
  | fuel + 1, cur, r, hmem => by
      unfold splitIntoRecords.go at hmem
      cases cur with
      | nil => simp at hmem
      | cons b bs =>
          simp only [List.isEmpty_cons, Bool.false_eq_true, ↓reduceIte, List.mem_cons] at hmem
          cases hmem with
          | inl heq =>
              subst heq
              simp only [List.length_take]
              exact Nat.min_le_left _ _
          | inr htail =>
              exact splitIntoRecords_go_bound maxRec fuel ((b :: bs).drop maxRec) r htail

theorem splitIntoRecords_record_len_le_max (maxRec : Nat) (bytes r : List UInt8)
    (hpos : 0 < maxRec) (hmem : r ∈ splitIntoRecords maxRec bytes) :
    r.length ≤ maxRec := by
  unfold splitIntoRecords at hmem
  have hne : (maxRec == 0) = false := by
    cases maxRec with
    | zero => omega
    | succ _ => rfl
  simp only [hne, Bool.false_eq_true, ↓reduceIte] at hmem
  exact splitIntoRecords_go_bound maxRec (bytes.length + 1) bytes r hmem

theorem splitIntoRecords_16kib_tls_record_compliant (bytes r : List UInt8)
    (hmem : r ∈ splitIntoRecords 16384 bytes) :
    r.length ≤ 16384 :=
  splitIntoRecords_record_len_le_max 16384 bytes r (by decide) hmem

private theorem splitIntoRecords_go_nonempty (maxRec : Nat) (hpos : 0 < maxRec) :
    ∀ (fuel : Nat) (cur : List UInt8) (r : List UInt8),
      r ∈ splitIntoRecords.go maxRec fuel cur → 0 < r.length
  | 0, _, _, hmem => by simp [splitIntoRecords.go] at hmem
  | fuel + 1, cur, r, hmem => by
      unfold splitIntoRecords.go at hmem
      cases cur with
      | nil => simp at hmem
      | cons b bs =>
          simp only [List.isEmpty_cons, Bool.false_eq_true, ↓reduceIte, List.mem_cons] at hmem
          cases hmem with
          | inl heq =>
              subst heq
              simp only [List.length_take, List.length_cons]
              omega
          | inr htail =>
              exact splitIntoRecords_go_nonempty maxRec hpos fuel ((b :: bs).drop maxRec) r htail

theorem splitIntoRecords_nonempty_records (maxRec : Nat) (bytes r : List UInt8)
    (hpos : 0 < maxRec) (hmem : r ∈ splitIntoRecords maxRec bytes) :
    0 < r.length := by
  unfold splitIntoRecords at hmem
  have hne : (maxRec == 0) = false := by
    cases maxRec with
    | zero => omega
    | succ _ => rfl
  simp only [hne, Bool.false_eq_true, ↓reduceIte] at hmem
  exact splitIntoRecords_go_nonempty maxRec hpos (bytes.length + 1) bytes r hmem

-- ============================================================================
-- 3. Fail-Closed `.roslab` SPKI SHA-256 Pin Allowlist Model
-- ============================================================================

structure SpkiPinEntry where
  host : String
  pinHash : Nat
  deriving DecidableEq, Repr

def verifySpkiPin (allowlist : List SpkiPinEntry) (host : String) (pinHash : Nat) : Bool :=
  allowlist.any (fun e => e.host == host && e.pinHash == pinHash)

theorem spki_pin_fail_closed_empty (host : String) (pinHash : Nat) :
    verifySpkiPin [] host pinHash = false := rfl

theorem spki_pin_accepts_registered (allowlist : List SpkiPinEntry) (host : String) (pinHash : Nat)
    (hmem : { host := host, pinHash := pinHash } ∈ allowlist) :
    verifySpkiPin allowlist host pinHash = true := by
  unfold verifySpkiPin
  exact List.any_eq_true.mpr ⟨{ host := host, pinHash := pinHash }, hmem, by simp⟩

theorem spki_pin_rejects_unpinned_host_counterexample :
    verifySpkiPin [{ host := "api.anthropic.com", pinHash := 42 }] "evil.example.com" 42 = false := by
  decide

-- ============================================================================
-- 4. Zygote Post-`os::fork()` Zero-CoW, FD Teardown & Entropy Isolation + Negatives
-- ============================================================================

theorem zygote_post_fork_zero_cow_dirty_on_frozen_pages
    (frozen parentFds : List Nat) (pSeed cSeed childEpfd : Nat) :
    let z := spawnIsolatedChild frozen parentFds pSeed cSeed childEpfd
    z.childWrites = [] ∧ ∀ p ∈ z.childWrites, p ∉ z.frozenPages := by
  simp [spawnIsolatedChild]

theorem post_fork_fd_and_entropy_isolation
    (frozen parentFds : List Nat) (pSeed cSeed childEpfd : Nat)
    (hFd : childEpfd ∉ parentFds) (hSeed : cSeed ≠ pSeed) :
    zygoteChildIsolated (spawnIsolatedChild frozen parentFds pSeed cSeed childEpfd) := by
  refine ⟨?_, ?_, ?_⟩
  · intro p hp
    simp [spawnIsolatedChild] at hp
  · intro fd hfd
    simp [spawnIsolatedChild] at hfd
    subst hfd
    exact hFd
  · simpa [spawnIsolatedChild] using hSeed

/-- Writing to a private page disjoint from `frozenPages` preserves full Zygote isolation. -/
theorem zygote_disjoint_write_preserves_isolation (z : ZygoteChildState) (p : Nat)
    (hIso : zygoteChildIsolated z) (hPriv : p ∉ z.frozenPages) :
    zygoteChildIsolated { z with childWrites := p :: z.childWrites } := by
  rcases hIso with ⟨hW, hF, hS⟩
  refine ⟨?_, hF, hS⟩
  intro q hq
  simp only [List.mem_cons] at hq
  cases hq with
  | inl heq => subst heq; exact hPriv
  | inr htail => exact hW q htail

/-- Opening a new child FD disjoint from `parentFds` preserves full Zygote isolation. -/
theorem zygote_add_fresh_fd_preserves_isolation (z : ZygoteChildState) (fd : Nat)
    (hIso : zygoteChildIsolated z) (hFresh : fd ∉ z.parentFds) :
    zygoteChildIsolated { z with childOpenFds := fd :: z.childOpenFds } := by
  rcases hIso with ⟨hW, hF, hS⟩
  refine ⟨hW, ?_, hS⟩
  intro f hf
  simp only [List.mem_cons] at hf
  cases hf with
  | inl heq => subst heq; exact hFresh
  | inr htail => exact hF f htail

/-- Negative counterexample 1: reusing parent PRNG/nonce seed (`childSeed = parentSeed`)
    violates `zygoteChildIsolated` (prevents catastrophic AES-GCM nonce reuse!). -/
theorem zygote_nonce_reuse_rejected (frozen parentFds : List Nat) (pSeed childEpfd : Nat) :
    ¬ zygoteChildIsolated (spawnIsolatedChild frozen parentFds pSeed pSeed childEpfd) := by
  intro hIso
  exact hIso.2.2 rfl

/-- Negative counterexample 2: retaining an inherited parent `epfd`/`sigfd`/`listen_fd`
    violates `zygoteChildIsolated` (prevents cross-process FD wakeup races!). -/
theorem zygote_inherited_epfd_rejected (frozen parentFds : List Nat)
    (pSeed cSeed inheritedFd : Nat) (hInh : inheritedFd ∈ parentFds) :
    ¬ zygoteChildIsolated (spawnIsolatedChild frozen parentFds pSeed cSeed inheritedFd) := by
  intro hIso
  exact hIso.2.1 inheritedFd (by simp [spawnIsolatedChild]) hInh

/-- Negative counterexample 3: mutating any page in `frozenPages` violates
    `zygoteChildIsolated` (prevents CoW dirtying of frozen catalog/prefix pages!). -/
theorem zygote_frozen_page_write_rejected (z : ZygoteChildState) (p : Nat)
    (hFrozen : p ∈ z.frozenPages) :
    ¬ zygoteChildIsolated { z with childWrites := p :: z.childWrites } := by
  intro hIso
  exact hIso.1 p (by simp) hFrozen

theorem zygote_two_children_disjoint_seeds (frozen parentFds : List Nat)
    (pSeed s1 s2 ep1 ep2 : Nat) (hDistinct : s1 ≠ s2) :
    (spawnIsolatedChild frozen parentFds pSeed s1 ep1).childSeed ≠
      (spawnIsolatedChild frozen parentFds pSeed s2 ep2).childSeed := by
  simpa [spawnIsolatedChild] using hDistinct

-- ============================================================================
-- 5. Master Wave-23 Frozen Contract Theorem (`W23ContractProp`)
-- ============================================================================

theorem v22_all_sound : RaisinFormal.Contracts.V20_22.W23ContractProp := by
  refine ⟨?_, ?_, ?_⟩
  · exact aes128_gcm_ctr32_non_overlap
  · exact tls13_seal_gather_plaintext_equivalence
  · exact post_fork_fd_and_entropy_isolation

#print axioms v22_all_sound

end Proofs.V22AesAndZygote
