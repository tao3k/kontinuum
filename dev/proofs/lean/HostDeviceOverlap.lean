-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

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

end Kontinuum.HostDeviceOverlap
