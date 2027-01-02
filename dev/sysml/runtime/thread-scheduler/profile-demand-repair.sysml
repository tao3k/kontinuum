// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileRepairHome {
    private import ScalarValues::*;
    item def RepairWait {
        attribute familyEpoch : Integer; attribute sharingDomain : Integer; attribute planId : Integer;
        attribute reader : Integer; attribute registration : Integer; attribute grantRevision : Integer;
        doc /* The flight owner keeps the original ticket through retirement.
               A cancel removes one wait. The home keeps the one-shot obligation
               through claim, FIFO link and dispatch. */
    }
    calc def CanDispatchResult {
        in sameWait : Boolean; in linked : Boolean; in validatedOriginalTicket : Boolean;
        in sourceHead : Integer; in indexHead : Integer; in familyEpoch : Integer; in ticketEpoch : Integer;
        in sameGrantRevision : Boolean; in permitted : Boolean; return : Boolean;
        sameWait and linked and validatedOriginalTicket and sourceHead == indexHead and
        familyEpoch == ticketEpoch and sameGrantRevision and permitted
    }
}
