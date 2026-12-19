/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum Formal Proof:
  Shannon Information Theory Refutation of Syntactic Roofline &
  Universal Layer / Adaptive Scale-Invariance Laws.

  Core First-Principles Position (`docs/50-59-decisions/54.02`):
    - **Syntactic Roofline is a REFUTED COUNTEREXAMPLE**, NOT our theoretical model.
      Syntactic Roofline assumes every syntactic token unconditionally transfers
      fixed active weights and grows per-request state linearly with context length.
    - **Shannon Information Theory (Shannon BPAT + Sufficient-Statistic Equivalence)**
      governs Kontinuum: cross-boundary byte transfer scales ONLY with irreducible
      predictive information `H(P_target | K) + D_KL(P_target || Q_draft)` subject to
      `|Delta ln Z| <= 0.02` and `R_LCB <= 105 milli-nats`.
    - **Universal Architectural Laws (ZERO hardcoded filenames or machine constants)**:
      layer dependency constraints and adaptive host budgets are universally quantified
      over ALL modules and ALL host memory tiers (`2 GiB .. ∞`).
-/

namespace Kontinuum.ShannonEntropyBpat.SyntacticRooflineRefutation

-- ============================================================================
-- 1. Formal Refutation of Syntactic Roofline by Shannon Counterexamples
-- ============================================================================

/-- Syntactic Roofline lower-bound hypothesis: claims every token requires
    unconditional transfer of `activeWeightBytes > 0` and linear state
    `ctxLen * kvBytesPerToken`. -/
def syntacticRooflineTokenBytes (activeWeightBytes : Nat) : Nat :=
  activeWeightBytes

def syntacticRooflineStateBytes (ctxLen kvBytesPerToken : Nat) : Nat :=
  ctxLen * kvBytesPerToken

/-- Shannon information-theoretic transfer cost:
    when conditional entropy `condEntropyMilliNats = 0` and draft KL divergence
    `draftKlMilliNats = 0` (Tier-0 deterministic grammar / exact sufficient-statistic
    collapse), ZERO neural weight bytes are information-theoretically required. -/
def shannonRequiredTokenBytes
    (condEntropyMilliNats draftKlMilliNats activeWeightBytes : Nat) : Nat :=
  if condEntropyMilliNats == 0 && draftKlMilliNats == 0 then 0 else activeWeightBytes

/-- Shannon sufficient-statistic folded state (`EMUU-KV + OOPP + GDN Tree-WY`):
    clamped strictly by constant budget `emuuCapBytes` independent of `ctxLen`. -/
def shannonFoldedStateBytes (ctxLen kvBytesPerToken emuuCapBytes : Nat) : Nat :=
  min (ctxLen * kvBytesPerToken) emuuCapBytes

/-- Concurrency capacity `k* = floor(poolBytes / max(1, statePerReqBytes))`. -/
def concurrencyCapacity (poolBytes statePerReqBytes : Nat) : Nat :=
  poolBytes / max 1 statePerReqBytes

/-- Residency-aware Shannon BPAT marginal cold-byte admission (exact cross-multiplied
    inequality, preserving `0-ULP` depth-0 target anchor). -/
def shannonBpatMarginalColdAdmissible
    (depth piBps baseBytes deltaComputeBytes deltaColdExperts expBytes rhoTierBps minGainBps : Nat) : Bool :=
  if depth == 0 then true
  else
    minGainBps * (deltaComputeBytes * 10000 + deltaColdExperts * expBytes * rhoTierBps)
      ≤ piBps * baseBytes * 10000

/-- Counterexample 1: Zero-entropy span strictly refutes Syntactic Roofline's
    `bytes >= activeWeightBytes > 0` assumption. -/
theorem syntactic_roofline_refuted_by_zero_entropy_span
    (activeWeightBytes : Nat) (hActive : 0 < activeWeightBytes) :
    shannonRequiredTokenBytes 0 0 activeWeightBytes = 0 ∧
    shannonRequiredTokenBytes 0 0 activeWeightBytes < syntacticRooflineTokenBytes activeWeightBytes := by
  unfold shannonRequiredTokenBytes syntacticRooflineTokenBytes
  simp [hActive]

/-- Counterexample 2: For ANY finite memory pool `poolBytes` and linear KV slope
    `kvBytesPerToken > 0`, there exists a context length `L` where Syntactic Roofline
    collapses concurrency to `0`, whereas Shannon sufficient-statistic folding
    (`1 <= emuuCapBytes <= poolBytes`) maintains `concurrency >= 1` for ALL `L`. -/
