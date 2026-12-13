/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Unbounded Structural & POO Patch-Composition Safety Proof for
Turn-Quiescent Config Governance, Shadow-Isolated Pareto Evolution,
Multi-Wave Serving Pinning, Quiescent-Only Rollback, and Watermark-Guarded
GDN Pool Shrink (`TurnQuiescentConfigAndShadowEvolutionSafety.lean`).

Built directly on `tao3k/lean-poo` (`LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`).

Strict Division of Labor:
  - Lean 4 (this file): UNBOUNDED structural invariants over arbitrary
    multi-wave counts, arbitrary generation histories, arbitrary POO
    configuration patch stacks (`Patch.composeAll`) with dependent slot types
    and formal cold-slot frame preservation (`weightHandle` untouched across
    all hot-reload layers), monotonic `effectiveGen` CAS fencing (preventing
    stale shadow trials from clobbering mid-turn staged operator reloads),
    quiescent-only non-resurrecting rollback, watermark-guarded GDN slot
    retention, and full arbitrary-trace inductive closure (`0 sorry`,
    `0` custom axioms, `-DwarningAsError=true`).
  - Quint (`turn_quiescent_config_shadow_evolution_spec.qnt` +
    `turn_quiescent_config_shadow_evolution_negative_mutants.qnt`):
    BOUNDED adversarial state-space exploration over interleaved multi-wave
    turns, shadow trials, operator reloads, rollbacks, and GDN slot pool
    operations, plus 7 surgical single-fault negative mutants (`[NEG-CAUGHT]`).
-/

import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.TurnQuiescentConfigSafety

open LeanPoo.Proof

/-- Maximum permitted host UMA jitter percentage for Pareto promotion. -/
def maxHostJitterPct : Nat := 15

/-- Maximum GDN pool physical slot ceiling. -/
def maxGdnSlotCap : Nat := 32

/-- Dependent POO configuration prototype slots coupling hot-reloadable policy
    slots with the cold immutable `weightHandle` slot. -/
inductive ConfigSlot where
  | enableThinking
  | projMode
  | gdnTarget
  | weightHandle
  deriving DecidableEq, Repr

abbrev ConfigSlotType : ConfigSlot → Type
  | .enableThinking => Bool
  | .projMode       => Nat
  | .gdnTarget      => Nat
  | .weightHandle   => Nat

abbrev ConfigProtoState := ∀ s : ConfigSlot, ConfigSlotType s
abbrev ConfigPatch := Patch ConfigSlot ConfigSlotType

/-- Immutable materialized snapshot extracted from a `ConfigProtoState`
    (models eager `(force-object ...)` snapshot publication). -/
structure ConfigSnapshot where
  enableThinking : Bool
  projMode : Nat
  gdnTarget : Nat
  weightHandle : Nat
  deriving Repr, DecidableEq

/-- Materialize a `ConfigProtoState` into a forced `ConfigSnapshot`. -/
def snapshotOfProto (o : ConfigProtoState) : ConfigSnapshot :=
  { enableThinking := o .enableThinking
    projMode       := o .projMode
    gdnTarget      := o .gdnTarget
    weightHandle   := o .weightHandle }

/-- Lift a forced `ConfigSnapshot` back into a `ConfigProtoState`. -/
def protoOfSnapshot (c : ConfigSnapshot) : ConfigProtoState
  | .enableThinking => c.enableThinking
  | .projMode       => c.projMode
  | .gdnTarget      => c.gdnTarget
  | .weightHandle   => c.weightHandle

/-- Construct a hot-reload POO `ConfigPatch` whose `frame` proof statically
    forbids touching the cold `.weightHandle` slot. -/
def mkHotConfigPatch (th : Bool) (pm gt : Nat) : ConfigPatch where
  apply o s :=
    match s with
    | .enableThinking => th
    | .projMode       => pm
    | .gdnTarget      => gt
    | .weightHandle   => o .weightHandle
  touched := [.enableThinking, .projMode, .gdnTarget]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

/-- Helper: `Patch.composeAll` on a cons list applies head then tail via `LeanPoo.Proof.Batch`. -/
theorem patch_composeAll_cons_apply {Slot : Type} {Val : Slot → Type} [DecidableEq Slot]
    (p : Patch Slot Val) (rest : List (Patch Slot Val)) (o : ∀ s, Val s) :
    (Patch.composeAll (p :: rest)).apply o = (Patch.composeAll rest).apply (p.apply o) := by
  have hFold := append_composeAll (⟨o, []⟩ : ProofObject Slot Val) (p :: rest)
  have ha : (append (⟨o, []⟩ : ProofObject Slot Val) (Patch.composeAll (p :: rest))).state =
            ((p :: rest).foldl append ⟨o, []⟩).state :=
    congrArg ProofObject.state hFold
  have hb := append_composeAll (append (⟨o, []⟩ : ProofObject Slot Val) p) rest
  have hc : (append (append (⟨o, []⟩ : ProofObject Slot Val) p) (Patch.composeAll rest)).state =
            (rest.foldl append (append ⟨o, []⟩ p)).state :=
    congrArg ProofObject.state hb
  simpa [append] using ha.trans hc.symm

