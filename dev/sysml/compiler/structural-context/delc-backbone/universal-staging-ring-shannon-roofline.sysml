// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Layer-4 32 MiB Universal Staging Ring, Shannon First Law x Roofline Compression & Thin C ABI

package KontinuumUniversalStagingRingShannonRoofline {
    private import ScalarValues::*;

    requirement def <'REQ-USRF-1'> ShannonRooflineStagingCompressionRequirement {
        doc /* Roofline x Shannon First Law (Source Coding Theorem) Fabric Amplification:
             * (1) Every cross-process / cross-node transfer over the Layer-4 Universal Staging Ring
             *     MUST transmit Shannon-source-coded minimal sufficient statistics (wireBits >= H(X))
             *     rather than raw uncompressed KV tensors, preserving wireBytes <= rawBytes and
             *     driving effective semantic arithmetic intensity past the physical NIC Roofline ridge;
             * (2) The staging arena MUST be statically partitioned into 32 MiB (0x2000000 bytes)
             *     across 4 fixed-length bucket classes (4 KiB, 64 KiB, 1 MiB, 2 x 8 MiB Ping-Pong)
             *     with 64-byte SIMD-aligned idempotent capsule headers (`k_capsule_hdr_t`) and
             *     128-byte cache-line-isolated descriptors, keeping main EMUU KV pools 0-pinned;
             * (3) The shared control block MUST store strictly relative offsets (zero raw virtual
             *     pointers in MAP_SHARED memory) and MUST be generated from a single compile-time
             *     `compiler/abi` CST specification with thin blind actuator confinement in `csrc/`. */
    }

    requirement def <'REQ-USRF-2'> PerBucketBitmapAndPingPongSigkillRequirement {
        doc /* Per-Bucket Free-Slot Conservation & Bucket-3 Ping-Pong SIGKILL Crash-Atomicity:
             * (1) Every bucket class MUST allocate and release slots through an independent
             *     per-bucket free-slot bitmap rather than `sq_tail mod K`, eliminating in-flight
             *     DMA overwrite aliasing on Bucket 2 (1 MiB) and Bucket 3 (8 MiB);
             * (2) Bucket 3 MUST use double-buffered Ping-Pong (2 x 8 MiB) publication with atomic
             *     release flip of `last_committed_slot`, guaranteeing that an arbitrary `SIGKILL`
             *     mid-copy leaves at least one intact FNV-1a/CRC32C-verified SigmaCut capsule
             *     available for peer hot takeover with zero torn reads. */
    }

    requirement def <'REQ-USRF-3'> DualBlindEdgeAndEmmuKvCodecRequirement {
        doc /* Dual-Blind-Edge FFI Ceiling, EMUU-KV StagingKvCodec Monotonicity & Chained-WR Coalescing:
             * (1) Native C11 hardware edges MUST remain strictly partitioned into two header-only
             *     blind actuators (`csrc/` has 0 `.c` files, `ffi-gpu-device.ss <= 13`,
             *     `ffi-interconnect.ss <= 7`, zero protocol/routing/Shannon/Law-3 logic in C);
             * (2) Real Shannon-stratified KV wire compression MUST live strictly under
             *     `runtime/emmu-kv/staging-kv-codec.ss` (`Runtime.EmmuKv`, `StagingKvCodec.`),
             *     preserving bit-exact non-downgradable `Audit0ULP` (`audit0UlpDowngrades == 0`)
             *     and unconditional monotonicity `PTQ1 <= MXFP4 <= Q8_0 <= Audit0ULP` across all
             *     payload lengths with zero hot-path heap allocation;
             * (3) Hardware doorbell amortization MUST coalesce up to 32 chained WRs into 1 MMIO
             *     doorbell (`1 <= batchSize <= 32`, `mmioDoorbells <= wrsPosted`). */
    }

    requirement <'REQ-USRF-1'> reqUsrf1 : ShannonRooflineStagingCompressionRequirement;
    requirement <'REQ-USRF-2'> reqUsrf2 : PerBucketBitmapAndPingPongSigkillRequirement;
    requirement <'REQ-USRF-3'> reqUsrf3 : DualBlindEdgeAndEmmuKvCodecRequirement;

    calc def UniversalStagingRingShannonSafe {
        in arenaBytes : Integer;
        in wireBytes : Integer;
        in rawBytes : Integer;
        in entropyFloorBits : Integer;
        in rawPointersInShm : Integer;
        in dmaOverwriteCount : Integer;
        in sigkillTornCount : Integer;
        in gpuFfiOps : Integer;
        in icFfiOps : Integer;
        in cFilesInCsrc : Integer;
        in mmioDoorbells : Integer;
        in wrsPosted : Integer;
        in audit0UlpDowngrades : Integer;
        return ok : Boolean =
            (arenaBytes == 33554432) and
            (wireBytes > 0) and
            (wireBytes <= 8388608) and
            (wireBytes <= rawBytes) and
            (wireBytes * 8 >= entropyFloorBits) and
            (rawPointersInShm == 0) and
            (dmaOverwriteCount == 0) and
            (sigkillTornCount == 0) and
            (gpuFfiOps <= 13) and
            (icFfiOps <= 7) and
            (cFilesInCsrc == 0) and
            (mmioDoorbells <= wrsPosted) and
            (audit0UlpDowngrades == 0);
    }

    calc def Audit {
        attribute pUsrfShannonSafe : Boolean =
            UniversalStagingRingShannonSafe(33554432, 1048576, 8388608, 6291456, 0, 0, 0, 13, 7, 0, 1, 32, 0);
        attribute nUsrfRejectRawPointerOrTornSigkill : Boolean =
            not UniversalStagingRingShannonSafe(33554432, 1048576, 8388608, 6291456, 1, 0, 1, 13, 7, 0, 1, 32, 0);
        attribute nUsrfRejectDmaOverwrite : Boolean =
            not UniversalStagingRingShannonSafe(33554432, 8388608, 8388608, 4194304, 0, 1, 0, 13, 7, 0, 1, 32, 0);
        attribute nUsrfRejectFfiBloatOrAuditDowngrade : Boolean =
            not UniversalStagingRingShannonSafe(33554432, 1048576, 8388608, 6291456, 0, 0, 0, 13, 8, 1, 33, 32, 1);
        return passed : Boolean =
            pUsrfShannonSafe and
            nUsrfRejectRawPointerOrTornSigkill and
            nUsrfRejectDmaOverwrite and
            nUsrfRejectFfiBloatOrAuditDowngrade;
    }
}
