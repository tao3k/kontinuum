// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package HybridCheckpoint {
    private import ScalarValues::*;
    private import HybridStateRecovery::*;
    private import InferenceRegion::LoadedModelBinding;
    private import ProgramBranchOwner::ProgramWait;
    private import ProgramBranchOwner::SameProgramWait;
    private import ClauseResumption::CanAdoptAfterResume;
    private import ThreadActorWake::MayClaimActorWait;
    private import ThreadActorWake::GrantStructuredWorkers;
    private import FusedRegionBackend::HybridSpanEntry;
    private import ForcedDecodeSpan::IssueForcedSpan;
    private import DriverTape::*;
    private import InferenceRegion::RecurrentUpdateUse;
    private import RegionSelection::LegalDriverStore;
    private import RegionSelection::DriverRoute;
    private import RegionSelection::ArchiveRoute;
    private import MetalRetirement::MetalSubmissionKey;

    calc def FitsReplayStorage {
        in positions : Integer; in stride : Integer; in room : Integer;
        in retainedAnchor : Boolean; in privateLease : Boolean;
        return : Boolean;
        positions > 0 and stride > 0 and retainedAnchor and privateLease and room >= positions*stride
    }
    action def IssueHybridForcedSpan {
        doc /* Reuse the ordinary mixed-wave admission, including B's reservation. At submit the anchor represents A's current model, lineage and cursor. The driver area has an exclusive writer and remains readable through every borrower. */
        in item binary : HybridSpanEntry; in item layout : TapeLayout; in item useFacts : RecurrentUpdateUse;
        in item store : DriverStore; in lowerQualified : Boolean; in sourceOwner : Integer; in peerOwner : Integer;
        in frozenForOriginalTable : Boolean; in requiredOwners : Integer[0..*]; in demandComplete : Boolean;
        in anchorBoundToCurrentInput : Boolean; in ownsDriverLease : Boolean;
        action ordinary : IssueForcedSpan;
        bind ordinary.spanBinary = binary;
        attribute positions : Integer = layout.ownerIds->SequenceFunctions::size();
        attribute keptCount : Integer = CountKept(layout.ownerIds,layout.kept,positions);
        attribute rowTableOk : Boolean = if ordinary.peerOrdinal < 0 or ordinary.peerOrdinal >= positions ? false else
            sourceOwner != peerOwner and positions == binary.spanLength+1 and
            layout.ownerIds#(ordinary.peerOrdinal+1) == peerOwner and CountKept(layout.ownerIds,sourceOwner,positions) == binary.spanLength;
        out accepted : Boolean = ordinary.issue and frozenForOriginalTable and rowTableOk and layout.kept->SequenceFunctions::includes(sourceOwner) and
            DriverRoute(layout.ownerIds,requiredOwners,layout.kept,demandComplete) == ArchiveRoute::recordDrivers and
            LegalDriverStore(useFacts,store,ordinary.graphRevision,binary.binaryId,lowerQualified) and
            FitsLayout(layout,store.payloadWords,binary.driverPositions) and layout.strideBytes == binary.driverStride and
            FitsReplayStorage(keptCount,binary.driverStride,layout.capacityBytes-layout.baseBytes,anchorBoundToCurrentInput,ownsDriverLease);
    }

    calc def MayReadPackedDriver {
        doc /* Retirement transfers the lease to the retained cut. A restore worker needs its own scoped borrow, including after logical cancellation until its final read. Rebinding the command slot does not transfer ownership of this storage. */
        in item frozen : TapeLayout; in item original : MetalSubmissionKey; in item borrower : ProgramWait; in item dispatched : ProgramWait;
        in resource : Integer; in generation : Integer; in holdLive : Boolean; in acquiredSuccessfulImage : Boolean;
        in ownerId : Integer; in sourceOrdinal : Integer; in offsetInBranch : Integer; in ordinal : Integer; in atBytes : Integer;
        return : Boolean;
        acquiredSuccessfulImage and SameProgramWait(borrower,dispatched) and
            HoldsOriginalStorage(frozen,original,resource,generation,holdLive) and
            MatchesDriver(frozen,ownerId,sourceOrdinal,offsetInBranch,ordinal,atBytes)
    }
    calc def ReadPackedPrefix {
        doc /* The worker reports one source ordinal, archive ordinal and byte address per expected branch position. firstOffset is the anchor position relative to the issuing span. */
        in item frozen : TapeLayout; in item original : MetalSubmissionKey; in item borrower : ProgramWait; in item dispatched : ProgramWait;
        in resource : Integer; in generation : Integer; in holdLive : Boolean; in acquired : Boolean;
        in ownerId : Integer; in firstOffset : Integer; in count : Integer;
        in sources : Integer[0..*] ordered nonunique; in ordinals : Integer[0..*] ordered nonunique; in addresses : Integer[0..*] ordered nonunique;
        return : Boolean;
        if count < 0 or firstOffset < 0 or sources->SequenceFunctions::size() != count or ordinals->SequenceFunctions::size() != count or
            addresses->SequenceFunctions::size() != count ? false else if count == 0 ? true else
            (1..count)->ControlFunctions::forAll { in i : Integer;
                MayReadPackedDriver(frozen,original,borrower,dispatched,resource,generation,holdLive,acquired,
                    ownerId,sources#(i),firstOffset+i-1,ordinals#(i),addresses#(i))
            }
    }

    item def PackedRecoveryMaterial :> RecoveryMaterial {
        doc /* A worker receipt for the retained driver route. Snapshot provenance binds cellFrom.originId to the entry in the frozen command. Each read contributes the next source position in the replay interval. */
        item layout : TapeLayout; item original : MetalSubmissionKey; item dispatched : ProgramWait; item reader : ProgramWait;
        attribute resource : Integer; attribute storageGeneration : Integer; attribute commandStart : Integer;
        attribute exactBorrowLive : Boolean; attribute acquired : Boolean; attribute kvAnchorAndProducerQualified : Boolean;
        attribute sources : Integer[0..*] ordered nonunique; attribute ordinals : Integer[0..*] ordered nonunique;
        attribute addresses : Integer[0..*] ordered nonunique;
        attribute :>> operandsQualified = kvAnchorAndProducerQualified and commandStart >= 0 and
            SameProgramWait(reader,dispatched) and ReadPackedPrefix(layout,original,reader,dispatched,resource,storageGeneration,
                exactBorrowLive,acquired,cellFrom.originId,anchor-commandStart,cellFrom.position-anchor,sources,ordinals,addresses);
    }
    calc def CanClaimPair {
        doc /* A serialized branch actor matches both completed private receipts to its current restore attempt and source manifest. A complete pair permits claiming the effect wait. The actor holds the component leases through landing. */
        in item waiting : ProgramWait; in item kvReply : ProgramWait; in item cellReply : ProgramWait;
        in executingActor : Integer; in ownerActor : Integer; in completeReceipts : Boolean;
        in item saved : HybridCut; in item material : RecoveryMaterial; in permitLive : Boolean; in cancelled : Boolean;
        return : Boolean;
        attribute ready : Boolean = PairRecoverable(saved,material.kvFrom,material.cellFrom,material.kvEnd,
            material.anchor,material.driverStart,material.driverEnd,material.operandsQualified);
        MayClaimActorWait(executingActor,ownerActor,completeReceipts and ready,
            SameProgramWait(waiting,kvReply) and SameProgramWait(waiting,cellReply),permitLive,cancelled)
    }
    calc def ClaimRecordedPair {
        in item waiting : ProgramWait; in item kvReply : ProgramWait; in item saved : HybridCut;
        in item material : PackedRecoveryMaterial; in caller : Integer; in owner : Integer;
        in completeReceipts : Boolean; in permitLive : Boolean; in cancelled : Boolean; return : Boolean;
        CanClaimPair(waiting,kvReply,material.reader,caller,owner,completeReceipts,saved,material,permitLive,cancelled)
    }
    calc def InstallPair {
        doc /* On target entry switch both components in one owner turn. Recheck the exact cut, attempt and external commit frontier. A failed winding consumes its claim. Revoke only this attempt's private receipts if another owner has already resumed. */
        in item claimedWait : ProgramWait; in item currentWait : ProgramWait;
        in item claimedCut : HybridCut; in item currentCut : HybridCut;
        in pairClaimed : Boolean; in wonOneShot : Boolean; in enteredTarget : Boolean;
        in retained : Boolean; in sameFrontier : Boolean;
        return : Boolean;
        CanAdoptAfterResume(pairClaimed,wonOneShot,enteredTarget,retained and sameFrontier and
            SameProgramWait(claimedWait,currentWait) and SameHybridCut(claimedCut,currentCut))
    }
    calc def GrantReplayWorkers {
        doc /* Protect the peer's entire peak worker demand through its next cut. OutsidePeak includes detached replay workers until their final return, excluding the protected peer. */
        in outsidePeak : Integer; in peerPeak : Integer; in newReplay : Integer; in privateStorage : Boolean;
        return : Boolean;
        outsidePeak >= 0 and peerPeak >= 0 and GrantStructuredWorkers(outsidePeak+peerPeak,newReplay,privateStorage)
    }
    calc def HybridBoundary {
        return : Boolean;
        item model : LoadedModelBinding {
            attribute :>> graphPlanId = 1; attribute :>> tokenizerDomainId = 2; attribute :>> weightsId = 3;
        }
        item wanted : HybridCut { item :>> model = HybridBoundary::model; attribute :>> originId = 9; attribute :>> position = 1; }
        item sibling : HybridCut { item :>> model = HybridBoundary::model; attribute :>> originId = 10; attribute :>> position = 1; }
        item pair : RecoveryMaterial {
            item :>> kvFrom = wanted; item :>> cellFrom = wanted; attribute :>> kvEnd = 2; attribute :>> anchor = 0;
            attribute :>> driverStart = 0; attribute :>> driverEnd = 2; attribute :>> operandsQualified = true;
        }
        item binary : HybridSpanEntry {
            attribute :>> spanLength = 2; attribute :>> clippedKvExact = true; attribute :>> driversExact = true;
            attribute :>> replayUpdateExact = true; attribute :>> driverPositions = 2; attribute :>> driverStride = 8;
        }
        item firstWait : ProgramWait {
            attribute :>> programId = 2; attribute :>> branchId = 4; attribute :>> incarnation = 1;
            attribute :>> generation = 1; attribute :>> cutId = 3; attribute :>> waitId = 6;
        }
        item fresh : ProgramWait {
            attribute :>> programId = 2; attribute :>> branchId = 4; attribute :>> incarnation = 1;
            attribute :>> generation = 1; attribute :>> cutId = 3; attribute :>> waitId = 7;
        }
        binary.recoverablePrefixes and FitsReplayStorage(binary.spanLength,binary.driverStride,16,true,true) and
            not FitsReplayStorage(binary.spanLength,binary.driverStride,15,true,true) and
            not FitsReplayStorage(binary.spanLength,binary.driverStride,16,false,true) and
            PairRecoverable(wanted,wanted,wanted,2,0,0,2,true) and
            PairRecoverable(wanted,wanted,wanted,1,1,0,0,true) and
            not PairRecoverable(wanted,wanted,wanted,2,0,1,2,true) and
            not PairRecoverable(wanted,wanted,sibling,2,0,0,2,true) and
            CanClaimPair(fresh,fresh,fresh,1,1,true,wanted,pair,true,false) and
            not CanClaimPair(fresh,firstWait,fresh,1,1,true,wanted,pair,true,false) and
            not CanClaimPair(fresh,fresh,fresh,1,1,false,wanted,pair,true,false) and
            not CanClaimPair(fresh,fresh,fresh,1,1,true,sibling,pair,true,false) and
            InstallPair(fresh,fresh,wanted,wanted,true,true,true,true,true) and
            not InstallPair(firstWait,fresh,wanted,wanted,true,true,true,true,true) and
            not InstallPair(fresh,fresh,wanted,wanted,true,true,false,true,true) and
            not InstallPair(fresh,fresh,wanted,wanted,true,true,true,true,false) and
            GrantReplayWorkers(3,3,1,true) and not GrantReplayWorkers(4,3,1,true)
    }
    calc def PackedDriverBoundary {
        return : Boolean;
        item ticket : MetalSubmissionKey { attribute :>> queueInstance = 2; attribute :>> slotId = 0; attribute :>> submitEpoch = 1; }
        item newer : MetalSubmissionKey { attribute :>> queueInstance = 2; attribute :>> slotId = 0; attribute :>> submitEpoch = 3; }
        item layout : TapeLayout {
            item :>> ticket = PackedDriverBoundary::ticket; attribute :>> allocationId = 7; attribute :>> generation = 1;
            attribute :>> baseBytes = 4; attribute :>> strideBytes = 12; attribute :>> capacityBytes = 28; attribute :>> addressLimit = 128;
            attribute :>> ownerIds = (5,4,4); attribute :>> kept = 4;
        }
        item useFacts : RecurrentUpdateUse {
            attribute :>> graphRev = 3; attribute :>> updateNode = 8; attribute :>> driverOperand = 9;
            attribute :>> codecId = 2; attribute :>> completeTuple = true;
        }
        item store : DriverStore {
            attribute :>> binaryId = 6; attribute :>> graphRev = 3; attribute :>> updateNode = 8;
            attribute :>> sourceOperand = 9; attribute :>> loweredUpdatePort = 1; attribute :>> storePort = 1;
            attribute :>> codecId = 2; attribute :>> payloadWords = 2;
        }
        item waiting : ProgramWait {
            attribute :>> programId = 2; attribute :>> branchId = 4; attribute :>> incarnation = 1;
            attribute :>> generation = 1; attribute :>> cutId = 3; attribute :>> waitId = 6;
        }
        item loaded : LoadedModelBinding {
            attribute :>> graphPlanId = 1; attribute :>> tokenizerDomainId = 2; attribute :>> weightsId = 3;
        }
        item requested : HybridCut { item :>> model = loaded; attribute :>> originId = 4; attribute :>> position = 1; }
        item fromTape : PackedRecoveryMaterial {
            item :>> kvFrom = requested; item :>> cellFrom = requested; attribute :>> anchor = 0; attribute :>> kvEnd = 2;
            attribute :>> driverStart = 0; attribute :>> driverEnd = 2; item :>> layout = PackedDriverBoundary::layout;
            item :>> original = ticket; item :>> dispatched = waiting; item :>> reader = waiting;
            attribute :>> resource = 7; attribute :>> storageGeneration = 1; attribute :>> commandStart = 0;
            attribute :>> exactBorrowLive = true; attribute :>> acquired = true; attribute :>> kvAnchorAndProducerQualified = true;
            attribute :>> sources = 1; attribute :>> ordinals = 0; attribute :>> addresses = 4;
        }
        LegalDriverStore(useFacts,store,3,6,true) and not LegalDriverStore(useFacts,store,4,6,true) and
            DriverRoute((5,4,4),4,4,true) == ArchiveRoute::recordDrivers and
            DriverRoute(5,4,4,true) == ArchiveRoute::noArchive and
            DriverRoute(5,5,4,true) == ArchiveRoute::refuse and DriverRoute(5,4,4,false) == ArchiveRoute::refuse and
            ClaimRecordedPair(waiting,waiting,requested,fromTape,1,1,true,true,false) and
            not ClaimRecordedPair(waiting,waiting,requested,fromTape,1,1,true,true,true) and
            FitsLayout(layout,2,2) and not FitsLayout(layout,4,2) and not FitsLayout(layout,2,1) and
            CountKept(layout.ownerIds,(4,5),3) == 3 and CountKept(layout.ownerIds,4,3) == 2 and
            ReadPackedPrefix(layout,ticket,waiting,waiting,7,1,true,true,4,0,2,(1,2),(0,1),(4,16)) and
            not ReadPackedPrefix(layout,ticket,waiting,waiting,7,1,true,true,4,0,2,(1,2),(1,2),(16,28)) and
            not ReadPackedPrefix(layout,ticket,waiting,waiting,7,1,true,true,4,0,2,(2,1),(1,0),(16,4)) and
            not ReadPackedPrefix(layout,ticket,waiting,waiting,7,1,true,true,4,0,2,1,0,4) and
            not MayReadPackedDriver(layout,newer,waiting,waiting,7,1,true,true,4,1,0,0,4) and
            not MayReadPackedDriver(layout,ticket,waiting,waiting,7,2,true,true,4,1,0,0,4) and
            not MayReadPackedDriver(layout,ticket,waiting,waiting,7,1,false,true,4,1,0,0,4)
    }
}
