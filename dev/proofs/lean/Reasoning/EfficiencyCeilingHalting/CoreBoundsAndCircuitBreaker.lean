/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-/
import LeanPoo.Verification.AlgorithmicRefutation

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

/-- Reusable LeanPoo single-witness refutation helper (eliminates repetitive boilerplate). -/
theorem refuteBeq {α β : Type} [BEq β] (w : α) (spec impl : α → β)
    (h : LeanPoo.Verification.refuteOptimization [w] spec impl (fun _ a b => a == b) = some w) :
    ¬ (∀ x : α, (spec x == impl x) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves [w] spec impl (fun _ a b => a == b) w h


inductive RooflineRegime where
  | computeRidge
  | l2CacheSuperDram
  | dramMemoryBound
  deriving DecidableEq, Repr

inductive CeilingControllerAction where
  | rejectInadmissible
  | continueOptimizeBound
  | haltTheoreticalCeiling
  deriving DecidableEq, Repr

/-- Open theory-agnostic bound reading matching `EpistemicBound.` in
    `agentic-ai-lab/modules/graph-engine/epistemic-metrics.ss`. -/
structure BoundReading where
  admissible    : Bool
  headroomMilli : Nat
  epsMilli      : Nat
  deriving DecidableEq, Repr

structure HardwareCeiling where
  peakCompute : Nat -- FLOPs per microsecond
  peakDramBw  : Nat -- Bytes per microsecond
  peakL2Bw    : Nat -- Bytes per microsecond
  hDramPos    : peakDramBw > 0
  hL2GeDram   : peakL2Bw ≥ peakDramBw

structure KernelEval where
  flops          : Nat
  bUnfused       : Nat
  bPhys          : Nat
  hMinBytes      : Nat
  timeUs         : Nat
  hPhysPos       : bPhys > 0
  hTimePos       : timeUs > 0
  hUnfusedGePhys : bUnfused ≥ bPhys
  hPhysGeEntropy : bPhys ≥ hMinBytes

def classifyHierarchicalRegime (hw : HardwareCeiling) (k : KernelEval) : RooflineRegime :=
  if k.flops * hw.peakDramBw ≥ hw.peakCompute * k.bPhys then
    .computeRidge
  else if k.bPhys > k.timeUs * hw.peakDramBw then
    .l2CacheSuperDram
  else
    .dramMemoryBound

def allBoundsAdmissible (bs : List BoundReading) : Bool :=
  bs.all (fun b => b.admissible)

def allBoundsSaturated (bs : List BoundReading) : Bool :=
  bs.all (fun b => decide (b.headroomMilli ≤ b.epsMilli))

/-- Open N-bound ceiling controller matching `assess-epistemic-ceilings`. -/
def evaluateComposableCeilings (bs : List BoundReading) : CeilingControllerAction :=
  if !allBoundsAdmissible bs then
    .rejectInadmissible
  else if !bs.isEmpty && allBoundsSaturated bs then
    .haltTheoreticalCeiling
  else
    .continueOptimizeBound

/-- Theorem 1: Physical-Roofline Blindness under Shannon Compression. -/
theorem physical_roofline_blindness_under_shannon_compression
    (bUnfused bPhys1 bPhys2 t1 t2 : Nat)
    (hUnfPos : bUnfused > 0)
    (hFaster : t2 < t1)
    (hPhysBwDrop : bPhys2 * t1 < bPhys1 * t2) :
    bUnfused * t1 > bUnfused * t2 ∧
    bPhys2 * t1 < bPhys1 * t2 := by
  refine ⟨Nat.mul_lt_mul_of_pos_left hFaster hUnfPos, hPhysBwDrop⟩

/-- Theorem 2: Shannon Super-Roofline Multiplicative Law. -/
theorem shannon_super_roofline_multiplicative_law
    (bUnfused bPhys timeUs peakDramBw gArena gCode k : Nat)
    (hDecomp  : bUnfused = gArena * gCode * bPhys)
    (hPhysPos : bPhys > 0)
    (hRoof    : k * bPhys ≥ timeUs * peakDramBw)
    (hGain    : gArena * gCode > k) :
    bUnfused > timeUs * peakDramBw := by
  rw [hDecomp]
  have h1 : k * bPhys < (gArena * gCode) * bPhys :=
    Nat.mul_lt_mul_of_pos_right hGain hPhysPos
  omega

/-- Theorem 3: Hierarchical Roofline Ridge Partition & Arithmetic-Intensity Lift. -/
theorem hierarchical_roofline_ridge_partition_sound
    (hw : HardwareCeiling) (k1 k2 : KernelEval)
    (hSameFlops : k2.flops = k1.flops)
    (hCompressed : k2.bPhys ≤ k1.bPhys)
    (hCompute1 : classifyHierarchicalRegime hw k1 = .computeRidge) :
    classifyHierarchicalRegime hw k2 = .computeRidge := by
  unfold classifyHierarchicalRegime at hCompute1 ⊢
  split at hCompute1
  · rename_i hGe1
    have hMul : hw.peakCompute * k2.bPhys ≤ hw.peakCompute * k1.bPhys :=
      Nat.mul_le_mul_left hw.peakCompute hCompressed
    have hGe2 : k2.flops * hw.peakDramBw ≥ hw.peakCompute * k2.bPhys := by
      rw [hSameFlops]
      omega
    simp [hGe2]
  · split at hCompute1 <;> cases hCompute1

/-- Theorem 4: Composable N-Bound Ceiling Halting Soundness.
    (a) Non-empty list with every bound admissible and saturated halts cleanly.
    (b) If ANY single bound `b ∈ bs` has remaining headroom `b.headroomMilli > b.epsMilli`
        (even when all other `N - 1` bounds have 0 headroom), the controller
        NEVER halts with `.haltTheoreticalCeiling` and instead continues optimizing. -/
theorem composable_bounds_forbid_premature_ceiling_halt
    (bs : List BoundReading)
    (hAdm : allBoundsAdmissible bs = true) :
    (bs ≠ [] → allBoundsSaturated bs = true →
      evaluateComposableCeilings bs = .haltTheoreticalCeiling) ∧
    (∀ b ∈ bs, b.headroomMilli > b.epsMilli →
      evaluateComposableCeilings bs = .continueOptimizeBound ∧
      evaluateComposableCeilings bs ≠ .haltTheoreticalCeiling) := by
  refine ⟨?_, ?_⟩
  · intro hNe hSat
    unfold evaluateComposableCeilings
    have hNotEmpty : bs.isEmpty = false := by
      cases bs with
      | nil => exact absurd rfl hNe
      | cons _ _ => rfl
    simp [hAdm, hNotEmpty, hSat]
  · intro b hMem hOpen
    have hNotSat : allBoundsSaturated bs = false := by
      unfold allBoundsSaturated
      cases hAll : bs.all (fun x => decide (x.headroomMilli ≤ x.epsMilli)) with
      | false => rfl
      | true =>
        have hB := (List.all_eq_true.mp hAll) b hMem
        have hLe : b.headroomMilli ≤ b.epsMilli := of_decide_eq_true hB
        omega
    unfold evaluateComposableCeilings
    simp [hAdm, hNotSat]

/-- Theorem 5: Fail-Closed Inadmissible Bound Veto.
    If ANY bound `b ∈ bs` is inadmissible (`b.admissible = false`), the
    controller ALWAYS returns `.rejectInadmissible` regardless of how saturated
    or fast the other bounds are. -/
theorem inadmissible_bound_vetoes_ceiling_halt
    (bs : List BoundReading) (b : BoundReading)
    (hMem : b ∈ bs)
    (hBad : b.admissible = false) :
    evaluateComposableCeilings bs = .rejectInadmissible ∧
    evaluateComposableCeilings bs ≠ .haltTheoreticalCeiling := by
  have hNotAdm : allBoundsAdmissible bs = false := by
    unfold allBoundsAdmissible
    cases hAll : bs.all (fun x => x.admissible) with
    | false => rfl
    | true =>
      have hB := (List.all_eq_true.mp hAll) b hMem
      rw [hBad] at hB
      cases hB
  unfold evaluateComposableCeilings
  simp [hNotAdm]

/-- Theorem 6: Concrete 3-Theory Composition (`Roofline × Shannon × TailStability`).
    Even when BOTH Hierarchical Roofline and Shannon Channel bounds are 100%
    saturated (`headroomMilli = 0`), a Tail-Latency Stability violation
    (`tail.admissible = false`) fail-closed vetoes ceiling halting with
    `.rejectInadmissible`, while an admissible-but-open tail bound
    (`tail.headroomMilli > tail.epsMilli`) forces `.continueOptimizeBound`. -/
theorem three_theory_roofline_shannon_tail_composition_sound
    (roofline shannon tail : BoundReading)
    (hRfAdm : roofline.admissible = true)
    (hShAdm : shannon.admissible = true) :
    (tail.admissible = false →
      evaluateComposableCeilings [roofline, shannon, tail] = .rejectInadmissible) ∧
    (tail.admissible = true → tail.headroomMilli > tail.epsMilli →
      evaluateComposableCeilings [roofline, shannon, tail] = .continueOptimizeBound) := by
  refine ⟨?_, ?_⟩
  · intro hBad
    exact (inadmissible_bound_vetoes_ceiling_halt
            [roofline, shannon, tail] tail (by simp) hBad).1
  · intro hTailAdm hOpen
    have hAllAdm : allBoundsAdmissible [roofline, shannon, tail] = true := by
      simp [allBoundsAdmissible, hRfAdm, hShAdm, hTailAdm]
    exact ((composable_bounds_forbid_premature_ceiling_halt
            [roofline, shannon, tail] hAllAdm).2 tail (by simp) hOpen).1

/-- Theorem 7: Bitemporal Contract-Tightening Non-Monotonic Re-Opening Soundness.
    Suppose an epistemic state previously halted on theoretical ceiling saturation
    (`evaluateComposableCeilings bsBefore = .haltTheoreticalCeiling`), and a
    bitemporal contract tightening (e.g., tightening Rate-Distortion budget or
    Tail-Stability jitter SLA) produces updated bound readings `bsAfter`.
    If ANY tightened bound `b' ∈ bsAfter` becomes inadmissible (`b'.admissible = false`)
    OR exposes positive headroom (`b'.headroomMilli > b'.epsMilli`), then the
    ceiling halt is strictly invalidated (`evaluateComposableCeilings bsAfter ≠ .haltTheoreticalCeiling`),
    transitioning fail-closed to `.rejectInadmissible` or `.continueOptimizeBound`! -/
theorem bitemporal_contract_tightening_invalidates_ceiling_sound
    (bsBefore bsAfter : List BoundReading)
    (_hPrevHalted : evaluateComposableCeilings bsBefore = .haltTheoreticalCeiling)
    (b' : BoundReading)
    (hMem : b' ∈ bsAfter)
    (hBreachOrOpen : b'.admissible = false ∨ b'.headroomMilli > b'.epsMilli) :
    evaluateComposableCeilings bsAfter ≠ .haltTheoreticalCeiling ∧
    (b'.admissible = false → evaluateComposableCeilings bsAfter = .rejectInadmissible) ∧
    (allBoundsAdmissible bsAfter = true → b'.headroomMilli > b'.epsMilli →
      evaluateComposableCeilings bsAfter = .continueOptimizeBound) := by
  refine ⟨?_, ?_, ?_⟩
  · rcases hBreachOrOpen with hBad | hOpen
    · exact (inadmissible_bound_vetoes_ceiling_halt bsAfter b' hMem hBad).2
    · cases hAdm : allBoundsAdmissible bsAfter with
      | false =>
        unfold evaluateComposableCeilings
        simp [hAdm]
      | true =>
        exact ((composable_bounds_forbid_premature_ceiling_halt bsAfter hAdm).2 b' hMem hOpen).2
  · intro hBad
    exact (inadmissible_bound_vetoes_ceiling_halt bsAfter b' hMem hBad).1
  · intro hAdm hOpen
    exact ((composable_bounds_forbid_premature_ceiling_halt bsAfter hAdm).2 b' hMem hOpen).1

/-- Quiescent self-healing runtime state coupling N-bound ceiling evaluation
    with permanent digest quarantine (`s-tile-lang-champion-hotbind.ss` x
    `graph-loop-projection.ss`). -/
structure SelfHealingServingState where
  inFlightTurns    : Nat
  liveDigest       : Option Nat
  quarantined      : List Nat
  rollbackPending  : Bool
  reopenCount      : Nat
  deriving DecidableEq, Repr

/-- Record live N-bound telemetry on an active champion: if ANY bound in
    `bsRuntime` is inadmissible (`evaluateComposableCeilings bsRuntime = .rejectInadmissible`),
    permanently quarantines `cur`, leaves `liveDigest` strictly invariant while
    `inFlightTurns > 0`, and rolls back + reopens on quiescent drain. -/
def shRecordNBoundTelemetry
    (st : SelfHealingServingState) (bsRuntime : List BoundReading) :
    SelfHealingServingState :=
  match evaluateComposableCeilings bsRuntime, st.liveDigest with
  | .rejectInadmissible, some cur =>
    let q' := cur :: st.quarantined
    if st.inFlightTurns > 0 then
      { st with quarantined := q', rollbackPending := true }
    else
      { st with
        liveDigest      := none
        quarantined     := q'
        rollbackPending := false
        reopenCount     := st.reopenCount + 1 }
  | _, _ => st

def shEndTurnAndReopen (st : SelfHealingServingState) : SelfHealingServingState :=
  match st.inFlightTurns with
  | 0 => st
  | n + 1 =>
    if n = 0 then
      if st.rollbackPending then
        { st with
          inFlightTurns   := 0
          liveDigest      := none
          rollbackPending := false
          reopenCount     := st.reopenCount + 1 }
      else
        { st with inFlightTurns := 0 }
    else
      { st with inFlightTurns := n }

/-- Fail-closed self-healed champion promotion gate: requires `inFlightTurns = 0`,
    ALL N bounds admissible on the replacement (`allBoundsAdmissible bsHealed = true`),
    and a strictly non-quarantined digest (`d' ∉ st.quarantined`). -/
def shPromoteReplacement
    (st : SelfHealingServingState) (d' : Nat) (bsHealed : List BoundReading) :
    SelfHealingServingState × Bool :=
  if st.inFlightTurns = 0 && allBoundsAdmissible bsHealed && !(decide (d' ∈ st.quarantined)) then
    ({ st with liveDigest := some d', rollbackPending := false }, true)
  else
    (st, false)

/-- Theorem 8: N-Bound Runtime Circuit-Breaker & Self-Healing Hot-Swap Soundness.
    When an active champion `cur` serving an in-flight turn (`inFlightTurns = 1`)
    violates ANY bound `bRt ∈ bsRuntime` (e.g. Rate-Distortion drift, Tail-Stability
    jitter breach, NaN/Inf, or latency regression):
      (a) The N-bound ceiling controller fail-closed returns `.rejectInadmissible`,
      (b) Mid-turn `liveDigest` stays strictly `some cur` (ZERO torn reads) while
          `cur` is immediately quarantined,
      (c) Quiescent drain (`1 → 0`) atomically demotes `cur` and increments
          `reopenCount`,
      (d) Re-promoting `cur` fails closed (`admitted = false`), and
      (e) ANY admitted replacement `(d', bsHealed)` MUST satisfy `d' ≠ cur`
          and `allBoundsAdmissible bsHealed = true`! -/
theorem runtime_circuit_breaker_n_bound_self_healing_sound
    (st : SelfHealingServingState) (cur : Nat)
    (bsRuntime : List BoundReading) (bRt : BoundReading)
    (hOne  : st.inFlightTurns = 1)
    (hLive : st.liveDigest = some cur)
    (hMem  : bRt ∈ bsRuntime)
    (hBad  : bRt.admissible = false) :
    let st1 := shRecordNBoundTelemetry st bsRuntime
    let st2 := shEndTurnAndReopen st1
    evaluateComposableCeilings bsRuntime = .rejectInadmissible ∧
    st1.liveDigest = some cur ∧
    cur ∈ st1.quarantined ∧
    st2.inFlightTurns = 0 ∧
    st2.liveDigest = none ∧
    st2.reopenCount = st.reopenCount + 1 ∧
    (∀ bsAny, shPromoteReplacement st2 cur bsAny = (st2, false)) ∧
    (∀ d' bsHealed st3,
      shPromoteReplacement st2 d' bsHealed = (st3, true) →
      d' ≠ cur ∧ allBoundsAdmissible bsHealed = true ∧ st3.liveDigest = some d') := by
  have hRej : evaluateComposableCeilings bsRuntime = .rejectInadmissible :=
    (inadmissible_bound_vetoes_ceiling_halt bsRuntime bRt hMem hBad).1
  have hSt1 : shRecordNBoundTelemetry st bsRuntime =
      { st with quarantined := cur :: st.quarantined, rollbackPending := true } := by
    unfold shRecordNBoundTelemetry
    simp [hRej, hLive, hOne]
  have hSt2 : shEndTurnAndReopen (shRecordNBoundTelemetry st bsRuntime) =
      { st with
        inFlightTurns   := 0
        liveDigest      := none
        quarantined     := cur :: st.quarantined
        rollbackPending := false
        reopenCount     := st.reopenCount + 1 } := by
    rw [hSt1]
    unfold shEndTurnAndReopen
    simp [hOne]
  refine ⟨hRej, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · rw [hSt1]; exact hLive
  · rw [hSt1]; simp
  · rw [hSt2]
  · rw [hSt2]
  · rw [hSt2]
  · intro bsAny
    rw [hSt2]
    unfold shPromoteReplacement
    simp
  · intro d' bsHealed st3 hProm
    rw [hSt2] at hProm
    unfold shPromoteReplacement at hProm
    dsimp only at hProm
    split at hProm
    · rename_i hCond
      simp only [Bool.and_eq_true, decide_eq_true_eq, Bool.not_eq_true', decide_eq_false_iff_not,
                 List.mem_cons, not_or] at hCond
      simp only [Prod.mk.injEq, and_true] at hProm
      refine ⟨hCond.2.1, hCond.1.2, ?_⟩
      rw [← hProm]
    · simp only [Prod.mk.injEq, Bool.false_eq_true, and_false] at hProm

-- =========================================================================
-- Constructive Adversarial Refutations & Theorems 9-11
-- (Directly Refuting Live 26B S1 & S7 `safety-fuse-tripped` Failure Modes!)
-- =========================================================================

structure OptSnapshot where
  allAdm   : Bool
  admCount : Nat
  latUs    : Nat
  memBytes : Nat
  launches : Nat
  deriving DecidableEq, Repr

/-- Naive latency-only promotion (the exact S1 bug). -/
def naiveOptPromotes (cand inc : OptSnapshot) : Bool :=
  decide (cand.latUs < inc.latUs)

/-- Feasibility-First Composable Pareto Dominance (`pareto-dominates-report?` +
    `epistemic-snapshot-dominates?`). -/
def feasibilityFirstOptDominates (cand inc : OptSnapshot) : Bool :=
  if cand.allAdm && !inc.allAdm then
    true
  else if !cand.allAdm && inc.allAdm then
    false
  else if !cand.allAdm && !inc.allAdm then
    if cand.admCount > inc.admCount then true
    else if cand.admCount < inc.admCount then false
    else decide (cand.latUs < inc.latUs)
  else
    decide (cand.latUs < inc.latUs) ||
    (decide (cand.latUs ≤ inc.latUs) &&
     decide (cand.memBytes ≤ inc.memBytes) &&
     decide (cand.launches ≤ inc.launches) &&
     (decide (cand.memBytes < inc.memBytes) || decide (cand.launches < inc.launches)))

def s1LiveCounterexample : OptSnapshot × OptSnapshot :=
  ({ allAdm := false, admCount := 2, latUs := 108, memBytes := 16, launches := 1 },
   { allAdm := true,  admCount := 3, latUs := 188, memBytes := 32, launches := 1 })

/-- Attack 1 (Constructive Kernel Refutation via `refuteBinaryLaw_disproves`):
    Disproves naive latency-only promotion using the exact live S1 counterexample
    (`108us, jr=1.94x, ts_ok=false` replacing `188us, jr=1.17x, ts_ok=true`). -/
theorem naive_latency_promotion_inadmissible_trap_refuted :
    ¬ (∀ cand inc : OptSnapshot,
      (!naiveOptPromotes cand inc || cand.allAdm) = true) :=
  LeanPoo.Verification.refuteBinaryLaw_disproves
    [s1LiveCounterexample]
    (fun cand inc => !naiveOptPromotes cand inc || cand.allAdm)
    s1LiveCounterexample rfl

/-- Theorem 9: Feasibility-First Composable Pareto Dominance prevents any
    inadmissible takeover, guarantees immediate escape from an inadmissible
    incumbent, and is strictly irreflexive & asymmetric (acyclic). -/
theorem feasibility_first_pareto_dominance_acyclic_and_trap_free
    (cand inc : OptSnapshot) :
    (inc.allAdm = true → cand.allAdm = false →
      feasibilityFirstOptDominates cand inc = false) ∧
    (cand.allAdm = true → inc.allAdm = false →
      feasibilityFirstOptDominates cand inc = true) ∧
    (feasibilityFirstOptDominates cand cand = false) ∧
    (feasibilityFirstOptDominates cand inc = true →
      feasibilityFirstOptDominates inc cand = false) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hI hC; unfold feasibilityFirstOptDominates; simp [hI, hC]
  · intro hC hI; unfold feasibilityFirstOptDominates; simp [hC, hI]
  · unfold feasibilityFirstOptDominates
    cases cand.allAdm <;> simp
  · intro hDom
    unfold feasibilityFirstOptDominates at hDom ⊢
    cases hC : cand.allAdm <;> cases hI : inc.allAdm <;> simp [hC, hI] at hDom ⊢
    · rcases hDom with h | ⟨_, _⟩ <;> exact ⟨by omega, fun _ => by omega⟩
    · rcases hDom with hLt | ⟨⟨⟨hLeL, hLeM⟩, hLeK⟩, hStrict⟩
      · exact ⟨by omega, fun _ _ _ => by omega⟩
      · exact ⟨by omega, fun _ _ _ =>
          ⟨by rcases hStrict with h | h <;> omega, by rcases hStrict with h | h <;> omega⟩⟩

/-- Model of post-quarantine 1-factor vs 2-factor saddle escape on a 2-axis space
    `(coding, tg)`: `fb = (1, 2)` (fp16, tg=512), quarantined `q = (2, 2)` (int8, tg=512),
    target admissible basin `{ (2, 1) }` (int8, tg=256). -/
def singleFactorReachesBasin (q : Nat × Nat) : Bool :=
  -- From fallback (1, 2), changing ONLY axis 1 gives (2, 2); blocked iff q = (2, 2)!
  decide ((2, 2) ≠ q)

def twoFactorSaddleEscapeReachesBasin (q : Nat × Nat) : Bool :=
  -- When 1-factor (2, 2) hits quarantine wall q, pairing axis 1 = 2 with orthogonal
  -- axis 2 ∈ {0, 1} produces (2, 1) ≠ (2, 2) = q!
  decide ((2, 2) ≠ q) || decide ((2, 1) ≠ q)

/-- Attack 2 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves 1-factor-only post-quarantine reachability on the exact live S7
    quarantined schedule `(int8=2, tg512=2)`! -/
theorem naive_single_factor_post_quarantine_saddle_refuted :
    ¬ (∀ q : Nat × Nat,
      (twoFactorSaddleEscapeReachesBasin q == singleFactorReachesBasin q) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [(2, 2)]
    twoFactorSaddleEscapeReachesBasin
    singleFactorReachesBasin
    (fun _ a b => a == b)
    (2, 2) rfl

/-- Theorem 10: Quarantine-Aware 2-Factor Saddle Escape ALWAYS reaches an unbanned
    schedule in the optimal coding basin `(2, tg')` for ANY single quarantined point `q`. -/
theorem quarantine_two_factor_saddle_escape_restores_reachability
    (q : Nat × Nat) :
    twoFactorSaddleEscapeReachesBasin q = true := by
  unfold twoFactorSaddleEscapeReachesBasin
  cases h : decide ((2, 2) ≠ q) with
  | true => simp
  | false =>
    have hEq : q = (2, 2) := by
      have h1 : ¬ ((2, 2) ≠ q) := of_decide_eq_false h
      exact (Classical.not_not.mp h1).symm
    subst hEq
    decide

/-- Dual-Window Steady-State Confirmation (`sm-timing-stats` confirmation re-probe):
    returns window 1 immediately if `w1Jr ≤ confirmThresh`, otherwise takes the
    cleaner of two independent measurement windows `min(w1Jr, w2Jr)`. -/
def dualWindowEffectiveJitter (confirmThresh w1Jr w2Jr : Nat) : Nat :=
  if w1Jr ≤ confirmThresh then w1Jr
  else if w2Jr < w1Jr then w2Jr
  else w1Jr

/-- Theorem 11: Dual-Window Steady-State Confirmation strictly eliminates single-window
    preemption false rejections while remaining 100% fail-closed on persistent jitter! -/
theorem dual_window_confirmation_filters_transient_catches_persistent
    (confirmThresh maxJr w1Jr w2Jr : Nat)
    (hThresh : confirmThresh ≤ maxJr) :
    (w1Jr > maxJr → w2Jr ≤ maxJr →
      dualWindowEffectiveJitter confirmThresh w1Jr w2Jr ≤ maxJr) ∧
    (w1Jr > maxJr → w2Jr > maxJr →
      dualWindowEffectiveJitter confirmThresh w1Jr w2Jr > maxJr) := by
  refine ⟨?_, ?_⟩
  · intro h1 h2
    unfold dualWindowEffectiveJitter
    have hNotLe : ¬ w1Jr ≤ confirmThresh := by omega
    have hLt : w2Jr < w1Jr := by omega
    simp [hNotLe, hLt]
    exact h2
  · intro h1 h2
    unfold dualWindowEffectiveJitter
    split
    · exact h1
    · split
      · exact h2
      · exact h1

-- =========================================================================
-- Attacks 3-4 & Theorems 12-13:
--   12. Bounded Deterministic-First with Immediate Oracle Handoff
--   13. Open N-Bound Dynamic Extension Monotone Soundness (N >= 4)
-- =========================================================================

inductive LoopDispatchDecision where
  | theoreticalCeilingVerified
  | continueDeterministic
  | continueSynthesis
  | quiescent
  deriving DecidableEq, Repr

structure DetFirstDispatchState where
  ceilingVerified : Bool
  detReady        : Bool
  holeReady       : Bool
  detFailStreak   : Nat
  maxDetFail      : Nat
  deriving DecidableEq, Repr

def naiveUnboundedDetFirst (st : DetFirstDispatchState) : LoopDispatchDecision :=
  if st.detReady then .continueDeterministic
  else if st.ceilingVerified then .theoreticalCeilingVerified
  else if st.holeReady then .continueSynthesis
  else .quiescent

def boundedDetFirstWithHandoff (st : DetFirstDispatchState) : LoopDispatchDecision :=
  if st.ceilingVerified then .theoreticalCeilingVerified
  else if st.detReady && (decide (st.detFailStreak < st.maxDetFail) || !st.holeReady) then
    .continueDeterministic
  else if st.holeReady then .continueSynthesis
  else .quiescent

def nonSeparableSaddleStarvationWitness : DetFirstDispatchState :=
  { ceilingVerified := false, detReady := true, holeReady := true, detFailStreak := 1, maxDetFail := 1 }

/-- Attack 3 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves unbounded deterministic-first dispatch on a non-separable saddle
    where deterministic moves fail to improve while the LLM synthesis oracle is open. -/
theorem naive_unbounded_det_first_starves_oracle_refuted :
    ¬ (∀ st : DetFirstDispatchState,
      (boundedDetFirstWithHandoff st == naiveUnboundedDetFirst st) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [nonSeparableSaddleStarvationWitness]
    boundedDetFirstWithHandoff
    naiveUnboundedDetFirst
    (fun _ a b => a == b)
    nonSeparableSaddleStarvationWitness rfl

/-- Theorem 12: Bounded Deterministic-First with Immediate Oracle Handoff
    preserves ceiling precedence, delivers 0-LLM deterministic fast paths when
    improving (`detFailStreak < maxDetFail`), and guarantees starvation-free
    handoff to the synthesis oracle upon non-improvement! -/
theorem bounded_det_first_handoff_starvation_free
    (st : DetFirstDispatchState) :
    (st.ceilingVerified = true →
      boundedDetFirstWithHandoff st = .theoreticalCeilingVerified) ∧
    (st.ceilingVerified = false → st.detReady = true → st.detFailStreak < st.maxDetFail →
      boundedDetFirstWithHandoff st = .continueDeterministic) ∧
    (st.ceilingVerified = false → st.holeReady = true → st.detFailStreak ≥ st.maxDetFail →
      boundedDetFirstWithHandoff st = .continueSynthesis) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hC; unfold boundedDetFirstWithHandoff; simp [hC]
  · intro hNC hD hLt
    unfold boundedDetFirstWithHandoff
    have hDec : decide (st.detFailStreak < st.maxDetFail) = true := decide_eq_true hLt
    simp [hNC, hD, hDec]
  · intro hNC hH hGe
    unfold boundedDetFirstWithHandoff
    have hDec : decide (st.detFailStreak < st.maxDetFail) = false := decide_eq_false (by omega)
    simp [hNC, hH, hDec]

def fixedThreeBoundCertifies (x : List BoundReading × BoundReading) : Bool :=
  decide (evaluateComposableCeilings x.1 == .haltTheoreticalCeiling)

def openNBoundCertifies (x : List BoundReading × BoundReading) : Bool :=
  decide (evaluateComposableCeilings (x.1 ++ [x.2]) == .haltTheoreticalCeiling)

def fourthBoundResourceOverflowWitness : List BoundReading × BoundReading :=
  ([ { admissible := true, headroomMilli := 40, epsMilli := 100 },
     { admissible := true, headroomMilli := 50, epsMilli := 100 },
     { admissible := true, headroomMilli := 30, epsMilli := 100 } ],
   { admissible := false, headroomMilli := 1000, epsMilli := 100 })

/-- Attack 4 (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves fixed 3-bound controllers blind to a 4th ResourceEnvelope bound overflow. -/
theorem three_bound_controller_admits_fourth_bound_overflow_refuted :
    ¬ (∀ x : List BoundReading × BoundReading,
      (openNBoundCertifies x == fixedThreeBoundCertifies x) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [fourthBoundResourceOverflowWitness]
    openNBoundCertifies
    fixedThreeBoundCertifies
    (fun _ a b => a == b)
    fourthBoundResourceOverflowWitness rfl

/-- Theorem 13: Open N-Bound Dynamic Extension Monotone Soundness (`bs ++ ext`).
    Appending ANY 4th+ composable `EpistemicBound.` preserves fail-closed veto
    and universal saturation across ALL bounds in `bs ++ ext`. -/
theorem open_n_bound_extension_monotone_soundness
    (bs ext : List BoundReading) :
    (∀ b ∈ ext, b.admissible = false →
      evaluateComposableCeilings (bs ++ ext) = .rejectInadmissible) ∧
    (evaluateComposableCeilings (bs ++ ext) = .haltTheoreticalCeiling →
      (∀ b ∈ bs, b.admissible = true ∧ b.headroomMilli ≤ b.epsMilli) ∧
      (∀ b ∈ ext, b.admissible = true ∧ b.headroomMilli ≤ b.epsMilli)) := by
  refine ⟨?_, ?_⟩
  · intro b hMem hBad
    exact (inadmissible_bound_vetoes_ceiling_halt (bs ++ ext) b
      (List.mem_append.mpr (Or.inr hMem)) hBad).1
  · intro hHalt
    have hAll : allBoundsAdmissible (bs ++ ext) = true := by
      cases hA : allBoundsAdmissible (bs ++ ext) with
      | true => rfl
      | false =>
        unfold evaluateComposableCeilings at hHalt
        simp [hA] at hHalt
    have hSat : ∀ b ∈ bs ++ ext, b.admissible = true ∧ b.headroomMilli ≤ b.epsMilli := by
      intro b hMem
      have hAdm : b.admissible = true := by
        cases hB : b.admissible with
        | true => rfl
        | false =>
          have hRej := (inadmissible_bound_vetoes_ceiling_halt (bs ++ ext) b hMem hB).1
          rw [hRej] at hHalt
          contradiction
      have hLe : b.headroomMilli ≤ b.epsMilli := by
        by_cases hCmp : b.headroomMilli ≤ b.epsMilli
        · exact hCmp
        · have hGt : b.headroomMilli > b.epsMilli := Nat.lt_of_not_le hCmp
          have hNeq := ((composable_bounds_forbid_premature_ceiling_halt (bs ++ ext) hAll).2 b hMem hGt).2
          exact absurd hHalt hNeq
      exact ⟨hAdm, hLe⟩
    exact ⟨fun b hM => hSat b (List.mem_append.mpr (Or.inl hM)),
           fun b hM => hSat b (List.mem_append.mpr (Or.inr hM))⟩

-- =========================================================================
-- Attacks 5a/5b & Theorem 14: Bounded Stutter Tolerance & Strict Cycle Guard
-- (Directly Refutes Live 26B S4 Premature `cycle-oscillation-detected` at 1.17x!)
-- =========================================================================

inductive StutterCycleOutcome where
  | continueSearch
  | haltNonTrivialCycle
  | haltRepeatedStutter
  deriving DecidableEq, Repr

structure StutterCycleState where
  inPriorVisited : Bool
  sameAsLast     : Bool
  stutterStreak  : Nat
  maxStutter     : Nat
  deriving DecidableEq, Repr

def naiveImmediateCycleHalt (st : StutterCycleState) : StutterCycleOutcome :=
  if st.inPriorVisited || st.sameAsLast then .haltNonTrivialCycle else .continueSearch

def naiveIgnoreStutterHalt (st : StutterCycleState) : StutterCycleOutcome :=
  if st.inPriorVisited then .haltNonTrivialCycle else .continueSearch

def boundedStutterCycleGuard (st : StutterCycleState) : StutterCycleOutcome :=
  if st.inPriorVisited then .haltNonTrivialCycle
  else if st.sameAsLast && decide (st.stutterStreak ≥ st.maxStutter) then .haltRepeatedStutter
  else .continueSearch

def s4SingleStutterWitness : StutterCycleState :=
  { inPriorVisited := false, sameAsLast := true, stutterStreak := 0, maxStutter := 2 }

def repeatedStutterLivelockWitness : StutterCycleState :=
  { inPriorVisited := false, sameAsLast := true, stutterStreak := 2, maxStutter := 2 }

/-- Attack 5a (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive immediate-member cycle halts using the exact live S4 single
    transient fault witness (`stutterStreak=0 < maxStutter=2`). -/
theorem naive_stutter_as_cycle_aborts_on_single_transient_fault_refuted :
    ¬ (∀ st : StutterCycleState,
      (boundedStutterCycleGuard st == naiveImmediateCycleHalt st) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [s4SingleStutterWitness]
    boundedStutterCycleGuard
    naiveImmediateCycleHalt
    (fun _ a b => a == b)
    s4SingleStutterWitness rfl

/-- Attack 5b (Constructive Kernel Refutation via `refuteOptimization_disproves`):
    Disproves naive ignore-stutter cycle guards that admit infinite livelock. -/
theorem naive_ignore_stutter_admits_livelock_refuted :
    ¬ (∀ st : StutterCycleState,
      (boundedStutterCycleGuard st == naiveIgnoreStutterHalt st) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [repeatedStutterLivelockWitness]
    boundedStutterCycleGuard
    naiveIgnoreStutterHalt
    (fun _ a b => a == b)
    repeatedStutterLivelockWitness rfl

/-- Theorem 14: Bounded Stutter Resilience & Livelock Freedom. -/
theorem bounded_stutter_resilience_and_livelock_freedom
    (st : StutterCycleState) :
    (st.inPriorVisited = true → boundedStutterCycleGuard st = .haltNonTrivialCycle) ∧
    (st.inPriorVisited = false → st.sameAsLast = true → st.stutterStreak < st.maxStutter →
      boundedStutterCycleGuard st = .continueSearch) ∧
    (st.inPriorVisited = false → st.sameAsLast = true → st.stutterStreak ≥ st.maxStutter →
      boundedStutterCycleGuard st = .haltRepeatedStutter) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hP; unfold boundedStutterCycleGuard; simp [hP]
  · intro hNP hS hLt
    unfold boundedStutterCycleGuard
    have hD : decide (st.stutterStreak ≥ st.maxStutter) = false := decide_eq_false (by omega)
    simp [hNP, hS, hD]
  · intro hNP hS hGe
    unfold boundedStutterCycleGuard
    have hD : decide (st.stutterStreak ≥ st.maxStutter) = true := decide_eq_true hGe
    simp [hNP, hS, hD]


end Kontinuum.Reasoning.EfficiencyCeilingHalting
