/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Red-Blue Verification of Length-Calibrated Adaptive `tau(N, M)`,
  Borderline-Rescuing Zero-Waste Water-Filling, Speculative Suffix Rollback
  Envelope Isolation, and M-Cone (`is_tree = 2`) Sparse-MIMO Shared-Spine
  3-Way Disjoint Attention Partition
  (`AdaptiveTauMconeAndSpeculativeSafety.lean`):
    1. `LeanPoo.C4.VerifiedOrder` acyclic layering across
       `AlgorithmEngineBase -> AdaptiveTauPolicy -> BorderlineWaterfill ->
       MimoSparseMconeKernel -> MimoSparseTopmDriver -> EpistemicChatMimoSparse`
       (`GLOBAL_SCC = 0`).
    2. Length-Calibrated Adaptive `tau_eff(N, M)` Monotonicity & Strict
       `strict_fs` Safety Ceiling (`[RED-NEG-AT-1]`):
       - In milli-tau units (`1000 = 1.000`, `2000 = 2.000`), `tau_eff` grows
         monotonically with `log2(N / M)` beyond reference ratio `R0 = 8`, is
         quantized onto a discrete step grid (bounding dispatch-tape invalidations),
         and is strictly capped at `tau_cap < 2000` so `strict_fs` NEVER admits
         a zero-mass uniform layer (`kept_mass = 0`).
    3. Borderline-Rescuing Zero-Waste Water-Filling Conservation (`[RED-NEG-AT-2]`):
       - Shifting `+1` Top-M slot from sharpest compliant donor (`top_m > m_min`)
         to most rescuable borderline fallback layer (`tau_eff < est_l1 <= tau_rescue`,
         `top_m < max_m`) strictly conserves `sum_l top_m(l) == M_total` and
         preserves `[m_min, max_m]` bounds on every layer.
    4. Speculative Rollback Envelope Isolation (`[RED-NEG-AT-3]`):
       - Requiring `indexed_n_kv <= pos0` (instead of the weaker `<= pos0 + B`)
         guarantees that after any speculative partial accept or cartridge branch
         rollback, no envelope block ever retains rolled-back KV entries.
    5. M-Cone (`is_tree = 2`) Sparse-MIMO 3-Way Pairwise-Disjoint Partition &
       Cross-Cone Physical Suffix Isolation (`[RED-NEG-AT-4..5]`):
       - For `cb_mode = true`, `B >= 2`, `pos0 = cb_p`:
         (a) historical deduplicated union `U ⊆ [0 .. cb_p / 32)` covers `< tail_start`,
         (b) exact spine tail covers `[tail_start .. cb_p)`,
         (c) exact private suffix covers `[cb_p .. cb_p + depth_b + 1)` at
             physical slots `cb_p + b * cb_s + (t - cb_p)`, pairwise disjoint
             across distinct cones `b1 != b2` whenever `depth_b + 1 <= cb_s`.
       - When `cb_mode = true` and `B = 1` (lone trailing lane after compaction),
         `all_sparse = false` fails closed into exact MIMO Split-K + `cb_suffix`.
    6. `LeanPoo.Proof.Patch` & `Invalidation` isolation proving adaptive `tau` /
       `top_m` mutations preserve unrelated kernel obligations while flagging
       `effTauMilli` on unsafe ceiling violations (`[RED-NEG-AT-6]`).

  Strictly grounded in `tao3k/lean-poo`: `0 sorry`, `0 axiom`, `< 800 LOC`.
-/
import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.InferenceContextSystem.AdaptiveTauMconeAndSpeculativeSafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- Section 1: Acyclic `LeanPoo.C4.VerifiedOrder` Layering
-- ============================================================================