/-- Theorem 1 (Unbounded `LeanPoo.Proof.Patch` Cold-Slot Framing):
    Composing ANY arbitrary sequence of hot-reload POO patches (JSON, Scheme,
    Evolution, UserCase layers) that omit `.weightHandle` from `touched` strictly
    preserves `.weightHandle` without reloading weights. -/
theorem hot_patch_batch_preserves_cold_weight_handle
    (ps : List ConfigPatch)
    (hCold : ∀ p ∈ ps, ConfigSlot.weightHandle ∉ p.touched)
    (o : ConfigProtoState) :
    (Patch.composeAll ps).apply o .weightHandle = o .weightHandle := by
  induction ps generalizing o with
  | nil => rfl
  | cons p rest ih =>
    have hpCold : ConfigSlot.weightHandle ∉ p.touched := hCold p (by simp)
    have hRestCold : ∀ q ∈ rest, ConfigSlot.weightHandle ∉ q.touched :=
      fun q hq => hCold q (by simp [hq])
    have hpFrame : p.apply o .weightHandle = o .weightHandle := p.frame o .weightHandle hpCold
    rw [patch_composeAll_cons_apply, ih hRestCold (p.apply o), hpFrame]

/-- Clamp a requested GDN slot limit to `[1, physCap]`. -/
def clampSoftLimit (req physCap : Nat) : Nat :=
  if req == 0 then 1 else min req physCap

/-- Unified cross-plane governance state with true structural invariants
    (zero constant-zero tautological counters). -/
structure GovState where
  -- Authoritative active configuration & non-resurrecting rollback history
  liveGen : Nat
  liveCfg : ConfigSnapshot
  history : List ConfigSnapshot
  -- Shadow-isolated Pareto evolution state (CAS-fenced on `effectiveGen`)
  shadowActive : Bool
  shadowBaseGen : Nat
  shadowVerified : Bool
  shadowJitterPct : Nat
  shadowParetoGain : Bool
  -- Watermark-guarded GDN multi-slot pool
  physSlotCap : Nat
  softSlotLimit : Nat
  pinnedMask : Nat
  -- Multi-wave turn-quiescent policy fence
  pinnedWaves : Nat
  turnActive : Bool
  thinkOpen : Bool
  stagedToolMask : Nat
  pinnedTurnGen : Nat
  pinnedTurnCfg : ConfigSnapshot
  hasPending : Bool
  pendingGen : Nat
  pendingCfg : ConfigSnapshot
  pendingFromOperator : Bool
  deriving Repr, DecidableEq

/-- Canonical monotonic target generation across active and mid-turn staged state.
    Every operator reload and shadow promotion strictly advances `effectiveGen`. -/
def effectiveGen (s : GovState) : Nat :=
  if s.hasPending then s.pendingGen else s.liveGen

/-- Initial clean quiescent state. -/
def initState (physCap : Nat) (initWeight : Nat) : GovState :=
  let cap := if physCap == 0 then 1 else min physCap maxGdnSlotCap
  let cfg0 : ConfigSnapshot :=
    { enableThinking := true, projMode := 1, gdnTarget := cap, weightHandle := initWeight }
  { liveGen := 1
    liveCfg := cfg0
    history := []
    shadowActive := false
    shadowBaseGen := 0
    shadowVerified := false
    shadowJitterPct := 0
    shadowParetoGain := false
    physSlotCap := cap
    softSlotLimit := cap
    pinnedMask := 0
    pinnedWaves := 0
    turnActive := false
    thinkOpen := false
    stagedToolMask := 0
    pinnedTurnGen := 1
    pinnedTurnCfg := cfg0
    hasPending := false
    pendingGen := 0
    pendingCfg := cfg0
    pendingFromOperator := false }

/-- Every pinned bit in `mask` lies strictly within `[0, physCap)`. -/
def pinnedWithinPhys (mask physCap : Nat) : Prop :=
  ∀ s : Nat, mask.testBit s = true → s < physCap

/-- True Structural Joint Cross-Plane Invariant (zero tautological counters):
    1. Cold weight handle is preserved across live, pending, and every history snapshot.
    2. `liveGen >= 1`, and any staged `pendingGen` strictly exceeds `liveGen`.
    3. Physical and soft GDN limits satisfy `1 <= softSlotLimit <= physSlotCap <= maxGdnSlotCap`.
    4. Every pinned GDN slot lies within `[0, physSlotCap)`.
    5. Exact multi-wave / turn-fence synchronization (`turnActive = true ↔ 0 < pinnedWaves`).
    6. Zero mid-turn tear: whenever a turn is active, `pinnedTurnGen = liveGen` and
       `pinnedTurnCfg = liveCfg`.
    7. Quiescent cleanliness: when no turn is active, `<think>` is closed, no staged
       tools remain, and no pending update lingers uncommitted. -/
