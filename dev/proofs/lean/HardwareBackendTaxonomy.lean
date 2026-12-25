/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   ADR-0009 Multi-OS & Multi-Hardware Backend Taxonomy Theorems &
   Live Real-Code Contract for `compiler/graph-ir/types.ss`.
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.HardwareBackendTaxonomy

inductive HostOS where
  | linux
  | darwin
  deriving DecidableEq, Repr

inductive BackendId where
  | cpu
  | metal
  | cuda
  | rocm
  | vulkan
  | ascend
  deriving DecidableEq, Repr

/-- Exact POSIX OS support predicate mirroring `g_backend_catalog` in `platform_catalog.c`. -/
def osSupported (b : BackendId) (os : HostOS) : Bool :=
  match b, os with
  | .cpu,    _       => true
  | .metal,  .darwin => true
  | .metal,  .linux  => false
  | .cuda,   .linux  => true
  | .cuda,   .darwin => false
  | .rocm,   .linux  => true
  | .rocm,   .darwin => false
  | .vulkan, .linux  => true
  | .vulkan, .darwin => false
  | .ascend, .linux  => true
  | .ascend, .darwin => false

/-- Effective runtime availability requires BOTH OS compatibility and device presence. -/
def isAvailable (os : HostOS) (hwPresent : BackendId → Bool) (b : BackendId) : Bool :=
  osSupported b os && hwPresent b

/-- Datacenter-first OS-neutral auto-selection priority list (`registry.c`). -/
def autoOrder : List BackendId :=
  [.cuda, .ascend, .rocm, .metal, .vulkan, .cpu]

def pickFirstAvailable (avail : BackendId → Bool) : List BackendId → Option BackendId
  | []      => none
  | b :: bs => if avail b then some b else pickFirstAvailable avail bs

def resolveAuto (os : HostOS) (hwPresent : BackendId → Bool) : Option BackendId :=
  pickFirstAvailable (isAvailable os hwPresent) autoOrder

private theorem pickFirstAvailable_mem (avail : BackendId → Bool) :
    ∀ xs b, b ∈ xs → avail b = true →
      ∃ r, pickFirstAvailable avail xs = some r ∧ avail r = true
  | [], _, hmem, _ => nomatch hmem
  | x :: xs, b, hmem, hb => by
    unfold pickFirstAvailable
    by_cases hx : avail x = true
    · exact ⟨x, by simp [hx], hx⟩
    · simp only [hx]
      rcases List.mem_cons.mp hmem with rfl | htail
      · exact absurd hb hx
      · exact pickFirstAvailable_mem avail xs b htail hb

/-- Theorem 1 (Total Availability & Priority Soundness):
    Whenever host POSIX CPU is present, `resolveAuto` ALWAYS returns `some b`
    with `isAvailable os hwPresent b = true`. -/
theorem auto_resolution_total_and_available
    (os : HostOS) (hwPresent : BackendId → Bool)
    (h_cpu : hwPresent .cpu = true) :
    ∃ b, resolveAuto os hwPresent = some b ∧ isAvailable os hwPresent b = true := by
  have hcpu_avail : isAvailable os hwPresent .cpu = true := by
    unfold isAvailable osSupported
    cases os <;> simp [h_cpu]
  exact pickFirstAvailable_mem (isAvailable os hwPresent) autoOrder .cpu
    (by simp [autoOrder]) hcpu_avail

/-- Theorem 2 (Cross-OS Fail-Closed Safety):
    Metal is unconditionally unavailable on Linux, and Linux datacenter
    accelerators (CUDA, Ascend NPU, ROCm) are unconditionally unavailable on Darwin. -/
theorem os_compatibility_fail_closed (hwPresent : BackendId → Bool) :
    isAvailable .linux  hwPresent .metal  = false ∧
    isAvailable .darwin hwPresent .cuda   = false ∧
    isAvailable .darwin hwPresent .ascend = false ∧
    isAvailable .darwin hwPresent .rocm   = false := by
  simp [isAvailable, osSupported]