private def adaptiveSparseGraph : Graph := ⟨[
  ⟨"AlgorithmEngineBase",     [],                           true⟩,
  ⟨"AdaptiveTauPolicy",       [["AlgorithmEngineBase"]],    false⟩,
  ⟨"BorderlineWaterfill",     [["AdaptiveTauPolicy"]],      false⟩,
  ⟨"MimoSparseMconeKernel",   [["BorderlineWaterfill"]],    false⟩,
  ⟨"MimoSparseTopmDriver",    [["MimoSparseMconeKernel"]],  false⟩,
  ⟨"EpistemicChatMimoSparse", [["MimoSparseTopmDriver"]],   false⟩,
]⟩

private def linearizedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard linearizedOrder adaptiveSparseGraph "EpistemicChatMimoSparse" ==
  some ["EpistemicChatMimoSparse",
        "MimoSparseTopmDriver",
        "MimoSparseMconeKernel",
        "BorderlineWaterfill",
        "AdaptiveTauPolicy",
        "AlgorithmEngineBase"]

theorem adaptive_sparse_c4_verified_order :
    (linearizeVerified adaptiveSparseGraph "EpistemicChatMimoSparse").isOk = true := by
  native_decide

theorem adaptive_sparse_c4_canonical_sequence :
    linearizedOrder adaptiveSparseGraph "EpistemicChatMimoSparse" =
      some ["EpistemicChatMimoSparse",
            "MimoSparseTopmDriver",
            "MimoSparseMconeKernel",
            "BorderlineWaterfill",
            "AdaptiveTauPolicy",
            "AlgorithmEngineBase"] := by
  native_decide

-- ============================================================================
-- Section 2: Length-Calibrated Adaptive `tau_eff(N, M)` & Safety Ceiling
-- ============================================================================

/-- Milli-tau scale (`1000 = 1.000`, `2000 = 2.000 = 2 * (1 - 0)`). -/
def kMilliFullL1 : Nat := 2000

/-- Reference compression ratio `R0 = 8` (`log2(8) = 3`), matching `N=128, M=16`. -/
def kRefLog2Ratio : Nat := 3

/-- Quantize `x` down to a multiple of `step` (for `step > 0`), preventing
    per-step dispatch-tape thrashing across growing context lengths. -/
def quantizeDown (x step : Nat) : Nat :=
  if step = 0 then x else (x / step) * step

/-- Discrete milli-tau calibration:
    `tau_eff(N, M) = min(tauCap, tauBase + quantizeDown(slope * excessLog2(N/M), step))`
    where `excessLog2(N/M) = max(0, Nat.log2(N / M) - kRefLog2Ratio)`. -/
def adaptiveTauMilli
    (tauBase tauCap slope step nBlocks topM : Nat) : Nat :=
  let ratio := if topM = 0 then 0 else nBlocks / topM
  let lg    := Nat.log2 ratio
  let exc   := lg - kRefLog2Ratio
  let delta := quantizeDown (slope * exc) step
  let raw   := tauBase + delta
  min tauCap (max tauBase raw)

theorem nat_log2_mono {a b : Nat} (h : a ≤ b) : Nat.log2 a ≤ Nat.log2 b := by
  by_cases ha : a = 0
  · subst ha; simp
  · have hb : b ≠ 0 := by omega
    have hPow : 2 ^ Nat.log2 a ≤ a := Nat.log2_self_le ha
    exact (Nat.le_log2 hb).mpr (Nat.le_trans hPow h)

theorem adaptiveTauMilli_ge_base
    (tauBase tauCap slope step nBlocks topM : Nat)
    (hBaseLeCap : tauBase ≤ tauCap) :
    tauBase ≤ adaptiveTauMilli tauBase tauCap slope step nBlocks topM := by
  unfold adaptiveTauMilli
  exact Nat.le_min.mpr ⟨hBaseLeCap, Nat.le_max_left _ _⟩

theorem adaptiveTauMilli_le_cap
    (tauBase tauCap slope step nBlocks topM : Nat) :
    adaptiveTauMilli tauBase tauCap slope step nBlocks topM ≤ tauCap := by
  unfold adaptiveTauMilli
  exact Nat.min_le_left _ _

