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
}
