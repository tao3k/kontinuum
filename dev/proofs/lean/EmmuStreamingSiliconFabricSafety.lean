/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Standalone Zero-Import Lean 4 Formal Proof for ADR-0119:
    Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric.

  Zero digits in filename, namespace, and public theorem names.
  Mirrors `csrc/include/kont_emmu_streaming_silicon_fabric.h` 1-to-1.
-/

import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace EmmuStreamingSiliconFabricSafety

def bpsDenom : Nat := 10000
def maxHeadroomBps : Nat := 8000
def maxChunkTokens : Nat := 256
def maxTotalTokens : Nat := 65536
def u32Max : Nat := 4294967295

def validTenant (t : Nat) : Bool :=
  decide (1 ≤ t ∧ t ≤ u32Max)

def effectiveByteBudget
    (staticCap umaAvail headroomBps minReserve : Nat)
    (probeOk : Bool)
    (fallbackCap : Nat) : Nat :=
  if !probeOk then
    Nat.min staticCap fallbackCap
  else if umaAvail ≤ minReserve then
    0
  else
    let effBps := Nat.min headroomBps maxHeadroomBps
    let freeAbove := umaAvail - minReserve
    let umaCap := (freeAbove * effBps) / bpsDenom
    Nat.min staticCap umaCap

structure ByteEvictPlan where
  needEvictBytes : Nat
  admitOk : Bool
  pressureActive : Bool
deriving DecidableEq, Repr

def planByteEviction
    (activeBytes idleBytes incomingBytes effBudget : Nat) : ByteEvictPlan :=
  if incomingBytes > effBudget ∨ activeBytes > effBudget ∨ activeBytes + incomingBytes > effBudget then
    { needEvictBytes := idleBytes, admitOk := false, pressureActive := true }
  else
    let maxIdleKeep := effBudget - activeBytes - incomingBytes
    if idleBytes ≤ maxIdleKeep then
      { needEvictBytes := 0, admitOk := true, pressureActive := false }
    else
      { needEvictBytes := idleBytes - maxIdleKeep, admitOk := true, pressureActive := true }

inductive CursorStatus where
  | ok
  | done
  | replay
  | ahead
  | invalid
deriving DecidableEq, Repr

structure CursorPlan where
  status : CursorStatus
  emitStart : Nat
  emitEnd : Nat
  emitCount : Nat
deriving DecidableEq, Repr

def validateCursor
    (committedSeq resumeCursor totalTokens chunkTokens : Nat) : CursorPlan :=
  if totalTokens = 0 ∨ totalTokens > maxTotalTokens ∨
     chunkTokens = 0 ∨ chunkTokens > maxChunkTokens ∨
     committedSeq > totalTokens then
    { status := .invalid, emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0 }
  else if resumeCursor < committedSeq then
    { status := .replay, emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0 }
  else if resumeCursor > committedSeq then
    { status := .ahead, emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0 }
  else if committedSeq = totalTokens then
    { status := .done, emitStart := totalTokens, emitEnd := totalTokens, emitCount := 0 }
  else
    let rem := totalTokens - committedSeq
    let step := Nat.min rem chunkTokens
    { status := .ok, emitStart := committedSeq, emitEnd := committedSeq + step, emitCount := step }

inductive SegmentAction where
  | emitAccel
  | emitQuarantine
  | parkPressure
  | complete
  | rejectTenant
  | rejectCursor
  | rejectState
  | rejectExpired
  | rejectCapacity
deriving DecidableEq, Repr

structure SegmentPlan where
  action : SegmentAction
  effectiveAuditExact : Bool
  forceFullRestore : Bool
  allowEscapeCompaction : Bool
  pinnedLeasesRequired : Nat
  emitStart : Nat
  emitEnd : Nat
  emitCount : Nat
  nextCommittedSeq : Nat
deriving DecidableEq, Repr

