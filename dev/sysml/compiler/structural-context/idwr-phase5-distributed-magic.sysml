// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 30+ Formalized Systems Magic Structural Contracts (`REQ-IDWR-27+`).
// Split cleanly from `idwr-phase4-sparse-pager.sysml` (`722L`) to keep all files `< 800L`.

package KontinuumIdwrPhase5DistributedMagic {
    private import ScalarValues::*;

    requirement def <'REQ-IDWR-27'> UnifiedFiveStageDistributedE2EPipelineSoundness {
        doc /* Unified 5-stage 2-OS-process turn (OpenJev-4B inline route -> Darwin kernel pressure governor -> mmap/munmap hot-swap -> F_NOCACHE cold PLE single-row lookup when required -> full-depth 30L/40L zero-copy Metal 3 AMX) MUST enforce activeBigModels <= 1, coordGpuMb == 0, mandatory OpenJev routing, mandatory cold PLE lookup for PLE-sharded models, governor admission, workerRssMb <= budgetMb <= 6144, and zero NaN/Inf. */
    }

    part def UnifiedE2EPipelineContract {
        attribute activeBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute openjevRoutedOk : Integer;
        attribute pleRequired : Integer;
        attribute pleLookupOk : Integer;
        attribute pleRowBytes : Integer;
        attribute moeLayersRan : Integer;
        attribute moeNanInf : Integer;
        attribute governorOk : Integer;
        attribute workerRssMb : Integer;
        attribute budgetMb : Integer;
    }

    calc def UnifiedE2EPipelineAdmitted {
        in c : UnifiedE2EPipelineContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.openjevRoutedOk == 1 and
            c.pleRequired >= 0 and c.pleRequired <= 1 and
            (c.pleRequired == 0 or (c.pleLookupOk == 1 and c.pleRowBytes >= 64 and c.pleRowBytes <= 4096)) and
            c.moeLayersRan >= 30 and c.moeLayersRan <= 64 and
            c.moeNanInf == 0 and
            c.governorOk == 1 and
            c.budgetMb >= 512 and c.budgetMb <= 6144 and
            c.workerRssMb <= c.budgetMb;
    }

    part admittedGemma30lE2ETurn : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 0;
        attribute :>> pleLookupOk = 0; attribute :>> pleRowBytes = 0;
        attribute :>> moeLayersRan = 30; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 1056; attribute :>> budgetMb = 6144;
    }

    part admittedQwen40lPleE2ETurn : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 1;
        attribute :>> pleLookupOk = 1; attribute :>> pleRowBytes = 256;
        attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedE2ESkipOpenJev : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 0; // MUTANT_IDWR_E2E_SKIP_OPENJEV_ROUTE
        attribute :>> pleRequired = 1; attribute :>> pleLookupOk = 1; attribute :>> pleRowBytes = 256;
        attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedE2ESkipColdPle : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 1;
        attribute :>> pleLookupOk = 0; // MUTANT_IDWR_E2E_SKIP_COLD_PLE_LOOKUP
        attribute :>> pleRowBytes = 0; attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedE2EBypassGovernor : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 1;
        attribute :>> pleLookupOk = 1; attribute :>> pleRowBytes = 256;
        attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 0; // MUTANT_IDWR_E2E_BYPASS_KERNEL_GOV
        attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    calc def Audit {
        return ok : Boolean =
            UnifiedE2EPipelineAdmitted(admittedGemma30lE2ETurn) and
            UnifiedE2EPipelineAdmitted(admittedQwen40lPleE2ETurn) and
            not UnifiedE2EPipelineAdmitted(rejectedE2ESkipOpenJev) and
            not UnifiedE2EPipelineAdmitted(rejectedE2ESkipColdPle) and
            not UnifiedE2EPipelineAdmitted(rejectedE2EBypassGovernor);
    }
}