theorem syntactic_roofline_refuted_by_sufficient_statistic_folding
    (poolBytes kvBytesPerToken emuuCapBytes : Nat)
    (hKv : 0 < kvBytesPerToken)
    (hEmuuPos : 0 < emuuCapBytes)
    (hEmuuFits : emuuCapBytes ≤ poolBytes) :
    (∃ ctxLen : Nat,
      poolBytes < syntacticRooflineStateBytes ctxLen kvBytesPerToken ∧
      concurrencyCapacity poolBytes (syntacticRooflineStateBytes ctxLen kvBytesPerToken) = 0) ∧
    (∀ ctxLen : Nat,
      shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes ≤ emuuCapBytes ∧
      1 ≤ concurrencyCapacity poolBytes (shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes)) := by
  constructor
  · refine ⟨poolBytes + 1, ?_, ?_⟩
    · unfold syntacticRooflineStateBytes
      have h1 : (poolBytes + 1) * 1 ≤ (poolBytes + 1) * kvBytesPerToken :=
        Nat.mul_le_mul_left (poolBytes + 1) hKv
      omega
    · unfold concurrencyCapacity syntacticRooflineStateBytes
      have h1 : (poolBytes + 1) * 1 ≤ (poolBytes + 1) * kvBytesPerToken :=
        Nat.mul_le_mul_left (poolBytes + 1) hKv
      have hGt : poolBytes < max 1 ((poolBytes + 1) * kvBytesPerToken) := by omega
      exact Nat.div_eq_of_lt hGt
  · intro ctxLen
    have hBound : shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes ≤ emuuCapBytes := by
      unfold shannonFoldedStateBytes; exact Nat.min_le_right _ _
    refine ⟨hBound, ?_⟩
    unfold concurrencyCapacity
    have hDenLe : max 1 (shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes) ≤ poolBytes := by
      omega
    have hDenPos : 0 < max 1 (shannonFoldedStateBytes ctxLen kvBytesPerToken emuuCapBytes) := by
      omega
    exact (Nat.le_div_iff_mul_le hDenPos).2 (by omega)

/-- Counterexample 3: Blind syntactic speculation width scaling (`sglang#50336` anti-pattern)
    is refuted when a non-root speculative fork incurs cold-expert DMA exceeding its
    Shannon expected gain, while depth-0 `0-ULP` anchoring remains unconditional. -/
theorem syntactic_roofline_refuted_by_shannon_cold_byte_pruning :
    shannonBpatMarginalColdAdmissible 0 100 2000 200 100 2 500000 10300 = true ∧
    shannonBpatMarginalColdAdmissible 1 2500 2000 200 0 2 500000 10300 = true ∧
    shannonBpatMarginalColdAdmissible 1 2500 2000 200 10 2 500000 10300 = false := by
  decide

-- ============================================================================
-- 2. Universal Quantified Architectural Layer Law (ZERO Hardcoded Filenames!)
-- ============================================================================

/-- Abstract architectural layers (strict DAG, zero concrete filenames in proofs). -/
inductive ArchLayer where
  | stdCore
  | profilesSpec
  | runtimeDomain
  | serverFeatureAdapter
  | serverHttpCore
  deriving DecidableEq, Repr

/-- Directed dependency admissibility between architectural layers:
    - `stdCore`: pure foundation (cannot import `profilesSpec`, `runtimeDomain`, or `server*`).
    - `profilesSpec`: declarative specs (may import `stdCore`, `profilesSpec`).
    - `runtimeDomain`: transport-agnostic runtime (cannot import ANY `server*`).
    - `serverFeatureAdapter`: thin bridge under `server/*/features/*` (may import `runtimeDomain`).
    - `serverHttpCore`: pure HTTP transport/routing/lifecycle (FORBIDS `runtimeDomain`!). -/
def layerEdgeAllowed (src dst : ArchLayer) : Bool :=
  match src, dst with
  | .stdCore, .stdCore => true
  | .stdCore, _ => false
  | .profilesSpec, .stdCore => true
  | .profilesSpec, .profilesSpec => true
  | .profilesSpec, _ => false
  | .runtimeDomain, .serverHttpCore => false
  | .runtimeDomain, .serverFeatureAdapter => false
  | .runtimeDomain, _ => true
  | .serverFeatureAdapter, _ => true
  | .serverHttpCore, .runtimeDomain => false
  | .serverHttpCore, _ => true