def planStreamResume
    (ownerTenant reqTenant : Nat)
    (isParked : Bool)
    (createdMs ttlMs nowMs : Nat)
    (committedSeq resumeCursor totalTokens chunkTokens : Nat)
    (reqAuditExact liveFirewallQuarantined : Bool)
    (pressureSuspend byteAdmitOk : Bool) : SegmentPlan :=
  if !validTenant ownerTenant ∨ !validTenant reqTenant ∨ ownerTenant ≠ reqTenant then
    { action := .rejectTenant, effectiveAuditExact := true, forceFullRestore := false,
      allowEscapeCompaction := false, pinnedLeasesRequired := 0,
      emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0, nextCommittedSeq := committedSeq }
  else if !isParked then
    { action := .rejectState, effectiveAuditExact := true, forceFullRestore := false,
      allowEscapeCompaction := false, pinnedLeasesRequired := 0,
      emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0, nextCommittedSeq := committedSeq }
  else if nowMs < createdMs ∨ nowMs - createdMs > ttlMs then
    { action := .rejectExpired, effectiveAuditExact := true, forceFullRestore := false,
      allowEscapeCompaction := false, pinnedLeasesRequired := 0,
      emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0, nextCommittedSeq := committedSeq }
  else
    let cp := validateCursor committedSeq resumeCursor totalTokens chunkTokens
    match cp.status with
    | .replay | .ahead | .invalid =>
      { action := .rejectCursor, effectiveAuditExact := true, forceFullRestore := false,
        allowEscapeCompaction := false, pinnedLeasesRequired := 0,
        emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0, nextCommittedSeq := committedSeq }
    | .done =>
      { action := .complete, effectiveAuditExact := reqAuditExact ∨ liveFirewallQuarantined,
        forceFullRestore := false, allowEscapeCompaction := false, pinnedLeasesRequired := 0,
        emitStart := totalTokens, emitEnd := totalTokens, emitCount := 0, nextCommittedSeq := totalTokens }
    | .ok =>
      if liveFirewallQuarantined then
        { action := .emitQuarantine, effectiveAuditExact := true, forceFullRestore := true,
          allowEscapeCompaction := false, pinnedLeasesRequired := 1,
          emitStart := cp.emitStart, emitEnd := cp.emitEnd, emitCount := cp.emitCount, nextCommittedSeq := cp.emitEnd }
      else if pressureSuspend ∨ (!byteAdmitOk ∧ !reqAuditExact) then
        { action := .parkPressure, effectiveAuditExact := reqAuditExact, forceFullRestore := false,
          allowEscapeCompaction := false, pinnedLeasesRequired := 0,
          emitStart := committedSeq, emitEnd := committedSeq, emitCount := 0, nextCommittedSeq := committedSeq }
      else if reqAuditExact then
        { action := .emitQuarantine, effectiveAuditExact := true, forceFullRestore := false,
          allowEscapeCompaction := false, pinnedLeasesRequired := 1,
          emitStart := cp.emitStart, emitEnd := cp.emitEnd, emitCount := cp.emitCount, nextCommittedSeq := cp.emitEnd }
      else
        { action := .emitAccel, effectiveAuditExact := false, forceFullRestore := false,
          allowEscapeCompaction := true, pinnedLeasesRequired := 1,
          emitStart := cp.emitStart, emitEnd := cp.emitEnd, emitCount := cp.emitCount, nextCommittedSeq := cp.emitEnd }

/-! ### Formal Safety Theorems (14 zero-sorry proofs) -/

theorem effectiveByteBudgetLeStaticCap
    (staticCap umaAvail headroomBps minReserve fallbackCap : Nat) (probeOk : Bool) :
    effectiveByteBudget staticCap umaAvail headroomBps minReserve probeOk fallbackCap ≤ staticCap := by
  unfold effectiveByteBudget
  cases probeOk
  · simp [Nat.min_le_left]
  · by_cases h : umaAvail ≤ minReserve
    · simp [h]
    · simp [h, Nat.min_le_left]

