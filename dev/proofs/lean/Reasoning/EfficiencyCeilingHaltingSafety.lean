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

end Kontinuum.Reasoning.EfficiencyCeilingHalting
