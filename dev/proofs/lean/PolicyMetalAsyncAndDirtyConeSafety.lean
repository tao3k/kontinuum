/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 69 Zero-C Convergence Invariants:
    1. Conservative join of live host OS available-RAM percentage and kernel VM
       pressure level (`hw-memory-sample->emmu-pressure`, `server/delta-strata-sse-bridge.ss`):
       range bounds, fail-closed zero-total handling, domination over both sources,
       antitonicity in available bytes, and monotonicity in kernel pressure.
    2. Policy-sealed `ADR-0107` UMA async Metal MPS FFN || CPU EMMU overlap &
       `REQ-EMMU-58..59` heterogeneous super-wave ping-pong (`policy-metal-async-bridge.ss`):
       slot disjointness `cpuSlot != gpuSlot`, range bounds, epoch window safety,
       balanced `submits == awaits == 2 * nLayers`, `u32` domain collision rejection (`403`),
       `commit = false` `0-ULP` readonly abort, and dual micro-batch isolation.
    3. Exact Merkle proof admission & tenant-isolated sub-layer KV dirty-cone
       invalidation (`server/delta-strata-proof-audit.ss`):
       fail-closed `422` rejection on reused approximate partition hashes,
       seed inclusion, exact `dirty + clean = total` partition, cross-tenant edge-closed
       disjointness (zero noisy-neighbor invalidation), and post-KV vs pre-KV dirty range.

  Target compiler: Lean 4 core (`lean -DwarningAsError=true`, zero external deps).
-/

namespace Kontinuum.Phase69

/-! ## Section 1: Live Hardware Host OS VM Pressure Conservative Join -/

/-- Clamped extreme threshold `min extPct 15`. -/
def clampExt (extPct : Nat) : Nat :=
  min extPct 15

/-- `REQ-EMMU-57` available-RAM percentage mapped to EMMU 4-tier pressure `0..3`. -/
def osAvailPctPressure (availPct extPct : Nat) : Nat :=
  let ec := clampExt extPct
  if availPct >= 25 then 0
  else if availPct >= 15 then 1
  else if availPct >= ec then 2
  else 3

/-- Integer available-RAM percentage in `[0, 100]`, failing closed to `0` when `totalMb = 0`. -/
def computeAvailPct (totalMb availBytes : Nat) : Nat :=
  if totalMb == 0 then 0
  else min 100 ((availBytes * 100) / (totalMb * 1048576))

/-- Conservative join matching `hw-memory-sample->emmu-pressure`. -/
def hwMemoryPressure (totalMb availBytes kernelLvl extPct : Nat) : Nat :=
  max (osAvailPctPressure (computeAvailPct totalMb availBytes) extPct) (min kernelLvl 3)

theorem hwPressure_in_bounds (totalMb availBytes kernelLvl extPct : Nat) :
    hwMemoryPressure totalMb availBytes kernelLvl extPct <= 3 := by
  unfold hwMemoryPressure osAvailPctPressure clampExt
  by_cases h1 : computeAvailPct totalMb availBytes >= 25 <;>
  by_cases h2 : computeAvailPct totalMb availBytes >= 15 <;>
  by_cases h3 : computeAvailPct totalMb availBytes >= min extPct 15 <;>
  simp [h1, h2, h3] <;> omega

theorem hwPressure_zero_total_fail_closed (availBytes kernelLvl extPct : Nat)
    (hExt : extPct >= 1) :
    hwMemoryPressure 0 availBytes kernelLvl extPct = 3 := by
  unfold hwMemoryPressure computeAvailPct osAvailPctPressure clampExt
  have hEc : min extPct 15 >= 1 := by omega
  have hLt : ¬ (0 >= min extPct 15) := by omega
  simp [hLt]
  omega

theorem hwPressure_dominates_pct (totalMb availBytes kernelLvl extPct : Nat) :
    osAvailPctPressure (computeAvailPct totalMb availBytes) extPct <=
      hwMemoryPressure totalMb availBytes kernelLvl extPct := by
  unfold hwMemoryPressure
  exact Nat.le_max_left _ _

theorem hwPressure_dominates_kernel (totalMb availBytes kernelLvl extPct : Nat) :
    min kernelLvl 3 <= hwMemoryPressure totalMb availBytes kernelLvl extPct := by
  unfold hwMemoryPressure
  exact Nat.le_max_right _ _

