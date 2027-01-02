/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Architecture Constitution — Part II (First-Principles Dimensionless Laws):
Machine-Agnostic, Model-Agnostic & Dynamic-Budget-Parameterized Roofline Physics,
Control-Plane Conservation, Tile-Occupancy Saturation, and Causal Artifact-Closure
Laws (`AR-7..AR-10` + `RED-NEG-AR-9..16`).

ZERO hardcoded chip bandwidths, ZERO hardcoded model byte sizes, and ZERO static
magic-number thresholds: all observables are **architectural structural invariants**
parameterized by dynamic runtime budgets governed purely by conservation inequalities:

  - `AR-7` (Universal Multi-Token `BPAT` Net-Gain & KV-Dominance Physics):
      For ANY hardware bandwidth `bw > 0`, ANY active model weight read `wAct > 0`,
      ANY total draft read `wDraftTot`, ANY active KV read `wKv`, ANY expected
      accepted tokens per verify cycle `accQ10` (scaled by `1024`), and ANY dynamic
      policy budget `(maxDraftPct, maxKvPct, minAccPct)` satisfying the pure net-gain
      conservation inequality `100 + maxDraftPct + maxKvPct < minAccPct`:
      1. `AR-7a` (Universal Bandwidth-Inversion Law):
         Whenever `accQ10 * wAct <= 1024 * (wAct + wDraftTot + wKv)`,
         multi-token decode NEVER exceeds `B = 1` weight-only roofline on ANY machine
         and ANY model (`effectiveMultiTokenTps <= b1WeightRoofline`).
      2. `AR-7b` (Universal KV-Dominance Halving Law):
         Whenever `wKv >= wAct` (dimensionless KV-to-weight ratio `>= 1`),
         `B = 1` decode throughput is UNIVERSALLY at most half of weight-only roofline
         (`2 * effectiveMultiTokenTps <= b1WeightRoofline`).
      3. `AR-7c` (Dynamic-Budget Net-Gain Soundness):
         For ANY dynamic budget `(maxDraftPct, maxKvPct, minAccPct)` obeying
         `100 + maxDraftPct + maxKvPct < minAccPct`, any observation within that budget
         strictly beats the `B = 1` weight-only roofline (`accPct * wAct > 100 * totalRead`).

  - `AR-8` (Universal Memory-Deficit Single-Authority Conservation Law):
      Parameterized purely by `(requiredMem, availableMem, maxSyncBindBudget)`:
      - Zero memory deficit (`requiredMem <= availableMem`):
        `activeResidencyAuthorities = 0`, `reconcileHooks = 0`, `pageSyscalls = 0`,
        `transientStagingCopies = 0`, `syncBindsPerLayer = 0`.
      - Non-zero memory deficit (`requiredMem > availableMem`):
        `activeResidencyAuthorities = 1` (strictly single-authority; never `>= 2`
        competing mutators) and `syncBindsPerLayer <= maxSyncBindBudget`.

  - `AR-9` (Universal Matrix-Unit Tile-Occupancy Saturation Law):
      For ANY hardware matrix tile width `T > 0`, ANY expert count `E > 0`,
      ANY top-`K` routing, and ANY prefill chunk `B`:
      - Dimensionless per-expert tile occupancy `m_e = (B * K) / E` reaches full
        hardware matrix-unit saturation (`m_e >= T`) whenever `B * K >= E * T`,
        combined with `residentCap >= E`, `cpuLayerSyncs = 0`, and `microWaves = 0`.

  - `AR-10` (Universal Causal Artifact Dependency Closure & Fail-Closed Contract Law):
      For ANY compiled artifact cache with dependency cardinality `totalDeps > 0`
      and tracked stamp cardinality `trackedDeps`:
      - Soundness requires `trackedDeps = totalDeps` (`uncoveredDeps = 0`),
        `srcDigestMatch = true`, `binDigestMatch = true`, and `missingRequiredSymbols = 0`.
      - Under `strictFastPath = true`, missing ANY required fast-path handle across
        any execution plane (`MoE`, `Attention`, `SSM/GDN`, `LMHead`) MUST reject
        fail-closed (`rejectedFailClosed`), NEVER silently fall back (`silentSlowFallback`).
