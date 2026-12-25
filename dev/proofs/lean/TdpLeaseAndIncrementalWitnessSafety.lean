/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 70 Zero-C Convergence Invariants:
    1. `REQ-EMMU-60` multi-session live available-RAM admission & power-proportional
       SoC TDP E-Core pacing (`server/delta-strata-sse-bridge.ss`):
       fail-closed blocking under critical/extreme OS VM pressure, exact headroom margin,
       envelope bound with reserved OS P-Cores, hidden E-Core background classification,
       and pressure clamping preventing interactive P-Core runaway under pressure >= 2.
    2. Per-slot 64-bit async Metal UMA lease linear FSM (`policy-metal-async-bridge.ss`):
       idle <-> inflight linearity, double-submit `409` rejection, premature await `409`,
       `uint32_t`-colliding cross-tenant await theft `403` with non-destructive slot
       preservation, policy drift `403`, shape mismatch `400`, rightful owner release,
       and concurrent dual-slot isolation of `d` vs `d + k * 2^32`.
    3. Heterogeneous same-tenant dual-LoRA post-KV ping-pong (`policy-metal-async-bridge.ss`)
       & `REQ-IDWR-55..56` incremental `O(k log N)` `WitnessTree` dirty-cone patching /
       cross-PID snapshot diff (`server/delta-strata-incremental-witness.ss`).

  Target compiler: Lean 4 core (`lean -DwarningAsError=true`, zero external deps).
-/

namespace Kontinuum.Phase70

/-! ## Section 1: REQ-EMMU-60 Live-RAM Admission & TDP E-Core Pacing -/

/-- Admission predicate mirroring `evaluate-live-ram-adapter-admission` x `live-available-ram-admit?`. -/
def liveRamAdmit (adapterMib liveAvailMib minHeadroomMib emmuPressure : Nat) : Bool :=
  (emmuPressure < 2) &&
  (adapterMib > 0) &&
  (minHeadroomMib > 0) &&
  (minHeadroomMib < liveAvailMib) &&
  (adapterMib + minHeadroomMib <= liveAvailMib)

theorem liveRamAdmit_blocks_critical_and_extreme
    (adapterMib liveAvailMib minHeadroomMib emmuPressure : Nat)
    (hCrit : emmuPressure >= 2) :
    liveRamAdmit adapterMib liveAvailMib minHeadroomMib emmuPressure = false := by
  unfold liveRamAdmit
  have hNot : ¬ (emmuPressure < 2) := by omega
  simp [hNot]

theorem liveRamAdmit_implies_headroom_margin
    (adapterMib liveAvailMib minHeadroomMib emmuPressure : Nat)
    (hOk : liveRamAdmit adapterMib liveAvailMib minHeadroomMib emmuPressure = true) :
    emmuPressure <= 1 ∧
    adapterMib > 0 ∧
    minHeadroomMib > 0 ∧
    adapterMib + minHeadroomMib <= liveAvailMib := by
  unfold liveRamAdmit at hOk
  simp [Bool.and_eq_true] at hOk
  omega

theorem liveRamAdmit_rejects_zero_inputs
    (adapterMib liveAvailMib minHeadroomMib emmuPressure : Nat)
    (hZero : adapterMib = 0 ∨ minHeadroomMib = 0) :
    liveRamAdmit adapterMib liveAvailMib minHeadroomMib emmuPressure = false := by
  unfold liveRamAdmit
  rcases hZero with h | h <;> simp [h]

/-- TDP QoS tier matching `runtime/residency-guard/objects.ss`. -/
inductive TdpQosTier where
  | efficiencyBackground
  | utilityPaced
  | interactivePerformance
  deriving DecidableEq

def tdpSafe (socTdpMw eCoreMw gpuBoostMw pCoresReserved : Nat) : Bool :=
  (socTdpMw > 0) && (pCoresReserved > 0) && (eCoreMw + gpuBoostMw <= socTdpMw)

def rawTdpQosTier (pCoresReserved cpuUs gpuUs : Nat) : TdpQosTier :=
  if gpuUs == 0 then .utilityPaced
  else if pCoresReserved > 0 && cpuUs <= gpuUs then .efficiencyBackground
  else if cpuUs <= gpuUs + gpuUs / 2 then .utilityPaced
  else .interactivePerformance

def clampedTdpQosTier (pCoresReserved cpuUs gpuUs emmuPressure : Nat) (clampFlag : Bool) : TdpQosTier :=
  let raw := rawTdpQosTier pCoresReserved cpuUs gpuUs
  if clampFlag && emmuPressure >= 2 && raw == .interactivePerformance then
    .utilityPaced
  else
    raw

