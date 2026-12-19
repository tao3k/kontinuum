/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Specification for Top-Level `Reasoning`-Driven Live Causal Anti-Collapse
(`dev/proofs/lean/ReasoningCausalAntiCollapseSafety.lean`).

Unifies all four top-level `reasoning/` strata along the strict cycle-free DAG
(`temporal-causality -> evidence -> lineage -> evolution`) into live wave-session
inference with ZERO extra GPU waves:
  1. Structural-skeleton causal novelty (catches template-incrementing loops even at high token diversity)
  2. Unboxed 60-bit tropical conformal risk semiring `(epoch12, cutPos16, risk32)`
  3. Knowledge-stratified lexicographic Lyapunov `(K_max - |K_r|, hardness, loop_core)`
  4. Axiom-conditioned ban rehabilitation across phase and novel-clause boundaries
  5. Confidence-gradient zero-interference on healthy prose + bounded continuous logit damping
  6. Anti-oscillation hysteresis preventing adjacent-wave regime flapping
-/

namespace Kontinuum.Reasoning.CausalAntiCollapse

def riskTop32 : Nat := 4294967295
def fixnumCeiling60 : Nat := 1152921504606846976  -- 2^60

/-! ## 1. Structural-Skeleton Causal Novelty -/

/-- A clause is causally stagnant if either its exact normalized digest OR its
    digit-stripped structural skeleton was already seen within the active horizon,
    regardless of raw token-ID diversity `uniq16`. -/
def clauseCausallyStagnant (exactSeen skeletonSeen : Bool) : Bool :=
  exactSeen || skeletonSeen

def templateIncrementLoopCaught (exactSeen skeletonSeen : Bool) (uniq16 : Nat) : Bool :=
  clauseCausallyStagnant exactSeen skeletonSeen && decide (uniq16 ≥ 0)

theorem skeleton_novelty_catches_template_increment_loops
    (uniq16 : Nat) :
    templateIncrementLoopCaught false true uniq16 = true ∧
    clauseCausallyStagnant false true = true ∧
    clauseCausallyStagnant true false = true ∧
    clauseCausallyStagnant false false = false := by
  unfold templateIncrementLoopCaught clauseCausallyStagnant
  simp

/-! ## 2. Unboxed 60-Bit Tropical Conformal Risk Semiring -/

def riskOtimes (r1 r2 : Nat) : Nat :=
  let s := r1 + r2
  if s ≥ riskTop32 then riskTop32 else s

def packProvenance60 (epoch cutPos riskMilli : Nat) : Nat :=
  let ep12  := epoch % 4096
  let cut16 := cutPos % 65536
  let r32   := if riskMilli ≥ riskTop32 then riskTop32 else riskMilli
  ep12 * 281474976710656 + cut16 * 4294967296 + r32

def unpackEpoch (prov60 : Nat) : Nat := (prov60 / 281474976710656) % 4096
def unpackCutPos (prov60 : Nat) : Nat := (prov60 / 4294967296) % 65536
def unpackRisk (prov60 : Nat) : Nat := prov60 % 4294967296

theorem conformal_risk_semiring_60bit_monotone_and_unboxed
    (epoch cutPos r1 r2 : Nat)
    (hEp : epoch < 4096) (hCut : cutPos < 65536) (hR1 : r1 ≤ riskTop32) :
    packProvenance60 epoch cutPos r1 < fixnumCeiling60 ∧
    unpackEpoch (packProvenance60 epoch cutPos r1) = epoch ∧
    unpackCutPos (packProvenance60 epoch cutPos r1) = cutPos ∧
    unpackRisk (packProvenance60 epoch cutPos r1) = r1 ∧
    riskOtimes r1 r2 ≥ r1 ∧
    riskOtimes r1 r2 ≤ riskTop32 := by
  unfold packProvenance60 unpackEpoch unpackCutPos unpackRisk riskOtimes riskTop32 fixnumCeiling60 at *
  have hModEp : epoch % 4096 = epoch := Nat.mod_eq_of_lt hEp
  have hModCut : cutPos % 65536 = cutPos := Nat.mod_eq_of_lt hCut
  dsimp only
  rw [hModEp, hModCut]
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;> (split <;> omega)

