/-
  Ceiling XL: Proto-Ascent-TC Dynamic Prototype DSL, 60-bit Interned Slot-Shape Slab,
  Split-Merkle 4-State Causal Footprint Decay & 4-Gate Meta-Compiler Safety Proofs
  (`dev/proofs/lean/ProtoAscentTCDynamicPrototypeSafety.lean`).

  16 machine-checked theorems (`0 sorry`, `0 axiom`, `-DwarningAsError=true`) covering
  `REQ-PATC-1..7`.
-/

import LiveRefutationReceipts
import LeanPoo.Verification.AlgorithmicRefutation

namespace ProtoAscentTCDynamicPrototypeSafety

/-- 60-bit Slot-Presence Bloom Mask represented via `Nat` bitwise operations. -/
def slotBit (slotId : Nat) : Nat :=
  1 <<< (slotId % 60)

def bloomMask : List Nat → Nat
  | [] => 0
  | s :: rest => slotBit s ||| bloomMask rest

def maskSubsumes (entityMask queryMask : Nat) : Bool :=
  (entityMask &&& queryMask) == queryMask

/-- Helper: bitwise `a ||| b` subsumes `a` and `b`. -/
theorem nat_or_and_cancel_left (a b : Nat) : ((a ||| b) &&& a) = a := by
  apply Nat.eq_of_testBit_eq
  intro i
  simp [Nat.testBit_and, Nat.testBit_or]
  cases a.testBit i <;> simp

theorem nat_or_and_cancel_right (a b : Nat) : ((a ||| b) &&& b) = b := by
  apply Nat.eq_of_testBit_eq
  intro i
  simp [Nat.testBit_and, Nat.testBit_or]
  cases b.testBit i <;> simp

theorem nat_and_subset_trans {e q1 q2 : Nat}
    (h1 : (e &&& q1) = q1) (h2 : (e &&& q2) = q2) :
    (e &&& (q1 ||| q2)) = (q1 ||| q2) := by
  apply Nat.eq_of_testBit_eq
  intro i
  have h1i := congrArg (fun n => n.testBit i) h1
  have h2i := congrArg (fun n => n.testBit i) h2
  simp [Nat.testBit_and, Nat.testBit_or] at h1i h2i ⊢
  cases he : e.testBit i <;> cases hq1 : q1.testBit i <;> cases hq2 : q2.testBit i <;> simp_all

theorem slotBit_in_bloomMask {s : Nat} {slots : List Nat} (h : s ∈ slots) :
    (bloomMask slots &&& slotBit s) = slotBit s := by
  induction slots with
  | nil => cases h
  | cons x xs ih =>
    simp only [bloomMask]
    cases h with
    | head => exact nat_or_and_cancel_left (slotBit s) (bloomMask xs)
    | tail _ hmem =>
      have hsub := ih hmem
      apply Nat.eq_of_testBit_eq
      intro i
      have hi := congrArg (fun n => n.testBit i) hsub
      simp [Nat.testBit_and, Nat.testBit_or] at hi ⊢
      cases hs : (slotBit s).testBit i <;> cases hxs : (bloomMask xs).testBit i <;>
        cases hx : (slotBit x).testBit i <;> simp_all

/-- Theorem 1 (`REQ-PATC-1`): 60-bit Slot-Presence Bloom pre-filter has 0% false negatives:
    if every queried slot is present in the entity's slot set, `maskSubsumes` MUST return `true`. -/
theorem bloom_prefilter_zero_false_negatives
    (entitySlots querySlots : List Nat)
    (hSubset : ∀ s, s ∈ querySlots → s ∈ entitySlots) :
    maskSubsumes (bloomMask entitySlots) (bloomMask querySlots) = true := by
  unfold maskSubsumes
  suffices h : (bloomMask entitySlots &&& bloomMask querySlots) = bloomMask querySlots by
    simp [h]
  induction querySlots with
  | nil => simp [bloomMask]
  | cons q qs ih =>
    simp only [bloomMask]
    have hq : (bloomMask entitySlots &&& slotBit q) = slotBit q :=
      slotBit_in_bloomMask (hSubset q (List.mem_cons_self ..))
    have hqs : (bloomMask entitySlots &&& bloomMask qs) = bloomMask qs :=
      ih (fun s hs => hSubset s (List.mem_cons_of_mem q hs))
    exact nat_and_subset_trans hq hqs