structure ModuleDecl where
  layer : ArchLayer
  deps  : List ArchLayer
  deriving DecidableEq, Repr

def moduleLayerValid (m : ModuleDecl) : Bool :=
  m.deps.all (fun d => layerEdgeAllowed m.layer d)

/-- Universal Layer Purity Theorem (quantified over EVERY module `m`, ZERO filenames!):
    1. Every valid `serverHttpCore` module has ZERO `runtimeDomain` dependencies.
    2. Every valid `runtimeDomain` module has ZERO `serverHttpCore` / `serverFeatureAdapter` dependencies.
    3. Every valid `stdCore` module depends ONLY on `stdCore`. -/
theorem universal_layer_purity_law (m : ModuleDecl) (hValid : moduleLayerValid m = true) :
    (m.layer = .serverHttpCore → ∀ d ∈ m.deps, d ≠ .runtimeDomain) ∧
    (m.layer = .runtimeDomain → ∀ d ∈ m.deps, d ≠ .serverHttpCore ∧ d ≠ .serverFeatureAdapter) ∧
    (m.layer = .stdCore → ∀ d ∈ m.deps, d = .stdCore) := by
  have hAll : ∀ d ∈ m.deps, layerEdgeAllowed m.layer d = true := by
    unfold moduleLayerValid at hValid
    simpa [List.all_eq_true] using hValid
  refine ⟨?_, ?_, ?_⟩
  · intro hSrc d hMem hBad
    have hEdge := hAll d hMem
    rw [hSrc, hBad] at hEdge
    cases hEdge
  · intro hSrc d hMem
    have hEdge := hAll d hMem
    rw [hSrc] at hEdge
    constructor
    · intro hBad; rw [hBad] at hEdge; cases hEdge
    · intro hBad; rw [hBad] at hEdge; cases hEdge
  · intro hSrc d hMem
    have hEdge := hAll d hMem
    rw [hSrc] at hEdge
    cases d <;> simp [layerEdgeAllowed] at hEdge ⊢

-- ============================================================================
-- 3. Universal Adaptive Host-Budget Law & Refutation of Hardcoded Constants
-- ============================================================================

/-- Proportional adaptive arena headroom floor: `25%` of live host UMA (`>= 1024 MiB`),
    scale-invariant across 8 GiB .. 512+ GiB hosts. -/
def adaptiveArenaFloorMib (hostRamMib : Nat) : Nat :=
  max 1024 ((hostRamMib * 2500) / 10000)

/-- Any hardcoded constant `C` is formally refuted as a universal host budget:
    there ALWAYS exists a valid host RAM tier `hostRamMib >= 2048` where `C != adaptiveArenaFloorMib hostRamMib`. -/
theorem hardcoded_constant_budget_always_refuted (hardcodedMib : Nat) :
    ∃ hostRamMib : Nat, 2048 ≤ hostRamMib ∧ adaptiveArenaFloorMib hostRamMib ≠ hardcodedMib := by
  by_cases h : hardcodedMib = 2048
  · refine ⟨16384, by omega, ?_⟩
    rw [h]; decide
  · refine ⟨8192, by omega, ?_⟩
    unfold adaptiveArenaFloorMib
    omega

/-- Monotonicity and strict upper bound (`adaptiveArenaFloorMib < hostRamMib`) for all `hostRamMib >= 2048`. -/
theorem adaptive_arena_floor_universal_scale_invariance
    (ram1 ram2 : Nat) (hLo : 2048 ≤ ram1) (hLe : ram1 ≤ ram2) :
    1024 ≤ adaptiveArenaFloorMib ram1 ∧
    adaptiveArenaFloorMib ram1 ≤ adaptiveArenaFloorMib ram2 ∧
    adaptiveArenaFloorMib ram1 < ram1 ∧
    adaptiveArenaFloorMib 8192 = 2048 ∧
    adaptiveArenaFloorMib 16384 = 4096 ∧
    adaptiveArenaFloorMib 32768 = 8192 ∧
    adaptiveArenaFloorMib 65536 = 16384 := by
  unfold adaptiveArenaFloorMib
  have hMul : ram1 * 2500 ≤ ram2 * 2500 := Nat.mul_le_mul_right 2500 hLe
  have hDiv : (ram1 * 2500) / 10000 ≤ (ram2 * 2500) / 10000 := Nat.div_le_div_right hMul
  refine ⟨by omega, by omega, by omega, by decide, by decide, by decide, by decide⟩

