/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Lean 4 Safety Proofs for:
    - REQ-EMMU-80: Convergence-Compacted Active-Token Shared Expert,
                   Spine-Pure Disjoint Group Partitioning, and
                   Spine-Immune Joint Convergence-Mass Routing
    - REQ-EMMU-81: Zero-Penalty Context Ceiling Governor
-/

namespace EmmuActiveSharedCtxGovernorSafety

def bpsScale : Nat := 10000
def minRouterMassBps : Nat := 5000
def minRetentionFloorBps : Nat := 2500
def minAvailFloorMib : Nat := 2048
def activeTileTokens : Nat := 64

/-- REQ-EMMU-80: Effective joint router probability-mass threshold. -/
def jointRouterMassEff (cfgMass layerIdx minWarmup : Nat) (isSpine isAudit : Bool) : Nat :=
  if isAudit || isSpine || (layerIdx < minWarmup) then bpsScale
  else if cfgMass < minRouterMassBps || cfgMass >= bpsScale then bpsScale
  else cfgMass

/-- REQ-EMMU-80: Whether a token executes Shared Expert (true = must execute). -/
def activeSharedTokenExec (enableActive isAudit isSpine tokBypassed : Bool)
    (layerIdx minWarmup : Nat) : Bool :=
  if (!enableActive) || isAudit || isSpine || (layerIdx < minWarmup) then true
  else !tokBypassed

/-- REQ-EMMU-80: Clamped compacted active shared-expert token count. -/
def activeSharedEffCount (batchTok rawAct spineTok : Nat)
    (enableActive isAudit : Bool) (layerIdx minWarmup : Nat) : Nat :=
  let clampedSp := if spineTok <= batchTok then spineTok else batchTok
  if (!enableActive) || isAudit || (layerIdx < minWarmup) then batchTok
  else
    let act := if rawAct <= batchTok then rawAct else batchTok
    if act < clampedSp then clampedSp else act

/-- REQ-EMMU-80: Spine-pure disjoint expert partition (spine_tokens, non_spine_tokens). -/
def spinePureSplit (totalTok spineTok : Nat) : Nat × Nat :=
  let sp := if spineTok <= totalTok then spineTok else totalTok
  (sp, totalTok - sp)

/-- REQ-EMMU-80: Group count ceiling division. -/
def ceilGroups (toks cap : Nat) : Nat :=
  if toks = 0 || cap = 0 then 0 else (toks + cap - 1) / cap

/-- REQ-EMMU-81: Desktop Smoothness #1 accelerator admission predicate. -/
def admitAccelWave (osPressure liveAvailMib minLiveAvailMib : Nat) : Bool :=
  (osPressure = 0) && (liveAvailMib >= minLiveAvailMib)

/-- REQ-EMMU-81: Continuous context-pressure and surprisal-lifted retention (bps). -/
def ctxGovRetentionBps (zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps : Nat)
    (isAudit : Bool) : Nat :=
  if isAudit then bpsScale
  else if ctxTok <= zeroPenCtx || hardCeilCtx <= zeroPenCtx || surpFullBps = 0 then bpsScale
  else
    let spanCtx := hardCeilCtx - zeroPenCtx
    let overRaw := ctxTok - zeroPenCtx
    let over := if overRaw > spanCtx then spanCtx else overRaw
    let dropSpan := if minRetBps <= bpsScale then bpsScale - minRetBps else 0
    let ctxDrop := (over * dropSpan) / spanCtx
    let baseRet := bpsScale - ctxDrop
    let effSurp := if surpBps >= surpFullBps then surpFullBps else surpBps
    let deficit := bpsScale - baseRet
    let lift := (deficit * effSurp) / surpFullBps
    let r := baseRet + lift
    if r < minRetBps then minRetBps else if r > bpsScale then bpsScale else r

/-- REQ-EMMU-81: Coupled budget threshold (router mass or block-sparse energy mass). -/
def coupledMassBps (minMassBps retBps : Nat) (isAudit : Bool) : Nat :=
  if isAudit then bpsScale
  else if minMassBps >= bpsScale then bpsScale
  else
    let span := bpsScale - minMassBps
    let drop := if retBps <= bpsScale then bpsScale - retBps else 0
    let m := bpsScale - (drop * span) / bpsScale
    if m < minMassBps then minMassBps else m