-/

namespace Kontinuum.InferenceContextSystem.BeyondBandwidthRooflineAndEngineeringLaws

/-- `AR-7`: Universal hardware- and model-agnostic multi-token throughput model. -/
def effectiveMultiTokenTps (bw accQ10 wAct wDraftTot wKv : Nat) : Nat :=
  let totalRead := wAct + wDraftTot + wKv
  if totalRead = 0 then 0
  else (accQ10 * bw) / (totalRead * 1024)

/-- `B = 1` weight-only roofline (`accQ10 = 1024`, `wDraftTot = 0`, `wKv = 0`). -/
def b1WeightRoofline (bw wAct : Nat) : Nat :=
  if wAct = 0 then 0 else bw / wAct

/-- Dynamic runtime decode-overhead policy budget (expressed in dimensionless percentages
    relative to `100% = wAct` and `100% = 1.0 accepted token/pass`). -/
structure DynamicDecodeBudget where
  maxDraftPct : Nat
  maxKvPct    : Nat
  minAccPct   : Nat
  deriving DecidableEq, Repr

/-- Pure conservation condition on ANY dynamic decode budget:
    minimum expected acceptance gain must strictly exceed `100% + draft% + kv%`. -/
def decodeBudgetSound (b : DynamicDecodeBudget) : Bool :=
  100 + b.maxDraftPct + b.maxKvPct < b.minAccPct

/-- Dimensionless observation check against a dynamic policy budget (zero static magic numbers). -/
def beyondBandwidthDecodeAdmissible
    (b : DynamicDecodeBudget) (wAct wDraftTot wKv accPct : Nat) : Bool :=
  decodeBudgetSound b &&
  wAct > 0 &&
  wDraftTot * 100 <= wAct * b.maxDraftPct &&
  wKv * 100 <= wAct * b.maxKvPct &&
  accPct >= b.minAccPct

/-- Theorem `AR-7.1` (Universal Bandwidth-Inversion Law):
    For ANY hardware bandwidth `bw`, ANY active weight `wAct > 0`, ANY draft traffic
    `wDraftTot`, ANY KV traffic `wKv`, and ANY acceptance `accQ10`, whenever
    `accQ10 * wAct <= 1024 * (wAct + wDraftTot + wKv)`,
    multi-token decode NEVER exceeds the `B = 1` weight-only roofline! -/