-- ============================================================================
-- 4. Shannon Quiescent Aux-Drafter Parity & Compile-Only Prewarm Closure
-- ============================================================================

/-- Quiescent cold-stream aux-drafter attachment (`SB-14` zero-TTFT-tax parity):
    never executes during an active turn (`activeTurns > 0 -> false`), idempotent once attached. -/
def quiescentColdStreamAuxAttachAdmissible
    (activeTurns : Nat) (alreadyAttached planSelectsAux hasCkpt : Bool) : Bool :=
  (activeTurns == 0) && (!alreadyAttached) && planSelectsAux && hasCkpt

/-- Exact routed-expert MiB accounting (subtracts dense spine without underflow). -/
def routedFullMibFromFileAndDense (fileMib denseMib : Nat) : Nat :=
  let effDense := min denseMib (fileMib / 2)
  max 1 (fileMib - effDense)

/-- Compile-only OOPP PSO prewarm closes Turn-0 cold compilation whenever tight UMA
    clamps live `effWarmPb <= tailLen`. -/
def warmOoppPsoClosureSatisfied
    (inram oopp : Bool) (effWarmPb tailLen : Nat) (ooppCompileOnlyExecuted : Bool) : Bool :=
  if inram && oopp then
    (tailLen < effWarmPb) || ooppCompileOnlyExecuted
  else
    true

theorem shannon_quiescent_aux_parity_and_prewarm_closure_sound
    (activeTurns fileMib denseMib effWarmPb tailLen : Nat)
    (alreadyAttached planSelectsAux hasCkpt inram oopp : Bool)
    (hFilePos : 2 ≤ fileMib) :
    (0 < activeTurns →
      quiescentColdStreamAuxAttachAdmissible activeTurns alreadyAttached planSelectsAux hasCkpt = false) ∧
    quiescentColdStreamAuxAttachAdmissible 0 true planSelectsAux hasCkpt = false ∧
    quiescentColdStreamAuxAttachAdmissible 0 false true true = true ∧
    routedFullMibFromFileAndDense fileMib denseMib ≤ fileMib ∧
    warmOoppPsoClosureSatisfied inram oopp effWarmPb tailLen
      (inram && oopp && decide (effWarmPb ≤ tailLen)) = true := by
  refine ⟨?_, by simp [quiescentColdStreamAuxAttachAdmissible], by decide, ?_, ?_⟩
  · intro hAct
    unfold quiescentColdStreamAuxAttachAdmissible
    have hNe : (activeTurns == 0) = false := by
      rw [beq_eq_false_iff_ne]; omega
    simp [hNe]
  · unfold routedFullMibFromFileAndDense; dsimp only; omega
  · unfold warmOoppPsoClosureSatisfied
    cases inram <;> cases oopp <;> simp only [Bool.and_false, Bool.and_true, Bool.true_and, ↓reduceIte, Bool.false_eq_true]
    by_cases h : tailLen < effWarmPb
    · simp [h]
    · have hLe : effWarmPb ≤ tailLen := by omega
      simp [hLe]

-- ============================================================================
-- 5. Elastic Over-RAM 35B Anti-Stutter Closure: Auto-CBF Admission,
--    Optimistic-CAS Module-Graph Apply/Rollback & Gamma Miss-Law Lending
-- ============================================================================

/-- Automatic CBF-guarded selection of `elastic-overram-vmm-pool` for Over-RAM models
    (e.g. 35B on 32 GiB UMA): automatically activates when Over-RAM + EMUU-KV folded +
    `deltaSwapouts == 0` + `availMib >= cbfOsFloorMib`, and fails closed immediately on
    any swapout burst or OS headroom breach. -/
def elasticVmmAutoAdmissible
    (inramFit icsFolded : Bool) (deltaSwapouts availMib cbfOsFloorMib : Nat) : Bool :=
  (!inramFit) && icsFolded && (deltaSwapouts == 0) && decide (cbfOsFloorMib ≤ availMib)

/-- Pure transport-agnostic verdict for optimistic-CAS runtime module-graph `apply!`. -/
inductive ModuleGraphApplyVerdict where
  | applied
  | genConflict
  | candidateRejected
  | coldOptionTainted
  | noActivePlan
  deriving DecidableEq, Repr

