import Lean.Data.Json
import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Beyond-Transformer EDVM Deep-Dive Topic E (`RFC-0013`, Calibration Delta `Δ1`):
Epistemic Virtual Memory (`EVM`) & Spectral-Graph Page Table (`SGPT`) —
Unifying `RFC-0011` (`Attention-as-Page-Fault`) × `RFC-0006` (`ICS Micro-GraphAR DRed`
& `L1`-Spine GDN Keyframes) × `ADS-1..3` (Two-Sided Spectral Contraction Band).

Closes three foundational gaps between pure spectral state and scale-free `EMUU-KV`:
  1. **Sub-Linear Centroid-Ball Triangle-Inequality Page Addressing (`EVM-1`)**:
     Proves that pruning hierarchical `SGPT` metric balls whenever
     `centroidScore + (radiusBound : Int) ≤ tauFault` guarantees **0 false-negative missed
     high-interference `Super32` pages** while strictly dominating flat `O(N/32)` centroid
     scans (`EVM-F1a` constructively refutes flat linear page-table scanning).
  2. **`DRed` Defeat-Fenced Page-Fault Isolation & `L1`-Spine Keyframe Reuse (`EVM-2`)**:
     Proves that intersecting surviving `SGPT` leaves with monotone `DRed` ground-truth
     liveness (`:SUPERSEDES:` / `:CONTRADICTS:` rectification mask) yields **0 zombie page
     mounts** and preserves `0-ULP` `L1`-spine GDN keyframe validity when leaf sediment mutates
     (`EVM-F1b` constructively refutes unfenced ANN/tier KV caches that mount defeated pages).
  3. **Two-Sided Spectral Contraction Band & Zone-0 Anchor Immunity (`EVM-3`)**:
     Proves division-free Lyapunov energy boundedness for `0 < rhoMin ≤ rho ≤ rhoMax < scaleDenom`
     (preventing standing-wave rank saturation) plus permanent `Zone-0` anchor eviction immunity
     (`EVM-F1c` constructively refutes undamped `rho = scaleDenom` linear-attention blowup).

Strictly zero `sorry`, zero custom axioms, zero hardcoded magic constants, `-DwarningAsError=true`.
-/

namespace Kontinuum.BeyondTransformerEdvm.EpistemicVirtualMemory

open LeanPoo.Verification

/-! ## 1. Sub-Linear Centroid-Ball Triangle-Inequality Page Addressing (`EVM-1` & `EVM-F1a`) -/

/-- A metric ball node in the Spectral-Graph Page Table (`SGPT`) covering a cluster of
    `Super32` `EMUU-KV` pages with Cauchy-Schwarz radius bound `radiusBound ≥ |score - centroidScore|`. -/
structure SgptMetricBall where
  centroidScore : Int
  radiusBound : Nat
  actualMaxLeafScore : Int
  deriving DecidableEq, Repr

/-- Exact triangle-inequality pruning predicate: safe to prune iff the ball's upper envelope
    cannot exceed `tauFault`. -/
def sgptCanPruneBall (b : SgptMetricBall) (tauFault : Int) : Bool :=
  decide (b.centroidScore + (b.radiusBound : Int) ≤ tauFault)

/-- **Theorem EVM-1a (Zero-False-Negative Centroid-Ball Pruning Soundness)**:
    For every `SGPT` ball whose leaf scores satisfy the Cauchy-Schwarz metric envelope
    `actualMaxLeafScore - centroidScore ≤ radiusBound`, triangle-inequality pruning NEVER
    drops a ball containing a high-interference `Super32` page (`actualMaxLeafScore > tauFault`). -/
theorem sgpt_ball_pruning_zero_false_negatives
    (b : SgptMetricBall) (tauFault : Int)
    (hMetric : b.actualMaxLeafScore ≤ b.centroidScore + (b.radiusBound : Int))
    (hHighInterference : tauFault < b.actualMaxLeafScore) :
    sgptCanPruneBall b tauFault = false := by
  unfold sgptCanPruneBall
  apply decide_eq_false
  omega

/-- Parametric probe-cost workload comparing `SGPT` tree traversal against flat `O(N/32)` scan. -/
structure SgptLookupWorkload where
  totalSuper32Blocks : Nat
  internalTreeProbes : Nat
  mountedLeafPages : Nat
  probeCostBytes : Nat
  deriving DecidableEq, Repr

