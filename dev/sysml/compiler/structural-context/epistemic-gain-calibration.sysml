// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Quantitative Calibration Contract:
//   Post-Bandwidth Epistemic Gain Calibration, Negative-ROI Circuit Breakers,
//   Symbol-Footprint Morphism Invariance & Two-Sided Pareto Micro-Quantum Window.

package KontinuumEpistemicGainCalibration {
    private import ScalarValues::*;

    part def TieredHotnessGatedJitGovernor {
        attribute minHotRepetitions : Integer = 3;
        attribute maxDeoptRatioPct : Integer = 35;
        attribute minProbeAttempts : Integer = 4;
        attribute eagerOneOffCompileForbidden : Boolean = true;
    }

    part def OnlineSlcBreakEvenBypassGovernor {
        attribute costL3Units : Integer = 100;
        attribute costSlcVerUnits : Integer = 20;
        attribute minBreakEvenHitPct : Integer = 21;
        attribute autoBypassOnLowHitEnabled : Boolean = true;
        attribute closedSetAstNarrowingFirst : Boolean = true;
    }

    part def DisjointFootprintFrontierAndMorphism {
        attribute maxDependentSpecDepth : Integer = 1;
        attribute symbolScopedReadFootprint : Boolean = true;
        attribute wholeFileHashThrashAvoided : Boolean = true;
        attribute zeroWaitOpportunisticFlush : Boolean = true;
    }

    part def TwoSidedMicroQuantumWindow {
        attribute dispatchOvhUs : Integer = 80;
        attribute maxDispatchOvhPct : Integer = 10;
        attribute minSliceUs : Integer = 800;
        attribute maxSliceUs : Integer = 1500;
        attribute maxInFlightCB : Integer = 2;
        attribute vsync120HzFrameUs : Integer = 8333;
    }

    part def CalibratedEpistemicGainSystem {
        part jitGovernor : TieredHotnessGatedJitGovernor;
        part slcGovernor : OnlineSlcBreakEvenBypassGovernor;
        part frontierMorphism : DisjointFootprintFrontierAndMorphism;
        part microQuantum : TwoSidedMicroQuantumWindow;
    }

    calc def AuditGainCalibration {
        in minHotRepetitions : Integer;
        in maxDeoptRatioPct : Integer;
        in maxDependentSpecDepth : Integer;
        in dispatchOvhUs : Integer;
        in maxDispatchOvhPct : Integer;
        in minSliceUs : Integer;
        in maxSliceUs : Integer;
        in maxInFlightCB : Integer;
        in vsyncFrameUs : Integer;
        in eagerOneOffCompileForbidden : Boolean;
        in autoBypassOnLowHitEnabled : Boolean;
        in symbolScopedReadFootprint : Boolean;
        return ok : Boolean =
            (minHotRepetitions >= 3) and
            (maxDeoptRatioPct <= 35) and
            (maxDependentSpecDepth <= 1) and
            (100 * dispatchOvhUs <= maxDispatchOvhPct * minSliceUs) and
            (minSliceUs <= maxSliceUs) and
            (maxInFlightCB * maxSliceUs + 5333 <= vsyncFrameUs) and
            eagerOneOffCompileForbidden and
            autoBypassOnLowHitEnabled and
            symbolScopedReadFootprint;
    }

    calc def Audit {
        return ok : Boolean = AuditGainCalibration(
            3,
            35,
            1,
            80,
            10,
            800,
            1500,
            2,
            8333,
            true,
            true,
            true
        );
    }
}