private theorem osAvailPctPressure_antitone {p1 p2 extPct : Nat} (h : p1 <= p2) :
    osAvailPctPressure p2 extPct <= osAvailPctPressure p1 extPct := by
  unfold osAvailPctPressure clampExt
  by_cases a1 : p1 >= 25 <;> by_cases a2 : p2 >= 25 <;>
  by_cases b1 : p1 >= 15 <;> by_cases b2 : p2 >= 15 <;>
  by_cases c1 : p1 >= min extPct 15 <;> by_cases c2 : p2 >= min extPct 15 <;>
  simp [a1, a2, b1, b2, c1, c2] <;> omega

private theorem computeAvailPct_monotone {totalMb a1 a2 : Nat} (h : a1 <= a2) :
    computeAvailPct totalMb a1 <= computeAvailPct totalMb a2 := by
  unfold computeAvailPct
  by_cases hz : totalMb = 0
  · simp [hz]
  · have hMul : a1 * 100 <= a2 * 100 := Nat.mul_le_mul_right 100 h
    have hDiv : (a1 * 100) / (totalMb * 1048576) <= (a2 * 100) / (totalMb * 1048576) :=
      Nat.div_le_div_right hMul
    simp [hz]
    omega

theorem hwPressure_antitone_in_avail (totalMb a1 a2 kernelLvl extPct : Nat) (h : a1 <= a2) :
    hwMemoryPressure totalMb a2 kernelLvl extPct <=
      hwMemoryPressure totalMb a1 kernelLvl extPct := by
  unfold hwMemoryPressure
  have hp : computeAvailPct totalMb a1 <= computeAvailPct totalMb a2 :=
    computeAvailPct_monotone h
  have ha : osAvailPctPressure (computeAvailPct totalMb a2) extPct <=
      osAvailPctPressure (computeAvailPct totalMb a1) extPct :=
    osAvailPctPressure_antitone hp
  omega

theorem hwPressure_monotone_in_kernel (totalMb availBytes k1 k2 extPct : Nat) (h : k1 <= k2) :
    hwMemoryPressure totalMb availBytes k1 extPct <=
      hwMemoryPressure totalMb availBytes k2 extPct := by
  unfold hwMemoryPressure
  omega

/-! ## Section 2: Policy-Sealed ADR-0107 UMA Metal Async FFN & REQ-EMMU-58..59 Ping-Pong -/

def gpuSlot (waveEpoch nSlots : Nat) : Nat := waveEpoch % nSlots
def cpuSlot (waveEpoch nSlots : Nat) : Nat := (waveEpoch + 1) % nSlots

theorem pingpong_slots_disjoint (waveEpoch nSlots : Nat) (hSlots : nSlots >= 2) :
    gpuSlot waveEpoch nSlots != cpuSlot waveEpoch nSlots := by
  unfold gpuSlot cpuSlot
  have hModLt : waveEpoch % nSlots < nSlots := Nat.mod_lt _ (by omega)
  have hAdd : (waveEpoch + 1) % nSlots = (waveEpoch % nSlots + 1) % nSlots := by
    rw [Nat.add_mod, Nat.mod_eq_of_lt (by omega : 1 < nSlots)]
  have hNe : waveEpoch % nSlots ≠ (waveEpoch + 1) % nSlots := by
    rw [hAdd]
    by_cases hWrap : waveEpoch % nSlots + 1 < nSlots
    · rw [Nat.mod_eq_of_lt hWrap]; omega
    · have hEq : waveEpoch % nSlots + 1 = nSlots := by omega
      rw [hEq, Nat.mod_self]; omega
  simp [hNe]

theorem pingpong_slots_in_bounds (waveEpoch nSlots : Nat) (hSlots : nSlots >= 2) :
    gpuSlot waveEpoch nSlots < nSlots ∧ cpuSlot waveEpoch nSlots < nSlots := by
  unfold gpuSlot cpuSlot
  constructor <;> exact Nat.mod_lt _ (by omega)

theorem pingpong_epoch_window_safe (waveEpoch nSlots : Nat) (hSlots : nSlots >= 2) :
    let committed := waveEpoch - (nSlots - 1)
    committed <= waveEpoch ∧ waveEpoch - committed < nSlots := by
  dsimp only
  omega

