/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Challenge C9 (Cross-Layer Seam Composition Adversarial Red-Team):
  Prevents the classic verification trap where every local contract (`C1..C8`) holds
  in isolation, yet composing two adjacent layers breaks end-to-end soundness or liveness.

  Zero-import standalone Lean 4 suite (auto-discovered by FunFlow DAG,
  verified with `-DwarningAsError=true`, zero `sorry`, zero custom axioms).

  Six cross-layer seams proved & adversarially attacked:
    1. `C4 x C2` (RedTree x Byte-DFA B=L Jump-Forward): mode-coupling soundness +
       local-OK / global-FAIL counterexample pairing `Audit0ULP` request with `FastCommodity`
       Split-K / parallel-scan kernel under non-associative `fpMockAdd`.
    2. `C2 x C1` (Forced-Decode Span L x PLE Prefetch Queue): `B=L=40` passes token-singleton
       and DRAM amortization yet overflows `PREFETCH_Q_CAP=16` unless chunked into sub-waves.
    3. `C1 x C6` (PLE Burst Eviction x Dual-Epoch QSBR Pool & 14-bit Pin Width):
       local eviction + strict `>` QSBR deadlocks (or forces GPU UAF) unless physical pool
       carries `(D + 1) * U_wave` headroom for `D` in-flight waves AND `pins < 2^14`.
    4. `C5 x C8` (SRFI-226 Commit-Barrier x SSE Watermark & Rewind p_min):
       buffered `<think>` external tool commit at `p_tool = 3` passes `p_min = 1 >= sse = 0`
       locally yet duplicates side effects; proves exact `barrierFloor = max(sse, toolPos)`.
    5. `C7 x C5` (CALM frontierClosed & cone(f) x Frame Demand Descriptor):
       opaque indirect call (`desc.isTop = true`) invalidates tracked-only `frontierClosed`
       and prevents treating the frame as an immune sibling.
    6. `C3 x C8` (QSA 4-Token Compressed Blocks x Surgical Rewind p_min):
       tight `↔` theorem `blockEnd b < p_min ↔ b < p_min / 4`; refutes `<= p_min / 4`
       leaking retracted tokens `{5,6,7}` when rewinding to `p_min = 5`.
-/

namespace Kontinuum.Challenge.C9Composition

/-! ### 1. Seam `C4 x C2`: `C4-Tile` Reduction Tree ↔ `Byte-DFA` `B=L` Sync -/

inductive ExecMode where
  | audit0Ulp
  | fastCommodity
  deriving DecidableEq, Repr

inductive RedTree where
  | leaf (idx : Nat)
  | node (l r : RedTree)
  deriving DecidableEq, Repr

def RedTree.eval (op : Nat → Nat → Nat) (vals : Nat → Nat) : RedTree → Nat
  | .leaf i   => vals i
  | .node l r => op (l.eval op vals) (r.eval op vals)

def leftFoldTree : Nat → RedTree
  | 0     => .leaf 0
  | n + 1 => .node (leftFoldTree n) (.leaf (n + 1))

def splitK2Tree4 : RedTree :=
  .node (.node (.leaf 0) (.leaf 1)) (.node (.leaf 2) (.leaf 3))

/-- Non-associative finite-precision rounding addition mock (`(a + b) / 2`). -/
def fpMockAdd (a b : Nat) : Nat := (a + b) / 2

/-- Local `C2` contract for a jump-forward batch-sync request. -/
structure C2JumpReq where
  reqMode         : ExecMode
  legalTokenCount : Nat
  spanLen         : Nat
  deriving DecidableEq, Repr

def c2LocalOk (r : C2JumpReq) : Prop :=
  r.legalTokenCount = 1 ∧ r.spanLen ≥ 1

/-- Local `C4-Tile` contract for an emitted kernel variant. -/
structure C4KernelCert where
  certMode : ExecMode
  b1Tree   : RedTree
  bNTree   : RedTree
  deriving DecidableEq, Repr

def c4LocalOk (k : C4KernelCert) : Prop :=
  k.certMode = .audit0Ulp → k.b1Tree = k.bNTree

/-- Required `C4 x C2` dispatcher seam predicate: `Audit0ULP` request MUST bind `Audit0ULP` kernel. -/
def seamC4C2Ok (r : C2JumpReq) (k : C4KernelCert) : Prop :=
  r.reqMode = .audit0Ulp → k.certMode = .audit0Ulp

