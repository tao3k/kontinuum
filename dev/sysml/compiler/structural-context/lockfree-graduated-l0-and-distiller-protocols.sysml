// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0196 (Wave-13):
// Lock-Free Graduated L0 Seqlock Quiescence, 128B Per-CPU Striped Counters,
// Live Automatic L2 -> L0 Probationary Upward Distillation (k >= 3),
// Read-Only ___PERM DFA Cartridge Mounting, and Runtime.config POO Hot-Reload.

package LockFreeGraduatedL0AndDistillerProtocols {
    private import ScalarValues::*;

    requirement def GraduatedSlotZeroSeqlockWrite {
        doc /* REQ-W13-1: Once an L0 slab cell is graduated (word[+10] == 1),
             * record-clean-hit MUST return true via a lock-free read with ZERO
             * mutexes, ZERO seqlock odd/even transitions, and ZERO cache-line writes. */
    }

    requirement def PerCpuStripedCounterConservation {
        doc /* REQ-W13-2: Hot-path L0 hit counters MUST be striped across 16
             * 128-byte-separated Per-CPU slots indexed by native processor-id
             * so 8-core M2 Pro reads incur zero cross-core false sharing while
             * preserving exact global hit conservation on telemetry sum. */
    }

    requirement def ProbationaryAutoDistillationSafety {
        doc /* REQ-W13-3: Automatic L2 -> L0 upward compilation MUST promote
             * strictly after k >= 3 byte-identical SpecComplete clean-cone
             * observations; non-deterministic drift resets to 1, and external
             * fact mutations atomically purge intersecting candidates under the
             * Single Coherent Invalidation Fence (clean-cone-wasted == 0). */
    }

    requirement def RuntimeConfigHotReloadControl {
        doc /* REQ-W13-4: Live Runtime.config POO hot-reloads and rollbacks MUST
             * propagate into PostBandwidthLiveBridge without restart or FFI,
             * clamping thermal-cap-mw to [8200, 28000] mW, slice-us to [100, 1500] us,
             * and failing closed when fact-projection-mode == disabled. */
    }

    requirement def SealedFiveRouteAndZeroFfiPurity {
        doc /* REQ-W13-5: All Wave-13 capabilities preserve the sealed 5-route
             * OpenAI HTTP surface, introduce ZERO new C/FFI bindings, and maintain
             * zero redundant fanout/pure filenames. */
    }

    part def PaddedPerCpuStripedCounter {
        attribute stripeCount : Integer = 16;
        attribute cacheLineBytes : Integer = 128;
        attribute crossCoreFalseSharing : Integer = 0;
    }

    part def GraduatedL0SlabFastPath {
        attribute graduatedSeqlockWrites : Integer = 0;
        attribute graduatedRetryMisses : Integer = 0;
        attribute lockFreeDirtyMaskRead : Boolean = true;
        part hitStripes : PaddedPerCpuStripedCounter;
    }

    part def ProbationaryUpwardDistiller {
        attribute maxEntries : Integer = 256;
        attribute defaultKThreshold : Integer = 3;
        attribute staleFactPromotions : Integer = 0;
        attribute cleanConeWasted : Integer = 0;
    }

    part def DynamicConfigBridgeAdapter {
        attribute minThermalCapMw : Integer = 8200;
        attribute maxThermalCapMw : Integer = 28000;
        attribute minSliceUs : Integer = 100;
        attribute maxSliceUs : Integer = 1500;
        attribute weightReloadsOnSwap : Integer = 0;
    }

    part def WaveThirteenConvergenceSpine {
        attribute sealedHttpRoutes : Integer = 5;
        attribute addedFfiBindings : Integer = 0;
        attribute permDfaMountedSupported : Boolean = true;
        attribute m18EffectLedgerForwarded : Boolean = true;

        part l0FastPath : GraduatedL0SlabFastPath;
        part distiller : ProbationaryUpwardDistiller;
        part configAdapter : DynamicConfigBridgeAdapter;
    }

    calc def AuditWaveThirteenSafety {
        in graduatedWrites : Integer;
        in retryMisses : Integer;
        in stripeSpacingBytes : Integer;
        in stalePromotions : Integer;
        in thermalCapMw : Integer;
        in sliceUs : Integer;
        in addedFfi : Integer;
        return ok : Boolean =
            (graduatedWrites == 0) and
            (retryMisses == 0) and
            (stripeSpacingBytes >= 128) and
            (stalePromotions == 0) and
            (thermalCapMw >= 8200) and
            (thermalCapMw <= 28000) and
            (sliceUs >= 100) and
            (sliceUs <= 1500) and
            (addedFfi == 0);
    }

    part witnessWaveThirteenNominal : WaveThirteenConvergenceSpine;

    attribute witnessGraduatedQuiescent : Boolean =
        AuditWaveThirteenSafety(0, 0, 128, 0, 22500, 1200, 0);

    attribute witnessLowThermalCap : Boolean =
        AuditWaveThirteenSafety(0, 0, 128, 0, 8200, 100, 0);

    attribute witnessFullSiliconTdp : Boolean =
        AuditWaveThirteenSafety(0, 0, 128, 0, 28000, 1500, 0);

    attribute witnessRejectSeqlockStorm : Boolean =
        not AuditWaveThirteenSafety(1, 0, 128, 0, 22500, 1200, 0);

    attribute witnessRejectTdpExceedance : Boolean =
        not AuditWaveThirteenSafety(0, 0, 128, 0, 29000, 1200, 0);
}