/-- Balanced submits, awaits, and overlap stages in `execute-emmu-hybrid-metal-uma-pingpong-fanout!`. -/
def pingpongSubmits (nLayers : Nat) : Nat := 1 + nLayers + (nLayers - 1)
def pingpongAwaits (nLayers : Nat) : Nat := nLayers + (nLayers - 1) + 1
def pingpongOverlapStages (nLayers : Nat) : Nat := nLayers + (nLayers - 1)

theorem pingpong_balanced_submits_awaits (nLayers : Nat) (hL : nLayers >= 1) :
    pingpongSubmits nLayers = 2 * nLayers ∧
    pingpongAwaits nLayers = 2 * nLayers ∧
    pingpongSubmits nLayers = pingpongAwaits nLayers ∧
    pingpongOverlapStages nLayers = 2 * nLayers - 1 := by
  unfold pingpongSubmits pingpongAwaits pingpongOverlapStages
  omega

/-- `uint32_t` low projection modeling C11 ABI truncation. -/
def u32Low (n : Nat) : Nat := n % 4294967296

/-- Full collision-immune policy-sealed Metal async FFN admission model. -/
structure MetalFfnOutcome where
  status       : Nat
  gpuSubmitted : Bool
  outMutated   : Bool
  u32Collided  : Bool
  deriving DecidableEq

def evalPolicyMetalFfn (reqDom expDom reqPS expPS : Nat)
    (validShape commitFlag metalAvail : Bool) : MetalFfnOutcome :=
  if reqDom == 0 || expDom == 0 || reqPS == 0 || expPS == 0 || !validShape then
    { status := 400, gpuSubmitted := false, outMutated := false, u32Collided := false }
  else if reqDom != expDom || reqPS != expPS then
    { status := 403, gpuSubmitted := false, outMutated := false,
      u32Collided := (u32Low reqDom == u32Low expDom) }
  else if !commitFlag then
    { status := 200, gpuSubmitted := false, outMutated := false, u32Collided := false }
  else if !metalAvail then
    { status := 503, gpuSubmitted := false, outMutated := false, u32Collided := false }
  else
    { status := 200, gpuSubmitted := true, outMutated := true, u32Collided := false }

theorem metalFfn_u32_collision_rejected_no_submit (baseDom k pSeal : Nat)
    (hBase : baseDom > 0) (hK : k > 0) (hPS : pSeal > 0)
    (commitFlag metalAvail : Bool) :
    let reqDom := baseDom + k * 4294967296
    let res := evalPolicyMetalFfn reqDom baseDom pSeal pSeal true commitFlag metalAvail
    u32Low reqDom = u32Low baseDom ∧
    res.status = 403 ∧ res.gpuSubmitted = false ∧ res.outMutated = false ∧ res.u32Collided = true := by
  dsimp only
  have hMod : u32Low (baseDom + k * 4294967296) = u32Low baseDom := by
    unfold u32Low
    omega
  have hMulNe : k * 4294967296 ≠ 0 := by omega
  have hB0 : baseDom ≠ 0 := by omega
  have hP0 : pSeal ≠ 0 := by omega
  refine ⟨hMod, ?_⟩
  unfold evalPolicyMetalFfn
  simp [hB0, hP0, hMulNe, hMod]

theorem metalFfn_readonly_abort_zero_ulp (dom pSeal : Nat)
    (hDom : dom > 0) (hPS : pSeal > 0) (metalAvail : Bool) :
    let res := evalPolicyMetalFfn dom dom pSeal pSeal true false metalAvail
    res.status = 200 ∧ res.gpuSubmitted = false ∧ res.outMutated = false := by
  dsimp only
  have hD0 : dom ≠ 0 := by omega
  have hP0 : pSeal ≠ 0 := by omega
  unfold evalPolicyMetalFfn
  simp [hD0, hP0]

/-- Dual micro-batch (`mb0`, `mb1`) admission model for hybrid UMA ping-pong. -/
structure PingpongOutcome where
  status      : Nat
  cpuCalls    : Nat
  gpuCalls    : Nat
  outMutated  : Bool
  deriving DecidableEq