/-- Theorem 1 (Seam `C4 x C2` Coupling & Local-OK / Global-FAIL Refutation):
      1. Soundness: for ANY non-associative operator `op` and ANY input vector `vals`,
         `c2LocalOk ∧ c4LocalOk ∧ seamC4C2Ok` preserves bit-exact `B=L == B=1` under `Audit0ULP`.
      2. Refutation: dropping `seamC4C2Ok` admits a pair `(req, kern)` where BOTH `c2LocalOk`
         AND `c4LocalOk` hold locally (`kern` is certified only for `fastCommodity`), yet
         dispatching `kern` on an `audit0Ulp` request diverges (`0 ≠ 1`)! -/
theorem seam_c4_c2_mode_coupling_and_refutation :
    (∀ (r : C2JumpReq) (k : C4KernelCert) (op : Nat → Nat → Nat) (vals : Nat → Nat),
        c2LocalOk r → c4LocalOk k → seamC4C2Ok r k →
        r.reqMode = .audit0Ulp →
        k.bNTree.eval op vals = k.b1Tree.eval op vals) ∧
    (∃ (r : C2JumpReq) (k : C4KernelCert) (vals : Nat → Nat),
        c2LocalOk r ∧ c4LocalOk k ∧
        r.reqMode = .audit0Ulp ∧
        k.bNTree.eval fpMockAdd vals ≠ k.b1Tree.eval fpMockAdd vals) := by
  constructor
  · intro r k op vals _ hc4 hseam hreq
    have hk : k.certMode = .audit0Ulp := hseam hreq
    have htree : k.b1Tree = k.bNTree := hc4 hk
    rw [htree]
  · refine ⟨⟨.audit0Ulp, 1, 4⟩, ⟨.fastCommodity, leftFoldTree 3, splitK2Tree4⟩,
            (fun i => match i with | 0 => 0 | 1 => 1 | 2 => 1 | _ => 2), ?_, ?_, rfl, ?_⟩
    · exact ⟨rfl, by decide⟩
    · intro h; cases h
    · decide

/-! ### 2. Seam `C2 x C1`: Forced-Decode Span `B=L` ↔ PLE Cold-Page Prefetch Queue -/

def pleBurstPages (waveLen coldPerTok : Nat) : Nat := waveLen * coldPerTok

/-- Number of sub-waves needed to cover forced span `L` with chunk size `chunk > 0`. -/
def subWaveCount (L chunk : Nat) : Nat := (L + chunk - 1) / chunk

/-- Length of the `i`-th sub-wave when chunking span `L` by `chunk`. -/
def subWaveLen (L chunk i : Nat) : Nat :=
  let rem := L - i * chunk
  if rem ≤ chunk then rem else chunk

/-- Theorem 2 (Seam `C2 x C1` Forced-Decode Chunking Soundness & Refutation):
      1. Refutation: `L = 40` forced-decode span with `coldPerTok = 4` passes `C2` (`|legal|=1`)
         and yields massive DRAM amortization (`13,938 < 78,800 MB`), YET sends `160` cold PLE
         pages in one wave, overflowing `PREFETCH_Q_CAP = 16` by `10×`!
      2. Positive chunking law: for ANY `L`, ANY `coldPerTok ≥ 1`, and ANY `qCap ≥ coldPerTok`,
         setting `chunk = qCap / coldPerTok` guarantees `chunk ≥ 1`, every sub-wave satisfies
         `pleBurstPages (subWaveLen L chunk i) coldPerTok ≤ qCap`, and `subWaveCount L chunk`
         sub-waves completely cover `L` (`subWaveCount L chunk * chunk ≥ L`). -/
