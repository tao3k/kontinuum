// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 40+ Delimited-Continuation Serving Plane Structural Contracts (`REQ-IDWR-37+`).
// Split cleanly from `idwr-phase5-distributed-magic.sysml` (`756L`) to keep all files `< 800L`.

package KontinuumIdwrPhase6DelimitedServing {
    private import ScalarValues::*;

    requirement def <'REQ-IDWR-37'> MulticlientSerializedDelimitedServingSoundness {
        doc /* Multi-client concurrent HTTP/SSE gateway serving on a 32 GB Apple Silicon desktop MUST serialize concurrent big-MoE requests through a Coordinator admission queue so maxInFlightBig == 1 and maxActiveBigModels <= 1, complete 100% of concurrent clients without race corruption, serve OpenAI stream=false JSON completions alongside SSE, expose native :std/control counterfactual fork (/v1/fork) and FNV-1a-sealed cold-boot hibernate/resume (/v1/hibernate + /v1/resume) over HTTP, keep coordGpuMb == 0, and produce zero NaN/Inf. */
    }

    part def MulticlientDelimitedServingContract {
        attribute concurrentClients : Integer;
        attribute completedClients : Integer;
        attribute maxInFlightBig : Integer;
        attribute nonstreamJsonOk : Integer;
        attribute httpForkOk : Integer;
        attribute httpHibernateResumeOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def MulticlientDelimitedServingAdmitted {
        in c : MulticlientDelimitedServingContract;
        return ok : Boolean =
            c.concurrentClients >= 2 and c.concurrentClients <= 64 and
            c.completedClients == c.concurrentClients and
            c.maxInFlightBig == 1 and
            c.nonstreamJsonOk == 1 and
            c.httpForkOk == 1 and
            c.httpHibernateResumeOk == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedDualClientServing : MulticlientDelimitedServingContract {
        attribute :>> concurrentClients = 2; attribute :>> completedClients = 2;
        attribute :>> maxInFlightBig = 1; attribute :>> nonstreamJsonOk = 1;
        attribute :>> httpForkOk = 1; attribute :>> httpHibernateResumeOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedTriClientServing : MulticlientDelimitedServingContract {
        attribute :>> concurrentClients = 3; attribute :>> completedClients = 3;
        attribute :>> maxInFlightBig = 1; attribute :>> nonstreamJsonOk = 1;
        attribute :>> httpForkOk = 1; attribute :>> httpHibernateResumeOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedMcDropConcurrentClient : MulticlientDelimitedServingContract {
        attribute :>> concurrentClients = 3; attribute :>> completedClients = 2;
        attribute :>> maxInFlightBig = 1; attribute :>> nonstreamJsonOk = 1;
        attribute :>> httpForkOk = 1; attribute :>> httpHibernateResumeOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedMcParallelBigRace : MulticlientDelimitedServingContract {
        attribute :>> concurrentClients = 3; attribute :>> completedClients = 3;
        attribute :>> maxInFlightBig = 2; attribute :>> nonstreamJsonOk = 1;
        attribute :>> httpForkOk = 1; attribute :>> httpHibernateResumeOk = 1;
        attribute :>> maxActiveBigModels = 2; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedMcSkipDelimitedRest : MulticlientDelimitedServingContract {
        attribute :>> concurrentClients = 3; attribute :>> completedClients = 3;
        attribute :>> maxInFlightBig = 1; attribute :>> nonstreamJsonOk = 1;
        attribute :>> httpForkOk = 0; attribute :>> httpHibernateResumeOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-38'> HttpAgentZeroParkToolLoopSoundness {
        doc /* HTTP/SSE agentic tool-calling loop powered by native :std/control one-shot delimited continuations MUST stream pre-tool BPE reasoning chunks, suspend via idwr-eff-tool-suspend! parking activeBigModels to 0 (reclaiming >= 200 MiB back to macOS via munmap), execute the external Coordinator tool cleanly while parked, resume the exact captured continuation stack frame to stream post-tool BPE chunks and [DONE], and enforce maxActiveBigModels <= 1, coordGpuMb == 0, and zero NaN/Inf. */
    }

    part def HttpAgentToolLoopContract {
        attribute preToolChunks : Integer;
        attribute parkedActiveBig : Integer;
        attribute parkedReclaimedMb : Integer;
        attribute toolExecutedOk : Integer;
        attribute postToolChunks : Integer;
        attribute sseDoneSentinel : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def HttpAgentToolLoopAdmitted {
        in c : HttpAgentToolLoopContract;
        return ok : Boolean =
            c.preToolChunks >= 2 and c.preToolChunks <= 1024 and
            c.parkedActiveBig == 0 and
            c.parkedReclaimedMb >= 200 and
            c.toolExecutedOk == 1 and
            c.postToolChunks >= 2 and c.postToolChunks <= 1024 and
            c.sseDoneSentinel == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedQwenToGemmaToolLoop : HttpAgentToolLoopContract {
        attribute :>> preToolChunks = 6; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 522; attribute :>> toolExecutedOk = 1;
        attribute :>> postToolChunks = 8; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedQwenSelfResumeToolLoop : HttpAgentToolLoopContract {
        attribute :>> preToolChunks = 4; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 480; attribute :>> toolExecutedOk = 1;
        attribute :>> postToolChunks = 6; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedToolLoopSkipZeroPark : HttpAgentToolLoopContract {
        attribute :>> preToolChunks = 6; attribute :>> parkedActiveBig = 1;
        attribute :>> parkedReclaimedMb = 0; attribute :>> toolExecutedOk = 1;
        attribute :>> postToolChunks = 8; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedToolLoopSkipToolExec : HttpAgentToolLoopContract {
        attribute :>> preToolChunks = 6; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 522; attribute :>> toolExecutedOk = 0;
        attribute :>> postToolChunks = 8; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedToolLoopDropResume : HttpAgentToolLoopContract {
        attribute :>> preToolChunks = 6; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 522; attribute :>> toolExecutedOk = 1;
        attribute :>> postToolChunks = 0; attribute :>> sseDoneSentinel = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            MulticlientDelimitedServingAdmitted(c = admittedDualClientServing) and
            MulticlientDelimitedServingAdmitted(c = admittedTriClientServing) and
            not MulticlientDelimitedServingAdmitted(c = rejectedMcDropConcurrentClient) and
            not MulticlientDelimitedServingAdmitted(c = rejectedMcParallelBigRace) and
            not MulticlientDelimitedServingAdmitted(c = rejectedMcSkipDelimitedRest) and
            HttpAgentToolLoopAdmitted(c = admittedQwenToGemmaToolLoop) and
            HttpAgentToolLoopAdmitted(c = admittedQwenSelfResumeToolLoop) and
            not HttpAgentToolLoopAdmitted(c = rejectedToolLoopSkipZeroPark) and
            not HttpAgentToolLoopAdmitted(c = rejectedToolLoopSkipToolExec) and
            not HttpAgentToolLoopAdmitted(c = rejectedToolLoopDropResume);
    }
}