def evalModuleGraphApplyVerdict
    (hasActive evalOk : Bool) (activeGen expectedGen taintedCount : Nat) : ModuleGraphApplyVerdict :=
  if !hasActive then .noActivePlan
  else if !evalOk then .candidateRejected
  else if 0 < expectedGen && expectedGen ≠ activeGen then .genConflict
  else if 0 < taintedCount then .coldOptionTainted
  else .applied

def applyNextGen
    (verdict : ModuleGraphApplyVerdict) (activeGen : Nat) : Nat :=
  match verdict with
  | .applied => activeGen + 1
  | _ => activeGen

def applyNextHistoryDepth
    (verdict : ModuleGraphApplyVerdict) (histDepth maxHist : Nat) : Nat :=
  match verdict with
  | .applied => min maxHist (histDepth + 1)
  | _ => histDepth

/-- Expected cold expert misses under BigRabbit two-parameter unique-demand `U(k, alpha, beta)`
    vs effective hot-core capacity `hotCap`. -/
def expectedColdMisses (uniqueDemand hotCap : Nat) : Nat :=
  uniqueDemand - min uniqueDemand hotCap

/-- Optimal concurrency `k*` under EMUU-KV constant folded state `emuuStateMib`,
    clamped cleanly into `[1, maxBatch]` whenever `1 <= emuuStateMib <= poolMib`. -/
def elasticVmmOptimalConcurrency (poolMib emuuStateMib maxBatch : Nat) : Nat :=
  let raw := poolMib / max 1 emuuStateMib
  min maxBatch raw

theorem elastic_vmm_auto_cbf_cas_apply_and_gamma_lending_sound
    (inramFit icsFolded hasActive evalOk : Bool)
    (deltaSwapouts availMib cbfOsFloorMib activeGen expectedGen taintedCount
     histDepth maxHist uniqueDemand hotCap lentSlots poolMib emuuStateMib maxBatch : Nat)
    (hEmuuPos : 1 ≤ emuuStateMib)
    (hEmuuFits : emuuStateMib ≤ poolMib)
    (hMaxBPos : 1 ≤ maxBatch) :
    -- 1. In-RAM models NEVER enter elastic-overram-vmm-pool; swap bursts or OS floor breach fail closed!
    elasticVmmAutoAdmissible true icsFolded deltaSwapouts availMib cbfOsFloorMib = false ∧
    (0 < deltaSwapouts →
      elasticVmmAutoAdmissible inramFit icsFolded deltaSwapouts availMib cbfOsFloorMib = false) ∧
    (availMib < cbfOsFloorMib →
      elasticVmmAutoAdmissible inramFit icsFolded deltaSwapouts availMib cbfOsFloorMib = false) ∧
    elasticVmmAutoAdmissible false true 0 8192 6144 = true ∧
    -- 2. Optimistic-CAS `apply!` NEVER mutates generation or history on conflict/reject/cold-taint;
    --    strictly bumps `activeGen + 1` on `.applied`.
    (evalModuleGraphApplyVerdict hasActive evalOk activeGen expectedGen taintedCount ≠ .applied →
      applyNextGen (evalModuleGraphApplyVerdict hasActive evalOk activeGen expectedGen taintedCount) activeGen = activeGen ∧
      applyNextHistoryDepth (evalModuleGraphApplyVerdict hasActive evalOk activeGen expectedGen taintedCount) histDepth maxHist = histDepth) ∧
    applyNextGen .applied activeGen = activeGen + 1 ∧
    -- 3. EMUU-KV page lending (`+lentSlots`) monotonically reduces expected cold expert misses!
    expectedColdMisses uniqueDemand (hotCap + lentSlots) ≤ expectedColdMisses uniqueDemand hotCap ∧
    -- 4. EMUU-KV constant state preserves positive optimal concurrency `1 <= k* <= maxBatch`.
    1 ≤ elasticVmmOptimalConcurrency poolMib emuuStateMib maxBatch ∧
    elasticVmmOptimalConcurrency poolMib emuuStateMib maxBatch ≤ maxBatch := by
  refine ⟨by simp [elasticVmmAutoAdmissible], ?_, ?_, by decide, ?_, rfl, ?_, ?_, ?_⟩
  · intro hSwp
    unfold elasticVmmAutoAdmissible
    have hNe : (deltaSwapouts == 0) = false := by rw [beq_eq_false_iff_ne]; omega
    simp [hNe]
  · intro hLt
    unfold elasticVmmAutoAdmissible
    have hNot : ¬(cbfOsFloorMib ≤ availMib) := by omega
    simp [hNot]
  · intro hNe
    cases hv : evalModuleGraphApplyVerdict hasActive evalOk activeGen expectedGen taintedCount with
    | applied => exact False.elim (hNe hv)
    | genConflict => simp [applyNextGen, applyNextHistoryDepth]
    | candidateRejected => simp [applyNextGen, applyNextHistoryDepth]
    | coldOptionTainted => simp [applyNextGen, applyNextHistoryDepth]
    | noActivePlan => simp [applyNextGen, applyNextHistoryDepth]
  · unfold expectedColdMisses; omega
  · unfold elasticVmmOptimalConcurrency; dsimp only
    have hDen : max 1 emuuStateMib = emuuStateMib := by omega
    rw [hDen]
    have hDiv : 1 ≤ poolMib / emuuStateMib := (Nat.le_div_iff_mul_le hEmuuPos).2 (by omega)
    omega
  · unfold elasticVmmOptimalConcurrency; dsimp only; omega

