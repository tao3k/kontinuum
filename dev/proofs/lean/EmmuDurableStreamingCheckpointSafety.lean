/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Gate-1 Formal Machine-Checked Safety Proofs for Crash-Resumable Dual-Slot
  Cryptographically-Sealed Streaming Silicon Checkpoints
  (`Runtime.emmu +durable-streaming-checkpoint`).

  Standalone zero-import Lean 4 specification (0 sorry, -DwarningAsError=true).
  Zero digits in filename, namespace, types, and theorem identifiers.
-/

namespace Kontinuum.Emmu.DurableStreamingCheckpoint

def maxTotalTokens : Nat := 65536
def maxChunkTokens : Nat := 256
def canonicalMagic : Nat := 1262768963
def canonicalSchema : Nat := 1

inductive SlotStatus where
  | valid
  | absent
  | corrupt
  | tampered
  | invalidSchema
  | tenantMismatch
  | geometryMismatch
  | expired
  deriving DecidableEq, Repr

inductive SlotOrigin where
  | none
  | primary
  | previous
  deriving DecidableEq, Repr

inductive RecoveryStatus where
  | ok
  | tenantDenied
  | expired
  | geometryMismatch
  | bothRejected
  | cursorConflict
  deriving DecidableEq, Repr

inductive RotationAction where
  | skipAbsent
  | promote
  | skipPoisoned
  | rejectRegress
  deriving DecidableEq, Repr

structure CheckpointRecord where
  magic             : Nat
  schemaVersion     : Nat
  tenantDomain      : Nat
  sessionKeyHash    : Nat
  epochGen          : Nat
  totalTokens       : Nat
  committedSeq      : Nat
  chunkTokens       : Nat
  createdMs         : Nat
  ttlMs             : Nat
  quarantineLatched : Bool
  auditExact        : Bool
  geometryDigest    : Nat
  deriving DecidableEq, Repr

structure RecoveryPlan where
  admitted              : Bool
  httpStatus            : Nat
  recoveryStatus        : RecoveryStatus
  chosenOrigin          : SlotOrigin
  fallbackUsed          : Bool
  selfHealPrimary       : Bool
  effectiveQuarantine   : Bool
  effectiveAuditExact   : Bool
  forceFullRestore      : Bool
  allowEscapeCompaction : Bool
  recoveredEpochGen     : Nat
  nextEpochGen          : Nat
  emitStart             : Nat
  emitEnd               : Nat
  emitCount             : Nat
  nextCommittedSeq      : Nat
  isDone                : Bool
  deriving DecidableEq, Repr

structure RotationPlan where
  allowWrite          : Bool
  rotatePrimaryToPrev : Bool
  action              : RotationAction
  httpStatus          : Nat
  deriving DecidableEq, Repr

def validateStructural (r : CheckpointRecord) : Bool :=
  decide (r.magic = canonicalMagic) &&
  decide (r.schemaVersion = canonicalSchema) &&
  decide (r.tenantDomain > 0) &&
  decide (r.sessionKeyHash > 0) &&
  decide (r.epochGen > 0) &&
  decide (r.totalTokens > 0) &&
  decide (r.totalTokens <= maxTotalTokens) &&
  decide (r.committedSeq <= r.totalTokens) &&
  decide (r.chunkTokens > 0) &&
  decide (r.chunkTokens <= maxChunkTokens) &&
  decide (r.ttlMs > 0) &&
  decide (r.geometryDigest > 0)

def evaluateSlot
    (present parseOk sealVerified : Bool)
    (rec : CheckpointRecord)
    (reqTenant expectedSessionHash expectedGeomDigest nowMs : Nat) : SlotStatus :=
  if !present then SlotStatus.absent
  else if !parseOk then SlotStatus.corrupt
  else if !sealVerified then SlotStatus.tampered
  else if !validateStructural rec then SlotStatus.invalidSchema
  else if expectedSessionHash = 0 || rec.sessionKeyHash != expectedSessionHash then SlotStatus.tampered
  else if reqTenant = 0 || rec.tenantDomain != reqTenant then SlotStatus.tenantMismatch
  else if expectedGeomDigest = 0 || rec.geometryDigest != expectedGeomDigest then SlotStatus.geometryMismatch
  else if nowMs < rec.createdMs || nowMs - rec.createdMs > rec.ttlMs then SlotStatus.expired
  else SlotStatus.valid

