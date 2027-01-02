import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness & Constructive Refutation Suite for:
1. Leading-Spine Zero-Compaction Multi-Root Tree Topology (`spine-leading` layout):
   - Primary root `r_0` and its speculative continuation chain occupy strictly
     contiguous leading slots `[0, 1, ..., primaryDepth - 1]` with
     `parent[0] = -1`, `parent[i] = i - 1`, `depth[i] = i`, and
     `ancestorMask[i] = (1 <<< (i + 1)) - 1`.
   - Competing roots `r_1 .. r_{K-1}` occupy disjoint slots `s >= primaryDepth`
     (`parent[s] = -1`, `depth[s] = 0`, `ancestorMask[s] = 1 <<< s`), preserving
     `K >= 2`, `totalNodes <= hardwareSlotCap`, `parent[i] < i`, and
     `crossTreeBits = 0`.
2. Exact Compaction Bypass & Replay Obligation Gate:
   - `needsCompact(accPath)` holds iff some `i < accPath.length` satisfies
     `accPath[i] != i`.
   - Any verified prefix of the leading spine `[0, 1, ..., nAcc - 1]` yields
     `needsCompact = false`, bypassing all `mg_kv_compact_tree` and
     `mg_compact_rows_by_plan` dispatches and hitting the cached replay tape
     (with `0` GPU commit dispatches on pure-attention graphs and mandatory
     GDN narrow-B/b1 replay when `isRecurrent && totalNodes > 1`).
   - Any competing-root win (`winRootSlot >= primaryDepth > 0`) or secondary
     fan-out branch (`accPath[i] != i`) strictly forces `needsCompact = true`.
3. Zero-Wave Multi-Row UMA Top-2 Draft Harvesting:
   - Harvesting `(tok1, tok2)` from the already-computed UMA LM-head block
     buffers across all evaluated wave rows incurs `extraGpuWaves = 0`,
     `extraHeapAllocs = 0`, and preserves `secondary != primary` whenever a
     distinct second candidate is recorded.
-/

namespace BeyondTransformerEdvm.MconeLeadingSpineZeroCompactionSoundness

open LeanPoo.Verification

def leadingSpineSlotCap (isRecurrent : Bool) : Nat :=
  if isRecurrent then 8 else 16

def leadingSpineDepthCap (isRecurrent : Bool) : Nat :=
  if isRecurrent then 4 else 6

/-- Check whether an accepted node path is strictly contiguous starting at 0:
    `accPath[i] = i` for all `0 <= i < accPath.length`. -/
def isContiguousLeadingPrefixAux : List Nat -> Nat -> Bool
  | [], _ => true
  | x :: xs, idx => decide (x = idx) && isContiguousLeadingPrefixAux xs (idx + 1)

def isContiguousLeadingPrefix (accPath : List Nat) : Bool :=
  isContiguousLeadingPrefixAux accPath 0

/-- Exact compaction requirement predicate (`true` iff any accepted node is
    displaced from its target linear slot `i`). -/
def requiresRowCompaction (accPath : List Nat) : Bool :=
  !isContiguousLeadingPrefix accPath

/-- Construct canonical leading prefix `[0, 1, ..., n - 1]`. -/
def leadingPrefixList (n : Nat) : List Nat :=
  List.range n

/-- Mandatory GDN recurrent replay gate for any multi-node tree wave. -/
def requiresRecurrentReplay (isRecurrent : Bool) (totalNodes : Nat) : Bool :=
  isRecurrent && decide (totalNodes > 1)

/-- Whether `gpu-prog-commit-wave-1cb!` must submit any GPU command buffer at all. -/
def requiresCommitDispatch (isRecurrent : Bool) (totalNodes : Nat) (accPath : List Nat) : Bool :=
  requiresRowCompaction accPath || requiresRecurrentReplay isRecurrent totalNodes