theorem ar7_universal_bandwidth_inversion
    (bw accQ10 wAct wDraftTot wKv : Nat)
    (hActPos : 0 < wAct)
    (hInv : accQ10 * wAct <= 1024 * (wAct + wDraftTot + wKv)) :
    effectiveMultiTokenTps bw accQ10 wAct wDraftTot wKv <= b1WeightRoofline bw wAct := by
  let tot := wAct + wDraftTot + wKv
  have hTotPos : 0 < tot := by omega
  have hTotNe : tot ≠ 0 := Nat.ne_of_gt hTotPos
  have hActNe : wAct ≠ 0 := Nat.ne_of_gt hActPos
  unfold effectiveMultiTokenTps b1WeightRoofline
  change (if tot = 0 then 0 else (accQ10 * bw) / (tot * 1024)) <=
         (if wAct = 0 then 0 else bw / wAct)
  simp only [hTotNe, hActNe, ↓reduceIte]
  rw [Nat.div_le_iff_le_mul_add_pred (by omega : 0 < tot * 1024)]
  have h1 : accQ10 * bw * wAct <= 1024 * tot * bw := by
    calc accQ10 * bw * wAct
        = (accQ10 * wAct) * bw := by
            rw [Nat.mul_assoc, Nat.mul_comm bw wAct, ← Nat.mul_assoc]
      _ <= (1024 * tot) * bw := Nat.mul_le_mul_right bw hInv
  have hDivMod : bw = wAct * (bw / wAct) + bw % wAct := (Nat.div_add_mod bw wAct).symm
  have hRemLt : bw % wAct < wAct := Nat.mod_lt bw hActPos
  have hUpper : (1024 * tot) * bw < (bw / wAct) * (tot * 1024) * wAct + (tot * 1024) * wAct := by
    have hEq : (1024 * tot) * bw =
        (bw / wAct) * (tot * 1024) * wAct + (1024 * tot) * (bw % wAct) := by
      conv => lhs; rw [hDivMod]
      rw [Nat.mul_add]
      have hComm : (1024 * tot) * (wAct * (bw / wAct)) = (bw / wAct) * (tot * 1024) * wAct := by
        rw [Nat.mul_comm 1024 tot, Nat.mul_comm wAct (bw / wAct), ← Nat.mul_assoc,
            Nat.mul_comm (tot * 1024) (bw / wAct), Nat.mul_assoc]
      rw [hComm]
    rw [hEq]
    have hRemStrict : (1024 * tot) * (bw % wAct) < (tot * 1024) * wAct := by
      rw [Nat.mul_comm 1024 tot]
      exact Nat.mul_lt_mul_of_pos_left hRemLt (by omega : 0 < tot * 1024)
    omega
  have hStrict : accQ10 * bw * wAct < ((bw / wAct) * (tot * 1024) + (tot * 1024)) * wAct := by
    rw [Nat.add_mul]
    exact Nat.lt_of_le_of_lt h1 hUpper
  have hStrip : accQ10 * bw < (bw / wAct) * (tot * 1024) + (tot * 1024) :=
    Nat.lt_of_mul_lt_mul_right hStrict
  rw [Nat.mul_comm (tot * 1024) (bw / wAct)]
  omega

/-- Theorem `AR-7.2` (Universal KV-Dominance Halving Law):
    For ANY hardware bandwidth `bw` and ANY `wAct > 0`, whenever active KV read meets or
    exceeds active weight read (`wKv >= wAct`), `B = 1` decode throughput is UNIVERSALLY
    at most half of weight-only roofline (`2 * tps(wKv) <= tps(0)`). -/
theorem ar7_universal_kv_dominance_halves_throughput
    (bw wAct wKv : Nat)
    (hActPos : 0 < wAct)
    (hDom : wKv >= wAct) :
    2 * effectiveMultiTokenTps bw 1024 wAct 0 wKv <= b1WeightRoofline bw wAct := by
  let tot := wAct + 0 + wKv
  have hTotGe : 2 * wAct <= tot := by omega
  have hTotPos : 0 < tot := by omega
  have hTotNe : tot ≠ 0 := Nat.ne_of_gt hTotPos
  have hActNe : wAct ≠ 0 := Nat.ne_of_gt hActPos
  unfold effectiveMultiTokenTps b1WeightRoofline
  change 2 * (if tot = 0 then 0 else (1024 * bw) / (tot * 1024)) <=
         (if wAct = 0 then 0 else bw / wAct)
  simp only [hTotNe, hActNe, ↓reduceIte]
  have hCancel : (1024 * bw) / (tot * 1024) = bw / tot := by
    rw [Nat.mul_comm 1024 bw]
    exact Nat.mul_div_mul_right bw tot (by omega : 0 < 1024)
  rw [hCancel]
  have hMul : 2 * (bw / tot) * wAct <= bw := by
    calc 2 * (bw / tot) * wAct
        = (bw / tot) * (2 * wAct) := by
            rw [Nat.mul_assoc, Nat.mul_comm (bw / tot) wAct, ← Nat.mul_assoc, Nat.mul_comm (2 * wAct)]
      _ <= (bw / tot) * tot := Nat.mul_le_mul_left (bw / tot) hTotGe
      _ <= bw := by rw [Nat.mul_comm]; exact Nat.mul_div_le bw tot
  exact (Nat.le_div_iff_mul_le hActPos).2 hMul