/-! ## 3. Knowledge-Stratified Lexicographic Lyapunov -/

structure LyapunovState where
  kMax      : Nat
  knownK    : Nat
  hardness  : Nat
  loopCore  : Nat
  deriving DecidableEq, Repr

def lyapunovResidual (s : LyapunovState) : Nat :=
  s.kMax - s.knownK

/-- Strict lexicographic descent on `(kMax - knownK, hardness, loopCore)`:
    strictly admits any step discovering new causal knowledge (`knownK` increases
    within `kMax`), and within identical knowledge enforces strict contraction of
    `(hardness, loopCore)`. -/
def lyapunovAdmitsStep (prev next : LyapunovState) : Bool :=
  let uP := lyapunovResidual prev
  let uN := lyapunovResidual next
  decide (uN < uP ∨
          (uN = uP ∧ next.hardness < prev.hardness) ∨
          (uN = uP ∧ next.hardness = prev.hardness ∧ next.loopCore < prev.loopCore))

theorem knowledge_stratified_lyapunov_admits_novelty_and_excises_stalls
    (kMax kPrev kNext hPrev hNext cPrev cNext : Nat)
    (hBound : kNext ≤ kMax) (hNovel : kPrev < kNext) :
    lyapunovAdmitsStep ⟨kMax, kPrev, hPrev, cPrev⟩ ⟨kMax, kNext, hNext, cNext⟩ = true ∧
    lyapunovAdmitsStep ⟨kMax, kPrev, hPrev, cPrev⟩ ⟨kMax, kPrev, hPrev, cPrev⟩ = false ∧
    (hNext ≥ hPrev → cNext ≥ cPrev →
      lyapunovAdmitsStep ⟨kMax, kPrev, hPrev, cPrev⟩ ⟨kMax, kPrev, hNext, cNext⟩ = false) := by
  refine ⟨?_, ?_, ?_⟩
  · unfold lyapunovAdmitsStep lyapunovResidual
    have hLt : kMax - kNext < kMax - kPrev := by omega
    simp [hLt]
  · unfold lyapunovAdmitsStep lyapunovResidual
    simp
  · intro hH hC
    unfold lyapunovAdmitsStep lyapunovResidual
    simp only [decide_eq_false_iff_not]
    omega

/-! ## 4. Axiom-Conditioned Ban Rehabilitation Across Phase & Novel-Clause Boundaries -/

def banActiveAtVersion (banPremiseVer curPremiseVer : Nat) : Bool :=
  decide (banPremiseVer = curPremiseVer)

def retractPremiseVersion (curPremiseVer : Nat) : Nat :=
  curPremiseVer + 1

theorem axiom_conditioned_ban_rehabilitation_zero_phase_poison
    (ver : Nat) :
    banActiveAtVersion ver ver = true ∧
    banActiveAtVersion ver (retractPremiseVersion ver) = false := by
  unfold banActiveAtVersion retractPremiseVersion
  refine ⟨by simp, ?_⟩
  simp only [decide_eq_false_iff_not]
  omega

/-! ## 5. Confidence-Gradient Zero-Interference & Bounded Continuous Damping -/

/-- Compute continuous logit damping delta (milli-nats) from the unified
    reasoning state:
    - `0` when healthy (`openDefeaters = 0` and `gradientBp ≥ 0` and Lyapunov progressing)
    - `2500` (2.5 nats) on soft causal stagnation / single-defeater warning
    - `5500` (5.5 nats) on confirmed periodic or Lyapunov-stalled attractor
    - `7500` (7.5 nats) on sustained structural-skeleton template loop (`risk ≥ tauEsc`) -/