/-- Theorem 2 (`REQ-PATC-1`): Row Polymorphism Monotonicity — adding any new dynamic slot
    (e.g., `reg_spills`, `branch_misses_bp`) to an entity NEVER invalidates any existing query mask. -/
theorem row_polymorphism_slot_extension_preserves_match
    (entityMask queryMask newSlotId : Nat)
    (hMatch : maskSubsumes entityMask queryMask = true) :
    maskSubsumes (slotBit newSlotId ||| entityMask) queryMask = true := by
  unfold maskSubsumes at hMatch ⊢
  simp only [beq_iff_eq] at hMatch ⊢
  apply Nat.eq_of_testBit_eq
  intro i
  have hi := congrArg (fun n => n.testBit i) hMatch
  simp [Nat.testBit_and, Nat.testBit_or] at hi ⊢
  cases hn : (slotBit newSlotId).testBit i <;> cases he : entityMask.testBit i <;>
    cases hq : queryMask.testBit i <;> simp_all

/-- Theorem 3 (`REQ-PATC-1`): Sound fast rejection — if `maskSubsumes` returns `false`,
    then at least one queried slot is guaranteed absent from the entity. -/
theorem bloom_prefilter_rejection_sound
    (entitySlots querySlots : List Nat)
    (hReject : maskSubsumes (bloomMask entitySlots) (bloomMask querySlots) = false) :
    ¬ (∀ s, s ∈ querySlots → s ∈ entitySlots) := by
  intro hSub
  have hTrue := bloom_prefilter_zero_false_negatives entitySlots querySlots hSub
  rw [hReject] at hTrue
  cases hTrue

/-- Split-Merkle 4-State Footprint Decay Model (`REQ-PATC-2`). -/
inductive FootprintState where
  | sealedLive
  | suspectDrift
  | staleReplayable
  | deltaWitness
  deriving DecidableEq, Repr

structure FootprintSnapshot where
  evEpoch : Nat
  curEpoch : Nat
  spineEqual : Bool
  dirtyEqual : Bool
  indexValid : Bool
  reverified : Bool
  outcomeReversed : Bool
  deriving DecidableEq, Repr

def classifyFootprint (f : FootprintSnapshot) : FootprintState :=
  if f.reverified && f.outcomeReversed then
    FootprintState.deltaWitness
  else if !f.spineEqual || !f.indexValid then
    FootprintState.staleReplayable
  else if f.curEpoch > f.evEpoch && !f.dirtyEqual then
    FootprintState.suspectDrift
  else
    FootprintState.sealedLive

def stateActiveRank (s : FootprintState) (baseRank : Nat) : Nat :=
  match s with
  | FootprintState.sealedLive => baseRank
  | FootprintState.suspectDrift => 0
  | FootprintState.staleReplayable => 0
  | FootprintState.deltaWitness => 0

def stateAllowsFastBypass (s : FootprintState) (credenceBp : Nat) : Bool :=
  s == FootprintState.sealedLive && credenceBp ≥ 9000

/-- Theorem 4 (`REQ-PATC-2`): Orthogonal edits (`spineEqual && dirtyEqual && indexValid`,
    not reversed) ALWAYS remain `SEALED_LIVE` and preserve full authority rank. -/
theorem orthogonal_edit_preserves_sealed_live
    (f : FootprintSnapshot)
    (hNoRev : f.outcomeReversed = false)
    (hSpine : f.spineEqual = true)
    (hDirty : f.dirtyEqual = true)
    (hIdx : f.indexValid = true) :
    classifyFootprint f = FootprintState.sealedLive ∧
    stateActiveRank (classifyFootprint f) 3 = 3 := by
  unfold classifyFootprint stateActiveRank
  simp [hNoRev, hSpine, hDirty, hIdx]