/-- Theorem `AR-7.3` (Dynamic-Budget Universal Net-Gain Theorem):
    For ANY dynamic policy budget `b` and ANY observed `(wAct, wDraftTot, wKv, accPct)`
    satisfying `beyondBandwidthDecodeAdmissible`, effective accepted-token rate strictly
    exceeds the `B = 1` weight-only baseline (`100 * totalRead < accPct * wAct`, i.e.
    dimensionless `BPAT_multi < BPAT_b1` strictly!). -/
theorem ar7_dynamic_budget_strict_net_bpat_gain
    (b : DynamicDecodeBudget) (wAct wDraftTot wKv accPct : Nat)
    (hAdmit : beyondBandwidthDecodeAdmissible b wAct wDraftTot wKv accPct = true) :
    100 * (wAct + wDraftTot + wKv) < accPct * wAct := by
  unfold beyondBandwidthDecodeAdmissible decodeBudgetSound at hAdmit
  simp at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨hBud, hActPos⟩, hDr⟩, hKv⟩, hAcc⟩
  have hSum : 100 * (wAct + wDraftTot + wKv) <= wAct * (100 + b.maxDraftPct + b.maxKvPct) := by
    have hDist1 : 100 * (wAct + wDraftTot + wKv) = wAct * 100 + wDraftTot * 100 + wKv * 100 := by
      rw [Nat.mul_add, Nat.mul_add, Nat.mul_comm 100 wAct, Nat.mul_comm 100 wDraftTot,
          Nat.mul_comm 100 wKv]
    have hDist2 : wAct * (100 + b.maxDraftPct + b.maxKvPct) =
        wAct * 100 + wAct * b.maxDraftPct + wAct * b.maxKvPct := by
      rw [Nat.mul_add, Nat.mul_add]
    rw [hDist1, hDist2]
    omega
  have hStrict : wAct * (100 + b.maxDraftPct + b.maxKvPct) < wAct * b.minAccPct :=
    Nat.mul_lt_mul_of_pos_left hBud hActPos
  have hGe : wAct * b.minAccPct <= accPct * wAct := by
    rw [Nat.mul_comm accPct wAct]
    exact Nat.mul_le_mul_left wAct hAcc
  exact Nat.lt_of_le_of_lt hSum (Nat.lt_of_lt_of_le hStrict hGe)

/-- `AR-8`: Universal Memory-Deficit Single-Authority Control-Plane Conservation. -/
structure ControlPlaneState where
  requiredMem                : Nat
  availableMem               : Nat
  activeResidencyAuthorities : Nat
  reconcileHooksPerTurn      : Nat
  pageSyscallsPerTurn        : Nat
  transientStagingCopies     : Nat
  syncBindsPerLayer          : Nat
  maxSyncBindBudget          : Nat
  deriving DecidableEq, Repr

def hasMemoryDeficit (st : ControlPlaneState) : Bool :=
  decide (st.requiredMem > st.availableMem)

def singleAuthorityControlPlaneValid (st : ControlPlaneState) : Bool :=
  if hasMemoryDeficit st then
    st.activeResidencyAuthorities == 1 &&
    st.syncBindsPerLayer <= st.maxSyncBindBudget
  else
    st.activeResidencyAuthorities == 0 &&
    st.reconcileHooksPerTurn == 0 &&
    st.pageSyscallsPerTurn == 0 &&
    st.transientStagingCopies == 0 &&
    st.syncBindsPerLayer == 0

/-- Theorem `AR-8.1`: Under `singleAuthorityControlPlaneValid`, no address space EVER has
    `>= 2` concurrent residency authorities, and zero-deficit configurations pay zero
    control-plane overhead. -/