def inv (s : GovState) (origWeight : Nat) : Prop :=
  s.liveCfg.weightHandle = origWeight ∧
  (s.hasPending = true → s.pendingCfg.weightHandle = origWeight) ∧
  (∀ h ∈ s.history, h.weightHandle = origWeight) ∧
  1 ≤ s.liveGen ∧
  (s.hasPending = true → s.liveGen < s.pendingGen) ∧
  1 ≤ s.physSlotCap ∧
  s.physSlotCap ≤ maxGdnSlotCap ∧
  1 ≤ s.softSlotLimit ∧
  s.softSlotLimit ≤ s.physSlotCap ∧
  pinnedWithinPhys s.pinnedMask s.physSlotCap ∧
  (s.turnActive = true ↔ 0 < s.pinnedWaves) ∧
  (s.turnActive = true → s.pinnedTurnGen = s.liveGen ∧ s.pinnedTurnCfg = s.liveCfg) ∧
  (s.turnActive = false → s.thinkOpen = false ∧ s.stagedToolMask = 0 ∧ s.hasPending = false)

/-- Action 1: Open a new serving wave/turn.
    On `0 -> 1` transition, opens the turn fence, pins `(liveGen, liveCfg)`, and
    initializes `thinkOpen := liveCfg.enableThinking`.
    On overlapping `k -> k + 1` waves (`k >= 1`), increments `pinnedWaves` without
    perturbing `<think>` or the pinned policy snapshot. -/
def openTurn (s : GovState) : GovState :=
  if s.turnActive then
    { s with pinnedWaves := s.pinnedWaves + 1 }
  else
    { s with
      pinnedWaves := 1
      turnActive := true
      thinkOpen := s.liveCfg.enableThinking
      stagedToolMask := 0
      pinnedTurnGen := s.liveGen
      pinnedTurnCfg := s.liveCfg }

/-- Action 2: Stage a speculative external tool during an active turn. -/
def stageToolInTurn (s : GovState) (toolBit : Nat) : GovState :=
  if !s.turnActive then s
  else { s with stagedToolMask := s.stagedToolMask ||| (1 <<< toolBit) }

/-- Action 3: Close `<think>` during an active turn. -/
def closeThinkInTurn (s : GovState) : GovState :=
  if !s.turnActive then s
  else { s with thinkOpen := false }

/-- Action 4: Close one pinned serving wave.
    - If `pinnedWaves > 1`: decrements `pinnedWaves` while leaving the turn active
      and `<think>` intact for the remaining concurrent waves.
    - If `pinnedWaves = 1`: refuses fail-closed while `thinkOpen = true`; otherwise
      reaches exact quiescence and atomically commits any staged `pending` snapshot. -/
def closeTurnWave (s : GovState) : GovState :=
  if !s.turnActive then s
  else if s.pinnedWaves > 1 then
    { s with pinnedWaves := s.pinnedWaves - 1 }
  else if s.thinkOpen then
    s
  else
    let sClosed :=
      { s with
        pinnedWaves := 0
        turnActive := false
        stagedToolMask := 0 }
    if sClosed.hasPending then
      let newSoft := clampSoftLimit sClosed.pendingCfg.gdnTarget sClosed.physSlotCap
      let committedCfg := { sClosed.pendingCfg with gdnTarget := newSoft }
      { sClosed with
        history := sClosed.liveCfg :: sClosed.history
        liveGen := sClosed.pendingGen
        liveCfg := committedCfg
        softSlotLimit := newSoft
        pinnedTurnGen := sClosed.pendingGen
        pinnedTurnCfg := committedCfg
        hasPending := false
        pendingFromOperator := false }
    else sClosed

/-- Internal helper: apply a validated `ConfigSnapshot` reload, tagging whether it
    originated from an operator (`fromOp = true`) or a shadow promotion (`fromOp = false`).
    Always computes `nextGen := effectiveGen s + 1` so staged reloads are strictly
    monotone and detectable by concurrent shadow trials. -/
def applyConfigReload (s : GovState) (cfg : ConfigSnapshot) (fromOp : Bool) : GovState :=
  let nextGen := effectiveGen s + 1
  let clamped := clampSoftLimit cfg.gdnTarget s.physSlotCap
  let normCfg : ConfigSnapshot := { cfg with gdnTarget := clamped }
  if s.turnActive then
    { s with
      pendingGen := nextGen
      pendingCfg := normCfg
      hasPending := true
      pendingFromOperator := fromOp }
  else
    { s with
      history := s.liveCfg :: s.history
      liveGen := nextGen
      liveCfg := normCfg
      softSlotLimit := clamped
      pinnedTurnGen := nextGen
      pinnedTurnCfg := normCfg
      hasPending := false
      pendingFromOperator := false }

/-- Action 5: Operator configuration hot-reload via `LeanPoo.Proof.Patch`. -/
def operatorHotReload (s : GovState) (newThinking : Bool) (newProjMode newGdnTarget : Nat) : GovState :=
  let p := mkHotConfigPatch newThinking newProjMode newGdnTarget
  let nextCfg := snapshotOfProto (p.apply (protoOfSnapshot s.liveCfg))
  applyConfigReload s nextCfg true

/-- Action 6: Apply an arbitrary `List ConfigPatch` via `LeanPoo.Proof.Patch.composeAll`. -/
def applyPooPatchBatch (s : GovState) (patches : List ConfigPatch) : GovState :=
  let composed := Patch.composeAll patches
  let nextCfg := snapshotOfProto (composed.apply (protoOfSnapshot s.liveCfg))
  applyConfigReload s nextCfg true

/-- Action 7: Begin an isolated shadow evolution trial fenced to `effectiveGen s`.
    Never mutates `live*` or `pending*` state. -/
