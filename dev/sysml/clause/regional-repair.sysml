// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package RegionalRepairClause {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import RegionalRepairEvidence::*;
    private import RegionalRepairIssue::*;
    requirement def AdmitRegionalPurchase :> KontinuumInvariant {
        doc /* InferenceProfiles resolves a proposed regional repair from the model.
               POO fixes its governed structural identity. ASCENT considers all
               admissible choice outcomes and credits independently acquired repairs.
               The Gerbil pool owner samples the current ledger. An atomic publication
               charges the original ticket and reserves one slot. A losing proposal
               retries on the new root. A receipt retires the original slot once.
               Downstream evidence uses the existing per-reader dispatch gate. */
    }
    dependency proposes from kontinuumEngine::profilesPlane::inferenceProfiles to AdmitRegionalPurchase;
    dependency topology from kontinuumEngine::compilerPlane::c4GraphKv to AdmitRegionalPurchase;
    dependency certificate from kontinuumEngine::compilerPlane::ascentScheduler to AdmitRegionalPurchase;
    dependency issues from kontinuumEngine::runtimePlane::fiberScheduler to AdmitRegionalPurchase;
    calc def Acceptance {
        return : Boolean;
        Crossing(true,true) and not Crossing(true,false) and
        CanCertify(true,true,true,true,4,4) and not CanCertify(true,true,true,true,4,5) and
        not CanCertify(false,true,true,true,4,4) and not CanCertify(true,false,true,true,4,4) and
        not CanCertify(true,true,true,false,4,4) and not CanCertify(true,true,true,true,0,4) and
        ExtraWorkBound(5,4) == 1 and ExtraWorkBound(3,4) == 0 and
        PairCapacity(2,4) and not PairCapacity(2,2) and PairCapacity(1,2) and
        MayCarryFloor(true,true,true) and not MayCarryFloor(true,true,false) and
        not MayCarryFloor(false,true,true) and MayReserve(true,true,false,4,4,1) and
        not MayReserve(true,true,false,4,3,1) and not MayReserve(true,true,false,4,4,0) and
        not MayReserve(true,true,true,4,8,1) and not MayReserve(true,false,false,4,8,1) and
        MayPublish(1,1,5,5) and not MayPublish(1,1,5,6) and not MayPublish(1,2,5,5) and
        not ProfileRepairHome::CanDispatchResult(true,true,true,3,3,2,1,true,true)
    }
}
