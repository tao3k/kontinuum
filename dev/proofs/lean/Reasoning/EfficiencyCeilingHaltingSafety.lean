/-
  EfficiencyCeilingHaltingSafety.lean
  -----------------------------------
  Formal Lean 4 verification for Composable N-Bound Theoretical Ceilings
  (instantiated by Hierarchical Roofline, Shannon Rate-Distortion Channel
  Capacity, and any future POO `EpistemicBound.` such as Energy or Queueing)
  across `tao3k/agentic-ai-lab` (`modules/graph-engine/epistemic-metrics.ss`,
  `epistemic-graph-loop.ss`) and `tao3k/kontinuum` (`std/contracts/roofline.ss`,
  `std/contracts/rate-distortion.ss`, `std/testing/operator-bench.ss`,
  `reasoning/evolution/features/optimizer/*`):

    1. Theorem 1 (`physical_roofline_blindness_under_shannon_compression`):
       A strictly faster Shannon-compressed kernel (`t' < t`, `B_phys' < B_phys`)
       can exhibit strictly LOWER naive physical HBM bandwidth
       (`B_phys' / t' < B_phys / t`) while strictly INCREASING Effective Semantic
       Bandwidth (`B_unfused / t' > B_unfused / t`).

    2. Theorem 2 (`shannon_super_roofline_multiplicative_law`):
       With `B_unfused = G_arena * G_code * B_phys`, effective semantic bandwidth
       strictly exceeds physical DRAM peak (`sigma_Shannon > 1`) whenever physical
       DRAM utilization reaches `>= 1/k` and total Shannon gain `G_arena * G_code > k`.

    3. Theorem 3 (`hierarchical_roofline_ridge_partition_sound`):
       Reducing physical traffic `B_phys' ≤ B_phys` via Shannon coding while
       preserving `flops` monotonically preserves or enters `.computeRidge`.

    4. Theorem 4 (`composable_bounds_forbid_premature_ceiling_halt`):
       For ANY finite list of composable `BoundReading`s (1, 2, or N theories):
       (a) If EVERY bound is admissible and saturated (`headroomMilli ≤ epsMilli`),
           the controller soundly halts with `.haltTheoreticalCeiling`.
       (b) If ANY single bound `b ∈ bounds` still has open headroom
           (`b.headroomMilli > b.epsMilli`), the controller MUST NOT halt on
           ceiling saturation — even if all other `N - 1` bounds are at 100%!

    5. Theorem 5 (`inadmissible_bound_vetoes_ceiling_halt`):
       If ANY single bound `b ∈ bounds` is inadmissible (e.g., Rate-Distortion
       budget exceeded or `nanInfCount > 0`), the controller fail-closed returns
       `.rejectInadmissible` and NEVER halts with `.haltTheoreticalCeiling`.

  Zero external dependencies (pure Lean 4 core). Zero `sorry`. Zero custom axioms.
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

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

end Kontinuum.Reasoning.EfficiencyCeilingHalting