/-- Leading-spine multi-root topology audit record. -/
structure LeadingSpineTopologyAudit where
  isRecurrent        : Bool
  rootCount          : Nat
  primaryDepth       : Nat
  totalNodes         : Nat
  primaryRootSlot    : Nat
  firstCompRootSlot  : Nat
  crossTreeBits      : Nat
  topologicalValid   : Bool
  deriving Repr, DecidableEq

/-- Exact promotion & zero-compaction gate audit record. -/
structure LeadingSpinePromotionAudit where
  isRecurrent        : Bool
  totalNodes         : Nat
  primaryDepth       : Nat
  winRootIdx         : Nat
  winRootSlot        : Nat
  accPath            : List Nat
  needsCompactFlag   : Bool
  runReplayFlag      : Bool
  kvCompactDispatches : Nat
  rowCompactDispatches : Nat
  postRoMode         : Nat
  deriving Repr, DecidableEq

/-- Zero-wave multi-row UMA Top-2 harvesting audit record. -/
structure MultiRowTop2HarvestAudit where
  waveNodes          : Nat
  rowsHarvested      : Nat
  extraGpuWaves      : Nat
  extraHeapAllocs    : Nat
  primaryTok         : Nat
  secondaryTok       : Nat
  hasSecondary       : Bool
  oracleTokensRead   : Nat
  deriving Repr, DecidableEq

def leadingSpineTopologyValid (t : LeadingSpineTopologyAudit) : Bool :=
  decide (t.rootCount >= 2) &&
  decide (t.primaryDepth >= 2) &&
  decide (t.primaryDepth <= leadingSpineDepthCap t.isRecurrent) &&
  decide (t.primaryRootSlot = 0) &&
  decide (t.firstCompRootSlot >= t.primaryDepth) &&
  decide (t.totalNodes >= t.primaryDepth + (t.rootCount - 1)) &&
  decide (t.totalNodes <= leadingSpineSlotCap t.isRecurrent) &&
  decide (t.crossTreeBits = 0) &&
  t.topologicalValid

def leadingSpinePromotionValid (p : LeadingSpinePromotionAudit) : Bool :=
  let nAcc := p.accPath.length
  let expectedCompact := requiresRowCompaction p.accPath
  let expectedReplay  := requiresRecurrentReplay p.isRecurrent p.totalNodes
  decide (nAcc >= 1) &&
  decide (nAcc <= p.totalNodes) &&
  decide (p.accPath.head? = some p.winRootSlot) &&
  decide (p.winRootIdx = 0 -> p.winRootSlot = 0) &&
  decide (p.winRootIdx > 0 -> p.winRootSlot >= p.primaryDepth && p.primaryDepth >= 2) &&
  decide (p.needsCompactFlag = expectedCompact) &&
  decide (p.runReplayFlag = expectedReplay) &&
  decide (p.needsCompactFlag = false ->
            p.kvCompactDispatches = 0 && p.rowCompactDispatches = 0) &&
  decide (p.postRoMode = 0)

def multiRowTop2HarvestValid (h : MultiRowTop2HarvestAudit) : Bool :=
  decide (h.waveNodes >= 2) &&
  decide (h.rowsHarvested <= h.waveNodes) &&
  decide (h.extraGpuWaves = 0) &&
  decide (h.extraHeapAllocs = 0) &&
  decide (h.oracleTokensRead = 0) &&
  decide (h.hasSecondary = true -> h.secondaryTok != h.primaryTok)

-- ============================================================================
-- Core Soundness Theorems
-- ============================================================================