def rejectedRecoveryPlan (http : Nat) (st : RecoveryStatus) (liveFw : Bool) : RecoveryPlan :=
  { admitted              := false
    httpStatus            := http
    recoveryStatus        := st
    chosenOrigin          := SlotOrigin.none
    fallbackUsed          := false
    selfHealPrimary       := false
    effectiveQuarantine   := liveFw
    effectiveAuditExact   := liveFw
    forceFullRestore      := liveFw
    allowEscapeCompaction := !liveFw
    recoveredEpochGen     := 0
    nextEpochGen          := 0
    emitStart             := 0
    emitEnd               := 0
    emitCount             := 0
    nextCommittedSeq      := 0
    isDone                := false }

def finishWinnerPlan
    (winner : CheckpointRecord)
    (origin : SlotOrigin)
    (fallback heal liveFw : Bool)
    (clientCursor : Nat) : RecoveryPlan :=
  let effQ := winner.quarantineLatched || liveFw
  let effA := winner.auditExact || effQ
  if clientCursor != winner.committedSeq then
    { admitted              := false
      httpStatus            := 409
      recoveryStatus        := RecoveryStatus.cursorConflict
      chosenOrigin          := origin
      fallbackUsed          := fallback
      selfHealPrimary       := heal
      effectiveQuarantine   := effQ
      effectiveAuditExact   := effA
      forceFullRestore      := effQ
      allowEscapeCompaction := !effQ
      recoveredEpochGen     := winner.epochGen
      nextEpochGen          := 0
      emitStart             := 0
      emitEnd               := 0
      emitCount             := 0
      nextCommittedSeq      := 0
      isDone                := false }
  else
    let rem  := winner.totalTokens - winner.committedSeq
    let step := Nat.min rem winner.chunkTokens
    let eEnd := winner.committedSeq + step
    { admitted              := true
      httpStatus            := 200
      recoveryStatus        := RecoveryStatus.ok
      chosenOrigin          := origin
      fallbackUsed          := fallback
      selfHealPrimary       := heal
      effectiveQuarantine   := effQ
      effectiveAuditExact   := effA
      forceFullRestore      := effQ
      allowEscapeCompaction := !effQ
      recoveredEpochGen     := winner.epochGen
      nextEpochGen          := winner.epochGen + 1
      emitStart             := winner.committedSeq
      emitEnd               := eEnd
      emitCount             := step
      nextCommittedSeq      := eEnd
      isDone                := decide (eEnd >= winner.totalTokens) }

def planDualSlotRecovery
    (aPres aParse aSeal : Bool) (recA : CheckpointRecord)
    (bPres bParse bSeal : Bool) (recB : CheckpointRecord)
    (reqTenant expectedSessionHash expectedGeomDigest nowMs clientCursor : Nat)
    (liveFw : Bool) : RecoveryPlan :=
  if reqTenant = 0 then
    rejectedRecoveryPlan 403 RecoveryStatus.tenantDenied liveFw
  else
    let sa := evaluateSlot aPres aParse aSeal recA reqTenant expectedSessionHash expectedGeomDigest nowMs
    let sb := evaluateSlot bPres bParse bSeal recB reqTenant expectedSessionHash expectedGeomDigest nowMs
    if sa = SlotStatus.valid && sb = SlotStatus.valid then
      if recB.epochGen > recA.epochGen then
        finishWinnerPlan recB SlotOrigin.previous true true liveFw clientCursor
      else
        finishWinnerPlan recA SlotOrigin.primary false false liveFw clientCursor
    else if sa = SlotStatus.valid then
      finishWinnerPlan recA SlotOrigin.primary false false liveFw clientCursor
    else if sb = SlotStatus.valid then
      finishWinnerPlan recB SlotOrigin.previous true true liveFw clientCursor
    else if sa = SlotStatus.tenantMismatch || sb = SlotStatus.tenantMismatch then
      rejectedRecoveryPlan 403 RecoveryStatus.tenantDenied liveFw
    else if sa = SlotStatus.expired || sb = SlotStatus.expired then
      rejectedRecoveryPlan 410 RecoveryStatus.expired liveFw
    else if sa = SlotStatus.geometryMismatch || sb = SlotStatus.geometryMismatch then
      rejectedRecoveryPlan 409 RecoveryStatus.geometryMismatch liveFw
    else
      rejectedRecoveryPlan 409 RecoveryStatus.bothRejected liveFw