def beginShadowTrial (s : GovState) (verified : Bool) (jitterPct : Nat) (paretoGain : Bool) : GovState :=
  { s with
    shadowActive := true
    shadowBaseGen := effectiveGen s
    shadowVerified := verified
    shadowJitterPct := jitterPct
    shadowParetoGain := paretoGain }

/-- Action 8: Finalize a shadow evolution trial with CAS against `effectiveGen s`.
    Rejects fail-closed on unverified candidate, `jitterPct > maxHostJitterPct`,
    non-improving Pareto score, OR any concurrent reload (quiescent OR mid-turn staged)
    that advanced `effectiveGen s` beyond `shadowBaseGen`. -/
def finalizeShadowTrial (s : GovState) (candThinking : Bool) (candProjMode candGdnTarget : Nat) : GovState :=
  if !s.shadowActive then s
  else
    let admissible :=
      s.shadowVerified &&
      decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
      s.shadowParetoGain &&
      decide (s.shadowBaseGen == effectiveGen s)
    let cleared := { s with shadowActive := false }
    if admissible then
      let p := mkHotConfigPatch candThinking candProjMode candGdnTarget
      let nextCfg := snapshotOfProto (p.apply (protoOfSnapshot cleared.liveCfg))
      applyConfigReload cleared nextCfg false
    else
      cleared

/-- Action 9: Quiescent-only, non-resurrecting monotonic rollback.
    Refuses fail-closed whenever a turn or pinned wave is active (`turnActive = true`),
    `<think>` is open, a pending update is staged, or `history` is empty.
    Pops the prior snapshot without re-pushing the discarded head, and strictly
    advances `liveGen := effectiveGen s + 1`. -/
def rollbackQuiescent (s : GovState) : GovState :=
  if s.turnActive || s.thinkOpen || s.hasPending then s
  else
    match s.history with
    | [] => s
    | prev :: rest =>
      let nextGen := effectiveGen s + 1
      let clamped := clampSoftLimit prev.gdnTarget s.physSlotCap
      let restored : ConfigSnapshot := { prev with gdnTarget := clamped }
      { s with
        history := rest
        liveGen := nextGen
        liveCfg := restored
        softSlotLimit := clamped
        pinnedTurnGen := nextGen
        pinnedTurnCfg := restored
        hasPending := false
        pendingFromOperator := false }

/-- Action 10: Allocate & pin a GDN slot strictly below `softSlotLimit`,
    refusing fail-closed if the slot is already pinned. -/
def allocGdnSlot (s : GovState) (slot : Nat) : GovState :=
  if slot < s.softSlotLimit && !(s.pinnedMask.testBit slot) then
    { s with pinnedMask := s.pinnedMask ||| (1 <<< slot) }
  else s

/-- Action 11: Release a pinned GDN slot (including draining slots `>= softSlotLimit`). -/
def releaseGdnSlot (s : GovState) (slot : Nat) : GovState :=
  { s with pinnedMask := s.pinnedMask &&& (s.pinnedMask ^^^ (1 <<< slot)) }

/-- Unified transition relation across all 11 governance actions.
    `patchBatch` carries the formal cold-slot framing obligation `hCold`. -/
inductive Step : GovState → GovState → Prop where
  | openTurn (s : GovState) : Step s (openTurn s)
  | stageTool (s : GovState) (b : Nat) : Step s (stageToolInTurn s b)
  | closeThink (s : GovState) : Step s (closeThinkInTurn s)
  | closeWave (s : GovState) : Step s (closeTurnWave s)
  | hotReload (s : GovState) (th : Bool) (pm gt : Nat) : Step s (operatorHotReload s th pm gt)
  | patchBatch (s : GovState) (ps : List ConfigPatch)
      (hCold : ∀ p ∈ ps, ConfigSlot.weightHandle ∉ p.touched) : Step s (applyPooPatchBatch s ps)
  | beginShadow (s : GovState) (v : Bool) (j : Nat) (pg : Bool) : Step s (beginShadowTrial s v j pg)
  | finalizeShadow (s : GovState) (th : Bool) (pm gt : Nat) : Step s (finalizeShadowTrial s th pm gt)
  | rollback (s : GovState) : Step s (rollbackQuiescent s)
  | allocGdn (s : GovState) (slot : Nat) : Step s (allocGdnSlot s slot)
  | releaseGdn (s : GovState) (slot : Nat) : Step s (releaseGdnSlot s slot)

/-- Helper lemma: `clampSoftLimit` always lies within `[1, physCap]` when `1 <= physCap`. -/
theorem clamp_soft_limit_bounds (req physCap : Nat) (hCap : 1 ≤ physCap) :
    1 ≤ clampSoftLimit req physCap ∧ clampSoftLimit req physCap ≤ physCap := by
  unfold clampSoftLimit
  by_cases h0 : req = 0
  · subst h0
    simp [hCap]
  · have hNe : (req == 0) = false := by simp [h0]
    rw [hNe]
    simp only [Bool.false_eq_true, ↓reduceIte]
    constructor
    · exact Nat.le_min.mpr ⟨Nat.pos_of_ne_zero h0, hCap⟩
    · exact Nat.min_le_right req physCap

