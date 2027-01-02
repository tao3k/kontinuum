// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: KontinuumLiveServingSpineClosure
// Feature:   Unified Live Post-Bandwidth Serving Spine Coherency across
//            `server/scheduler-plane/post-bandwidth-live-bridge.ss`,
//            `server/scheduler-plane/post-bandwidth-live-pipeline.ss`, and
//            `server/http-plane/epistemic-short-circuit-adapter.ss`.

package KontinuumLiveServingSpineClosure {
  private import ScalarValues::*;

  requirement def UnifiedConfigAndEffectSlabReq {
    doc /* Bridge and EpistemicServingPlane must share identical Still-Slab
         * instances for TurnQuiescentConfigFence, ToolEffectLedger, and
         * CausalHandoffFirewall so live reloads and tool commits never split-brain. */
  }

  requirement def CoupledRewindAndFrontierShortCircuitReq {
    doc /* Guarded rewind must couple into FrontierGovernance rewind epochs and
         * invalidate overlapping L0/distiller/scheduler state; HTTP short-circuit
         * must fail closed on closed bridge/frontier, refuted motif, cold novelty,
         * stale slot world epoch, or stale rewind epoch. */
  }

  requirement def EpochCapturedPromotionFenceReq {
    doc /* L2-to-L0 probationary distillation must capture start world, policy,
         * and rewind epochs at request dispatch and reject promotion if any epoch
         * drifted, the motif was refuted, or the bridge closed before completion. */
  }

  requirement def ExceptionSafeLockAndAtomicCloseReq {
    doc /* All bridge mutexes must release via zero-closure unwind-protect and
         * exact-once atomic close must propagate to FrontierGovernance shutdown. */
  }

  part def LiveServingBridge {
    attribute configFenceUnified : Boolean = true;
    attribute effectLedgerUnified : Boolean = true;
    attribute handoffFirewallUnified : Boolean = true;
    attribute unwindProtectLocking : Boolean = true;
    attribute atomicCloseCoupledToFrontier : Boolean = true;
    attribute epochCapturedDistiller : Boolean = true;
  }

  part def LiveHttpShortCircuitAdapter {
    attribute wiredToLivePipeline : Boolean = true;
    attribute enforcesColdNoveltyBypass : Boolean = true;
    attribute enforcesFrontierMotifGate : Boolean = true;
    attribute capturesStartTripleEpoch : Boolean = true;
  }

  part def LiveServingSpineSystem {
    part bridge : LiveServingBridge;
    part httpAdapter : LiveHttpShortCircuitAdapter;

    requirement unifiedConfigAndEffectSlab : UnifiedConfigAndEffectSlabReq;
    requirement coupledRewindAndFrontierShortCircuit : CoupledRewindAndFrontierShortCircuitReq;
    requirement epochCapturedPromotionFence : EpochCapturedPromotionFenceReq;
    requirement exceptionSafeLockAndAtomicClose : ExceptionSafeLockAndAtomicCloseReq;

    satisfy unifiedConfigAndEffectSlab;
    satisfy coupledRewindAndFrontierShortCircuit;
    satisfy epochCapturedPromotionFence;
    satisfy exceptionSafeLockAndAtomicClose;
  }
}