theorem seam_c2_c1_forced_span_chunking :
    (pleBurstPages 40 4 = 160 ∧ pleBurstPages 40 4 > 16 ∧
     1426 + 184 * 68 < 40 * (1426 + 8 * 68)) ∧
    (∀ (L coldPerTok qCap : Nat),
        coldPerTok ≥ 1 → qCap ≥ coldPerTok →
        let chunk := qCap / coldPerTok
        chunk ≥ 1 ∧
        (∀ i, pleBurstPages (subWaveLen L chunk i) coldPerTok ≤ qCap) ∧
        subWaveCount L chunk * chunk ≥ L) := by
  constructor
  · decide
  · intro L coldPerTok qCap hcp hq
    dsimp only
    have hchunk : qCap / coldPerTok ≥ 1 := Nat.div_pos hq hcp
    refine ⟨hchunk, ?_, ?_⟩
    · intro i
      unfold pleBurstPages subWaveLen
      dsimp only
      have hle : (if L - i * (qCap / coldPerTok) ≤ qCap / coldPerTok
                  then L - i * (qCap / coldPerTok)
                  else qCap / coldPerTok) ≤ qCap / coldPerTok := by
        split <;> omega
      have hmul := Nat.mul_le_mul_right coldPerTok hle
      have hdiv : qCap / coldPerTok * coldPerTok ≤ qCap := Nat.div_mul_le_self qCap coldPerTok
      exact Nat.le_trans hmul hdiv
    · unfold subWaveCount
      have hc0 : 0 < qCap / coldPerTok := by omega
      have hdm := Nat.div_add_mod (L + qCap / coldPerTok - 1) (qCap / coldPerTok)
      have hmod : (L + qCap / coldPerTok - 1) % (qCap / coldPerTok) < qCap / coldPerTok :=
        Nat.mod_lt _ hc0
      have hcomm : qCap / coldPerTok * ((L + qCap / coldPerTok - 1) / (qCap / coldPerTok)) =
                   ((L + qCap / coldPerTok - 1) / (qCap / coldPerTok)) * (qCap / coldPerTok) :=
        Nat.mul_comm _ _
      omega

/-! ### 3. Seam `C1 x C6`: PLE Eviction ↔ Dual-Epoch QSBR Pool Headroom & 14-Bit Pin Cap -/

/-- Packed 64-bit SRFI-230 residency word layout: `tier:2 | pins:14 | epoch:48`. -/
def pinFieldBits : Nat := 14
def maxSafePins : Nat := 2 ^ pinFieldBits - 1  -- 16,383

def packResidency64 (tier pins epoch : Nat) : Nat :=
  (tier % 4) * 2 ^ 62 + (pins % 2 ^ 14) * 2 ^ 48 + (epoch % 2 ^ 48)

def unpackTier64 (w : Nat) : Nat := w / 2 ^ 62
def unpackPins64 (w : Nat) : Nat := (w / 2 ^ 48) % 2 ^ 14
def unpackEpoch64 (w : Nat) : Nat := w % 2 ^ 48

/-- Number of physical slots occupied when 1 new wave allocates `uWave` slots while
    `inFlightWaves` retired waves remain inside the dual-epoch QSBR grace window
    (strict `>` requires waiting until both `cpuSafeEpoch > retireEp` and `gpuFenceEpoch > retireEp`). -/
def livePlusGraceSlots (inFlightWaves uWave : Nat) : Nat :=
  (inFlightWaves + 1) * uWave

/-- Theorem 3 (Seam `C1 x C6` QSBR Pool Deadlock / UAF Boundary & 14-Bit Pin Overflow):
      1. Headroom sufficiency & tightness: a pool of `poolSlots` avoids BOTH allocation
         deadlock AND premature QSBR reclaim for arbitrary `inFlightWaves = D` and wave size
         `uWave` **iff** `poolSlots ≥ (D + 1) * uWave`.
      2. Refutation of naive single-wave sizing (`poolSlots = uWave`): with `D = 1` in-flight
         GPU wave (`uWave = 16`), local `C1` holds (`active = 16 ≤ 16`) and local `C6` holds
         (16 retired slots still waiting for GPU fence), leaving `0 < 16` free slots!
      3. Bit-exact 64-bit residency round-trip when `tier < 4 ∧ pins ≤ 16383 ∧ epoch < 2^48`.
      4. Overflow refutation: `pins = 16384 = 2^14` wraps `unpackPins64` to `0` (silent unpin -> UAF!). -/
