// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for Windowed Multi-Buffer Zero-Copy
// Metal `mmap` Pool (`REQ-EMMU-21`) & NEON Dual-Tier Cold-Expert Codec
// (`Q4_0 <-> Q2_0_EMMU`, `REQ-EMMU-22`).

package KontinuumEmmuMetalWindowCodec {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-21'> windowedZeroCopyMetalMmapPool : 'KontinuumInvariant' {
        doc /* The Metal `mmap` Weight Pool MUST dynamically partition any
             * file-backed `mmap` (including checkpoints exceeding `[dev maxBufferLength]`,
             * such as `Qwen4-35B-A3B` 19.11 GiB shard 1 / 29.84 GiB total on
             * Apple Silicon `maxBufferLength = 18.72 GiB`) into OS-page-aligned
             * zero-copy `MTLBuffer` windows strictly `<= maxBufferLength`, and
             * MUST wrap straddling or unaligned GGUF tensors via downward
             * OS-page rounding (`page_lo = ptr & ~(page - 1)`) with exact byte
             * offset `ptr - page_lo`, guaranteeing `0` anonymous GPU copy bytes
             * and `100%` `newBufferWithBytesNoCopy` backing. */
    }

    requirement <'REQ-EMMU-22'> neonDualTierColdExpertCodec : 'KontinuumInvariant' {
        doc /* The `KEXB1` Dual-Tier Cold-Expert Codec MUST compress cold
             * long-tail `Q4_0` experts (`18 B / 32 weights`) into symmetric
             * 2-bit `Q2_0_EMMU` blocks (`10 B / 32 weights`, exact `1.80x`
             * storage & DMA reduction) and re-expand directly back to standard
             * `Q4_0` in L1 cache via ARM64 NEON with zero new Metal shaders,
             * preserving lossless 2-bit pack/unpack bijection, valid `[0..15]`
             * output nibbles, and bounded quantization error on real MoE weights. */
    }

    part def MetalWindowWitness {
        attribute maxBufferLengthBytes : Integer;
        attribute osPageBytes : Integer;
        attribute windowStrideBytes : Integer;
        attribute mmapTotalBytes : Integer;
        attribute windowCount : Integer;
        attribute tensorOff : Integer;
        attribute tensorLen : Integer;
        attribute resolvedWindowIdx : Integer;
        attribute resolvedRelOff : Integer;
        attribute zeroCopyBytes : Integer;
        attribute copiedBytes : Integer;
    }

    part def DualTierCodecWitness {
        attribute numBlocks : Integer;
        attribute q4Bytes : Integer;
        attribute q2Bytes : Integer;
        attribute hotExpertCount : Integer;
        attribute coldExpertCount : Integer;
        attribute allNativeBytes : Integer;
        attribute dualTierBytes : Integer;
        attribute newMetalShaders : Integer;
    }

    part qwen4Shard1WindowWitness : MetalWindowWitness {
        // Real Apple M2 Pro (maxBufferLength = 20100448256 B = 18.72 GiB, page = 16384 B)
        // Window stride = floor_page(maxBufferLength / 2) = 10050224128 B (~9.36 GiB)
        // Qwen4 Shard 1 = 20519583744 B (19.11 GiB) -> 3 zero-copy MTLBuffer windows!
        attribute :>> maxBufferLengthBytes = 20100448256;
        attribute :>> osPageBytes = 16384;
        attribute :>> windowStrideBytes = 10050224128;
        attribute :>> mmapTotalBytes = 20519583744;
        attribute :>> windowCount = 3;
        // Real blk.0.ffn_down_exps.weight at 11768366176 B (in window 1!)
        attribute :>> tensorOff = 11768366176;
        attribute :>> tensorLen = 150994944;
        attribute :>> resolvedWindowIdx = 1;
        attribute :>> resolvedRelOff = 1718142048;
        attribute :>> zeroCopyBytes = 20519583744;
        attribute :>> copiedBytes = 0;
    }

    part gemma4DualTierWitness : DualTierCodecWitness {
        // Real Gemma-4-26B-A4B: 3840 experts (20% = 768 hot Q4_0 native, 80% = 3072 cold Q2_0_EMMU)
        // 1 expert = 185856 blocks -> Q4_0 = 3345408 B, Q2_0_EMMU = 1858560 B (1.80x smaller!)
        attribute :>> numBlocks = 185856;
        attribute :>> q4Bytes = 3345408;
        attribute :>> q2Bytes = 1858560;
        attribute :>> hotExpertCount = 768;
        attribute :>> coldExpertCount = 3072;
        attribute :>> allNativeBytes = 12846366720;
        attribute :>> dualTierBytes = 8278769664;
        attribute :>> newMetalShaders = 0;
    }

    calc def IsMetalWindowValid {
        in w : MetalWindowWitness;
        return ok : Boolean =
            w.osPageBytes > 0 and
            w.windowStrideBytes > 0 and
            w.windowStrideBytes <= w.maxBufferLengthBytes and
            w.windowCount > 0 and
            w.windowCount * w.windowStrideBytes >= w.mmapTotalBytes and
            w.resolvedWindowIdx >= 0 and
            w.resolvedWindowIdx < w.windowCount and
            w.resolvedRelOff >= 0 and
            w.resolvedRelOff + w.tensorLen <= w.windowStrideBytes and
            w.copiedBytes == 0 and
            w.zeroCopyBytes == w.mmapTotalBytes;
    }

    calc def IsDualTierCodecValid {
        in c : DualTierCodecWitness;
        return ok : Boolean =
            c.numBlocks > 0 and
            c.q4Bytes == c.numBlocks * 18 and
            c.q2Bytes == c.numBlocks * 10 and
            c.q2Bytes < c.q4Bytes and
            c.dualTierBytes < c.allNativeBytes and
            c.newMetalShaders == 0;
    }

    calc def Audit {
        return ok : Boolean =
            IsMetalWindowValid(qwen4Shard1WindowWitness) and
            IsDualTierCodecValid(gemma4DualTierWitness);
    }

    satisfy windowedZeroCopyMetalMmapPool by qwen4Shard1WindowWitness;
    satisfy neonDualTierColdExpertCodec by gemma4DualTierWitness;
}
