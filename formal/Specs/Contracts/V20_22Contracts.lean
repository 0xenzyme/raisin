-- SPDX-License-Identifier: LicenseRef-MITNC-1.0

/-!
# Frozen Read-Only Wave-21..23 Formal Contracts (`M-022`)

Strictly read-only specification file frozen by Master (`M-022`) OUTSIDE `VER-022..024`
`owned_paths`. Verification leaves (`formal/Proofs/V20ProverHardening.lean`,
`V21ExtentAndSlabAbi.lean`, `V22AesAndZygote.lean`) MUST import and prove these exact
contract propositions without weakening definitions or modifying this file.

Pure Lean 4.29 (`Init`-only, zero Mathlib, `0 sorry`, `0 axiom`, standard axioms only).
-/

namespace RaisinFormal.Contracts.V20_22

-- ============================================================================
-- Part 1: Wave-21 Executable Prover Contracts (#52, #49, #50, #51, #53, #56)
-- ============================================================================

structure DbmEdge where
  src : Nat
  dst : Nat
  bound : Int
  deriving DecidableEq, Repr

/-- Semantics: `val(src) - val(dst) <= bound`. -/
def edgeSatisfied (val : Nat → Int) (e : DbmEdge) : Prop :=
  val e.src - val e.dst ≤ e.bound

def graphSatisfied (val : Nat → Int) (g : List DbmEdge) : Prop :=
  ∀ e ∈ g, edgeSatisfied val e

/-- 1-pivot Fourier-Motzkin elimination of dead VReg `dead`:
    keeps all edges not touching `dead` and splices every `u -> dead -> w` pair
    (`u != w`, `u != dead`, `w != dead`) into `u -> w` with `c1 + c2`. -/
def eliminateDeadNodePivot (dead : Nat) (g : List DbmEdge) : List DbmEdge :=
  let kept := g.filter (fun e => e.src != dead && e.dst != dead)
  let incoming := g.filter (fun e => e.dst == dead && e.src != dead)
  let outgoing := g.filter (fun e => e.src == dead && e.dst != dead)
  let spliced := incoming.flatMap fun e1 =>
    outgoing.filterMap fun e2 =>
      if e1.src != e2.dst then some { src := e1.src, dst := e2.dst, bound := e1.bound + e2.bound }
      else none
  kept ++ spliced

/-- Naive (buggy) node drop without transitive splicing — for negative counterexample. -/
def naiveDropDeadNode (dead : Nat) (g : List DbmEdge) : List DbmEdge :=
  g.filter (fun e => e.src != dead && e.dst != dead)

structure Interval where
  lo : Int
  hi : Int
  deriving DecidableEq, Repr

def Interval.contains (iv : Interval) (x : Int) : Prop :=
  iv.lo ≤ x ∧ x ≤ iv.hi

/-- Finite-height CFG join of slice-length intervals (`#49`, zero fresh VRegs). -/
def meetInterval (a b : Interval) : Interval :=
  { lo := min a.lo b.lo, hi := max a.hi b.hi }

/-- Guard-to-diff lower-bound propagation (`#50`): `x >= v.lo + c` when `v - x <= -c` (i.e. `x - v >= c`). -/
def tightenLowerFromDiff (vLo diffBound : Int) : Int :=
  vLo - diffBound

/-- Unsigned `BitVec 64` right shift transfer (`#51`), guarded by `k < 64`. -/
def ushrInterval (lo hi k : Nat) : Option (Nat × Nat) :=
  if k < 64 then some (lo >>> k, hi >>> k) else none

/-- Unsigned `BitVec 64` left shift transfer (`#51`), guarded by `k < 64` and non-overflow. -/
def ushlInterval (lo hi k : Nat) : Option (Nat × Nat) :=
  if k < 64 && hi < (1 <<< (64 - k)) then some (lo <<< k, hi <<< k) else none

/-- Contract-ingestion interval intersection (`#56`, commutative & associative -> permutation invariant). -/
def intersectInterval (a b : Interval) : Interval :=
  { lo := max a.lo b.lo, hi := min a.hi b.hi }

def ingestIntervals (init : Interval) (clauses : List Interval) : Interval :=
  clauses.foldl intersectInterval init

def W21ContractProp : Prop :=
  -- (#52) 1-pivot FM elimination preserves soundness AND preserves transitive entailment across `dead`
  (∀ (dead : Nat) (g : List DbmEdge) (val : Nat → Int),
    graphSatisfied val g → graphSatisfied val (eliminateDeadNodePivot dead g)) ∧
  (∀ (u dead w : Nat) (c1 c2 : Int) (g : List DbmEdge),
    u ≠ dead → w ≠ dead → u ≠ w →
    { src := u, dst := dead, bound := c1 } ∈ g →
    { src := dead, dst := w, bound := c2 } ∈ g →
    { src := u, dst := w, bound := c1 + c2 } ∈ eliminateDeadNodePivot dead g) ∧
  -- (#52 negative witness) Naive edge drop loses `0 -> 2` transitive edge
  (let g : List DbmEdge := [{ src := 0, dst := 1, bound := 0 }, { src := 1, dst := 2, bound := 0 }]
   { src := 0, dst := 2, bound := 0 } ∈ eliminateDeadNodePivot 1 g ∧
   { src := 0, dst := 2, bound := 0 } ∉ naiveDropDeadNode 1 g) ∧
  -- (#49) CFG interval meet contains both predecessors
  (∀ (a b : Interval) (x : Int),
    (a.contains x ∨ b.contains x) → (meetInterval a b).contains x) ∧
  -- (#50) Guard lower bound + diff edge implies target lower bound
  (∀ (x v vLo d : Int), vLo ≤ v → v - x ≤ d → tightenLowerFromDiff vLo d ≤ x) ∧
  -- (#51) Unsigned shift transfer soundness + negative k=64 witness
  (∀ (v lo hi k : Nat), lo ≤ v → v ≤ hi → k < 64 →
    lo >>> k ≤ v >>> k ∧ v >>> k ≤ hi >>> k ∧ v >>> k ≤ v) ∧
  (ushrInterval 0 255 64 = none) ∧
  -- (#53) `a <= b ∧ a != b` refines to `a - b <= -1`
  (∀ (a b : Int), a - b ≤ 0 → a ≠ b → a - b ≤ -1) ∧
  -- (#56) `ingestIntervals` is invariant under adjacent swaps (hence all permutations)
  (∀ (init a b : Interval) (rest : List Interval),
    ingestIntervals init (a :: b :: rest) = ingestIntervals init (b :: a :: rest))

-- ============================================================================
-- Part 2: Wave-22 Shared Cross-Repo Contracts (`ExtentFreeze`, `SlabABI v1`,
--         `ProfileCascadeV1`, `LineageGcV1`, `#8` `[T; N]`)
-- ============================================================================

inductive ArenaBacking where
  | stackTier1
  | mmapPageAligned
  deriving DecidableEq, Repr

structure ExtentFreezeState where
  stackTier1Regions : List Nat
  leasedRegions : List Nat
  frozenRegions : List Nat
  deriving DecidableEq, Repr

inductive FreezeVerdict where
  | ok (st : ExtentFreezeState)
  | errLeaseReset
  | errLeaseFreeze
  | errArenaWriteFrozen
  | errStackArenaFreeze
  deriving DecidableEq, Repr

def stepExtentUnmap (st : ExtentFreezeState) (reg : Nat) : FreezeVerdict :=
  if reg ∈ st.leasedRegions then .errLeaseReset else .ok st

def stepArenaFreeze (st : ExtentFreezeState) (reg : Nat) : FreezeVerdict :=
  if reg ∈ st.leasedRegions then .errLeaseFreeze
  else if reg ∈ st.stackTier1Regions then .errStackArenaFreeze
  else .ok { st with frozenRegions := reg :: st.frozenRegions }

def stepMutWrite (st : ExtentFreezeState) (reg : Nat) : FreezeVerdict :=
  if reg ∈ st.frozenRegions then .errArenaWriteFrozen else .ok st

/-- Interprocedural `F02` check: calling a callee that freezes `argReg` while passing any
    mutating sibling arg sharing `argReg` MUST reject with `errArenaWriteFrozen`. -/
def stepCallFreezingCallee (st : ExtentFreezeState) (freezeArgReg : Nat)
    (siblingMutRegs : List Nat) : FreezeVerdict :=
  if freezeArgReg ∈ siblingMutRegs then .errArenaWriteFrozen
  else stepArenaFreeze st freezeArgReg

-- Byte-exact Little-Endian helpers for `SlabABI v1`
def putU16LE (v : Nat) : List UInt8 :=
  [UInt8.ofNat (v &&& 0xFF), UInt8.ofNat ((v >>> 8) &&& 0xFF)]

def putU32LE (v : Nat) : List UInt8 :=
  [ UInt8.ofNat (v &&& 0xFF),
    UInt8.ofNat ((v >>> 8) &&& 0xFF),
    UInt8.ofNat ((v >>> 16) &&& 0xFF),
    UInt8.ofNat ((v >>> 24) &&& 0xFF) ]

def putU64LE (v : Nat) : List UInt8 :=
  putU32LE (v &&& 0xFFFFFFFF) ++ putU32LE (v >>> 32)

def getU16LE (bs : List UInt8) (off : Nat) : Option Nat :=
  match bs[off]?, bs[off + 1]? with
  | some b0, some b1 => some (b0.toNat ||| (b1.toNat <<< 8))
  | _, _ => none

def getU32LE (bs : List UInt8) (off : Nat) : Option Nat :=
  match bs[off]?, bs[off + 1]?, bs[off + 2]?, bs[off + 3]? with
  | some b0, some b1, some b2, some b3 =>
      some (b0.toNat ||| (b1.toNat <<< 8) ||| (b2.toNat <<< 16) ||| (b3.toNat <<< 24))
  | _, _, _, _ => none

def getU64LE (bs : List UInt8) (off : Nat) : Option Nat :=
  match getU32LE bs off, getU32LE bs (off + 4) with
  | some lo, some hi => some (lo ||| (hi <<< 32))
  | _, _ => none

/-- Exact 32-byte zero-padding Little-Endian `SpineEntryV1` (`P0-TRAP-01`). -/
structure SpineEntryV1 where
  tsTag : Nat       -- 64-bit: [0..48)=ts_ms, [48..52)=ext_id(0..7), [52..56)=record_kind(1..8), [56..64)=flags
  seqDelta : Nat    -- u32
  nodeId : Nat      -- u32
  parentId : Nat    -- u32
  off : Nat         -- u32 (64B-aligned)
  len : Nat         -- u32 (64B-aligned)
  entryCrc32c : Nat -- u32
  deriving DecidableEq, Repr

def SpineEntryV1.wellFormed (e : SpineEntryV1) : Prop :=
  e.tsTag < 2 ^ 64 ∧ e.seqDelta < 2 ^ 32 ∧ e.nodeId < 2 ^ 32 ∧
  e.parentId < 2 ^ 32 ∧ e.off < 2 ^ 32 ∧ e.len < 2 ^ 32 ∧ e.entryCrc32c < 2 ^ 32

def encodeSpineEntryV1 (e : SpineEntryV1) : List UInt8 :=
  putU64LE e.tsTag ++ putU32LE e.seqDelta ++ putU32LE e.nodeId ++
  putU32LE e.parentId ++ putU32LE e.off ++ putU32LE e.len ++ putU32LE e.entryCrc32c

def decodeSpineEntryV1 (bs : List UInt8) : Option SpineEntryV1 :=
  if bs.length != 32 then none
  else
    match getU64LE bs 0, getU32LE bs 8, getU32LE bs 12, getU32LE bs 16,
          getU32LE bs 20, getU32LE bs 24, getU32LE bs 28 with
    | some ts, some sd, some nid, some pid, some o, some l, some crc =>
        some { tsTag := ts, seqDelta := sd, nodeId := nid, parentId := pid,
               off := o, len := l, entryCrc32c := crc }
    | _, _, _, _, _, _, _ => none

/-- Castagnoli CRC32C (bit-by-bit polynomial `0x82F63B78`) matching hardware SSE4.2 / ARMv8 CRC32C. -/
private def crc32cBit (acc : UInt32) : UInt32 :=
  if (acc &&& 1) != 0 then (acc >>> 1) ^^^ 0x82F63B78 else acc >>> 1

def crc32cByte (acc : UInt32) (b : UInt8) : UInt32 :=
  let x := acc ^^^ b.toUInt32
  crc32cBit (crc32cBit (crc32cBit (crc32cBit (crc32cBit (crc32cBit (crc32cBit (crc32cBit x)))))))

def crc32cList (seed : UInt32) (bs : List UInt8) : UInt32 :=
  (bs.foldl crc32cByte (seed ^^^ 0xFFFFFFFF)) ^^^ 0xFFFFFFFF

/-- Torn-tail spine prefix recovery: counts maximal contiguous valid 32B entries from byte 0. -/
def countValidSpineEntries (bs : List UInt8) (checkEntry : SpineEntryV1 → Bool) : Nat :=
  let rec go : Nat → List UInt8 → Nat
    | 0, _ => 0
    | fuel + 1, cur =>
        if cur.length < 32 then 0
        else
          match decodeSpineEntryV1 (cur.take 32) with
          | some e => if checkEntry e then 1 + go fuel (cur.drop 32) else 0
          | none => 0
  go (bs.length / 32 + 1) bs

/-- `ProfileCascadeV1` (`ZPP-014`): L1 Tab -> L2 Page approval rank non-escalation. -/
inductive ApprovalLevel where
  | readOnly
  | workspaceWrite
  | fullAccess
  deriving DecidableEq, Repr

def ApprovalLevel.rank : ApprovalLevel → Nat
  | .readOnly => 0
  | .workspaceWrite => 1
  | .fullAccess => 2

def minApproval (a b : ApprovalLevel) : ApprovalLevel :=
  if a.rank ≤ b.rank then a else b

def resolveEffectiveApproval (globalLvl : ApprovalLevel) (tabOvr pageOvr : Option ApprovalLevel)
    (explicitConfirm : Bool) : ApprovalLevel :=
  let tabEff := tabOvr.getD globalLvl
  match pageOvr with
  | none => tabEff
  | some p => if explicitConfirm then p else minApproval tabEff p

/-- `LineageGcV1`: Depth-8 coalescing bound & non-shrinking WORM zero-SIGBUS law. -/
def nextExtentChainDepth (parentDepth : Nat) (maxDepth : Nat := 8) : Nat :=
  if parentDepth < maxDepth then parentDepth + 1 else maxDepth

def W22ContractProp : Prop :=
  -- (1) ExtentPool & ArenaFreeze operational soundness (incl. F02 & StackTier1 traps)
  (∀ st reg, reg ∈ st.leasedRegions → stepExtentUnmap st reg = .errLeaseReset) ∧
  (∀ st reg, reg ∈ st.stackTier1Regions → reg ∉ st.leasedRegions →
    stepArenaFreeze st reg = .errStackArenaFreeze) ∧
  (∀ st reg st', stepArenaFreeze st reg = .ok st' → stepMutWrite st' reg = .errArenaWriteFrozen) ∧
  (∀ st reg sibs, reg ∈ sibs → stepCallFreezingCallee st reg sibs = .errArenaWriteFrozen) ∧
  -- (2) Non-Shrinking WORM Inode Law: monotone `st_size` guarantees `0-SIGBUS`
  (∀ (stSize1 stSize2 mappedEnd : Nat),
    stSize1 ≤ stSize2 → mappedEnd ≤ stSize1 → mappedEnd ≤ stSize2) ∧
  -- (3) Exact 32-byte zero-padding LE `SpineEntryV1` length & round-trip injectivity
  (∀ e : SpineEntryV1, (encodeSpineEntryV1 e).length = 32) ∧
  (∀ e : SpineEntryV1, e.wellFormed → decodeSpineEntryV1 (encodeSpineEntryV1 e) = some e) ∧
  -- (4) Torn-tail spine recovery ignores any trailing `< 32B` partial write
  (∀ (validPrefix tornTail : List UInt8) (chk : SpineEntryV1 → Bool),
    validPrefix.length % 32 = 0 → tornTail.length < 32 →
    (∀ k, k < validPrefix.length / 32 →
      ∃ e, decodeSpineEntryV1 ((validPrefix.drop (32 * k)).take 32) = some e ∧ chk e = true) →
    countValidSpineEntries (validPrefix ++ tornTail) chk = validPrefix.length / 32) ∧
  -- (5) `ProfileCascadeV1` non-escalation when `explicitConfirm = false`
  (∀ g t p, (resolveEffectiveApproval g t p false).rank ≤ (t.getD g).rank) ∧
  -- (6) `LineageGcV1` Depth-8 VMA cap & `#8` strided `[T; N]` Table offset bounds
  (∀ d, d ≤ 8 → nextExtentChainDepth d 8 ≤ 8) ∧
  (∀ (row idx nRows arrLen : Nat), row < nRows → idx < arrLen → row * arrLen + idx < nRows * arrLen)

-- ============================================================================
-- Part 3: Wave-23 AES-GCM, `tls13_seal_gather` & Zygote Post-Fork Contracts
-- ============================================================================

/-- Record-chunking model for `tls13_seal_gather` (max 16 KiB TLS plaintext per record). -/
def splitIntoRecords (maxRec : Nat) (bytes : List UInt8) : List (List UInt8) :=
  if maxRec == 0 then [bytes]
  else
    let rec go : Nat → List UInt8 → List (List UInt8)
      | 0, _ => []
      | fuel + 1, cur =>
          if cur.isEmpty then []
          else cur.take maxRec :: go fuel (cur.drop maxRec)
    go (bytes.length + 1) bytes

structure ZygoteChildState where
  frozenPages : List Nat
  parentFds : List Nat
  childOpenFds : List Nat
  parentSeed : Nat
  childSeed : Nat
  childWrites : List Nat
  deriving DecidableEq, Repr

def zygoteChildIsolated (z : ZygoteChildState) : Prop :=
  (∀ p ∈ z.childWrites, p ∉ z.frozenPages) ∧
  (∀ fd ∈ z.childOpenFds, fd ∉ z.parentFds) ∧
  z.childSeed ≠ z.parentSeed

def spawnIsolatedChild (frozen parentFds : List Nat) (parentSeed freshEntropy : Nat)
    (childEpfd : Nat) : ZygoteChildState :=
  { frozenPages := frozen,
    parentFds := parentFds,
    childOpenFds := [childEpfd],
    parentSeed := parentSeed,
    childSeed := freshEntropy,
    childWrites := [] }

def W23ContractProp : Prop :=
  -- (1) AES-128-GCM 32-bit counter non-wrap under RFC 8446 / NIST SP 800-38D §5.2.1.1:
  --     `lenBytes <= 2^36 - 32` => `N = (lenBytes + 15)/16 <= 2^32 - 2` blocks;
  --     J0 uses counter 1, payload blocks use counters `2..=N+1 <= 2^32 - 1 < 2^32`.
  (∀ lenBytes : Nat, lenBytes ≤ (2 ^ 36 - 32) → (lenBytes + 15) / 16 + 1 < 2 ^ 32) ∧
  -- (2) `tls13_seal_gather` plaintext equivalence (`concat (splitIntoRecords maxRec (concat chunks)) = concat chunks`)
  (∀ (maxRec : Nat) (chunks : List (List UInt8)),
    0 < maxRec → (splitIntoRecords maxRec chunks.flatten).flatten = chunks.flatten) ∧
  -- (3) Zygote post-`os::fork()` zero-CoW frozen page & FD/entropy isolation
  (∀ frozen parentFds pSeed cSeed childEpfd,
    childEpfd ∉ parentFds → cSeed ≠ pSeed →
    zygoteChildIsolated (spawnIsolatedChild frozen parentFds pSeed cSeed childEpfd))

end RaisinFormal.Contracts.V20_22