def planPrimaryRotation
    (primaryPresent primaryParseOk primarySealVerified : Bool)
    (oldRec newRec : CheckpointRecord) : RotationPlan :=
  if !validateStructural newRec then
    { allowWrite := false, rotatePrimaryToPrev := false,
      action := RotationAction.rejectRegress, httpStatus := 409 }
  else if !primaryPresent then
    { allowWrite := true, rotatePrimaryToPrev := false,
      action := RotationAction.skipAbsent, httpStatus := 200 }
  else if !primaryParseOk || !primarySealVerified || !validateStructural oldRec then
    { allowWrite := true, rotatePrimaryToPrev := false,
      action := RotationAction.skipPoisoned, httpStatus := 200 }
  else if oldRec.tenantDomain != newRec.tenantDomain ||
          oldRec.sessionKeyHash != newRec.sessionKeyHash ||
          oldRec.geometryDigest != newRec.geometryDigest ||
          newRec.epochGen <= oldRec.epochGen ||
          newRec.committedSeq < oldRec.committedSeq ||
          (oldRec.quarantineLatched && !newRec.quarantineLatched) then
    { allowWrite := false, rotatePrimaryToPrev := false,
      action := RotationAction.rejectRegress, httpStatus := 409 }
  else
    { allowWrite := true, rotatePrimaryToPrev := true,
      action := RotationAction.promote, httpStatus := 200 }

/-! ### Formal Machine-Checked Safety Theorems (18 Zero-Import Theorems) -/

theorem structuralValidRequiresNonZeroTenant (r : CheckpointRecord)
    (h : validateStructural r = true) : r.tenantDomain > 0 := by
  unfold validateStructural at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

theorem structuralValidRequiresCommittedWithinTotal (r : CheckpointRecord)
    (h : validateStructural r = true) : r.committedSeq <= r.totalTokens := by
  unfold validateStructural at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

theorem evaluateSlotAbsentRejected (parseOk sealOk : Bool) (r : CheckpointRecord)
    (t sh gd now : Nat) :
    evaluateSlot false parseOk sealOk r t sh gd now = SlotStatus.absent := by
  rfl

theorem evaluateSlotCorruptRejected (sealOk : Bool) (r : CheckpointRecord)
    (t sh gd now : Nat) :
    evaluateSlot true false sealOk r t sh gd now = SlotStatus.corrupt := by
  rfl

theorem evaluateSlotTamperedRejected (r : CheckpointRecord)
    (t sh gd now : Nat) :
    evaluateSlot true true false r t sh gd now = SlotStatus.tampered := by
  rfl

theorem evaluateSlotTenantMismatchDenied (r : CheckpointRecord)
    (t sh gd now : Nat)
    (hStruct : validateStructural r = true)
    (hShPos : sh != 0)
    (hShEq : r.sessionKeyHash = sh)
    (hTenNe : r.tenantDomain != t) :
    evaluateSlot true true true r t sh gd now = SlotStatus.tenantMismatch := by
  unfold evaluateSlot
  have hsh0 : (sh = 0) = false := by
    cases h : decide (sh = 0) <;> simp_all
  simp [hStruct, hShEq, hsh0, hTenNe]

theorem evaluateSlotGeometryMismatchRejected (r : CheckpointRecord)
    (t sh gd now : Nat)
    (hStruct : validateStructural r = true)
    (hShPos : sh > 0) (hShEq : r.sessionKeyHash = sh)
    (hTPos : t > 0) (hTEq : r.tenantDomain = t)
    (hGdNe : r.geometryDigest != gd) :
    evaluateSlot true true true r t sh gd now = SlotStatus.geometryMismatch := by
  unfold evaluateSlot
  have h1 : ¬ (sh = 0) := by omega
  have h2 : ¬ (t = 0) := by omega
  simp [hStruct, h1, h2, hShEq, hTEq, hGdNe]