theorem probeFailureFailsClosedToFallback
    (staticCap umaAvail headroomBps minReserve fallbackCap : Nat) :
    effectiveByteBudget staticCap umaAvail headroomBps minReserve false fallbackCap =
      Nat.min staticCap fallbackCap := by
  simp [effectiveByteBudget]

theorem belowReserveBudgetIsZero
    (staticCap umaAvail headroomBps minReserve fallbackCap : Nat)
    (hLow : umaAvail ≤ minReserve) :
    effectiveByteBudget staticCap umaAvail headroomBps minReserve true fallbackCap = 0 := by
  simp [effectiveByteBudget, hLow]

theorem byteEvictionNeverExceedsIdle
    (activeBytes idleBytes incomingBytes effBudget : Nat) :
    (planByteEviction activeBytes idleBytes incomingBytes effBudget).needEvictBytes ≤ idleBytes := by
  unfold planByteEviction
  by_cases h1 : incomingBytes > effBudget ∨ activeBytes > effBudget ∨ activeBytes + incomingBytes > effBudget
  · simp [h1]
  · simp only [h1, ↓reduceIte]
    by_cases h2 : idleBytes ≤ effBudget - activeBytes - incomingBytes
    · simp [h2]
    · simp only [h2, ↓reduceIte]
      omega

theorem byteAdmissionConservesBudget
    (activeBytes idleBytes incomingBytes effBudget : Nat)
    (hAdmit : (planByteEviction activeBytes idleBytes incomingBytes effBudget).admitOk = true) :
    activeBytes + (idleBytes - (planByteEviction activeBytes idleBytes incomingBytes effBudget).needEvictBytes) +
      incomingBytes ≤ effBudget := by
  unfold planByteEviction at hAdmit ⊢
  by_cases h1 : incomingBytes > effBudget ∨ activeBytes > effBudget ∨ activeBytes + incomingBytes > effBudget
  · simp [h1] at hAdmit
  · simp only [h1, ↓reduceIte] at hAdmit ⊢
    by_cases h2 : idleBytes ≤ effBudget - activeBytes - incomingBytes
    · simp only [h2, ↓reduceIte]
      omega
    · simp only [h2, ↓reduceIte]
      omega

theorem cursorReplayBlocksZeroEmit
    (committedSeq resumeCursor totalTokens chunkTokens : Nat)
    (hTotPos : 0 < totalTokens) (hTotMax : totalTokens ≤ maxTotalTokens)
    (hChkPos : 0 < chunkTokens) (hChkMax : chunkTokens ≤ maxChunkTokens)
    (hCLe : committedSeq ≤ totalTokens)
    (hReplay : resumeCursor < committedSeq) :
    (validateCursor committedSeq resumeCursor totalTokens chunkTokens).status = .replay ∧
    (validateCursor committedSeq resumeCursor totalTokens chunkTokens).emitCount = 0 := by
  unfold validateCursor
  have h1 : ¬ (totalTokens = 0 ∨ totalTokens > maxTotalTokens ∨
               chunkTokens = 0 ∨ chunkTokens > maxChunkTokens ∨
               committedSeq > totalTokens) := by omega
  simp [h1, hReplay]

theorem cursorAheadBlocksZeroEmit
    (committedSeq resumeCursor totalTokens chunkTokens : Nat)
    (hTotPos : 0 < totalTokens) (hTotMax : totalTokens ≤ maxTotalTokens)
    (hChkPos : 0 < chunkTokens) (hChkMax : chunkTokens ≤ maxChunkTokens)
    (hCLe : committedSeq ≤ totalTokens)
    (hAhead : resumeCursor > committedSeq) :
    (validateCursor committedSeq resumeCursor totalTokens chunkTokens).status = .ahead ∧
    (validateCursor committedSeq resumeCursor totalTokens chunkTokens).emitCount = 0 := by
  unfold validateCursor
  have h1 : ¬ (totalTokens = 0 ∨ totalTokens > maxTotalTokens ∨
               chunkTokens = 0 ∨ chunkTokens > maxChunkTokens ∨
               committedSeq > totalTokens) := by omega
  have h2 : ¬ (resumeCursor < committedSeq) := by omega
  simp [h1, h2, hAhead]