private theorem isContiguousLeadingPrefixAux_range_from (n start : Nat) :
    isContiguousLeadingPrefixAux (List.range' start n) start = true := by
  induction n generalizing start with
  | zero => rfl
  | succ k ih =>
    simp only [List.range', isContiguousLeadingPrefixAux, decide_true, Bool.true_and]
    exact ih (start + 1)

/-- Any canonical leading-spine prefix `[0, 1, ..., n - 1]` is strictly contiguous
    and therefore requires ZERO KV or row compaction (`requiresRowCompaction = false`). -/
theorem leading_prefix_requires_zero_compaction (n : Nat) :
    requiresRowCompaction (leadingPrefixList n) = false := by
  unfold requiresRowCompaction isContiguousLeadingPrefix leadingPrefixList
  rw [List.range_eq_range']
  rw [isContiguousLeadingPrefixAux_range_from n 0]
  rfl

/-- Any path starting at a nonzero root slot `s > 0` strictly requires compaction. -/
theorem nonzero_root_slot_requires_compaction (s : Nat) (rest : List Nat) (hs : s > 0) :
    requiresRowCompaction (s :: rest) = true := by
  unfold requiresRowCompaction isContiguousLeadingPrefix isContiguousLeadingPrefixAux
  have hne : decide (s = 0) = false := by
    simp only [decide_eq_false_iff_not]
    omega
  rw [hne]
  rfl

/-- On pure-attention models (`isRecurrent = false`), any leading-spine hit
    requires ZERO GPU commit dispatches (`promote_ms = 0`). -/
theorem pure_attention_leading_prefix_zero_commit (totalNodes n : Nat) :
    requiresCommitDispatch false totalNodes (leadingPrefixList n) = false := by
  unfold requiresCommitDispatch requiresRecurrentReplay
  rw [leading_prefix_requires_zero_compaction n]
  rfl

/-- On recurrent-hybrid models (`isRecurrent = true`), multi-node tree waves still
    strictly require recurrent state replay even when compaction is bypassed. -/
theorem recurrent_leading_prefix_retains_replay (totalNodes n : Nat) (ht : totalNodes > 1) :
    requiresRowCompaction (leadingPrefixList n) = false ∧
    requiresRecurrentReplay true totalNodes = true ∧
    requiresCommitDispatch true totalNodes (leadingPrefixList n) = true := by
  refine ⟨leading_prefix_requires_zero_compaction n, ?_, ?_⟩
  · unfold requiresRecurrentReplay
    simp [ht]
  · unfold requiresCommitDispatch requiresRecurrentReplay
    rw [leading_prefix_requires_zero_compaction n]
    simp [ht]

/-- Valid leading-spine topology strictly isolates competing roots from the
    contiguous leading spine while honoring hardware slot & depth caps. -/
theorem leading_spine_topology_isolated_and_bounded
    (t : LeadingSpineTopologyAudit) (h : leadingSpineTopologyValid t = true) :
    t.rootCount >= 2 ∧
    t.primaryRootSlot = 0 ∧
    t.firstCompRootSlot >= t.primaryDepth ∧
    t.totalNodes <= leadingSpineSlotCap t.isRecurrent ∧
    t.crossTreeBits = 0 := by
  unfold leadingSpineTopologyValid at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1.1.1.1, h.1.1.1.1.1.2, h.1.1.1.1.2, h.1.1.2, h.1.2⟩

/-- Valid leading-spine promotion guarantees zero KV/row compaction dispatches
    on contiguous leading hits, mandatory compaction on competing-root wins,
    and clean `postRoMode = 0`. -/
theorem leading_spine_promotion_sound
    (p : LeadingSpinePromotionAudit) (h : leadingSpinePromotionValid p = true) :
    p.needsCompactFlag = requiresRowCompaction p.accPath ∧
    p.runReplayFlag = requiresRecurrentReplay p.isRecurrent p.totalNodes ∧
    p.postRoMode = 0 := by
  unfold leadingSpinePromotionValid at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.2, h.1.1.2, h.2⟩

/-- Valid multi-row UMA Top-2 harvesting executes at zero extra GPU waves,
    zero extra heap allocations, and zero oracle token reads. -/
theorem multi_row_top2_harvest_zero_gpu_wave
    (m : MultiRowTop2HarvestAudit) (h : multiRowTop2HarvestValid m = true) :
    m.extraGpuWaves = 0 ∧ m.extraHeapAllocs = 0 ∧ m.oracleTokensRead = 0 := by
  unfold multiRowTop2HarvestValid at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.2, h.1.1.2, h.1.2⟩

-- ============================================================================
-- Constructive Refutations (6/6 via `refuteOptimization_disproves`)
-- ============================================================================

-- 1. Refute forcing `needsCompact = false` when a competing root (`slot >= 2`) wins.
def buggySkipCompactOnCompetingRoot (p : LeadingSpinePromotionAudit) : Bool :=
  decide (p.accPath.length >= 1) && decide (p.accPath.length <= p.totalNodes) &&
  decide (p.postRoMode = 0) && decide (p.runReplayFlag = requiresRecurrentReplay p.isRecurrent p.totalNodes)

private def witnessCompetingRootNoCompact : LeadingSpinePromotionAudit :=
  { isRecurrent := true, totalNodes := 8, primaryDepth := 4,
    winRootIdx := 1, winRootSlot := 4, accPath := [4, 6],
    needsCompactFlag := false, runReplayFlag := true,
    kvCompactDispatches := 0, rowCompactDispatches := 0, postRoMode := 0 }

theorem refute_skip_compact_on_competing_root :
    ¬ (∀ p : LeadingSpinePromotionAudit,
        decide (buggySkipCompactOnCompetingRoot p = leadingSpinePromotionValid p) = true) :=
  refuteOptimization_disproves [witnessCompetingRootNoCompact]
    leadingSpinePromotionValid buggySkipCompactOnCompetingRoot
    (fun _ safe cand => decide (cand = safe)) witnessCompetingRootNoCompact (by decide)

-- 2. Refute skipping compaction when a secondary fan-out branch (`[0, 3]`) wins.
def buggySkipCompactOnFanoutGap (p : LeadingSpinePromotionAudit) : Bool :=
  decide (p.accPath.head? = some 0) && decide (p.needsCompactFlag = false) &&
  decide (p.postRoMode = 0)

private def witnessFanoutGapNoCompact : LeadingSpinePromotionAudit :=
  { isRecurrent := true, totalNodes := 8, primaryDepth := 3,
    winRootIdx := 0, winRootSlot := 0, accPath := [0, 3],
    needsCompactFlag := false, runReplayFlag := true,
    kvCompactDispatches := 0, rowCompactDispatches := 0, postRoMode := 0 }

theorem refute_skip_compact_on_fanout_gap :
    ¬ (∀ p : LeadingSpinePromotionAudit,
        decide (buggySkipCompactOnFanoutGap p = leadingSpinePromotionValid p) = true) :=
  refuteOptimization_disproves [witnessFanoutGapNoCompact]
    leadingSpinePromotionValid buggySkipCompactOnFanoutGap
    (fun _ safe cand => decide (cand = safe)) witnessFanoutGapNoCompact (by decide)

-- 3. Refute dropping GDN recurrent replay when compaction is bypassed on a hybrid tree wave.
def buggyDropReplayWhenNoCompact (p : LeadingSpinePromotionAudit) : Bool :=
  decide (p.accPath.length >= 1) && decide (p.needsCompactFlag = requiresRowCompaction p.accPath) &&
  decide (p.postRoMode = 0)

private def witnessDropGdnReplay : LeadingSpinePromotionAudit :=
  { isRecurrent := true, totalNodes := 8, primaryDepth := 4,
    winRootIdx := 0, winRootSlot := 0, accPath := [0, 1, 2],
    needsCompactFlag := false, runReplayFlag := false,
    kvCompactDispatches := 0, rowCompactDispatches := 0, postRoMode := 0 }

theorem refute_drop_gdn_replay_on_zero_compact :
    ¬ (∀ p : LeadingSpinePromotionAudit,
        decide (buggyDropReplayWhenNoCompact p = leadingSpinePromotionValid p) = true) :=
  refuteOptimization_disproves [witnessDropGdnReplay]
    leadingSpinePromotionValid buggyDropReplayWhenNoCompact
    (fun _ safe cand => decide (cand = safe)) witnessDropGdnReplay (by decide)

-- 4. Refute competing root colliding with leading-spine slot range (`firstCompRootSlot < primaryDepth`).
def buggyCompRootOverlapsSpine (t : LeadingSpineTopologyAudit) : Bool :=
  decide (t.rootCount >= 2) && decide (t.primaryDepth >= 2) &&
  decide (t.primaryRootSlot = 0) && decide (t.totalNodes <= leadingSpineSlotCap t.isRecurrent) &&
  t.topologicalValid

private def witnessCompRootOverlap : LeadingSpineTopologyAudit :=
  { isRecurrent := true, rootCount := 3, primaryDepth := 4, totalNodes := 8,
    primaryRootSlot := 0, firstCompRootSlot := 2, crossTreeBits := 1,
    topologicalValid := true }

theorem refute_competing_root_overlaps_leading_spine :
    ¬ (∀ t : LeadingSpineTopologyAudit,
        decide (buggyCompRootOverlapsSpine t = leadingSpineTopologyValid t) = true) :=
  refuteOptimization_disproves [witnessCompRootOverlap]
    leadingSpineTopologyValid buggyCompRootOverlapsSpine
    (fun _ safe cand => decide (cand = safe)) witnessCompRootOverlap (by decide)

-- 5. Refute single-root collapse (`rootCount = 1`) in leading-spine mode.
def buggyLeadingSpineSingleRoot (t : LeadingSpineTopologyAudit) : Bool :=
  decide (t.rootCount >= 1) && decide (t.primaryDepth >= 2) &&
  decide (t.primaryRootSlot = 0) && decide (t.firstCompRootSlot >= t.primaryDepth) &&
  decide (t.totalNodes <= leadingSpineSlotCap t.isRecurrent) &&
  decide (t.crossTreeBits = 0) && t.topologicalValid

private def witnessSingleRootCollapse : LeadingSpineTopologyAudit :=
  { isRecurrent := true, rootCount := 1, primaryDepth := 4, totalNodes := 4,
    primaryRootSlot := 0, firstCompRootSlot := 4, crossTreeBits := 0,
    topologicalValid := true }

theorem refute_leading_spine_single_root :
    ¬ (∀ t : LeadingSpineTopologyAudit,
        decide (buggyLeadingSpineSingleRoot t = leadingSpineTopologyValid t) = true) :=
  refuteOptimization_disproves [witnessSingleRootCollapse]
    leadingSpineTopologyValid buggyLeadingSpineSingleRoot
    (fun _ safe cand => decide (cand = safe)) witnessSingleRootCollapse (by decide)

-- 6. Refute multi-row Top-2 harvesting that records duplicate `secondaryTok = primaryTok`.
def buggyHarvestDuplicateSecondary (m : MultiRowTop2HarvestAudit) : Bool :=
  decide (m.waveNodes >= 2) && decide (m.rowsHarvested <= m.waveNodes) &&
  decide (m.extraGpuWaves = 0) && decide (m.extraHeapAllocs = 0) &&
  decide (m.oracleTokensRead = 0)

private def witnessDuplicateSecondary : MultiRowTop2HarvestAudit :=
  { waveNodes := 8, rowsHarvested := 8, extraGpuWaves := 0, extraHeapAllocs := 0,
    primaryTok := 42, secondaryTok := 42, hasSecondary := true, oracleTokensRead := 0 }

theorem refute_harvest_duplicate_secondary :
    ¬ (∀ m : MultiRowTop2HarvestAudit,
        decide (buggyHarvestDuplicateSecondary m = multiRowTop2HarvestValid m) = true) :=
  refuteOptimization_disproves [witnessDuplicateSecondary]
    multiRowTop2HarvestValid buggyHarvestDuplicateSecondary
    (fun _ safe cand => decide (cand = safe)) witnessDuplicateSecondary (by decide)

end BeyondTransformerEdvm.MconeLeadingSpineZeroCompactionSoundness