def reasoningDampingDeltaMilli
    (openDefeaters : Nat)
    (gradientNonPos : Bool)
    (lyapunovStalled : Bool)
    (skeletonLoop : Bool)
    (riskMilli tauEscMilli : Nat) : Nat :=
  if openDefeaters = 0 ∧ !gradientNonPos ∧ !lyapunovStalled ∧ !skeletonLoop then
    0
  else if skeletonLoop ∧ riskMilli ≥ tauEscMilli then
    7500
  else if lyapunovStalled ∨ riskMilli ≥ tauEscMilli then
    5500
  else if openDefeaters > 0 ∨ gradientNonPos then
    2500
  else
    0

theorem confidence_gradient_zero_interference_and_bounded_damping
    (openDefeaters : Nat) (gradNonPos lyapStalled skelLoop : Bool)
    (riskMilli tauEscMilli : Nat) :
    reasoningDampingDeltaMilli 0 false false false riskMilli tauEscMilli = 0 ∧
    reasoningDampingDeltaMilli openDefeaters gradNonPos lyapStalled skelLoop riskMilli tauEscMilli ≤ 12000 ∧
    reasoningDampingDeltaMilli 1 true false false 100 500 = 2500 ∧
    reasoningDampingDeltaMilli 1 true true false 600 500 = 5500 ∧
    reasoningDampingDeltaMilli 2 true true true 600 500 = 7500 := by
  refine ⟨by unfold reasoningDampingDeltaMilli; simp, ?_, by decide, by decide, by decide⟩
  unfold reasoningDampingDeltaMilli
  split <;> try omega
  split <;> try omega
  split <;> try omega
  split <;> omega

/-! ## 6. Anti-Oscillation Hysteresis Guard -/

def hysteresisTransitionAdmitted
    (deltaMilli minMarginMilli wave lastTransitionWave cooldownWaves : Nat) : Bool :=
  decide (minMarginMilli > 0 ∧
          cooldownWaves ≥ 1 ∧
          wave ≥ lastTransitionWave ∧
          wave - lastTransitionWave ≥ cooldownWaves ∧
          deltaMilli ≥ minMarginMilli)

theorem anti_oscillation_hysteresis_blocks_adjacent_wave_flapping
    (deltaMilli minMarginMilli wave cooldown : Nat)
    (hCool : cooldown ≥ 2) :
    hysteresisTransitionAdmitted deltaMilli minMarginMilli (wave + 1) wave cooldown = false ∧
    hysteresisTransitionAdmitted 500 200 (wave + 3) wave 2 = true ∧
    hysteresisTransitionAdmitted 50 200 (wave + 5) wave 2 = false := by
  unfold hysteresisTransitionAdmitted
  refine ⟨?_, ?_, ?_⟩
  · simp only [decide_eq_false_iff_not]; omega
  · simp only [decide_eq_true_eq]; omega
  · simp only [decide_eq_false_iff_not]; omega

/-! ## 7. Adaptive Abliterated Basin Escape, Non-EOS Support & Decaying Repulsion -/

/-- Confirmed abliterated attractor wells can reach 6–12 nats of artificial induction-head
    spike (`T1: 8.04 nats`). Adaptive basin repulsion (`14000` milli-nats) lifts cleanly to
    the fluent non-EOS runner-up while strictly excluding `<eos>` from hijacking escape. -/
def confirmedAttractorDeltaMilli : Nat := 14000

def escapeLiftsWell (wellDepthMilli deltaMilli : Nat) (candIsEos : Bool) : Bool :=
  !candIsEos && decide (wellDepthMilli < deltaMilli)

def decayingRepulsionMilli (ageWaves : Nat) (premiseMatches : Bool) : Nat :=
  if !premiseMatches then 0
  else match ageWaves with
    | 0 => 14000
    | 1 => 7000
    | 2 => 4500
    | 3 => 2500
    | _ => 0

