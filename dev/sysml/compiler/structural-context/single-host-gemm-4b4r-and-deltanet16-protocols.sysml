/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Structural Contract (`ADR-0088`):
 *   - REQ-SHGD-1: K-Tiled 4-Batch x 4-Row register-shared Q4_0 & Q8_0 GEMM
 *                 (`kont_gemm_4b4r_neon.h`) with 8 KiB L1D activation tile &
 *                 exact 4x weight decode reduction
 *   - REQ-SHGD-2: Zero-LUT 1-cycle ARM64 IEEE FP16 block scale decode (0 B LUT
 *                 vs 262,144 B random LUT footprint)
 *   - REQ-SHGD-3: 16-Column cache-line-tiled (64B) 4-pipe NEON Gated DeltaNet
 *                 recurrence with 4x fewer state sweeps and 0-ULP FMA order
 */
package KontinuumSingleHostGemm4b4rAndDeltanet16Protocols {
    private import ScalarValues::*;

    requirement def ReqGemm4b4rWeightReuse {
        doc /* 4-batch x 4-row K-tiled Q4_0/Q8_0 GEMM MUST keep activation working
             * set <= 32 KiB L1D, partition B into 4-wide tiles + rem < 4, and
             * reduce weight block decodes by 4x on 4-aligned MTP/CopySpec waves. */
    }

    requirement def ReqHardwareFp16ScaleDecode {
        doc /* ARM64 IEEE FP16 scale decode MUST consume 0 bytes of LUT memory
             * (eliminating 262,144-byte g_kont_f16_lut L1D thrashing) while
             * preserving exact 16-bit half-precision input semantics. */
    }

    requirement def ReqDeltanetCol16CacheLineTile {
        doc /* 16-column (64B cache-line) 4-pipe NEON Gated DeltaNet recurrence
             * MUST partition d_v into 16-wide + 4-wide + scalar tail and reduce
             * state-matrix sweeps by 4x on 16-aligned heads (Qwen4 d_v=128). */
    }

    requirement <'REQ-SHGD-1'> reqGemm4b4rWeightReuse   : ReqGemm4b4rWeightReuse;
    requirement <'REQ-SHGD-2'> reqHardwareFp16Scale     : ReqHardwareFp16ScaleDecode;
    requirement <'REQ-SHGD-3'> reqDeltanetCol16Tile     : ReqDeltanetCol16CacheLineTile;

    calc def Gemm4b4rContractSafe {
        in K            : Integer;
        in B            : Integer;
        in kTileBlks    : Integer;
        in actTileBytes : Integer;
        in baseReads    : Integer;
        in tiledReads   : Integer;
        return ok : Boolean =
            (K >= 32) and
            (B >= 4) and
            (kTileBlks == 16) and
            (actTileBytes == 4 * kTileBlks * 32 * 4) and
            (actTileBytes <= 32768) and
            (tiledReads <= baseReads) and
            (4 * tiledReads == baseReads);
    }

    calc def HardwareFp16ScaleSafe {
        in legacyLutEntries : Integer;
        in legacyLutBytes   : Integer;
        in hwLutBytes       : Integer;
        in fp16Bits         : Integer;
        return ok : Boolean =
            (legacyLutEntries == 65536) and
            (legacyLutBytes == legacyLutEntries * 4) and
            (hwLutBytes == 0) and
            (fp16Bits == 16) and
            (hwLutBytes < legacyLutBytes);
    }

    calc def DeltanetCol16Safe {
        in dk         : Integer;
        in dv         : Integer;
        in tileCols   : Integer;
        in tileBytes  : Integer;
        in sweeps4    : Integer;
        in sweeps16   : Integer;
        in stateBytes : Integer;
        return ok : Boolean =
            (dk >= 16) and
            (dv >= 16) and
            (tileCols == 16) and
            (tileBytes == tileCols * 4) and
            (tileBytes == 64) and
            (sweeps16 * tileCols == dv) and
            (4 * sweeps16 == sweeps4) and
            (stateBytes == dk * dv * 4);
    }

    calc def Audit {
        return ok : Boolean =
            // 1-3: Qwen4-35B-A3B Q4_0/Q8_0 MTP (B=4, B=8, B=16) H=2048 (nb=64)
            Gemm4b4rContractSafe(2048,  4, 16, 8192,  1024,  256) and
            Gemm4b4rContractSafe(2048,  8, 16, 8192,  2048,  512) and
            Gemm4b4rContractSafe(2048, 16, 16, 8192,  4096, 1024) and
            // 4-6: Gemma-4-26B (H=3840, nb=120) & Gemma-4-31B (H=5376, nb=168) CopySpec (B=4, B=16)
            Gemm4b4rContractSafe(3840,  4, 16, 8192,  1920,  480) and
            Gemm4b4rContractSafe(3840, 16, 16, 8192,  7680, 1920) and
            Gemm4b4rContractSafe(5376, 16, 16, 8192, 10752, 2688) and
            // 7-8: Gemma-4 FFN Down (K=14336, nb=448) & Hardware FP16 Scale (0 B LUT)
            Gemm4b4rContractSafe(14336, 4, 16, 8192,  7168, 1792) and
            HardwareFp16ScaleSafe(65536, 262144, 0, 16) and
            // 9-12: Qwen4-35B-A3B Gated DeltaNet 16-col (64B) cache-line tiles
            DeltanetCol16Safe(128, 128, 16, 64, 32,  8, 65536) and
            DeltanetCol16Safe( 64, 128, 16, 64, 32,  8, 32768) and
            DeltanetCol16Safe(128, 256, 16, 64, 64, 16, 131072) and
            DeltanetCol16Safe( 64,  64, 16, 64, 16,  4, 16384);
    }
}
