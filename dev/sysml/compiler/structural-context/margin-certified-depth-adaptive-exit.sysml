// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract:
//   Ceiling Break IX — Margin-Certified Lipschitz Depth-Adaptive Early-Exit
//   Execution on Cold-Novelty Tokens.

package KontinuumMarginCertifiedDepthAdaptiveExit {
    private import ScalarValues::*;

    part def IntervalLipschitzExitCertifier {
        attribute prunerNamespace : String = "Std.algorithms";
        attribute kernelNamespace : String = "Kernel.tile-pipeline";
        attribute marginMultiplierMin : Integer = 2;
        attribute argmaxFlipAllowance : Integer = 0;
        attribute checkOverheadMaxUs : Integer = 40;
    }

    part def RecurrentStateIntegrityExitGate {
        attribute recurrentNamespace : String = "Runtime.recurrent-state";
        attribute scheduleNamespace : String = "Kernel.tile-schedule";
        attribute recurrentSyncBarrierRequired : Boolean = true;
        attribute maxVsyncSliceUs : Integer = 1500;
        attribute fullDepthFallbackOnTightMargin : Boolean = true;
    }

    part def MarginCertifiedDepthAdaptiveArchitecture {
        part certifier : IntervalLipschitzExitCertifier;
        part recurrentGate : RecurrentStateIntegrityExitGate;
    }

    requirement <'REQ-MCDE-1'> ExactArgmaxPreservationMarginRequirement {
        doc /* Std.algorithms +interval-pruner and Kernel.tile-pipeline MUST permit
             * depth-adaptive early exit strictly when top-1 minus top-2 logit
             * margin exceeds `2 * remPerturbBound(l)`, guaranteeing zero argmax
             * flips under any bounded tail-layer perturbation. */
    }

    requirement <'REQ-MCDE-2'> RecurrentStateIntegrityGateRequirement {
        doc /* Runtime.recurrent-state MUST forbid early exit prior to
             * minRecurrentSyncLayer whenever tailRecurrentDelta > 0, preventing
             * cross-token state desynchronization. */
    }

    requirement <'REQ-MCDE-3'> ColdNoveltyDramAndVsyncBudgetRequirement {
        doc /* Kernel.tile-schedule MUST skip all remaining tail weight streaming
             * on certified exit while keeping check overhead `<= 40 us` and
             * total VSync frame slice `<= 1500 us`. */
    }

    requirement <'REQ-MCDE-4'> DeterministicFullDepthFallbackRequirement {
        doc /* Whenever margin <= 2 * remPerturbBound(l), execution MUST continue
             * deterministically to deeper layers until full-depth termination
             * where remPerturbBound(totalLayers) == 0. */
    }

    calc def AuditMarginCertifiedDepthAdaptiveExit {
        in marginMultMin : Integer;
        in argmaxFlips : Integer;
        in checkMaxUs : Integer;
        in maxVsyncUs : Integer;
        in recBarrierReq : Boolean;
        in fullFallback : Boolean;
        return ok : Boolean =
            (marginMultMin >= 2) and
            (argmaxFlips == 0) and
            (checkMaxUs <= 40) and
            (maxVsyncUs <= 1500) and
            recBarrierReq and
            fullFallback;
    }

    calc def Audit {
        return ok : Boolean = AuditMarginCertifiedDepthAdaptiveExit(
            2,
            0,
            40,
            1500,
            true,
            true
        );
    }
}