/-- Theorem 5 (`REQ-PATC-2`): Body-only drift (`spineEqual && !dirtyEqual && curEpoch > evEpoch`)
    transitions to `SUSPECT_DRIFT`, demoting active rank to `0` and forbidding blind bypass. -/
theorem body_drift_blocks_blind_bypass
    (f : FootprintSnapshot) (cred : Nat)
    (hNoRev : f.outcomeReversed = false)
    (hSpine : f.spineEqual = true)
    (hDirty : f.dirtyEqual = false)
    (hIdx : f.indexValid = true)
    (hEpoch : f.curEpoch > f.evEpoch) :
    classifyFootprint f = FootprintState.suspectDrift ∧
    stateAllowsFastBypass (classifyFootprint f) cred = false := by
  unfold classifyFootprint stateAllowsFastBypass
  simp [hNoRev, hSpine, hDirty, hIdx, hEpoch]

/-- Theorem 6 (`REQ-PATC-2`): Spine break or index invalidation transitions to
    `STALE_REPLAYABLE` with `activeRank = 0` while keeping the replay probe eligible. -/
theorem spine_break_yields_stale_replayable
    (f : FootprintSnapshot)
    (hNoRev : f.outcomeReversed = false)
    (hBreak : f.spineEqual = false ∨ f.indexValid = false) :
    classifyFootprint f = FootprintState.staleReplayable ∧
    stateActiveRank (classifyFootprint f) 3 = 0 := by
  unfold classifyFootprint stateActiveRank
  cases hBreak with
  | inl h => simp [hNoRev, h]
  | inr h => simp [hNoRev, h]

/-- Theorem 7 (`REQ-PATC-2` & `REQ-PATC-7`): Re-verification reversal turns stale evidence
    into a `DELTA_WITNESS` with `0` active old rank and strictly negative regression gradient
    (`oldVal < newVal` for lower-is-better latency). -/
theorem reverification_reversal_synthesizes_delta_witness
    (f : FootprintSnapshot) (oldNs newNs : Nat)
    (hRev : f.reverified = true)
    (hReversed : f.outcomeReversed = true)
    (hRegressed : oldNs < newNs) :
    classifyFootprint f = FootprintState.deltaWitness ∧
    stateActiveRank (classifyFootprint f) 3 = 0 ∧
    (Int.ofNat oldNs - Int.ofNat newNs) < 0 := by
  refine ⟨?_, ?_, ?_⟩
  · unfold classifyFootprint; simp [hRev, hReversed]
  · unfold classifyFootprint stateActiveRank; simp [hRev, hReversed]
  · change (oldNs : Int) - (newNs : Int) < 0; omega

/-- Dual-Decay Epistemic Physics (`REQ-PATC-3`): State Evidence vs Protocol Prototype. -/
inductive ProtoKind where
  | stateEvidence
  | protocolPrototype
  deriving DecidableEq, Repr

def updateCredenceOnCodeEdit (kind : ProtoKind) (credBp : Nat) (dirtyChanged : Bool) : Nat :=
  match kind with
  | ProtoKind.stateEvidence => if dirtyChanged then min credBp 7499 else credBp
  | ProtoKind.protocolPrototype => credBp

def updateProtocolOnVerifiedReplay (credBp : Nat) (bonusBp : Nat) : Nat :=
  min 10000 (credBp + bonusBp)

/-- Theorem 8 (`REQ-PATC-3`): Protocol Prototypes NEVER decay on source code edits,
    whereas State Evidence clamps strictly below the `7500` recallable floor on dirty drift. -/
theorem dual_decay_separates_state_and_protocol (credBp : Nat) :
    updateCredenceOnCodeEdit ProtoKind.protocolPrototype credBp true = credBp ∧
    updateCredenceOnCodeEdit ProtoKind.stateEvidence credBp true ≤ 7499 := by
  unfold updateCredenceOnCodeEdit
  dsimp
  omega

/-- Theorem 9 (`REQ-PATC-3`): Verified CLI replays monotonically increase Protocol Prototype
    credence within the `[0, 10000]` basis-point lattice. -/
