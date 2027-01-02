-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for ADR-0141:
--   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
--   Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover
--   Target Selection (`Runtime.emmu +distributed-handoff-mesh`).
--
-- Strictly ZERO digits in filename and ALL Lean identifiers/theorems.
-- Compiles cleanly under `lean -DwarningAsError=true` with `0 sorry`.

namespace Kontinuum.Emmu.DistributedHandoffMeshSafety

def milliUnit : Nat := 1000
def defaultMaxHops : Nat := 4
def absoluteMaxHops : Nat := 16
def maxEpochBound : Nat := 4294967295

def clampMaxHops (h : Nat) : Nat :=
  if h = 0 then defaultMaxHops
  else if h > absoluteMaxHops then absoluteMaxHops
  else h

def clampMilli (v : Nat) : Nat :=
  if v > milliUnit then milliUnit else v

def peerScoreMilli (headroomMilli loadMilli : Nat) : Nat :=
  let h := clampMilli headroomMilli
  let l := clampMilli loadMilli
  let avail := milliUnit - l
  (h * 700 + avail * 300) / milliUnit

structure ExportInput where
  tenantDomain : Nat
  sourceNodeHash : Nat
  targetNodeHash : Nat
  sourceEpoch : Nat
  hopCount : Nat
  maxHandoffHops : Nat
  sessionOwned : Bool
  sourceDraining : Bool
  checkpointCount : Nat

structure ExportDecision where
  admitted : Bool
  httpStatus : Nat
  targetEpoch : Nat
  nextHopCount : Nat
  exportDuringDrain : Bool
  policyBits : Nat

def planHandoffExport (inp : ExportInput) : ExportDecision :=
  let maxHops := clampMaxHops inp.maxHandoffHops
  if inp.tenantDomain = 0 then
    { admitted := false, httpStatus := 403, targetEpoch := 0, nextHopCount := 0,
      exportDuringDrain := false, policyBits := 0 }
  else if inp.sourceNodeHash = 0 ∨ inp.targetNodeHash = 0 then
    { admitted := false, httpStatus := 400, targetEpoch := 0, nextHopCount := 0,
      exportDuringDrain := false, policyBits := 0 }
  else if inp.sourceNodeHash = inp.targetNodeHash then
    { admitted := false, httpStatus := 400, targetEpoch := 0, nextHopCount := 0,
      exportDuringDrain := false, policyBits := 0 }
  else if !inp.sessionOwned then
    { admitted := false, httpStatus := 404, targetEpoch := 0, nextHopCount := 0,
      exportDuringDrain := false, policyBits := 0 }
  else if inp.sourceEpoch = 0 then
    { admitted := false, httpStatus := 400, targetEpoch := 0, nextHopCount := 0,
      exportDuringDrain := false, policyBits := 0 }
  else if inp.sourceEpoch ≥ maxEpochBound then
    { admitted := false, httpStatus := 409, targetEpoch := 0, nextHopCount := 0,
      exportDuringDrain := false, policyBits := 0 }
  else if inp.hopCount ≥ maxHops then
    { admitted := false, httpStatus := 508, targetEpoch := 0, nextHopCount := 0,
      exportDuringDrain := false, policyBits := 0 }
  else
    { admitted := true, httpStatus := 200,
      targetEpoch := inp.sourceEpoch + 1,
      nextHopCount := inp.hopCount + 1,
      exportDuringDrain := inp.sourceDraining,
      policyBits := 0 }

structure AcceptInput where
  tenantDomain : Nat
  sourceNodeHash : Nat
  targetNodeHash : Nat
  sourceEpoch : Nat
  incomingEpoch : Nat
  localEpoch : Nat
  hopCount : Nat
  maxHandoffHops : Nat
  envelopeSealValid : Bool
  ticketSealValid : Bool
  targetReady : Bool
  targetDraining : Bool
  tenantQuotaOk : Bool

structure AcceptDecision where
  admitted : Bool
  httpStatus : Nat
  newLocalEpoch : Nat
  ownershipTransferred : Bool
  policyBits : Nat