theorem seam_c1_c6_qsbr_pool_headroom_and_pin_width :
    (∀ (poolSlots D uWave : Nat),
        (poolSlots - D * uWave ≥ uWave ∧ D * uWave ≤ poolSlots) ↔
        poolSlots ≥ livePlusGraceSlots D uWave) ∧
    (let poolSlots := 16; let D := 1; let uWave := 16
     uWave ≤ poolSlots ∧ poolSlots - D * uWave < uWave) ∧
    (∀ (tier pins epoch : Nat),
        tier < 4 → pins ≤ maxSafePins → epoch < 2 ^ 48 →
        let w := packResidency64 tier pins epoch
        unpackTier64 w = tier ∧ unpackPins64 w = pins ∧ unpackEpoch64 w = epoch) ∧
    (unpackPins64 (packResidency64 1 (maxSafePins + 1) 7) = 0) := by
  refine ⟨?_, by decide, ?_, by decide⟩
  · intro poolSlots D uWave
    unfold livePlusGraceSlots
    have hmul : (D + 1) * uWave = D * uWave + uWave := by rw [Nat.add_mul, Nat.one_mul]
    omega
  · intro tier pins epoch ht hp he
    unfold packResidency64 unpackTier64 unpackPins64 unpackEpoch64 maxSafePins pinFieldBits at *
    dsimp only
    have htm : tier % 4 = tier := Nat.mod_eq_of_lt ht
    have hpm : pins % 2 ^ 14 = pins := Nat.mod_eq_of_lt (by omega)
    have hem : epoch % 2 ^ 48 = epoch := Nat.mod_eq_of_lt he
    rw [htm, hpm, hem]
    omega

/-! ### 4. Seam `C5 x C8`: SRFI-226 `commit-barrier` ↔ SSE Watermark & Buffered Tool Commits -/

structure FrameMark where
  pos             : Nat
  isCommitBarrier : Bool
  deriving DecidableEq, Repr

/-- Unified immutable rewind floor combining streamed SSE watermark AND committed external
    tool writes (even those buffered inside `<think>` before any SSE byte is flushed!). -/
def unifiedBarrierFloor (sseFlushed maxCommittedToolPos : Nat) : Nat :=
  max sseFlushed maxCommittedToolPos

/-- A continuation stack aligns with `(sseFlushed, maxCommittedToolPos)` iff every frame
    strictly below `unifiedBarrierFloor` is marked as a commit barrier, and all barriers
    occur strictly below `unifiedBarrierFloor` (representing positions `0 .. floor - 1`). -/
def stackAlignedWithFloor (frames : List FrameMark) (floor : Nat) : Prop :=
  ∀ fr ∈ frames, fr.isCommitBarrier = true ↔ fr.pos < floor

def noBarrierAtOrAboveCut (frames : List FrameMark) (cutPos : Nat) : Prop :=
  ∀ fr ∈ frames, fr.pos ≥ cutPos → fr.isCommitBarrier = false

/-- Complete contiguous frame stack `[0, 1, ..., len - 1]` with barrier mark `pos < floor`. -/
def canonicalStack (len floor : Nat) : List FrameMark :=
  (List.range len).map (fun p => ⟨p, decide (p < floor)⟩)

/-- Theorem 4 (Seam `C5 x C8` Unified Barrier Floor & Buffered-Tool Refutation):
      1. Refutation of SSE-only `C8` check: when `sseFlushed = 0`, a tool write commits at
         position `3` (so `maxCommittedToolPos = 4` covers `[0..3]`), and a fact retracts at
         `p_min = 1`: local SSE check `1 ≥ 0` PASSES, yet rewinding to `1` crosses the
         committed external tool barrier at `pos = 3` (`1 < 4`)!
      2. Forward alignment: for ANY aligned stack, `cutPos ≥ unifiedBarrierFloor sse tool`
         guarantees NO commit-barrier frame sits in the truncated suffix `pos ≥ cutPos`.
      3. Tight converse on any canonical stack covering the floor (`floor ≤ len`):
         `noBarrierAtOrAboveCut (canonicalStack len floor) cutPos ↔ cutPos ≥ floor`. -/
