// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HostKvCustody {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import BranchIdentity::*;

    item def HostKvLease;
    item def CpuKvBorrow :> BranchInstanceKey {
        doc /* Issued before CPU access. The borrowId is unique within the incarnation and follows the dynamic extent through unwind or migration. */
        attribute borrowId : Integer;
    }
    item def BranchCpuCustody :> BranchInstanceKey {
        doc /* Recurrent-state owns this record and its host handles. Outstanding IDs are distinct. Keep the revoked record addressable through detach. */
        attribute outstandingIds : Integer[0..*];
        attribute admissionClosed : Boolean;
        attribute hostAttached : Boolean;
    }
    item def CpuQuiescence :> BranchInstanceKey {
        doc /* Receipt from the issuing runtime's closed, empty custody record. Delivery can be delayed or repeated independently of the last return. */
    }

    action def AdmitCpuBorrow {
        doc /* Under the branch authority, issue a fresh ID into the matching open record before handing out a KV view. A closed record declines admission. */
        in item custody : BranchCpuCustody;
        out item borrow : CpuKvBorrow[0..1];
        out item afterAdmission : BranchCpuCustody;
        assert constraint {
            borrow->size() == 0 or (not custody.admissionClosed and
                SameBranchInstance(borrow.branchId, borrow.incarnation, custody.branchId, custody.incarnation))
        }
    }
    action def ReturnCpuBorrow {
        doc /* A Gerbil thread or actor returns its captured borrow after final use, including unwind. Recurrent-state removes only that ID from that incarnation's outstanding set. Duplicate or unknown returns have no effect. */
        in item borrow : CpuKvBorrow;
        in item custody : BranchCpuCustody;
        out item afterReturn : BranchCpuCustody;
    }

    calc def MayIssueCpuQuiescence {
        in revokedId : Integer;
        in revokedIncarnation : Integer;
        in custodyId : Integer;
        in custodyIncarnation : Integer;
        in admissionClosed : Boolean;
        in outstandingCount : Integer;
        return : Boolean;
        SameBranchInstance(revokedId, revokedIncarnation, custodyId, custodyIncarnation)
            and admissionClosed and outstandingCount == 0
    }
    calc def MayDrainHostKv {
        in branchRevoked : Boolean;
        in cpuBorrowersQuiescent : Boolean;
        in firstDetach : Boolean;
        return : Boolean;
        branchRevoked and cpuBorrowersQuiescent and firstDetach
    }
    calc def AcceptSafePointAck {
        in ackId : Integer;
        in ackIncarnation : Integer;
        in ownerId : Integer;
        in ownerIncarnation : Integer;
        in revoked : Boolean;
        in finalCpuUseAcknowledged : Boolean;
        in firstDetach : Boolean;
        return : Boolean;
        SameBranchInstance(ackId, ackIncarnation, ownerId, ownerIncarnation)
            and MayDrainHostKv(revoked, finalCpuUseAcknowledged, firstDetach)
    }

    action def AcknowledgeCpuQuiescence {
        doc /* Recurrent-state evaluates the same keyed record at close and at return. Once admission is closed and the set is empty, its key may be sent through the existing Gerbil mailbox. */
        in item revoked : Revocation;
        in item custody : BranchCpuCustody;
        out item acknowledgment : CpuQuiescence[0..1];
        assert constraint {
            (acknowledgment->size() == 1) == MayIssueCpuQuiescence(
                revoked.branchId, revoked.incarnation, custody.branchId, custody.incarnation,
                custody.admissionClosed, custody.outstandingIds->size())
        }
        assert constraint {
            acknowledgment->size() == 0 or
                SameBranchInstance(acknowledgment.branchId, acknowledgment.incarnation, custody.branchId, custody.incarnation)
        }
    }
    action def ReturnRevokedCpuBorrow {
        doc /* The late-return path feeds the same receipt producer as close. The caller can deliver its optional receipt to DrainHostKv after branch number reuse. */
        in item borrow : CpuKvBorrow;
        in item custodyAtReturn : BranchCpuCustody;
        in item revoked : Revocation;
        out item acknowledgment : CpuQuiescence[0..1];
        action recordReturn : ReturnCpuBorrow;
        action acknowledge : AcknowledgeCpuQuiescence;
        bind borrow = recordReturn.borrow;
        bind custodyAtReturn = recordReturn.custody;
        assert constraint {
            SameBranchInstance(borrow.branchId, borrow.incarnation, custodyAtReturn.branchId, custodyAtReturn.incarnation)
        }
        bind revoked = acknowledge.revoked;
        flow from recordReturn.afterReturn to acknowledge.custody;
        bind acknowledgment = acknowledge.acknowledgment;
    }
    action def ResolveCpuReceipt {
        doc /* Resolve the receipt in its issuing runtime to the original record. A lookup miss ends delivery. A hit refers to live custody at detach. */
        in item acknowledgment : CpuQuiescence;
        out item record : BranchCpuCustody[0..1];
        assert constraint {
            record->size() == 0 or
                SameBranchInstance(acknowledgment.branchId, acknowledgment.incarnation, record.branchId, record.incarnation)
        }
    }
    action def DrainHostKv {
        doc /* Route by the receipt within its issuing runtime. A lookup miss is discarded. On a hit, check the record and change attached to detached in one owner operation. The winner releases this record's host retains. */
        in item acknowledgment : CpuQuiescence;
        in item custodyAtDelivery : BranchCpuCustody;
        out detachClaimed : Boolean;
        assert constraint {
            detachClaimed == AcceptSafePointAck(
                acknowledgment.branchId, acknowledgment.incarnation, custodyAtDelivery.branchId, custodyAtDelivery.incarnation,
                custodyAtDelivery.admissionClosed, custodyAtDelivery.outstandingIds->size() == 0, custodyAtDelivery.hostAttached)
        }
    }

    item cpuCustody : BranchCpuCustody[0..*];
    dependency hostDrainUsesGuard from DrainHostKv to MayDrainHostKv;
    dependency drainMatchesOriginalBorrower from DrainHostKv to AcceptSafePointAck;
    dependency checkClosedEmptyRecord from AcknowledgeCpuQuiescence to MayIssueCpuQuiescence;
}
