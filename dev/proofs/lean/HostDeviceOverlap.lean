-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

namespace Kontinuum.HostDeviceOverlap

/-- Two activities are ready at the same origin. Durations are elapsed
    ticks under the selected core budget and the intended co-run workload.
    A data or resource dependency orders host completion before device use. -/
structure Schedule where
  hostStart : Nat
  gpuStart : Nat

def allowed (dependent : Bool) (host : Nat) (s : Schedule) : Prop :=
  dependent = true → s.hostStart + host ≤ s.gpuStart

def finish (host gpu : Nat) (s : Schedule) : Nat :=
  max (s.hostStart + host) (s.gpuStart + gpu)

def earliest (dependent : Bool) (host gpu : Nat) : Nat :=
  if dependent then host + gpu else max host gpu

theorem attainable_minimum (dependent : Bool) (host gpu : Nat) :
    (∀ s, allowed dependent host s → earliest dependent host gpu ≤ finish host gpu s) ∧
    ∃ s, allowed dependent host s ∧ finish host gpu s = earliest dependent host gpu := by
  cases dependent <;> constructor
  · intro s _
    change max host gpu ≤ max (s.hostStart + host) (s.gpuStart + gpu)
    omega
  · exact ⟨⟨0,0⟩, by simp [allowed], by simp [finish,earliest]⟩
  · intro s h
    have dep := h rfl
    change host + gpu ≤ max (s.hostStart + host) (s.gpuStart + gpu)
    omega
  · exact ⟨⟨0,host⟩, by simp [allowed], by simp [finish,earliest]⟩

/-- For unchanged stage durations, extra exposed queue/join time has a
    precise break-even point. Co-run slowdowns must be included separately. -/
theorem strict_gain_iff (host gpu overhead : Nat) :
    earliest false host gpu + overhead < host + gpu ↔ overhead < min host gpu := by
  change max host gpu + overhead < host + gpu ↔ overhead < min host gpu
  omega

theorem pure_overlap_ceiling (host gpu : Nat) :
    host + gpu ≤ 2 * earliest false host gpu := by
  change host + gpu ≤ 2 * max host gpu
  omega

/-- Overlapped latency cost model matching `std/algorithms/pareto-overlap-model.ss` (`overlap = 1.0`). -/
def overlapStepCost (p : Nat × Nat) : Nat := earliest false p.1 p.2

/-- Naive serial latency sum `t_mem + t_comp` ignores latency hiding. -/
def naiveSerialStepCost (p : Nat × Nat) : Nat := p.1 + p.2

/-- Constructive `AlgorithmicRefutation`: naive serial latency (`40 + 40 = 80`) fails to dominate
    overlapped roofline cost (`max 40 40 = 40`). -/
theorem pareto_overlap_naive_serial_and_vsync_overflow_refuted :
    ¬ (∀ a : Nat × Nat, (a.1 > 0 && a.2 > 0) = true → naiveSerialStepCost a ≤ overlapStepCost a) :=
  LeanPoo.Verification.refuteCostDomination_disproves
    [(40, 40)]
    (fun a => a.1 > 0 && a.2 > 0)
    naiveSerialStepCost
    overlapStepCost
    (40, 40)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract paretoOverlapModelContract
  entry:          paretoOverlapModelEntry
  require_probes: [conformanceProbe "pareto-overlap-model:quint-loader-check",
                   goalAttackProbe "pareto-overlap-model:goal:vsync-microquantum-and-slc-corner",
                   goalAttackProbe "pareto-overlap-model:goal:vsync-roofline-master-safety",
                   theoreticalBoundRefuteProbe "pareto-overlap-model:attack:pareto-overlap-naive-serial-and-vsync-overflow"]
  proves:         [attainable_minimum,
                   strict_gain_iff,
                   pure_overlap_ceiling,
                   pareto_overlap_naive_serial_and_vsync_overflow_refuted]

end RealCodeBinding

end Kontinuum.HostDeviceOverlap
