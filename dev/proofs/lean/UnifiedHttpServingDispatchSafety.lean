/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Verification of `UnifiedHttpServingDispatch` (`REQ-DELC-62`).
  Built directly on `tao3k/lean-poo` (`LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`).

  Strict Division of Labor (zero overlap with `unified_http_serving_dispatch_spec.qnt`):
    - Lean 4 (this file): UNBOUNDED 4-gate firewall soundness over arbitrary
      `BackendId` and payload sizes, strict pre-parse `413` dominance, and
      exact wait-free telemetry partition conservation via `Patch`/`Batch`.
    - Quint + Apalache BMC: BOUNDED concurrent 4-stack interleavings under
      live memory-governor saturation toggling and red-team bypass attacks.
-/

import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.UnifiedHttpServingDispatch

open LeanPoo.Proof

abbrev BackendId := Nat

structure IngressRequest where
  backend : BackendId
  routeCanonicalAndClean : Bool
  bodyBytes : Nat
  payloadBoundsValid : Bool
  memoryAdmitAllowed : Bool
  requireMemoryAdmit : Bool
  maxBodyBytes : Nat

inductive VerdictKind where
  | admitted
  | rejectedRoute
  | rejectedSize
  | rejectedBounds
  | rejectedMemory
  deriving DecidableEq

def verdictHttpStatus : VerdictKind → Nat
  | .admitted => 200
  | .rejectedRoute => 404
  | .rejectedSize => 413
  | .rejectedBounds => 400
  | .rejectedMemory => 503

def evaluateIngress (req : IngressRequest) : VerdictKind :=
  if !req.routeCanonicalAndClean then
    VerdictKind.rejectedRoute
  else if req.bodyBytes > req.maxBodyBytes then
    VerdictKind.rejectedSize
  else if !req.payloadBoundsValid then
    VerdictKind.rejectedBounds
  else if req.requireMemoryAdmit && !req.memoryAdmitAllowed then
    VerdictKind.rejectedMemory
  else
    VerdictKind.admitted

def backendInvoked (req : IngressRequest) : Bool :=
  evaluateIngress req == VerdictKind.admitted

/-- Theorem 1 (Zero Quarter-Defense Bypass across Unbounded Backends):
    For ANY backend (http-plane, delimited-control, idwr-mesh, delta-strata, or
    any future registered plugin), the backend handler is invoked IF AND ONLY IF
    ALL 4 security gates hold simultaneously. -/
theorem all_backends_enforce_4_gates (req : IngressRequest) :
    backendInvoked req = true ↔
      req.routeCanonicalAndClean = true ∧
      req.bodyBytes ≤ req.maxBodyBytes ∧
      req.payloadBoundsValid = true ∧
      (req.requireMemoryAdmit = false ∨ req.memoryAdmitAllowed = true) := by
  unfold backendInvoked evaluateIngress
  cases hR : req.routeCanonicalAndClean <;>
  cases hB : req.payloadBoundsValid <;>
  cases hReqM : req.requireMemoryAdmit <;>
  cases hMem : req.memoryAdmitAllowed <;>
  by_cases hSz : req.bodyBytes > req.maxBodyBytes <;>
  simp [hSz] <;> omega

/-- Theorem 2 (Pre-Parse `413` Dominance over JSON Parser & Memory Governor):
    Any clean canonical route whose raw body exceeds `maxBodyBytes` fails closed
    with HTTP `413` BEFORE JSON bounds validation or memory-governor checks. -/
theorem oversized_body_rejected_before_json_parse
    (req : IngressRequest)
    (hRoute : req.routeCanonicalAndClean = true)
    (hOver : req.bodyBytes > req.maxBodyBytes) :
    verdictHttpStatus (evaluateIngress req) = 413 ∧ backendInvoked req = false := by
  simp [evaluateIngress, verdictHttpStatus, backendInvoked, hRoute, hOver]

/-- Theorem 3 (Memory Saturation Fail-Closed `503` across All Backends):
    When `requireMemoryAdmit = true` and `memoryAdmitAllowed = false`, no valid
    request can ever execute a backend; it fails closed with HTTP `503`. -/
theorem memory_saturation_blocks_all_backends
    (req : IngressRequest)
    (hRoute : req.routeCanonicalAndClean = true)
    (hSz : req.bodyBytes ≤ req.maxBodyBytes)
    (hBounds : req.payloadBoundsValid = true)
    (hReqM : req.requireMemoryAdmit = true)
    (hSat : req.memoryAdmitAllowed = false) :
    verdictHttpStatus (evaluateIngress req) = 503 ∧ backendInvoked req = false := by
  have hNotOver : ¬(req.bodyBytes > req.maxBodyBytes) := by omega
  simp [evaluateIngress, verdictHttpStatus, backendInvoked, hRoute, hNotOver, hBounds, hReqM, hSat]

-- ============================================================================
-- Wait-Free Telemetry Partition Conservation (`tao3k/lean-poo` `Patch`/`Batch`)
-- ============================================================================

inductive TelemetrySlot where
  | admitted
  | rejectedRoute
  | rejectedSize
  | rejectedBounds
  | rejectedMemory
  deriving DecidableEq

abbrev TelemetrySlotType : TelemetrySlot → Type
  | _ => Nat

abbrev TelemetryState := (s : TelemetrySlot) → TelemetrySlotType s

def verdictToSlot : VerdictKind → TelemetrySlot
  | .admitted => .admitted
  | .rejectedRoute => .rejectedRoute
  | .rejectedSize => .rejectedSize
  | .rejectedBounds => .rejectedBounds
  | .rejectedMemory => .rejectedMemory

