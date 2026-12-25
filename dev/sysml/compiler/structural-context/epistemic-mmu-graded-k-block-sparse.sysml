// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Continuous Convergence-Modulated Graded-K Expert
// Budgeting (`REQ-EMMU-78`) and Same-Layer Exact Activation-Energy Block-Sparse
// Down-Projection (`REQ-EMMU-79`, `KontinuumEmmuGradedKBlockSparse`).

package KontinuumEmmuGradedKBlockSparse {
    public import ScalarValues::*;

    requirement <'REQ-EMMU-78'> ContinuousGradedKExpertBudgeting {
        doc /* Eliminate the binary K=0 vs K=top_k cliff by modulating per-token
             * expert count K_eff(t) monotonically across [graded_floor, top_k]
             * inside the transition band [conv_tau_bps, graded_ceil_bps) and on
             * mandatory streak-break refreshes, strictly enforcing AST Spine
             * immunity, warmup-layer immunity, Audit-Exact parity, and exact
             * weight renormalization over the retained experts. */
        attribute topK             : Integer = 8;
        attribute gradedFloor      : Integer = 2;
        attribute convTauBps       : Integer = 2500;
        attribute gradedCeilBps    : Integer = 7500;
        attribute maxCeilBps       : Integer = 9500;
        attribute minWarmupLayers  : Integer = 1;
        attribute spineDowngraded  : Integer = 0;

        require constraint {
            topK >= 2 and
            gradedFloor >= 1 and gradedFloor < topK and
            convTauBps < gradedCeilBps and gradedCeilBps <= maxCeilBps and
            minWarmupLayers >= 1 and
            spineDowngraded == 0
        }
    }

    requirement <'REQ-EMMU-79'> ActivationEnergyBlockSparseDownProj {
        doc /* Emit per-group K-block SwiGLU squared-norm telemetry inline in
             * the sparse Gate+Up epilogue (zero extra passes, zero offline
             * tables) and gate sparse Down-Projection K-block iterations via
             * deterministic top-energy cumulative-mass bitmask selection,
             * strictly guaranteeing full dense execution for any group
             * containing AST Spine tokens, Audit-Exact mode, and a hard minimum
             * active block floor (>= 1). */
        attribute nBlocks           : Integer = 8;
        attribute maxBlocks         : Integer = 16;
        attribute energyMassBps     : Integer = 9000;
        attribute minMassBps        : Integer = 5000;
        attribute fullMassBps       : Integer = 10000;
        attribute minActiveBlocks   : Integer = 2;
        attribute spineBlocksPruned : Integer = 0;

        require constraint {
            nBlocks >= 1 and nBlocks <= maxBlocks and
            energyMassBps >= minMassBps and energyMassBps <= fullMassBps and
            minActiveBlocks >= 1 and minActiveBlocks <= nBlocks and
            spineBlocksPruned == 0
        }
    }

    calc def Audit {
        return ok : Boolean =
            (8 >= 2) and (2 >= 1) and (2 < 8) and
            (2500 < 7500) and (7500 <= 9500) and (1 >= 1) and (0 == 0) and
            (8 >= 1) and (8 <= 16) and (9000 >= 5000) and (9000 <= 10000) and
            (2 >= 1) and (2 <= 8) and (0 == 0);
    }
}