theorem adaptiveTauMilli_strictly_below_full_l1
    (tauBase tauCap slope step nBlocks topM : Nat)
    (hCapSafe : tauCap < kMilliFullL1) :
    adaptiveTauMilli tauBase tauCap slope step nBlocks topM < kMilliFullL1 :=
  Nat.lt_of_le_of_lt (adaptiveTauMilli_le_cap tauBase tauCap slope step nBlocks topM) hCapSafe

theorem quantizeDown_monotone {a b step : Nat} (h : a ≤ b) :
    quantizeDown a step ≤ quantizeDown b step := by
  unfold quantizeDown
  split
  · exact h
  · exact Nat.mul_le_mul_right step (Nat.div_le_div_right h)

theorem adaptiveTauMilli_monotone_in_nBlocks
    (tauBase tauCap slope step n1 n2 topM : Nat)
    (hLe : n1 ≤ n2) :
    adaptiveTauMilli tauBase tauCap slope step n1 topM ≤
    adaptiveTauMilli tauBase tauCap slope step n2 topM := by
  unfold adaptiveTauMilli
  have hRatio : (if topM = 0 then 0 else n1 / topM) ≤
                (if topM = 0 then 0 else n2 / topM) := by
    split
    · exact Nat.le_refl 0
    · exact Nat.div_le_div_right hLe
  have hLg := nat_log2_mono hRatio
  have hExc : Nat.log2 (if topM = 0 then 0 else n1 / topM) - kRefLog2Ratio ≤
              Nat.log2 (if topM = 0 then 0 else n2 / topM) - kRefLog2Ratio :=
    Nat.sub_le_sub_right hLg kRefLog2Ratio
  have hMul := Nat.mul_le_mul_left slope hExc
  have hQ := quantizeDown_monotone (step := step) hMul
  dsimp only
  omega

/-- Exact `strict_fs` safety floor: in milli-units where `keptMassMilli ∈ [0..1000]`
    and `estL1Milli = 2000 - 2 * keptMassMilli`, any layer admitted under
    `estL1Milli ≤ tauEff ≤ tauCap < 2000` retains strictly positive probability mass! -/
def estL1Milli (keptMassMilli : Nat) : Nat :=
  kMilliFullL1 - 2 * keptMassMilli

theorem strict_fs_admitted_has_positive_mass
    (keptMassMilli tauEff tauCap : Nat)
    (hAdmit : estL1Milli keptMassMilli ≤ tauEff)
    (hEffCap : tauEff ≤ tauCap)
    (hCapSafe : tauCap < kMilliFullL1) :
    0 < keptMassMilli := by
  have hLt : kMilliFullL1 - 2 * keptMassMilli < kMilliFullL1 :=
    Nat.lt_of_le_of_lt (Nat.le_trans hAdmit hEffCap) hCapSafe
  omega

/-- `[RED-NEG-AT-1]`: Uncapped `tau = 2000` (`2.000`) admits a degenerate layer
    with `keptMassMilli = 0` into sparse mode, breaking `strict_fs` safety! -/
theorem red_neg_at_1_uncapped_tau_admits_zero_mass :
    estL1Milli 0 ≤ kMilliFullL1 ∧ ¬ (kMilliFullL1 < kMilliFullL1) := by
  decide

-- ============================================================================
-- Section 3: Borderline-Rescuing Zero-Waste Water-Filling Conservation
-- ============================================================================

def listSum : List Nat → Nat
  | []      => 0
  | x :: xs => x + listSum xs

def listUpdateAt (xs : List Nat) (idx val : Nat) : List Nat :=
  match xs, idx with
  | [], _          => []
  | _ :: tl, 0     => val :: tl
  | hd :: tl, k+1  => hd :: listUpdateAt tl k val

def getAt (xs : List Nat) (idx : Nat) : Nat :=
  match xs, idx with
  | [], _         => 0
  | hd :: _, 0    => hd
  | _ :: tl, k+1  => getAt tl k

