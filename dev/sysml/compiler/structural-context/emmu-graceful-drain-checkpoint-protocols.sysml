// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract #41 for ADR-0133:
//   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff Engine
//   (`Runtime.emmu +graceful-drain-checkpoint`).

package KontinuumEmmuGracefulDrainCheckpointProtocols {
  private import ScalarValues::*;

  // =========================================================================
  // 1. Formal Requirements (REQ-GDC-01..06)
  // =========================================================================

  requirement def ReqKernelSingleWriterLock {
    doc /* REQ-GDC-01: Exclusive POSIX flock(LOCK_EX|LOCK_NB) lease prevents
         * split-brain dual daemons from racing on Dual-Slot A/B checkpoints
         * (contended acquisition fails closed HTTP 409). */
  }

  requirement def ReqMonotonicFenceEpoch {
    doc /* REQ-GDC-02: Every single-writer lock acquisition atomically advances
         * writer_fence_epoch (E -> E + 1); zombie old writers with epoch < committed
         * fail closed HTTP 409. */
  }

  requirement def ReqMonotoneDrainFsm {
    doc /* REQ-GDC-03: 4-state Drain Lifecycle FSM (ACTIVE -> DRAINING ->
         * SEALED -> STOPPED) forbids backward resurrection, rejects new /start
         * with HTTP 503 during DRAINING while allowing in-flight /resume to seal. */
  }

  requirement def ReqZeroLeakSealAndLockRelease {
    doc /* REQ-GDC-04: DRAINING -> SEALED requires inflight_waves == 0,
         * active_bank_slots == 0, and open_silicon_handles == 0; SEALED -> STOPPED
         * requires POSIX flock released (lock_held == 0). */
  }

  requirement def ReqSignedHandoffTicket {
    doc /* REQ-GDC-05: 72-byte canonical Handoff Ticket sealed with pure-C11
         * FIPS 180-4 SHA-256 (zero OpenSSL) verified in constant time; any 1-bit
         * tamper fails closed HTTP 422, stale epoch or leaked handles fail 409. */
  }

  requirement def ReqZeroPolicyBitsSeparation {
    doc /* REQ-GDC-06: Extreme Separation of Gerbil-Scheme and C Frameworks:
         * Plane-1 pure C11 actuator enforces policy_bits == 0, zero getenv,
         * zero OpenSSL, and explicit sealed Yuanxu DI without Any. */
  }

  // =========================================================================
  // 2. Structural Plane Definitions
  // =========================================================================

  part def PlaneOneKernelLockAndHandoffActuator {
    attribute capsMask : Integer = 31;
    attribute ticketPayloadBytes : Integer = 72;
    attribute sealDigestBytes : Integer = 32;
    attribute policyBits : Integer = 0;
  }

  part def PlaneTwoYuanxuGracefulDrainModule {
    attribute featureName : String = "graceful-drain-checkpoint";
    attribute explicitSealedTypes : Boolean = true;
    attribute zeroUntypedAny : Boolean = true;
    attribute zeroSiblingStaticImports : Boolean = true;
  }

  part def PlaneThreeLiveDrainServingAdapter {
    attribute routeCount : Integer = 4;
    attribute strictTenantGuard : Boolean = true;
    attribute strictSseZeroViolations : Boolean = true;
  }

  // =========================================================================
  // 3. Executable Strict SysML v2 Contract Predicates (12 Witnesses)
  // =========================================================================

  calc def AdmitRequestOk {
    in drainState : Integer;
    in lockHeld : Integer;
    in writerEpoch : Integer;
    in isNewStart : Integer;
    in reqEpoch : Integer;
    return : Boolean =
      if (drainState >= 2) ? false
      else if (lockHeld == 0) ? false
      else if (writerEpoch <= 0) ? false
      else if (reqEpoch > 0 and reqEpoch != writerEpoch) ? false
      else if (drainState == 1 and isNewStart == 1) ? false
      else true;
  }

  calc def StepDrainFsmOk {
    in curState : Integer;
    in targetState : Integer;
    in lockHeld : Integer;
    in writerEpoch : Integer;
    in inflight : Integer;
    in activeSlots : Integer;
    in openHandles : Integer;
    return : Boolean =
      if (curState == 0 and targetState == 1) ? (lockHeld == 1 and writerEpoch >= 1)
      else if (curState == 1 and targetState == 2) ?
        (lockHeld == 1 and writerEpoch >= 1 and inflight == 0 and activeSlots == 0 and openHandles == 0)
      else if (curState == 2 and targetState == 3) ? (lockHeld == 0)
      else false;
  }

  calc def AllowFencedWriteOk {
    in lockHeld : Integer;
    in writerEpoch : Integer;
    in committedEpoch : Integer;
    return : Boolean =
      (lockHeld == 1) and (writerEpoch >= 1) and (writerEpoch >= committedEpoch);
  }

  calc def VerifyHandoffTicketOk {
    in sourceState : Integer;
    in srcEpoch : Integer;
    in targetMinEpoch : Integer;
    in sealedCount : Integer;
    in quarCount : Integer;
    in remSlots : Integer;
    in remHandles : Integer;
    in remInflight : Integer;
    in dirMatch : Boolean;
    in sealMatch : Boolean;
    in targetLockHeld : Integer;
    in targetEpoch : Integer;
    in rehydratedCount : Integer;
    return : Boolean =
      (sourceState == 2) and
      (remSlots == 0) and
      (remHandles == 0) and
      (remInflight == 0) and
      (quarCount <= sealedCount) and
      dirMatch and
      (targetLockHeld == 1) and
      (srcEpoch >= 1) and
      (targetMinEpoch > srcEpoch) and
      (targetEpoch > srcEpoch) and
      (targetEpoch >= targetMinEpoch) and
      sealMatch and
      (rehydratedCount >= sealedCount);
  }

  calc def Audit {
    return : Boolean =
      // W1: Active locked daemon admits new start
      AdmitRequestOk(0, 1, 1, 1, 1) and
      // W2: Draining daemon rejects new start (503)
      (not AdmitRequestOk(1, 1, 1, 1, 1)) and
      // W3: Draining daemon admits in-flight resume (200)
      AdmitRequestOk(1, 1, 1, 0, 1) and
      // W4: Unlocked daemon rejects all requests (409)
      (not AdmitRequestOk(0, 0, 1, 1, 1)) and
      // W5: Stale request fence epoch rejected (409)
      (not AdmitRequestOk(0, 1, 5, 0, 4)) and
      // W6: Monotone FSM ACTIVE -> DRAINING -> SEALED (0 leaks) -> STOPPED (unlocked)
      StepDrainFsmOk(0, 1, 1, 5, 2, 1, 2) and
      StepDrainFsmOk(1, 2, 1, 5, 0, 0, 0) and
      StepDrainFsmOk(2, 3, 0, 5, 0, 0, 0) and
      // W7: Backward resurrection DRAINING -> ACTIVE forbidden
      (not StepDrainFsmOk(1, 0, 1, 5, 0, 0, 0)) and
      // W8: SEALED with leaked open handles forbidden
      (not StepDrainFsmOk(1, 2, 1, 5, 0, 0, 1)) and
      // W9: STOPPED while flock still held forbidden
      (not StepDrainFsmOk(2, 3, 1, 5, 0, 0, 0)) and
      // W10: Zombie old-writer fenced write blocked
      (not AllowFencedWriteOk(1, 4, 5)) and
      AllowFencedWriteOk(1, 5, 5) and
      // W11: Valid signed handoff ticket accepted on epoch E+1
      VerifyHandoffTicketOk(2, 5, 6, 3, 1, 0, 0, 0, true, true, 1, 6, 3) and
      // W12: Tampered seal or stale epoch handoff rejected fail-closed
      (not VerifyHandoffTicketOk(2, 5, 6, 3, 1, 0, 0, 0, true, false, 1, 6, 3)) and
      (not VerifyHandoffTicketOk(2, 5, 6, 3, 1, 0, 0, 0, true, true, 1, 5, 3));
  }
}
