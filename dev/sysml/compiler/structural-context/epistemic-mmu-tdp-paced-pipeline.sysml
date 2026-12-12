/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural & Parametric Contract for Power-Proportional TDP
 * Heterogeneous Pacing, Zero-Bubble Open N-Slot Async CB Pipeline &
 * Semantic Parameterized POO Kernel-Family Registry (`REQ-EMMU-60..61`).
 */

package KontinuumEmmuTdpPacedPipeline {
    private import ScalarValues::*;

    requirement <'REQ-EMMU-60'> TdpPowerProportionalHeteroPacingReq {
        doc /* Heterogeneous Stage-0 CPU offloading MUST select the lowest-wattage
               QoS tier whose latency stays within the GPU FFN wave window
               (efficiency-core background tier ~1.2 W on Apple Silicon), preserving
               performance cores for interactive OS workloads and preventing SoC TDP
               cross-coupling from downclocking the GPU. */
    }

    requirement <'REQ-EMMU-61'> ZeroBubbleAsyncCbPipelineAndSemanticPooFamiliesReq {
        doc /* Open N-slot (N >= 2) async command-buffer pipelining MUST bind each
               in-flight wave to a strictly disjoint transient GPU scratch bank so
               encoding and submitting wave w+1 overlaps wave w execution with zero
               inter-wave idle bubble, while kernel capabilities are declared as
               semantic parameterized POO families rather than hardcoded numeric names. */
    }

    part def TdpPacingProfile {
        attribute socTdpMw : Integer = 30000;
        attribute eCoreClusterMw : Integer = 1200;
        attribute gpuBoostMw : Integer = 28000;
        attribute eCoreWorkers : Integer = 4;
        attribute pCoresReservedForOs : Integer = 8;
        attribute cpuStage0Ms : Integer = 95;
        attribute gpuFfnMs : Integer = 179;
    }

    part def AsyncCbPipelineProfile {
        attribute minSlots : Integer = 2;
        attribute maxSlots : Integer = 8;
        attribute activeSlots : Integer = 2;
        attribute halfCoreSramCap : Integer = 16384;
        attribute routerWsSram : Integer = 12800;
        attribute compactorSram : Integer = 12288;
    }

    part tdpProf  : TdpPacingProfile;
    part pipeProf : AsyncCbPipelineProfile;

    calc def Audit {
        return ok : Boolean =
            (tdpProf.eCoreClusterMw + tdpProf.gpuBoostMw <= tdpProf.socTdpMw) and
            (tdpProf.pCoresReservedForOs >= 1) and
            (tdpProf.eCoreWorkers >= 1) and
            (tdpProf.cpuStage0Ms <= tdpProf.gpuFfnMs) and
            (pipeProf.minSlots == 2) and
            (pipeProf.activeSlots >= pipeProf.minSlots) and
            (pipeProf.activeSlots <= pipeProf.maxSlots) and
            (pipeProf.routerWsSram <= pipeProf.halfCoreSramCap) and
            (pipeProf.compactorSram <= pipeProf.halfCoreSramCap);
    }
}
