// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 22 Executable SysML v2 Contract (`REQ-IDWR-19`):
// Single-Active-Big-MoE Zero-Cache-Pollution Sparse Loader (`F_NOCACHE` Scratch Ring +
// `F_RDADVISE` Async NVMe DMA + `< 0.1 ms` Binary `.kidx` Sidecar + `<= 8 GiB` Lean Cap).
// Strictly forbids co-loading two big MoEs simultaneously on a 32 GB desktop Mac.

package KontinuumIdwrPhase4SparsePager {
    private import ScalarValues::*;

    requirement def <'REQ-IDWR-19'> SparseMmapExpertPagerBudgetSoundness {
        doc /* On 32 GB desktop hosts, at most ONE big MoE generator (Qwen4-35B OR Gemma-4-26B) may co-run with OpenJev-4B under a strict <= 8 GiB lean physical budget with zero-cache-pollution F_NOCACHE/MADV_DONTNEED reclamation enabled. */
    }

    part def SparsePagerBudgetContract {
        attribute activeBigModels : Integer;
        attribute virtualMmapMb : Integer;
        attribute spineMb : Integer;
        attribute hotExpertCapMb : Integer;
        attribute pleCapMb : Integer;
        attribute measuredRssMb : Integer;
        attribute targetRssCapMb : Integer;
        attribute zeroCacheReclaimEnabled : Integer;
    }

    calc def SparsePagerBudgetAdmitted {
        in c : SparsePagerBudgetContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.virtualMmapMb >= 1 and
            c.virtualMmapMb >= c.spineMb and
            c.targetRssCapMb >= 512 and c.targetRssCapMb <= 8192 and
            c.spineMb + c.hotExpertCapMb + c.pleCapMb <= c.targetRssCapMb and
            c.measuredRssMb <= c.targetRssCapMb and
            (c.virtualMmapMb <= c.targetRssCapMb or c.zeroCacheReclaimEnabled == 1);
    }

    // OpenJev-4B (2250 MiB) + Gemma-4-26B-A4B (Spine 1504 + Hot-VPT 1024 = 2528 MiB) -> 4778 MiB <= 6144 MiB!
    part admittedGemma26bAndOpenJevUltraLean : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 16020;
        attribute :>> spineMb = 3754;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 0;
        attribute :>> measuredRssMb = 4500;
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // OpenJev-4B (2250 MiB) + Qwen4-35B-A3B (Spine 2387 + Hot-VPT 1024 + PLE 128 = 3539 MiB) -> 5789 MiB <= 6144 MiB!
    part admittedQwen35bAndOpenJevUltraLean : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 32802;
        attribute :>> spineMb = 4637;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 5500;
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // Negative mutant 1: co-loading BOTH Gemma-4-26B AND Qwen4-35B hurts macOS desktop smoothness!
    part rejectedCoLoadTwoBigMoe : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 2; // MUTANT_IDWR_PAGER_CO_LOAD_TWO_BIG_MOE
        attribute :>> virtualMmapMb = 46572;
        attribute :>> spineMb = 6141;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 6800;
        attribute :>> targetRssCapMb = 8192;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // Negative mutant 2: pinning all 35B experts explodes measured RSS past lean cap.
    part rejectedPagerPinAllExperts : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 32802;
        attribute :>> spineMb = 4637;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 16384; // MUTANT_IDWR_PAGER_PIN_ALL_EXPERTS
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // Negative mutant 3: disabling F_NOCACHE/MADV_DONTNEED reclamation pollutes macOS page cache.
    part rejectedPagerDisableReclaim : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 32802;
        attribute :>> spineMb = 4637;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 5500;
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 0; // MUTANT_IDWR_PAGER_DISABLE_MADVISE_RECLAIM
    }

    calc def Audit {
        return ok : Boolean =
            SparsePagerBudgetAdmitted(admittedGemma26bAndOpenJevUltraLean) and
            SparsePagerBudgetAdmitted(admittedQwen35bAndOpenJevUltraLean) and
            not SparsePagerBudgetAdmitted(rejectedCoLoadTwoBigMoe) and
            not SparsePagerBudgetAdmitted(rejectedPagerPinAllExperts) and
            not SparsePagerBudgetAdmitted(rejectedPagerDisableReclaim);
    }
}
