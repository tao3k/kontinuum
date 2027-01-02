/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors -/
/- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later -/
/-
  Gate 1 Formal Verification (Lean 4, zero-import standalone proof):
    Context-Governed Active-Shared & Spine-Pure Mega-Wave Engine
    x Live Native UMA Pressure Sensor x Governed Online EMA Dispatch
    (`csrc/include/kont_emmu_ctx_governed_wave_bridge.h`).

  12 machine-checked theorems (`-DwarningAsError=true`, `0 sorry`).
-/

namespace EmmuCtxGovernedWaveSafety

def maxTenantDomain : Nat := 4294967295
def bpsScale : Nat := 10000
def minRouterMassBps : Nat := 5000

def validTenantDomain (t : Nat) : Bool :=
  decide (1 ≤ t ∧ t ≤ maxTenantDomain)

def clampNat (x lo hi : Nat) : Nat :=
  if x < lo then lo else if x > hi then hi else x

def composeEffectiveKmin (topK reqKmin effRouterMassBps : Nat) (auditExact : Bool) : Nat :=
  if topK = 0 then 0
  else if auditExact || effRouterMassBps ≥ bpsScale then topK
  else
    let baseK := clampNat reqKmin 1 topK
    if effRouterMassBps ≤ minRouterMassBps then baseK
    else
      let spanK := topK - baseK
      let above := effRouterMassBps - minRouterMassBps
      let liftK := (spanK * above) / 5000
      clampNat (baseK + liftK) baseK topK

def admitAccelWave (liveAvailMib minAvailMib osPressureLevel : Nat) : Bool :=
  decide (osPressureLevel = 0 ∧ liveAvailMib ≥ minAvailMib)

structure GovernedPlan where
  admitAccel : Bool
  retentionBps : Nat
  useActiveShared : Bool
  useSpinePure : Bool
  effRouterMassBps : Nat
  effKmin : Nat
  effDnMassBps : Nat
  useBlkSparseDn : Bool
  deriving DecidableEq, Repr

def evalGovernedPlan
    (topK reqKmin liveAvailMib minAvailMib osPressureLevel : Nat)
    (govRetentionBps govRouterMassBps govDnMassBps reqDnMassBps : Nat)
    (waveSurprisalBps surprisalFullBps : Nat)
    (compactAct reqActiveShared reqSpinePure auditExact : Bool) : GovernedPlan :=
  let admit := admitAccelWave liveAvailMib minAvailMib osPressureLevel
  if !admit then
    { admitAccel := false
      retentionBps := if auditExact then bpsScale else govRetentionBps
      useActiveShared := false
      useSpinePure := false
      effRouterMassBps := bpsScale
      effKmin := topK
      effDnMassBps := bpsScale
      useBlkSparseDn := false }
  else if auditExact then
    { admitAccel := true
      retentionBps := bpsScale
      useActiveShared := false
      useSpinePure := compactAct && reqSpinePure
      effRouterMassBps := bpsScale
      effKmin := topK
      effDnMassBps := bpsScale
      useBlkSparseDn := false }
  else
    let effRmass := clampNat govRouterMassBps minRouterMassBps bpsScale
    let effK := composeEffectiveKmin topK reqKmin effRmass false
    let effDn :=
      if waveSurprisalBps ≥ surprisalFullBps then bpsScale
      else if reqDnMassBps ≥ minRouterMassBps && reqDnMassBps < bpsScale then
        Nat.min reqDnMassBps (clampNat govDnMassBps minRouterMassBps bpsScale)
      else clampNat govDnMassBps minRouterMassBps bpsScale
    let useAsh := compactAct && reqActiveShared
    let useSpp := compactAct && reqSpinePure
    let useDn := compactAct && decide (effDn < bpsScale)
    { admitAccel := true
      retentionBps := govRetentionBps
      useActiveShared := useAsh
      useSpinePure := useSpp
      effRouterMassBps := effRmass
      effKmin := effK
      effDnMassBps := effDn
      useBlkSparseDn := useDn }

inductive DispatchMode where
  | inline
  | asyncOverlap
  deriving DecidableEq, Repr

structure GovernedDispatch where
  mode : DispatchMode
  chosenCostUs : Nat
  forcedInlineByPressure : Bool
  deriving DecidableEq, Repr

def selectGovernedDispatch (admitAccel : Bool) (inlineUs asyncUs : Nat) (auditExact : Bool) : GovernedDispatch :=
  if !admitAccel then
    { mode := DispatchMode.inline, chosenCostUs := inlineUs, forcedInlineByPressure := true }
  else if auditExact || !(asyncUs < inlineUs) then
    { mode := DispatchMode.inline, chosenCostUs := inlineUs, forcedInlineByPressure := false }
  else
    { mode := DispatchMode.asyncOverlap, chosenCostUs := asyncUs, forcedInlineByPressure := false }

