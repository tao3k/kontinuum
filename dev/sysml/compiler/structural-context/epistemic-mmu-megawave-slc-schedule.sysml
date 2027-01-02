// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Layer-Stationary Weight-Amortized Mega-Wave
// Execution, Adaptive Multi-Tile Bucket Promotion & Serpentine Cross-Wave
// SLC Hot-Boundary Scheduling (`REQ-EMMU-66..67`, `KontinuumEmmuMegawaveSlcSchedule`).

package KontinuumEmmuMegawaveSlcSchedule {
    public import ScalarValues::*;

    requirement <'REQ-EMMU-66'> LayerStationaryMegawaveAmortization {
        doc /* Fuse multiple consecutive token waves into one layer-stationary
             * MoE weight sweep (amortizing DRAM weight reads by Wx at 0-ULP
             * equivalence) strictly gated by live OS memory pressure, workspace
             * headroom, and bounded group-descriptor capacity. */
        attribute wavesFused      : Integer = 4;
        attribute baseWaveTokens  : Integer = 1024;
        attribute megaBatchTokens : Integer = 4096;
        attribute topK            : Integer = 4;
        attribute nExperts        : Integer = 256;
        attribute groupCap        : Integer = 256;
        attribute maxGroupsCap    : Integer = 512;
        attribute maxWorkspaceMib : Integer = 256;
        attribute liveAvailMib    : Integer = 8192;
        attribute minHeadroomMib  : Integer = 4096;
        attribute osPressureLevel : Integer = 0;

        require constraint {
            megaBatchTokens == wavesFused * baseWaveTokens and
            wavesFused >= 1 and wavesFused <= 8 and
            nExperts + (megaBatchTokens * topK) / groupCap <= maxGroupsCap and
            osPressureLevel < 2 and
            maxWorkspaceMib <= liveAvailMib - minHeadroomMib
        }
    }

    requirement <'REQ-EMMU-67'> AdaptiveMultitileSerpentineSlcSchedule {
        doc /* Promote hot expert groups exceeding standard tile capacity into
             * half-core multi-tile weight-pinned buckets while emitting experts
             * in a bit-exact serpentine order across consecutive wave parities
             * (Cold->Hot on even waves, Hot->Cold on odd waves) within 16 KiB
             * half-core coalescer SRAM. */
        attribute adaptiveBuckets     : Integer = 7;
        attribute standardCap         : Integer = 128;
        attribute multitileCap        : Integer = 256;
        attribute coalesceSramBytes   : Integer = 12380;
        attribute halfCoreSramCap     : Integer = 16384;
        attribute evenHotPhase        : Integer = 1;
        attribute oddHotPhase         : Integer = 0;
        attribute evenColdPhase       : Integer = 0;
        attribute oddColdPhase        : Integer = 1;

        require constraint {
            adaptiveBuckets == 7 and
            multitileCap == 2 * standardCap and
            coalesceSramBytes <= halfCoreSramCap and
            evenHotPhase == 1 and oddHotPhase == 0 and
            evenColdPhase != evenHotPhase and
            oddColdPhase != oddHotPhase
        }
    }

    calc def Audit {
        return ok : Boolean =
            (4 * 1024 == 4096) and
            (256 + (4096 * 4) / 256 <= 512) and
            (12380 <= 16384) and
            (256 == 2 * 128) and
            (1 != 0);
    }
}