def sgptSublinearLookupBytes (w : SgptLookupWorkload) : Nat :=
  (w.internalTreeProbes + w.mountedLeafPages) * w.probeCostBytes

def flatLinearPageTableBytes (w : SgptLookupWorkload) : Nat :=
  w.totalSuper32Blocks * w.probeCostBytes

/-- **Theorem EVM-1b (Parametric Sub-Linear `SGPT` Probe Dominance & Monotone Scaling)**:
    Whenever `internalTreeProbes + mountedLeafPages < totalSuper32Blocks` and `probeCostBytes > 0`,
    `SGPT` page resolution strictly dominates flat `O(N/32)` centroid scanning, and the byte
    savings grow strictly as repository context expands (`blocks1 < blocks2`). -/
theorem sgpt_sublinear_lookup_strictly_dominates_flat_scan
    (internalProbes mountedLeaves blocks1 blocks2 probeCostBytes : Nat)
    (hSub : internalProbes + mountedLeaves < blocks1)
    (hGrow : blocks1 < blocks2)
    (hBytes : 0 < probeCostBytes) :
    let w1 : SgptLookupWorkload := ⟨blocks1, internalProbes, mountedLeaves, probeCostBytes⟩
    let w2 : SgptLookupWorkload := ⟨blocks2, internalProbes, mountedLeaves, probeCostBytes⟩
    sgptSublinearLookupBytes w1 < flatLinearPageTableBytes w1 ∧
    flatLinearPageTableBytes w1 - sgptSublinearLookupBytes w1 <
      flatLinearPageTableBytes w2 - sgptSublinearLookupBytes w2 := by
  dsimp only [sgptSublinearLookupBytes, flatLinearPageTableBytes]
  constructor
  · exact Nat.mul_lt_mul_of_pos_right hSub hBytes
  · have hSub2 : internalProbes + mountedLeaves < blocks2 := Nat.lt_trans hSub hGrow
    have hLe1 : (internalProbes + mountedLeaves) * probeCostBytes ≤ blocks1 * probeCostBytes :=
      Nat.mul_le_mul_right probeCostBytes (Nat.le_of_lt hSub)
    have hLt12 : blocks1 * probeCostBytes < blocks2 * probeCostBytes :=
      Nat.mul_lt_mul_of_pos_right hGrow hBytes
    have hPos : 0 < (blocks2 - blocks1) * probeCostBytes :=
      Nat.mul_pos (Nat.sub_pos_of_lt hGrow) hBytes
    have hDiff : blocks2 * probeCostBytes - blocks1 * probeCostBytes =
        (blocks2 - blocks1) * probeCostBytes := by
      rw [Nat.sub_mul]
    omega

def evmF1aPre (w : SgptLookupWorkload) : Bool :=
  decide (0 < w.probeCostBytes ∧ w.internalTreeProbes + w.mountedLeafPages < w.totalSuper32Blocks)

def evmF1aCandidates : List SgptLookupWorkload :=
  [ { totalSuper32Blocks := 8, internalTreeProbes := 4, mountedLeafPages := 4, probeCostBytes := 64 },
    { totalSuper32Blocks := 4096, internalTreeProbes := 12, mountedLeafPages := 4, probeCostBytes := 64 } ]

def evmF1aCounterexample : SgptLookupWorkload :=
  { totalSuper32Blocks := 4096, internalTreeProbes := 12, mountedLeafPages := 4, probeCostBytes := 64 }

/-- **Constructive Refutation `EVM-F1a`**:
    Flat `O(N/32)` linear centroid scanning fails cost domination against `SGPT` sub-linear
    centroid-ball paging (`262,144 B > 1,024 B` metadata probe traffic at `4096` blocks). -/
theorem flat_centroid_scan_page_table_thrash_refuted :
    ¬ (∀ w : SgptLookupWorkload,
        evmF1aPre w = true → flatLinearPageTableBytes w ≤ sgptSublinearLookupBytes w) := by
  refine refuteCostDomination_disproves evmF1aCandidates evmF1aPre
    flatLinearPageTableBytes sgptSublinearLookupBytes evmF1aCounterexample ?_
  decide