theorem ar8_single_authority_zero_stacking
    (st : ControlPlaneState)
    (hValid : singleAuthorityControlPlaneValid st = true) :
    st.activeResidencyAuthorities <= 1 ∧
    (st.requiredMem <= st.availableMem →
      st.activeResidencyAuthorities = 0 ∧
      st.reconcileHooksPerTurn = 0 ∧
      st.pageSyscallsPerTurn = 0 ∧
      st.transientStagingCopies = 0) := by
  unfold singleAuthorityControlPlaneValid hasMemoryDeficit at hValid
  by_cases hDef : st.requiredMem > st.availableMem
  · simp [hDef] at hValid
    exact ⟨by omega, by intro hLe; omega⟩
  · simp [hDef] at hValid
    rcases hValid with ⟨⟨⟨⟨hA, hR⟩, hM⟩, hS⟩, _⟩
    exact ⟨by omega, fun _ => ⟨hA, hR, hM, hS⟩⟩

/-- `AR-9`: Universal Matrix-Unit Tile-Occupancy Saturation Law. -/
structure PrefillTileConfig where
  chunkBatchB    : Nat
  topK           : Nat
  totalExpertsE  : Nat
  residentCap    : Nat
  tileWidthT     : Nat
  cpuLayerSyncs  : Nat
  microWaves     : Nat
  usesMatrixUnit : Bool
  deriving DecidableEq, Repr

def expectedTokensPerExpert (cfg : PrefillTileConfig) : Nat :=
  if cfg.totalExpertsE = 0 then 0 else (cfg.chunkBatchB * cfg.topK) / cfg.totalExpertsE

def prefillTileSaturatedAdmissible (cfg : PrefillTileConfig) : Bool :=
  cfg.usesMatrixUnit &&
  cfg.totalExpertsE > 0 &&
  cfg.tileWidthT > 0 &&
  cfg.chunkBatchB * cfg.topK >= cfg.totalExpertsE * cfg.tileWidthT &&
  cfg.residentCap >= cfg.totalExpertsE &&
  cfg.cpuLayerSyncs == 0 &&
  cfg.microWaves == 0

/-- Theorem `AR-9.1`: Any admissible compute-bound prefill configuration achieves full
    matrix-unit tile occupancy (`expectedTokensPerExpert >= tileWidthT`) with zero CPU
    syncs and zero cold micro-waves across ANY hardware tile width `T` and ANY `E`. -/
theorem ar9_prefill_achieves_full_matrix_tile
    (cfg : PrefillTileConfig)
    (hAdmit : prefillTileSaturatedAdmissible cfg = true) :
    expectedTokensPerExpert cfg >= cfg.tileWidthT ∧
    cfg.cpuLayerSyncs = 0 ∧
    cfg.microWaves = 0 ∧
    cfg.residentCap >= cfg.totalExpertsE := by
  unfold prefillTileSaturatedAdmissible at hAdmit
  simp at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨_hMu, hEPos⟩, _hTPos⟩, hSat⟩, hCap⟩, hSync⟩, hMw⟩
  have hENe : cfg.totalExpertsE ≠ 0 := Nat.ne_of_gt hEPos
  unfold expectedTokensPerExpert
  simp only [hENe, ↓reduceIte]
  have hGeTile : cfg.tileWidthT <= (cfg.chunkBatchB * cfg.topK) / cfg.totalExpertsE := by
    rw [Nat.le_div_iff_mul_le hEPos]
    rw [Nat.mul_comm]
    exact hSat
  exact ⟨hGeTile, hSync, hMw, hCap⟩

/-- `AR-10`: Universal Causal Artifact Dependency Closure & 4-Plane Fail-Closed Contract. -/
structure ArtifactCacheState where
  totalDeps              : Nat
  trackedDeps            : Nat
  srcDigestMatch         : Bool
  binDigestMatch         : Bool
  missingRequiredSymbols : Nat
  deriving DecidableEq, Repr

def artifactCacheAdmissible (c : ArtifactCacheState) : Bool :=
  c.totalDeps > 0 &&
  c.trackedDeps == c.totalDeps &&
  c.srcDigestMatch &&
  c.binDigestMatch &&
  c.missingRequiredSymbols == 0