-- Theorem 1: Tenant domain zero is fail-closed rejected
theorem tenant_seal_zero_rejected :
    validTenantDomain 0 = false := by
  decide

-- Theorem 2: Tenant domain exceeding 2^32 - 1 is fail-closed rejected
theorem tenant_seal_overflow_rejected (t : Nat) (h : t > maxTenantDomain) :
    validTenantDomain t = false := by
  unfold validTenantDomain
  simp only [decide_eq_false_iff_not, not_and]
  intro _
  omega

-- Theorem 3: Exact bidirectional characterization of valid tenant seal
theorem tenant_seal_exact_range (t : Nat) :
    validTenantDomain t = true ↔ (1 ≤ t ∧ t ≤ maxTenantDomain) := by
  unfold validTenantDomain
  simp

-- Theorem 4: Audit-Exact always locks effective k_min to full top_k
theorem kmin_audit_exact_full_topk (topK reqKmin rmass : Nat) :
    composeEffectiveKmin topK reqKmin rmass true = topK := by
  unfold composeEffectiveKmin
  by_cases h0 : topK = 0
  · simp [h0]
  · simp [h0]

-- Theorem 5: Full router probability mass (10000 bps) always locks k_min = top_k
theorem kmin_full_mass_full_topk (topK reqKmin rmass : Nat) (hm : rmass ≥ bpsScale) (audit : Bool) :
    composeEffectiveKmin topK reqKmin rmass audit = topK := by
  unfold composeEffectiveKmin
  by_cases h0 : topK = 0
  · simp [h0]
  · simp [h0, hm]

private theorem clampNat_bounds (x lo hi : Nat) (h : lo ≤ hi) :
    lo ≤ clampNat x lo hi ∧ clampNat x lo hi ≤ hi := by
  unfold clampNat
  split
  · omega
  · split <;> omega

private theorem clampNat_mono (x1 x2 lo hi : Nat) (h : x1 ≤ x2) (hlo : lo ≤ hi) :
    clampNat x1 lo hi ≤ clampNat x2 lo hi := by
  unfold clampNat
  by_cases h1 : x1 < lo <;> by_cases h2 : x1 > hi <;> by_cases h3 : x2 < lo <;> by_cases h4 : x2 > hi <;> simp [h1, h2, h3, h4] <;> omega

-- Theorem 6: Effective k_min is always bounded in [1 .. top_k] for top_k > 0
theorem kmin_bounds_preserved (topK reqKmin rmass : Nat) (audit : Bool) (ht : topK > 0) :
    1 ≤ composeEffectiveKmin topK reqKmin rmass audit ∧
    composeEffectiveKmin topK reqKmin rmass audit ≤ topK := by
  unfold composeEffectiveKmin
  have hne : topK ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  split
  · omega
  · have hb := clampNat_bounds reqKmin 1 topK (by omega)
    split
    · exact hb
    · have hc := clampNat_bounds
        (clampNat reqKmin 1 topK + (topK - clampNat reqKmin 1 topK) * (rmass - minRouterMassBps) / 5000)
        (clampNat reqKmin 1 topK) topK hb.2
      omega

-- Theorem 7: Effective k_min is monotonically non-decreasing in router probability mass
theorem kmin_monotone_in_router_mass (topK reqKmin r1 r2 : Nat) (h : r1 ≤ r2) :
    composeEffectiveKmin topK reqKmin r1 false ≤ composeEffectiveKmin topK reqKmin r2 false := by
  unfold composeEffectiveKmin
  by_cases h0 : topK = 0
  · simp [h0]
  · simp only [h0, ↓reduceIte, Bool.false_or]
    have hb := clampNat_bounds reqKmin 1 topK (by omega)
    by_cases h2ge : bpsScale ≤ r2
    · simp only [decide_eq_true_eq, h2ge, ↓reduceIte]
      by_cases h1ge : bpsScale ≤ r1
      · simp [h1ge]
      · simp only [h1ge, ↓reduceIte]
        split
        · exact hb.2
        · exact (clampNat_bounds _ _ topK hb.2).2
    · have h1not : ¬ (bpsScale ≤ r1) := by omega
      simp only [decide_eq_true_eq, h2ge, h1not, ↓reduceIte]
      by_cases h1le : r1 ≤ minRouterMassBps
      · simp only [h1le, ↓reduceIte]
        by_cases h2le : r2 ≤ minRouterMassBps
        · simp [h2le]
        · simp only [h2le, ↓reduceIte]
          exact (clampNat_bounds _ _ topK hb.2).1
      · have h2not : ¬ (r2 ≤ minRouterMassBps) := by omega
        simp only [h1le, h2not, ↓reduceIte]
        have hmul :
            (topK - clampNat reqKmin 1 topK) * (r1 - minRouterMassBps) ≤
            (topK - clampNat reqKmin 1 topK) * (r2 - minRouterMassBps) :=
          Nat.mul_le_mul_left (topK - clampNat reqKmin 1 topK) (by omega)
        have hdiv :
            (topK - clampNat reqKmin 1 topK) * (r1 - minRouterMassBps) / 5000 ≤
            (topK - clampNat reqKmin 1 topK) * (r2 - minRouterMassBps) / 5000 :=
          Nat.div_le_div_right hmul
        exact clampNat_mono _ _ (clampNat reqKmin 1 topK) topK (by omega) hb.2