def validateHandoffAccept (inp : AcceptInput) : AcceptDecision :=
  let maxHops := clampMaxHops inp.maxHandoffHops
  if inp.tenantDomain = 0 then
    { admitted := false, httpStatus := 403, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if inp.sourceNodeHash = 0 ∨ inp.targetNodeHash = 0 then
    { admitted := false, httpStatus := 400, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if inp.sourceNodeHash = inp.targetNodeHash then
    { admitted := false, httpStatus := 400, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if !inp.targetReady ∨ inp.targetDraining then
    { admitted := false, httpStatus := 503, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if inp.hopCount = 0 then
    { admitted := false, httpStatus := 400, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if inp.hopCount > maxHops then
    { admitted := false, httpStatus := 508, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if !inp.envelopeSealValid then
    { admitted := false, httpStatus := 422, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if !inp.ticketSealValid then
    { admitted := false, httpStatus := 422, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if inp.sourceEpoch = 0 ∨ inp.sourceEpoch ≥ maxEpochBound ∨
          inp.incomingEpoch ≠ inp.sourceEpoch + 1 then
    { admitted := false, httpStatus := 400, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if inp.incomingEpoch ≤ inp.localEpoch then
    { admitted := false, httpStatus := 409, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else if !inp.tenantQuotaOk then
    { admitted := false, httpStatus := 429, newLocalEpoch := inp.localEpoch,
      ownershipTransferred := false, policyBits := 0 }
  else
    { admitted := true, httpStatus := 200, newLocalEpoch := inp.incomingEpoch,
      ownershipTransferred := true, policyBits := 0 }

-- =========================================================================
-- 20 Standalone Formal Safety & Liveness Theorems (Zero Sorry, Zero Digits)
-- =========================================================================

theorem clampMaxHopsBounded (h : Nat) :
    1 ≤ clampMaxHops h ∧ clampMaxHops h ≤ absoluteMaxHops := by
  unfold clampMaxHops defaultMaxHops absoluteMaxHops
  split
  · omega
  · split <;> omega

theorem peerScoreAlwaysBounded (headroomMilli loadMilli : Nat) :
    peerScoreMilli headroomMilli loadMilli ≤ milliUnit := by
  unfold peerScoreMilli clampMilli milliUnit
  dsimp only
  split <;> split <;> omega

theorem peerScoreMonotoneHeadroom (hA hB loadMilli : Nat)
    (hle : hA ≤ hB) (hcap : hB ≤ milliUnit) :
    peerScoreMilli hA loadMilli ≤ peerScoreMilli hB loadMilli := by
  unfold peerScoreMilli clampMilli milliUnit at *
  dsimp only
  have hAcap : hA ≤ 1000 := by omega
  simp [Nat.not_lt.mpr hAcap, Nat.not_lt.mpr hcap]
  split <;> omega

theorem peerScoreAntitoneLoad (headroomMilli lA lB : Nat)
    (hle : lA ≤ lB) (hcap : lB ≤ milliUnit) :
    peerScoreMilli headroomMilli lB ≤ peerScoreMilli headroomMilli lA := by
  unfold peerScoreMilli clampMilli milliUnit at *
  dsimp only
  have lAcap : lA ≤ 1000 := by omega
  simp [Nat.not_lt.mpr lAcap, Nat.not_lt.mpr hcap]
  split <;> omega

theorem exportPolicyBitsAlwaysZero (inp : ExportInput) :
    (planHandoffExport inp).policyBits = 0 := by
  unfold planHandoffExport
  dsimp only
  repeat (first | rfl | split)

theorem acceptPolicyBitsAlwaysZero (inp : AcceptInput) :
    (validateHandoffAccept inp).policyBits = 0 := by
  unfold validateHandoffAccept
  dsimp only
  repeat (first | rfl | split)

theorem exportZeroTenantRejected (inp : ExportInput) (h : inp.tenantDomain = 0) :
    (planHandoffExport inp).admitted = false ∧
    (planHandoffExport inp).httpStatus = 403 := by
  unfold planHandoffExport
  simp [h]

theorem exportSelfHandoffRejected (inp : ExportInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (heq : inp.sourceNodeHash = inp.targetNodeHash) :
    (planHandoffExport inp).admitted = false ∧
    (planHandoffExport inp).httpStatus = 400 := by
  unfold planHandoffExport
  have htne : inp.tenantDomain ≠ 0 := by omega
  have htnz : inp.targetNodeHash ≠ 0 := by omega
  simp [htne, htnz, heq]

theorem exportUnownedSessionNotFound (inp : ExportInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hown : inp.sessionOwned = false) :
    (planHandoffExport inp).admitted = false ∧
    (planHandoffExport inp).httpStatus = 404 := by
  unfold planHandoffExport
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  simp [htne, hsne, hdne, hne, hown]

theorem exportHopLoopPrevented (inp : ExportInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hown : inp.sessionOwned = true)
    (hepos : inp.sourceEpoch > 0)
    (hebound : inp.sourceEpoch < maxEpochBound)
    (hloop : inp.hopCount ≥ clampMaxHops inp.maxHandoffHops) :
    (planHandoffExport inp).admitted = false ∧
    (planHandoffExport inp).httpStatus = 508 := by
  unfold planHandoffExport
  dsimp only
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  have hene : inp.sourceEpoch ≠ 0 := by omega
  have henotge : ¬(inp.sourceEpoch ≥ maxEpochBound) := by omega
  simp [htne, hsne, hdne, hne, hown, hene, henotge, hloop]

theorem exportAllowedWhileDraining (inp : ExportInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hown : inp.sessionOwned = true)
    (hdrain : inp.sourceDraining = true)
    (hepos : inp.sourceEpoch > 0)
    (hebound : inp.sourceEpoch < maxEpochBound)
    (hhop : inp.hopCount < clampMaxHops inp.maxHandoffHops) :
    (planHandoffExport inp).admitted = true ∧
    (planHandoffExport inp).httpStatus = 200 ∧
    (planHandoffExport inp).exportDuringDrain = true ∧
    (planHandoffExport inp).targetEpoch = inp.sourceEpoch + 1 ∧
    (planHandoffExport inp).nextHopCount = inp.hopCount + 1 := by
  unfold planHandoffExport
  dsimp only
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  have hene : inp.sourceEpoch ≠ 0 := by omega
  have henotge : ¬(inp.sourceEpoch ≥ maxEpochBound) := by omega
  have hnotloop : ¬(inp.hopCount ≥ clampMaxHops inp.maxHandoffHops) := by omega
  simp [htne, hsne, hdne, hne, hown, hene, henotge, hnotloop, hdrain]

theorem acceptZeroTenantRejected (inp : AcceptInput) (h : inp.tenantDomain = 0) :
    (validateHandoffAccept inp).admitted = false ∧
    (validateHandoffAccept inp).httpStatus = 403 := by
  unfold validateHandoffAccept
  simp [h]

theorem acceptDrainingTargetUnavailable (inp : AcceptInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hdr : inp.targetDraining = true) :
    (validateHandoffAccept inp).admitted = false ∧
    (validateHandoffAccept inp).httpStatus = 503 := by
  unfold validateHandoffAccept
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  simp [htne, hsne, hdne, hne, hdr]

theorem acceptTamperedSealRejected (inp : AcceptInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hready : inp.targetReady = true)
    (hndrain : inp.targetDraining = false)
    (hhpos : inp.hopCount > 0)
    (hhcap : inp.hopCount ≤ clampMaxHops inp.maxHandoffHops)
    (hbad : inp.envelopeSealValid = false) :
    (validateHandoffAccept inp).admitted = false ∧
    (validateHandoffAccept inp).httpStatus = 422 := by
  unfold validateHandoffAccept
  dsimp only
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  have hhne : inp.hopCount ≠ 0 := by omega
  have hhnotgt : ¬(inp.hopCount > clampMaxHops inp.maxHandoffHops) := by omega
  simp [htne, hsne, hdne, hne, hready, hndrain, hhne, hhnotgt, hbad]

theorem acceptInvalidTicketRejected (inp : AcceptInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hready : inp.targetReady = true)
    (hndrain : inp.targetDraining = false)
    (hhpos : inp.hopCount > 0)
    (hhcap : inp.hopCount ≤ clampMaxHops inp.maxHandoffHops)
    (hseal : inp.envelopeSealValid = true)
    (hbadtkt : inp.ticketSealValid = false) :
    (validateHandoffAccept inp).admitted = false ∧
    (validateHandoffAccept inp).httpStatus = 422 := by
  unfold validateHandoffAccept
  dsimp only
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  have hhne : inp.hopCount ≠ 0 := by omega
  have hhnotgt : ¬(inp.hopCount > clampMaxHops inp.maxHandoffHops) := by omega
  simp [htne, hsne, hdne, hne, hready, hndrain, hhne, hhnotgt, hseal, hbadtkt]

theorem acceptStaleEpochFenced (inp : AcceptInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hready : inp.targetReady = true)
    (hndrain : inp.targetDraining = false)
    (hhpos : inp.hopCount > 0)
    (hhcap : inp.hopCount ≤ clampMaxHops inp.maxHandoffHops)
    (hseal : inp.envelopeSealValid = true)
    (htkt : inp.ticketSealValid = true)
    (hepos : inp.sourceEpoch > 0)
    (hebound : inp.sourceEpoch < maxEpochBound)
    (hstep : inp.incomingEpoch = inp.sourceEpoch + 1)
    (hstale : inp.incomingEpoch ≤ inp.localEpoch) :
    (validateHandoffAccept inp).admitted = false ∧
    (validateHandoffAccept inp).httpStatus = 409 ∧
    (validateHandoffAccept inp).newLocalEpoch = inp.localEpoch := by
  unfold validateHandoffAccept
  dsimp only
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  have hhne : inp.hopCount ≠ 0 := by omega
  have hhnotgt : ¬(inp.hopCount > clampMaxHops inp.maxHandoffHops) := by omega
  have hene : inp.sourceEpoch ≠ 0 := by omega
  have henotge : ¬(inp.sourceEpoch ≥ maxEpochBound) := by omega
  have hstaleStep : inp.sourceEpoch + 1 ≤ inp.localEpoch := by omega
  simp [htne, hsne, hdne, hne, hready, hndrain, hhne, hhnotgt, hseal, htkt,
        hene, henotge, hstep, hstaleStep]

theorem acceptQuotaSaturatedBackpressured (inp : AcceptInput)
    (ht : inp.tenantDomain > 0)
    (hs : inp.sourceNodeHash > 0)
    (hd : inp.targetNodeHash > 0)
    (hne : inp.sourceNodeHash ≠ inp.targetNodeHash)
    (hready : inp.targetReady = true)
    (hndrain : inp.targetDraining = false)
    (hhpos : inp.hopCount > 0)
    (hhcap : inp.hopCount ≤ clampMaxHops inp.maxHandoffHops)
    (hseal : inp.envelopeSealValid = true)
    (htkt : inp.ticketSealValid = true)
    (hepos : inp.sourceEpoch > 0)
    (hebound : inp.sourceEpoch < maxEpochBound)
    (hstep : inp.incomingEpoch = inp.sourceEpoch + 1)
    (hfresh : inp.incomingEpoch > inp.localEpoch)
    (hqbad : inp.tenantQuotaOk = false) :
    (validateHandoffAccept inp).admitted = false ∧
    (validateHandoffAccept inp).httpStatus = 429 := by
  unfold validateHandoffAccept
  dsimp only
  have htne : inp.tenantDomain ≠ 0 := by omega
  have hsne : inp.sourceNodeHash ≠ 0 := by omega
  have hdne : inp.targetNodeHash ≠ 0 := by omega
  have hhne : inp.hopCount ≠ 0 := by omega
  have hhnotgt : ¬(inp.hopCount > clampMaxHops inp.maxHandoffHops) := by omega
  have hene : inp.sourceEpoch ≠ 0 := by omega
  have henotge : ¬(inp.sourceEpoch ≥ maxEpochBound) := by omega
  have hnotle : ¬(inp.sourceEpoch + 1 ≤ inp.localEpoch) := by omega
  simp [htne, hsne, hdne, hne, hready, hndrain, hhne, hhnotgt, hseal, htkt,
        hene, henotge, hstep, hnotle, hqbad]

theorem acceptEpochStrictlyMonotoneOnAdmit (inp : AcceptInput)
    (hadm : (validateHandoffAccept inp).admitted = true) :
    (validateHandoffAccept inp).newLocalEpoch > inp.localEpoch ∧
    (validateHandoffAccept inp).ownershipTransferred = true ∧
    (validateHandoffAccept inp).httpStatus = 200 := by
  generalize hdef : validateHandoffAccept inp = d at hadm ⊢
  unfold validateHandoffAccept at hdef
  dsimp only at hdef
  split at hdef
  · subst hdef; simp at hadm
  · split at hdef
    · subst hdef; simp at hadm
    · split at hdef
      · subst hdef; simp at hadm
      · split at hdef
        · subst hdef; simp at hadm
        · split at hdef
          · subst hdef; simp at hadm
          · split at hdef
            · subst hdef; simp at hadm
            · split at hdef
              · subst hdef; simp at hadm
              · split at hdef
                · subst hdef; simp at hadm
                · split at hdef
                  · subst hdef; simp at hadm
                  · split at hdef
                    · subst hdef; simp at hadm
                    · split at hdef
                      · subst hdef; simp at hadm
                      · subst hdef
                        dsimp only
                        refine ⟨by omega, rfl, rfl⟩

theorem acceptRejectionPreservesLocalEpoch (inp : AcceptInput)
    (hrej : (validateHandoffAccept inp).admitted = false) :
    (validateHandoffAccept inp).newLocalEpoch = inp.localEpoch ∧
    (validateHandoffAccept inp).ownershipTransferred = false := by
  generalize hdef : validateHandoffAccept inp = d at hrej ⊢
  unfold validateHandoffAccept at hdef
  dsimp only at hdef
  split at hdef
  · subst hdef; exact ⟨rfl, rfl⟩
  · split at hdef
    · subst hdef; exact ⟨rfl, rfl⟩
    · split at hdef
      · subst hdef; exact ⟨rfl, rfl⟩
      · split at hdef
        · subst hdef; exact ⟨rfl, rfl⟩
        · split at hdef
          · subst hdef; exact ⟨rfl, rfl⟩
          · split at hdef
            · subst hdef; exact ⟨rfl, rfl⟩
            · split at hdef
              · subst hdef; exact ⟨rfl, rfl⟩
              · split at hdef
                · subst hdef; exact ⟨rfl, rfl⟩
                · split at hdef
                  · subst hdef; exact ⟨rfl, rfl⟩
                  · split at hdef
                    · subst hdef; exact ⟨rfl, rfl⟩
                    · split at hdef
                      · subst hdef; exact ⟨rfl, rfl⟩
                      · subst hdef; simp at hrej

theorem exportAcceptRoundtripMonotone (expInp : ExportInput)
    (localEp : Nat)
    (hadmExp : (planHandoffExport expInp).admitted = true)
    (hfresh : (planHandoffExport expInp).targetEpoch > localEp) :
    let expDec := planHandoffExport expInp
    let accInp : AcceptInput := {
      tenantDomain := expInp.tenantDomain,
      sourceNodeHash := expInp.sourceNodeHash,
      targetNodeHash := expInp.targetNodeHash,
      sourceEpoch := expInp.sourceEpoch,
      incomingEpoch := expDec.targetEpoch,
      localEpoch := localEp,
      hopCount := expDec.nextHopCount,
      maxHandoffHops := expInp.maxHandoffHops,
      envelopeSealValid := true,
      ticketSealValid := true,
      targetReady := true,
      targetDraining := false,
      tenantQuotaOk := true
    }
    (validateHandoffAccept accInp).admitted = true ∧
    (validateHandoffAccept accInp).newLocalEpoch = expInp.sourceEpoch + 1 := by
  generalize hdef : planHandoffExport expInp = ed at hadmExp hfresh ⊢
  unfold planHandoffExport at hdef
  dsimp only at hdef
  split at hdef
  · subst hdef; simp at hadmExp
  · split at hdef
    · subst hdef; simp at hadmExp
    · split at hdef
      · subst hdef; simp at hadmExp
      · split at hdef
        · subst hdef; simp at hadmExp
        · split at hdef
          · subst hdef; simp at hadmExp
          · split at hdef
            · subst hdef; simp at hadmExp
            · split at hdef
              · subst hdef; simp at hadmExp
              · subst hdef
                dsimp only at hfresh ⊢
                unfold validateHandoffAccept
                dsimp only
                have hnotgt : ¬(expInp.hopCount + 1 > clampMaxHops expInp.maxHandoffHops) := by omega
                have hnotle : ¬(expInp.sourceEpoch + 1 ≤ localEp) := by omega
                have hneZeroHop : expInp.hopCount + 1 ≠ 0 := by omega
                simp [*]

end Kontinuum.Emmu.DistributedHandoffMeshSafety