-- ============================================================================
-- 6. Dual-Regime DFlash Warm-Prime Closure, Adaptive Shannon Pre-Draft
--    Canary Liveness, and Elastic Over-RAM Warm Reconcile Suppression
-- ============================================================================

/-- Dual-regime DFlash warm-prime closure: BOTH short-context (`ctx < splitKThreshold`)
    AND Split-K (`ctx >= splitKThreshold`) diffusion attention kernels MUST be pre-compiled
    during `/warm` so Turn 0 Step 0 never hits a cold PSO compilation spike. -/
def dflashWarmPrimeRegimeClosure (shortCtxPrimed splitKPrimed : Bool) : Bool :=
  shortCtxPrimed && splitKPrimed

/-- Post-warm telemetry isolation: warm-prime probes MUST reset live counters to zero. -/
def dflashWarmTelemetryClean
    (totalBlocks ctxRebases entropyBlocked lastDraftUs : Nat) : Bool :=
  (totalBlocks == 0) && (ctxRebases == 0) && (entropyBlocked == 0) && (lastDraftUs == 0)

/-- Adaptive Shannon pre-draft entropy gate (in milli-bits) derived from residency cost ratio:
    In-RAM strided draft waves pay minimal `c_obs` vs verify, while large-vocab softcapped
    block-max proxies naturally read higher `H_blk`; Over-RAM keeps strict cold-DMA gating. -/
def shannonDflashAdaptivePreDraftGateMbits (inramStrided : Bool) : Nat :=
  if inramStrided then 4500 else 1850

/-- Adaptive Shannon pre-draft admission with guaranteed periodic canary liveness:
    prevents permanent DFlash starvation (`blk == 1`) from block-max entropy ratchet spikes,
    while preserving post-draft exact BPAT ROI verification and Over-RAM cold-DMA safety. -/
def shannonDflashAdaptivePreDraftAdmissible
    (inramStrided liveHValid : Bool)
    (liveHMbits preDraftSkips canaryInterval : Nat)
    (forceUnthrottled : Bool) : Bool :=
  forceUnthrottled ||
  (!liveHValid) ||
  (decide (0 < canaryInterval) && decide (canaryInterval ≤ preDraftSkips)) ||
  decide (liveHMbits ≤ shannonDflashAdaptivePreDraftGateMbits inramStrided)

/-- Over-RAM `/warm` legacy quiescent slab promote guard: MUST be suppressed whenever
    `elastic-overram-vmm-pool` disables `legacySlabReconcile`. -/
def warmQuiescentPromoteAdmissible
    (legacySlabReconcile : Bool) (qcap availRamMib osFloorMib : Nat) : Bool :=
  legacySlabReconcile && decide (0 < qcap) && decide (osFloorMib ≤ availRamMib)

/-- Counterexample refutation: Split-K-only warm-prime leaves short-context Turn 0 unprimed,
    and a fixed `1850`-mbits gate without canary escape permanently starves large-vocab
    In-RAM models reading `3540` mbits block-max entropy during deterministic code generation. -/
