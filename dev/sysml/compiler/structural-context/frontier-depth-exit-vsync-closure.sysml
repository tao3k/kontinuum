// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: KontinuumFrontierDepthExitVsyncClosure
// Feature:   Nine-Engine Still-Slab Frontier Margin-Certified Depth-Adaptive
//            Early-Exit, Cross-Engine Silicon/Residual Fencing, and Lock-Safe
//            Yield-Outside-Mutex VSync Micro-Quantum Wave Guard.

package KontinuumFrontierDepthExitVsyncClosure {
  private import ScalarValues::*;

  part def NineEngineFrontierCoordinator {
    attribute backedStillSlabEngines : Integer = 9;
    attribute graphEpoch : Integer;
    attribute rewindEpoch : Integer;
    attribute godelianEpoch : Integer;
    attribute mcdeProfileEpoch : Integer;
    attribute siliconFenceOpen : Boolean;
    attribute closed : Boolean;
  }

  part def LockSafeVsyncWaveGuard {
    attribute frameBudgetCapUs : Integer = 4000;
    attribute framePeriodUs : Integer = 8333;
    attribute minUiHeadroomUs : Integer = 5333;
    attribute maxSliceUs : Integer = 1500;
    attribute minSliceUs : Integer = 800;
    attribute yieldOccursOutsideLock : Boolean = true;
    attribute unwindProtectedLock : Boolean = true;
    attribute waitFreeTelemetry : Boolean = true;
  }

  part def StratumDepthExitBridge {
    attribute maxCheckOverheadUs : Integer = 40;
    attribute maxVsyncSliceUs : Integer = 1500;
    attribute stillSlabBacked : Boolean = true;
    attribute recurrentSyncBarrierEnforced : Boolean = true;
    attribute frontierEpochFenced : Boolean = true;
  }

  part def FrontierDepthExitVsyncSystem {
    part frontier : NineEngineFrontierCoordinator;
    part vsyncGuard : LockSafeVsyncWaveGuard;
    part stratumBridge : StratumDepthExitBridge;
  }

  requirement def <'REQ-FDEVC-1'> NineEngineFrontierClosure {
    doc /* Frontier governance coordinates all nine Still-Slab engines including
           margin-certified depth-adaptive early-exit (`mcde-store`) with live
           all-engine invariant auditing. */
  }

  requirement def <'REQ-FDEVC-2'> YieldOutsideLockVsyncGuard {
    doc /* Pre-wave VSync admission executes under unwind-protected locking and
           performs every cooperative thread-yield strictly outside the mutex,
           preserving >= 5333 us UI headroom and wait-free telemetry. */
  }

  requirement def <'REQ-FDEVC-3'> StrictSignedDepthExitBounds {
    doc /* Depth-adaptive early-exit rejects negative check overhead,
           non-positive or > 1500 us slices, negative or non-finite Lipschitz
           perturbation bounds, recurrent sync barrier violations, and closed
           coordinator states. */
  }

  requirement def <'REQ-FDEVC-4'> CrossEngineEpochFencedExitCoupling {
    doc /* Depth-exit silicon tile fusion requires an open triple-epoch silicon
           fence, depth-exit residual packing requires dual-epoch graph/rewind
           equality, and SEV-gated exits require verified root TCB status. */
  }

  requirement def <'REQ-FDEVC-5'> ModularPureSchemeZeroFfi {
    doc /* All control-plane modules remain pure Scheme, zero FFI, zero Any,
           and modularized strictly below 800 lines per file. */
  }
}