theorem evaluateSlotExpiredRejected (r : CheckpointRecord)
    (t sh gd now : Nat)
    (hStruct : validateStructural r = true)
    (hShPos : sh > 0) (hShEq : r.sessionKeyHash = sh)
    (hTPos : t > 0) (hTEq : r.tenantDomain = t)
    (hGdPos : gd > 0) (hGdEq : r.geometryDigest = gd)
    (hExp : now - r.createdMs > r.ttlMs) :
    evaluateSlot true true true r t sh gd now = SlotStatus.expired := by
  unfold evaluateSlot
  have h1 : ¬ (sh = 0) := by omega
  have h2 : ¬ (t = 0) := by omega
  have h3 : ¬ (gd = 0) := by omega
  simp [hStruct, h1, h2, h3, hShEq, hTEq, hGdEq, hExp]

theorem recoveryZeroTenantFailClosedForbidden
    (aP aOk aS bP bOk bS liveFw : Bool) (recA recB : CheckpointRecord)
    (sh gd now cur : Nat) :
    let p := planDualSlotRecovery aP aOk aS recA bP bOk bS recB 0 sh gd now cur liveFw
    p.admitted = false ∧ p.httpStatus = 403 ∧ p.recoveryStatus = RecoveryStatus.tenantDenied := by
  simp [planDualSlotRecovery, rejectedRecoveryPlan]

theorem recoveryPrimaryCorruptFallsBackAndSelfHeals
    (aS liveFw : Bool) (recA recB : CheckpointRecord)
    (t sh gd now : Nat)
    (hTPos : t > 0)
    (hBValid : evaluateSlot true true true recB t sh gd now = SlotStatus.valid) :
    let p := planDualSlotRecovery true false aS recA true true true recB t sh gd now recB.committedSeq liveFw
    p.admitted = true ∧
    p.chosenOrigin = SlotOrigin.previous ∧
    p.fallbackUsed = true ∧
    p.selfHealPrimary = true := by
  have hTnz : ¬ (t = 0) := by omega
  have hA : evaluateSlot true false aS recA t sh gd now = SlotStatus.corrupt := rfl
  simp [planDualSlotRecovery, hTnz, hA, hBValid, finishWinnerPlan]

theorem recoveryPrimaryTamperedFallsBackAndSelfHeals
    (liveFw : Bool) (recA recB : CheckpointRecord)
    (t sh gd now : Nat)
    (hTPos : t > 0)
    (hBValid : evaluateSlot true true true recB t sh gd now = SlotStatus.valid) :
    let p := planDualSlotRecovery true true false recA true true true recB t sh gd now recB.committedSeq liveFw
    p.admitted = true ∧
    p.chosenOrigin = SlotOrigin.previous ∧
    p.fallbackUsed = true ∧
    p.selfHealPrimary = true := by
  have hTnz : ¬ (t = 0) := by omega
  have hA : evaluateSlot true true false recA t sh gd now = SlotStatus.tampered := rfl
  simp [planDualSlotRecovery, hTnz, hA, hBValid, finishWinnerPlan]

theorem recoveryBothValidSelectsStrictlyNewerEpoch
    (liveFw : Bool) (recA recB : CheckpointRecord)
    (t sh gd now : Nat)
    (hTPos : t > 0)
    (hAValid : evaluateSlot true true true recA t sh gd now = SlotStatus.valid)
    (hBValid : evaluateSlot true true true recB t sh gd now = SlotStatus.valid)
    (hNewer : recB.epochGen > recA.epochGen) :
    let p := planDualSlotRecovery true true true recA true true true recB t sh gd now recB.committedSeq liveFw
    p.admitted = true ∧
    p.chosenOrigin = SlotOrigin.previous ∧
    p.recoveredEpochGen = recB.epochGen ∧
    p.selfHealPrimary = true := by
  have hTnz : ¬ (t = 0) := by omega
  simp [planDualSlotRecovery, hTnz, hAValid, hBValid, hNewer, finishWinnerPlan]

