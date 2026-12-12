// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-36: Apple Silicon 256-Thread (8-SG 4M x 2N 2D-Mesh) M64 x N32 x K64
//                  AMX Super-Wave & Bit-Exact FP16 Intermediate Activation Fabric
//   - REQ-EMMU-37: GPU-Resident Lock-Free Multi-Layer Wave Coalescer & Hardware
//                  Indirect Dispatch (Zero Host CPU Routing Round-Trip)

package KontinuumEmmuMesh2dGpuIndirect {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-36'> appleSilicon256Thread2dMeshAndFp16Mid : 'KontinuumInvariant' {
        doc /* The macOS Apple Silicon platform layer (`csrc/include/platform/apple_silicon.h`
             * and `profiles/platforms/macos-apple-silicon.ss`) MUST own the 256-thread
             * (8-SG 4M x 2N 2D-Mesh) `M64 x N32 x K64` super-wave contract (`gu` SRAM
             * `18,944 B <= 32,768 B`, `dn` SRAM `14,080 B * 2 <= 32,768 B` for 512
             * resident threads/core, zero-extra-SRAM in-place FP32 output staging, and
             * bit-exact FP16 intermediate `mid` activation transport), while core VPT
             * headers remain 100% platform-neutral. */
    }

    requirement <'REQ-EMMU-37'> gpuResidentCoalescerAndIndirectDispatch : 'KontinuumInvariant' {
        doc /* The GPU VPT MoE actuator MUST provide a GPU-resident lock-free multi-layer
             * wave coalescer (`kont_msl_vpt_gpu_coalesce_groups`) that computes per-expert
             * histograms, prefix sums, sorted `(tok, bk)` tables, and hardware
             * `MTLDispatchThreadgroupsIndirectArguments` completely on GPU with zero
             * host CPU inspection of `expert_ids`, guarded fail-closed by the
             * platform-neutral worst-case group-count upper bound
             * `min(n_experts, B*K) + (B*K)/cap <= max_groups`. */
    }

    part def Mesh2dTileWitness {
        attribute sgCount : Integer;
        attribute tileM : Integer;
        attribute tileN : Integer;
        attribute tileK : Integer;
        attribute guSramBytes : Integer;
        attribute dnSramBytes : Integer;
        attribute coreSramBytes : Integer;
        attribute xTileBytes : Integer;
        attribute wTileBytes : Integer;
        attribute fullOutBytes : Integer;
        attribute valid : Boolean;
    }

    part def IndirectCoalescerWitness {
        attribute nExperts : Integer;
        attribute batchTokens : Integer;
        attribute topK : Integer;
        attribute groupCap : Integer;
        attribute maxGroups : Integer;
        attribute maxPairs : Integer;
        attribute worstGroups : Integer;
        attribute admitted : Boolean;
    }

    part apple8Mesh2dM64 : Mesh2dTileWitness {
        attribute :>> sgCount = 8;
        attribute :>> tileM = 64;
        attribute :>> tileN = 32;
        attribute :>> tileK = 64;
        attribute :>> guSramBytes = 18944;
        attribute :>> dnSramBytes = 14080;
        attribute :>> coreSramBytes = 32768;
        attribute :>> xTileBytes = 9216;
        attribute :>> wTileBytes = 4608;
        attribute :>> fullOutBytes = 8192;
        attribute :>> valid = true;
    }

    part qwen4IndirectB64 : IndirectCoalescerWitness {
        // E=256, B=64, K=8 => pairs=512, cap=64 => worst = 256 + 8 = 264 <= 512
        attribute :>> nExperts = 256;
        attribute :>> batchTokens = 64;
        attribute :>> topK = 8;
        attribute :>> groupCap = 64;
        attribute :>> maxGroups = 512;
        attribute :>> maxPairs = 4096;
        attribute :>> worstGroups = 264;
        attribute :>> admitted = true;
    }

    part gemma4IndirectB64 : IndirectCoalescerWitness {
        // E=128, B=64, K=8 => pairs=512, cap=64 => worst = 128 + 8 = 136 <= 512
        attribute :>> nExperts = 128;
        attribute :>> batchTokens = 64;
        attribute :>> topK = 8;
        attribute :>> groupCap = 64;
        attribute :>> maxGroups = 512;
        attribute :>> maxPairs = 4096;
        attribute :>> worstGroups = 136;
        attribute :>> admitted = true;
    }

    part overflowGroupsRejected : IndirectCoalescerWitness {
        // E=512, B=64, K=8 => pairs=512, cap=64 => worst = 512 + 8 = 520 > 512 (REJECT!)
        attribute :>> nExperts = 512;
        attribute :>> batchTokens = 64;
        attribute :>> topK = 8;
        attribute :>> groupCap = 64;
        attribute :>> maxGroups = 512;
        attribute :>> maxPairs = 4096;
        attribute :>> worstGroups = 520;
        attribute :>> admitted = false;
    }

    calc def Mesh2dValid {
        in m : Mesh2dTileWitness;
        return ok : Boolean =
            (m.sgCount == 8
             and m.tileM == 64 and m.tileN == 32 and m.tileK == 64
             and m.guSramBytes <= m.coreSramBytes
             and m.dnSramBytes * 2 <= m.coreSramBytes
             and m.xTileBytes >= m.fullOutBytes
             and m.wTileBytes * 2 >= m.fullOutBytes) == m.valid;
    }

    calc def IndirectValid {
        in w : IndirectCoalescerWitness;
        return ok : Boolean =
            (w.nExperts <= w.maxGroups
             and (w.batchTokens * w.topK) <= w.maxPairs
             and w.worstGroups <= w.maxGroups) == w.admitted;
    }

    calc def Audit {
        return ok : Boolean =
            Mesh2dValid(apple8Mesh2dM64)
            and IndirectValid(qwen4IndirectB64)
            and IndirectValid(gemma4IndirectB64)
            and IndirectValid(overflowGroupsRejected);
    }
}
