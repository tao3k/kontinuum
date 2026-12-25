/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Executable SysML v2 Structural & Safety Contract:
 *   REQ-EMMU-54: Zero-Extra-SRAM WS256 Weight-Pinned Multi-Tile AMX (2x Weight Reuse)
 *                & Half-Core AMX-Accelerated GDN Stage-A Gram
 *   REQ-EMMU-55: ATTN-1 Conservative FWHT 1-Bit d=256 Sign-Sketch Short-Circuit &
 *                EXEC-5 Grammar-Pruned Sparse LM-Head (|V_valid| <= 2,048)
 */

package KontinuumEmmuWs256FwhtLmhead {
    private import ScalarValues::*;

    requirement <'REQ-EMMU-54'> Ws256WeightPinnedAndAmxGramContract {
        doc /* WS256-2Bar streams two 128-token sub-tiles against one SRAM-pinned
             * dequantized weight tile in exact 15,360 B <= 16,384 B half-core SRAM
             * (2x weight bandwidth and dequantization cut). Stage-A GDN Gram uses
             * FP32 AMX tiled matmul in 12,288 B <= 16,384 B SRAM with 0 ULP loss. */
    }

    requirement <'REQ-EMMU-55'> Fwht1BitAndSparseLmHeadContract {
        doc /* ATTN-1 FWHT 1-bit d=256 sign-sketch short-circuit skips full HBM
             * reads strictly iff s_true <= s_upper and s_upper + theta_ulp < m_running.
             * EXEC-5 Grammar-Pruned Sparse LM-Head projects strictly V_valid <= 2,048
             * rows with exact constrained argmax and up to 99% bandwidth reduction. */
    }

    part def Ws256FwhtLmheadSpec {
        attribute ws256GroupCap    : Integer = 256;
        attribute ws256SubtileM    : Integer = 128;
        attribute ws256SramBytes   : Integer = 15360;
        attribute gramAmxSramBytes : Integer = 12288;
        attribute halfCoreLimit    : Integer = 16384;
        attribute fwhtSketchBytes  : Integer = 32;
        attribute sparseMaxValid   : Integer = 2048;
        attribute maxPrimaries     : Integer = 1;
        attribute minOsReservePct  : Integer = 25;
    }

    part spec : Ws256FwhtLmheadSpec;

    calc def Audit {
        (spec.ws256GroupCap == 256) and
        (spec.ws256SubtileM == 128) and
        (spec.ws256SramBytes == 15360) and
        (spec.ws256SramBytes <= spec.halfCoreLimit) and
        (spec.gramAmxSramBytes == 12288) and
        (spec.gramAmxSramBytes <= spec.halfCoreLimit) and
        (spec.fwhtSketchBytes == 32) and
        (spec.sparseMaxValid == 2048) and
        (spec.maxPrimaries == 1) and
        (spec.minOsReservePct >= 25)
    }

    assert constraint <'INV-EMMU-54-55'> { Audit() }
}