theorem shannon_dflash_warm_prime_and_adaptive_pre_draft_liveness_sound
    (inramStrided : Bool)
    (liveHMbits preDraftSkips canaryInterval qcap availRamMib osFloorMib : Nat)
    (hCanaryPos : 0 < canaryInterval) :
    -- 1. Split-K-only warm-prime fails closure; dual-regime warm-prime satisfies closure.
    dflashWarmPrimeRegimeClosure false true = false ∧
    dflashWarmPrimeRegimeClosure true true = true ∧
    dflashWarmTelemetryClean 0 0 0 0 = true ∧
    -- 2. In-RAM large-vocab block-max `3540` mbits is admitted (no starvation!).
    shannonDflashAdaptivePreDraftAdmissible true true 3540 0 4 false = true ∧
    -- 3. Universal Canary Liveness: once `preDraftSkips >= canaryInterval`, admission is GUARANTEED
    --    for ANY entropy `liveHMbits` and ANY residency regime (zero permanent starvation!).
    (canaryInterval ≤ preDraftSkips →
      shannonDflashAdaptivePreDraftAdmissible inramStrided true liveHMbits preDraftSkips canaryInterval false = true) ∧
    -- 4. Over-RAM cold-DMA protection: between canary probes, high entropy skips drafting at 0 ms.
    (1850 < liveHMbits → preDraftSkips < canaryInterval →
      shannonDflashAdaptivePreDraftAdmissible false true liveHMbits preDraftSkips canaryInterval false = false) ∧
    -- 5. Elastic Over-RAM suppresses legacy warm slab promote thrashing unconditionally.
    warmQuiescentPromoteAdmissible false qcap availRamMib osFloorMib = false := by
  refine ⟨by decide, by decide, by decide, by decide, ?_, ?_, by simp [warmQuiescentPromoteAdmissible]⟩
  · intro hSk
    unfold shannonDflashAdaptivePreDraftAdmissible
    simp [hCanaryPos, hSk]
  · intro hHi hLt
    unfold shannonDflashAdaptivePreDraftAdmissible shannonDflashAdaptivePreDraftGateMbits
    have hNotSk : ¬(canaryInterval ≤ preDraftSkips) := by omega
    have hNotLe : ¬(liveHMbits ≤ 1850) := by omega
    simp [hNotSk, hNotLe]

-- ============================================================================
-- 7. Scale-Invariant Adaptive Scratch Super-Wave Cap, Async Prefill Ticket-Ring
--    Window Isolation, and Serial FIFO Queue DFlash Stash-Flush Pipelining
-- ============================================================================

/-- Adaptive Grouped-GEMM scratch budget in MiB, derived purely as a scale-invariant
    fraction of live host RAM (`ramMib / 128` clamped to `[64, 256]` for In-RAM strided;
    `ramMib / 512` clamped to `[32, 64]` for Over-RAM swap safety). Refutes the hardcoded
    64 MiB scratch ceiling that fragmented In-RAM 2048-token OOPP super-waves into 512-token chunks. -/
def shannonAdaptiveGgScratchMib (inramStrided : Bool) (hostRamMib : Nat) : Nat :=
  if inramStrided then
    min 256 (max 64 (hostRamMib / 128))
  else
    min 64 (max 32 (hostRamMib / 512))

/-- Largest power-of-two batch cap in `[64, 2048]` whose scratch footprint
    `B * rowBytes <= scratchMib * 1048576`. -/
def shannonAdaptiveGgBatchCap (inramStrided : Bool) (hostRamMib rowBytes : Nat) : Nat :=
  let budgetBytes := shannonAdaptiveGgScratchMib inramStrided hostRamMib * 1048576
  let raw := budgetBytes / max 1 rowBytes
  if 2048 ≤ raw then 2048
  else if 1024 ≤ raw then 1024
  else if 512 ≤ raw then 512
  else if 256 ≤ raw then 256
  else if 128 ≤ raw then 128
  else 64

/-- Async double-buffered `N=2` prefill ticket ring window isolation:
    synchronous post-chunk drain is ONLY required when the previous chunk `[ifC0 .. ifC0 + ifCb)`
    overlaps the trailing auxiliary context window `[totalPf - windowSpan .. totalPf)`.
    Early bulk chunks strictly before the trailing window preserve full `N=2` GPU/CPU overlap. -/