theorem tdpSafe_envelope_bound (socTdpMw eCoreMw gpuBoostMw pCoresReserved : Nat)
    (hSafe : tdpSafe socTdpMw eCoreMw gpuBoostMw pCoresReserved = true) :
    socTdpMw > 0 ∧ pCoresReserved >= 1 ∧ eCoreMw + gpuBoostMw <= socTdpMw := by
  unfold tdpSafe at hSafe
  simp [Bool.and_eq_true] at hSafe
  omega

theorem tdpQos_hidden_ecore_picks_background (pCoresReserved cpuUs gpuUs : Nat)
    (hPC : pCoresReserved >= 1) (hGpu : gpuUs > 0) (hHide : cpuUs <= gpuUs) :
    rawTdpQosTier pCoresReserved cpuUs gpuUs = .efficiencyBackground := by
  unfold rawTdpQosTier
  have hG0 : gpuUs ≠ 0 := by omega
  have hP0 : pCoresReserved > 0 := by omega
  simp [hG0, hP0, hHide]

theorem tdpQos_pressure_clamp_no_interactive_boost
    (pCoresReserved cpuUs gpuUs emmuPressure : Nat) (hPress : emmuPressure >= 2) :
    clampedTdpQosTier pCoresReserved cpuUs gpuUs emmuPressure true ≠ .interactivePerformance := by
  unfold clampedTdpQosTier
  cases hRaw : rawTdpQosTier pCoresReserved cpuUs gpuUs <;> simp [hPress]

/-! ## Section 2: Per-Slot 64-Bit Async Metal UMA Lease Linear FSM -/

def u32Low (n : Nat) : Nat := n % 4294967296

inductive SlotLease where
  | idle
  | inflight (dom pSeal bLen mLen : Nat)
  deriving DecidableEq

structure LeaseSubmitRes where
  status : Nat
  next   : SlotLease
  deriving DecidableEq

structure LeaseAwaitRes where
  status      : Nat
  next        : SlotLease
  u32Collided : Bool
  outMutated  : Bool
  deriving DecidableEq

def leaseSubmit (cur : SlotLease) (dom pSeal bLen mLen : Nat) : LeaseSubmitRes :=
  if dom == 0 || pSeal == 0 || bLen == 0 || mLen == 0 then
    { status := 400, next := cur }
  else
    match cur with
    | .idle => { status := 200, next := .inflight dom pSeal bLen mLen }
    | .inflight _ _ _ _ => { status := 409, next := cur }

def leaseAwait (cur : SlotLease) (reqDom reqPS bLen mLen : Nat) : LeaseAwaitRes :=
  if reqDom == 0 || reqPS == 0 || bLen == 0 || mLen == 0 then
    { status := 400, next := cur, u32Collided := false, outMutated := false }
  else
    match cur with
    | .idle =>
      { status := 409, next := .idle, u32Collided := false, outMutated := false }
    | .inflight lDom lPS lB lM =>
      if reqDom != lDom || reqPS != lPS then
        { status := 403, next := cur,
          u32Collided := (u32Low reqDom == u32Low lDom), outMutated := false }
      else if bLen != lB || mLen != lM then
        { status := 400, next := cur, u32Collided := false, outMutated := false }
      else
        { status := 200, next := .idle, u32Collided := false, outMutated := true }

theorem leaseSubmit_idle_to_inflight (dom pSeal bLen mLen : Nat)
    (hV : dom > 0 ∧ pSeal > 0 ∧ bLen > 0 ∧ mLen > 0) :
    let r := leaseSubmit .idle dom pSeal bLen mLen
    r.status = 200 ∧ r.next = .inflight dom pSeal bLen mLen := by
  dsimp only
  unfold leaseSubmit
  rcases hV with ⟨h1, h2, h3, h4⟩
  have : dom ≠ 0 := by omega
  have : pSeal ≠ 0 := by omega
  have : bLen ≠ 0 := by omega
  have : mLen ≠ 0 := by omega
  simp [*]

theorem leaseSubmit_double_submit_rejected (lDom lPS lB lM dom pSeal bLen mLen : Nat)
    (hV : dom > 0 ∧ pSeal > 0 ∧ bLen > 0 ∧ mLen > 0) :
    let cur := SlotLease.inflight lDom lPS lB lM
    let r := leaseSubmit cur dom pSeal bLen mLen
    r.status = 409 ∧ r.next = cur := by
  dsimp only
  unfold leaseSubmit
  rcases hV with ⟨h1, h2, h3, h4⟩
  have : dom ≠ 0 := by omega
  have : pSeal ≠ 0 := by omega
  have : bLen ≠ 0 := by omega
  have : mLen ≠ 0 := by omega
  simp [*]