theorem listSum_update_dec
    (xs : List Nat) (idx : Nat) (hLt : idx < xs.length) (hPos : 0 < getAt xs idx) :
    listSum (listUpdateAt xs idx (getAt xs idx - 1)) + 1 = listSum xs := by
  induction xs generalizing idx with
  | nil => cases hLt
  | cons hd tl ih =>
    cases idx with
    | zero =>
      simp [listUpdateAt, getAt, listSum] at hPos ⊢
      omega
    | succ k =>
      simp [listUpdateAt, getAt, listSum] at hLt hPos ⊢
      have hRec := ih k hLt hPos
      omega

theorem listSum_update_inc
    (xs : List Nat) (idx : Nat) (hLt : idx < xs.length) :
    listSum (listUpdateAt xs idx (getAt xs idx + 1)) = listSum xs + 1 := by
  induction xs generalizing idx with
  | nil => cases hLt
  | cons hd tl ih =>
    cases idx with
    | zero =>
      simp [listUpdateAt, getAt, listSum]
      omega
    | succ k =>
      simp [listUpdateAt, getAt, listSum] at hLt ⊢
      have hRec := ih k hLt
      omega

theorem length_listUpdateAt (xs : List Nat) (idx val : Nat) :
    (listUpdateAt xs idx val).length = xs.length := by
  induction xs generalizing idx with
  | nil => simp [listUpdateAt]
  | cons hd tl ih =>
    cases idx with
    | zero => simp [listUpdateAt]
    | succ k => simp [listUpdateAt, ih k]

theorem getAt_update_same (xs : List Nat) (idx val : Nat) (hLt : idx < xs.length) :
    getAt (listUpdateAt xs idx val) idx = val := by
  induction xs generalizing idx with
  | nil => cases hLt
  | cons hd tl ih =>
    cases idx with
    | zero => simp [listUpdateAt, getAt]
    | succ k =>
      simp [listUpdateAt, getAt] at hLt ⊢
      exact ih k hLt

theorem getAt_update_ne (xs : List Nat) (i j val : Nat) (hNe : i ≠ j) :
    getAt (listUpdateAt xs i val) j = getAt xs j := by
  induction xs generalizing i j with
  | nil => simp [listUpdateAt, getAt]
  | cons hd tl ih =>
    cases i with
    | zero =>
      cases j with
      | zero => exact absurd rfl hNe
      | succ k => simp [listUpdateAt, getAt]
    | succ m =>
      cases j with
      | zero => simp [listUpdateAt, getAt]
      | succ k =>
        simp [listUpdateAt, getAt]
        exact ih m k (fun h => hNe (congrArg Nat.succ h))

/-- Single-step Borderline-Rescuing Water-Fill transfer: `-1` from sharpest
    donor `d`, `+1` to most rescuable borderline receiver `r`. -/
def waterfillTransfer (budgets : List Nat) (d r : Nat) : List Nat :=
  let afterDonor := listUpdateAt budgets d (getAt budgets d - 1)
  listUpdateAt afterDonor r (getAt afterDonor r + 1)