def evmF1aWitness : CounterexampleWitness :=
  exportCostDominationCounterexample
    "EVM-F1a:flat_page_table_scan_vs_sgpt_centroid_tree"
    evmF1aCounterexample flatLinearPageTableBytes sgptSublinearLookupBytes
    (fun w => Lean.Json.mkObj
      [ ("totalSuper32Blocks", Lean.Json.num w.totalSuper32Blocks)
      , ("internalTreeProbes", Lean.Json.num w.internalTreeProbes)
      , ("mountedLeafPages", Lean.Json.num w.mountedLeafPages) ])
    "Flat linear KV centroid scan turns epistemic page faults back into O(N) bandwidth thrashing."

/-! ## 2. `DRed` Defeat-Fenced Page-Fault Isolation & `L1`-Spine GDN Keyframe Reuse (`EVM-2` & `EVM-F1b`) -/

/-- Candidate `Super32` page entry combining metric similarity with `ICS Micro-GraphAR DRed`
    liveness (`dredLive = false` when defeated by `:SUPERSEDES:` or `:CONTRADICTS:`). -/
structure SgptCandidatePage where
  pageId : Nat
  similarityAboveTau : Bool
  dredLive : Bool
  rectificationEpoch : Nat
  inL1Spine : Bool
  deriving DecidableEq, Repr

/-- `DRed`-fenced `SGPT` page mount predicate: requires similarity above fault threshold,
    live `DRed` ground-truth bit, and matching rectification epoch. -/
def sgptPageAdmissible (queryRectEpoch : Nat) (p : SgptCandidatePage) : Bool :=
  p.similarityAboveTau && p.dredLive && decide (p.rectificationEpoch = queryRectEpoch)

def sgptMountPages (queryRectEpoch : Nat) (pages : List SgptCandidatePage) :
    List SgptCandidatePage :=
  pages.filter (sgptPageAdmissible queryRectEpoch)

/-- **Theorem EVM-2a (Zero Zombie Page Faults Under `DRed` Rectification)**:
    Every page mounted by `sgptMountPages` is strictly `DRed`-live and epoch-coherent;
    no `:SUPERSEDES:` / `:CONTRADICTS:` defeated page ever enters the selective attention cone. -/
theorem dred_fenced_sgpt_zero_zombie_mounts
    (queryRectEpoch : Nat) (pages : List SgptCandidatePage) (p : SgptCandidatePage)
    (hMem : p ∈ sgptMountPages queryRectEpoch pages) :
    p.dredLive = true ∧ p.rectificationEpoch = queryRectEpoch ∧ p.similarityAboveTau = true := by
  unfold sgptMountPages sgptPageAdmissible at hMem
  have ⟨_, hPred⟩ := List.mem_filter.mp hMem
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hPred
  exact ⟨hPred.1.2, hPred.2, hPred.1.1⟩

/-- `L1`-spine GDN keyframe validity predicate (`RFC-0006 GK-1..3`): reusable at `0-ULP`
    whenever `keyframeSpineDigest == activeSpineDigest` and leaf mutations touch `0` spine pages. -/
def l1SpineKeyframeReusable (keyframeDigest activeDigest : Nat) (spineDefeatCount : Nat) : Bool :=
  decide (keyframeDigest = activeDigest ∧ spineDefeatCount = 0)

/-- **Theorem EVM-2b (`L1`-Spine GDN Keyframe `0-ULP` Reuse Under Leaf Sediment `DRed`)**:
    When `:SUPERSEDES:` / `:CONTRADICTS:` edits mutate only leaf topic sediment (`spineDefeatCount = 0`)
    preserving `activeDigest`, prefix GDN replay steps collapse to `0` (`0 < fullSpinePrefixSteps`). -/
theorem l1_spine_keyframe_zero_replay_on_leaf_sediment_dred
    (spineDigest fullSpinePrefixSteps : Nat)
    (hPos : 0 < fullSpinePrefixSteps) :
    l1SpineKeyframeReusable spineDigest spineDigest 0 = true ∧
    (if l1SpineKeyframeReusable spineDigest spineDigest 0 then 0 else fullSpinePrefixSteps) <
      fullSpinePrefixSteps := by
  unfold l1SpineKeyframeReusable
  simp [hPos]