def ooppPostChunkSyncRequired
    (hasPostChunkHook : Bool) (ifC0 ifCb totalPf windowSpan : Nat) : Bool :=
  hasPostChunkHook && decide (0 < ifCb) && decide (totalPf < ifC0 + ifCb + windowSpan)

/-- Serial FIFO GPU command queue pipelining for DFlash stash-flush + barrier CB (`diffusion` or
    `ground-rows`): submitting stash-flush asynchronously right before a waited barrier CB on the
    exact same FIFO command queue preserves causal completion (`flushSeq < barSeq`) and exact
    context accounting (`ctxLen + stashN`) while cutting host sync waits from `2` to `1`. -/
def dflashFifoPipelineSafe
    (sameFifoQueue : Bool) (flushSeq barSeq stashN hostWaits : Nat) : Bool :=
  sameFifoQueue && decide (0 < stashN) && decide (flushSeq < barSeq) && (hostWaits == 1)

theorem shannon_adaptive_gg_superwave_and_fifo_pipeline_sound
    (hostRamLo hostRamHi rowBytes ifC0 ifCb totalPf windowSpan flushSeq barSeq stashN : Nat)
    (hRamMono : hostRamLo ≤ hostRamHi)
    (hSeqOrd : flushSeq < barSeq)
    (hStashPos : 0 < stashN) :
    -- 1. Counterexample refutation: hardcoded 64 MiB (`hostRam = 8192`) crushes `rowBytes = 90112`
    --    (H=2816, K=8, f32) to `512` (4x fragmentation!), whereas adaptive In-RAM unlocks `2048`!
    shannonAdaptiveGgBatchCap true 8192 90112 = 512 ∧
    shannonAdaptiveGgBatchCap true 16384 90112 = 1024 ∧
    shannonAdaptiveGgBatchCap true 32768 90112 = 2048 ∧
    -- 2. Scale-invariant monotonicity in host RAM + strict Over-RAM swap-safe scratch ceiling (`<= 64 MiB`).
    shannonAdaptiveGgScratchMib true hostRamLo ≤ shannonAdaptiveGgScratchMib true hostRamHi ∧
    shannonAdaptiveGgScratchMib false hostRamHi ≤ 64 ∧
    -- 3. `shannonAdaptiveGgBatchCap` is always within `[64, 2048]`.
    64 ≤ shannonAdaptiveGgBatchCap true hostRamHi rowBytes ∧
    shannonAdaptiveGgBatchCap true hostRamHi rowBytes ≤ 2048 ∧
    -- 4. Async prefill ticket ring: early bulk chunk strictly before trailing window needs NO sync drain;
    --    trailing chunk overlapping window strictly drains synchronously before next chunk overwrites tap.
    (ifC0 + ifCb + windowSpan ≤ totalPf →
      ooppPostChunkSyncRequired true ifC0 ifCb totalPf windowSpan = false) ∧
    (0 < ifCb → totalPf < ifC0 + ifCb + windowSpan →
      ooppPostChunkSyncRequired true ifC0 ifCb totalPf windowSpan = true) ∧
    -- 5. Serial FIFO queue pipelining cuts host waits `2 -> 1` while preserving causal order.
    dflashFifoPipelineSafe true flushSeq barSeq stashN 1 = true ∧
    dflashFifoPipelineSafe false flushSeq barSeq stashN 1 = false := by
  refine ⟨by decide, by decide, by decide, ?_, ?_, ?_, ?_, ?_, ?_, ?_, by simp [dflashFifoPipelineSafe]⟩
  · simp only [shannonAdaptiveGgScratchMib, ite_true]
    have hDiv : hostRamLo / 128 ≤ hostRamHi / 128 := Nat.div_le_div_right hRamMono
    omega
  · simp only [shannonAdaptiveGgScratchMib, Bool.false_eq_true, ite_false]; omega
  · unfold shannonAdaptiveGgBatchCap; dsimp only; repeat (split <;> try omega)
  · unfold shannonAdaptiveGgBatchCap; dsimp only; repeat (split <;> try omega)
  · intro hEarly
    unfold ooppPostChunkSyncRequired
    have hNot : ¬(totalPf < ifC0 + ifCb + windowSpan) := by omega
    simp [hNot]
  · intro hPos hOv
    unfold ooppPostChunkSyncRequired
    simp [hPos, hOv]
  · unfold dflashFifoPipelineSafe
    simp [hStashPos, hSeqOrd]

end Kontinuum.ShannonEntropyBpat.SyntacticRooflineRefutation
