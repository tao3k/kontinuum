// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ClauseAllocation {
    private import Kontinuum::kontinuumEngine;
    private import BranchIdentity::*;
    private import GraphIrSnapshots::*;
    private import ClauseReads::*;
    private import AscentClauseSelection::*;
    private import ThreadActorWake::*;
    private import InferenceBranch::*;
    private import ClauseResumption::*;
    private import HostKvCustody::*;
    private import MetalRetirement::*;
    private import GraphClauseHandoff::*;
    private import ClauseFullEvaluation::*;

    part graphHandoffModel : Kontinuum::FormalArtifact { doc /* dev/proofs/quint/transactional-plan-rollback/graph_clause_handoff.qnt */ }
    part graphCancelCustodyProof : Kontinuum::FormalArtifact { doc /* dev/proofs/lean/GraphCancelCustody.lean */ }
    part gambitActorHandoffProof : Kontinuum::FormalArtifact { doc /* dev/proofs/lean/GambitActorHandoff.lean */ }
    part concurrencyVerification : Kontinuum::YuanxuModule { doc /* scenarios/concurrency-verification/interface.ss */ }

    dependency publicationDrivesClearance from kontinuumEngine::compilerPlane::graphIr to GraphClearance;
    dependency pooPublishesHead from PublishPooSnapshot to kontinuumEngine::compilerPlane::graphIr;
    dependency ascentSelectsReads from SelectClauseObservations to kontinuumEngine::compilerPlane::ascentScheduler;
    dependency branchInstallsDecision from InstallClauseDecision to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency actorReservesFullEvaluation from RouteClauseImpact to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency ascentExecutesFullEvaluation from EvaluateClauseFully to kontinuumEngine::compilerPlane::ascentScheduler;
    dependency authorizeOriginalBranch from AuthorizeTicketUse to SameBranchInstance;
    dependency authorizeOriginalSubmission from AuthorizeTicketUse to SameMetalSubmission;
    dependency workerReturnsCapturedBorrow from GerbilActorProtocol::threadScheduler to ReturnCpuBorrow;
    dependency admitAgainstCustody from AdmitCpuBorrow to kontinuumEngine::runtimePlane::recurrentState;
    dependency returnToCustody from ReturnCpuBorrow to kontinuumEngine::runtimePlane::recurrentState;
    dependency closeBranchAdmission from RevokeBranch to kontinuumEngine::runtimePlane::recurrentState;
    dependency custodyIssuesReceipt from AcknowledgeCpuQuiescence to kontinuumEngine::runtimePlane::recurrentState;
    dependency lateReceiptForHostDrain from CancelGraphClause to ReturnRevokedCpuBorrow;
    dependency ackCarriesCapturedInstance from AcknowledgeCpuQuiescence to SameBranchInstance;
    dependency gerbilOwnsRevocation from RevokeBranch to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency schedulerRoutesWakes from RouteFiberWake to GerbilActorProtocol::threadScheduler;
    dependency branchOwnsOneShotClaim from ClaimClauseResume to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency resumeThroughDelimitedControl from ResumeClauseContinuation to kontinuumEngine::runtimePlane::continuation;
    dependency runtimeReleasesHost from DrainHostKv to kontinuumEngine::runtimePlane::recurrentState;
    dependency substrateRetiresTicket from RetireGpuFence to kontinuumEngine::kernelPlane::substrate;
    dependency ownerMaintainsCursor from kontinuumEngine::runtimePlane::inferenceEngine to ClauseRevisionCursor;
    dependency decisionInstallGuard from graphOrderedClauseHandoff to MayInstallGraphDecision;
    dependency claimAndCommitGuard from graphOrderedClauseHandoff to TicketHasGraphClearance;
    dependency graphHandoffEvidence from graphHandoffModel to graphOrderedClauseHandoff;
    dependency cancelScheduleEvidence from graphHandoffModel to cancellationCustody;
    dependency cancelAlgebraEvidence from graphCancelCustodyProof to cancellationCustody;
    dependency checkpointRecordsReads from ClauseCheckpoint to DependencyFootprint;
    dependency decoderOwnsFootprint from kontinuumEngine::compilerPlane::contractDecoder to DependencyFootprint;
    dependency decoderRegistersReads from kontinuumEngine::compilerPlane::contractDecoder
        to kontinuumEngine::compilerPlane::graphIr;
    dependency selectorUsesIndex from kontinuumEngine::compilerPlane::ascentScheduler
        to kontinuumEngine::compilerPlane::graphIr;
    dependency rulesSelectAffectedCuts from kontinuumEngine::compilerPlane::ascentScheduler
        to impactReport;
    dependency ownerRechecksDecision from kontinuumEngine::runtimePlane::inferenceEngine
        to impactReport;
    dependency leaseFollowsFence from fencedTicketRetirement to TicketLifecycle;
    dependency branchOwnerKeepsCut from kontinuumEngine::runtimePlane::inferenceEngine
        to checkpoint;
    dependency substrateKeepsTicket from kontinuumEngine::kernelPlane::substrate
        to pendingVerification;

    dependency custodyForHostKv from kontinuumEngine::runtimePlane::recurrentState to cpuCustody;
    dependency graphOwnsSourceVersion from kontinuumEngine::compilerPlane::graphIr to sourceVersion;
    dependency engineTracksRevision from kontinuumEngine::runtimePlane::inferenceEngine to revisionCursor;
    dependency concurrencyOwnsOneShotCas from GerbilActorProtocol::concurrency to PrevalidatedOneShotNextState;
    dependency concurrencyOwnsNurseryCas from GerbilActorProtocol::concurrency to NurseryRefillAllowed;
    dependency handoffProofDischargesControl from gambitActorHandoffProof to GerbilActorProtocol::concurrency;
    dependency verificationExercisesActorReply from concurrencyVerification to DirectReplyCompletionSafe;
}