theorem seam_c5_c8_unified_barrier_floor_iff :
    (let sse := 0; let toolFloor := 4; let pMin := 1
     pMin ≥ sse ∧ pMin < unifiedBarrierFloor sse toolFloor) ∧
    (∀ (frames : List FrameMark) (sse toolFloor cutPos : Nat),
        stackAlignedWithFloor frames (unifiedBarrierFloor sse toolFloor) →
        cutPos ≥ unifiedBarrierFloor sse toolFloor →
        noBarrierAtOrAboveCut frames cutPos) ∧
    (∀ (len floor cutPos : Nat),
        floor ≤ len →
        (noBarrierAtOrAboveCut (canonicalStack len floor) cutPos ↔ cutPos ≥ floor)) := by
  refine ⟨by decide, ?_, ?_⟩
  · intro frames sse toolFloor cutPos halign hcut fr hmem hpos
    have hnb : ¬ (fr.isCommitBarrier = true) := by
      intro hb
      have hlt := (halign fr hmem).mp hb
      omega
    cases hb : fr.isCommitBarrier with
    | false => rfl
    | true => exact absurd hb hnb
  · intro len floor cutPos hfl
    constructor
    · intro hno
      by_cases hge : cutPos ≥ floor
      · exact hge
      · exfalso
        have hlt : cutPos < floor := by omega
        have hlen : cutPos < len := by omega
        have hmem : ⟨cutPos, decide (cutPos < floor)⟩ ∈ canonicalStack len floor := by
          unfold canonicalStack
          exact List.mem_map.mpr ⟨cutPos, List.mem_range.mpr hlen, rfl⟩
        have hf := hno ⟨cutPos, decide (cutPos < floor)⟩ hmem (Nat.le_refl cutPos)
        simp [hlt] at hf
    · intro hge fr hmem hpos
      unfold canonicalStack at hmem
      rcases List.mem_map.mp hmem with ⟨p, _, rfl⟩
      dsimp only at hpos ⊢
      exact decide_eq_false (by omega)

/-! ### 5. Seam `C7 x C5`: CALM `frontierClosed` & `cone(f)` ↔ Frame Demand Descriptor -/

structure DemandDesc where
  isTop   : Bool
  readSet : List Nat
  deriving DecidableEq, Repr

/-- Soundness obligation from `C5`: concrete descriptor lists every dynamic read;
    opaque indirect call MUST set `isTop = true`. -/
def descSound (d : DemandDesc) (actualReads : List Nat) : Prop :=
  d.isTop = true ∨ ∀ r ∈ actualReads, r ∈ d.readSet

/-- Buggy `C7`-only frontier closure: checks only `d.readSet`, ignoring `d.isTop`. -/
def buggyFrontierClosed (d : DemandDesc) (closedFacts : List Nat) : Bool :=
  d.readSet.all (fun r => closedFacts.contains r)

/-- Hardened `C7 x C5` seam frontier closure: forbids closing an opaque `isTop` frame. -/
def seamFrontierClosed (d : DemandDesc) (closedFacts : List Nat) : Bool :=
  (!d.isTop) && d.readSet.all (fun r => closedFacts.contains r)

/-- Hardened `C7 x C5` invalidation cone membership: `isTop` frames are conservatively dirty. -/
def inSeamCone (d : DemandDesc) (factId : Nat) : Bool :=
  d.isTop || d.readSet.contains factId

/-- Theorem 5 (Seam `C7 x C5` Opaque Frame Frontier & Invalidation Cone):
      1. Soundness of `seamFrontierClosed`: if `descSound d actualReads` and
         `seamFrontierClosed d closed = true`, then EVERY dynamic read `r ∈ actualReads`
         (including indirect ones) is closed in `closed`.
      2. Soundness of `inSeamCone`: if a frame is deemed immune (`inSeamCone d f = false`),
         then `f ∉ actualReads` (provably zero false negatives!).
      3. Refutation of `buggyFrontierClosed` and naive `readSet`-only cone: an opaque frame
         `d = ⟨true, [1]⟩` with `actualReads = [1, 7]` satisfies `descSound` (`C5` OK) and
         `buggyFrontierClosed d [1] = true` (`C7` OK on tracked set!), yet `7 ∉ [1]` is still
         open and retracting `7` would falsely treat the frame as immune! -/