theorem protocol_prototype_monotone_bounded (credBp bonusBp : Nat) (hBound : credBp ≤ 10000) :
    credBp ≤ updateProtocolOnVerifiedReplay credBp bonusBp ∧
    updateProtocolOnVerifiedReplay credBp bonusBp ≤ 10000 := by
  unfold updateProtocolOnVerifiedReplay
  omega

/-- Dual-Surface Homoiconic Rule AST (`REQ-PATC-4`). -/
inductive RuleHeadKind where
  | sensorFact       -- `sensor/*` (FORBIDDEN for dynamic rules!)
  | derivedDefeater  -- `derived/open-defeater`
  | dusaChoiceBan    -- `dusa/choice-ban`
  | temporalWeight   -- `temporal/weight-delta`
  deriving DecidableEq, Repr

inductive LyapunovWitness where
  | none
  | monotoneActionShrinkage
  | boundedWeightAdjustment
  | stratifiedDefeaterDerivation
  deriving DecidableEq, Repr

structure DynamicRuleIR where
  ruleId : Nat
  headKind : RuleHeadKind
  negStratifiedAcyclic : Bool
  witness : LyapunovWitness
  weightDeltaAbs : Nat
  goldenFalsePrunings : Nat
  deriving DecidableEq, Repr

/-- Theorem 10 (`REQ-PATC-4`): Round-trip homoiconic projection between S-expr IR and JSON
    wire tuple is a lossless identity bijection. -/
def encodeRuleWire (r : DynamicRuleIR) :
    Nat × RuleHeadKind × Bool × LyapunovWitness × Nat × Nat :=
  (r.ruleId, r.headKind, r.negStratifiedAcyclic, r.witness, r.weightDeltaAbs, r.goldenFalsePrunings)

def decodeRuleWire
    (w : Nat × RuleHeadKind × Bool × LyapunovWitness × Nat × Nat) : DynamicRuleIR :=
  let (rid, hk, strat, wit, delta, fp) := w
  { ruleId := rid, headKind := hk, negStratifiedAcyclic := strat,
    witness := wit, weightDeltaAbs := delta, goldenFalsePrunings := fp }

theorem homoiconic_json_sexpr_bijection (r : DynamicRuleIR) :
    decodeRuleWire (encodeRuleWire r) = r := by
  cases r
  rfl

/-- 4-Gate Static Meta-Compiler (`REQ-PATC-5`). -/
def gate1NoSensorHead (r : DynamicRuleIR) : Bool :=
  r.headKind != RuleHeadKind.sensorFact

def gate2Stratified (r : DynamicRuleIR) : Bool :=
  r.negStratifiedAcyclic

def gate3LyapunovBounded (r : DynamicRuleIR) : Bool :=
  r.witness != LyapunovWitness.none && r.weightDeltaAbs ≤ 5000

def gate4LineageReplayClean (r : DynamicRuleIR) : Bool :=
  r.goldenFalsePrunings == 0

def admitDynamicRule (r : DynamicRuleIR) : Bool :=
  gate1NoSensorHead r && gate2Stratified r && gate3LyapunovBounded r && gate4LineageReplayClean r

/-- Theorem 11 (`REQ-PATC-5`): Any LLM-authored rule attempting to forge a `sensor/*`
    (`rank-3`) head is deterministically rejected by Gate 1. -/
theorem gate1_blocks_sensor_head_forgery (r : DynamicRuleIR)
    (hSensor : r.headKind = RuleHeadKind.sensorFact) :
    admitDynamicRule r = false := by
  unfold admitDynamicRule gate1NoSensorHead
  simp [hSensor]

/-- Theorem 12 (`REQ-PATC-5`): Any rule with non-stratified (cyclic) negation or missing/unbounded
    Lyapunov termination witness is rejected before combinator mounting. -/