/-- Helper lemma: Under `inv`, `liveGen <= effectiveGen`. -/
theorem effective_gen_ge_live_gen (s : GovState) (origW : Nat) (hInv : inv s origW) :
    s.liveGen ≤ effectiveGen s := by
  rcases hInv with ⟨_, _, _, _, hPendGt, _, _, _, _, _, _, _, _⟩
  unfold effectiveGen
  cases hp : s.hasPending
  · simp
  · simp only [↓reduceIte]
    exact Nat.le_of_lt (hPendGt hp)

/-- Theorem 2: Initial state satisfies the full structural joint invariant. -/
theorem init_satisfies_inv (physCap initWeight : Nat) :
    inv (initState physCap initWeight) initWeight := by
  unfold inv initState pinnedWithinPhys
  by_cases h0 : physCap = 0
  · subst h0
    simp [maxGdnSlotCap]
  · have hNe : (physCap == 0) = false := by simp [h0]
    simp [hNe, maxGdnSlotCap]
    have hMin1 : 1 ≤ min physCap 32 := Nat.le_min.mpr ⟨Nat.pos_of_ne_zero h0, by decide⟩
    exact ⟨hMin1, Nat.min_le_right physCap 32, hMin1⟩

/-- Theorem 3: `applyConfigReload` always strictly advances `effectiveGen`. -/
theorem operator_reload_strictly_advances_effective_gen
    (s : GovState) (cfg : ConfigSnapshot) (fromOp : Bool) :
    effectiveGen s < effectiveGen (applyConfigReload s cfg fromOp) := by
  unfold applyConfigReload effectiveGen
  cases ht : s.turnActive
  · simp
  · simp

/-- Theorem 4: A shadow trial started before a mid-turn operator reload can NEVER
    clobber the operator's staged pending configuration (CAS against `effectiveGen`). -/
theorem stale_shadow_cannot_clobber_midturn_operator_pending
    (s : GovState) (v : Bool) (j : Nat) (pg : Bool)
    (opTh : Bool) (opPm opGt : Nat)
    (shTh : Bool) (shPm shGt : Nat)
    (hTurn : s.turnActive = true) :
    let s1 := beginShadowTrial s v j pg
    let s2 := operatorHotReload s1 opTh opPm opGt
    let s3 := finalizeShadowTrial s2 shTh shPm shGt
    s3.hasPending = true ∧
    s3.pendingCfg = s2.pendingCfg ∧
    s3.pendingGen = s2.pendingGen ∧
    s3.pendingFromOperator = true ∧
    s3.shadowActive = false := by
  let s1 := beginShadowTrial s v j pg
  let s2 := operatorHotReload s1 opTh opPm opGt
  have hEffEq : effectiveGen s1 = effectiveGen s := rfl
  have hLt : effectiveGen s < effectiveGen s2 := by
    rw [← hEffEq]
    exact operator_reload_strictly_advances_effective_gen
            s1
            (snapshotOfProto ((mkHotConfigPatch opTh opPm opGt).apply (protoOfSnapshot s1.liveCfg)))
            true
  have hNe : (effectiveGen s == effectiveGen s2) = false :=
    beq_false_of_ne (Nat.ne_of_lt hLt)
  have hAct : s2.shadowActive = true := by
    simp [s2, s1, operatorHotReload, applyConfigReload, beginShadowTrial, hTurn]
  have hBase : s2.shadowBaseGen = effectiveGen s := by
    simp [s2, s1, operatorHotReload, applyConfigReload, beginShadowTrial, hTurn]
  have hS3 : finalizeShadowTrial s2 shTh shPm shGt = { s2 with shadowActive := false } := by
    unfold finalizeShadowTrial
    rw [hAct, hBase, hNe]
    simp
  change (finalizeShadowTrial s2 shTh shPm shGt).hasPending = true ∧
         (finalizeShadowTrial s2 shTh shPm shGt).pendingCfg = s2.pendingCfg ∧
         (finalizeShadowTrial s2 shTh shPm shGt).pendingGen = s2.pendingGen ∧
         (finalizeShadowTrial s2 shTh shPm shGt).pendingFromOperator = true ∧
         (finalizeShadowTrial s2 shTh shPm shGt).shadowActive = false
  rw [hS3]
  simp [s2, s1, operatorHotReload, applyConfigReload, beginShadowTrial, hTurn]

/-- Theorem 5: Quiescent-only rollback refuses fail-closed whenever a turn is active,
    preserving both the active turn's pinned snapshot and any staged pending update. -/
theorem rollback_refused_while_turn_active
    (s : GovState) (hTurn : s.turnActive = true) :
    rollbackQuiescent s = s := by
  simp [rollbackQuiescent, hTurn]

/-- Theorem 6: When quiescent with non-empty history, rollback strictly advances
    `liveGen`, pops the history head (non-resurrecting), preserves `weightHandle`,
    and never mutates `pinnedMask`. -/
theorem rollback_strictly_monotone_and_non_resurrecting
    (s : GovState) (prev : ConfigSnapshot) (rest : List ConfigSnapshot)
    (hTurn : s.turnActive = false) (hThink : s.thinkOpen = false)
    (hPend : s.hasPending = false) (hHist : s.history = prev :: rest) :
    let s' := rollbackQuiescent s
    s'.liveGen = s.liveGen + 1 ∧
    s'.history = rest ∧
    s'.liveCfg.weightHandle = prev.weightHandle ∧
    s'.pinnedMask = s.pinnedMask := by
  simp [rollbackQuiescent, effectiveGen, hTurn, hThink, hPend, hHist]

