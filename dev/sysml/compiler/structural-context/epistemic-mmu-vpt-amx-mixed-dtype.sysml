// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-30: Open-Dtype GPU VPT Direct On-Chip Mixed-Precision Decoding (Q4_0 + Q2_0_EMMU)
//   - REQ-EMMU-31: Apple Silicon Metal 3 simdgroup_matrix AMX Tile-Shared Multi-Strata MoE Dispatch

package KontinuumEmmuVptAmxMixedDtype {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-30'> openDtypeDirectGpuMixedPrecision : 'KontinuumInvariant' {
        doc /* The Plane-3 GPU Expert VPT MUST carry per-tensor open dtype tags
             * inside `kont_gpu_expert_pte_t.dtype_flags` (`0 = Q4_0` at 18 B per
             * 32 weights, `1 = Q2_0_EMMU` at 10 B per 32 weights, extensible to
             * future formats), MUST verify that every staged PTE byte length
             * covers `rows * (cols / 32) * block_bytes(dtype)` within its active
             * physical stratum, and MUST allow Metal 3 shaders to decode compact
             * `Q2_0_EMMU` experts directly on-chip with zero CPU re-expansion
             * copy and 1.80x lower DRAM traffic. */
    }

    requirement <'REQ-EMMU-31'> metal3SimdgroupAmxTileSharedMoe : 'KontinuumInvariant' {
        doc /* The Plane-3 Metal 3 VPT MoE actuator MUST cooperatively stage
             * routed token activations into threadgroup SRAM (`X_tile`), dequant
             * heterogeneous per-PTE weight blocks (`Q4_0` or `Q2_0_EMMU`) into
             * 8x8 tile scratch, and execute hardware `simdgroup_matrix<float,8,8>`
             * AMX multiply-accumulate across coalesced token groups while
             * preserving canonical ascending k=0..K-1 reduction and 0-ULP
             * equivalence across live cross-stratum migrations. */
    }

    part def MixedDtypePteWitness {
        attribute rows : Integer;
        attribute cols : Integer;
        attribute dtypeCode : Integer;
        attribute blockBytes : Integer;
        attribute expectedBytes : Integer;
        attribute declaredBytes : Integer;
        attribute cpuReexpandBytes : Integer;
        attribute admitted : Boolean;
    }

    part def AmxTileWitness {
        attribute tileM : Integer;
        attribute tileN : Integer;
        attribute tileK : Integer;
        attribute groupTokens : Integer;
        attribute hiddenDim : Integer;
        attribute ffnDim : Integer;
        attribute simdgroupsPerTg : Integer;
        attribute tileValid : Boolean;
    }

    part q4NativePteWitness : MixedDtypePteWitness {
        // Gemma-4 Layer 0 Q4_0 half-gate: 704 x (2816/32) x 18 = 1,115,136 B
        attribute :>> rows = 704;
        attribute :>> cols = 2816;
        attribute :>> dtypeCode = 0;
        attribute :>> blockBytes = 18;
        attribute :>> expectedBytes = 1115136;
        attribute :>> declaredBytes = 1115136;
        attribute :>> cpuReexpandBytes = 0;
        attribute :>> admitted = true;
    }

    part q2DirectOnChipWitness : MixedDtypePteWitness {
        // Gemma-4 Layer 0 Q2_0_EMMU half-gate: 704 x (2816/32) x 10 = 619,520 B (1.80x smaller, 0 B CPU copy!)
        attribute :>> rows = 704;
        attribute :>> cols = 2816;
        attribute :>> dtypeCode = 1;
        attribute :>> blockBytes = 10;
        attribute :>> expectedBytes = 619520;
        attribute :>> declaredBytes = 619520;
        attribute :>> cpuReexpandBytes = 0;
        attribute :>> admitted = true;
    }

    part q2TruncatedRejectedWitness : MixedDtypePteWitness {
        attribute :>> rows = 704;
        attribute :>> cols = 2816;
        attribute :>> dtypeCode = 1;
        attribute :>> blockBytes = 10;
        attribute :>> expectedBytes = 619520;
        attribute :>> declaredBytes = 500000;
        attribute :>> cpuReexpandBytes = 0;
        attribute :>> admitted = false;
    }

    part amxNominalTile : AmxTileWitness {
        // 8x8 AMX tiles, 4 simdgroups/TG = 32 rows/TG, K-step = 32 (1 quant block), B_grp <= 8
        attribute :>> tileM = 8;
        attribute :>> tileN = 32;
        attribute :>> tileK = 32;
        attribute :>> groupTokens = 8;
        attribute :>> hiddenDim = 2816;
        attribute :>> ffnDim = 704;
        attribute :>> simdgroupsPerTg = 4;
        attribute :>> tileValid = true;
    }

    part amxRejectedGroupOverflow : AmxTileWitness {
        attribute :>> tileM = 8;
        attribute :>> tileN = 32;
        attribute :>> tileK = 32;
        attribute :>> groupTokens = 12;
        attribute :>> hiddenDim = 2816;
        attribute :>> ffnDim = 704;
        attribute :>> simdgroupsPerTg = 4;
        attribute :>> tileValid = false;
    }

    calc def DtypeBytesAdmitted {
        in w : MixedDtypePteWitness;
        return ok : Boolean =
            ((w.dtypeCode == 0 and w.blockBytes == 18) or
             (w.dtypeCode == 1 and w.blockBytes == 10)) and
            (w.rows > 0) and
            (w.cols > 0) and
            ((w.cols % 32) == 0) and
            (w.expectedBytes == (w.rows * (w.cols / 32) * w.blockBytes)) and
            (w.declaredBytes >= w.expectedBytes) and
            (w.cpuReexpandBytes == 0);
    }

    calc def AmxTileGeometryValid {
        in w : AmxTileWitness;
        return ok : Boolean =
            (w.tileM == 8) and
            (w.tileK == 32) and
            (w.tileN == (w.simdgroupsPerTg * 8)) and
            (w.groupTokens >= 1) and
            (w.groupTokens <= w.tileM) and
            ((w.hiddenDim % w.tileK) == 0) and
            ((w.ffnDim % w.tileK) == 0);
    }

    calc def Audit {
        return ok : Boolean =
            (DtypeBytesAdmitted(q4NativePteWitness) == q4NativePteWitness.admitted) and
            (DtypeBytesAdmitted(q2DirectOnChipWitness) == q2DirectOnChipWitness.admitted) and
            (DtypeBytesAdmitted(q2TruncatedRejectedWitness) == q2TruncatedRejectedWitness.admitted) and
            (AmxTileGeometryValid(amxNominalTile) == amxNominalTile.tileValid) and
            (AmxTileGeometryValid(amxRejectedGroupOverflow) == amxRejectedGroupOverflow.tileValid) and
            ((q4NativePteWitness.expectedBytes * 10) == (q2DirectOnChipWitness.expectedBytes * 18));
    }
}