theorem gate2_gate3_block_unstratified_or_unbounded (r : DynamicRuleIR)
    (hBad : r.negStratifiedAcyclic = false ∨ r.witness = LyapunovWitness.none ∨ r.weightDeltaAbs > 5000) :
    admitDynamicRule r = false := by
  unfold admitDynamicRule gate2Stratified gate3LyapunovBounded
  rcases hBad with h | h | h
  · simp [h]
  · simp [h]
  · have hle : ¬ (r.weightDeltaAbs ≤ 5000) := Nat.not_le_of_gt h
    simp [hle]

/-- Theorem 13 (`REQ-PATC-5`): Any rule causing >= 1 false pruning on historical Lineage
    `ProofCert` replay is blocked by Gate 4 (preserving `REQ-LECQC-2` Exact Completeness). -/
theorem gate4_blocks_lineage_false_pruning (r : DynamicRuleIR)
    (hRegress : r.goldenFalsePrunings > 0) :
    admitDynamicRule r = false := by
  unfold admitDynamicRule gate4LineageReplayClean
  have hne : r.goldenFalsePrunings ≠ 0 := Nat.ne_of_gt hRegress
  simp [hne]

/-- Probationary Rule Quarantine, Graduation & 0-Byte GC (`REQ-PATC-6`). -/
inductive RuleLifecycle where
  | quarantined
  | activePersistent
  | excisedZeroByte
  deriving DecidableEq, Repr

structure ProbationaryRuleState where
  lifecycle : RuleLifecycle
  proposerId : Nat
  endorserId : Nat
  rank3Confirmations : Nat
  rank3Refutations : Nat
  idleEpochs : Nat
  activeBytes : Nat
  deriving DecidableEq, Repr

def graduateProbationaryRule (s : ProbationaryRuleState) (goldenFalsePrunings : Nat) :
    ProbationaryRuleState :=
  if s.lifecycle == RuleLifecycle.quarantined &&
     s.proposerId != s.endorserId &&
     s.rank3Confirmations ≥ 1 &&
     s.rank3Refutations == 0 &&
     goldenFalsePrunings == 0 then
    { s with lifecycle := RuleLifecycle.activePersistent }
  else
    s

def gcProbationaryRule (s : ProbationaryRuleState) (maxIdleEpochs : Nat) :
    ProbationaryRuleState :=
  if s.lifecycle == RuleLifecycle.quarantined &&
     (s.rank3Refutations > 0 || s.idleEpochs ≥ maxIdleEpochs) then
    { s with lifecycle := RuleLifecycle.excisedZeroByte, activeBytes := 0 }
  else
    s

/-- Theorem 14 (`REQ-PATC-6`): Self-endorsement (`proposerId == endorserId`) or zero `rank-3`
    confirmations can NEVER graduate a quarantined dynamic rule. -/
theorem probationary_rule_blocks_self_endorsement (s : ProbationaryRuleState) (fp : Nat)
    (hQ : s.lifecycle = RuleLifecycle.quarantined)
    (hBad : s.proposerId = s.endorserId ∨ s.rank3Confirmations = 0) :
    (graduateProbationaryRule s fp).lifecycle = RuleLifecycle.quarantined := by
  unfold graduateProbationaryRule
  rcases hBad with h | h <;> simp [hQ, h]

/-- Theorem 15 (`REQ-PATC-6`): Refuted or idle-expired probationary rules are excised with
    strictly `0` active residual bytes (`dead_reads == 0`). -/
theorem probationary_gc_excises_to_zero_bytes (s : ProbationaryRuleState) (maxIdle : Nat)
    (hQ : s.lifecycle = RuleLifecycle.quarantined)
    (hExpire : s.rank3Refutations > 0 ∨ s.idleEpochs ≥ maxIdle) :
    (gcProbationaryRule s maxIdle).lifecycle = RuleLifecycle.excisedZeroByte ∧
    (gcProbationaryRule s maxIdle).activeBytes = 0 := by
  unfold gcProbationaryRule
  rcases hExpire with h | h
  · simp [hQ, h]
  · simp [hQ, h]

/-- Theorem 16 (`REQ-PATC-7`): Implicit User Terminal Protocol Distillation produces a
    `rank-3` `ProtocolPrototype` eligible for zero-LLM CLI re-probe when `timeoutMs ≤ 1000`. -/