theorem waterfillTransfer_conserves_sum
    (budgets : List Nat) (d r : Nat)
    (hdLt : d < budgets.length) (hrLt : r < budgets.length)
    (hdPos : 0 < getAt budgets d) :
    listSum (waterfillTransfer budgets d r) = listSum budgets := by
  unfold waterfillTransfer
  have hrLt' : r < (listUpdateAt budgets d (getAt budgets d - 1)).length := by
    rw [length_listUpdateAt]; exact hrLt
  rw [listSum_update_inc _ r hrLt']
  exact listSum_update_dec budgets d hdLt hdPos

theorem waterfillTransfer_preserves_bounds
    (budgets : List Nat) (d r mMin maxM : Nat)
    (hdLt : d < budgets.length) (hrLt : r < budgets.length)
    (hNe : d ≠ r)
    (hAll : ∀ i, i < budgets.length → mMin ≤ getAt budgets i ∧ getAt budgets i ≤ maxM)
    (hdStrict : mMin < getAt budgets d)
    (hrStrict : getAt budgets r < maxM) :
    ∀ i, i < (waterfillTransfer budgets d r).length →
      mMin ≤ getAt (waterfillTransfer budgets d r) i ∧
      getAt (waterfillTransfer budgets d r) i ≤ maxM := by
  intro i hi
  unfold waterfillTransfer at hi ⊢
  rw [length_listUpdateAt, length_listUpdateAt] at hi
  by_cases hir : r = i
  · subst hir
    have hrLt' : r < (listUpdateAt budgets d (getAt budgets d - 1)).length := by
      rw [length_listUpdateAt]; exact hrLt
    rw [getAt_update_same _ r _ hrLt']
    rw [getAt_update_ne budgets d r _ hNe]
    have hR := hAll r hrLt
    omega
  · rw [getAt_update_ne _ r i _ hir]
    by_cases hid : d = i
    · subst hid
      rw [getAt_update_same budgets d _ hdLt]
      have hD := hAll d hdLt
      omega
    · rw [getAt_update_ne budgets d i _ hid]
      exact hAll i hi

theorem waterfillTransfer_boosts_borderline_receiver
    (budgets : List Nat) (d r : Nat)
    (hrLt : r < budgets.length) (hNe : d ≠ r) :
    getAt (waterfillTransfer budgets d r) r = getAt budgets r + 1 := by
  unfold waterfillTransfer
  have hrLt' : r < (listUpdateAt budgets d (getAt budgets d - 1)).length := by
    rw [length_listUpdateAt]; exact hrLt
  rw [getAt_update_same _ r _ hrLt']
  rw [getAt_update_ne budgets d r _ hNe]

/-- `[RED-NEG-AT-2]`: Unconserved boost without decrementing a donor inflates
    the total KV budget (`sum > M_total`), violating zero-waste water-filling. -/
theorem red_neg_at_2_unconserved_boost_inflates_budget :
    let budgets := [32, 32, 32, 32]
    listSum (listUpdateAt budgets 1 (getAt budgets 1 + 1)) > listSum budgets := by
  decide

-- ============================================================================
-- Section 4: Speculative Rollback Envelope Isolation (`indexed_n_kv <= pos0`)
-- ============================================================================

/-- Historical envelope prefix length indexed for `B >= 2` waves at committed `pos0`. -/
def histEndOf (pos0 : Nat) : Nat := (pos0 / 32) * 32

theorem histEnd_le_pos0 (pos0 : Nat) : histEndOf pos0 ≤ pos0 := by
  unfold histEndOf
  omega

/-- Strict envelope freshness predicate for `B >= 2` speculative/M-Cone waves:
    `histEnd <= indexedNKv <= pos0` guarantees every indexed block `< pos0 / 32`
    is present AND no token beyond committed `pos0` polluted the envelopes. -/
def batchEnvelopeSafe (indexedNKv pos0 : Nat) : Prop :=
  histEndOf pos0 ≤ indexedNKv ∧ indexedNKv ≤ pos0

/-- Legacy weaker predicate `indexedNKv <= pos0 + B` that misses rollbacks
    where `pos0 < indexedNKv <= pos0 + B`! -/
def legacyWeakBatchCheck (indexedNKv pos0 B : Nat) : Prop :=
  histEndOf pos0 ≤ indexedNKv ∧ indexedNKv ≤ pos0 + B

/-- After a speculative `B >= 2` wave at `pos0` commits `k ∈ [1..B]` tokens
    (`posNext = pos0 + k`), every historical envelope block `< pos0 / 32` is
    strictly below `posNext`, and no rejected token `t >= posNext` ever entered
    `[0 .. indexedNKv)`. -/
theorem speculative_partial_accept_no_rejected_token_in_envelope
    (indexedNKv pos0 k t : Nat)
    (hSafe : batchEnvelopeSafe indexedNKv pos0)
    (hRejected : pos0 + k ≤ t) :
    ¬ (t < indexedNKv) := by
  have hLe := hSafe.2
  omega

/-- If a branch rollback moves `pos0` below `indexedNKv`, the strict guard
    MUST trigger a rebuild (`¬ batchEnvelopeSafe`). -/
theorem rollback_below_indexed_triggers_rebuild
    (indexedNKv pos0 : Nat)
    (hRolledBack : pos0 < indexedNKv) :
    ¬ batchEnvelopeSafe indexedNKv pos0 := by
  intro h
  exact Nat.not_le.mpr hRolledBack h.2

/-- `[RED-NEG-AT-3]`: Concrete rollback witness (`indexedNKv = 260`, rollback to
    `pos0 = 250`, next wave `B = 16`, `seqLen = 266`): legacy `<= seqLen`
    falsely passes (`260 <= 266`), whereas strict `batchEnvelopeSafe` catches
    the stale rollback (`¬ (260 <= 250)`)! -/
theorem red_neg_at_3_legacy_check_misses_rollback :
    legacyWeakBatchCheck 260 250 16 ∧ ¬ batchEnvelopeSafe 260 250 := by
  unfold legacyWeakBatchCheck batchEnvelopeSafe histEndOf
  decide

-- ============================================================================
-- Section 5: M-Cone (`is_tree = 2`) Sparse-MIMO 3-Way Disjoint Partition
-- ============================================================================

/-- `all_sparse` admission gate with M-Cone (`cb_mode`) support:
    allows `cb_mode = true` ONLY when `B > 1` AND `pos0 = cb_p`, so Stage-1's
    `wave_ctrl[5] = pos0 / 32` equals `cb_p / 32` exactly! -/
def mconeAllSparseGate (cbMode : Bool) (B pos0 cbP swaW routedBlocks keptStride : Nat) : Bool :=
  ((!cbMode) || (decide (B > 1) && decide (pos0 = cbP))) &&
  decide (swaW = 0) &&
  decide (routedBlocks > 0) &&
  decide (routedBlocks ≤ 1088) &&
  decide (keptStride > 1)

/-- Region A (Sparse Shared-Spine Union): token `t` belongs to block `blk < cbP / 32`. -/
def inSpineUnionToken (cbP t : Nat) : Prop := t < histEndOf cbP

/-- Region B (Exact Shared-Spine Tail): `t ∈ [(cbP / 32) * 32 .. cbP)`. -/
def inSpineTailToken (cbP t : Nat) : Prop := histEndOf cbP ≤ t ∧ t < cbP

/-- Region C (Exact Private Per-Cone Suffix): logical `t ∈ [cbP .. cbP + depth + 1)`. -/
def inConePrivateSuffix (cbP depth t : Nat) : Prop := cbP ≤ t ∧ t < cbP + depth + 1

/-- Physical KV slot of private cone `b` token `t >= cbP` with per-cone stride `cbS`. -/
def conePhysicalSlot (cbP cbS b t : Nat) : Nat :=
  cbP + b * cbS + (t - cbP)

/-- Theorem: Regions A, B, C are pairwise disjoint for every M-Cone lane! -/
theorem mcone_three_regions_pairwise_disjoint (cbP depth t : Nat) :
    (inSpineUnionToken cbP t → ¬ inSpineTailToken cbP t) ∧
    (inSpineUnionToken cbP t → ¬ inConePrivateSuffix cbP depth t) ∧
    (inSpineTailToken cbP t → ¬ inConePrivateSuffix cbP depth t) := by
  unfold inSpineUnionToken inSpineTailToken inConePrivateSuffix histEndOf
  refine ⟨?_, ?_, ?_⟩ <;> intro h1 h2 <;> omega

/-- Theorem: Physical KV slots of distinct cones `b1 != b2` NEVER collide
    whenever each cone's suffix length `depth + 1 <= cbS`. -/
theorem mcone_private_suffix_cross_cone_disjoint
    (cbP cbS b1 b2 d1 d2 t1 t2 : Nat)
    (hNe : b1 ≠ b2)
    (h1 : inConePrivateSuffix cbP d1 t1)
    (h2 : inConePrivateSuffix cbP d2 t2)
    (hFit1 : d1 + 1 ≤ cbS)
    (hFit2 : d2 + 1 ≤ cbS) :
    conePhysicalSlot cbP cbS b1 t1 ≠ conePhysicalSlot cbP cbS b2 t2 := by
  unfold inConePrivateSuffix at h1 h2
  unfold conePhysicalSlot
  intro hEq
  have ho1 : t1 - cbP < cbS := by omega
  have ho2 : t2 - cbP < cbS := by omega
  rcases Nat.lt_or_gt_of_ne hNe with hLt | hGt
  · have hStep : b1 * cbS + cbS ≤ b2 * cbS := by
      have : b1 + 1 ≤ b2 := hLt
      calc b1 * cbS + cbS = (b1 + 1) * cbS := by rw [Nat.succ_mul]
        _ ≤ b2 * cbS := Nat.mul_le_mul_right cbS this
    omega
  · have hStep : b2 * cbS + cbS ≤ b1 * cbS := by
      have : b2 + 1 ≤ b1 := hGt
      calc b2 * cbS + cbS = (b2 + 1) * cbS := by rw [Nat.succ_mul]
        _ ≤ b1 * cbS := Nat.mul_le_mul_right cbS this
    omega

/-- Theorem: Every private cone slot `>= cbP` is strictly disjoint from the
    shared spine `[0 .. cbP)`. -/
theorem mcone_private_slot_ge_spine (cbP cbS b t : Nat) :
    cbP ≤ conePhysicalSlot cbP cbS b t := by
  unfold conePhysicalSlot
  omega

/-- `[RED-NEG-AT-4]`: Exceeding per-cone stride `cbS` causes cone 0's overflow
    token to collide directly with cone 1's token 0! -/
theorem red_neg_at_4_suffix_overflow_collides_sibling_cone :
    conePhysicalSlot 256 16 0 (256 + 16) = conePhysicalSlot 256 16 1 256 := by
  decide

/-- `[RED-NEG-AT-5]`: Lone trailing M-Cone lane (`cbMode = true, B = 1`) MUST
    set `all_sparse = false` (failing closed into exact MIMO Split-K), and
    mismatched `pos0 != cbP` MUST also fail closed. -/
theorem red_neg_at_5_mcone_b1_and_pos_mismatch_fail_closed :
    mconeAllSparseGate true 1 256 256 0 8 68 = false ∧
    mconeAllSparseGate true 4 260 256 0 8 68 = false ∧
    mconeAllSparseGate true 4 256 256 0 8 68 = true := by
  decide

/-- M-Cone chunked shared-spine prefill batch bound (`chunkCap = 512`):
    prevents single-wave `P = 31200` activation blowup beyond the 5 GiB UMA ceiling. -/
def mconePrefillChunk (chunkCap P pos : Nat) : Nat :=
  min chunkCap (P - pos)

theorem mcone_prefill_chunk_bounded_and_advances
    (chunkCap P pos : Nat) (hCap : 0 < chunkCap) (hLt : pos < P) :
    0 < mconePrefillChunk chunkCap P pos ∧
    mconePrefillChunk chunkCap P pos ≤ chunkCap ∧
    pos + mconePrefillChunk chunkCap P pos ≤ P := by
  unfold mconePrefillChunk
  omega

-- ============================================================================
-- Section 6: `LeanPoo.Proof.Patch` Isolation Under Adaptive Tau / Waterfill
-- ============================================================================

inductive AdaptiveDriverKey : Type
  | effTauMilli
  | tapeEpoch
  | mconeKernelVer
  deriving DecidableEq, Repr

abbrev adaptiveDriverVal : AdaptiveDriverKey → Type
  | .effTauMilli    => Nat
  | .tapeEpoch      => Nat
  | .mconeKernelVer => Nat

abbrev AdaptiveDriverState := State AdaptiveDriverKey adaptiveDriverVal
abbrev AdaptiveDriverPatch := Patch AdaptiveDriverKey adaptiveDriverVal

def mconeKernelVersionObl (ver : Nat) :
    Obligation AdaptiveDriverKey adaptiveDriverVal where
  dependencies := [.mconeKernelVer]
  holds        := fun st => st .mconeKernelVer = ver
  stable       := by
    intro st₁ st₂ h
    have hEq : st₁ .mconeKernelVer = st₂ .mconeKernelVer := h .mconeKernelVer (by simp)
    simp [hEq]

def adaptiveTauCeilingObl (tauBase tauCap : Nat) :
    Obligation AdaptiveDriverKey adaptiveDriverVal where
  dependencies := [.effTauMilli]
  holds        := fun st => tauBase ≤ st .effTauMilli ∧ st .effTauMilli ≤ tauCap
  stable       := by
    intro st₁ st₂ h
    have hEq : st₁ .effTauMilli = st₂ .effTauMilli := h .effTauMilli (by simp)
    simp [hEq]

def updateAdaptiveTauPatch (newTauMilli newEpoch : Nat) : AdaptiveDriverPatch :=
  Patch.setMany [⟨.effTauMilli, newTauMilli⟩, ⟨.tapeEpoch, newEpoch⟩]

theorem adaptive_tau_patch_isolates_mcone_kernel
    (st : AdaptiveDriverState)
    (obj : ProofObject AdaptiveDriverKey adaptiveDriverVal)
    (ver newTauMilli newEpoch : Nat)
    (hVer : (mconeKernelVersionObl ver).holds st) :
    let p := updateAdaptiveTauPatch newTauMilli newEpoch
    (mconeKernelVersionObl ver).holds (p.apply st) ∧
    changedDependencies (mconeKernelVersionObl ver) p = [] ∧
    mconeKernelVersionObl ver ∉ pending obj p ∧
    p.apply st .tapeEpoch = newEpoch := by
  let p := updateAdaptiveTauPatch newTauMilli newEpoch
  have hNotVer : AdaptiveDriverKey.mconeKernelVer ∉ p.touched := by
    simp [p, updateAdaptiveTauPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hEmptyVer : changedDependencies (mconeKernelVersionObl ver) p = [] := by
    unfold changedDependencies mconeKernelVersionObl
    simp [hNotVer]
  refine ⟨?_, hEmptyVer, ?_, ?_⟩
  · change p.apply st .mconeKernelVer = ver
    rw [p.frame st .mconeKernelVer hNotVer]
    exact hVer
  · intro hMem
    have hIff := (mem_pending_iff obj p (mconeKernelVersionObl ver)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (mconeKernelVersionObl ver) p := by
        simp [changedDependencies, hDep, hTouch]
      rw [hEmptyVer] at hIn
      exact List.not_mem_nil hIn
    · simp [p, updateAdaptiveTauPatch, Patch.setMany, Patch.composeAll,
            Patch.then, Patch.set, Patch.empty] at hInPatch
  · simp [updateAdaptiveTauPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]

/-- `[RED-NEG-AT-6]`: Patching `effTauMilli` to `2000` violates the safe
    ceiling obligation `adaptiveTauCeilingObl 1200 1850` and flags
    `.effTauMilli` in `changedDependencies`. -/
theorem red_neg_at_6_unsafe_tau_patch_violates_ceiling
    (st : AdaptiveDriverState) :
    let p : AdaptiveDriverPatch := Patch.set .effTauMilli 2000
    ¬ (adaptiveTauCeilingObl 1200 1850).holds (p.apply st) ∧
    changedDependencies (adaptiveTauCeilingObl 1200 1850) p = [.effTauMilli] := by
  constructor
  · simp [adaptiveTauCeilingObl, Patch.set]
  · simp [changedDependencies, adaptiveTauCeilingObl, Patch.set]

end Kontinuum.InferenceContextSystem.AdaptiveTauMconeAndSpeculativeSafety
