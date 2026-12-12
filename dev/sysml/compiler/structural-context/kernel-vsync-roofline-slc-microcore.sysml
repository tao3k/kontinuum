// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract:
//   Kernel VSync Pareto Roofline, `No-Allocate` SLC Bypass, `<= 12 MiB`
//   `looped-depth-ast` Micro-Core & Tier-1 Zero-DRAM Drafting.

package KontinuumKernelVsyncRooflineSlcMicroCore {
    private import ScalarValues::*;

    part def VsyncParetoRooflinePlanner {
        attribute yuanxuNamespace : String = "Kernel.tile-schedule";
        attribute featureMount : String = "+roofline-tile-engine";
        attribute algorithmsNamespace : String = "Std.algorithms";
        attribute minSliceUs : Integer = 800;
        attribute maxSliceUs : Integer = 1500;
        attribute maxInFlightCB : Integer = 2;
        attribute noAllocateSlcRequired : Boolean = true;
    }

    part def LoopedSlcMicroCore {
        attribute yuanxuNamespace : String = "Kernel.tile-pipeline";
        attribute residencyNamespace : String = "Std.algorithms";
        attribute maxLoopedCoreMiB : Integer = 12;
        attribute maxTlbMiB : Integer = 8;
        attribute maxLatticeDfaMiB : Integer = 4;
        attribute maxTotalKontSlcMiB : Integer = 24;
        attribute minProtectedHostUiSlcMiB : Integer = 8;
        attribute microCoreDramWeightBytes : Integer = 0;
    }

    part def TierOneZeroDramDrafter {
        attribute yuanxuNamespace : String = "Std.algorithms";
        attribute featureMount : String = "+suffix-automaton";
        attribute engramMount : String = "+ngram-engram";
        attribute tierOneDramWeightBytes : Integer = 0;
    }

    part def KernelVsyncRooflineSystem {
        part rooflinePlanner : VsyncParetoRooflinePlanner;
        part microCore : LoopedSlcMicroCore;
        part tierOneDrafter : TierOneZeroDramDrafter;
    }

    requirement <'REQ-KVRS-1'> VsyncParetoSliceEnvelopeRequirement {
        doc /* Kernel.tile-schedule +roofline-tile-engine and Std.algorithms +smooth-roofline
             * MUST clamp every GPU micro-quantum strictly inside `[800, 1500] us` with
             * `inFlight <= 2` (`<= 3000 us` total per 8333 us 120Hz frame), eliminating
             * both launch-tax collapse (`< 800 us`) and VSync overruns (`> 1500 us`). */
    }

    requirement <'REQ-KVRS-2'> NoAllocateSlcBypassRequirement {
        doc /* Every L3 DRAM weight dispatch MUST set streaming `No-Allocate` SLC bypass
             * so DRAM weight scans evict `0 MiB` from the protected host UI SLC partition
             * (`hostUiSlcMiB >= 8 MiB` on `>= 32 MiB` chips). */
    }

    requirement <'REQ-KVRS-3'> LoopedSlcMicroCoreResidencyRequirement {
        doc /* Kernel.tile-pipeline looped-depth-ast and Std.algorithms +residency-vm MUST
             * lock active on-chip residency inside `<= 24 MiB` (`<= 12 MiB` looped micro-core,
             * `<= 8 MiB` TLB, `<= 4 MiB` lattice/DFA) executing at `0 B` DRAM weights. */
    }

    requirement <'REQ-KVRS-4'> TierOneZeroDramDraftingRequirement {
        doc /* Std.algorithms +suffix-automaton and +ngram-engram MUST execute Tier-1 copy
             * and structural drafting strictly on-chip at `0 B` DRAM weight traffic behind
             * Tier-0 forced deterministic materialization. */
    }

    calc def AuditKernelVsyncRooflineSlc {
        in minSliceUs : Integer;
        in maxSliceUs : Integer;
        in maxInFlight : Integer;
        in vsyncUs : Integer;
        in maxTlbMiB : Integer;
        in maxLatMiB : Integer;
        in maxCoreMiB : Integer;
        in totalSlcMiB : Integer;
        in minUiSlcMiB : Integer;
        in microCoreDramBytes : Integer;
        in tier1DramBytes : Integer;
        in noAllocateRequired : Boolean;
        return ok : Boolean =
            (minSliceUs >= 800) and
            (maxSliceUs <= 1500) and
            (maxInFlight <= 2) and
            (maxInFlight * maxSliceUs + 5333 <= vsyncUs) and
            (maxTlbMiB <= 8) and
            (maxLatMiB <= 4) and
            (maxCoreMiB <= 12) and
            (maxTlbMiB + maxLatMiB + maxCoreMiB <= 24) and
            (totalSlcMiB - (maxTlbMiB + maxLatMiB + maxCoreMiB) >= minUiSlcMiB) and
            (microCoreDramBytes == 0) and
            (tier1DramBytes == 0) and
            noAllocateRequired;
    }

    calc def Audit {
        return ok : Boolean = AuditKernelVsyncRooflineSlc(
            800,
            1500,
            2,
            8333,
            8,
            4,
            12,
            32,
            8,
            0,
            0,
            true
        );
    }
}