theorem leaseAwait_idle_rejected (reqDom reqPS bLen mLen : Nat)
    (hV : reqDom > 0 ∧ reqPS > 0 ∧ bLen > 0 ∧ mLen > 0) :
    let r := leaseAwait .idle reqDom reqPS bLen mLen
    r.status = 409 ∧ r.next = .idle ∧ r.outMutated = false := by
  dsimp only
  unfold leaseAwait
  rcases hV with ⟨h1, h2, h3, h4⟩
  have : reqDom ≠ 0 := by omega
  have : reqPS ≠ 0 := by omega
  have : bLen ≠ 0 := by omega
  have : mLen ≠ 0 := by omega
  simp [*]

theorem leaseAwait_u32_collision_theft_blocked_and_preserved
    (baseDom k pSeal bLen mLen : Nat)
    (hBase : baseDom > 0) (hK : k > 0) (hPS : pSeal > 0) (hB : bLen > 0) (hM : mLen > 0) :
    let thiefDom := baseDom + k * 4294967296
    let cur := SlotLease.inflight baseDom pSeal bLen mLen
    let r := leaseAwait cur thiefDom pSeal bLen mLen
    u32Low thiefDom = u32Low baseDom ∧
    r.status = 403 ∧ r.next = cur ∧ r.u32Collided = true ∧ r.outMutated = false := by
  dsimp only
  have hMod : u32Low (baseDom + k * 4294967296) = u32Low baseDom := by
    unfold u32Low; omega
  have hMul : k * 4294967296 ≠ 0 := by omega
  have hB0 : baseDom ≠ 0 := by omega
  have hP0 : pSeal ≠ 0 := by omega
  have hBl : bLen ≠ 0 := by omega
  have hMl : mLen ≠ 0 := by omega
  refine ⟨hMod, ?_⟩
  unfold leaseAwait
  simp [hB0, hP0, hBl, hMl, hMul, hMod]

theorem leaseAwait_policy_drift_blocked_and_preserved
    (dom lPS reqPS bLen mLen : Nat)
    (hV : dom > 0 ∧ lPS > 0 ∧ reqPS > 0 ∧ bLen > 0 ∧ mLen > 0)
    (hDrift : reqPS ≠ lPS) :
    let cur := SlotLease.inflight dom lPS bLen mLen
    let r := leaseAwait cur dom reqPS bLen mLen
    r.status = 403 ∧ r.next = cur ∧ r.outMutated = false := by
  dsimp only
  unfold leaseAwait
  rcases hV with ⟨h1, _h2, h3, h4, h5⟩
  have : dom ≠ 0 := by omega
  have : reqPS ≠ 0 := by omega
  have : bLen ≠ 0 := by omega
  have : mLen ≠ 0 := by omega
  simp [*]

theorem leaseAwait_shape_mismatch_blocked_and_preserved
    (dom pSeal lB lM bLen mLen : Nat)
    (hV : dom > 0 ∧ pSeal > 0 ∧ bLen > 0 ∧ mLen > 0)
    (hBad : bLen ≠ lB ∨ mLen ≠ lM) :
    let cur := SlotLease.inflight dom pSeal lB lM
    let r := leaseAwait cur dom pSeal bLen mLen
    r.status = 400 ∧ r.next = cur ∧ r.outMutated = false := by
  dsimp only
  unfold leaseAwait
  rcases hV with ⟨h1, h2, h3, h4⟩
  have hD : dom ≠ 0 := by omega
  have hP : pSeal ≠ 0 := by omega
  have hB : bLen ≠ 0 := by omega
  have hM : mLen ≠ 0 := by omega
  rcases hBad with h | h <;> simp [hD, hP, hB, hM, h]

theorem leaseAwait_rightful_owner_releases_to_idle (dom pSeal bLen mLen : Nat)
    (hV : dom > 0 ∧ pSeal > 0 ∧ bLen > 0 ∧ mLen > 0) :
    let r := leaseAwait (.inflight dom pSeal bLen mLen) dom pSeal bLen mLen
    r.status = 200 ∧ r.next = .idle ∧ r.outMutated = true := by
  dsimp only
  unfold leaseAwait
  rcases hV with ⟨h1, h2, h3, h4⟩
  have : dom ≠ 0 := by omega
  have : pSeal ≠ 0 := by omega
  have : bLen ≠ 0 := by omega
  have : mLen ≠ 0 := by omega
  simp [*]