structure FourPlanePsoHandles where
  moePsoReady    : Bool
  attnPsoReady   : Bool
  ssmGdnPsoReady : Bool
  lmHeadPsoReady : Bool
  deriving DecidableEq, Repr

inductive FastPathOutcome where
  | executeFullFastPath
  | rejectedFailClosed
  | silentSlowFallback
  deriving DecidableEq, Repr

def evaluateFourPlaneFastPath (strictFastPath : Bool) (h : FourPlanePsoHandles) : FastPathOutcome :=
  if h.moePsoReady && h.attnPsoReady && h.ssmGdnPsoReady && h.lmHeadPsoReady then
    .executeFullFastPath
  else if strictFastPath then
    .rejectedFailClosed
  else
    .silentSlowFallback

/-- Theorem `AR-10.1`: Any admissible compiled artifact cache has zero uncovered
    dependencies, dual-stamp coherence, and zero missing required symbols. -/
theorem ar10_cache_total_dependency_closure
    (c : ArtifactCacheState)
    (hAdmit : artifactCacheAdmissible c = true) :
    c.trackedDeps = c.totalDeps ∧
    c.totalDeps - c.trackedDeps = 0 ∧
    c.srcDigestMatch = true ∧
    c.binDigestMatch = true ∧
    c.missingRequiredSymbols = 0 := by
  unfold artifactCacheAdmissible at hAdmit
  simp at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨_hPos, hCov⟩, hSrc⟩, hBin⟩, hMiss⟩
  exact ⟨hCov, by omega, hSrc, hBin, hMiss⟩

/-- Theorem `AR-10.2`: Under `strictFastPath = true`, missing ANY required fast-path handle
    on ANY execution plane strictly rejects fail-closed and NEVER permits silent fallback. -/
theorem ar10_universal_four_plane_fail_closed
    (h : FourPlanePsoHandles)
    (hMiss : h.moePsoReady = false ∨ h.attnPsoReady = false ∨
             h.ssmGdnPsoReady = false ∨ h.lmHeadPsoReady = false) :
    evaluateFourPlaneFastPath true h = .rejectedFailClosed ∧
    evaluateFourPlaneFastPath true h ≠ .silentSlowFallback := by
  have hExec : evaluateFourPlaneFastPath true h = .rejectedFailClosed := by
    unfold evaluateFourPlaneFastPath
    rcases hMiss with h1 | h1 | h1 | h1 <;> simp [h1]
  exact ⟨hExec, by rw [hExec]; decide⟩

/-! ## Universal Constructive Refutations (`RED-NEG-AR-9..16`) -/

/-- `[RED-NEG-AR-9]`: Universal refutation — ANY dynamic budget violating the net-gain
    conservation inequality (`100 + maxDraftPct + maxKvPct >= minAccPct`) is rejected! -/
theorem red_neg_ar9_unsound_dynamic_budget_rejected
    (b : DynamicDecodeBudget) (wAct wDraftTot wKv accPct : Nat)
    (hUnsound : 100 + b.maxDraftPct + b.maxKvPct >= b.minAccPct) :
    beyondBandwidthDecodeAdmissible b wAct wDraftTot wKv accPct = false := by
  unfold beyondBandwidthDecodeAdmissible decodeBudgetSound
  have hNotLt : ¬ (100 + b.maxDraftPct + b.maxKvPct < b.minAccPct) := by omega
  simp [hNotLt]

/-- `[RED-NEG-AR-10]`: Universal refutation — ANY observed draft or KV overhead exceeding
    the dynamic policy budget is rejected! -/
theorem red_neg_ar10_kv_exceeding_budget_rejected
    (b : DynamicDecodeBudget) (wAct wDraftTot wKv accPct : Nat)
    (hOver : wKv * 100 > wAct * b.maxKvPct) :
    beyondBandwidthDecodeAdmissible b wAct wDraftTot wKv accPct = false := by
  unfold beyondBandwidthDecodeAdmissible
  have hNotLe : ¬ (wKv * 100 <= wAct * b.maxKvPct) := by omega
  simp [hNotLe]