def evalDualMbPingpong (nLayers mb0Dom mb0PS mb1Dom mb1PS expDom expPS : Nat)
    (commitFlag metalAvail : Bool) : PingpongOutcome :=
  if mb0Dom == 0 || mb0PS == 0 || mb1Dom == 0 || mb1PS == 0 || expDom == 0 || expPS == 0 || nLayers == 0 then
    { status := 400, cpuCalls := 0, gpuCalls := 0, outMutated := false }
  else if mb0Dom != expDom || mb0PS != expPS || mb1Dom != expDom || mb1PS != expPS then
    { status := 403, cpuCalls := 0, gpuCalls := 0, outMutated := false }
  else if !commitFlag then
    { status := 200, cpuCalls := 0, gpuCalls := 0, outMutated := false }
  else if !metalAvail then
    { status := 503, cpuCalls := 0, gpuCalls := 0, outMutated := false }
  else
    { status := 200, cpuCalls := 2 * nLayers, gpuCalls := 2 * nLayers, outMutated := true }

theorem hybridPingpong_dual_mb_isolated (nLayers mb0Dom mb0PS mb1Dom mb1PS expDom expPS : Nat)
    (commitFlag metalAvail : Bool)
    (hValid : nLayers > 0 ∧ mb0Dom > 0 ∧ mb0PS > 0 ∧ mb1Dom > 0 ∧ mb1PS > 0 ∧ expDom > 0 ∧ expPS > 0)
    (hMismatch : mb0Dom ≠ expDom ∨ mb0PS ≠ expPS ∨ mb1Dom ≠ expDom ∨ mb1PS ≠ expPS) :
    let res := evalDualMbPingpong nLayers mb0Dom mb0PS mb1Dom mb1PS expDom expPS commitFlag metalAvail
    res.status = 403 ∧ res.cpuCalls = 0 ∧ res.gpuCalls = 0 ∧ res.outMutated = false := by
  dsimp only
  unfold evalDualMbPingpong
  have hC1 : (mb0Dom == 0 || mb0PS == 0 || mb1Dom == 0 || mb1PS == 0 ||
              expDom == 0 || expPS == 0 || nLayers == 0) = false := by
    rcases hValid with ⟨h1, h2, h3, h4, h5, h6, h7⟩
    have : mb0Dom ≠ 0 := by omega
    have : mb0PS ≠ 0 := by omega
    have : mb1Dom ≠ 0 := by omega
    have : mb1PS ≠ 0 := by omega
    have : expDom ≠ 0 := by omega
    have : expPS ≠ 0 := by omega
    have : nLayers ≠ 0 := by omega
    simp [*]
  have hC2 : (mb0Dom != expDom || mb0PS != expPS || mb1Dom != expDom || mb1PS != expPS) = true := by
    rcases hMismatch with h | h | h | h <;> simp [h]
  simp [hC1, hC2]

/-! ## Section 3: Exact Proof Hash Admission & Tenant-Isolated Dirty-Cone Partition -/

/-- Exactness flag produced by `seal-and-dedup-layer-causal-radix!`. -/
def hashesLayerExact (reuseByPartition : Bool) (reusedLayers : Nat) : Bool :=
  (!reuseByPartition) || (reusedLayers == 0)

/-- Fail-closed witness admission code (`200` admitted, `422` rejected). -/
def auditRadixProofStatus (reuseByPartition : Bool) (reusedLayers : Nat) : Nat :=
  if hashesLayerExact reuseByPartition reusedLayers then 200 else 422

theorem radixProof_reused_partition_rejected (reusedLayers : Nat) (hPos : reusedLayers > 0) :
    hashesLayerExact true reusedLayers = false ∧
    auditRadixProofStatus true reusedLayers = 422 := by
  have hNe : reusedLayers ≠ 0 := by omega
  unfold auditRadixProofStatus hashesLayerExact
  simp [hNe]

theorem radixProof_exact_required_for_witness (reuseByPartition : Bool) (reusedLayers : Nat)
    (hAdmit : auditRadixProofStatus reuseByPartition reusedLayers = 200) :
    hashesLayerExact reuseByPartition reusedLayers = true := by
  unfold auditRadixProofStatus at hAdmit
  by_cases hE : hashesLayerExact reuseByPartition reusedLayers = true
  · exact hE
  · have hF : hashesLayerExact reuseByPartition reusedLayers = false := by
      cases hc : hashesLayerExact reuseByPartition reusedLayers <;> simp_all
    simp [hF] at hAdmit

/-- Finite inductive dirty-cone closure over reverse dependency relation `depOf parent child`. -/
inductive InDirtyCone {α : Type} (depOf : α → α → Prop) (seeds : α → Prop) : α → Prop
  | seed {x} : seeds x → InDirtyCone depOf seeds x
  | step {u v} : InDirtyCone depOf seeds u → depOf u v → InDirtyCone depOf seeds v

