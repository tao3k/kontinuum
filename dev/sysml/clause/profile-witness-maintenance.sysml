// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileWitnessMaintenanceClause {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import ProfileWitnessMaintenance::*;
    requirement def RetainProfileProof :> KontinuumInvariant {
        doc /* POO publishes an immutable head and a complete authoritative change
           interval. ASCENT checks the blocker and optional cost certificate.
           The Gerbil owner catches its index up to the head before sharing the
           conclusion. It replaces the witness, registration generation and
           guard and vertex-side postings together. Any lost coverage suspends reuse until
           current repair or full evaluation. The trial owner controls issue. */
    }
    dependency profile from kontinuumEngine::profilesPlane::inferenceProfiles to RetainProfileProof;
    dependency graph from kontinuumEngine::compilerPlane::c4GraphKv to RetainProfileProof;
    dependency checks from kontinuumEngine::compilerPlane::ascentScheduler to RetainProfileProof;
    dependency owns from kontinuumEngine::runtimePlane::fiberScheduler to RetainProfileProof;
    calc def MayShare {
        in sourceHead : Integer; in indexHead : Integer; in currentRegistration : Integer;
        in requestedRegistration : Integer; in scopeAndGrant : Boolean; in clean : Boolean;
        return : Boolean;
        sourceHead == indexHead and currentRegistration == requestedRegistration and scopeAndGrant and clean
    }
    calc def MayInstall {
        in evaluatedAt : Integer; in indexHead : Integer; in sourceHead : Integer;
        in expected : Integer; in current : Integer; in validated : Boolean; return : Boolean;
        validated and evaluatedAt == sourceHead and indexHead == sourceHead and expected == current
    }
    calc def Acceptance {
        return : Boolean;
        SelectRegistration(true,false,false) and not SelectRegistration(true,true,false) and
        not SelectRegistration(true,false,true) and CoversNewEdge(true,true,false) and CoversNewEdge(false,true,false) and
        CoversNewEdge(true,false,true) and not CoversNewEdge(true,false,false) and
        CanCarry(true,true,true,true) and not CanCarry(true,true,false,true) and
        not CanCarry(false,true,true,true) and not CanCarry(true,true,true,false) and
        ProvesMinimum(true,true,true,2,2) and not ProvesMinimum(true,true,false,4,4) and
        not ProvesMinimum(true,false,true,2,2) and not ProvesMinimum(true,true,true,4,2) and
        MayShare(2,2,3,3,true,true) and not MayShare(2,1,3,3,true,true) and
        not MayShare(2,2,3,3,false,true) and not MayShare(2,2,3,3,true,false) and
        MayInstall(2,2,2,3,3,true) and not MayInstall(1,2,2,3,3,true) and
        not MayInstall(2,2,2,3,4,true) and not RotationPays(0,0,66) and RotationPays(0,0,67) and
        not RotationPays(10,0,76) and not RotationPays(0,3,69) and RotationPays(0,3,70) and not InferenceProfileFeedback::OwnsTrial(42,43,8,8,11,11)
    }
}
