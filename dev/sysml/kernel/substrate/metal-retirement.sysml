// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MetalRetirement {
    private import ScalarValues::*;
    private import BranchIdentity::*;
    private import GraphIrSnapshots::*;
    private import Kontinuum::KontinuumInvariant;

    item def MetalSubmissionKey {
        doc /* Immutable value captured at submit. Rebind a physical slot only after its previous command completes and retires. A queue instance gets a fresh namespace on recreation. An epoch cannot repeat in that namespace while a ticket can arrive. */
        attribute queueInstance : Integer;
        attribute slotId : Integer;
        attribute submitEpoch : Integer;
    }
    item def DeviceKvLease;
    enum def CommandObservation { enum running; enum succeeded; enum failed; }
    enum def HeadEvidence { enum pending; enum hasResult; enum hasFailure; }
    calc def ObserveOriginalHead {
        doc /* The retirement owner holds the original command and destination leases across a bounded nonblocking observation. For success it acquires the result under the qualified storage mode. Terminal error needs no result bytes. Only the regular FIFO retire turn releases the original borrows. */
        in item head : MetalSubmissionKey; in item sampled : MetalSubmissionKey;
        in destination : Integer; in sampledDestination : Integer; in live : Boolean;
        in status : CommandObservation; in hostReadable : Boolean;
        return : HeadEvidence;
        if not live or destination < 0 or sampledDestination != destination or not
            SameMetalSubmission(head.queueInstance,head.slotId,head.submitEpoch,sampled.queueInstance,sampled.slotId,sampled.submitEpoch) ?
            HeadEvidence::pending else if status == CommandObservation::failed ? HeadEvidence::hasFailure else
            if status == CommandObservation::succeeded and hostReadable ? HeadEvidence::hasResult else HeadEvidence::pending
    }
    calc def AcquireFirstReadResult {
        doc /* The queue owner samples the original command and destination.
           A failed row publishes a typed error. Only a successful row needs
           an acquired word from the original effect and backing generation. */
        in creditReserved : Boolean; in exactEntry : Boolean; in item bound : ReceiptRow; in item observed : ReceiptRow;
        in status : CommandObservation; in sameReadAndGeneration : Boolean;
        in destinationGen : Integer; in observedGen : Integer; in readable : Boolean;
        return : HeadEvidence;
        if not exactEntry or not SealReceipt(creditReserved,bound,observed,status) ? HeadEvidence::pending else
          ObserveOriginalHead(bound.command,observed.command,destinationGen,
            if status==CommandObservation::failed ? destinationGen else observedGen,
            true,status,readable and sameReadAndGeneration)
    }
    calc def CanReleaseReadResult {
        doc /* The result cell has its own lifetime across physical slot reuse.
           The native drain and the stable home adoption refer to this exact cell. */
        in evidence : HeadEvidence; in exactDrained : Boolean; in exactAdopted : Boolean;
        return : Boolean;
        evidence!=HeadEvidence::pending and exactDrained and exactAdopted
    }
    item def QueuePredecessor {
        doc /* One irrevocable physical position in the queue owner's reserved chain. Several context-local ticket namespaces may share that queue. The bracket surrounds the actual commit. Elapsed bounds start at max(commit, physical predecessor finish) and cover dispatch, stalls and all admitted outcomes. */
        attribute physicalQueue : Integer; attribute position : Integer;
        item original : MetalSubmissionKey;
        attribute commitLo : Integer; attribute commitHi : Integer;
        attribute elapsedLo : Integer; attribute elapsedHi : Integer;
    }
    calc def PriceablePredecessor {
        in item recorded : QueuePredecessor; in item expected : QueuePredecessor;
        in observedAt : Integer; in serializedAndCostedThroughFallback : Boolean;
        return : Boolean;
        serializedAndCostedThroughFallback and recorded.physicalQueue == expected.physicalQueue and
            recorded.position == expected.position and
            SameMetalSubmission(recorded.original.queueInstance,recorded.original.slotId,recorded.original.submitEpoch,
                expected.original.queueInstance,expected.original.slotId,expected.original.submitEpoch) and
            recorded.commitLo >= 0 and recorded.commitLo <= recorded.commitHi and recorded.commitHi <= observedAt and
            recorded.elapsedLo >= 0 and recorded.elapsedLo <= recorded.elapsedHi
    }
    calc def AdvanceDeviceEndpoint {
        in previousFinish : Integer; in commitTime : Integer; in elapsed : Integer; return : Integer;
        (if previousFinish >= commitTime ? previousFinish else commitTime) + elapsed
    }
    calc def QualifiedChildBorrow {
        doc /* Operand cells have resolved physical allocation and byte-range aliases. Include host writes immediately upon slot reuse. A retained allocation can still be overwritten. A protected cell is version-stable through the last eligible device read. */
        in reads : Integer[0..*]; in mayOverwriteBeforeRead : Integer[0..*]; in protectedCells : Integer[0..*];
        return : Boolean;
        reads->ControlFunctions::forAll { in cell : Integer;
            not SequenceFunctions::includes(mayOverwriteBeforeRead,cell) or SequenceFunctions::includes(protectedCells,cell) }
    }
    calc def SplitDecodeFences {
        doc /* Both submissions accepted in order. The child owns its state pin and bounded initialized mailbox, authenticates the parent and its row, and writes private results even on an eventual parent fault. Early failure must still lead to child retirement. */
        in item root : MetalSubmissionKey; in item child : MetalSubmissionKey;
        in privateBoundedChild : Boolean; in orderedVisibility : Boolean; in borrowsSafe : Boolean;
        return : Boolean;
        root.queueInstance == child.queueInstance and root.slotId >= 0 and child.slotId >= 0 and
            root.slotId != child.slotId and child.submitEpoch == root.submitEpoch+1 and
            orderedVisibility and borrowsSafe and privateBoundedChild
    }
    item def DecodeStateLease {
        doc /* Frozen row destination for all model-state effects of one consumed input. The generation identifies a retained child image or an equivalent recoverable version. The substrate qualifies its contents under the admitted plan's state relation. */
        item ticket : MetalSubmissionKey;
        attribute ordinal : Integer;
        attribute generation : Integer;
        attribute inputPosition : Integer;
        attribute inputId : Integer;
    }
    calc def SameDecodeStateLease {
        in item expected : DecodeStateLease; in item actual : DecodeStateLease;
        return : Boolean;
        SameMetalSubmission(expected.ticket.queueInstance,expected.ticket.slotId,expected.ticket.submitEpoch,
            actual.ticket.queueInstance,actual.ticket.slotId,actual.ticket.submitEpoch) and
            expected.ordinal >= 0 and actual.ordinal == expected.ordinal and actual.generation == expected.generation and
            expected.inputPosition >= 0 and actual.inputPosition == expected.inputPosition and
            expected.inputId >= 0 and actual.inputId == expected.inputId
    }
    enum def MixedValueKind { enum selectedToken; enum finalHidden; }
    item def MixedResultLease {
        doc /* The command retains its own destination generation and the typed capacities through fenced transfer. Hidden bytes include the complete vector in the plan's representation. */
        item ticket : MetalSubmissionKey;
        attribute destinationGeneration : Integer;
        attribute tokenCells : Integer;
        attribute hiddenBytes : Integer;
    }
    calc def FitsMixedPayload {
        in item lease : MixedResultLease; in needsFinal : Boolean; in finalBytes : Integer;
        in returned : MixedValueKind[0..*] ordered nonunique;
        return : Boolean;
        if lease.tokenCells < 1 or returned->SequenceFunctions::size() != (if needsFinal ? 2 else 1) ? false
        else returned#(1) == MixedValueKind::selectedToken and (if needsFinal ?
            finalBytes > 0 and lease.hiddenBytes >= finalBytes and returned#(2) == MixedValueKind::finalHidden else true)
    }
    item def VerificationTicket :> BranchInstanceKey {
        attribute ticketId : Integer;
        attribute cutId : Integer;
        attribute branchGeneration : Integer;
        item submittedAt : GraphSnapshot;
        item submissionKey : MetalSubmissionKey;
    }
    item def MetalSubmissionRecord {
        doc /* One retirement owner per physical batch. Immutable row bindings associate ticketId, original branch instance, cut and generation with the original output buffer. */
        item key : MetalSubmissionKey;
        item rows : VerificationTicket[1..*];
        item devicePins : DeviceKvLease[0..*];
        doc /* Keep the backing allocations live until this original ticket retires. A qualified device overwrite changes the logical contents while both allocation retains may still be outstanding. */
        item scratch : HiddenScratch::Reservation[0..*];
    }
    calc def SameMetalSubmission {
        in noticeQueue : Integer;
        in noticeSlot : Integer;
        in noticeEpoch : Integer;
        in recordQueue : Integer;
        in recordSlot : Integer;
        in recordEpoch : Integer;
        return : Boolean;
        noticeQueue == recordQueue and noticeSlot == recordSlot and noticeEpoch == recordEpoch
    }

    item def ForwardContext {
        doc /* One resident model and KV arena per context in submit_locked. instanceId namespaces slots and epochs. Distinct contexts can target the same physical MTLCommandQueue. */
        item model : InferenceRegion::LoadedModelBinding;
        attribute instanceId : Integer;
        attribute arenaId : Integer;
    }
    calc def SameForwardContext {
        in item context : ForwardContext; in item row : ForwardContext;
        return : Boolean;
        context.instanceId > 0 and context.instanceId == row.instanceId and context.arenaId == row.arenaId and
            InferenceRegion::SameLoadedModel(context.model,row.model)
    }
    item def HostTokenLease {
        doc /* Capture the physical out_tokens allocation, reuse generation and word capacity at issue. The owner retains an exclusive borrow until local copy or null-destination drain completes. */
        item ticket : MetalSubmissionKey;
        attribute allocationId : Integer; attribute generation : Integer; attribute capacityWords : Integer;
    }
    calc def CanCopyRetiredWords {
        doc /* Caller-side guard before invoking the native consuming await with a non-null batch. Compare the frozen lease against the currently borrowed destination before any host write. */
        in item issued : HostTokenLease; in item live : HostTokenLease; in item reported : MetalSubmissionKey;
        in originalRows : Integer; in liveExclusive : Boolean;
        return : Boolean;
        liveExclusive and originalRows > 0 and originalRows <= issued.capacityWords and originalRows <= live.capacityWords and
            issued.allocationId == live.allocationId and issued.generation == live.generation and
            SameMetalSubmission(issued.ticket.queueInstance,issued.ticket.slotId,issued.ticket.submitEpoch,
                                reported.queueInstance,reported.slotId,reported.submitEpoch) and
            SameMetalSubmission(issued.ticket.queueInstance,issued.ticket.slotId,issued.ticket.submitEpoch,
                                live.ticket.queueInstance,live.ticket.slotId,live.ticket.submitEpoch)
    }
    item def CompletionNotice {
        item capturedKey : MetalSubmissionKey;
        attribute succeeded : Boolean;
    }
    action def SignalGpuCompletion {
        doc /* Send the captured key and completion status through submission-owned storage. Compare keys before any access to reusable completion flags, semaphores, output or pin lists. */
        in item submittedKey : MetalSubmissionKey;
        out item notice : CompletionNotice;
    }
    action def RetireGpuFence {
        doc /* Under queue ownership, match all key fields and consume the outstanding submission once. Preserve an authorized successful row's original result binding before dropping pins. This action projects one clause from that batch. Failure and cancellation still retire its pins. */
        in item notice : CompletionNotice;
        in item outstanding : MetalSubmissionRecord;
        out item completedTicket : VerificationTicket[0..1];
    }

    calc def MayReleaseDeviceKv {
        in deviceCompleted : Boolean;
        in matchesSubmission : Boolean;
        in firstRetirement : Boolean;
        return : Boolean;
        deviceCompleted and matchesSubmission and firstRetirement
    }
    calc def AcceptMetalRetirement {
        in noticeQueue : Integer;
        in noticeSlot : Integer;
        in noticeEpoch : Integer;
        in recordQueue : Integer;
        in recordSlot : Integer;
        in recordEpoch : Integer;
        in deviceCompleted : Boolean;
        in firstRetirement : Boolean;
        return : Boolean;
        MayReleaseDeviceKv(deviceCompleted,
            SameMetalSubmission(noticeQueue, noticeSlot, noticeEpoch, recordQueue, recordSlot, recordEpoch),
            firstRetirement)
    }
    requirement <'REQ-CONT-RETIRE'> fencedTicketRetirement : 'KontinuumInvariant' {
        doc /* Each submitted ticket holds its device lease until fence retirement, including when a newer generation or cancellation revokes the right to resume. */
    }

    item pendingVerification : VerificationTicket[0..*];
    dependency retireMatchesOriginalCommand from RetireGpuFence to AcceptMetalRetirement;
    dependency deviceRetirementUsesGuard from RetireGpuFence to MayReleaseDeviceKv;

    calc def MayShareDirectoryPin {
        doc /* One command fence can own one hold on the same qualified
           read-only backing. Rows keep separate outputs, masks and tails. */
        in item a : MetalSubmissionKey; in item b : MetalSubmissionKey;
        in sameVersionedBacking : Boolean; in immutableRead : Boolean; return : Boolean;
        sameVersionedBacking and immutableRead and SameMetalSubmission(
            a.queueInstance,a.slotId,a.submitEpoch,b.queueInstance,b.slotId,b.submitEpoch)
    }
    item def SegmentedPageBinding {
        doc /* Sealed at submit. The resident directory and all row-version records and
           reachable mappings stay addressable at these device offsets until the original fence. */
        item original : MetalSubmissionKey;
        attribute directoryOffset : Integer;
        attribute prefixBlocks : Integer;
        attribute packedRowHandles : Integer[1..*] ordered; /* Logical order oracle. */
        attribute templateOffset : Integer[0..1];
        attribute changedOrdinal : Integer[0..1]; attribute replacementRow : Integer[0..1];
    }
    calc def MayBindSegmentedTable {
        doc /* Residency includes initialization ordered before device reads. Every selected
           scatter, attention and flash variant must use the same checked address function. */
        in sameQualifiedDirectory : Boolean; in residentVisible : Boolean; in sealedOrdinalBindings : Boolean;
        in reachableStorageHeld : Boolean; in compatibleKernels : Boolean; return : Boolean;
        sameQualifiedDirectory and residentVisible and sealedOrdinalBindings and reachableStorageHeld and compatibleKernels
    }
    calc def MayPatchPackedOrder {
        in originalOrderGeneration : Integer; in requestedOrderGeneration : Integer;
        in uniqueIncarnations : Boolean; in completeEditCoverage : Boolean;
        in changedOrdinals : Integer; return : Boolean;
        originalOrderGeneration >= 0 and originalOrderGeneration == requestedOrderGeneration and
          uniqueIncarnations and completeEditCoverage and changedOrdinals >= 0 and changedOrdinals <= 1
    }
    calc def FrozenOrdinalHandle {
        doc /* The packed variant binds an immutable order template and a certified edit to at most
           one ordinal. A new packing or incomplete edit coverage uses the explicit ordinal vector. */
        in indexInCommand : Integer; in rowCount : Integer; in oldHandle : Integer;
        in changedOrdinal : Integer; in newHandle : Integer; in certifiedOrder : Boolean;
        return : Integer;
        if not certifiedOrder or indexInCommand < 0 or indexInCommand >= rowCount or changedOrdinal < -1 or
          changedOrdinal >= rowCount ? -1 else if indexInCommand == changedOrdinal ? newHandle else oldHandle
    }
    item def PackedRowReplacement {
        attribute ordinal : Integer; attribute immutableRowHandle : Integer;
    }
    item def TwoEditCommandBinding {
        doc /* Capability distinct from the one-exception ABI. Retain the template and selected
           versions for the original ticket. The packed owner supplies a sealed root revision. */
        item templateBinding : SegmentedPageBinding;
        item replacements : PackedRowReplacement[0..2] ordered;
    }
    calc def TwoEditHandle {
        in ordinal : Integer; in size : Integer; in baseHandle : Integer;
        in i : Integer; in atI : Integer; in j : Integer; in atJ : Integer; return : Integer;
        if ordinal < 0 or ordinal >= size or i < 0 or i >= size or j < 0 or j >= size or i == j ? -1
        else if ordinal == i ? atI else if ordinal == j ? atJ else baseHandle
    }
    calc def MayRetireSegmentedBinding {
        in item original : MetalSubmissionKey; in item notice : MetalSubmissionKey;
        in terminal : Boolean; in firstRetirement : Boolean; in fifoHead : Boolean; return : Boolean;
        fifoHead and AcceptMetalRetirement(notice.queueInstance,notice.slotId,notice.submitEpoch,
          original.queueInstance,original.slotId,original.submitEpoch,terminal,firstRetirement)
    }
    item def ReceiptRow {
        item command : MetalSubmissionKey;
        attribute ordinal : Integer; attribute maskVersion : Integer; attribute attempt : Integer;
    }
    calc def SameReceiptRow {
        in item a : ReceiptRow; in item b : ReceiptRow; return : Boolean;
        SameMetalSubmission(a.command.queueInstance,a.command.slotId,a.command.submitEpoch,
            b.command.queueInstance,b.command.slotId,b.command.submitEpoch) and
            a.ordinal == b.ordinal and a.maskVersion == b.maskVersion and a.attempt == b.attempt
    }
    calc def ReserveReceipt {
        doc /* Queue owner reserves a cell indexed by the original pool ticket before publishing its command.
           An outstanding cell consumes credit through collection. */
        in liveOriginal : Boolean; in vacant : Boolean; in credit : Boolean; return : Boolean;
        liveOriginal and vacant and credit
    }
    calc def SealReceipt {
        doc /* Only the queue owner samples the retained original command. Publish the terminal value
           before notifying the recipient. A successful callback alone does not finish the FIFO drain. */
        in outstandingCell : Boolean; in item bound : ReceiptRow; in item observed : ReceiptRow;
        in status : CommandObservation; return : Boolean;
        outstandingCell and SameReceiptRow(bound,observed) and status != CommandObservation::running
    }
    calc def CanReadForSettlement {
        in sealed : Boolean; in drainedAtFifoHead : Boolean; return : Boolean;
        sealed and drainedAtFifoHead
    }
    calc def FirstReadyOrdinal {
        doc /* One producer's first-drain sequence. With two native queues this is
           local to the queue instance. Pool order is assigned by the merge owner.
           A retained duplicate keeps its ordinal. Zero denotes no ready record. */
        in retained : Boolean; in drained : Boolean; in existing : Integer;
        in lastAssigned : Integer; return : Integer;
        if not retained or not drained ? 0 else if existing > 0 ? existing else lastAssigned+1
    }
    calc def CanExportNextDrained {
        in retainedCredit : Boolean; in drained : Boolean; in item bound : ReceiptRow;
        in item observed : ReceiptRow; in selectedQueue : Integer;
        in cursor : Integer; in sourcePosition : Integer; return : Boolean;
        retainedCredit and drained and SameReceiptRow(bound,observed) and
            bound.command.queueInstance == selectedQueue and cursor >= 0 and sourcePosition == cursor+1
    }
}
