/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: Kontinuum.Server.HttpPlane.DecisionHeadAdapter
 * Feature: Modular Decision-Head HTTP Adapter Atomic Counter Conservation, Exact-Once Policy CAS, Closed-Guarded Fault-Isolated Lifecycle, Fail-Closed Threshold/Bounds Firewall & VSync Chat Pacing
 */

package KontinuumDecisionHeadAdapterSyncLifecycle {
  private import ScalarValues::*;

  part def DecisionHeadRuntimeCore {
    attribute maxSessions : Integer;
    attribute activeSessions : Integer;
    attribute reqCount : Integer;
    attribute fastHits : Integer;
    attribute slowEvals : Integer;
    attribute rejectedCount : Integer;
    attribute policyEpoch : Integer;
    attribute closed : Boolean;
    attribute sessionAlive : Boolean;
    attribute observerAttached : Boolean;
  }

  part def DecisionHeadEvalAndVsyncPacer {
    attribute minSliceUs : Integer;
    attribute maxSliceUs : Integer;
    attribute lastChatSliceUs : Integer;
    attribute chatSliceYields : Integer;
    attribute oobFaults : Integer;
    attribute invalidThresholdSeals : Integer;
  }

  part def DecisionHeadHttpMuxAdapter {
    part runtimeCore : DecisionHeadRuntimeCore;
    part evalPacer : DecisionHeadEvalAndVsyncPacer;
    attribute admittedRoutes : Integer;
  }

  requirement def <'REQ-DHAL-1'> AtomicCounterConservationRequirement {
    doc /* Tier-Zero lock-free hits and HTTP 400 rejections MUST update native std/sync/atomic counters with zero data races and zero GPU mutex stalls on rejected requests. */
  }

  requirement def <'REQ-DHAL-2'> ExactOncePolicyCasRequirement {
    doc /* Concurrent policy-mode synchronization outside the runtime mutex MUST use atomic compare-and-swap so each distinct policy transition bumps policy_epoch exactly once. */
  }

  requirement def <'REQ-DHAL-3'> NativeMutexGuardAndFaultIsolatedShutdownRequirement {
    doc /* All runtime critical sections MUST use native Gerbil std/sync/mutex-guard, and shutdown MUST be exact-once and fault-isolated so every pinned prefix cache, observer, and model session is released even on partial cleanup error. */
  }

  requirement def <'REQ-DHAL-4'> ClosedGuardedServingLifecycleRequirement {
    doc /* Evaluation, wire-ring encoding, chat generation, PackStore persist/hydrate, and fact-fence mutations MUST reject or no-op safely once closed is set, preventing use-after-close on cleared sessions. */
  }

  requirement def <'REQ-DHAL-5'> FailClosedRequestAndBoundsFirewallRequirement {
    doc /* Incoming decision requests MUST validate state, question, non-empty string options, and finite probability thresholds in [0.0, 1.0] before SSE headers open, and verify best_idx bounds before vector/list indexing. */
  }

  requirement def <'REQ-DHAL-6'> VsyncChatPacingAndModularSurfaceRequirement {
    doc /* Autoregressive chat decoding MUST pace slices within the [800, 1500] us 120Hz VSync envelope with mid-loop shutdown interruption, and split the monolithic adapter into < 500-line single-responsibility modules exposing tracked CLOS-MOP and Std.Pipelines contracts. */
  }

  constraint def DecisionHeadAdapterSafetyEnvelope {
    in reqCount : Integer;
    in fastHits : Integer;
    in slowEvals : Integer;
    in activeSessions : Integer;
    in maxSessions : Integer;
    in lastChatSliceUs : Integer;
    in oobFaults : Integer;
    in invalidThresholdSeals : Integer;

    reqCount == fastHits + slowEvals and
    activeSessions <= maxSessions and
    oobFaults == 0 and
    invalidThresholdSeals == 0 and
    (lastChatSliceUs == 0 or (lastChatSliceUs >= 800 and lastChatSliceUs <= 1500))
  }
}
