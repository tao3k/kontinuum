/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Structural Contract (`ADR-0087`):
 *   - REQ-SHG4-1: 4-Query-Head register-shared EMMU KV group partitioning
 *                 (`kont_gqa_group4_neon.h`) with exact `kvh` sharing & 4-slot
 *                 disjoint worker attention buffers
 *   - REQ-SHG4-2: Block-strided KV cache scan bounds (`[tStart, pos]`)
 *   - REQ-SHG4-3: 16-wide hardware NEON F16 KV packing & residual add bounds
 */
package KontinuumSingleHostGqaGroup4SharedKvProtocols {
    private import ScalarValues::*;

    requirement def ReqGqaGroup4SharedKv {
        doc /* 4-query-head GQA group dispatch MUST cover all `nHeads = nKv * kvMul`
             * heads with every head in a subgroup sharing identical `kvh`, and
             * isolate 4 per-worker attention buffers by `subStride >= attLen`. */
    }

    requirement def ReqBlockStridedKvScan {
        doc /* Block-strided KV scan MUST keep every block upper slot `hi < tpb`
             * and `blk * tpb + hi <= pos`. */
    }

    requirement def ReqNeonF16PackAndVecAdd {
        doc /* 16-wide NEON F16 KV packing and residual vector addition MUST
             * strictly satisfy `body16 <= n` and `n - body16 < 16`. */
    }

    requirement <'REQ-SHG4-1'> reqGroup4SharedKv   : ReqGqaGroup4SharedKv;
    requirement <'REQ-SHG4-2'> reqBlockStridedScan : ReqBlockStridedKvScan;
    requirement <'REQ-SHG4-3'> reqF16PackVecAdd    : ReqNeonF16PackAndVecAdd;

    calc def Group4PartitionSafe {
        in kvMul      : Integer;
        in nGroups    : Integer;
        in sub        : Integer;
        in gSize      : Integer;
        in headBase   : Integer;
        in expectedBase : Integer;
        in subStride  : Integer;
        in attLen     : Integer;
        in slot1Off   : Integer;
        return ok : Boolean =
            (kvMul >= 1) and
            (nGroups >= 1) and
            (4 * nGroups >= kvMul) and
            (sub >= 0) and (sub < nGroups) and
            (gSize >= 1) and (gSize <= 4) and
            (4 * sub + gSize <= kvMul) and
            (headBase == expectedBase) and
            (subStride >= attLen) and
            (slot1Off >= attLen);
    }

    calc def BlockStridedSlotSafe {
        in blk     : Integer;
        in tpb     : Integer;
        in slotHi  : Integer;
        in pos     : Integer;
        return ok : Boolean =
            (tpb >= 1) and
            (slotHi >= 0) and
            (slotHi < tpb) and
            (blk * tpb + slotHi <= pos);
    }

    calc def VectorBody16Safe {
        in n       : Integer;
        in body16  : Integer;
        return ok : Boolean =
            (n >= 0) and
            (body16 >= 0) and
            (body16 <= n) and
            ((n - body16) < 16);
    }

    calc def Audit {
        /* 4 admitted witnesses */
        attribute w1_qwen4_kvmul4_full_group4 : Boolean =
            Group4PartitionSafe(4, 1, 0, 4, 12, 12, 4096, 4096, 4096);
        attribute w2_gemma4_kvmul8_sub1 : Boolean =
            Group4PartitionSafe(8, 2, 1, 4, 20, 20, 4096, 4000, 4096);
        attribute w3_block_strided_end_block : Boolean =
            BlockStridedSlotSafe(255, 16, 15, 4095);
        attribute w4_f16_pack_kvdim2048 : Boolean =
            VectorBody16Safe(2048, 2048);

        /* 8 rejected adversarial witnesses */
        attribute r1_truncate_groups_kvmul3 : Boolean =
            not Group4PartitionSafe(3, 0, 0, 3, 0, 0, 64, 64, 64);
        attribute r2_overflow_gsize_kvmul3 : Boolean =
            not Group4PartitionSafe(3, 1, 0, 4, 0, 0, 64, 64, 64);
        attribute r3_drop_tail_head_gsize0 : Boolean =
            not Group4PartitionSafe(5, 2, 1, 0, 4, 4, 64, 64, 64);
        attribute r4_wrong_kvh_stride : Boolean =
            not Group4PartitionSafe(8, 2, 0, 4, 4, 8, 64, 64, 64);
        attribute r5_att4_slot_alias : Boolean =
            not Group4PartitionSafe(4, 1, 0, 4, 0, 0, 64, 64, 0);
        attribute r6_block_slot_oob_tpb : Boolean =
            not BlockStridedSlotSafe(10, 16, 16, 200);
        attribute r7_f16_pack_overread : Boolean =
            not VectorBody16Safe(73, 80);
        attribute r8_vec_add_under_cover : Boolean =
            not VectorBody16Safe(73, 48);

        return passed : Boolean =
            w1_qwen4_kvmul4_full_group4 and
            w2_gemma4_kvmul8_sub1 and
            w3_block_strided_end_block and
            w4_f16_pack_kvdim2048 and
            r1_truncate_groups_kvmul3 and
            r2_overflow_gsize_kvmul3 and
            r3_drop_tail_head_gsize0 and
            r4_wrong_kvh_stride and
            r5_att4_slot_alias and
            r6_block_slot_oob_tpb and
            r7_f16_pack_overread and
            r8_vec_add_under_cover;
    }
}
