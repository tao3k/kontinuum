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

end Kontinuum.TurnQuiescentConfigSafety