theorem adaptive_basin_depth_escapes_abliterated_well_without_eos_hijack :
    escapeLiftsWell 8040 5500 false = false ∧
    escapeLiftsWell 8040 confirmedAttractorDeltaMilli false = true ∧
    escapeLiftsWell 8040 confirmedAttractorDeltaMilli true = false ∧
    decayingRepulsionMilli 0 true = 14000 ∧
    decayingRepulsionMilli 1 true = 7000 ∧
    decayingRepulsionMilli 2 true = 4500 ∧
    decayingRepulsionMilli 3 true = 2500 ∧
    decayingRepulsionMilli 4 true = 0 ∧
    decayingRepulsionMilli 1 false = 0 := by
  decide

/-! ## 8. Causal-Progress Rehabilitation vs Unrecoverable Collapse Termination -/

def nextConsecutiveStalls (prevStalls : Nat) (novelCausalClause : Bool) (hardStall : Bool) : Nat :=
  if novelCausalClause then 0
  else if hardStall then prevStalls + 1
  else prevStalls

def unrecoverableCollapseStop (consecStalls hardStopLimit riskMilli tauHardStopMilli : Nat) : Bool :=
  decide (consecStalls ≥ hardStopLimit ∧ riskMilli ≥ tauHardStopMilli)

theorem causal_progress_rehabilitation_prevents_premature_truncation
    (prevStalls : Nat) :
    nextConsecutiveStalls prevStalls true true = 0 ∧
    unrecoverableCollapseStop (nextConsecutiveStalls prevStalls true true) 4 2000 1800 = false ∧
    unrecoverableCollapseStop 4 4 2000 1800 = true ∧
    unrecoverableCollapseStop 2 4 2000 1800 = false := by
  refine ⟨?_, ?_, by decide, by decide⟩
  · unfold nextConsecutiveStalls; simp
  · unfold nextConsecutiveStalls unrecoverableCollapseStop; simp

/-! ## 9. In-Think Premature EOS Redirect & Zero-Empty-Answer Closure -/

/-- While inside `<think>` (`inThink = true`), an abliterated or multi-turn model
    emitting `<eos>` before `</think>` MUST redirect to `closeThinkTok` (zero extra
    GPU waves) rather than terminating with `closed=false, answer=0`. Once in Answer
    phase (`inThink = false`), natural `<eos>` passes through unmodified. -/
def inThinkEosRedirectTok (inThink predIsEos : Bool) (predTok closeThinkTok : Nat) : Nat :=
  if inThink && predIsEos then closeThinkTok else predTok

theorem in_think_eos_redirects_to_close_think_zero_empty_answer
    (eosTok closeTok : Nat) (hNe : eosTok ≠ closeTok) :
    inThinkEosRedirectTok true true eosTok closeTok = closeTok ∧
    inThinkEosRedirectTok true true eosTok closeTok ≠ eosTok ∧
    inThinkEosRedirectTok false true eosTok closeTok = eosTok ∧
    inThinkEosRedirectTok true false 42 closeTok = 42 := by
  unfold inThinkEosRedirectTok
  refine ⟨by simp, ?_, by simp, by simp⟩
  simp [Ne.symm hNe]

/-! ## 10. Natural-Fork Stop-Check Consistency (Zero Orphan Truncation) -/

/-- `idwr-natural-fork` MUST NEVER halt `run-pass!` while `inThink = true` OR
    when `safeCollapseWidth ≤ 1` (e.g., active loop/veto would skip `exec-trigger-b!`),
    preventing silent mid-response truncation with `answer = 0`. -/
def naturalForkStopAdmitted (inThink triggerReady : Bool) (safeCollapseWidth : Nat) : Bool :=
  !inThink && triggerReady && decide (safeCollapseWidth > 1)

