/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: Kontinuum.Server.SpeculativePlane.VsyncLifecycleArchitecture
 * Feature: speculative-pipeline-vsync-lifecycle-closure
 */

package KontinuumSpeculativePipelineVsyncLifecycle {
  private import ScalarValues::*;

  requirement def SpecEgressDrainAndSingleWorkerReq {
    doc /* REQ-SPVL-1: Post-egress worker converges directly onto Gerbil native :std/sync/channel
         * and :std/sync/completion (eliminating custom fan-out broker locks and Dekker sleep flags);
         * restart drains and terminates any prior worker; concurrent emit vs shutdown fails
         * closed to inline emission with zero dropped events. */
    attribute singleWorkerEnforced : Boolean = true;
    attribute zeroDroppedEventsOnClose : Boolean = true;
    attribute nativeGerbilSyncChannelUsed : Boolean = true;
  }

  requirement def AbortedRequestResourceReclamationReq {
    doc /* REQ-SPVL-2: Terminating a speculative request via cancelled, timeout, or oom
         * deterministically reclaims both its UTF-8 stream tail buffer and its adaptive
         * phase-controller table entry. */
    attribute zeroLeakedUtfTailBuffers : Boolean = true;
    attribute zeroLeakedPhaseControllers : Boolean = true;
  }

  requirement def VsyncTreeWidthAndBreakEvenDraftingReq {
    doc /* REQ-SPVL-3: Live speculative decode steps clamp (branches, width) so total
         * tree nodes <= 16 and verify slice <= 1500 us, enforce online break-even bypass
         * on cold-novelty prose, and admit Tier-0 forced spans with zero verify waves. */
    attribute maxTreeNodes : Integer = 16;
    attribute maxVerifySliceUs : Integer = 1500;
    attribute onlineBreakEvenBypassEnabled : Boolean = true;
    attribute forcedSpanZeroVerifyWaves : Boolean = true;
  }

  requirement def WinningBranchBoundsAndStrictDiskPrefixReq {
    doc /* REQ-SPVL-4: Winning-branch accounting checks 0 <= winB < numB before indexing
         * branch lengths, and disk-cartridge hydration requires startPos < cachedToks < promptLen. */
    attribute checkedWinningBranchBounds : Boolean = true;
    attribute strictDiskPrefixGuard : Boolean = true;
  }

  requirement def ModularPureSchemePlaneArchitectureReq {
    doc /* REQ-SPVL-5: Modularize the 796-line speculative pipeline monolith into four
         * focused Pure-Scheme modules (< 450 lines each) with zero FFI, zero Any/:t,
         * and tracked CLOS-MOP + Std.Telemetry + Std.Pipelines integration. */
    attribute moduleLineCeiling : Integer = 450;
    attribute zeroFfiAndZeroAny : Boolean = true;
  }

  part def SpecEgressBrokerModule {
    attribute sourcePath : String = "runtime/residency/features/spec-egress-broker/broker.ss";
    attribute hasStopAndDrainBarrier : Boolean = true;
    attribute hasTailDiscardCleanup : Boolean = true;
  }

  part def SpecPrefixAdmissionModule {
    attribute sourcePath : String = "server/speculative-plane/spec-prefix-admission.ss";
    attribute strictDiskPrefixGuard : Boolean = true;
    attribute zeroTypeErasure : Boolean = true;
  }

  part def SpecDecodeStepModule {
    attribute sourcePath : String = "server/speculative-plane/spec-decode-step.ss";
    attribute vsyncClamped : Boolean = true;
    attribute abortCleanupBound : Boolean = true;
  }

  part def SpecPipelineFacadeModule {
    attribute sourcePath : String = "server/speculative-plane/spec-pipeline.ss";
    attribute trackedClosMopEngine : Boolean = true;
    attribute stdPipelineComposed : Boolean = true;
  }

  part def ModularSpeculativePipelineSystem {
    part egressBroker : SpecEgressBrokerModule;
    part prefixAdmission : SpecPrefixAdmissionModule;
    part decodeStep : SpecDecodeStepModule;
    part facade : SpecPipelineFacadeModule;

    requirement reqEgress : SpecEgressDrainAndSingleWorkerReq;
    requirement reqReclaim : AbortedRequestResourceReclamationReq;
    requirement reqVsync : VsyncTreeWidthAndBreakEvenDraftingReq;
    requirement reqBounds : WinningBranchBoundsAndStrictDiskPrefixReq;
    requirement reqModular : ModularPureSchemePlaneArchitectureReq;

    satisfy reqEgress by egressBroker;
    satisfy reqReclaim by decodeStep;
    satisfy reqVsync by decodeStep;
    satisfy reqBounds by prefixAdmission;
    satisfy reqModular by facade;
  }
}