theorem cursorExactProgressConservesBounds
    (committedSeq totalTokens chunkTokens : Nat)
    (hTotPos : 0 < totalTokens) (hTotMax : totalTokens ≤ maxTotalTokens)
    (hChkPos : 0 < chunkTokens) (hChkMax : chunkTokens ≤ maxChunkTokens)
    (hCLt : committedSeq < totalTokens) :
    let cp := validateCursor committedSeq committedSeq totalTokens chunkTokens
    cp.status = .ok ∧
    cp.emitStart = committedSeq ∧
    cp.emitEnd = committedSeq + cp.emitCount ∧
    0 < cp.emitCount ∧
    cp.emitCount ≤ chunkTokens ∧
    cp.emitEnd ≤ totalTokens := by
  unfold validateCursor
  have h1 : ¬ (totalTokens = 0 ∨ totalTokens > maxTotalTokens ∨
               chunkTokens = 0 ∨ chunkTokens > maxChunkTokens ∨
               committedSeq > totalTokens) := by omega
  have h2 : ¬ (committedSeq < committedSeq) := by omega
  have h4 : committedSeq ≠ totalTokens := by omega
  simp only [h1, h2, h4, ↓reduceIte, Nat.min_def]
  by_cases hMin : totalTokens - committedSeq ≤ chunkTokens
  · simp only [hMin, ↓reduceIte, true_and]
    repeat (first | constructor | omega)
  · simp only [hMin, ↓reduceIte, true_and]
    repeat (first | constructor | omega)

theorem cursorDoneIsIdempotentZeroEmit
    (totalTokens chunkTokens : Nat)
    (hTotPos : 0 < totalTokens) (hTotMax : totalTokens ≤ maxTotalTokens)
    (hChkPos : 0 < chunkTokens) (hChkMax : chunkTokens ≤ maxChunkTokens) :
    let cp := validateCursor totalTokens totalTokens totalTokens chunkTokens
    cp.status = .done ∧ cp.emitCount = 0 ∧ cp.emitEnd = totalTokens := by
  unfold validateCursor
  have h1 : ¬ (totalTokens = 0 ∨ totalTokens > maxTotalTokens ∨
               chunkTokens = 0 ∨ chunkTokens > maxChunkTokens ∨
               totalTokens > totalTokens) := by omega
  simp only [h1, ↓reduceIte]
  simp