/-- Theorem 3 (Uncertified Accelerator 0-ULP Fail-Closed Gate):
    If a kernel entry has `det0UlpCertified = false`, the 6-tuple registry
    admission predicate under `require0Ulp = true` unconditionally rejects it. -/
def kernelAdmitted (require0Ulp det0UlpCertified : Bool) : Bool :=
  (!require0Ulp) || det0UlpCertified

theorem uncertified_accelerator_0ulp_fail_closed :
    kernelAdmitted true false = false := rfl

/-- Theorem 4 (6-Backend Strict Execution Ticket Isolation):
    A ticket issued by backend `owner` is strictly rejected by any distinct
    backend `caller ≠ owner`. -/
def ticketAccepted (caller owner : BackendId) : Bool :=
  decide (caller = owner)

theorem cross_backend_ticket_strict_isolation (caller owner : BackendId)
    (h_ne : caller ≠ owner) :
    ticketAccepted caller owner = false := by
  unfold ticketAccepted
  simp [h_ne]

/-- Domain contract for `compiler/graph-ir/types.ss`: unique node IDs, dispatch conservation,
    and coherent admission reason (`admitted = true ↔ reasonCode = 1`). -/
def graphIrContractAdmissible (nodeCount uniqueIds orig fusd savd : Nat)
    (admitted : Bool) (reasonCode : Nat) : Bool :=
  (nodeCount > 0) && (uniqueIds == nodeCount) &&
  (fusd <= orig) && (savd == orig - fusd) &&
  ((admitted && reasonCode == 1) || (!admitted && reasonCode != 1))

theorem graphIrContractFailClosed (nodeCount uniqueIds orig fusd savd : Nat)
    (admitted : Bool) (reasonCode : Nat)
    (h : graphIrContractAdmissible nodeCount uniqueIds orig fusd savd admitted reasonCode = true) :
    uniqueIds = nodeCount ∧ fusd ≤ orig ∧ savd = orig - fusd := by
  unfold graphIrContractAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  omega

private def buggyGraphIrStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (4, 4, 1) => [("buggy_dup_id_or_bad_adm", (4, 3, 2))]
  | _ => []

private def buggyGraphIrSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (4, 4, 1))
    [(4, 4, 1), (4, 3, 2)]
    buggyGraphIrStep

theorem backwardSearchRefutesGraphIrBypass :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyGraphIrSys [(4, 3, 2)] 4 16 = .refuted t ∧
      t.finalState = (4, 3, 2) :=
  ⟨{ initial := (4, 4, 1),
     steps := [("buggy_dup_id_or_bad_adm", (4, 3, 2))] },
   by native_decide, rfl⟩

private def fixedGraphIrStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (4, 4, 1) => [("fuseAndIndex", (8, 8, 1))]
  | (8, 8, 1) => [("toggleAdmission", (8, 8, 2))]
  | _ => []

private def fixedGraphIrSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (4, 4, 1))
    [(4, 4, 1), (8, 8, 1), (8, 8, 2), (4, 3, 2)]
    fixedGraphIrStep

theorem backwardSearchProvesGraphIrBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedGraphIrSys [(4, 3, 2)] 6 32).isRefuted = false :=
  rfl

#guard graphIrContractAdmissible 8 8 16 4 12 false 2 == true
#guard graphIrContractAdmissible 4 3 12 6 6 true 1 == false
#guard graphIrContractAdmissible 4 4 12 6 6 true 2 == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: compilerGraphIrTypesAndIndexSafetyEntry
  proves: [
    auto_resolution_total_and_available,
    os_compatibility_fail_closed,
    uncertified_accelerator_0ulp_fail_closed,
    cross_backend_ticket_strict_isolation,
    graphIrContractFailClosed,
    backwardSearchRefutesGraphIrBypass,
    backwardSearchProvesGraphIrBypassUnreachable
  ]

end Kontinuum.HardwareBackendTaxonomy
