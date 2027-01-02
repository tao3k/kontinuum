// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-Sixteen SysML v2 Structural Contract:
// ADR-0201 Convergence of `Std.Algorithms` Pillar-One Governors (#28, #29, #30)
// onto Canonical `Std.{Types,Contracts,Telemetry,Pipelines}` Domains.

package StdAlgorithmsGovernorSlabPipelineConvergence {
  private import ScalarValues::*;

  requirement def <'REQ-SAGP-1'> HeaderAlignedStillSlabSchemaConvergence {
    doc /* Governors #28, #29, and #30 MUST compile their 128B immortal still slabs via `Std.Types` `define-still-slab-schema` (`pad = 15, stride = 16`, 60-bit unboxed fixnum masks, automatic `StillSlabIface` and `:std/iter` `Iterable`) with zero manual integer offsets. */
  }

  requirement def <'REQ-SAGP-2'> ClosContractAndAndReactiveCausalCone {
    doc /* Governors #28, #29, and #30 MUST declare engines via `Std.Contracts` `define-poo-engine` with fail-closed `contract-and` guards, `policy-append` capabilities, 2-arg `engine-specialize`, `define-yuanxu-feature-spec` features, and `ReactiveConfigLensMixin.` semantic-vs-resource causal-cone isolation. */
  }

  requirement def <'REQ-SAGP-3'> StillTelemetrySinkAndComposedLivePipeline {
    doc /* `PostBandwidthLiveServingPipeline.` MUST compose `LiveConfigCoherencyGuardStage.`, `LiveGraduatedShortCircuitStage.`, and `LiveUmaAnchorAuditStage.` over `Std.Pipelines` and `Std.Telemetry` (`make-still-telemetry-sink`, `ServingPlaneTelemetryMixin.`, SRFI-226 escape + zero-capture capability). */
  }

  requirement def <'REQ-SAGP-4'> ZeroCustomMopDomainAndZeroFfi {
    doc /* All MOP mechanisms MUST reside inside ADR-0201's canonical `Std.{Types,Contracts,Ops,Telemetry,Pipelines}` domains (never a separate `std/mop/` bucket) with strictly zero C/FFI imports. */
  }

  part def MigratedGovernorSlabs {
    attribute gambitHdrBytes : Integer = 8;
    attribute padWords : Integer = 15;
    attribute strideWords : Integer = 16;
    attribute cachelineBytes : Integer = 128;
    attribute gcScannedWords : Integer = 0;
  }

  part def LiveServingPipelineBridge {
    attribute usesStdTypesStillSlab : Boolean = true;
    attribute usesStdContractsClos : Boolean = true;
    attribute usesStdTelemetrySink : Boolean = true;
    attribute usesStdPipelinesRunner : Boolean = true;
    attribute zeroFfiImports : Boolean = true;
  }

  part def WaveSixteenArchitecture {
    part slabs : MigratedGovernorSlabs;
    part bridge : LiveServingPipelineBridge;

    requirement reqSlab : HeaderAlignedStillSlabSchemaConvergence;
    requirement reqClos : ClosContractAndAndReactiveCausalCone;
    requirement reqPipe : StillTelemetrySinkAndComposedLivePipeline;
    requirement reqDomain : ZeroCustomMopDomainAndZeroFfi;

    satisfy reqSlab by slabs;
    satisfy reqClos by bridge;
    satisfy reqPipe by bridge;
    satisfy reqDomain by bridge;
  }
}