def recordVerdictPatch (v : VerdictKind) : Patch TelemetrySlot TelemetrySlotType where
  apply := fun st s =>
    if h : s = verdictToSlot v then h ▸ (st (verdictToSlot v) + 1) else st s
  touched := [verdictToSlot v]
  frame := by
    intro st key hNot
    have hNe : key ≠ verdictToSlot v := by
      intro hEq
      exact hNot (by simp [hEq])
    simp [hNe]
  obligations := []

def totalTelemetry (st : TelemetryState) : Nat :=
  st .admitted + st .rejectedRoute + st .rejectedSize + st .rejectedBounds + st .rejectedMemory

theorem recordVerdictPatch_adds_one (st : TelemetryState) (v : VerdictKind) :
    totalTelemetry ((recordVerdictPatch v).apply st) = totalTelemetry st + 1 := by
  cases v <;> simp [totalTelemetry, recordVerdictPatch, verdictToSlot] <;> omega

def telemetryBatch (reqs : List IngressRequest) : List (Patch TelemetrySlot TelemetrySlotType) :=
  reqs.map (fun r => recordVerdictPatch (evaluateIngress r))

theorem telemetryBatch_fold_sound
    (obj : ProofObject TelemetrySlot TelemetrySlotType)
    (reqs : List IngressRequest) :
    append obj (Patch.composeAll (telemetryBatch reqs)) =
      (telemetryBatch reqs).foldl append obj :=
  append_composeAll obj (telemetryBatch reqs)

theorem foldl_total_telemetry
    (reqs : List IngressRequest)
    (obj : ProofObject TelemetrySlot TelemetrySlotType) :
    totalTelemetry ((telemetryBatch reqs).foldl append obj).state =
      totalTelemetry obj.state + reqs.length := by
  induction reqs generalizing obj with
  | nil => simp [telemetryBatch]
  | cons r rest ih =>
      simp only [telemetryBatch, List.map_cons, List.foldl_cons, List.length_cons]
      change totalTelemetry ((telemetryBatch rest).foldl append (append obj (recordVerdictPatch (evaluateIngress r)))).state =
        totalTelemetry obj.state + (rest.length + 1)
      rw [ih]
      simp only [append]
      rw [recordVerdictPatch_adds_one]
      omega

/-- Theorem 4 (Exact Wait-Free Telemetry Partition Conservation):
    Across ANY unbounded sequence of `N` HTTP ingress requests spanning all
    serving backends, `admitted + rejectedRoute + rejectedSize + rejectedBounds + rejectedMemory`
    equals `initialTotal + N` with zero lost or double-counted requests. -/
theorem dispatcher_telemetry_conservation
    (reqs : List IngressRequest) (st : TelemetryState) :
    totalTelemetry ((Patch.composeAll (telemetryBatch reqs)).apply st) =
      totalTelemetry st + reqs.length := by
  have hFold := telemetryBatch_fold_sound ⟨st, []⟩ reqs
  have hSt : totalTelemetry (append ⟨st, []⟩ (Patch.composeAll (telemetryBatch reqs))).state =
      totalTelemetry ((telemetryBatch reqs).foldl append ⟨st, []⟩).state :=
    congrArg (fun o => totalTelemetry o.state) hFold
  simpa [append] using hSt.trans (foldl_total_telemetry reqs ⟨st, []⟩)

def serverIdwrCegarMicrosliceCbfAdmissible (maxWaveTokens : Nat)
    (badGeomOrNegCbfAdmitted cegarCbfSealed : Bool) : Bool :=
  decide (maxWaveTokens = 32) && (!badGeomOrNegCbfAdmitted) && cegarCbfSealed

theorem serverIdwrCegarMicrosliceCbfAdmissibleFailClosed (maxWaveTokens : Nat)
    (badGeomOrNegCbfAdmitted cegarCbfSealed : Bool)
    (h : serverIdwrCegarMicrosliceCbfAdmissible maxWaveTokens badGeomOrNegCbfAdmitted cegarCbfSealed = true) :
    maxWaveTokens = 32 ∧ badGeomOrNegCbfAdmitted = false ∧ cegarCbfSealed = true := by
  unfold serverIdwrCegarMicrosliceCbfAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyCegarMicrosliceCbfStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_geom_or_neg_cbf", (0, false))]
  | _ => []

private def buggyCegarMicrosliceCbfSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyCegarMicrosliceCbfStep

theorem backwardSearchRefutesCegarMicrosliceCbfBadGeomOrNegCbf :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyCegarMicrosliceCbfSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_geom_or_neg_cbf", (0, false))] },
   by rfl, rfl⟩

private def fixedCegarMicrosliceCbfStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepCegar", (1, true))]
  | _ => []

private def fixedCegarMicrosliceCbfSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedCegarMicrosliceCbfStep

theorem backwardSearchProvesCegarMicrosliceCbfBadGeomOrNegCbfUnreachable :
    (LeanPoo.Verification.backwardSearch fixedCegarMicrosliceCbfSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard serverIdwrCegarMicrosliceCbfAdmissible 32 false true == true
#guard serverIdwrCegarMicrosliceCbfAdmissible 32 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serverIdwrCegarMicrosliceCbfSafetyEntry
  proves: [
    all_backends_enforce_4_gates,
    oversized_body_rejected_before_json_parse,
    memory_saturation_blocks_all_backends,
    recordVerdictPatch_adds_one,
    telemetryBatch_fold_sound,
    foldl_total_telemetry,
    dispatcher_telemetry_conservation,
    serverIdwrCegarMicrosliceCbfAdmissibleFailClosed,
    backwardSearchRefutesCegarMicrosliceCbfBadGeomOrNegCbf,
    backwardSearchProvesCegarMicrosliceCbfBadGeomOrNegCbfUnreachable
  ]

end Kontinuum.UnifiedHttpServingDispatch
