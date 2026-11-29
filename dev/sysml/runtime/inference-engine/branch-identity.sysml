// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package BranchIdentity {
    private import ScalarValues::*;

    item def BranchInstanceKey {
        doc /* Value scoped to the issuing Gerbil runtime. Mint a fresh incarnation on each allocation of branchId. Keep the revoked record through final CPU detach. Do not recycle a full key while an old message can arrive. */
        attribute branchId : Integer;
        attribute incarnation : Integer;
    }
    calc def SameBranchInstance {
        in ackId : Integer;
        in ackIncarnation : Integer;
        in ownerId : Integer;
        in ownerIncarnation : Integer;
        return : Boolean;
        ackId == ownerId and ackIncarnation == ownerIncarnation
    }
    item def Revocation :> BranchInstanceKey;
}
