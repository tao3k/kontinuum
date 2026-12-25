// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package CapabilitySharing {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement def BranchLocalPublication :> KontinuumInvariant {
        doc /* A sealed pure value may serve multiple authorized demands. A
        grant addresses one occurrence in one branch incarnation. Adopt at one
        atomic owner transition against its current immutable revision. Record
        both the original production revision and the revision checked here. */
    }
    item def CapabilityResult {
        attribute producerKey : Integer;
        attribute scopeKey : Integer;
        attribute sourceRevision : Integer;
        doc /* Immutable value and complete ordered read answers up to the
        effect boundary. The producer covers the operation, schema, numerical
        mode, model and preprocessing. A digest needs a qualified binding. */
    }
    item def Demand :> BranchIdentity::BranchInstanceKey {
        attribute issuerId : Integer;
        attribute cutId : Integer;
        attribute revision : Integer;
    }
    item def CapabilitySpec {
        attribute inputSchemaId : Integer;
        attribute resultSchemaId : Integer;
        attribute observerId : Integer;
        attribute producerKey : Integer;
        attribute effectBoundaryId : Integer;
        attribute budgetId : Integer;
    }
    calc def MayReuseValue {
        in pureWithinCut : Boolean; in sameProducer : Boolean;
        in scopeAdmitted : Boolean; in completeEqualAnswers : Boolean;
        return : Boolean;
        pureWithinCut and sameProducer and scopeAdmitted and completeEqualAnswers
    }
    calc def MayPublish {
        in validValue : Boolean; in waiting : Boolean;
        in targetId : Integer; in targetGen : Integer; in targetCut : Integer;
        in ownerId : Integer; in ownerGen : Integer; in ownerCut : Integer;
        return : Boolean;
        validValue and waiting and targetCut == ownerCut and
            BranchIdentity::SameBranchInstance(targetId,targetGen,ownerId,ownerGen)
    }
    requirement def PreserveSearchAnswer :> KontinuumInvariant {
        doc /* The bounded verifier asks only whether any branch succeeds.
        Both successors project to one next state at every reachable step.
        The terminal verdict factors through the same projection.
        The segment up to that verdict exposes no per-path effects. */
    }
    calc def MayFoldFork {
        in pureSegment : Boolean; in existentialObserver : Boolean;
        in terminalFactors : Boolean; in bothSuccessorsCommute : Boolean;
        return : Boolean;
        pureSegment and existentialObserver and terminalFactors and bothSuccessorsCommute
    }
    requirement def VersionedCapabilityPlan :> KontinuumInvariant {
        doc /* A Scheme declaration binds the input and result schemas, observer,
        read and effect boundaries, producer version and budget. Expansion emits
        the reference operation, optimized Program IR and its law obligations.
        POO resolves the profile before admission. A fiber parks at the prompt
        and the recipient claims its one-shot completion. Native execution
        reports actual completion and retains backing through the last reader. */
    }
    calc def MayAdmitNewPlan {
        in schemaChecked : Boolean; in lawsChecked : Boolean;
        in backendQualified : Boolean; in fitsBudget : Boolean;
        return : Boolean;
        schemaChecked and lawsChecked and backendQualified and fitsBudget
    }
    calc def MayReportShadowDecision {
        in immutableSnapshot : Boolean; in allActualReadsResolved : Boolean;
        in pureToDecision : Boolean; return : Boolean;
        immutableSnapshot and allActualReadsResolved and pureToDecision
    }
    requirement def RemoteCapabilityDelivery :> KontinuumInvariant {
        doc /* A parked local continuation names portable work by producer
        and observation contract. The remote worker returns an immutable
        result or a validated checkpoint. The publication authority checks
        issuer, home and writer term in the same transition as the demand.
        A partitioned worker can repeat pure work. Commit waits for the home.
        Stable recovery additionally requires a durable claim and result. */
    }
    calc def MayReceiveRemote {
        in portableAndValidated : Boolean; in mayPublishAtCut : Boolean;
        in addressedIssuer : Integer; in ownerIssuer : Integer;
        in issuedHome : Integer; in currentHome : Integer;
        in issuedTerm : Integer; in currentTerm : Integer;
        return : Boolean;
        portableAndValidated and mayPublishAtCut and addressedIssuer == ownerIssuer and
            issuedHome == currentHome and issuedTerm == currentTerm
    }
    calc def RemoteExamples {
        return : Boolean;
        MayReceiveRemote(true,true,1,1,2,2,8,8) and
        not MayReceiveRemote(true,true,1,1,2,2,7,8) and
        not MayReceiveRemote(true,true,1,1,3,2,8,8) and
        not MayReceiveRemote(true,true,1,3,2,2,8,8) and
        not MayReceiveRemote(false,true,1,1,2,2,8,8) and
        not MayReceiveRemote(true,false,1,1,2,2,8,8)
    }
    calc def PublicationExamples {
        return : Boolean;
        MayPublish(MayReuseValue(true,true,true,true),true,2,6,1,2,6,1) and
        not MayPublish(true,false,1,6,1,1,6,1) and
        not MayPublish(true,true,2,5,1,2,6,1) and
        not MayPublish(true,true,2,6,1,2,6,2) and
        not MayReuseValue(true,true,true,false) and
        not MayReuseValue(true,true,false,true) and
        not MayReuseValue(true,false,true,true) and
        not MayReuseValue(false,true,true,true) and
        not ServicePageReserve::MayResumeDeviceImage(true,true,true,false,true)
    }
    calc def SearchExamples {
        return : Boolean;
        MayFoldFork(true,true,true,true) and
        not MayFoldFork(true,true,true,false) and
        not MayFoldFork(true,false,true,true) and
        not MayFoldFork(true,true,false,true) and
        not MayFoldFork(false,true,true,true)
    }
    calc def VersionExamples {
        return : Boolean;
        MayAdmitNewPlan(true,true,true,true) and
        not MayAdmitNewPlan(true,false,true,true) and
        not MayAdmitNewPlan(true,true,false,true) and
        not MayAdmitNewPlan(true,true,true,false) and
        MayReportShadowDecision(true,true,true) and
        not MayReportShadowDecision(true,false,true) and
        not MayPublish(MayReuseValue(true,false,true,true),true,1,2,0,1,2,0)
    }
    dependency checksPublication from kontinuumEngine::verificationPlane::capabilitySharingProof to BranchLocalPublication;
    dependency checksSearch from kontinuumEngine::verificationPlane::capabilitySharingProof to PreserveSearchAnswer;
    dependency publicationGuard from BranchLocalPublication to MayPublish;
    dependency foldGuard from PreserveSearchAnswer to MayFoldFork;
    dependency describes from VersionedCapabilityPlan to kontinuumEngine::modelsPlane::spec;
    dependency lowers from VersionedCapabilityPlan to kontinuumEngine::compilerPlane::graphIr;
    dependency schedules from VersionedCapabilityPlan to kontinuumEngine::runtimePlane::fiberScheduler;
    dependency qualifies from VersionedCapabilityPlan to MayAdmitNewPlan;
    dependency recovers from RemoteCapabilityDelivery to KontinuumPortableCheckpointMigration::migrationSystem;
    dependency checksAuthority from RemoteCapabilityDelivery to MayReceiveRemote;
    dependency checksRemoteDelivery from kontinuumEngine::verificationPlane::capabilitySharingProof to RemoteCapabilityDelivery;
}
