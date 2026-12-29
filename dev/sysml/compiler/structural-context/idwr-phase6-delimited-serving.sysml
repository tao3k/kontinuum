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

    requirement def <'REQ-IDWR-39'> HttpResilientPrunedSearchSoundness {
        doc /* HTTP/SSE speculative tree-search (/v1/search) and SIGKILL-resilient serving powered by native :std/control promote-one-shot-continuation! + abort-current-continuation + one-shot crash-recovery supervisor MUST explore >= 3 branches, entropy-prune >= 1 low-confidence branch saving >= 4 full-depth AMX tokens, transparently self-heal >= 1 real OS SIGKILL Worker crash with zero HTTP 500 errors seen by clients, emit SSE [DONE], and enforce maxActiveBigModels <= 1, coordGpuMb == 0, and zero NaN/Inf. */
    }

    part def HttpResilientSearchContract {
        attribute branchesExplored : Integer;
        attribute branchesPruned : Integer;
        attribute tokensSavedByPrune : Integer;
        attribute sigkillRecovered : Integer;
        attribute httpZero500Ok : Integer;
        attribute sseDoneSentinel : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def HttpResilientSearchAdmitted {
        in c : HttpResilientSearchContract;
        return ok : Boolean =
            c.branchesExplored >= 3 and c.branchesExplored <= 64 and
            c.branchesPruned >= 1 and c.branchesPruned < c.branchesExplored and
            c.tokensSavedByPrune >= 4 and
            c.sigkillRecovered >= 1 and
            c.httpZero500Ok == 1 and
            c.sseDoneSentinel == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedTriBranchPrunedSigkillHeal : HttpResilientSearchContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 1;
        attribute :>> tokensSavedByPrune = 12; attribute :>> sigkillRecovered = 1;
        attribute :>> httpZero500Ok = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedQuadBranchPrunedSigkillHeal : HttpResilientSearchContract {
        attribute :>> branchesExplored = 4; attribute :>> branchesPruned = 2;
        attribute :>> tokensSavedByPrune = 20; attribute :>> sigkillRecovered = 1;
        attribute :>> httpZero500Ok = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedHsrchSkipPrune : HttpResilientSearchContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 0;
        attribute :>> tokensSavedByPrune = 0; attribute :>> sigkillRecovered = 1;
        attribute :>> httpZero500Ok = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedHsrchDropCrashHeal : HttpResilientSearchContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 1;
        attribute :>> tokensSavedByPrune = 12; attribute :>> sigkillRecovered = 0;
        attribute :>> httpZero500Ok = 0; attribute :>> sseDoneSentinel = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedHsrchExceedActiveBig : HttpResilientSearchContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 1;
        attribute :>> tokensSavedByPrune = 12; attribute :>> sigkillRecovered = 1;
        attribute :>> httpZero500Ok = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 2; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-40'> HttpChatSigkillSelfHealAndTelemetrySoundness {
        doc /* Primary OpenAI POST /v1/chat/completions endpoint MUST transparently self-heal a real OS SIGKILL Worker crash before SSE header flush by respawning a distinct Worker OS PID and delivering 200 OK with full BPE SSE chunks and [DONE] (zero HTTP 500s), while lock-free GET /v1/telemetry reports unified delimited-control metrics (sigkill_recovered, max_active_big <= 1, coord_gpu_mb == 0, total_nan_inf == 0). */
    }

    part def HttpChatResilienceTelemetryContract {
        attribute sigkillRecovered : Integer;
        attribute chatHttp200Zero500 : Integer;
        attribute chatChunksCompleted : Integer;
        attribute chatDoneSentinel : Integer;
        attribute telemetryHttp200 : Integer;
        attribute telemetryReportsHeal : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def HttpChatResilienceTelemetryAdmitted {
        in c : HttpChatResilienceTelemetryContract;
        return ok : Boolean =
            c.chatChunksCompleted >= 4 and c.chatChunksCompleted <= 4096 and
            c.sigkillRecovered >= 1 and
            c.chatHttp200Zero500 == 1 and
            c.chatDoneSentinel == 1 and
            c.telemetryHttp200 == 1 and
            c.telemetryReportsHeal == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedChatSigkillHealQwen : HttpChatResilienceTelemetryContract {
        attribute :>> sigkillRecovered = 1; attribute :>> chatHttp200Zero500 = 1;
        attribute :>> chatChunksCompleted = 10; attribute :>> chatDoneSentinel = 1;
        attribute :>> telemetryHttp200 = 1; attribute :>> telemetryReportsHeal = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedChatSigkillHealGemma : HttpChatResilienceTelemetryContract {
        attribute :>> sigkillRecovered = 2; attribute :>> chatHttp200Zero500 = 1;
        attribute :>> chatChunksCompleted = 8; attribute :>> chatDoneSentinel = 1;
        attribute :>> telemetryHttp200 = 1; attribute :>> telemetryReportsHeal = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedChatHealDropSigkill : HttpChatResilienceTelemetryContract {
        attribute :>> sigkillRecovered = 0; attribute :>> chatHttp200Zero500 = 0;
        attribute :>> chatChunksCompleted = 10; attribute :>> chatDoneSentinel = 0;
        attribute :>> telemetryHttp200 = 1; attribute :>> telemetryReportsHeal = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedChatHealSkipTelemetry : HttpChatResilienceTelemetryContract {
        attribute :>> sigkillRecovered = 1; attribute :>> chatHttp200Zero500 = 1;
        attribute :>> chatChunksCompleted = 10; attribute :>> chatDoneSentinel = 1;
        attribute :>> telemetryHttp200 = 0; attribute :>> telemetryReportsHeal = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedChatHealLeakGpu : HttpChatResilienceTelemetryContract {
        attribute :>> sigkillRecovered = 1; attribute :>> chatHttp200Zero500 = 1;
        attribute :>> chatChunksCompleted = 10; attribute :>> chatDoneSentinel = 1;
        attribute :>> telemetryHttp200 = 1; attribute :>> telemetryReportsHeal = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 256; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-41'> NamedSessionTimelineRewindSoundness {
        doc /* Named multi-turn session timeline store powered by FNV-1a-sealed Continuation Cuts MUST track >= 2 isolated named sessions, verify the target historical turn's FNV-1a seal fail-closed before rewinding, restore the exact cursor token ID (zero cursor drift), branch forward cleanly onto a counterfactual specialist model (e.g., Gemma-4-26B -> rewind -> Qwen4-35B 40L + Cold PLE), and enforce maxActiveBigModels <= 1, coordGpuMb == 0, and zero NaN/Inf. */
    }

    part def SessionTimelineRewindContract {
        attribute sessionsTracked : Integer;
        attribute turnsBeforeRewind : Integer;
        attribute rewindTargetTurn : Integer;
        attribute sealVerified : Integer;
        attribute cursorExactMatch : Integer;
        attribute crossModelBranchOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def SessionTimelineRewindAdmitted {
        in c : SessionTimelineRewindContract;
        return ok : Boolean =
            c.sessionsTracked >= 2 and c.sessionsTracked <= 256 and
            c.turnsBeforeRewind >= 2 and
            c.rewindTargetTurn >= 1 and c.rewindTargetTurn < c.turnsBeforeRewind and
            c.sealVerified == 1 and
            c.cursorExactMatch == 1 and
            c.crossModelBranchOk == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedDualSessionGemmaToQwenRewind : SessionTimelineRewindContract {
        attribute :>> sessionsTracked = 2; attribute :>> turnsBeforeRewind = 2;
        attribute :>> rewindTargetTurn = 1; attribute :>> sealVerified = 1;
        attribute :>> cursorExactMatch = 1; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedTriSessionDeepRewind : SessionTimelineRewindContract {
        attribute :>> sessionsTracked = 3; attribute :>> turnsBeforeRewind = 4;
        attribute :>> rewindTargetTurn = 2; attribute :>> sealVerified = 1;
        attribute :>> cursorExactMatch = 1; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedRewindSkipSeal : SessionTimelineRewindContract {
        attribute :>> sessionsTracked = 2; attribute :>> turnsBeforeRewind = 2;
        attribute :>> rewindTargetTurn = 1; attribute :>> sealVerified = 0;
        attribute :>> cursorExactMatch = 1; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedRewindCursorDrift : SessionTimelineRewindContract {
        attribute :>> sessionsTracked = 2; attribute :>> turnsBeforeRewind = 2;
        attribute :>> rewindTargetTurn = 1; attribute :>> sealVerified = 1;
        attribute :>> cursorExactMatch = 0; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedRewindNoBranchFork : SessionTimelineRewindContract {
        attribute :>> sessionsTracked = 2; attribute :>> turnsBeforeRewind = 2;
        attribute :>> rewindTargetTurn = 1; attribute :>> sealVerified = 1;
        attribute :>> cursorExactMatch = 1; attribute :>> crossModelBranchOk = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-42'> SessionTimelinePersistRequirement {
        doc /* Phase 45: Persistent On-Disk FNV-1a-Sealed Session Timeline Snapshots &
             * Cross-Gateway/Cross-PID Cold-Load Time-Travel Rewind (`POST /v1/sessions/save`
             * & `POST /v1/sessions/load`). Must atomically persist a multi-turn session
             * timeline with both per-turn cut seals and a whole-timeline envelope FNV-1a seal,
             * fail-closed reject 1-byte tampered snapshots (`400 Bad Request`), cold-load into
             * a fresh Gateway + distinct Worker OS PID, and execute a cross-model counterfactual
             * time-travel rewind with exact cursor restoration and `active_big <= 1`. */
    }

    part def SessionTimelinePersistContract {
        attribute turnsPersisted : Integer;
        attribute tamperRejected : Integer;
        attribute reloadSealVerified : Integer;
        attribute crossPidResumed : Integer;
        attribute rewindCursorMatch : Integer;
        attribute crossModelBranchOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def SessionTimelinePersistAdmitted {
        in c : SessionTimelinePersistContract;
        return ok : Boolean =
            c.turnsPersisted >= 2 and c.turnsPersisted <= 4096 and
            c.tamperRejected == 1 and
            c.reloadSealVerified == 1 and
            c.crossPidResumed == 1 and
            c.rewindCursorMatch == 1 and
            c.crossModelBranchOk == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedColdLoadGemmaToQwenRewind : SessionTimelinePersistContract {
        attribute :>> turnsPersisted = 2; attribute :>> tamperRejected = 1;
        attribute :>> reloadSealVerified = 1; attribute :>> crossPidResumed = 1;
        attribute :>> rewindCursorMatch = 1; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedDeepColdLoadPersist : SessionTimelinePersistContract {
        attribute :>> turnsPersisted = 5; attribute :>> tamperRejected = 1;
        attribute :>> reloadSealVerified = 1; attribute :>> crossPidResumed = 1;
        attribute :>> rewindCursorMatch = 1; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPersistSkipTamperReject : SessionTimelinePersistContract {
        attribute :>> turnsPersisted = 2; attribute :>> tamperRejected = 0;
        attribute :>> reloadSealVerified = 1; attribute :>> crossPidResumed = 1;
        attribute :>> rewindCursorMatch = 1; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPersistDropCrossPid : SessionTimelinePersistContract {
        attribute :>> turnsPersisted = 2; attribute :>> tamperRejected = 1;
        attribute :>> reloadSealVerified = 1; attribute :>> crossPidResumed = 0;
        attribute :>> rewindCursorMatch = 1; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPersistCursorMismatch : SessionTimelinePersistContract {
        attribute :>> turnsPersisted = 2; attribute :>> tamperRejected = 1;
        attribute :>> reloadSealVerified = 1; attribute :>> crossPidResumed = 1;
        attribute :>> rewindCursorMatch = 0; attribute :>> crossModelBranchOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-43'> SessionDagBranchRequirement {
        doc /* Phase 46: Non-Destructive Named DAG Branching (`POST /v1/sessions/branch`,
             * `POST /v1/sessions/checkout`, `GET /v1/sessions/tree`) & Multi-Branch
             * Persistence. Must fork a named counterfactual branch from any FNV-1a-sealed
             * turn without truncating the source branch, switch active branch heads in O(1)
             * with fail-closed seal verification, serve lock-free DAG trees as native JSON,
             * and strictly uphold `active_big <= 1` and `0 MB` Coordinator GPU. */
    }

    part def SessionDagBranchContract {
        attribute branchCount : Integer;
        attribute sourceTurnsPreserved : Integer;
        attribute forkSealVerified : Integer;
        attribute forkCursorMatch : Integer;
        attribute checkoutSwitchOk : Integer;
        attribute treeQueryOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def SessionDagBranchAdmitted {
        in c : SessionDagBranchContract;
        return ok : Boolean =
            c.branchCount >= 2 and c.branchCount <= 64 and
            c.sourceTurnsPreserved == 1 and
            c.forkSealVerified == 1 and
            c.forkCursorMatch == 1 and
            c.checkoutSwitchOk == 1 and
            c.treeQueryOk == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedDualBranchGemmaMainQwenAlt : SessionDagBranchContract {
        attribute :>> branchCount = 2; attribute :>> sourceTurnsPreserved = 1;
        attribute :>> forkSealVerified = 1; attribute :>> forkCursorMatch = 1;
        attribute :>> checkoutSwitchOk = 1; attribute :>> treeQueryOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedTriBranchDagExploration : SessionDagBranchContract {
        attribute :>> branchCount = 3; attribute :>> sourceTurnsPreserved = 1;
        attribute :>> forkSealVerified = 1; attribute :>> forkCursorMatch = 1;
        attribute :>> checkoutSwitchOk = 1; attribute :>> treeQueryOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDagTruncateSource : SessionDagBranchContract {
        attribute :>> branchCount = 2; attribute :>> sourceTurnsPreserved = 0;
        attribute :>> forkSealVerified = 1; attribute :>> forkCursorMatch = 1;
        attribute :>> checkoutSwitchOk = 1; attribute :>> treeQueryOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDagSkipForkSeal : SessionDagBranchContract {
        attribute :>> branchCount = 2; attribute :>> sourceTurnsPreserved = 1;
        attribute :>> forkSealVerified = 0; attribute :>> forkCursorMatch = 1;
        attribute :>> checkoutSwitchOk = 1; attribute :>> treeQueryOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDagDropCheckoutTree : SessionDagBranchContract {
        attribute :>> branchCount = 2; attribute :>> sourceTurnsPreserved = 1;
        attribute :>> forkSealVerified = 1; attribute :>> forkCursorMatch = 1;
        attribute :>> checkoutSwitchOk = 0; attribute :>> treeQueryOk = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-44'> SessionDagMergeRequirement {
        doc /* Phase 47: Cross-Branch Counterfactual Comparison, Winner Selection &
             * Epistemic DAG Merge (`POST /v1/sessions/compare` & `POST /v1/sessions/merge`).
             * Must verify dual branch-head FNV-1a seals, compute exact Lowest Common Ancestor
             * (LCA) fork turn & deterministic epistemic winner, fail-closed reject self-merge
             * (`source == target`), execute specialist synthesis with dual-parent merge lineage
             * sealed into the new Continuation Cut, and uphold `active_big <= 1` + `0 MB` GPU. */
    }

    part def SessionDagMergeContract {
        attribute compareOk : Integer;
        attribute lcaTurn : Integer;
        attribute dualSealsVerified : Integer;
        attribute selfMergeRejected : Integer;
        attribute mergeParentRecorded : Integer;
        attribute mergeSynthesisTokens : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def SessionDagMergeAdmitted {
        in c : SessionDagMergeContract;
        return ok : Boolean =
            c.lcaTurn >= 1 and c.lcaTurn <= 4096 and
            c.compareOk == 1 and
            c.dualSealsVerified == 1 and
            c.selfMergeRejected == 1 and
            c.mergeParentRecorded == 1 and
            c.mergeSynthesisTokens >= 4 and c.mergeSynthesisTokens <= 4096 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedQwenAltMergedIntoMain : SessionDagMergeContract {
        attribute :>> compareOk = 1; attribute :>> lcaTurn = 1;
        attribute :>> dualSealsVerified = 1; attribute :>> selfMergeRejected = 1;
        attribute :>> mergeParentRecorded = 1; attribute :>> mergeSynthesisTokens = 8;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedDeepDagSynthesisMerge : SessionDagMergeContract {
        attribute :>> compareOk = 1; attribute :>> lcaTurn = 3;
        attribute :>> dualSealsVerified = 1; attribute :>> selfMergeRejected = 1;
        attribute :>> mergeParentRecorded = 1; attribute :>> mergeSynthesisTokens = 16;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedMergeSkipDualSeal : SessionDagMergeContract {
        attribute :>> compareOk = 1; attribute :>> lcaTurn = 1;
        attribute :>> dualSealsVerified = 0; attribute :>> selfMergeRejected = 1;
        attribute :>> mergeParentRecorded = 1; attribute :>> mergeSynthesisTokens = 8;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedMergeAllowSelfMerge : SessionDagMergeContract {
        attribute :>> compareOk = 1; attribute :>> lcaTurn = 1;
        attribute :>> dualSealsVerified = 1; attribute :>> selfMergeRejected = 0;
        attribute :>> mergeParentRecorded = 1; attribute :>> mergeSynthesisTokens = 8;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedMergeDropLineage : SessionDagMergeContract {
        attribute :>> compareOk = 1; attribute :>> lcaTurn = 1;
        attribute :>> dualSealsVerified = 1; attribute :>> selfMergeRejected = 1;
        attribute :>> mergeParentRecorded = 0; attribute :>> mergeSynthesisTokens = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-45'> CliDagWorkflowRequirement {
        doc /* Phase 48: Unified Desktop CLI Cognitive DAG Control Plane (`kontinuum`
             * REPL/Script `/turn`, `/branch`, `/checkout`, `/tree`, `/compare`, `/merge`,
             * `/save`, `/load`). Must execute a complete interactive/scripted Git-like
             * counterfactual branching, O(1) checkout, LCA comparison, dual-parent
             * specialist synthesis merge, and atomic v2 DAG save/load workflow inside
             * the 0-MB-GPU Coordinator CLI with `active_big <= 1` and clean Worker exit. */
    }

    part def CliDagWorkflowContract {
        attribute dagCmdsExecuted : Integer;
        attribute branchOk : Integer;
        attribute checkoutOk : Integer;
        attribute compareMergeOk : Integer;
        attribute saveLoadOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute workerExitZero : Integer;
        attribute totalNanInf : Integer;
    }

    calc def CliDagWorkflowAdmitted {
        in c : CliDagWorkflowContract;
        return ok : Boolean =
            c.dagCmdsExecuted >= 6 and c.dagCmdsExecuted <= 4096 and
            c.branchOk == 1 and
            c.checkoutOk == 1 and
            c.compareMergeOk == 1 and
            c.saveLoadOk == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.workerExitZero == 1 and
            c.totalNanInf == 0;
    }

    part admittedCliFullDagLifecycle : CliDagWorkflowContract {
        attribute :>> dagCmdsExecuted = 9; attribute :>> branchOk = 1;
        attribute :>> checkoutOk = 1; attribute :>> compareMergeOk = 1;
        attribute :>> saveLoadOk = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part admittedCliMinimalDagLifecycle : CliDagWorkflowContract {
        attribute :>> dagCmdsExecuted = 6; attribute :>> branchOk = 1;
        attribute :>> checkoutOk = 1; attribute :>> compareMergeOk = 1;
        attribute :>> saveLoadOk = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedCliDagSkipBranchCheckout : CliDagWorkflowContract {
        attribute :>> dagCmdsExecuted = 9; attribute :>> branchOk = 0;
        attribute :>> checkoutOk = 0; attribute :>> compareMergeOk = 1;
        attribute :>> saveLoadOk = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedCliDagSkipCompareMerge : CliDagWorkflowContract {
        attribute :>> dagCmdsExecuted = 9; attribute :>> branchOk = 1;
        attribute :>> checkoutOk = 1; attribute :>> compareMergeOk = 0;
        attribute :>> saveLoadOk = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedCliDagSkipSaveLoad : CliDagWorkflowContract {
        attribute :>> dagCmdsExecuted = 9; attribute :>> branchOk = 1;
        attribute :>> checkoutOk = 1; attribute :>> compareMergeOk = 1;
        attribute :>> saveLoadOk = 0; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-46'> PrunedDagAutomergeRequirement {
        doc /* Phase 49: Streaming SSE N-Way COW Multi-Shot Exploration with
             * `abort-current-continuation` Entropy Pruning, Epistemic Winner Auto-Merge &
             * Live OS `SIGKILL` Crash Recovery (`server/http-plane/features/delimited-gateway/dag-auto-merge.ss`,
             * `POST /v1/sessions/auto-merge` with `stream: true`). Must compose 3 nested
             * native `:std/control` prompts (outer SIGKILL supervisor -> middle COW
             * multi-shot exploration -> inner entropy-pruned branch abort), materialize
             * surviving DAG branches, merge the cryptographic LCA winner into `main`,
             * close SSE cleanly with `[DONE]`, and uphold `active_big <= 1` + `0 MB` GPU. */
    }

    part def PrunedDagAutomergeContract {
        attribute branchesExplored : Integer;
        attribute branchesPruned : Integer;
        attribute tokensSavedByPrune : Integer;
        attribute sigkillRecovered : Integer;
        attribute winnerMergedOk : Integer;
        attribute sseDoneSentinel : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def PrunedDagAutomergeAdmitted {
        in c : PrunedDagAutomergeContract;
        return ok : Boolean =
            c.branchesExplored >= 3 and c.branchesExplored <= 64 and
            c.branchesPruned >= 1 and c.branchesPruned < c.branchesExplored and
            c.tokensSavedByPrune >= 4 and
            c.sigkillRecovered >= 1 and
            c.winnerMergedOk == 1 and
            c.sseDoneSentinel == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedTriBranchPrunedSigkillAutomerge : PrunedDagAutomergeContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 1;
        attribute :>> tokensSavedByPrune = 8; attribute :>> sigkillRecovered = 1;
        attribute :>> winnerMergedOk = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedQuadBranchPrunedAutomerge : PrunedDagAutomergeContract {
        attribute :>> branchesExplored = 4; attribute :>> branchesPruned = 2;
        attribute :>> tokensSavedByPrune = 16; attribute :>> sigkillRecovered = 1;
        attribute :>> winnerMergedOk = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPdagSkipPrune : PrunedDagAutomergeContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 0;
        attribute :>> tokensSavedByPrune = 0; attribute :>> sigkillRecovered = 1;
        attribute :>> winnerMergedOk = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPdagDropSigkillHeal : PrunedDagAutomergeContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 1;
        attribute :>> tokensSavedByPrune = 8; attribute :>> sigkillRecovered = 0;
        attribute :>> winnerMergedOk = 1; attribute :>> sseDoneSentinel = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPdagSkipWinnerMerge : PrunedDagAutomergeContract {
        attribute :>> branchesExplored = 3; attribute :>> branchesPruned = 1;
        attribute :>> tokensSavedByPrune = 8; attribute :>> sigkillRecovered = 1;
        attribute :>> winnerMergedOk = 0; attribute :>> sseDoneSentinel = 0;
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
            not HttpAgentToolLoopAdmitted(c = rejectedToolLoopDropResume) and
            HttpResilientSearchAdmitted(c = admittedTriBranchPrunedSigkillHeal) and
            HttpResilientSearchAdmitted(c = admittedQuadBranchPrunedSigkillHeal) and
            not HttpResilientSearchAdmitted(c = rejectedHsrchSkipPrune) and
            not HttpResilientSearchAdmitted(c = rejectedHsrchDropCrashHeal) and
            not HttpResilientSearchAdmitted(c = rejectedHsrchExceedActiveBig) and
            HttpChatResilienceTelemetryAdmitted(c = admittedChatSigkillHealQwen) and
            HttpChatResilienceTelemetryAdmitted(c = admittedChatSigkillHealGemma) and
            not HttpChatResilienceTelemetryAdmitted(c = rejectedChatHealDropSigkill) and
            not HttpChatResilienceTelemetryAdmitted(c = rejectedChatHealSkipTelemetry) and
            not HttpChatResilienceTelemetryAdmitted(c = rejectedChatHealLeakGpu) and
            SessionTimelineRewindAdmitted(c = admittedDualSessionGemmaToQwenRewind) and
            SessionTimelineRewindAdmitted(c = admittedTriSessionDeepRewind) and
            not SessionTimelineRewindAdmitted(c = rejectedRewindSkipSeal) and
            not SessionTimelineRewindAdmitted(c = rejectedRewindCursorDrift) and
            not SessionTimelineRewindAdmitted(c = rejectedRewindNoBranchFork) and
            SessionTimelinePersistAdmitted(c = admittedColdLoadGemmaToQwenRewind) and
            SessionTimelinePersistAdmitted(c = admittedDeepColdLoadPersist) and
            not SessionTimelinePersistAdmitted(c = rejectedPersistSkipTamperReject) and
            not SessionTimelinePersistAdmitted(c = rejectedPersistDropCrossPid) and
            not SessionTimelinePersistAdmitted(c = rejectedPersistCursorMismatch) and
            SessionDagBranchAdmitted(c = admittedDualBranchGemmaMainQwenAlt) and
            SessionDagBranchAdmitted(c = admittedTriBranchDagExploration) and
            not SessionDagBranchAdmitted(c = rejectedDagTruncateSource) and
            not SessionDagBranchAdmitted(c = rejectedDagSkipForkSeal) and
            not SessionDagBranchAdmitted(c = rejectedDagDropCheckoutTree) and
            SessionDagMergeAdmitted(c = admittedQwenAltMergedIntoMain) and
            SessionDagMergeAdmitted(c = admittedDeepDagSynthesisMerge) and
            not SessionDagMergeAdmitted(c = rejectedMergeSkipDualSeal) and
            not SessionDagMergeAdmitted(c = rejectedMergeAllowSelfMerge) and
            not SessionDagMergeAdmitted(c = rejectedMergeDropLineage) and
            CliDagWorkflowAdmitted(c = admittedCliFullDagLifecycle) and
            CliDagWorkflowAdmitted(c = admittedCliMinimalDagLifecycle) and
            not CliDagWorkflowAdmitted(c = rejectedCliDagSkipBranchCheckout) and
            not CliDagWorkflowAdmitted(c = rejectedCliDagSkipCompareMerge) and
            not CliDagWorkflowAdmitted(c = rejectedCliDagSkipSaveLoad) and
            PrunedDagAutomergeAdmitted(c = admittedTriBranchPrunedSigkillAutomerge) and
            PrunedDagAutomergeAdmitted(c = admittedQuadBranchPrunedAutomerge) and
            not PrunedDagAutomergeAdmitted(c = rejectedPdagSkipPrune) and
            not PrunedDagAutomergeAdmitted(c = rejectedPdagDropSigkillHeal) and
            not PrunedDagAutomergeAdmitted(c = rejectedPdagSkipWinnerMerge);
    }
}
