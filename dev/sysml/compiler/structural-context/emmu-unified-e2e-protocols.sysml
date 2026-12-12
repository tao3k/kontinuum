// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Package #33 for ADR-0113:
//   Unified End-to-End Whole-Layer Pipeline Fusion:
//   0-ULP Merkle x 11-Lever Metal 3 MoE Ring x Causal Leaf-Tail Extraction x
//   ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head x Surgical CEGAR Margin Gate
//   (`Runtime.emmu +unified-end2end-wave`).

package KontinuumEmmuUnifiedE2eProtocols {
    private import ScalarValues::*;

    requirement def <'REQ-EMMUE2E-1'> CausalLeafTailIsolation {
        doc /* Causal leaf-tail extraction maps each request r in [0..nReqs-1] bijectively
             * to (r+1)*seqLen-1 < nReqs*seqLen with strict tenant domain isolation. */
    }

    requirement def <'REQ-EMMUE2E-2'> ActiveSubspaceFailClosed {
        doc /* Active-Subspace Q6_K Sparse LM-Head rejects empty or oversized subspaces
             * fail-closed (0 rows loaded) and cuts vocab DRAM strictly by V / |U|. */
    }

    requirement def <'REQ-EMMUE2E-3'> SurgicalCegarCleanFreezeAndAmdahl {
        doc /* Closed-loop CEGAR margin gate freezes clean high-margin slots 0-ULP,
             * escalates 100% of slots in Audit-Exact mode, and overlaps sparse LM-Head
             * with GPU MoE wall to eliminate Amdahl collapse. */
    }

    requirement <'REQ-EMMUE2E-1'> reqEmmuE2e1 : CausalLeafTailIsolation;
    requirement <'REQ-EMMUE2E-2'> reqEmmuE2e2 : ActiveSubspaceFailClosed;
    requirement <'REQ-EMMUE2E-3'> reqEmmuE2e3 : SurgicalCegarCleanFreezeAndAmdahl;

    calc def LeafTailIdx {
        in r : Integer; in seqLen : Integer;
        return idx : Integer = (r + 1) * seqLen - 1;
    }

    calc def SubspaceValid {
        in vocabSize : Integer; in candCount : Integer; in kTop : Integer;
        return ok : Boolean =
            (vocabSize > 0) and (candCount > 0) and (candCount <= 4096) and
            (candCount <= vocabSize) and (kTop > 0) and (kTop <= 64) and (kTop <= candCount);
    }

    calc def SlotDirty {
        in auditExact : Boolean; in marginMilli : Integer; in tauMilli : Integer;
        return dirty : Boolean = auditExact or (marginMilli < tauMilli);
    }

    calc def MergeSlot {
        in dirty : Boolean; in fastVal : Integer; in verVal : Integer;
        return out : Integer = if dirty ? verVal else fastVal;
    }

    calc def OverlapUs {
        in s0 : Integer; in gpu : Integer; in lm : Integer; in cegar : Integer;
        attribute m1 : Integer = if s0 >= gpu ? s0 else gpu;
        attribute m2 : Integer = if lm >= m1 ? lm else m1;
        return tot : Integer = m2 + cegar;
    }

    calc def Audit {
        // 12 Executable Positive + Adversarial Negative Witnesses
        attribute w1_tail_req0 : Boolean = (LeafTailIdx(0, 128) == 127);
        attribute w2_tail_req31 : Boolean = (LeafTailIdx(31, 128) == 4095);
        attribute w3_tail_strict_disjoint : Boolean = (LeafTailIdx(3, 128) < LeafTailIdx(4, 128));
        attribute w4_subspace_valid_256 : Boolean = (SubspaceValid(16384, 256, 4) == true);
        attribute w5_empty_subspace_rejected : Boolean = (SubspaceValid(16384, 0, 4) == false);
        attribute w6_oversized_subspace_rejected : Boolean = (SubspaceValid(16384, 20000, 4) == false);
        attribute w7_audit_marks_dirty : Boolean = (SlotDirty(true, 900, 250) == true);
        attribute w8_high_margin_clean : Boolean = (SlotDirty(false, 900, 250) == false);
        attribute w9_low_margin_dirty : Boolean = (SlotDirty(false, 100, 250) == true);
        attribute w10_clean_slot_frozen : Boolean = (MergeSlot(false, 42, 99) == 42);
        attribute w11_dirty_slot_upgraded : Boolean = (MergeSlot(true, 42, 99) == 99);
        attribute w12_amdahl_zero_collapse : Boolean = (OverlapUs(1200, 3240, 350, 0) == 3240);

        return ok : Boolean =
            w1_tail_req0 and w2_tail_req31 and w3_tail_strict_disjoint and
            w4_subspace_valid_256 and w5_empty_subspace_rejected and w6_oversized_subspace_rejected and
            w7_audit_marks_dirty and w8_high_margin_clean and w9_low_margin_dirty and
            w10_clean_slot_frozen and w11_dirty_slot_upgraded and w12_amdahl_zero_collapse;
    }
}