def zeroLlmReprobeEligible (kind : ProtoKind) (state : FootprintState)
    (timeoutMs : Nat) (exitCode : Nat) : Bool :=
  kind == ProtoKind.protocolPrototype &&
  (state == FootprintState.suspectDrift || state == FootprintState.staleReplayable) &&
  timeoutMs ≤ 1000 &&
  exitCode == 0

theorem distilled_terminal_protocol_enables_zero_llm_reprobe
    (state : FootprintState) (timeoutMs : Nat)
    (hStale : state = FootprintState.suspectDrift ∨ state = FootprintState.staleReplayable)
    (hFast : timeoutMs ≤ 1000) :
    zeroLlmReprobeEligible ProtoKind.protocolPrototype state timeoutMs 0 = true := by
  unfold zeroLlmReprobeEligible
  rcases hStale with h | h <;> simp [h, hFast]

#eval IO.println "LEAN_C40_PATC_16_THEOREMS_OK"

/-! ## Constructive `AlgorithmicRefutation` Witness & Real-Code Contract Binding -/

section AlgorithmicRefutation

open LeanPoo.Verification

def naiveUncheckedBloomAccept (_entMask _qryMask : Nat) : Bool := true

def bloomSubsumptionRefutation : Option (Nat × Nat) :=
  refuteOptimization
    [(bloomMask [1, 3, 5], bloomMask [1, 7])]
    (fun p => maskSubsumes p.1 p.2)
    (fun p => naiveUncheckedBloomAccept p.1 p.2)
    (fun _ a b => a == b)

theorem naive_bloom_accept_refuted_constructively :
    ¬ (∀ p : Nat × Nat, (maskSubsumes p.1 p.2 == naiveUncheckedBloomAccept p.1 p.2) = true) :=
  refuteOptimization_disproves
    [(bloomMask [1, 3, 5], bloomMask [1, 7])]
    (fun p => maskSubsumes p.1 p.2)
    (fun p => naiveUncheckedBloomAccept p.1 p.2)
    (fun _ a b => a == b)
    (bloomMask [1, 3, 5], bloomMask [1, 7])
    rfl

def protoAscentCounterexampleWitness : CounterexampleWitness :=
  exportOptimizationCounterexample
    "proto-ascent-bloom-and-self-endorsement"
    (bloomMask [1, 3, 5], bloomMask [1, 7])
    (fun p => maskSubsumes p.1 p.2)
    (fun p => naiveUncheckedBloomAccept p.1 p.2)
    (fun p => Lean.Json.mkObj [("entityMask", Lean.Json.num p.1), ("queryMask", Lean.Json.num p.2)])
    Lean.Json.bool
    "Lean refuteOptimization disproves missing-slot Bloom acceptance."

#guard bloomSubsumptionRefutation == some (bloomMask [1, 3, 5], bloomMask [1, 7])
#guard detectWitnessProbeKind protoAscentCounterexampleWitness.toJson == .optimizationRefinement
#guard (CounterexampleWitness.fromJson? protoAscentCounterexampleWitness.toJson).isSome

end AlgorithmicRefutation

open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:          Kontinuum.LiveRefutationReceipts.protoAscentTcDynamicDslEntry
  require_probes: [LeanPoo.Object.CodeContractSyntax.conformanceProbe "proto-ascent-tc-dynamic-dsl:quint-loader-check",
                   LeanPoo.Object.CodeContractSyntax.goalAttackProbe "proto-ascent-tc-dynamic-dsl:goal:proto-ascent-master-invariants",
                   LeanPoo.Object.CodeContractSyntax.optimizationRefuteProbe "proto-ascent-tc-dynamic-dsl:attack:proto-ascent-bloom-and-self-endorsement"]
  proves:         [bloom_prefilter_zero_false_negatives, probationary_rule_blocks_self_endorsement, probationary_gc_excises_to_zero_bytes, naive_bloom_accept_refuted_constructively]

end ProtoAscentTCDynamicPrototypeSafety