theorem dirtyCone_seed_subset {α : Type} (depOf : α → α → Prop) (seeds : α → Prop) (x : α)
    (hs : seeds x) : InDirtyCone depOf seeds x :=
  InDirtyCone.seed hs

theorem dirtyCone_partition_exact {α : Type} (isDirty : α → Bool) (nodes : List α) :
    (nodes.filter isDirty).length + (nodes.filter (fun x => !isDirty x)).length = nodes.length := by
  induction nodes with
  | nil => simp
  | cons hd tl ih =>
    cases h : isDirty hd <;> simp [h] <;> omega

theorem dirtyCone_cross_tenant_disjoint {α : Type}
    (depOf : α → α → Prop) (domOf : α → Nat) (targetDom : Nat) (seeds : α → Prop)
    (hSeedDom : ∀ x, seeds x → domOf x = targetDom)
    (hEdgeIso : ∀ u v, depOf u v → domOf u = domOf v)
    (y : α) (hDirty : InDirtyCone depOf seeds y) :
    domOf y = targetDom := by
  induction hDirty with
  | seed hs => exact hSeedDom _ hs
  | step _ hEdge ih => rw [← hEdgeIso _ _ hEdge]; exact ih

theorem dirtyCone_other_tenant_always_clean {α : Type}
    (depOf : α → α → Prop) (domOf : α → Nat) (targetDom : Nat) (seeds : α → Prop)
    (hSeedDom : ∀ x, seeds x → domOf x = targetDom)
    (hEdgeIso : ∀ u v, depOf u v → domOf u = domOf v)
    (y : α) (hOther : domOf y ≠ targetDom) :
    ¬ InDirtyCone depOf seeds y := by
  intro hDirty
  exact hOther (dirtyCone_cross_tenant_disjoint depOf domOf targetDom seeds hSeedDom hEdgeIso y hDirty)

/-- Sub-layer KV dirty-range model matching `compute-sublayer-kv-dirty-range`.
    `isPostKv = true` means only post-KV targets (`o_proj`/MLP) changed at layer `L`. -/
def sublayerCleanKv (nLayers mutLayer : Nat) (isPostKv : Bool) : Nat :=
  if mutLayer >= nLayers then nLayers
  else if isPostKv then min nLayers (mutLayer + 1)
  else mutLayer

def sublayerDirtyKv (nLayers mutLayer : Nat) (isPostKv : Bool) : Nat :=
  nLayers - sublayerCleanKv nLayers mutLayer isPostKv

theorem sublayerDirtyKv_post_kv_saves_mutated_layer (nLayers mutLayer : Nat)
    (hL : mutLayer < nLayers) :
    sublayerCleanKv nLayers mutLayer true = mutLayer + 1 ∧
    sublayerDirtyKv nLayers mutLayer true = nLayers - (mutLayer + 1) ∧
    sublayerCleanKv nLayers mutLayer true + sublayerDirtyKv nLayers mutLayer true = nLayers := by
  unfold sublayerDirtyKv sublayerCleanKv
  have hNot : ¬ (mutLayer >= nLayers) := by omega
  simp [hNot]
  omega

theorem sublayerDirtyKv_final_post_kv_zero_invalidation (nLayers : Nat) (hN : nLayers >= 1) :
    sublayerCleanKv nLayers (nLayers - 1) true = nLayers ∧
    sublayerDirtyKv nLayers (nLayers - 1) true = 0 := by
  unfold sublayerDirtyKv sublayerCleanKv
  have hNot : ¬ (nLayers - 1 >= nLayers) := by omega
  simp [hNot]
  omega

theorem sublayerDirtyKv_pre_kv_strictly_dirtier (nLayers mutLayer : Nat)
    (hL : mutLayer < nLayers) :
    sublayerCleanKv nLayers mutLayer false = mutLayer ∧
    sublayerDirtyKv nLayers mutLayer false = nLayers - mutLayer ∧
    sublayerDirtyKv nLayers mutLayer true + 1 = sublayerDirtyKv nLayers mutLayer false := by
  unfold sublayerDirtyKv sublayerCleanKv
  have hNot : ¬ (mutLayer >= nLayers) := by omega
  simp [hNot]
  omega

end Kontinuum.Phase69
