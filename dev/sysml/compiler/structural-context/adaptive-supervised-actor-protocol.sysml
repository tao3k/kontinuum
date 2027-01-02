// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Server.ActorProtocol
// Feature:   AdaptiveSupervisedActorProtocol
//
// SysML v2 Structural Contract for Kontinuum's Native Scheme Hardware-Adaptive
// Supervised `:std/actor` & Delimited-Effect Protocol (`REQ-ASAP-1..6`).

package KontinuumAdaptiveSupervisedActorProtocol {
  private import ScalarValues::*;

  part def AdaptiveHardwarePlanSpec {
    attribute pCores : Integer;
    attribute eCores : Integer;
    attribute availMib : Integer;
    attribute cacheKb : Integer;
    attribute pressureLevel : Integer;
    attribute shardCount : Integer;
    attribute mailboxCapacity : Integer;
    attribute reductionQuantum : Integer;
    attribute maxInflightActors : Integer;
    attribute planGeneration : Integer;
  }

  part def SupervisedActorTreeSpec {
    attribute protocolUri : String;
    attribute strategy : String;
    attribute maxRestarts : Integer;
    attribute restartWindowMs : Integer;
    attribute escalated : Boolean;
    attribute rawMutexOps : Integer;
  }

  part def DelimitedActorEffectBridgeSpec {
    attribute tailResumptiveReduction : Boolean;
    attribute suspendingBackpressure : Boolean;
    attribute exactlyOnceCreditToken : Boolean;
    attribute nurseryZeroOrphanFanout : Boolean;
  }

  requirement def HardwareAdaptiveActorSizingRequirement {
    doc /* REQ-ASAP-1: Compute active shard count, per-shard bounded mailbox
           capacity, reduction quantum, and pool-wide inflight bound directly
           from live probed host topology (P-cores, E-cores, L2 cache, available
           UMA RAM, memory pressure) and POO DynamicConfiguration with ZERO
           hardcoded actor counts. */
  }

  requirement def SupervisedActorRestartTreeRequirement {
    doc /* REQ-ASAP-2: Supervise sharded LocalActor workers under one-for-one
           and rest-for-one restart strategies with bounded sliding
           restart-intensity windows (max-restarts / window-ms), fail-fast
           fault reply delivery (zero caller hang), and fail-closed escalation
           on crash-storm exhaustion. */
  }

  requirement def BoundedMailboxLeastLoadedBackpressureRequirement {
    doc /* REQ-ASAP-3: Route incoming Actor work via wait-free Power-of-Two-Choices
           least-loaded shard selection enforcing bounded atomic mailbox
           watermarks and policy-driven backpressure (reroute-least-loaded,
           yield-and-retry, or shed-load). */
  }

  requirement def TailResumptiveAndSuspendingActorEffectsRequirement {
    doc /* REQ-ASAP-4: Unify native :std/control tail-resumptive effects
           (zero-capture reduction budget cooperative yielding & O(1) telemetry)
           with suspending backpressure/RPC effects and SRFI-226 continuation
           marks (with-actor-context) plus atomic exactly-once credit unwind on
           exception or delimited-continuation escape. */
  }

  requirement def LiveProductionPlaneConvergenceRequirement {
    doc /* REQ-ASAP-5: Wire the hardware-adaptive supervised Actor runtime into
           live production serving planes (server/actor-protocol/span-serving-actor.ss
           and server/http-plane/features/delimited-gateway/{gateway-dynamic-config,http-sse}.ss)
           with eager sync-slot materialization and zero raw mutex locking. */
  }

  requirement def SeparatedFormalVerificationClosureRequirement {
    doc /* REQ-ASAP-6: Mechanize unbounded universal sizing, C3 precedence,
           RecordDescription/Patch.frame, SharedCellRefinement, restart-window
           soundness, and reduction conservation on tao3k/lean-poo separately
           from bounded multi-Actor concurrent interleavings in Quint. */
  }

  requirement reqAsapHardwareAdaptiveSizing : HardwareAdaptiveActorSizingRequirement;
  requirement reqAsapSupervisedRestartTree : SupervisedActorRestartTreeRequirement;
  requirement reqAsapBoundedMailboxBackpressure : BoundedMailboxLeastLoadedBackpressureRequirement;
  requirement reqAsapDelimitedActorEffects : TailResumptiveAndSuspendingActorEffectsRequirement;
  requirement reqAsapLiveProductionConvergence : LiveProductionPlaneConvergenceRequirement;
  requirement reqAsapSeparatedVerification : SeparatedFormalVerificationClosureRequirement;

  part adaptiveSupervisedActorSystem {
    part hardwarePlan : AdaptiveHardwarePlanSpec {
      attribute :>> pCores = 8;
      attribute :>> eCores = 4;
      attribute :>> availMib = 16384;
      attribute :>> cacheKb = 16384;
      attribute :>> pressureLevel = 0;
      attribute :>> shardCount = 16;
      attribute :>> mailboxCapacity = 256;
      attribute :>> reductionQuantum = 64;
      attribute :>> maxInflightActors = 4096;
      attribute :>> planGeneration = 1;
    }

    part supervisor : SupervisedActorTreeSpec {
      attribute :>> protocolUri = "/tao3k/kontinuum/adaptive-actor-pool/v1";
      attribute :>> strategy = "one-for-one";
      attribute :>> maxRestarts = 8;
      attribute :>> restartWindowMs = 5000;
      attribute :>> escalated = false;
      attribute :>> rawMutexOps = 0;
    }

    part actorEffects : DelimitedActorEffectBridgeSpec {
      attribute :>> tailResumptiveReduction = true;
      attribute :>> suspendingBackpressure = true;
      attribute :>> exactlyOnceCreditToken = true;
      attribute :>> nurseryZeroOrphanFanout = true;
    }

    satisfy reqAsapHardwareAdaptiveSizing by hardwarePlan;
    satisfy reqAsapSupervisedRestartTree by supervisor;
    satisfy reqAsapBoundedMailboxBackpressure by supervisor;
    satisfy reqAsapDelimitedActorEffects by actorEffects;
    satisfy reqAsapLiveProductionConvergence by supervisor;
    satisfy reqAsapSeparatedVerification by hardwarePlan;
  }
}