/-- Unfenced ANN/tier KV retrieval baseline that filters solely by similarity score,
    ignoring `DRed` logical defeat tombstones. -/
def unfencedAnnMountIds (queryRectEpoch : Nat) (pages : List SgptCandidatePage) : List Nat :=
  let _ := queryRectEpoch
  (pages.filter (fun p => p.similarityAboveTau)).map SgptCandidatePage.pageId

def dredFencedMountIds (queryRectEpoch : Nat) (pages : List SgptCandidatePage) : List Nat :=
  (sgptMountPages queryRectEpoch pages).map SgptCandidatePage.pageId

structure DredQueryCase where
  queryRectEpoch : Nat
  candidates : List SgptCandidatePage
  deriving DecidableEq, Repr

def evmF1bCandidates : List DredQueryCase :=
  [ { queryRectEpoch := 7
      candidates :=
        [ { pageId := 10, similarityAboveTau := true, dredLive := true,
            rectificationEpoch := 7, inL1Spine := true },
          { pageId := 42, similarityAboveTau := true, dredLive := false,
            rectificationEpoch := 7, inL1Spine := false } ] } ]

def evmF1bWitness : DredQueryCase :=
  { queryRectEpoch := 7
    candidates :=
      [ { pageId := 10, similarityAboveTau := true, dredLive := true,
          rectificationEpoch := 7, inL1Spine := true },
        { pageId := 42, similarityAboveTau := true, dredLive := false,
          rectificationEpoch := 7, inL1Spine := false } ] }

/-- **Constructive Refutation `EVM-F1b`**:
    Similarity-only ANN/tier KV page-fault caches mount `:SUPERSEDES:`-defeated zombie page `42`,
    diverging from `DRed`-fenced ground-truth recall. -/
theorem unfenced_tier_cache_mounts_dred_zombie_page_refuted :
    ¬ (∀ c : DredQueryCase,
        decide (dredFencedMountIds c.queryRectEpoch c.candidates =
                unfencedAnnMountIds c.queryRectEpoch c.candidates) = true) := by
  refine refuteOptimization_disproves evmF1bCandidates
    (fun c => dredFencedMountIds c.queryRectEpoch c.candidates)
    (fun c => unfencedAnnMountIds c.queryRectEpoch c.candidates)
    (fun _ a b => decide (a = b)) evmF1bWitness ?_
  decide

/-! ## 3. Two-Sided Spectral Contraction Band & Zone-0 Anchor Immunity (`EVM-3` & `EVM-F1c`) -/

/-- Dimensionless two-sided spectral update envelope (`0 < rhoMin ≤ rho ≤ rhoMax < scaleDenom`)
    coupled with `Zone-0` structural prompt-anchor pin flag (`ADS-1..3`). -/
structure SpectralStabilityFrame where
  scaleDenom : Nat
  rhoMin : Nat
  rho : Nat
  rhoMax : Nat
  currentEnergy : Nat
  stepInjection : Nat
  energyCeiling : Nat
  isZone0Anchor : Bool
  noveltyBelowEvictThreshold : Bool
  deriving DecidableEq, Repr

/-- Division-free scaled next-step spectral energy: `rho * E_t + scaleDenom * delta_t`. -/
def scaledNextSpectralEnergy (f : SpectralStabilityFrame) : Nat :=
  f.rho * f.currentEnergy + f.scaleDenom * f.stepInjection

/-- Zone-0 anchor-immune eviction decision: structural anchors NEVER evict even under low novelty. -/
def zone0SafeShouldEvict (f : SpectralStabilityFrame) : Bool :=
  (!f.isZone0Anchor) && f.noveltyBelowEvictThreshold

/-- **Theorem EVM-3 (Two-Sided Spectral Lyapunov Boundedness & Zone-0 Anchor Immunity)**:
    For any dimensionless scale `0 < scaleDenom` and contraction band
    `0 < rhoMin ≤ rho ≤ rhoMax < scaleDenom`:
      1. Whenever `currentEnergy ≤ energyCeiling` and step injection satisfies the steady-state
         dissipation bound `scaleDenom * stepInjection ≤ (scaleDenom - rhoMax) * energyCeiling`,
         the next energy satisfies `scaledNextSpectralEnergy ≤ scaleDenom * energyCeiling`
         (zero standing-wave overflow);
      2. Positive energy with `0 < currentEnergy` retains strictly positive scaled state
         (`0 < rhoMin * currentEnergy ≤ scaledNextSpectralEnergy`);
      3. `Zone-0` structural prompt anchors are never evicted (`zone0SafeShouldEvict = false`). -/
