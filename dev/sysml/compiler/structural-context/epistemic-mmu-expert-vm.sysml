// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for EMMU Demand-Paged Zero-Copy mmap
// Expert VM Governor (`REQ-EMMU-17`) & Hardware-Adaptive POO Residency Policy
// (`REQ-EMMU-18`) for 32 GiB Unified-Memory Serving of Qwen4-35B-A3B (29.84 GiB)
// and Gemma-4-26B-A4B (13.45 GiB).

package KontinuumEmmuExpertVm {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-17'> demandPagedMmapExpertVmGovernor : 'KontinuumInvariant' {
        doc /* The EMMU Expert VM Governor MUST enforce strict physical RSS
             * budget bounds (`residentExpertBytes <= maxExpertBudgetBytes`)
             * over zero-copy mmap weight files via dynamic OS page-aligned
             * `F_RDADVISE`/`MADV_WILLNEED` prefetch driven by EMMU Plane-B
             * `moe_routing_sketch`, MUST NEVER evict pinned shared backbone
             * slabs (`pinClass == PINNED_BACKBONE`), MUST NEVER issue
             * `MADV_DONTNEED` on an expert slab before both CPU and GPU QSBR
             * epochs strictly exceed `retireEpoch`, and MUST align eviction
             * ranges strictly inward to full hardware OS pages so neighbor
             * experts are never false-evicted. */
    }

    requirement <'REQ-EMMU-18'> adaptivePooUnifiedMemoryResidency : 'KontinuumInvariant' {
        doc /* Gerbil-POO `EmmuMemoryResidencyPolicy.` MUST derive safe pinned
             * backbone + hot Zipf expert working-set budgets dynamically from
             * runtime-queried host RAM (zero hardcoded RAM constants) and
             * orthogonal `ModelProfile.` slots, guaranteeing that both
             * `Qwen4-35B-A3B` (29.84 GiB disk) and `Gemma-4-26B-A4B`
             * (13.45 GiB disk) fit cleanly inside a 32 GiB Unified-Memory
             * envelope without OS swap thrashing. */
    }

    part def ExpertEvictDecision {
        attribute isPinnedBackbone : Boolean;
        attribute cpuSafeEpoch : Integer;
        attribute gpuFenceEpoch : Integer;
        attribute retireEpoch : Integer;
        attribute pageAlignedInward : Boolean;
        attribute evictAdmitted : Boolean;
    }

    part def ExpertAdmitDecision {
        attribute residentBeforeBytes : Integer;
        attribute newExpertBytes : Integer;
        attribute evictedBytes : Integer;
        attribute maxBudgetBytes : Integer;
        attribute admitOk : Boolean;
    }

    part def HostResidencyPlan {
        attribute hostRamMiB : Integer;
        attribute osHeadroomMiB : Integer;
        attribute pinnedBackboneMiB : Integer;
        attribute hotExpertCacheMiB : Integer;
        attribute kvAndEmmuMiB : Integer;
        attribute hardcodedRamUsed : Boolean;
        attribute planValid : Boolean;
    }

    calc def ExpertEvictValid {
        in d : ExpertEvictDecision;
        return ok : Boolean =
            (not d.evictAdmitted) or
            ((not d.isPinnedBackbone) and
             (d.cpuSafeEpoch > d.retireEpoch) and
             (d.gpuFenceEpoch > d.retireEpoch) and
             d.pageAlignedInward);
    }

    calc def ExpertAdmitValid {
        in a : ExpertAdmitDecision;
        return ok : Boolean =
            (not a.admitOk) or
            ((a.maxBudgetBytes > 0) and
             (a.newExpertBytes <= a.maxBudgetBytes) and
             ((a.residentBeforeBytes - a.evictedBytes + a.newExpertBytes) <= a.maxBudgetBytes));
    }

    calc def HostResidencyValid {
        in p : HostResidencyPlan;
        return ok : Boolean =
            (not p.planValid) or
            ((not p.hardcodedRamUsed) and
             (p.hostRamMiB > p.osHeadroomMiB) and
             ((p.pinnedBackboneMiB + p.hotExpertCacheMiB + p.kvAndEmmuMiB) <=
              (p.hostRamMiB - p.osHeadroomMiB)));
    }

    // --- Admitted positive witnesses (4) ---

    part admittedQsbrSafeColdEvict : ExpertEvictDecision {
        attribute :>> isPinnedBackbone = false;
        attribute :>> cpuSafeEpoch = 12;
        attribute :>> gpuFenceEpoch = 11;
        attribute :>> retireEpoch = 10;
        attribute :>> pageAlignedInward = true;
        attribute :>> evictAdmitted = true;
    }

    part admittedBudgetConservingAdmit : ExpertAdmitDecision {
        attribute :>> residentBeforeBytes = 3400;
        attribute :>> newExpertBytes = 200;
        attribute :>> evictedBytes = 200;
        attribute :>> maxBudgetBytes = 3500;
        attribute :>> admitOk = true;
    }

    part admittedQwen4On32GiBHost : HostResidencyPlan {
        attribute :>> hostRamMiB = 32768;
        attribute :>> osHeadroomMiB = 8192;
        attribute :>> pinnedBackboneMiB = 2250;
        attribute :>> hotExpertCacheMiB = 3480;
        attribute :>> kvAndEmmuMiB = 180;
        attribute :>> hardcodedRamUsed = false;
        attribute :>> planValid = true;
    }

    part admittedQwen4PlusGemma4CoResident32GiB : HostResidencyPlan {
        attribute :>> hostRamMiB = 32768;
        attribute :>> osHeadroomMiB = 8192;
        attribute :>> pinnedBackboneMiB = 4096;  // Qwen4 + Gemma-4 shared backbones
        attribute :>> hotExpertCacheMiB = 5320;  // Qwen4 + Gemma-4 hot Zipf experts
        attribute :>> kvAndEmmuMiB = 320;        // EMMU Pack-Store + Super32 + Gemma-4 K=V
        attribute :>> hardcodedRamUsed = false;
        attribute :>> planValid = true;
    }

    // --- Rejected adversarial negative mutants (5) ---

    part rejectedEvictPinnedBackbone : ExpertEvictDecision {
        attribute :>> isPinnedBackbone = true;   // MUTANT_VM_EVICT_PINNED
        attribute :>> cpuSafeEpoch = 12;
        attribute :>> gpuFenceEpoch = 11;
        attribute :>> retireEpoch = 10;
        attribute :>> pageAlignedInward = true;
        attribute :>> evictAdmitted = true;
    }

    part rejectedEvictBeforeGpuFence : ExpertEvictDecision {
        attribute :>> isPinnedBackbone = false;
        attribute :>> cpuSafeEpoch = 12;
        attribute :>> gpuFenceEpoch = 10;        // MUTANT_VM_GPU_RACE (not strictly > retire)
        attribute :>> retireEpoch = 10;
        attribute :>> pageAlignedInward = true;
        attribute :>> evictAdmitted = true;
    }

    part rejectedUnalignedOutwardEvict : ExpertEvictDecision {
        attribute :>> isPinnedBackbone = false;
        attribute :>> cpuSafeEpoch = 12;
        attribute :>> gpuFenceEpoch = 11;
        attribute :>> retireEpoch = 10;
        attribute :>> pageAlignedInward = false; // MUTANT_VM_UNALIGNED_EVICT
        attribute :>> evictAdmitted = true;
    }

    part rejectedExceedsRssBudget : ExpertAdmitDecision {
        attribute :>> residentBeforeBytes = 3400;
        attribute :>> newExpertBytes = 200;
        attribute :>> evictedBytes = 0;          // MUTANT_VM_OVER_BUDGET
        attribute :>> maxBudgetBytes = 3500;
        attribute :>> admitOk = true;
    }

    part rejectedExceeds32GiBHostEnvelope : HostResidencyPlan {
        attribute :>> hostRamMiB = 32768;
        attribute :>> osHeadroomMiB = 8192;
        attribute :>> pinnedBackboneMiB = 2250;
        attribute :>> hotExpertCacheMiB = 27600; // MUTANT_VM_NAIVE_ALL_EXPERTS
        attribute :>> kvAndEmmuMiB = 512;
        attribute :>> hardcodedRamUsed = false;
        attribute :>> planValid = true;
    }

    calc def Audit {
        return ok : Boolean =
            ExpertEvictValid(admittedQsbrSafeColdEvict) and
            ExpertAdmitValid(admittedBudgetConservingAdmit) and
            HostResidencyValid(admittedQwen4On32GiBHost) and
            HostResidencyValid(admittedQwen4PlusGemma4CoResident32GiB) and
            (not ExpertEvictValid(rejectedEvictPinnedBackbone)) and
            (not ExpertEvictValid(rejectedEvictBeforeGpuFence)) and
            (not ExpertEvictValid(rejectedUnalignedOutwardEvict)) and
            (not ExpertAdmitValid(rejectedExceedsRssBudget)) and
            (not HostResidencyValid(rejectedExceeds32GiBHostEnvelope));
    }
}