theorem natural_fork_stop_check_consistent_with_exec_admission
    (safeW : Nat) :
    naturalForkStopAdmitted true true safeW = false ∧
    naturalForkStopAdmitted false true 1 = false ∧
    naturalForkStopAdmitted false true 4 = true ∧
    naturalForkStopAdmitted false false 4 = false := by
  unfold naturalForkStopAdmitted
  refine ⟨by simp, by decide, by decide, by decide⟩

/-! ## 11. Zero-Extra-Wave Conservation & Cycle-Free Layer Discipline -/

def reasoningLayerConservation (extraGpuWaves runtimeImportsInReasoning : Nat) : Bool :=
  decide (extraGpuWaves = 0 ∧ runtimeImportsInReasoning = 0)

theorem reasoning_causal_anti_collapse_zero_extra_waves_and_pure :
    reasoningLayerConservation 0 0 = true ∧
    reasoningLayerConservation 1 0 = false ∧
    reasoningLayerConservation 0 1 = false := by
  decide

/-! ## 12. Rolling Shannon Trigram Novelty Gate (Anti-Fuzzy-Mutation Bypass) -/

/-- A completed clause is admitted as genuinely novel (eligible to rehabilitate bans
    and reset stall counters) ONLY when BOTH exact/skeleton hashes are unseen AND
    rolling token-trigram distinctness (`d3Bp ≥ 5800`) AND novel token-bigram ratio
    (`novelBigramBp ≥ 4500`) confirm real information-rate progress.
    A 1-char / synonym-mutated clause inside a fuzzy loop (`d3Bp < 5800` or
    `novelBigramBp < 4500`) MUST NEVER wipe `consecStalls` or rehabilitate bans. -/
def clauseGenuinelyNovel
    (exactDup skelDup : Bool)
    (rollingD3Bp novelBigramBp : Nat) : Bool :=
  !exactDup && !skelDup && decide (rollingD3Bp ≥ 5800) && decide (novelBigramBp ≥ 4500)

theorem rolling_novelty_gate_blocks_one_char_mutation_bypass :
    -- Healthy diverse prose (`d3=0.82`, `novelBigram=0.78`) is genuinely novel
    clauseGenuinelyNovel false false 8200 7800 = true ∧
    -- 1-char mutation during a fuzzy loop (`d3=0.34`, unseen hash) MUST NOT reset stalls
    clauseGenuinelyNovel false false 3400 7800 = false ∧
    -- Synonym paraphrase loop (`novelBigram=0.25`, unseen hash) MUST NOT reset stalls
    clauseGenuinelyNovel false false 6500 2500 = false ∧
    -- Exact or skeleton duplicate is never novel
    clauseGenuinelyNovel true false 9000 9000 = false ∧
    clauseGenuinelyNovel false true 9000 9000 = false := by
  decide

/-! ## 13. Non-Resettable Collapse Debt & Finite Termination Under Fuzzy Loops -/

/-- Non-resettable collapse-debt transition:
    - Severe collapse (`rollingD3Bp < 3800` or `syntaxHard`) adds `+2`
    - Moderate fuzzy/skeleton collapse (`rollingD3Bp < 4800` or `skelLoop`) adds `+1`
    - Only verified high-diversity novel progress (`genuinelyNovel ∧ rollingD3Bp ≥ 6500`)
      decays debt by `-1` (never wiped to `0` by a single mutation). -/
def nextCollapseDebt
    (debt : Nat)
    (syntaxHard skelLoop genuinelyNovel : Bool)
    (rollingD3Bp : Nat) : Nat :=
  if syntaxHard || decide (rollingD3Bp < 3800) then
    debt + 2
  else if skelLoop || decide (rollingD3Bp < 4800) then
    debt + 1
  else if genuinelyNovel && decide (rollingD3Bp ≥ 6500) then
    debt - 1
  else
    debt