/-- Theorem 7: Closing one wave while another concurrent wave remains pinned
    (`pinnedWaves > 1`) decrements `pinnedWaves` without closing `<think>` or
    tearing `liveGen`/`liveCfg`. -/
theorem multi_wave_close_preserves_think_and_active_turn
    (s : GovState) (hTurn : s.turnActive = true) (hMulti : s.pinnedWaves > 1) :
    let s' := closeTurnWave s
    s'.pinnedWaves = s.pinnedWaves - 1 ∧
    s'.turnActive = true ∧
    s'.thinkOpen = s.thinkOpen ∧
    s'.liveGen = s.liveGen ∧
    s'.liveCfg = s.liveCfg := by
  simp [closeTurnWave, hTurn, hMulti]

/-- Theorem 8: Closing the final wave while `<think>` is open refuses fail-closed. -/
theorem close_final_wave_refused_while_think_open
    (s : GovState) (hTurn : s.turnActive = true)
    (hOne : s.pinnedWaves = 1) (hThink : s.thinkOpen = true) :
    closeTurnWave s = s := by
  simp [closeTurnWave, hTurn, hOne, hThink]

/-- Theorem 9: Shrinking `gdnTarget` via hot-reload NEVER clears any pinned GDN bit. -/
theorem hot_reload_shrink_preserves_all_pinned_gdn_slots
    (s : GovState) (th : Bool) (pm newTarget slot : Nat) :
    (operatorHotReload s th pm newTarget).pinnedMask.testBit slot = s.pinnedMask.testBit slot := by
  unfold operatorHotReload applyConfigReload
  cases ht : s.turnActive <;> simp

/-- Theorem 10: Mid-turn hot-reload NEVER tears the active turn's pinned generation or config. -/
theorem mid_turn_hot_reload_never_tears_pinned_policy
    (s : GovState) (th : Bool) (pm gt : Nat) (hTurn : s.turnActive = true) :
    let s' := operatorHotReload s th pm gt
    s'.liveGen = s.liveGen ∧
    s'.liveCfg = s.liveCfg ∧
    s'.pinnedTurnGen = s.pinnedTurnGen ∧
    s'.pinnedTurnCfg = s.pinnedTurnCfg ∧
    s'.hasPending = true := by
  simp [operatorHotReload, applyConfigReload, hTurn]

/-- Theorem 11: Finalizing an unsafe or stale-base-gen shadow trial leaves
    `liveGen`, `liveCfg`, `hasPending`, and `pendingCfg` completely untouched. -/
theorem shadow_trial_rejects_unsafe_or_stale_effective_gen
    (s : GovState) (th : Bool) (pm gt : Nat)
    (hReject : s.shadowVerified = false ∨ s.shadowJitterPct > maxHostJitterPct ∨
               s.shadowParetoGain = false ∨ s.shadowBaseGen ≠ effectiveGen s) :
    let s' := finalizeShadowTrial s th pm gt
    s'.liveGen = s.liveGen ∧
    s'.liveCfg = s.liveCfg ∧
    s'.hasPending = s.hasPending ∧
    s'.pendingCfg = s.pendingCfg := by
  unfold finalizeShadowTrial
  by_cases hAct : s.shadowActive
  · have hNotAdm :
        (s.shadowVerified &&
         decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
         s.shadowParetoGain &&
         decide (s.shadowBaseGen == effectiveGen s)) = false := by
      rcases hReject with hV | hJ | hP | hG
      · simp [hV]
      · have hLe : ¬(s.shadowJitterPct ≤ maxHostJitterPct) := Nat.not_le.mpr hJ
        simp [hLe]
      · simp [hP]
      · have hEq : (s.shadowBaseGen == effectiveGen s) = false := beq_false_of_ne hG
        simp [hEq]
    simp only [hAct, Bool.not_true, Bool.false_eq_true, ↓reduceIte, hNotAdm]
    exact ⟨trivial, trivial, trivial, trivial⟩
  · simp [hAct]

/-- Helper lemma: `applyConfigReload` preserves the full structural invariant `inv`
    whenever `cfg.weightHandle = origW`. -/
theorem apply_config_reload_preserves_inv
    (s : GovState) (origW : Nat) (cfg : ConfigSnapshot) (fromOp : Bool)
    (hInv : inv s origW) (hCfgW : cfg.weightHandle = origW) :
    inv (applyConfigReload s cfg fromOp) origW := by
  have hEffGe : s.liveGen ≤ effectiveGen s := effective_gen_ge_live_gen s origW hInv
  rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  unfold applyConfigReload
  cases ht : s.turnActive
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hB := clamp_soft_limit_bounds cfg.gdnTarget s.physSlotCap hcap1
    have hNext1 : 1 ≤ effectiveGen s + 1 := Nat.succ_le_succ (Nat.zero_le _)
    have hQ := hquiesc ht
    refine ⟨hCfgW, ?_, ?_, hNext1, ?_, hcap1, hcapM, hB.1, hB.2, hpin, ?_, ?_, ?_⟩
    · intro hF; exact Bool.noConfusion hF
    · intro h hm
      simp only [List.mem_cons] at hm
      rcases hm with rfl | hrest
      · exact hw
      · exact hhistW h hrest
    · intro hF; exact Bool.noConfusion hF
    · simpa [ht] using hsync
    · intro hF; exact Bool.noConfusion hF
    · intro _; exact ⟨hQ.1, hQ.2.1, rfl⟩
  · simp only [↓reduceIte]
    refine ⟨hw, ?_, hhistW, hgen1, ?_, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
    · intro _; exact hCfgW
    · intro _; exact Nat.lt_succ_of_le hEffGe
    · simpa [ht] using hsync
    · intro _; exact hmid ht
    · intro hF; exact Bool.noConfusion hF