theorem recoveryBothTamperedFailClosedNoAdmission
    (liveFw : Bool) (recA recB : CheckpointRecord)
    (t sh gd now cur : Nat)
    (hTPos : t > 0) :
    let p := planDualSlotRecovery true true false recA true true false recB t sh gd now cur liveFw
    p.admitted = false ∧ p.httpStatus = 409 ∧ p.recoveryStatus = RecoveryStatus.bothRejected := by
  have hTnz : ¬ (t = 0) := by omega
  simp [planDualSlotRecovery, evaluateSlot, hTnz, rejectedRecoveryPlan]

theorem recoveryQuarantineLatchMonotonicAcrossRestart
    (winner : CheckpointRecord) (origin : SlotOrigin)
    (fb heal liveFw : Bool) (cur : Nat)
    (hLatch : winner.quarantineLatched = true ∨ liveFw = true) :
    let p := finishWinnerPlan winner origin fb heal liveFw cur
    p.effectiveQuarantine = true ∧
    p.effectiveAuditExact = true ∧
    p.forceFullRestore = true ∧
    p.allowEscapeCompaction = false := by
  rcases hLatch with hW | hL
  · by_cases hc : (cur != winner.committedSeq) = true <;> simp [finishWinnerPlan, hW, hc]
  · by_cases hc : (cur != winner.committedSeq) = true <;> simp [finishWinnerPlan, hL, hc]

theorem recoveryCursorReplayOrAheadRejectedConflict
    (winner : CheckpointRecord) (origin : SlotOrigin)
    (fb heal liveFw : Bool) (cur : Nat)
    (hNe : cur ≠ winner.committedSeq) :
    let p := finishWinnerPlan winner origin fb heal liveFw cur
    p.admitted = false ∧
    p.httpStatus = 409 ∧
    p.recoveryStatus = RecoveryStatus.cursorConflict := by
  have hBne : (cur != winner.committedSeq) = true := by
    simp [bne_iff_ne, hNe]
  simp [finishWinnerPlan, hBne]

theorem rotationNeverPromotesPoisonedPrimaryToPrevious
    (oldRec newRec : CheckpointRecord)
    (hNewOk : validateStructural newRec = true) :
    let rp := planPrimaryRotation true true false oldRec newRec
    rp.allowWrite = true ∧
    rp.rotatePrimaryToPrev = false ∧
    rp.action = RotationAction.skipPoisoned := by
  simp [planPrimaryRotation, hNewOk]

theorem rotationRejectsQuarantineClearOrEpochRegression
    (oldRec newRec : CheckpointRecord)
    (hOldOk : validateStructural oldRec = true)
    (hNewOk : validateStructural newRec = true)
    (hRegress : newRec.epochGen <= oldRec.epochGen ∨
                (oldRec.quarantineLatched = true ∧ newRec.quarantineLatched = false)) :
    let rp := planPrimaryRotation true true true oldRec newRec
    rp.allowWrite = false ∧
    rp.rotatePrimaryToPrev = false ∧
    rp.action = RotationAction.rejectRegress ∧
    rp.httpStatus = 409 := by
  unfold planPrimaryRotation
  rcases hRegress with hEp | ⟨hOldQ, hNewQ⟩
  · have hLe : decide (newRec.epochGen <= oldRec.epochGen) = true := decide_eq_true hEp
    simp [hOldOk, hNewOk, hLe]
  · simp [hOldOk, hNewOk, hOldQ, hNewQ]

theorem recoveryAdmittedEmitPartitionExactAndNonOverlapping
    (winner : CheckpointRecord) (origin : SlotOrigin)
    (fb heal liveFw : Bool)
    (hBound : winner.committedSeq <= winner.totalTokens) :
    let p := finishWinnerPlan winner origin fb heal liveFw winner.committedSeq
    p.admitted = true ∧
    p.emitStart = winner.committedSeq ∧
    p.emitEnd = p.emitStart + p.emitCount ∧
    p.nextCommittedSeq = p.emitEnd ∧
    p.emitEnd <= winner.totalTokens ∧
    p.nextEpochGen = winner.epochGen + 1 := by
  have hle : (winner.totalTokens - winner.committedSeq).min winner.chunkTokens <=
             winner.totalTokens - winner.committedSeq :=
    Nat.min_le_left _ _
  simp only [finishWinnerPlan, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte]
  repeat (first | constructor | omega)

end Kontinuum.Emmu.DurableStreamingCheckpoint
