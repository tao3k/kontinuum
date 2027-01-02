// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/*
 * Kontinuum IDWR Cross-Restart Durable Tier-3 PackStore Persistence &
 * Zero-Recompute 0-Syscall Multi-Tenant Recovery Specification
 * (REQ-IDWR-84, 239-Mutant / 31st Verified IDWR SysML v2 Package!).
 *
 * Pure Native EMMU Cache ONLY:
 *   - Instance #1 populates multi-tenant paged spectral banks (`K_max = 2`),
 *     runs online DRed compaction (`pack_generation >= 2`, `retracted == 0`),
 *     checkpoints all remaining hot clusters into Tier-3 Single-mmap `.kpack`
 *     (`msync` on close) + atomic JSON metadata manifest (ZERO tensors in JSON),
 *     and executes FULL gateway shutdown (destroying all RAM `V_24` banks &
 *     EMMU arena!).
 *   - Fresh Instance #2 reopens `.kpack` (`fresh-pack?: #f`), rehydrates
 *     symbolic EMMU entries (`active_ram_after_rehydrate == 0`, `0` disk GGUF
 *     reads, `pack_generation` & `retracted == 0` preserved), and serves live
 *     multi-tenant SSE `POST /v1/chat/completions` with 0-syscall PackStore
 *     recall (`0` OOD, `endo-early-exit`), strict post-restart Weaver 403
 *     isolation, compacted-session forgetfulness, and `42.66 GiB` dual-model
 *     CBF co-residency (`0` reloads, `0` NaN/Inf)!
 */
package KontinuumIdwrPackstoreRestartRecovery {
    private import ScalarValues::*;

    requirement def ReqIdwrPackstoreRestartRecovery {
        doc /* REQ-IDWR-84: Cross-restart durable Tier-3 PackStore checkpoint &
             * rehydration across full Gateway shutdown/restart with 0-syscall
             * multi-tenant SSE recall, preserved compaction generation, strict
             * Weaver 403 isolation, and 42.66 GiB dual-model CBF co-residency. */
        attribute reqId : String = "REQ-IDWR-84";
        attribute targetMutantCount : Integer = 239;
    }

    part def PackstoreRestartRecoveryContract {
        attribute emmuCacheNativeOnly : Integer = 1;
        attribute planesDisjoint : Integer = 1;
        attribute checkpointedClusters : Integer = 6;
        attribute rehydratedClusters : Integer = 6;
        attribute activeRamAfterRehydrate : Integer = 0;
        attribute packGenerationBefore : Integer = 3;
        attribute packGenerationAfter : Integer = 3;
        attribute retractedEntriesAfter : Integer = 0;
        attribute liveEntriesAfter : Integer = 6;
        attribute retractedRecalledAfterRestart : Integer = 0;
        attribute distinctTenants : Integer = 2;
        attribute postRestartRecalls : Integer = 2;
        attribute postRestartRecallSyscalls : Integer = 0;
        attribute postRestartOodAfter : Integer = 0;
        attribute postRestartEarlyExits : Integer = 2;
        attribute postRestart403Rejects : Integer = 1;
        attribute postRestartTenantLeaks : Integer = 0;
        attribute kMaxCap : Integer = 2;
        attribute peakActiveRamAfter : Integer = 1;
        attribute diskGgufReads : Integer = 0;
        attribute nativeJsonOnly : Integer = 1;
        attribute distinctModelsServed : Integer = 2;
        attribute modelReloadCount : Integer = 0;
        attribute auxRouterRamMb : Integer = 0;
        attribute peakPhysMb : Integer = 450;
        attribute peakMtlMb : Integer = 360;
        attribute darwinHeadroomMb : Integer = 32768;
        attribute nanInfCount : Integer = 0;
    }

    calc def PackstoreRestartRecoveryAdmitted {
        in emmuCacheNativeOnly : Integer;
        in planesDisjoint : Integer;
        in checkpointedClusters : Integer;
        in rehydratedClusters : Integer;
        in activeRamAfterRehydrate : Integer;
        in packGenerationBefore : Integer;
        in packGenerationAfter : Integer;
        in retractedEntriesAfter : Integer;
        in liveEntriesAfter : Integer;
        in retractedRecalledAfterRestart : Integer;
        in distinctTenants : Integer;
        in postRestartRecalls : Integer;
        in postRestartRecallSyscalls : Integer;
        in postRestartOodAfter : Integer;
        in postRestartEarlyExits : Integer;
        in postRestart403Rejects : Integer;
        in postRestartTenantLeaks : Integer;
        in kMaxCap : Integer;
        in peakActiveRamAfter : Integer;
        in diskGgufReads : Integer;
        in nativeJsonOnly : Integer;
        in distinctModelsServed : Integer;
        in modelReloadCount : Integer;
        in auxRouterRamMb : Integer;
        in peakPhysMb : Integer;
        in peakMtlMb : Integer;
        in darwinHeadroomMb : Integer;
        in nanInfCount : Integer;
        return ok : Boolean =
            (emmuCacheNativeOnly == 1) and
            (planesDisjoint == 1) and
            (checkpointedClusters >= 4) and
            (rehydratedClusters == checkpointedClusters) and
            (activeRamAfterRehydrate == 0) and
            (packGenerationBefore >= 2) and
            (packGenerationAfter >= packGenerationBefore) and
            (retractedEntriesAfter == 0) and
            (liveEntriesAfter >= rehydratedClusters) and
            (retractedRecalledAfterRestart == 0) and
            (distinctTenants >= 2) and
            (postRestartRecalls >= 2) and
            (postRestartRecallSyscalls == 0) and
            (postRestartOodAfter == 0) and
            (postRestartEarlyExits >= 2) and
            (postRestart403Rejects >= 1) and
            (postRestartTenantLeaks == 0) and
            (kMaxCap >= 2) and
            (kMaxCap <= 4) and
            (peakActiveRamAfter >= 1) and
            (peakActiveRamAfter <= kMaxCap) and
            (diskGgufReads == 0) and
            (nativeJsonOnly == 1) and
            (distinctModelsServed >= 2) and
            (modelReloadCount == 0) and
            (auxRouterRamMb == 0) and
            (peakPhysMb >= 1) and
            (peakPhysMb <= 512) and
            (peakMtlMb >= 1) and
            (peakMtlMb <= 512) and
            (darwinHeadroomMb >= 4096) and
            (nanInfCount == 0);
    }

    calc def Audit {
        return pass : Boolean =
            PackstoreRestartRecoveryAdmitted(
                1, 1, 6, 6, 0, 3, 3, 0, 6, 0,
                2, 2, 0, 0, 2, 1, 0, 2, 1, 0, 1,
                2, 0, 0, 450, 360, 32768, 0) and
            not PackstoreRestartRecoveryAdmitted(
                0, 0, 2, 1, 2, 1, 0, 3, 0, 1,
                2, 2, 0, 0, 2, 1, 0, 2, 1, 0, 1,
                2, 0, 0, 450, 360, 32768, 0) and
            not PackstoreRestartRecoveryAdmitted(
                1, 1, 6, 6, 0, 3, 3, 0, 6, 0,
                1, 1, 3, 4, 0, 0, 2, 2, 5, 2, 0,
                2, 0, 0, 450, 360, 32768, 0) and
            not PackstoreRestartRecoveryAdmitted(
                1, 1, 6, 6, 0, 3, 3, 0, 6, 0,
                2, 2, 0, 0, 2, 1, 0, 2, 1, 0, 1,
                1, 2, 2500, 2048, 2048, 512, 1);
    }
}