/- ===================== REQ-EMMU-80 THEOREMS ===================== -/

theorem thm01_joint_router_mass_spine_immune
    (cfgMass layerIdx minWarmup : Nat) (isAudit : Bool) :
    jointRouterMassEff cfgMass layerIdx minWarmup true isAudit = bpsScale := by
  unfold jointRouterMassEff; simp

theorem thm02_joint_router_mass_audit_immune
    (cfgMass layerIdx minWarmup : Nat) (isSpine : Bool) :
    jointRouterMassEff cfgMass layerIdx minWarmup isSpine true = bpsScale := by
  unfold jointRouterMassEff; simp

theorem thm03_joint_router_mass_warmup_immune
    (cfgMass layerIdx minWarmup : Nat) (isSpine isAudit : Bool)
    (h : layerIdx < minWarmup) :
    jointRouterMassEff cfgMass layerIdx minWarmup isSpine isAudit = bpsScale := by
  unfold jointRouterMassEff
  have h1 : (isAudit || isSpine || decide (layerIdx < minWarmup)) = true := by
    simp [h]
  simp [h1]

theorem thm04_joint_router_mass_bounds
    (cfgMass layerIdx minWarmup : Nat) (isSpine isAudit : Bool) :
    minRouterMassBps <= jointRouterMassEff cfgMass layerIdx minWarmup isSpine isAudit ∧
    jointRouterMassEff cfgMass layerIdx minWarmup isSpine isAudit <= bpsScale := by
  unfold jointRouterMassEff bpsScale minRouterMassBps
  by_cases h1 : (isAudit || isSpine || decide (layerIdx < minWarmup)) = true
  · simp [h1]
  · by_cases h2 : (decide (cfgMass < 5000) || decide (cfgMass ≥ 10000)) = true
    · simp [h1, h2]
    · simp only [Bool.or_eq_true, decide_eq_true_eq, not_or] at h2
      simp [h1]
      split <;> omega

theorem thm05_active_shared_spine_never_skipped
    (enableActive isAudit tokBypassed : Bool) (layerIdx minWarmup : Nat) :
    activeSharedTokenExec enableActive isAudit true tokBypassed layerIdx minWarmup = true := by
  unfold activeSharedTokenExec; simp

theorem thm06_active_shared_audit_never_skipped
    (enableActive isSpine tokBypassed : Bool) (layerIdx minWarmup : Nat) :
    activeSharedTokenExec enableActive true isSpine tokBypassed layerIdx minWarmup = true := by
  unfold activeSharedTokenExec; simp

theorem thm07_active_shared_warmup_never_skipped
    (enableActive isAudit isSpine tokBypassed : Bool) (layerIdx minWarmup : Nat)
    (h : layerIdx < minWarmup) :
    activeSharedTokenExec enableActive isAudit isSpine tokBypassed layerIdx minWarmup = true := by
  unfold activeSharedTokenExec
  have h1 : ((!enableActive) || isAudit || isSpine || decide (layerIdx < minWarmup)) = true := by
    simp [h]
  simp [h1]

theorem thm08_active_shared_count_bounds
    (batchTok rawAct spineTok layerIdx minWarmup : Nat) (enableActive isAudit : Bool)
    (hsp : spineTok <= batchTok) :
    spineTok <= activeSharedEffCount batchTok rawAct spineTok enableActive isAudit layerIdx minWarmup ∧
    activeSharedEffCount batchTok rawAct spineTok enableActive isAudit layerIdx minWarmup <= batchTok := by
  unfold activeSharedEffCount
  dsimp only
  repeat (first | split | omega)

theorem thm09_spine_pure_exact_conservation (totalTok spineTok : Nat) :
    (spinePureSplit totalTok spineTok).1 + (spinePureSplit totalTok spineTok).2 = totalTok := by
  unfold spinePureSplit
  dsimp only
  split <;> omega