/-- Theorem 12: Composing an arbitrary `List ConfigPatch` (with cold-slot framing)
    via `LeanPoo.Proof.Patch.composeAll` preserves the full structural invariant `inv`. -/
theorem poo_patch_batch_preserves_inv
    (s : GovState) (origW : Nat) (ps : List ConfigPatch)
    (hCold : ∀ p ∈ ps, ConfigSlot.weightHandle ∉ p.touched)
    (hInv : inv s origW) :
    inv (applyPooPatchBatch s ps) origW := by
  have hw : s.liveCfg.weightHandle = origW := hInv.1
  have hCfgW : (snapshotOfProto ((Patch.composeAll ps).apply (protoOfSnapshot s.liveCfg))).weightHandle = origW := by
    simp only [snapshotOfProto]
    rw [hot_patch_batch_preserves_cold_weight_handle ps hCold (protoOfSnapshot s.liveCfg)]
    exact hw
  exact apply_config_reload_preserves_inv s origW _ true hInv hCfgW

/-- Theorem 13: Allocating a GDN slot preserves `inv` and strictly enforces
    `slot < softSlotLimit <= physSlotCap`. -/
theorem alloc_gdn_slot_preserves_inv
    (s : GovState) (origW slot : Nat) (hInv : inv s origW) :
    inv (allocGdnSlot s slot) origW := by
  rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  unfold allocGdnSlot
  by_cases hAdmit : slot < s.softSlotLimit ∧ ¬(s.pinnedMask.testBit slot = true)
  · have hCond : (decide (slot < s.softSlotLimit) && !s.pinnedMask.testBit slot) = true := by
      simp [hAdmit.1, hAdmit.2]
    rw [hCond]
    simp only [↓reduceIte]
    refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, ?_, hsync, hmid, hquiesc⟩
    intro k hk
    rw [Nat.testBit_or] at hk
    cases hOr : s.pinnedMask.testBit k
    · simp [hOr] at hk
      have h1 : slot ≤ k := hk.1
      have h2 : Nat.testBit 1 (k - slot) = true := hk.2
      have hSub : k - slot = 0 := by
        cases hSubVal : k - slot with
        | zero => rfl
        | succ m =>
          rw [hSubVal] at h2
          simp [Nat.testBit_succ] at h2
      have hEq : k = slot := Nat.le_antisymm (Nat.sub_eq_zero_iff_le.mp hSub) h1
      subst hEq
      exact Nat.lt_of_lt_of_le hAdmit.1 hsoftC
    · exact hpin k hOr
  · have hCond : (decide (slot < s.softSlotLimit) && !s.pinnedMask.testBit slot) = false := by
      by_cases h1 : slot < s.softSlotLimit
      · cases h2 : s.pinnedMask.testBit slot
        · exfalso; exact hAdmit ⟨h1, by simp [h2]⟩
        · simp [h1]
      · simp [h1]
    rw [hCond]
    simp only [Bool.false_eq_true, ↓reduceIte]
    exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩

/-- Theorem 14: Every single governance step preserves the full structural invariant `inv`. -/
theorem step_preserves_inv (s s' : GovState) (origW : Nat)
    (hInv : inv s origW) (hStep : Step s s') : inv s' origW := by
  cases hStep with
  | openTurn =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold openTurn
    cases ht : s.turnActive
    · simp only [Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simp
      · intro _; exact ⟨rfl, rfl⟩
      · intro hF; exact Bool.noConfusion hF
    · simp only [↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simp
      · intro _; exact hmid ht
      · intro hF; exact Bool.noConfusion hF
  | stageTool b =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold stageToolInTurn
    cases ht : s.turnActive
    · simp only [Bool.not_false, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simpa [ht] using hsync
      · intro _; exact hmid ht
      · intro hF; exact Bool.noConfusion hF
  | closeThink =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold closeThinkInTurn
    cases ht : s.turnActive
    · simp only [Bool.not_false, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simpa [ht] using hsync
      · intro _; exact hmid ht
      · intro hF; exact Bool.noConfusion hF
  | closeWave =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold closeTurnWave
    cases ht : s.turnActive
    · simp only [Bool.not_false, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      by_cases hMulti : s.pinnedWaves > 1
      · simp only [hMulti, ↓reduceIte]
        refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
        · have hPos : 0 < s.pinnedWaves - 1 := Nat.sub_pos_of_lt hMulti
          simp [hPos]
        · intro _; exact hmid ht
        · intro hF; exact Bool.noConfusion hF
      · simp only [hMulti, ↓reduceIte]
        cases hTo : s.thinkOpen
        · simp only [Bool.false_eq_true, ↓reduceIte]
          cases hPend : s.hasPending
          · simp only [Bool.false_eq_true, ↓reduceIte]
            refine ⟨hw, ?_, hhistW, hgen1, ?_, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
            · intro hF; exact Bool.noConfusion hF
            · intro hF; exact Bool.noConfusion hF
            · simp
            · intro hF; exact Bool.noConfusion hF
            · intro _; exact ⟨rfl, rfl, rfl⟩
          · simp only [↓reduceIte]
            have hB := clamp_soft_limit_bounds s.pendingCfg.gdnTarget s.physSlotCap hcap1
            have hP1 : 1 ≤ s.pendingGen := Nat.le_trans hgen1 (Nat.le_of_lt (hpendGt hPend))
            refine ⟨hpw hPend, ?_, ?_, hP1, ?_, hcap1, hcapM, hB.1, hB.2, hpin, ?_, ?_, ?_⟩
            · intro hF; exact Bool.noConfusion hF
            · intro h hm
              simp only [List.mem_cons] at hm
              rcases hm with rfl | hrest
              · exact hw
              · exact hhistW h hrest
            · intro hF; exact Bool.noConfusion hF
            · simp
            · intro hF; exact Bool.noConfusion hF
            · intro _; exact ⟨rfl, rfl, rfl⟩
        · simp only [↓reduceIte]
          exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  | hotReload th pm gt =>
    exact apply_config_reload_preserves_inv s origW _ true hInv hInv.1
  | patchBatch ps hCold =>
    exact poo_patch_batch_preserves_inv s origW ps hCold hInv
  | beginShadow v j pg =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  | finalizeShadow th pm gt =>
    unfold finalizeShadowTrial
    by_cases hAct : s.shadowActive
    · simp only [hAct, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      by_cases hAdm :
          (s.shadowVerified &&
           decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
           s.shadowParetoGain &&
           decide (s.shadowBaseGen == effectiveGen s)) = true
      · simp only [hAdm, ↓reduceIte]
        have hCleared : inv { s with shadowActive := false } origW := by
          rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
          exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
        exact apply_config_reload_preserves_inv { s with shadowActive := false } origW _ false hCleared hInv.1
      · simp only [hAdm, Bool.false_eq_true, ↓reduceIte]
        rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
        exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [hAct, Bool.not_false, ↓reduceIte]
      exact hInv
  | rollback =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold rollbackQuiescent
    cases ht : s.turnActive
    · cases hTo : s.thinkOpen
      · cases hPend : s.hasPending
        · simp only [Bool.or_self, Bool.false_eq_true, ↓reduceIte]
          cases hHist : s.history with
          | nil =>
            exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
          | cons prev rest =>
            have hB := clamp_soft_limit_bounds prev.gdnTarget s.physSlotCap hcap1
            have hNext1 : 1 ≤ effectiveGen s + 1 := Nat.succ_le_succ (Nat.zero_le _)
            have hPrevW : prev.weightHandle = origW := hhistW prev (by simp [hHist])
            have hRestW : ∀ h ∈ rest, h.weightHandle = origW := fun h hh => hhistW h (by simp [hHist, hh])
            refine ⟨hPrevW, ?_, hRestW, hNext1, ?_, hcap1, hcapM, hB.1, hB.2, hpin, ?_, ?_, ?_⟩
            · intro hF; exact Bool.noConfusion hF
            · intro hF; exact Bool.noConfusion hF
            · simpa [ht] using hsync
            · intro hF; exact Bool.noConfusion hF
            · intro _; exact ⟨rfl, (hquiesc ht).2.1, rfl⟩
        · simp only [Bool.or_true, ↓reduceIte]
          exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
      · simp only [Bool.false_or, Bool.true_or, ↓reduceIte]
        exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.true_or, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  | allocGdn slot =>
    exact alloc_gdn_slot_preserves_inv s origW slot hInv
  | releaseGdn slot =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold releaseGdnSlot
    refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, ?_, hsync, hmid, hquiesc⟩
    intro k hk
    rw [Nat.testBit_and] at hk
    simp only [Bool.and_eq_true] at hk
    exact hpin k hk.1

/-- Reflexive-transitive closure of `Step`. -/
inductive Reachable : GovState → GovState → Prop where
  | refl (s : GovState) : Reachable s s
  | trans {a b c : GovState} : Step a b → Reachable b c → Reachable a c

/-- Theorem 15: Unbounded arbitrary-trace inductive closure across all 11 governance actions. -/
theorem arbitrary_trace_preserves_inv (physCap initWeight : Nat) (s : GovState)
    (hReach : Reachable (initState physCap initWeight) s) :
    inv s initWeight := by
  have hAux : ∀ a b, Reachable a b → inv a initWeight → inv b initWeight := by
    intro a b hr
    induction hr with
    | refl _ => intro ha; exact ha
    | trans hStep _ ih => intro ha; exact ih (step_preserves_inv _ _ initWeight ha hStep)
  exact hAux _ _ hReach (init_satisfies_inv physCap initWeight)

end Kontinuum.TurnQuiescentConfigSafety