theorem dualSlot_concurrent_u32_colliding_tenants_isolated
    (baseDom k ps0 ps1 bLen mLen : Nat)
    (hBase : baseDom > 0) (hK : k > 0) (hP0 : ps0 > 0) (hP1 : ps1 > 0)
    (hB : bLen > 0) (hM : mLen > 0) :
    let hiDom := baseDom + k * 4294967296
    let s0 := SlotLease.inflight baseDom ps0 bLen mLen
    let s1 := SlotLease.inflight hiDom   ps1 bLen mLen
    (leaseAwait s0 hiDom ps0 bLen mLen).status = 403 ∧
    (leaseAwait s0 hiDom ps0 bLen mLen).next = s0 ∧
    (leaseAwait s1 baseDom ps1 bLen mLen).status = 403 ∧
    (leaseAwait s1 baseDom ps1 bLen mLen).next = s1 := by
  dsimp only
  have hMul : k * 4294967296 ≠ 0 := by omega
  have hD0 : baseDom ≠ 0 := by omega
  have hP0' : ps0 ≠ 0 := by omega
  have hP1' : ps1 ≠ 0 := by omega
  have hB' : bLen ≠ 0 := by omega
  have hM' : mLen ≠ 0 := by omega
  unfold leaseAwait
  simp [hD0, hP0', hP1', hB', hM', hMul]

/-! ## Section 3: Heterogeneous Dual-LoRA Ping-Pong & Incremental Witness Patching -/

structure DualLoraRes where
  status           : Nat
  dualLoraDistinct : Bool
  cpuCalls         : Nat
  gpuCalls         : Nat
  deriving DecidableEq

def evalHeteroDualLora (nLayers mb0Dom mb0PS mb1Dom mb1PS expDom expPS0 expPS1 : Nat)
    (reqKv : Bool) (kvShared minKv : Nat) (commitFlag : Bool) : DualLoraRes :=
  if nLayers == 0 || mb0Dom == 0 || mb0PS == 0 || mb1Dom == 0 || mb1PS == 0 ||
     expDom == 0 || expPS0 == 0 || expPS1 == 0 then
    { status := 400, dualLoraDistinct := false, cpuCalls := 0, gpuCalls := 0 }
  else if mb0Dom != expDom || mb1Dom != expDom || mb0PS != expPS0 || mb1PS != expPS1 then
    { status := 403, dualLoraDistinct := false, cpuCalls := 0, gpuCalls := 0 }
  else if reqKv && kvShared < minKv then
    { status := 409, dualLoraDistinct := false, cpuCalls := 0, gpuCalls := 0 }
  else if !commitFlag then
    { status := 200, dualLoraDistinct := (expPS0 != expPS1), cpuCalls := 0, gpuCalls := 0 }
  else
    { status := 200, dualLoraDistinct := (expPS0 != expPS1),
      cpuCalls := 2 * nLayers, gpuCalls := 2 * nLayers }

theorem heteroDualLora_allows_distinct_post_kv_same_tenant
    (nLayers dom ps0 ps1 kvShared minKv : Nat)
    (hV : nLayers > 0 ∧ dom > 0 ∧ ps0 > 0 ∧ ps1 > 0)
    (hDist : ps0 ≠ ps1) (hKv : kvShared >= minKv) :
    let r := evalHeteroDualLora nLayers dom ps0 dom ps1 dom ps0 ps1 true kvShared minKv true
    r.status = 200 ∧ r.dualLoraDistinct = true ∧
    r.cpuCalls = 2 * nLayers ∧ r.gpuCalls = 2 * nLayers := by
  dsimp only
  unfold evalHeteroDualLora
  rcases hV with ⟨h1, h2, h3, h4⟩
  have hN : nLayers ≠ 0 := by omega
  have hD : dom ≠ 0 := by omega
  have hP0 : ps0 ≠ 0 := by omega
  have hP1 : ps1 ≠ 0 := by omega
  have hNotLt : ¬ (kvShared < minKv) := by omega
  simp [hN, hD, hP0, hP1, hDist, hNotLt]

theorem heteroDualLora_blocks_cross_tenant_u32_collision
    (nLayers baseDom k ps0 ps1 kvShared minKv : Nat) (reqKv commitFlag : Bool)
    (hV : nLayers > 0 ∧ baseDom > 0 ∧ k > 0 ∧ ps0 > 0 ∧ ps1 > 0) :
    let hiDom := baseDom + k * 4294967296
    let r := evalHeteroDualLora nLayers baseDom ps0 hiDom ps1 baseDom ps0 ps1 reqKv kvShared minKv commitFlag
    r.status = 403 ∧ r.cpuCalls = 0 ∧ r.gpuCalls = 0 := by
  dsimp only
  unfold evalHeteroDualLora
  rcases hV with ⟨h1, h2, h3, h4, h5⟩
  have hN : nLayers ≠ 0 := by omega
  have hD : baseDom ≠ 0 := by omega
  have hMul : k * 4294967296 ≠ 0 := by omega
  have hP0 : ps0 ≠ 0 := by omega
  have hP1 : ps1 ≠ 0 := by omega
  simp [hN, hD, hMul, hP0, hP1]