theorem thm10_spine_pure_covers_all_spine_tokens (totalTok spineTok cap : Nat)
    (hsp : spineTok <= totalTok) (hcap : cap >= 1) :
    spineTok <= ceilGroups (spinePureSplit totalTok spineTok).1 cap * cap := by
  unfold spinePureSplit ceilGroups
  have h1 : (if spineTok <= totalTok then spineTok else totalTok) = spineTok := by simp [hsp]
  rw [h1]
  by_cases hz : spineTok = 0
  · subst hz; simp
  · have hne : (spineTok = 0 || cap = 0) = false := by
      simp [hz]; omega
    simp [hne]
    have hdiv := Nat.div_add_mod (spineTok + cap - 1) cap
    have hmod := Nat.mod_lt (spineTok + cap - 1) (by omega : 0 < cap)
    have hmul : cap * ((spineTok + cap - 1) / cap) = (spineTok + cap - 1) / cap * cap := Nat.mul_comm _ _
    omega

/- ===================== REQ-EMMU-81 THEOREMS ===================== -/

theorem thm11_desktop_smoothness_pressure_blocks_accel
    (osPressure liveAvailMib minLiveAvailMib : Nat) (hp : osPressure > 0) :
    admitAccelWave osPressure liveAvailMib minLiveAvailMib = false := by
  unfold admitAccelWave
  have hne : osPressure ≠ 0 := by omega
  simp [hne]

theorem thm12_desktop_smoothness_low_ram_blocks_accel
    (osPressure liveAvailMib minLiveAvailMib : Nat) (hl : liveAvailMib < minLiveAvailMib) :
    admitAccelWave osPressure liveAvailMib minLiveAvailMib = false := by
  unfold admitAccelWave
  have hlt : ¬(liveAvailMib >= minLiveAvailMib) := by omega
  simp [hlt]

theorem thm13_ctx_gov_audit_exact_full_retention
    (zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps : Nat) :
    ctxGovRetentionBps zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps true = bpsScale := by
  unfold ctxGovRetentionBps; simp

theorem thm14_ctx_gov_zero_penalty_window_full_retention
    (zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps : Nat) (isAudit : Bool)
    (hz : ctxTok <= zeroPenCtx) :
    ctxGovRetentionBps zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps isAudit = bpsScale := by
  unfold ctxGovRetentionBps
  cases isAudit
  · simp [hz]
  · simp

theorem thm15_ctx_gov_retention_bounds
    (zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps : Nat) (isAudit : Bool)
    (hmin : minRetBps <= bpsScale) :
    minRetBps <= ctxGovRetentionBps zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps isAudit ∧
    ctxGovRetentionBps zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps isAudit <= bpsScale := by
  unfold ctxGovRetentionBps bpsScale at *
  dsimp only
  repeat (first | split | omega)

theorem thm16_ctx_gov_full_surprisal_lifts_to_full_retention
    (zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps : Nat) (isAudit : Bool)
    (hspan : zeroPenCtx < hardCeilCtx) (hsf : surpFullBps > 0)
    (hsurp : surpBps >= surpFullBps) (hmin : minRetBps <= bpsScale) :
    ctxGovRetentionBps zeroPenCtx hardCeilCtx minRetBps surpFullBps ctxTok surpBps isAudit = bpsScale := by
  unfold ctxGovRetentionBps
  cases isAudit
  · dsimp only
    by_cases hc : ctxTok <= zeroPenCtx
    · simp [hc]
    · have hcond : (decide (ctxTok ≤ zeroPenCtx) || decide (hardCeilCtx ≤ zeroPenCtx) || decide (surpFullBps = 0)) = false := by
        simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not]
        omega
      simp only [Bool.false_eq_true, ↓reduceIte, hcond, hmin, hsurp]
      rw [Nat.mul_div_cancel _ (by omega : 0 < surpFullBps)]
      have hsub : ∀ x : Nat, (bpsScale - x) + (bpsScale - (bpsScale - x)) = bpsScale := by
        intro x; omega
      rw [hsub]
      repeat (first | split | omega)
  · simp

theorem thm17_coupled_mass_bounds
    (minMassBps retBps : Nat) (isAudit : Bool)
    (hmin : minRouterMassBps <= minMassBps) (hmax : minMassBps <= bpsScale) :
    minMassBps <= coupledMassBps minMassBps retBps isAudit ∧
    coupledMassBps minMassBps retBps isAudit <= bpsScale := by
  unfold coupledMassBps bpsScale minRouterMassBps at *
  dsimp only
  repeat (first | split | omega)

end EmmuActiveSharedCtxGovernorSafety