theorem adjacentChunkIntervalsAreDisjointAndContiguous
    (committedSeq totalTokens chunkTokens : Nat)
    (hTotPos : 0 < totalTokens) (hTotMax : totalTokens ≤ maxTotalTokens)
    (hChkPos : 0 < chunkTokens) (hChkMax : chunkTokens ≤ maxChunkTokens)
    (hCLt : committedSeq < totalTokens) :
    let cpFirst := validateCursor committedSeq committedSeq totalTokens chunkTokens
    let cpNext := validateCursor cpFirst.emitEnd cpFirst.emitEnd totalTokens chunkTokens
    cpFirst.emitEnd = cpNext.emitStart ∧
    cpFirst.emitCount + cpNext.emitCount ≤ totalTokens - committedSeq := by
  have hFirst := cursorExactProgressConservesBounds committedSeq totalTokens chunkTokens
                   hTotPos hTotMax hChkPos hChkMax hCLt
  dsimp only at hFirst ⊢
  rcases hFirst with ⟨_, _, hEndEq, _, _, hEndLe⟩
  by_cases hEq : (validateCursor committedSeq committedSeq totalTokens chunkTokens).emitEnd = totalTokens
  · have hDone := cursorDoneIsIdempotentZeroEmit totalTokens chunkTokens hTotPos hTotMax hChkPos hChkMax
    dsimp only at hDone
    rw [hEq]
    have hStart : (validateCursor totalTokens totalTokens totalTokens chunkTokens).emitStart = totalTokens := by
      unfold validateCursor
      have ha : ¬ (totalTokens = 0 ∨ totalTokens > maxTotalTokens ∨
                   chunkTokens = 0 ∨ chunkTokens > maxChunkTokens ∨
                   totalTokens > totalTokens) := by omega
      simp only [ha, ↓reduceIte]
      simp
    rw [hStart, hDone.2.1]
    omega
  · have hLt2 : (validateCursor committedSeq committedSeq totalTokens chunkTokens).emitEnd < totalTokens := by omega
    have hSec := cursorExactProgressConservesBounds
                   (validateCursor committedSeq committedSeq totalTokens chunkTokens).emitEnd
                   totalTokens chunkTokens hTotPos hTotMax hChkPos hChkMax hLt2
    dsimp only at hSec
    rcases hSec with ⟨_, hStart2, hEnd2, _, _, hEnd2Le⟩
    constructor
    · exact hStart2.symm
    · omega

theorem crossTenantResumeAlwaysRejected
    (ownerTenant reqTenant createdMs ttlMs nowMs committedSeq resumeCursor totalTokens chunkTokens : Nat)
    (isParked reqAudit liveFw pressSuspend byteOk : Bool)
    (hNeq : ownerTenant ≠ reqTenant) :
    let sp := planStreamResume ownerTenant reqTenant isParked createdMs ttlMs nowMs
                committedSeq resumeCursor totalTokens chunkTokens reqAudit liveFw pressSuspend byteOk
    sp.action = .rejectTenant ∧ sp.pinnedLeasesRequired = 0 ∧ sp.emitCount = 0 := by
  unfold planStreamResume
  simp [hNeq]

theorem expiredStreamResumeAlwaysRejected
    (ownerTenant createdMs ttlMs nowMs committedSeq resumeCursor totalTokens chunkTokens : Nat)
    (reqAudit liveFw pressSuspend byteOk : Bool)
    (hValid : validTenant ownerTenant = true)
    (hExp : nowMs < createdMs ∨ nowMs - createdMs > ttlMs) :
    let sp := planStreamResume ownerTenant ownerTenant true createdMs ttlMs nowMs
                committedSeq resumeCursor totalTokens chunkTokens reqAudit liveFw pressSuspend byteOk
    sp.action = .rejectExpired ∧ sp.pinnedLeasesRequired = 0 ∧ sp.emitCount = 0 := by
  unfold planStreamResume
  simp [hValid, hExp]

theorem midParkFirewallQuarantineForcesRollbackAndZeroCompaction
    (ownerTenant createdMs ttlMs nowMs committedSeq totalTokens chunkTokens : Nat)
    (reqAudit pressSuspend byteOk : Bool)
    (hValid : validTenant ownerTenant = true)
    (hFresh : ¬ (nowMs < createdMs ∨ nowMs - createdMs > ttlMs))
    (hTotPos : 0 < totalTokens) (hTotMax : totalTokens ≤ maxTotalTokens)
    (hChkPos : 0 < chunkTokens) (hChkMax : chunkTokens ≤ maxChunkTokens)
    (hCLt : committedSeq < totalTokens) :
    let sp := planStreamResume ownerTenant ownerTenant true createdMs ttlMs nowMs
                committedSeq committedSeq totalTokens chunkTokens reqAudit true pressSuspend byteOk
    sp.action = .emitQuarantine ∧
    sp.effectiveAuditExact = true ∧
    sp.forceFullRestore = true ∧
    sp.allowEscapeCompaction = false := by
  have hCur := cursorExactProgressConservesBounds committedSeq totalTokens chunkTokens
                 hTotPos hTotMax hChkPos hChkMax hCLt
  dsimp only at hCur ⊢
  unfold planStreamResume
  simp [hValid, hFresh, hCur.1]