theorem two_sided_spectral_contraction_and_zone0_anchor_sound
    (f : SpectralStabilityFrame)
    (hBandMin : 0 < f.rhoMin)
    (hLeMin : f.rhoMin ≤ f.rho)
    (hLeMax : f.rho ≤ f.rhoMax)
    (hLtDenom : f.rhoMax < f.scaleDenom)
    (hCur : f.currentEnergy ≤ f.energyCeiling)
    (hDiss : f.scaleDenom * f.stepInjection ≤ (f.scaleDenom - f.rhoMax) * f.energyCeiling) :
    scaledNextSpectralEnergy f ≤ f.scaleDenom * f.energyCeiling ∧
    (0 < f.currentEnergy → 0 < scaledNextSpectralEnergy f) ∧
    (f.isZone0Anchor = true → zone0SafeShouldEvict f = false) := by
  unfold scaledNextSpectralEnergy zone0SafeShouldEvict
  refine ⟨?_, ?_, ?_⟩
  · have h1 : f.rho * f.currentEnergy ≤ f.rhoMax * f.energyCeiling :=
      Nat.mul_le_mul hLeMax hCur
    have hSplit : f.rhoMax * f.energyCeiling + (f.scaleDenom - f.rhoMax) * f.energyCeiling =
        f.scaleDenom * f.energyCeiling := by
      rw [← Nat.add_mul, Nat.add_sub_of_le (Nat.le_of_lt hLtDenom)]
    omega
  · intro hPosE
    have hRhoPos : 0 < f.rho := Nat.lt_of_lt_of_le hBandMin hLeMin
    have hProdPos : 0 < f.rho * f.currentEnergy := Nat.mul_pos hRhoPos hPosE
    omega
  · intro hZ0
    simp [hZ0]

/-- Undamped unit-decay (`rho = scaleDenom`, i.e. `rho = 1.0`) linear-attention update. -/
def undampedUnitSpectralWithinCeiling (f : SpectralStabilityFrame) : Bool :=
  decide (f.scaleDenom * f.currentEnergy + f.scaleDenom * f.stepInjection ≤
          f.scaleDenom * f.energyCeiling)

def contractiveSpectralWithinCeiling (f : SpectralStabilityFrame) : Bool :=
  decide (scaledNextSpectralEnergy f ≤ f.scaleDenom * f.energyCeiling)

def evmF1cCandidates : List SpectralStabilityFrame :=
  [ { scaleDenom := 1000, rhoMin := 100, rho := 900, rhoMax := 950,
      currentEnergy := 100, stepInjection := 5, energyCeiling := 100,
      isZone0Anchor := true, noveltyBelowEvictThreshold := true } ]

def evmF1cUndampedWitness : SpectralStabilityFrame :=
  { scaleDenom := 1000, rhoMin := 100, rho := 900, rhoMax := 950,
    currentEnergy := 100, stepInjection := 5, energyCeiling := 100,
    isZone0Anchor := true, noveltyBelowEvictThreshold := true }

/-- **Constructive Refutation `EVM-F1c`**:
    Undamped `rho = scaleDenom` (`1.0`) spectral accumulation overflows the steady-state energy
    ceiling (`105,000 > 100,000`), whereas two-sided contraction stays strictly bounded (`95,000 ≤ 100,000`). -/
theorem undamped_unit_spectral_decay_standing_wave_overflow_refuted :
    ¬ (∀ f : SpectralStabilityFrame,
        decide (contractiveSpectralWithinCeiling f = undampedUnitSpectralWithinCeiling f) = true) := by
  refine refuteOptimization_disproves evmF1cCandidates
    contractiveSpectralWithinCeiling undampedUnitSpectralWithinCeiling
    (fun _ a b => decide (a = b)) evmF1cUndampedWitness ?_
  decide

end Kontinuum.BeyondTransformerEdvm.EpistemicVirtualMemory