theorem heteroDualLora_blocks_insufficient_shared_kv
    (nLayers dom ps0 ps1 kvShared minKv : Nat) (commitFlag : Bool)
    (hV : nLayers > 0 ∧ dom > 0 ∧ ps0 > 0 ∧ ps1 > 0)
    (hLow : kvShared < minKv) :
    let r := evalHeteroDualLora nLayers dom ps0 dom ps1 dom ps0 ps1 true kvShared minKv commitFlag
    r.status = 409 ∧ r.cpuCalls = 0 ∧ r.gpuCalls = 0 := by
  dsimp only
  unfold evalHeteroDualLora
  rcases hV with ⟨h1, h2, h3, h4⟩
  have hN : nLayers ≠ 0 := by omega
  have hD : dom ≠ 0 := by omega
  have hP0 : ps0 ≠ 0 := by omega
  have hP1 : ps1 ≠ 0 := by omega
  simp [hN, hD, hP0, hP1, hLow]

/-- Incremental `WitnessTree` leaf patching gate & leaf map model (`REQ-IDWR-56`). -/
def patchStatus (baseValid allSeedsKnown nonEmptySeeds : Bool) : Nat :=
  if !baseValid then 422
  else if !nonEmptySeeds || !allSeedsKnown then 400
  else 200

def patchLeaf {α : Type} (isDirty : Nat → Bool) (oldLeaf : Nat → α) (updater : Nat → α → α) (i : Nat) : α :=
  if isDirty i then updater i (oldLeaf i) else oldLeaf i

theorem witnessPatch_unknown_seed_fail_closed (baseValid nonEmpty : Bool) :
    patchStatus baseValid false nonEmpty = (if baseValid then 400 else 422) := by
  unfold patchStatus
  cases baseValid <;> cases nonEmpty <;> rfl

theorem witnessPatch_tampered_base_fail_closed (allKnown nonEmpty : Bool) :
    patchStatus false allKnown nonEmpty = 422 := by
  unfold patchStatus
  rfl

theorem witnessPatch_preserves_clean_leaves {α : Type}
    (isDirty : Nat → Bool) (oldLeaf : Nat → α) (updater : Nat → α → α) (i : Nat)
    (hClean : isDirty i = false) :
    patchLeaf isDirty oldLeaf updater i = oldLeaf i := by
  unfold patchLeaf
  simp [hClean]

theorem witnessPatch_reverify_plus_skipped_eq_total
    (isDirty : Nat → Bool) (ords : List Nat) :
    (ords.filter isDirty).length + (ords.filter (fun i => !isDirty i)).length = ords.length := by
  induction ords with
  | nil => simp
  | cons hd tl ih =>
    cases h : isDirty hd <;> simp [h] <;> omega

/-- Cross-PID snapshot diff admission & canonical key-set partition (`REQ-IDWR-55`). -/
def snapshotDiffStatus (leftValid rightValid : Bool) : Nat :=
  if leftValid && rightValid then 200 else 422

theorem snapshotDiff_tampered_rejected_fail_closed (leftValid rightValid : Bool)
    (hBad : leftValid = false ∨ rightValid = false) :
    snapshotDiffStatus leftValid rightValid = 422 := by
  unfold snapshotDiffStatus
  rcases hBad with h | h <;> simp [h]

/-- Every key in the left snapshot is classified into exactly one of:
    removed (`!inRight`), unchanged (`inRight && eqDig`), or modified (`inRight && !eqDig`). -/
theorem snapshotDiff_left_partition_exact {α : Type}
    (inRight eqDig : α → Bool) (leftKeys : List α) :
    (leftKeys.filter (fun k => !inRight k)).length +
    (leftKeys.filter (fun k => inRight k && eqDig k)).length +
    (leftKeys.filter (fun k => inRight k && !eqDig k)).length = leftKeys.length := by
  induction leftKeys with
  | nil => simp
  | cons hd tl ih =>
    cases hr : inRight hd <;> cases he : eqDig hd <;> simp [hr, he] <;> omega

end Kontinuum.Phase70