theorem pressureParkRequiresZeroPinsAndZeroCursorDrift
    (ownerTenant createdMs ttlMs nowMs committedSeq totalTokens chunkTokens : Nat)
    (hValid : validTenant ownerTenant = true)
    (hFresh : ¬ (nowMs < createdMs ∨ nowMs - createdMs > ttlMs))
    (hTotPos : 0 < totalTokens) (hTotMax : totalTokens ≤ maxTotalTokens)
    (hChkPos : 0 < chunkTokens) (hChkMax : chunkTokens ≤ maxChunkTokens)
    (hCLt : committedSeq < totalTokens)
    (pressSuspend byteOk : Bool)
    (hPressure : pressSuspend = true ∨ byteOk = false) :
    let sp := planStreamResume ownerTenant ownerTenant true createdMs ttlMs nowMs
                committedSeq committedSeq totalTokens chunkTokens false false pressSuspend byteOk
    sp.action = .parkPressure ∧
    sp.pinnedLeasesRequired = 0 ∧
    sp.emitCount = 0 ∧
    sp.nextCommittedSeq = committedSeq := by
  have hCur := cursorExactProgressConservesBounds committedSeq totalTokens chunkTokens
                 hTotPos hTotMax hChkPos hChkMax hCLt
  dsimp only at hCur ⊢
  unfold planStreamResume
  rcases hPressure with hP | hB
  · simp [hValid, hFresh, hCur.1, hP]
  · simp [hValid, hFresh, hCur.1, hB]

/-- Spec-faithful fail-closed graft capsule verifier `(rootParent, childParent, childIdx, macEq)`. -/
def specGraftCapsuleAdmit (w : Nat × Nat × Nat × Bool) : Bool :=
  let (rootParent, childParent, childIdx, macEq) := w
  decide (rootParent = 0 ∧ childParent < childIdx) && macEq

/-- Naive unvalidated capsule admission ignoring topological parent DAG and MAC checks. -/
def naiveGraftCapsuleAdmit (_w : Nat × Nat × Nat × Bool) : Bool := true

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

/-- Constructive `AlgorithmicRefutation`: naive capsule admission accepts a cyclic
    forward-parent (`parent=2 >= idx=1`) and tampered-MAC (`macEq=false`) frame. -/
theorem fabric_codec_naive_cyclic_parent_and_tampered_mac_refuted :
    ¬ (∀ w, (specGraftCapsuleAdmit w == naiveGraftCapsuleAdmit w) = true) :=
  refuteOptimization_disproves
    [(0, 2, 1, false)]
    specGraftCapsuleAdmit
    naiveGraftCapsuleAdmit
    (fun _ spec opt => spec == opt)
    (0, 2, 1, false)
    rfl

bind_code_contract emmuStreamingFabricCodecContract
  entry: emmuStreamingFabricCodecEntry
  require_probes: [conformanceProbe "emmu-streaming-fabric-codec:quint-loader-check",
                   goalAttackProbe "emmu-streaming-fabric-codec:goal:emmu-federated-fabric-park-and-cow-corner",
                   goalAttackProbe "emmu-streaming-fabric-codec:goal:emmu-federated-fabric-master-safety",
                   algebraicLawRefuteProbe "emmu-streaming-fabric-codec:attack:fabric-codec-cyclic-parent-and-tampered-mac-counterexample"]
  proves: [crossTenantResumeAlwaysRejected,
           pressureParkRequiresZeroPinsAndZeroCursorDrift,
           fabric_codec_naive_cyclic_parent_and_tampered_mac_refuted]

end RealCodeBinding

end EmmuStreamingSiliconFabricSafety