/-- `[RED-NEG-AR-11]`: Universal refutation — ANY active residency authority when
    `requiredMem <= availableMem` (zero deficit) is rejected. -/
theorem red_neg_ar11_zero_deficit_control_tax_rejected
    (st : ControlPlaneState)
    (hFits : st.requiredMem <= st.availableMem)
    (hAuth : st.activeResidencyAuthorities > 0) :
    singleAuthorityControlPlaneValid st = false := by
  unfold singleAuthorityControlPlaneValid hasMemoryDeficit
  have hNotGt : ¬ (st.requiredMem > st.availableMem) := by omega
  simp [hNotGt]
  intro hZero
  omega

/-- `[RED-NEG-AR-12]`: Universal refutation — ANY `>= 2` concurrent residency authorities
    on a memory-deficit pool is rejected. -/
theorem red_neg_ar12_multi_authority_stacking_rejected
    (st : ControlPlaneState)
    (hDef : st.requiredMem > st.availableMem)
    (hStack : st.activeResidencyAuthorities >= 2) :
    singleAuthorityControlPlaneValid st = false := by
  unfold singleAuthorityControlPlaneValid hasMemoryDeficit
  simp [hDef]
  intro hEq
  omega

/-- `[RED-NEG-AR-13]`: Universal refutation — ANY prefill chunk where `B * K < E * T`
    starves the matrix unit and is rejected. -/
theorem red_neg_ar13_tile_starved_prefill_rejected
    (cfg : PrefillTileConfig)
    (hStarve : cfg.chunkBatchB * cfg.topK < cfg.totalExpertsE * cfg.tileWidthT) :
    prefillTileSaturatedAdmissible cfg = false := by
  unfold prefillTileSaturatedAdmissible
  cases cfg.usesMatrixUnit <;> simp
  omega

/-- `[RED-NEG-AR-14]`: Universal refutation — ANY prefill config with `residentCap < E`
    (truncated residency causing cold micro-waves) is rejected. -/
theorem red_neg_ar14_truncated_residency_prefill_rejected
    (cfg : PrefillTileConfig)
    (hTrunc : cfg.residentCap < cfg.totalExpertsE) :
    prefillTileSaturatedAdmissible cfg = false := by
  unfold prefillTileSaturatedAdmissible
  cases cfg.usesMatrixUnit <;> simp
  intro _ _ _
  omega

/-- `[RED-NEG-AR-15]`: Universal refutation — ANY artifact cache with strictly fewer
    tracked dependencies than actual dependencies (`trackedDeps < totalDeps`) is rejected. -/
theorem red_neg_ar15_partial_dependency_closure_rejected
    (c : ArtifactCacheState)
    (hGap : c.trackedDeps < c.totalDeps) :
    artifactCacheAdmissible c = false := by
  unfold artifactCacheAdmissible
  simp only [Bool.and_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]
  left; left; left; right
  omega

/-- `[RED-NEG-AR-16]`: Universal refutation — ANY missing PSO handle under
    `strictFastPath = true` never silently falls back to slow path. -/
theorem red_neg_ar16_four_plane_silent_fallback_refuted :
    evaluateFourPlaneFastPath true
      { moePsoReady := true, attnPsoReady := true, ssmGdnPsoReady := false, lmHeadPsoReady := true }
      = .rejectedFailClosed ∧
    evaluateFourPlaneFastPath true
      { moePsoReady := false, attnPsoReady := true, ssmGdnPsoReady := true, lmHeadPsoReady := true }
      = .rejectedFailClosed ∧
    evaluateFourPlaneFastPath true
      { moePsoReady := true, attnPsoReady := true, ssmGdnPsoReady := true, lmHeadPsoReady := true }
      = .executeFullFastPath := by
  native_decide

end Kontinuum.InferenceContextSystem.BeyondBandwidthRooflineAndEngineeringLaws