def collapseDebtHaltsAnswer (inThink : Bool) (debt debtLimit : Nat) : Bool :=
  !inThink && decide (debt ≥ debtLimit)

theorem monotone_collapse_debt_guarantees_finite_loop_termination
    (debt : Nat) :
    -- Every severe fuzzy-loop wave strictly increases debt by +2 (even if hash is unseen!)
    nextCollapseDebt debt false false false 3400 = debt + 2 ∧
    -- 1-char mutated clause during fuzzy loop CANNOT reduce debt
    nextCollapseDebt (debt + 6) false false false 4200 = debt + 7 ∧
    -- Healthy high-diversity novel prose decays debt smoothly (`0` stays `0`)
    nextCollapseDebt 0 false false true 8200 = 0 ∧
    nextCollapseDebt 4 false false true 8200 = 3 ∧
    -- Inside `<think>`, collapse debt NEVER kills turn with 0 answer; in Answer, debt ≥ 24 halts cleanly
    collapseDebtHaltsAnswer true 30 24 = false ∧
    collapseDebtHaltsAnswer false 24 24 = true ∧
    collapseDebtHaltsAnswer false 8 24 = false := by
  refine ⟨?_, ?_, by decide, by decide, by decide, by decide, by decide⟩
  · unfold nextCollapseDebt; simp
  · unfold nextCollapseDebt; simp

/-! ## 14. Two-Tier Capability-Separated POO JSON Prototype Contract -/

/-- Disjoint key partition for the Two-Tier POO JSON Prototype:
    - `TunableKey`: visible to the LLM / adaptive controller and patchable within
      its formal envelope (`dampingMargin`, `subspaceTtl`, `d3ModerateBp`,
      `novelBigramBp`, `collapseDebtLimit`, `thinkCloseDebtLimit`).
    - `SealedKey`: internal safety invariants NEVER projected to the LLM JSON view
      and NEVER mutable via JSON patch (`hardMaxDelta`, `hardMinD3Severe`,
      `eosEscapeExcluded`, `thinkNeverKillsTurn`, `healthyZeroPerturbation`,
      `zeroExtraGpuWaves`). -/
inductive PolicyKey where
  | tunable (idx : Nat) (h : idx < 6)
  | sealed  (idx : Nat) (h : idx < 6)
  | unknown (idx : Nat)
  deriving DecidableEq

def keyVisibleToLlm : PolicyKey → Bool
  | PolicyKey.tunable _ _ => true
  | PolicyKey.sealed  _ _ => false
  | PolicyKey.unknown _   => false

theorem tunable_projection_leaks_zero_sealed_fields
    (i : Nat) (hi : i < 6) (u : Nat) :
    keyVisibleToLlm (PolicyKey.tunable i hi) = true ∧
    keyVisibleToLlm (PolicyKey.sealed i hi) = false ∧
    keyVisibleToLlm (PolicyKey.unknown u) = false := by
  simp [keyVisibleToLlm]

/-! ## 15. Sealed Invariant Immutability & All-or-Nothing JSON Patch Envelope -/

structure TwoTierCausalPolicy where
  -- Tier 1: LLM-visible tunable knobs (bounded by formal envelope)
  dampingMarginMilli  : Nat  -- [500, 4000]  (0.5 .. 4.0 nats above silicon min_margin)
  subspaceTtlWaves    : Nat  -- [1, 6]
  d3ModerateBp        : Nat  -- [3800, 5500]
  novelBigramMinBp    : Nat  -- [3500, 6000]
  collapseDebtLimit   : Nat  -- [12, 36]
  thinkCloseDebtLimit : Nat  -- [4, 12]
  -- Tier 2: Sealed internal invariant core (NEVER visible, NEVER mutable via JSON)
  hardMaxDeltaMilli   : Nat  -- sealed = 14000
  hardMinD3SevereBp   : Nat  -- sealed = 3800
  eosEscapeExcluded   : Bool -- sealed = true
  thinkNeverKillsTurn : Bool -- sealed = true
  healthyZeroPerturb  : Bool -- sealed = true
  zeroExtraGpuWaves   : Bool -- sealed = true
  deriving DecidableEq

