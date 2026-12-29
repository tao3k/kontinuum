// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Plane-Scoped SysML v2 Structural, Speculative-Tree Wave & Conformal Risk-Ledger Contract:
//   31.10.48 — Multi-Branch Speculative Tree Persistent `256B` Wavefront Lowering
//   (`Kernel.bitplane-dma +spec-tree-wave-lowering`, `REQ-EDVM-53`) and Multi-Tenant
//   Conformal Risk-Ledger Speculative Forest Governor
//   (`Router.spec-forest-risk-governor` x `Server.HttpPlane`, `REQ-EDVM-54`).
//
// Modularized as a dedicated `< 240 LOC` structural package so
// `beyond-transformer-edvm-constitution.sysml` remains frozen at `786 LOC` (`< 800 LOC`).

package KontinuumEdvmSpecTreeWaveAndRiskGovernor {
    private import ScalarValues::*;

    requirement <'REQ-EDVM-53'> KernelSpecTreeWaveLoweringReq {
        doc /* `Kernel.bitplane-dma` (`+spec-tree-wave-lowering`) SHALL obey strict downward
             * Nine-Plane ownership (`KERNEL_IMPORTS_HIGHER == 0`), pack multi-branch
             * speculative trees into a single GF(2) `rotl60`-sealed `256-byte` (`32 x u64`)
             * persistent wavefront frame across `Metal 3 / CUDA / Ascend`, enforce strict
             * parent-before-child COW KV topological order (`topoOrderViolations == 0`),
             * transitively prune directly and ancestrally `DRed`-refuted or stale-epoch
             * branches BEFORE hardware wave emission (`refutedBranchWavesEmitted == 0`),
             * enforce zero inter-stage HBM spill (`interstageHbmSpillBytes == 0`), enforce
             * hardware SRAM headroom, preserve `0-ULP` FP64-LSE deterministic parity, and
             * strictly dominate unshared per-branch DRAM reads (`sharedWaveDramBytes <
             * unsharedBranchDramBytes`). */
    }

    requirement <'REQ-EDVM-54'> RouterSpecForestConformalRiskGovernorReq {
        doc /* `Router.spec-forest-risk-governor` and `Server.HttpPlane` SHALL compose
             * `Kernel.bitplane-dma (+spec-tree-wave-lowering)` and
             * `Router.wavefront-fabric-orchestrator` strictly downward via `prefix-in`,
             * enforce exact sequential conformal risk-ledger conservation
             * (`admittedRiskMnats + remainingRiskMnats == tauCertMnats` with
             * `admittedRiskMnats <= tauCertMnats`), demote any live branch exceeding
             * remaining risk budget to exact `0`-risk deterministic fallback without
             * overdrafting, charge `0` risk to directly or transitively `DRed`-refuted
             * branches, enforce multi-tenant cryptographic domain isolation
             * (`crossTenantBranchLeaks == 0`), preserve `Zone-0` pin immunity and
             * `TB5 <= 10` UC QP conservation, and discharge policy updates via `1/5`
             * `LeanPoo` `closePending`. */
    }

    part def EdvmSpecTreeWaveAndRiskGovernorContract {
        attribute upwardPlaneDependencyCycles : Integer;
        attribute descriptorBytes : Integer;
        attribute emittedBranches : Integer;
        attribute topoOrderViolations : Integer;
        attribute refutedBranchWavesEmitted : Integer;
        attribute interstageHbmSpillBytes : Integer;
        attribute requiredSramBytes : Integer;
        attribute minSramHeadroomBytes : Integer;
        attribute hardwareSramCapBytes : Integer;
        attribute zeroUlpLseCertified : Boolean;
        attribute sharedWaveDramBytes : Integer;
        attribute unsharedBranchDramBytes : Integer;
        attribute tauCertMnats : Integer;
        attribute admittedRiskMnats : Integer;
        attribute remainingRiskMnats : Integer;
        attribute crossTenantBranchLeaks : Integer;
        attribute zone0LocalPinPreserved : Boolean;
        attribute tb5ActiveUcQps : Integer;
        attribute tb5MaxUcQps : Integer;
        attribute honestFalseSlashes : Integer;
        attribute selectiveRecertPendingCount : Integer;
        attribute selectiveRecertTotalCount : Integer;
    }

    calc def SpecTreeWaveAndRiskGovernorAdmitted {
        in upwardCycles : Integer;
        in descBytes : Integer;
        in emittedBr : Integer;
        in topoViol : Integer;
        in refutedEmitted : Integer;
        in spillBytes : Integer;
        in reqSram : Integer;
        in minHeadroom : Integer;
        in capSram : Integer;
        in lseCertified : Boolean;
        in sharedDram : Integer;
        in unsharedDram : Integer;
        in tauCert : Integer;
        in admittedRisk : Integer;
        in remainingRisk : Integer;
        in crossTenantLeaks : Integer;
        in zone0Preserved : Boolean;
        in tb5Active : Integer;
        in tb5Cap : Integer;
        in honestSlashes : Integer;
        return ok : Boolean =
            (upwardCycles == 0) and
            (descBytes == 256) and
            (emittedBr > 0) and
            (topoViol == 0) and
            (refutedEmitted == 0) and
            (spillBytes == 0) and
            (reqSram + minHeadroom <= capSram) and
            lseCertified and
            (sharedDram < unsharedDram) and
            (tauCert > 0) and
            (admittedRisk >= 0) and
            (remainingRisk >= 0) and
            (admittedRisk + remainingRisk == tauCert) and
            (admittedRisk <= tauCert) and
            (crossTenantLeaks == 0) and
            zone0Preserved and
            (tb5Active <= tb5Cap) and
            (tb5Cap <= 10) and
            (honestSlashes == 0);
    }

    part metalSpecTreeRiskGovernorWitness : EdvmSpecTreeWaveAndRiskGovernorContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> emittedBranches = 4;
        attribute :>> topoOrderViolations = 0;
        attribute :>> refutedBranchWavesEmitted = 0;
        attribute :>> interstageHbmSpillBytes = 0;
        attribute :>> requiredSramBytes = 40960;
        attribute :>> minSramHeadroomBytes = 4096;
        attribute :>> hardwareSramCapBytes = 262144;
        attribute :>> zeroUlpLseCertified = true;
        attribute :>> sharedWaveDramBytes = 86016;
        attribute :>> unsharedBranchDramBytes = 581632;
        attribute :>> tauCertMnats = 105;
        attribute :>> admittedRiskMnats = 95;
        attribute :>> remainingRiskMnats = 10;
        attribute :>> crossTenantBranchLeaks = 0;
        attribute :>> zone0LocalPinPreserved = true;
        attribute :>> tb5ActiveUcQps = 10;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> honestFalseSlashes = 0;
        attribute :>> selectiveRecertPendingCount = 1;
        attribute :>> selectiveRecertTotalCount = 5;
    }

    part cudaMultiBranchForestWitness : EdvmSpecTreeWaveAndRiskGovernorContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> emittedBranches = 8;
        attribute :>> topoOrderViolations = 0;
        attribute :>> refutedBranchWavesEmitted = 0;
        attribute :>> interstageHbmSpillBytes = 0;
        attribute :>> requiredSramBytes = 49152;
        attribute :>> minSramHeadroomBytes = 4096;
        attribute :>> hardwareSramCapBytes = 262144;
        attribute :>> zeroUlpLseCertified = true;
        attribute :>> sharedWaveDramBytes = 102400;
        attribute :>> unsharedBranchDramBytes = 917504;
        attribute :>> tauCertMnats = 105;
        attribute :>> admittedRiskMnats = 100;
        attribute :>> remainingRiskMnats = 5;
        attribute :>> crossTenantBranchLeaks = 0;
        attribute :>> zone0LocalPinPreserved = true;
        attribute :>> tb5ActiveUcQps = 8;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> honestFalseSlashes = 0;
        attribute :>> selectiveRecertPendingCount = 1;
        attribute :>> selectiveRecertTotalCount = 5;
    }

    part negRefutedBranchOrTopoCycleWitness : EdvmSpecTreeWaveAndRiskGovernorContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> emittedBranches = 4;
        attribute :>> topoOrderViolations = 1;
        attribute :>> refutedBranchWavesEmitted = 1;
        attribute :>> interstageHbmSpillBytes = 0;
        attribute :>> requiredSramBytes = 40960;
        attribute :>> minSramHeadroomBytes = 4096;
        attribute :>> hardwareSramCapBytes = 262144;
        attribute :>> zeroUlpLseCertified = true;
        attribute :>> sharedWaveDramBytes = 86016;
        attribute :>> unsharedBranchDramBytes = 581632;
        attribute :>> tauCertMnats = 105;
        attribute :>> admittedRiskMnats = 95;
        attribute :>> remainingRiskMnats = 10;
        attribute :>> crossTenantBranchLeaks = 0;
        attribute :>> zone0LocalPinPreserved = true;
        attribute :>> tb5ActiveUcQps = 10;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> honestFalseSlashes = 0;
        attribute :>> selectiveRecertPendingCount = 1;
        attribute :>> selectiveRecertTotalCount = 5;
    }

    part negRiskOverdraftAndCrossTenantLeakWitness : EdvmSpecTreeWaveAndRiskGovernorContract {
        attribute :>> upwardPlaneDependencyCycles = 0;
        attribute :>> descriptorBytes = 256;
        attribute :>> emittedBranches = 4;
        attribute :>> topoOrderViolations = 0;
        attribute :>> refutedBranchWavesEmitted = 0;
        attribute :>> interstageHbmSpillBytes = 0;
        attribute :>> requiredSramBytes = 40960;
        attribute :>> minSramHeadroomBytes = 4096;
        attribute :>> hardwareSramCapBytes = 262144;
        attribute :>> zeroUlpLseCertified = true;
        attribute :>> sharedWaveDramBytes = 86016;
        attribute :>> unsharedBranchDramBytes = 581632;
        attribute :>> tauCertMnats = 105;
        attribute :>> admittedRiskMnats = 125;
        attribute :>> remainingRiskMnats = 0;
        attribute :>> crossTenantBranchLeaks = 1;
        attribute :>> zone0LocalPinPreserved = true;
        attribute :>> tb5ActiveUcQps = 10;
        attribute :>> tb5MaxUcQps = 10;
        attribute :>> honestFalseSlashes = 0;
        attribute :>> selectiveRecertPendingCount = 1;
        attribute :>> selectiveRecertTotalCount = 5;
    }
}