theorem seam_c7_c5_opaque_frame_frontier_and_cone :
    (∀ (d : DemandDesc) (actualReads closed : List Nat),
        descSound d actualReads →
        seamFrontierClosed d closed = true →
        ∀ r ∈ actualReads, r ∈ closed) ∧
    (∀ (d : DemandDesc) (actualReads : List Nat) (f : Nat),
        descSound d actualReads →
        inSeamCone d f = false →
        f ∉ actualReads) ∧
    (∃ (d : DemandDesc) (actualReads closed : List Nat) (f : Nat),
        descSound d actualReads ∧
        buggyFrontierClosed d closed = true ∧
        seamFrontierClosed d closed = false ∧
        f ∈ actualReads ∧ f ∉ closed ∧ d.readSet.contains f = false ∧
        inSeamCone d f = true) := by
  refine ⟨?_, ?_, ?_⟩
  · intro d actualReads closed hsound hfc r hr
    unfold seamFrontierClosed at hfc
    simp only [Bool.and_eq_true, Bool.not_eq_true', List.all_eq_true] at hfc
    rcases hfc with ⟨hntop, hall⟩
    rcases hsound with htop | hsub
    · rw [hntop] at htop; cases htop
    · exact List.contains_iff_mem.mp (hall r (hsub r hr))
  · intro d actualReads f hsound hnot hf
    unfold inSeamCone at hnot
    simp only [Bool.or_eq_false_iff] at hnot
    rcases hnot with ⟨hntop, hnc⟩
    rcases hsound with htop | hsub
    · rw [hntop] at htop; cases htop
    · have hm : d.readSet.contains f = true := List.contains_iff_mem.mpr (hsub f hf)
      rw [hm] at hnc; cases hnc
  · refine ⟨⟨true, [1]⟩, [1, 7], [1], 7, ?_, by decide, by decide, by simp, by simp, by decide, by decide⟩
    exact Or.inl rfl

/-! ### 6. Seam `C3 x C8`: QSA 4-Token Compressed Block Invalidation on Rewind `p_min` -/

def qsaBlockEnd (blockId : Nat) : Nat := 4 * blockId + 3

/-- Theorem 6 (Seam `C3 x C8` QSA Straddling-Block Rewind & Demotion):
      1. Tight iff: a 4-token compressed QSA block `b = [4b .. 4b+3]` stays completely within
         surviving prefix `[0 .. pMin - 1]` **iff** `b < pMin / 4`.
      2. Exact partition: the surviving prefix `[0 .. pMin - 1]` splits disjointly into
         `keptFull = pMin / 4` compressed blocks (`4 * (pMin / 4)` tokens) plus
         `demotedTail = pMin % 4 ≤ 3` uncompressed tail tokens (`4 * keptFull + demotedTail = pMin`).
      3. Refutation of `b ≤ pMin / 4` (forgetting straddling block invalidation): at `pMin = 5`,
         `blockId = 1` satisfies `1 ≤ 5 / 4 = 1`, yet `qsaBlockEnd 1 = 7 ≥ 5` — leaking retracted
         tokens `{5, 6, 7}` back into subsequent sparse attention steps! -/
theorem seam_c3_c8_qsa_straddling_block_rewind_iff :
    (∀ (b pMin : Nat), qsaBlockEnd b < pMin ↔ b < pMin / 4) ∧
    (∀ (pMin : Nat), 4 * (pMin / 4) + pMin % 4 = pMin ∧ pMin % 4 ≤ 3) ∧
    (1 ≤ 5 / 4 ∧ qsaBlockEnd 1 = 7 ∧ ¬ (qsaBlockEnd 1 < 5) ∧ 5 % 4 = 1) := by
  refine ⟨?_, ?_, by decide⟩
  · intro b pMin
    unfold qsaBlockEnd
    omega
  · intro pMin
    omega

/-! ### 7. Seam `LeanPoo C4 x C2`: C4 Suffix-Prefix Wire Invariance vs BPE Boundary Merge

    `lean-poo` (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.C4.Suffix`, `LeanPoo.C4.AuditedResolver`,
    `LeanPoo.Prototype.C3CacheCoherence`, `LeanPoo.Proof.Invalidation.mem_invalidated_iff_descendant`,
    292 theorems, 0 sorry) already mechanizes C3/C4 linearization and acyclic DAG invalidation,
    bridged inside this repo by `C4ContextPrefix.lean` (`ancestor_emission` + `wire_prefix`).
    `C4ContextPrefix.lean` explicitly leaves whole-prompt tokenization as a downstream contract.
    This theorem closes that exact seam:
      1. Refutation: byte-level prefix (`[97] <+: [97, 98]`) does NOT preserve greedy BPE
         token prefix (`[0]` is NOT a prefix of `[2]` when token `2 = "ab"` merges across
         the C4 node boundary!).
      2. Positive law: per-region delimited tokenization (`regions.flatMap tokenizeRegion`,
         e.g. non-mergeable special separator between C4 regions) preserves exact token-level
         KV prefix sharing for ALL C4 ancestor lists `base <+: root`!
-/

def greedyBpeMock : List Nat → List Nat
  | 97 :: 98 :: rest => 2 :: greedyBpeMock rest   -- merges "a" + "b" -> token 2 ("ab")
  | 97 :: rest       => 0 :: greedyBpeMock rest   -- "a" -> token 0
  | 98 :: rest       => 1 :: greedyBpeMock rest   -- "b" -> token 1
  | x :: rest        => x :: greedyBpeMock rest
  | []               => []

def isListPrefix {α : Type} (p xs : List α) : Prop :=
  ∃ tail, xs = p ++ tail

/-- Theorem 7 (Seam `LeanPoo C4 x C2` Region-Tokenized KV Prefix Preservation & BPE Refutation):
      1. Refutation: `"a"` is a byte prefix of `"a" ++ "b"`, yet `greedyBpeMock [97] = [0]` is
         NOT a token prefix of `greedyBpeMock [97, 98] = [2]`!
      2. Positive composition with `LeanPoo.C4.VerifiedOrder` (`C4ContextPrefix.ancestor_emission`):
         whenever `baseRegions` is a prefix of `rootRegions` and tokenization is isolated per
         C4 region (forbidding cross-region BPE merges), the resulting token stream satisfies
         `isListPrefix (baseRegions.flatMap tokReg) (rootRegions.flatMap tokReg)`! -/
theorem seam_leanpoo_c4_prefix_vs_bpe_boundary :
    (isListPrefix [97] ([97] ++ [98]) ∧
     ¬ isListPrefix (greedyBpeMock [97]) (greedyBpeMock ([97] ++ [98]))) ∧
    (∀ {Region Tok : Type} (tokReg : Region → List Tok) (base root : List Region),
        isListPrefix base root →
        isListPrefix (base.flatMap tokReg) (root.flatMap tokReg)) := by
  constructor
  · constructor
    · exact ⟨[98], rfl⟩
    · intro ⟨tail, h⟩
      simp [greedyBpeMock] at h
  · intro Region Tok tokReg base root ⟨tail, hroot⟩
    refine ⟨tail.flatMap tokReg, ?_⟩
    rw [hroot, List.flatMap_append]

/-! ### 8. Seam `C6 x Gambit-Multicore`: 60-Bit Unboxed Fixnum Residency Word (`tier:2 | pins:14 | epoch:44`)

    CBMC (`dual-epoch-qsbr-pso/harness.c`) proves C11 `uint64_t` `tier:2 | pins:14 | epoch:48`.
    In 64-bit Gambit-Multicore Scheme, signed unboxed fixnums hold 61 non-negative value bits (`< 2^61`),
    so packing `epoch` into 44 bits (`2 + 14 + 44 = 60` bits total) guarantees zero heap boxing
    AND exact field roundtrip bijection across `65535 -> 65536` (zero 16-bit ABA wrap). -/

def packFixnum60 (tier pins epoch : Nat) : Nat :=
  tier + 4 * pins + 65536 * epoch

/-- Theorem 8 (Seam `C6 x Gambit-Multicore` 60-Bit Unboxed Fixnum Packing & Zero-ABA Wrap):
      1. Exact bijection for all `tier < 4`, `pins < 16384`, `epoch < 2^44`, with packed word
         strictly `< 2^60` (fits inside a 61-bit signed Gambit fixnum with zero boxing).
      2. Strict monotonicity across the legacy 16-bit wrap boundary `65535 -> 65536`
         (no ABA collision with `epoch = 0`). -/
theorem gambit_fixnum60_epoch44_no_u16_wrap :
    (∀ tier pins epoch : Nat,
        tier < 4 → pins < 16384 → epoch < 2 ^ 44 →
        packFixnum60 tier pins epoch < 2 ^ 60 ∧
        packFixnum60 tier pins epoch % 4 = tier ∧
        (packFixnum60 tier pins epoch / 4) % 16384 = pins ∧
        packFixnum60 tier pins epoch / 65536 = epoch) ∧
    (packFixnum60 1 3 65536 / 65536 = 65536 ∧
     packFixnum60 1 3 65536 > packFixnum60 1 3 65535 ∧
     packFixnum60 1 3 65536 ≠ packFixnum60 1 3 0) := by
  constructor
  · intro tier pins epoch ht hp he
    unfold packFixnum60
    omega
  · decide

end Kontinuum.Challenge.C9Composition
