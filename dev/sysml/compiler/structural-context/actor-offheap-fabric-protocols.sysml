// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for Kontinuum's Zero-Copy Off-Heap
// Actor Transport Fabric, Single-Image OpenSSL 3 ABI Provenance, RFC 5869
// HKDF-SHA256 Session Negotiation, and Persistent Multi-Core Batch Audit0ULP
// (authoritatively specified in ADR-0075 and cross-referenced in ADR-0073 §3.10).
//
// Grounds directly in machine-checked proofs (0 sorryAx, -DwarningAsError=true):
//   - dev/proofs/lean/ActorFastRpcAndShmArenaSafety.lean (10/10)
//   - dev/proofs/lean/ActorShmHandoffAndSimdDigestSafety.lean (8/8)
//   - dev/proofs/lean/ActorOffheapBioAndShmBatchSafety.lean (12/12)
//   - dev/proofs/lean/ActorOffheapSessionAndParallelAuditSafety.lean (10/10)
//   - dev/proofs/lean/ActorWorkStealAndMerkleKvSafety.lean (10/10)
//   - dev/proofs/cbmc/shm-slab-ring-c11/harness.c (0/907, 5/5 mutants)
//   - dev/proofs/cbmc/shm-offheap-io-c11/harness.c (0/137, 8/8 mutants)
//   - dev/proofs/cbmc/offheap-session-and-par-batch-c11/harness.c (0/59, 7/7 mutants)
//   - dev/proofs/cbmc/merkle-kv-and-worksteal-c11/harness.c (0/487, 7/7 mutants + Z3)
//
// Total witnesses: 10 admitted + 16 rejected = 26 mechanized witnesses.
//
// Validate via:
//   sysml -strict -no-record-cache -validate \
//     -calc 'KontinuumActorOffheapFabricProtocols::Audit()' \
//     project.sysml dev/sysml/compiler/structural-context/actor-offheap-fabric-protocols.sysml
package KontinuumActorOffheapFabricProtocols {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    // =========================================================================
    // Traceable Architecture Requirements (REQ-AOFP-1 .. REQ-AOFP-10)
    // =========================================================================

    requirement <'REQ-AOFP-1'> threeWayDisjointWireHeader : 'KontinuumInvariant' {
        doc /* The 4-byte big-endian wire frame header MUST partition payload kinds
             * via disjoint top 2 bits: `00` = generic :std/actor envelope,
             * `01` (Bit-30, 0x40000000) = typed zero-serde Fast-RPC (opcodes 1..12),
             * `10` (Bit-31, 0x80000000) = raw KV slab payload. Frame body length
             * MUST remain strictly below 16 MiB (16777216 B). */
    }

    requirement <'REQ-AOFP-2'> batchedShmDescriptorWireAndRollback : 'KontinuumInvariant' {
        doc /* Bit-30 opcode 10 (`SHM_SLAB_DESC_BATCH`) packs 1 <= k <= 256 slots into
             * `10 + 28*k` payload bytes (strictly smaller than `k * 54` single frames
             * for all k >= 2). Partial batch slot acquisition MUST roll back every
             * acquired WRITING slot to FREE with epoch + 1 (zero stuck slots). */
    }

    requirement <'REQ-AOFP-3'> hardwareCrc32cAuditDigest : 'KontinuumInvariant' {
        doc /* Same-host MAP_SHARED rings (KONT_SHM_RING_VERSION = 2) MUST compute
             * 4-lane cacheline-unrolled hardware Castagnoli CRC32C-64 digests
             * bit-identical to the scalar reference (zero legacy FNV-1a path on SHM)
             * and fail-closed reject + recycle any slot with a digest mismatch. */
    }

    requirement <'REQ-AOFP-4'> unifiedFourDomainQsbr : 'KontinuumInvariant' {
        doc /* An off-heap shared-memory slot retired at `retireEpoch` may be recycled
             * ONLY when ALL four concurrency domains clear strict inequalities:
             * `cpuSafeEpoch > retireEpoch`, `gpuFenceEpoch > retireEpoch`,
             * `minParkedEpoch > retireEpoch`, and `shmPins == 0`. */
    }

    requirement <'REQ-AOFP-5'> offheapStripedAeadDataPlane : 'KontinuumInvariant' {
        doc /* Cross-host bulk KV and ADR-0074 expert transfers over C11 pthread TCP
             * lanes (`offheap-data-lane.ss`) MUST expose 0 bytes to the Gambit GC
             * heap, pack globally injective 96-bit GCM nonces `[lane:16|dir:16|seq:64]`,
             * enforce strict monotonic per-lane sequence acceptance, abort WRITING
             * slots on any auth/digest failure, unconditionally release TX pins, and
             * handle POSIX.1-2008 EINTR on `connect()` via poll(POLLOUT)+SO_ERROR. */
    }

    requirement <'REQ-AOFP-6'> isolatedOpenSsl3AbiProvenance : 'KontinuumInvariant' {
        doc /* Runtime dynamic loading of AES-256-GCM (`shm_evp_loader.h`) MUST NOT
             * use flat global `dlsym(RTLD_DEFAULT, ...)` (prevents macOS dyld split-
             * brain binding `libboringssl.dylib` or LibreSSL `libcrypto.46.dylib`).
             * Admission MUST verify explicit RTLD_NOW|RTLD_LOCAL handle, OpenSSL 3
             * version >= 0x30000000, `"OpenSSL 3."` banner, absence of
             * `BORINGSSL_self_test`, uniform non-zero `dladdr.dli_fbase` across all
             * 12 symbols, NIST SP 800-38D TC14 KAT + flipped-tag reject, and zero
             * EVP initialization on raw (`require_aead == false`) RX lanes. */
    }

    requirement <'REQ-AOFP-7'> hkdfSessionAndThreeTierPriority : 'KontinuumInvariant' {
        doc /* Lane-0 Bit-30 opcode 11 (`OFFHEAP_LANE_HELLO`) MUST derive ephemeral
             * 32-byte AES-256-GCM keys via RFC 5869 HKDF-SHA256 with length-prefixed
             * `(clientDid, serverDid)` context, enforce strict monotonic rekey epochs
             * (`cand > cur and cand < UINT64_MAX`), prioritize `SHM > H8 AEAD > Bit-31`,
             * forbid plaintext downgrade when `requireAead == true`, and keep single
             * cross-host slabs < 16 KiB on pooled Bit-31 mTLS (anti-negative-ROI). */
    }

    requirement <'REQ-AOFP-8'> multiCoreParallelBatchPool : 'KontinuumInvariant' {
        doc /* Persistent multi-core C11 batch workers (`shm_batch_ops.c`) MUST fan out
             * only when `count >= 2 and workers >= 2 and count*byteLen >= 1 MiB`,
             * partition `[0, count)` contiguously with zero gaps and zero overlaps,
             * yield bit-exact digest parity against serial execution, and expose
             * zero-GC raw address copy helpers (`0 B` Gambit heap). */
    }

    requirement <'REQ-AOFP-9'> dynamicWorkStealingBatchGovernor : 'KontinuumInvariant' {
        doc /* To prevent OS-preemption straggler inversion under host contention
             * (Lever H13a), `shm_batch_ops.c` MUST dispatch via a lock-free atomic
             * monotonic cursor (`_Atomic uint32_t next_idx`, `chunk = 2` if `count >= 64`
             * else `1`) claiming disjoint subranges summing exactly to `count` with zero
             * skipped or over-claimed slots, and clamp workers via
             * `kont_oh_par_choose_workers`: `pressure >= 80% -> 1`, `>= 50% -> <= 4`,
             * `count*byteLen < 1 MiB -> 1`. */
    }

    requirement <'REQ-AOFP-10'> causalMerkleKvPrefixDag : 'KontinuumInvariant' {
        doc /* Cross-node KV prefix deduplication (Lever H14a, Bit-30 opcode 12
             * `MERKLE_KV_PROBE`) MUST compute deterministic SHA-256 chains binding
             * `modelDigest`, `quantMode`, per-block `zoneId` (zone-isolated BPE),
             * and 4-lane hardware `CRC32C-64` digests using a uniform 48-byte root
             * probe (`< 512`-token prompts skip network probing), narrow partial
             * divergence monotonically in `O(log M)`, and on bi-temporal retraction
             * truncate the earliest dirty/stale block and ALL downstream causal
             * descendants while leaving immune sibling branches intact. */
    }

    // =========================================================================
    // Executable Contract Definitions & Admission Predicates
    // =========================================================================

    part def WireHeaderContract {
        attribute bit30FlagDisjointFromBit31 : Boolean;
        attribute bit30FlagDisjointFromLen : Boolean;
        attribute opcode : Integer;
        attribute maxOpcode : Integer;
        attribute bodyBytes : Integer;
        attribute maxWireBytes : Integer;
    }

    calc def WireHeaderAdmitted {
        in c : WireHeaderContract;
        return ok : Boolean =
            c.bit30FlagDisjointFromBit31 and
            c.bit30FlagDisjointFromLen and
            (c.opcode >= 1) and
            (c.opcode <= c.maxOpcode) and
            (c.bodyBytes >= 10) and
            (c.bodyBytes < c.maxWireBytes);
    }

    part def BatchedShmDescContract {
        attribute batchCount : Integer;
        attribute maxBatchCount : Integer;
        attribute batchPayloadBytes : Integer;
        attribute singleFrameBytes : Integer;
        attribute rolledBackWritingStuck : Integer;
        attribute leakedPins : Integer;
    }

    calc def BatchedShmDescAdmitted {
        in c : BatchedShmDescContract;
        return ok : Boolean =
            (c.batchCount >= 1) and
            (c.batchCount <= c.maxBatchCount) and
            (c.batchPayloadBytes == 10 + c.batchCount * 28) and
            ((c.batchCount < 2) or ((14 + c.batchPayloadBytes) < (c.batchCount * c.singleFrameBytes))) and
            (c.rolledBackWritingStuck == 0) and
            (c.leakedPins == 0);
    }

    part def SimdDigestContract {
        attribute ringVersion : Integer;
        attribute hwScalarBitExact : Boolean;
        attribute legacyFnv1aRemoved : Boolean;
        attribute tamperedSlotSealed : Boolean;
        attribute leakedPinsOnReject : Integer;
    }

    calc def SimdDigestAdmitted {
        in c : SimdDigestContract;
        return ok : Boolean =
            (c.ringVersion == 2) and
            c.hwScalarBitExact and
            c.legacyFnv1aRemoved and
            (not c.tamperedSlotSealed) and
            (c.leakedPinsOnReject == 0);
    }

    part def FourDomainQsbrContract {
        attribute retireEpoch : Integer;
        attribute cpuSafeEpoch : Integer;
        attribute gpuFenceEpoch : Integer;
        attribute minParkedEpoch : Integer;
        attribute shmPins : Integer;
        attribute reclaimed : Boolean;
    }

    calc def FourDomainQsbrAdmitted {
        in c : FourDomainQsbrContract;
        return ok : Boolean =
            (not c.reclaimed) or
            ((c.cpuSafeEpoch > c.retireEpoch) and
             (c.gpuFenceEpoch > c.retireEpoch) and
             (c.minParkedEpoch > c.retireEpoch) and
             (c.shmPins == 0));
    }

    part def OffheapAeadLaneContract {
        attribute schemeGcHeapBytes : Integer;
        attribute nonceInjective96Bit : Boolean;
        attribute strictMonotonicSeq : Boolean;
        attribute badTagSealed : Boolean;
        attribute txPinReleasedOnError : Boolean;
        attribute connectHandlesEintr : Boolean;
    }

    calc def OffheapAeadLaneAdmitted {
        in c : OffheapAeadLaneContract;
        return ok : Boolean =
            (c.schemeGcHeapBytes == 0) and
            c.nonceInjective96Bit and
            c.strictMonotonicSeq and
            (not c.badTagSealed) and
            c.txPinReleasedOnError and
            c.connectHandlesEintr;
    }

    part def EvpAbiProvenanceContract {
        attribute usedFlatRtldDefault : Boolean;
        attribute versionNum : Integer;
        attribute minOpenSsl3Version : Integer;
        attribute hasBoringSslSym : Boolean;
        attribute hasOpenSsl3Banner : Boolean;
        attribute allTwelveSymsSameBase : Boolean;
        attribute baseAddrNonZero : Boolean;
        attribute katEncDecOk : Boolean;
        attribute katBadTagRejected : Boolean;
        attribute rawModeTouchedEvp : Boolean;
        attribute requireAead : Boolean;
        attribute admitted : Boolean;
    }

    calc def EvpAbiProvenanceAdmitted {
        in c : EvpAbiProvenanceContract;
        return ok : Boolean =
            ((not c.requireAead) implies (not c.rawModeTouchedEvp)) and
            (c.admitted implies
                ((not c.usedFlatRtldDefault) and
                 (c.versionNum >= c.minOpenSsl3Version) and
                 (not c.hasBoringSslSym) and
                 c.hasOpenSsl3Banner and
                 c.allTwelveSymsSameBase and
                 c.baseAddrNonZero and
                 c.katEncDecOk and
                 c.katBadTagRejected));
    }

    part def HkdfThreeTierContract {
        attribute hkdfRfc5869KatOk : Boolean;
        attribute lengthPrefixedDidInfo : Boolean;
        attribute prevRekeyEpoch : Integer;
        attribute candRekeyEpoch : Integer;
        attribute maxEpochSentinel : Integer;
        attribute requireAead : Boolean;
        attribute shmEligible : Boolean;
        attribute ohAeadEligible : Boolean;
        attribute mtlsEligible : Boolean;
        attribute payloadBytes : Integer;
        attribute slabCount : Integer;
        // 0=rejectNoAead, 1=shmBatch, 2=offheapAead, 3=mtlsBit31, 4=offheapRaw
        attribute selectedTier : Integer;
    }

    calc def HkdfThreeTierAdmitted {
        in c : HkdfThreeTierContract;
        return ok : Boolean =
            c.hkdfRfc5869KatOk and
            c.lengthPrefixedDidInfo and
            (c.candRekeyEpoch > c.prevRekeyEpoch) and
            (c.candRekeyEpoch < c.maxEpochSentinel) and
            (not (c.requireAead and (c.selectedTier == 4))) and
            (c.shmEligible implies (c.selectedTier == 1)) and
            (((not c.shmEligible) and c.ohAeadEligible and
              ((c.payloadBytes >= 16384) or (c.slabCount >= 2)))
                implies (c.selectedTier == 2)) and
            (((not c.shmEligible) and c.mtlsEligible and
              (c.payloadBytes < 16384) and (c.slabCount <= 1))
                implies (c.selectedTier == 3));
    }

    part def ParallelBatchPoolContract {
        attribute count : Integer;
        attribute byteLen : Integer;
        attribute workers : Integer;
        attribute fannedOut : Boolean;
        attribute coveredSlots : Integer;
        attribute gapCount : Integer;
        attribute overlapCount : Integer;
        attribute serialDigestParity : Boolean;
        attribute expertGcHeapBytes : Integer;
    }

    calc def ParallelBatchPoolAdmitted {
        in c : ParallelBatchPoolContract;
        return ok : Boolean =
            (c.fannedOut == ((c.count >= 2) and (c.workers >= 2) and
                             ((c.count * c.byteLen) >= 1048576))) and
            (c.coveredSlots == c.count) and
            (c.gapCount == 0) and
            (c.overlapCount == 0) and
            c.serialDigestParity and
            (c.expertGcHeapBytes == 0);
    }

    part def DynamicWorkStealContract {
        attribute count : Integer;
        attribute byteLen : Integer;
        attribute chunk : Integer;
        attribute pressurePct : Integer;
        attribute maxWorkers : Integer;
        attribute chosenWorkers : Integer;
        attribute claimedSlots : Integer;
        attribute skippedSlots : Integer;
        attribute overclaimedSlots : Integer;
        attribute serialDigestParity : Boolean;
    }

    calc def DynamicWorkStealAdmitted {
        in c : DynamicWorkStealContract;
        return ok : Boolean =
            (c.chunk >= 1) and
            (c.chosenWorkers >= 1) and
            (c.chosenWorkers <= c.maxWorkers) and
            (c.chosenWorkers <= c.count) and
            ((c.pressurePct >= 80) implies (c.chosenWorkers == 1)) and
            ((c.pressurePct >= 50) implies (c.chosenWorkers <= 4)) and
            (((c.count * c.byteLen) < 1048576) implies (c.chosenWorkers == 1)) and
            (c.claimedSlots == c.count) and
            (c.skippedSlots == 0) and
            (c.overclaimedSlots == 0) and
            c.serialDigestParity;
    }

    part def CausalMerkleKvContract {
        attribute promptTokens : Integer;
        attribute minProbeTokens : Integer;
        attribute probeSent : Boolean;
        attribute probeHdrBytes : Integer;
        attribute kvPayloadBytes : Integer;
        attribute zoneIdBound : Boolean;
        attribute modelAndQuantBound : Boolean;
        attribute monotoneDownward : Boolean;
        attribute blockCount : Integer;
        attribute firstDirtyIdx : Integer;
        attribute keptValidLen : Integer;
        attribute keptDirtySuffix : Boolean;
        attribute immuneBranchEvicted : Boolean;
    }

    calc def CausalMerkleKvAdmitted {
        in c : CausalMerkleKvContract;
        return ok : Boolean =
            (c.minProbeTokens == 512) and
            (c.probeSent == (c.promptTokens >= c.minProbeTokens)) and
            (c.probeHdrBytes == 48) and
            (c.probeHdrBytes < c.kvPayloadBytes) and
            c.zoneIdBound and
            c.modelAndQuantBound and
            c.monotoneDownward and
            (c.firstDirtyIdx >= 0) and
            (c.firstDirtyIdx <= c.blockCount) and
            (c.keptValidLen == c.firstDirtyIdx) and
            (not c.keptDirtySuffix) and
            (not c.immuneBranchEvicted);
    }

    // =========================================================================
    // 10 Admitted Positive Witnesses (Exact Landed Production Parameters)
    // =========================================================================

    part admittedWireHeader : WireHeaderContract {
        attribute :>> bit30FlagDisjointFromBit31 = true;
        attribute :>> bit30FlagDisjointFromLen = true;
        attribute :>> opcode = 12;
        attribute :>> maxOpcode = 12;
        attribute :>> bodyBytes = 1819;
        attribute :>> maxWireBytes = 16777216;
    }

    part admittedBatchedShm64 : BatchedShmDescContract {
        attribute :>> batchCount = 64;
        attribute :>> maxBatchCount = 256;
        attribute :>> batchPayloadBytes = 1802; // 10 + 64 * 28 (< 64 * 54 = 3456)
        attribute :>> singleFrameBytes = 54;
        attribute :>> rolledBackWritingStuck = 0;
        attribute :>> leakedPins = 0;
    }

    part admittedCrc32cV2 : SimdDigestContract {
        attribute :>> ringVersion = 2;
        attribute :>> hwScalarBitExact = true;
        attribute :>> legacyFnv1aRemoved = true;
        attribute :>> tamperedSlotSealed = false;
        attribute :>> leakedPinsOnReject = 0;
    }

    part admittedFourDomainQsbr : FourDomainQsbrContract {
        attribute :>> retireEpoch = 41;
        attribute :>> cpuSafeEpoch = 42;
        attribute :>> gpuFenceEpoch = 42;
        attribute :>> minParkedEpoch = 43;
        attribute :>> shmPins = 0;
        attribute :>> reclaimed = true;
    }

    part admittedOffheapAead : OffheapAeadLaneContract {
        attribute :>> schemeGcHeapBytes = 0;
        attribute :>> nonceInjective96Bit = true;
        attribute :>> strictMonotonicSeq = true;
        attribute :>> badTagSealed = false;
        attribute :>> txPinReleasedOnError = true;
        attribute :>> connectHandlesEintr = true;
    }

    part admittedOpenSsl365 : EvpAbiProvenanceContract {
        attribute :>> usedFlatRtldDefault = false;
        attribute :>> versionNum = 811597904;      // 0x30600050 (OpenSSL 3.6.5)
        attribute :>> minOpenSsl3Version = 805306368; // 0x30000000
        attribute :>> hasBoringSslSym = false;
        attribute :>> hasOpenSsl3Banner = true;
        attribute :>> allTwelveSymsSameBase = true;
        attribute :>> baseAddrNonZero = true;
        attribute :>> katEncDecOk = true;
        attribute :>> katBadTagRejected = true;
        attribute :>> rawModeTouchedEvp = false;
        attribute :>> requireAead = true;
        attribute :>> admitted = true;
    }

    part admittedHkdfTier1Bulk : HkdfThreeTierContract {
        attribute :>> hkdfRfc5869KatOk = true;
        attribute :>> lengthPrefixedDidInfo = true;
        attribute :>> prevRekeyEpoch = 1;
        attribute :>> candRekeyEpoch = 2;
        attribute :>> maxEpochSentinel = 1000000000;
        attribute :>> requireAead = true;
        attribute :>> shmEligible = false;
        attribute :>> ohAeadEligible = true;
        attribute :>> mtlsEligible = true;
        attribute :>> payloadBytes = 262144; // 256 KiB >= 16 KiB -> tier 2 (offheapAead)
        attribute :>> slabCount = 1;
        attribute :>> selectedTier = 2;
    }

    part admittedParallelBatch64MiB : ParallelBatchPoolContract {
        attribute :>> count = 256;
        attribute :>> byteLen = 262144;
        attribute :>> workers = 8;
        attribute :>> fannedOut = true;
        attribute :>> coveredSlots = 256;
        attribute :>> gapCount = 0;
        attribute :>> overlapCount = 0;
        attribute :>> serialDigestParity = true;
        attribute :>> expertGcHeapBytes = 0;
    }

    // =========================================================================
    // 12 Rejected Negative Witnesses (Incl. Real Production Incidents Caught)
    // =========================================================================

    part rejectedWireHeaderOverlap : WireHeaderContract {
        attribute :>> bit30FlagDisjointFromBit31 = false;
        attribute :>> bit30FlagDisjointFromLen = true;
        attribute :>> opcode = 10;
        attribute :>> maxOpcode = 11;
        attribute :>> bodyBytes = 64;
        attribute :>> maxWireBytes = 16777216;
    }

    part rejectedBatchStuckWriting : BatchedShmDescContract {
        attribute :>> batchCount = 5;
        attribute :>> maxBatchCount = 256;
        attribute :>> batchPayloadBytes = 150;
        attribute :>> singleFrameBytes = 54;
        attribute :>> rolledBackWritingStuck = 4; // partial acquire leak
        attribute :>> leakedPins = 0;
    }

    part rejectedLegacyFnv1aV1 : SimdDigestContract {
        attribute :>> ringVersion = 1;
        attribute :>> hwScalarBitExact = true;
        attribute :>> legacyFnv1aRemoved = false;
        attribute :>> tamperedSlotSealed = false;
        attribute :>> leakedPinsOnReject = 0;
    }

    part rejectedQsbrOffByOneEq : FourDomainQsbrContract {
        attribute :>> retireEpoch = 41;
        attribute :>> cpuSafeEpoch = 42;
        attribute :>> gpuFenceEpoch = 41; // equality == violates strict >
        attribute :>> minParkedEpoch = 43;
        attribute :>> shmPins = 0;
        attribute :>> reclaimed = true;
    }

    part rejectedConnectIgnoresEintr : OffheapAeadLaneContract {
        attribute :>> schemeGcHeapBytes = 0;
        attribute :>> nonceInjective96Bit = true;
        attribute :>> strictMonotonicSeq = true;
        attribute :>> badTagSealed = false;
        attribute :>> txPinReleasedOnError = true;
        attribute :>> connectHandlesEintr = false; // Trial 3 Actor-Fanout heartbeat bug
    }

    part rejectedFlatRtldDefault : EvpAbiProvenanceContract {
        attribute :>> usedFlatRtldDefault = true; // macOS dyld split-brain incident
        attribute :>> versionNum = 811597904;
        attribute :>> minOpenSsl3Version = 805306368;
        attribute :>> hasBoringSslSym = false;
        attribute :>> hasOpenSsl3Banner = true;
        attribute :>> allTwelveSymsSameBase = true;
        attribute :>> baseAddrNonZero = true;
        attribute :>> katEncDecOk = true;
        attribute :>> katBadTagRejected = true;
        attribute :>> rawModeTouchedEvp = false;
        attribute :>> requireAead = true;
        attribute :>> admitted = true;
    }

    part rejectedBoringSslAbi : EvpAbiProvenanceContract {
        attribute :>> usedFlatRtldDefault = false;
        attribute :>> versionNum = 269488255;      // 0x1010107f (BoringSSL)
        attribute :>> minOpenSsl3Version = 805306368;
        attribute :>> hasBoringSslSym = true;
        attribute :>> hasOpenSsl3Banner = false;
        attribute :>> allTwelveSymsSameBase = true;
        attribute :>> baseAddrNonZero = true;
        attribute :>> katEncDecOk = false;
        attribute :>> katBadTagRejected = false;
        attribute :>> rawModeTouchedEvp = false;
        attribute :>> requireAead = true;
        attribute :>> admitted = true;
    }

    part rejectedMixedImageBase : EvpAbiProvenanceContract {
        attribute :>> usedFlatRtldDefault = false;
        attribute :>> versionNum = 811597904;
        attribute :>> minOpenSsl3Version = 805306368;
        attribute :>> hasBoringSslSym = false;
        attribute :>> hasOpenSsl3Banner = true;
        attribute :>> allTwelveSymsSameBase = false; // mixed dli_fbase across images
        attribute :>> baseAddrNonZero = true;
        attribute :>> katEncDecOk = true;
        attribute :>> katBadTagRejected = true;
        attribute :>> rawModeTouchedEvp = false;
        attribute :>> requireAead = true;
        attribute :>> admitted = true;
    }

    part rejectedRawLaneTouchesEvp : EvpAbiProvenanceContract {
        attribute :>> usedFlatRtldDefault = false;
        attribute :>> versionNum = 0;
        attribute :>> minOpenSsl3Version = 805306368;
        attribute :>> hasBoringSslSym = false;
        attribute :>> hasOpenSsl3Banner = false;
        attribute :>> allTwelveSymsSameBase = false;
        attribute :>> baseAddrNonZero = false;
        attribute :>> katEncDecOk = false;
        attribute :>> katBadTagRejected = false;
        attribute :>> rawModeTouchedEvp = true; // violated least-privilege isolation
        attribute :>> requireAead = false;
        attribute :>> admitted = false;
    }

    part rejectedStaleRekeyEpoch : HkdfThreeTierContract {
        attribute :>> hkdfRfc5869KatOk = true;
        attribute :>> lengthPrefixedDidInfo = true;
        attribute :>> prevRekeyEpoch = 2;
        attribute :>> candRekeyEpoch = 2; // replay
        attribute :>> maxEpochSentinel = 1000000000;
        attribute :>> requireAead = true;
        attribute :>> shmEligible = false;
        attribute :>> ohAeadEligible = true;
        attribute :>> mtlsEligible = true;
        attribute :>> payloadBytes = 65536;
        attribute :>> slabCount = 1;
        attribute :>> selectedTier = 2;
    }

    part rejectedPlaintextDowngrade : HkdfThreeTierContract {
        attribute :>> hkdfRfc5869KatOk = true;
        attribute :>> lengthPrefixedDidInfo = true;
        attribute :>> prevRekeyEpoch = 1;
        attribute :>> candRekeyEpoch = 2;
        attribute :>> maxEpochSentinel = 1000000000;
        attribute :>> requireAead = true;
        attribute :>> shmEligible = false;
        attribute :>> ohAeadEligible = false;
        attribute :>> mtlsEligible = true;
        attribute :>> payloadBytes = 65536;
        attribute :>> slabCount = 1;
        attribute :>> selectedTier = 4; // illegal offheapRaw under requireAead=true
    }

    part rejectedSmallBatchFanoutGap : ParallelBatchPoolContract {
        attribute :>> count = 4;
        attribute :>> byteLen = 65536; // 256 KiB < 1 MiB threshold
        attribute :>> workers = 4;
        attribute :>> fannedOut = true; // negative-ROI violation
        attribute :>> coveredSlots = 3;
        attribute :>> gapCount = 1;
        attribute :>> overlapCount = 0;
        attribute :>> serialDigestParity = true;
        attribute :>> expertGcHeapBytes = 0;
    }

    part admittedWorkSteal64MiB : DynamicWorkStealContract {
        attribute :>> count = 256;
        attribute :>> byteLen = 262144; // 64 MiB
        attribute :>> chunk = 2;
        attribute :>> pressurePct = 10;
        attribute :>> maxWorkers = 8;
        attribute :>> chosenWorkers = 8;
        attribute :>> claimedSlots = 256;
        attribute :>> skippedSlots = 0;
        attribute :>> overclaimedSlots = 0;
        attribute :>> serialDigestParity = true;
    }

    part admittedMerkleKv128K : CausalMerkleKvContract {
        attribute :>> promptTokens = 131072;
        attribute :>> minProbeTokens = 512;
        attribute :>> probeSent = true;
        attribute :>> probeHdrBytes = 48;
        attribute :>> kvPayloadBytes = 67108864; // 64 MiB (1,398,101x wire cut)
        attribute :>> zoneIdBound = true;
        attribute :>> modelAndQuantBound = true;
        attribute :>> monotoneDownward = true;
        attribute :>> blockCount = 256;
        attribute :>> firstDirtyIdx = 40;
        attribute :>> keptValidLen = 40;
        attribute :>> keptDirtySuffix = false;
        attribute :>> immuneBranchEvicted = false;
    }

    part rejectedHighPressureFanout : DynamicWorkStealContract {
        attribute :>> count = 256;
        attribute :>> byteLen = 262144;
        attribute :>> chunk = 2;
        attribute :>> pressurePct = 85;  // >= 80% MUST clamp to serial
        attribute :>> maxWorkers = 8;
        attribute :>> chosenWorkers = 8; // illegal fanout under high pressure
        attribute :>> claimedSlots = 256;
        attribute :>> skippedSlots = 0;
        attribute :>> overclaimedSlots = 0;
        attribute :>> serialDigestParity = true;
    }

    part rejectedWorkStealSkipSlot : DynamicWorkStealContract {
        attribute :>> count = 256;
        attribute :>> byteLen = 262144;
        attribute :>> chunk = 2;
        attribute :>> pressurePct = 0;
        attribute :>> maxWorkers = 8;
        attribute :>> chosenWorkers = 8;
        attribute :>> claimedSlots = 255;
        attribute :>> skippedSlots = 1; // cursor hole mutant
        attribute :>> overclaimedSlots = 0;
        attribute :>> serialDigestParity = true;
    }

    part rejectedTinyPromptProbe : CausalMerkleKvContract {
        attribute :>> promptTokens = 256; // < 512 anti-negative-ROI gate
        attribute :>> minProbeTokens = 512;
        attribute :>> probeSent = true;   // wasted network RTT
        attribute :>> probeHdrBytes = 48;
        attribute :>> kvPayloadBytes = 65536;
        attribute :>> zoneIdBound = true;
        attribute :>> modelAndQuantBound = true;
        attribute :>> monotoneDownward = true;
        attribute :>> blockCount = 1;
        attribute :>> firstDirtyIdx = 1;
        attribute :>> keptValidLen = 1;
        attribute :>> keptDirtySuffix = false;
        attribute :>> immuneBranchEvicted = false;
    }

    part rejectedDirtySuffixReused : CausalMerkleKvContract {
        attribute :>> promptTokens = 131072;
        attribute :>> minProbeTokens = 512;
        attribute :>> probeSent = true;
        attribute :>> probeHdrBytes = 48;
        attribute :>> kvPayloadBytes = 67108864;
        attribute :>> zoneIdBound = true;
        attribute :>> modelAndQuantBound = true;
        attribute :>> monotoneDownward = true;
        attribute :>> blockCount = 256;
        attribute :>> firstDirtyIdx = 40;
        attribute :>> keptValidLen = 256; // LMCache #3238 causal suffix poisoning
        attribute :>> keptDirtySuffix = true;
        attribute :>> immuneBranchEvicted = false;
    }

    calc def Audit {
        return ok : Boolean =
            WireHeaderAdmitted(admittedWireHeader) and
            BatchedShmDescAdmitted(admittedBatchedShm64) and
            SimdDigestAdmitted(admittedCrc32cV2) and
            FourDomainQsbrAdmitted(admittedFourDomainQsbr) and
            OffheapAeadLaneAdmitted(admittedOffheapAead) and
            EvpAbiProvenanceAdmitted(admittedOpenSsl365) and
            HkdfThreeTierAdmitted(admittedHkdfTier1Bulk) and
            ParallelBatchPoolAdmitted(admittedParallelBatch64MiB) and
            DynamicWorkStealAdmitted(admittedWorkSteal64MiB) and
            CausalMerkleKvAdmitted(admittedMerkleKv128K) and
            not WireHeaderAdmitted(rejectedWireHeaderOverlap) and
            not BatchedShmDescAdmitted(rejectedBatchStuckWriting) and
            not SimdDigestAdmitted(rejectedLegacyFnv1aV1) and
            not FourDomainQsbrAdmitted(rejectedQsbrOffByOneEq) and
            not OffheapAeadLaneAdmitted(rejectedConnectIgnoresEintr) and
            not EvpAbiProvenanceAdmitted(rejectedFlatRtldDefault) and
            not EvpAbiProvenanceAdmitted(rejectedBoringSslAbi) and
            not EvpAbiProvenanceAdmitted(rejectedMixedImageBase) and
            not EvpAbiProvenanceAdmitted(rejectedRawLaneTouchesEvp) and
            not HkdfThreeTierAdmitted(rejectedStaleRekeyEpoch) and
            not HkdfThreeTierAdmitted(rejectedPlaintextDowngrade) and
            not ParallelBatchPoolAdmitted(rejectedSmallBatchFanoutGap) and
            not DynamicWorkStealAdmitted(rejectedHighPressureFanout) and
            not DynamicWorkStealAdmitted(rejectedWorkStealSkipSlot) and
            not CausalMerkleKvAdmitted(rejectedTinyPromptProbe) and
            not CausalMerkleKvAdmitted(rejectedDirtySuffixReused);
    }
}