-- Theorem 8: Desktop Smoothness #1 — OS memory pressure or low headroom always blocks accelerator admission
theorem desktop_smoothness_pressure_blocks_accel
    (liveAvail minAvail osPressure : Nat)
    (h : osPressure > 0 ∨ liveAvail < minAvail) :
    admitAccelWave liveAvail minAvail osPressure = false := by
  unfold admitAccelWave
  simp only [decide_eq_false_iff_not, not_and]
  omega

-- Theorem 9: Pressure fallback clamps all speculative levers off and locks lossless full-K
theorem pressure_fallback_clamps_all_speculative_levers
    (topK reqKmin liveAvail minAvail osPressure : Nat)
    (gRet gRm gDm rDm surp sFull : Nat)
    (cAct rAsh rSpp audit : Bool)
    (hp : osPressure > 0 ∨ liveAvail < minAvail) :
    let p := evalGovernedPlan topK reqKmin liveAvail minAvail osPressure gRet gRm gDm rDm surp sFull cAct rAsh rSpp audit
    p.admitAccel = false ∧
    p.useActiveShared = false ∧
    p.useSpinePure = false ∧
    p.effRouterMassBps = bpsScale ∧
    p.effKmin = topK ∧
    p.effDnMassBps = bpsScale ∧
    p.useBlkSparseDn = false := by
  have hadm : admitAccelWave liveAvail minAvail osPressure = false :=
    desktop_smoothness_pressure_blocks_accel liveAvail minAvail osPressure hp
  simp [evalGovernedPlan, hadm]

-- Theorem 10: Audit-Exact total closure locks retention=10000, active-shared=false, full K, full DN mass
theorem audit_exact_total_closure
    (topK reqKmin liveAvail minAvail osPressure : Nat)
    (gRet gRm gDm rDm surp sFull : Nat)
    (cAct rAsh rSpp : Bool) :
    let p := evalGovernedPlan topK reqKmin liveAvail minAvail osPressure gRet gRm gDm rDm surp sFull cAct rAsh rSpp true
    p.retentionBps = bpsScale ∧
    p.useActiveShared = false ∧
    p.effRouterMassBps = bpsScale ∧
    p.effKmin = topK ∧
    p.effDnMassBps = bpsScale ∧
    p.useBlkSparseDn = false := by
  unfold evalGovernedPlan
  cases admitAccelWave liveAvail minAvail osPressure <;> simp

-- Theorem 11: Compact-Act hardware prerequisite gates Active-Shared, Spine-Pure, and Block-Sparse DN
theorem compact_act_prerequisite_gates_levers
    (topK reqKmin liveAvail minAvail osPressure : Nat)
    (gRet gRm gDm rDm surp sFull : Nat)
    (rAsh rSpp audit : Bool) :
    let p := evalGovernedPlan topK reqKmin liveAvail minAvail osPressure gRet gRm gDm rDm surp sFull false rAsh rSpp audit
    p.useActiveShared = false ∧
    p.useSpinePure = false ∧
    p.useBlkSparseDn = false := by
  unfold evalGovernedPlan
  cases admitAccelWave liveAvail minAvail osPressure <;> cases audit <;> simp

-- Theorem 12: Pressure forces synchronous inline head dispatch with zero extra async scratch buffers
theorem pressure_forces_inline_head_dispatch
    (inlineUs asyncUs : Nat) (audit : Bool) :
    let d := selectGovernedDispatch false inlineUs asyncUs audit
    d.mode = DispatchMode.inline ∧
    d.chosenCostUs = inlineUs ∧
    d.forcedInlineByPressure = true := by
  simp [selectGovernedDispatch]

end EmmuCtxGovernedWaveSafety