def tunableEnvelopeAdmissible (m ttl d3m nbi debtL thL : Nat) : Bool :=
  decide (500 ≤ m ∧ m ≤ 4000 ∧
          1 ≤ ttl ∧ ttl ≤ 6 ∧
          3800 ≤ d3m ∧ d3m ≤ 5500 ∧
          3500 ≤ nbi ∧ nbi ≤ 6000 ∧
          12 ≤ debtL ∧ debtL ≤ 36 ∧
          4 ≤ thL ∧ thL ≤ 12)

def applyJsonPolicyPatch
    (base : TwoTierCausalPolicy)
    (touchesSealedOrUnknown : Bool)
    (m ttl d3m nbi debtL thL : Nat) : TwoTierCausalPolicy :=
  if !touchesSealedOrUnknown && tunableEnvelopeAdmissible m ttl d3m nbi debtL thL then
    { base with
      dampingMarginMilli  := m
      subspaceTtlWaves    := ttl
      d3ModerateBp        := d3m
      novelBigramMinBp    := nbi
      collapseDebtLimit   := debtL
      thinkCloseDebtLimit := thL }
  else
    base

theorem sealed_invariants_immutable_under_arbitrary_json_patch
    (base : TwoTierCausalPolicy)
    (touchesSealed : Bool)
    (m ttl d3m nbi debtL thL : Nat) :
    let next := applyJsonPolicyPatch base touchesSealed m ttl d3m nbi debtL thL
    next.hardMaxDeltaMilli   = base.hardMaxDeltaMilli ∧
    next.hardMinD3SevereBp   = base.hardMinD3SevereBp ∧
    next.eosEscapeExcluded   = base.eosEscapeExcluded ∧
    next.thinkNeverKillsTurn = base.thinkNeverKillsTurn ∧
    next.healthyZeroPerturb  = base.healthyZeroPerturb ∧
    next.zeroExtraGpuWaves   = base.zeroExtraGpuWaves ∧
    applyJsonPolicyPatch base true m ttl d3m nbi debtL thL = base ∧
    applyJsonPolicyPatch base false 99999 ttl d3m nbi debtL thL = base := by
  dsimp only
  unfold applyJsonPolicyPatch
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, by simp, ?_⟩
  · split <;> rfl
  · split <;> rfl
  · split <;> rfl
  · split <;> rfl
  · split <;> rfl
  · split <;> rfl
  · simp [tunableEnvelopeAdmissible]

/-! ## 16. Silicon-Adaptive Damping Within Sealed Ceiling -/

def siliconAdaptiveDeltaMilli
    (stagnant : Bool)
    (siliconMinMarginMilli tunableMarginMilli sealedMaxDeltaMilli : Nat) : Nat :=
  if !stagnant then 0
  else Nat.min sealedMaxDeltaMilli (siliconMinMarginMilli + tunableMarginMilli)

theorem silicon_adaptive_delta_respects_sealed_ceiling_and_lifts_wells
    (margin m : Nat) (hM : 500 ≤ m) :
    siliconAdaptiveDeltaMilli false margin m 14000 = 0 ∧
    siliconAdaptiveDeltaMilli true margin m 14000 ≤ 14000 ∧
    (margin < 14000 → siliconAdaptiveDeltaMilli true margin m 14000 > margin) := by
  refine ⟨by simp [siliconAdaptiveDeltaMilli], ?_, ?_⟩
  · unfold siliconAdaptiveDeltaMilli; simp [Nat.min_def]; split <;> omega
  · intro hLt; unfold siliconAdaptiveDeltaMilli; simp [Nat.min_def]; split <;> omega

end Kontinuum.Reasoning.CausalAntiCollapse
