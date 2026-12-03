// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Native Zero-Python Looped Recurrent Latent Depth
// (`Looped-Qwen3.8-27B`) + Pass-Indexed Hybrid COW + 1.75 bpw `PTQ1_0` Ternary
// + Blockwise Signed FWHT Hadamard (`dev/sysml/compiler/structural-context/looped-recurrent-depth-ptq1.sysml`).

package KontinuumLoopedRecurrentDepthPtq1 {
  private import ScalarValues::*;

  part def Ptq1TernaryBlockSpec {
    attribute ggmlTypeId : Integer = 143;
    attribute blockElems : Integer = 128;
    attribute blockBytes : Integer = 28;
    attribute bitsPerWeightNum : Integer = 7;
    attribute bitsPerWeightDen : Integer = 4; // 7 / 4 = 1.75 bpw
    attribute stage1Elems : Integer = 80;     // 16 bytes x 5 trits
    attribute stage2Elems : Integer = 40;     //  8 bytes x 5 trits
    attribute tailElems : Integer = 8;        //  2 bytes x 4 trits
    attribute scaleBytes : Integer = 2;       // FP16 scale at byte offset 26
    attribute hadamardBlock : Integer = 1024; // Real PrismML 3-width FWHT: 5120 / 6144 / 17408
    attribute constantLutEntries : Integer = 0; // Pure float-pipe algebraic telescoping collapse
    attribute algebraicTelescopingCollapse : Boolean = true;
    attribute decodeLanesPerBlock : Integer = 8; // 4 blocks = 112 B coalesced/simdgroup, 0% divergence
    attribute fastKernelTgSramBytes : Integer = 0;
    attribute fastKernelBarriers : Integer = 0;
    attribute amxDirASramBytes : Integer = 16384; // 16 KB exact Direct-A_f16 BK=128 AMX prefill (2 TGs/core)
    attribute deltaNetD128TgThreads : Integer = 256; // 2-split col_s[64] register-resident (<= maxTG=384)
    attribute deltaNetD128SpillBytes : Integer = 0;
    attribute q2tBlockBytes : Integer = 34;          // Split-SoA: 32 B 16B-aligned 2-bit codes + 2 B FP16 scale
    attribute q2tStagingCapMiB : Integer = 32;       // Zero-duplicate direct PTQ1_0 -> Q2T chunked staging ceiling
    attribute q2tAmxSmallTileM : Integer = 8;        // 16.0 KB Direct-A_f16 HW-transpose 8x64 AMX (B in 2..24)
    attribute q2tAmxLargeTileM : Integer = 64;       // 16.0 KB Direct-A_f16 HW-transpose 64x64 AMX (B >= 25)
    attribute gdnStateF16FastOnly : Boolean = true;  // 2x GDN state DRAM halving (302 -> 151 MB/tok, FastCommodity only)
    attribute mmapZeroCopyWeights : Boolean = true;  // Single-buffer mmap Metal weights: 0 MiB anon weight RAM, 114.7 GB/s
    attribute ssmDecoupledPool : Boolean = true;     // O(1) COW decoupled SSM pool separating 2.12 MiB KV from 42.75 MiB Q8_0 SSM
    attribute ssmPrefixGpuBound : Boolean = true;    // Lowest-index dynamic GPU prefix binding + MADV_FREE_REUSABLE idle reclaim
    attribute cowStressCeilingMiB : Integer = 24576; // 24 GiB macOS unified-memory safety ceiling
  }

  part def LoopedRecurrentDepthGeometry {
    attribute physicalLayers : Integer = 64;
    attribute hiddenDim : Integer = 5120;
    attribute qDim : Integer = 6144;          // 24 heads x 256 head_dim != hiddenDim
    attribute ropeDim : Integer = 64;         // Partial RoPE (64 rotated / 192 identity)
    attribute hasAttnQGate : Boolean = true;  // Interleaved [Q, Gate] = 12288 rows
    attribute ssmNVHeads : Integer = 48;
    attribute ssmNKHeads : Integer = 16;      // Grouped DeltaNet (rep = 3)
    attribute loraKparThreads : Integer = 128;
    attribute coreStart : Integer = 24;
    attribute coreEnd : Integer = 40;
    attribute coreLen : Integer = 16;
    attribute maxPasses : Integer = 4;
    attribute activePasses : Integer = 3;
    attribute logicalCacheSlotsAtT3 : Integer = 96;
    attribute logicalCacheSlotsAtT4 : Integer = 112;
    attribute entryRank : Integer = 128;
    attribute mixerRank : Integer = 128;
    attribute loraRank : Integer = 16;
    attribute codaLoraLayers : Integer = 12;
    attribute zeroBaseWeightDuplication : Boolean = true;
    attribute zeroUpstreamServingPlugins : Boolean = true;
  }

  part def SchemeFirstLoopedArchitecture {
    part quant : Ptq1TernaryBlockSpec;
    part geometry : LoopedRecurrentDepthGeometry;
    attribute schemeOwnsReferenceOracles : Boolean = true;
    attribute schemeOwnsCowSlotAlgebra : Boolean = true;
    attribute schemeOwnsSmpSrfi226Escalation : Boolean = true;
    attribute nativeLeafCpuMetalCuda : Boolean = true;
  }

  requirement def ReqPtq1BlockPackingAndTritBounds {
    doc /* Every 128-weight PTQ1_0 superblock occupies exactly 28 bytes (1.75 bpw = 7/4)
         * via 16x5 + 8x5 + 2x4 = 128 ternary trits in {-1, 0, +1} plus a 2-byte FP16 scale. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqPassIndexedSlotBijectionAndStableCodaOffset {
    doc /* Prelude [0..coreStart-1], core pass p [coreStart + p*coreLen .. coreStart + (p+1)*coreLen - 1],
         * and coda [coreStart + maxPasses*coreLen .. totalSlots - 1] form a 64B-aligned disjoint
         * bijection; dynamic toggling of activePasses in [1..maxPasses] never shifts coda slab offsets. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqT1IdentityAndZeroGateExactness {
    doc /* Executing activePasses = 1 OR executing activePasses > 1 with step-0 zero gates
         * (gs = 0, gm = 0, dk = 0, gamma = 0, lora_b = 0, omega = 0) produces bit-exact
         * identity with the stock unlooped frozen trunk. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqPassWatermarkSoundnessAndZeroLeakCow {
    doc /* Warm prefix reuse across SRFI-226 depth escalation or cross-node checkpoint
         * migration is admitted iff targetPasses <= cachedPassWatermark and
         * targetPasses <= maxPasses; failed/aborted branches release all COW slabs and
         * persistent prefix segments (`liveSlabs == 0`, `livePrefixSegs == 0`). */
    attribute admitted : Boolean = true;
  }

  requirement def ReqPtq1AlgebraicCollapseZeroLutBijection {
    doc /* Pure float-pipe algebraic telescoping collapse (floor(3^k * u)) covers
         * every index 0..127 across 8 uniform lanes/block (4 blocks = 112 B coalesced
         * per simdgroup) with 0 constant-LUT entries, 0 B TG SRAM, 0 barriers, 0% warp
         * divergence, and literal Audit0ULP memcmp == 0 across B=1..2048. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqDualRegimeAmxPrefillAuditNonDowngrade {
    doc /* Byte-owning BK=128 simdgroup_half8x8 -> float8x8 AMX prefill (16 KB exact
         * Direct-A_f16 64x64 for 2 concurrent TGs/core, zero-OOB boundary epilogue)
         * is strictly gated on FastCommodity (deterministic_gemm == 0) and fail-closed
         * rejected under Audit0ULP (deterministic_gemm == 1), B < 2, or K % 128 != 0. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqRegisterResidentD128DeltaNetZeroSpill {
    doc /* Real 27B d_k=d_v=128 Gated DeltaNet executes via 2-split 256-thread
         * register-resident col_s[64] with an explicit host guard requiring
         * maxTotalThreadsPerThreadgroup >= 256 (compiled 384 on M2 Pro), eliminating
         * 402 MB of S_spill RAM and reducing DRAM traffic 4x at B=1 and 256x at P=128. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqConcurrentCowStressCeiling24GiB {
    doc /* Multi-branch concurrent 27B COW stress (K=4/8 at T=1, K=4 at T=3) enforces
         * O(1) persistent prefix-segment sharing, stays strictly within 24 GiB unified
         * memory (measured 5.64--9.56 GB peak RSS), and drains with liveSlabs == 0. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqQwen35GroupedDeltaNetAndLoraAlignment {
    doc /* Real Qwen3.5 / Ternary-Bonsai-2.5-27B applies inverse FWHT on token_embd,
         * preserves unrotated primal input for ssm_alpha/ssm_beta, fuses 0-ULP
         * rmsnorm_fwht / residual_rmsnorm_fwht / gdn_v_perm_fwht (disjoint 3-buffer
         * tiled [r, k_h] <-> grouped [k_h, r] permutation before signs_6144 FWHT),
         * and aligns PyTorch grouped ckpt_200 LoRA-B rows onto GGML tiled weights for
         * tight CPU == Metal parity (< 2.5e-4 across 64 layers, 5/5 top-5 match). */
    attribute admitted : Boolean = true;
  }

  requirement def ReqQ2tZeroDuplicateDirectUploadAndMemoryBudget {
    doc /* Split-SoA 2-bit Q2T (34 B/128 weights, IEEE-754 0x6400 FP16 magic unpack into
         * FP32-exact accumulators) streams directly from PTQ1_0 via a <= 32 MiB reusable
         * staging buffer + madvise(MADV_DONTNEED), eliminating duplicate raw PTQ1_0 Metal
         * copies (8.62 GiB T=1 / 9.70 GiB T=3 true Darwin phys_footprint) and enforcing
         * fail-closed KONTINUUM_MAX_MEM_MB budget admission + Scheme DAG custody rejection
         * of GDN_STATE_F16 and PTQ1_AMX_PREFILL under Audit0ULP. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqZeroCopyMmapWeightsAndDecoupledSsmPool {
    doc /* Wrapping the read-only page-aligned container mmap once in Metal with 32B-aligned
         * per-tensor byte offsets eliminates anonymous weight copies (0 MiB anon weight RAM,
         * 114.7 GB/s bandwidth, ~0.48s load). Coupling with a decoupled O(1) COW Hybrid-SSM
         * pool (F32 / F16 / Split-SoA Q8_0, Pass-1 pre-pin COW isolation, lowest-index dynamic
         * GPU prefix binding, and race-free gen++ -> MADV_FREE_REUSABLE -> CAS 1->0 reclaim)
         * cuts 27B 4K-context B=1 phys_footprint to 149 MiB (~5.46 GiB active / 5.73 GiB full
         * total unified RAM -- less than half of 12.1 GiB upstream) while failing closed on
         * shrunk SSM slabs or GDN_STATE_Q8 (bit 23) under Audit0ULP. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqZeroExtraRamSelfSpecAndDynamicDepth {
    doc /* Draft-free T=1 -> T=3 Looped self-speculation (with 1-ns zero-refold pass switching),
         * zero-cost ADR-0043 Lineage/Suffix speculation, cross-block decoupled SSM speculative
         * rewind slot preservation, SRFI-226 entropy/margin dynamic depth escalation (T=1 <-> T=3
         * with O(1) rollback and PassWatermark sync), and optional generic zero-copy mtp.* head
         * binding deliver single-stream decode acceleration at 0 MiB extra weight RAM. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqQ2tMmapSidecar1SgAmxAndPreludeCore0Skip {
    doc /* Wave B3 pairs zero-copy single-buffer file-backed .q2t mmap sidecar cache
         * (KQ2T0001, weight_mem_mode=3 / KONTINUUM_WEIGHT_MEM=q2t-mmap, atomic <=32.5 MiB
         * GPU build + fsync + rename, fail-closed FNV-64 header/source/directory integrity,
         * 4096B-aligned offsets, 0 B anonymous Q2T weight RAM, 189 MB Base / 813 MB Looped
         * startup phys_footprint, 454 ms cold HTTP load) + 2.25 KB 1-Simdgroup 8x16/16x16
         * BK=64 padded overflow-safe FMA Q2T AMX kernels (2.21x--2.57x vs PTQ1_0, 9.47 tok/s
         * 1.72x Looped T=3 hybrid spec) with 0-ULP bit-exact Prelude + Core Pass 0 Skip
         * (40/96 layers = -41.7% compute, zero-fork w=1 10.9 MiB Coda-only SSM backup,
         * 7.45--7.86 tok/s / 1.34x--1.35x dynamic depth, memcmp == 0 on CPU & Metal). */
    attribute admitted : Boolean = true;
  }

  requirement def ReqPtq1Q2tB1Bm4TgLutAnd0UlpSsmAbFwht {
    doc /* Wave B4 eliminates the remaining Apple Silicon 27B decode roofline gap at 0 B
         * extra weight RAM via: (1) a separate FastCommodity-only (fastMathEnabled=YES,
         * strictly gated by KONT_DAG_METAL_FAST_B1_DECODE bit 11, fail-closed forbidden
         * under Audit0ULP) 2.0 KB Q2T & 2.5 KB raw PTQ1_0 Threadgroup-LUT half4 microkernel
         * family covering BOTH B=1 (100--164 GB/s, 97.3% of raw M2 Pro DRAM ceiling) AND
         * coalesced zero-spill B=2..8 BM=4 GEMM/SwiGLU (2.25x--3.11x faster than 1-SG AMX
         * with literal B=1 == B=2..8 memcmp == 0 parity); (2) a 0-ULP batch-invariant 96-TG
         * fused F32 K-parallel ssm_a+ssm_b kernel in the strict fastMathEnabled=NO library
         * (24.17x faster: 17.89 -> 0.74 ms across 48L, benefitting BOTH Audit0ULP & FastCommodity);
         * and (3) 0-ULP register-resident simd_shuffle_xor + division-free bitmask FWHT (1.53x). */
    attribute admitted : Boolean = true;
  }

  part loopedEngine : SchemeFirstLoopedArchitecture;
  requirement reqPtq1 : ReqPtq1BlockPackingAndTritBounds;
  requirement reqSlotBijection : ReqPassIndexedSlotBijectionAndStableCodaOffset;
  requirement reqT1Identity : ReqT1IdentityAndZeroGateExactness;
  requirement reqWatermarkCow : ReqPassWatermarkSoundnessAndZeroLeakCow;
  requirement reqPtq1Algebraic : ReqPtq1AlgebraicCollapseZeroLutBijection;
  requirement reqAmxCustody : ReqDualRegimeAmxPrefillAuditNonDowngrade;
  requirement reqDeltaNetD128 : ReqRegisterResidentD128DeltaNetZeroSpill;
  requirement reqCowStress : ReqConcurrentCowStressCeiling24GiB;
  requirement reqQwen35GdnAlign : ReqQwen35GroupedDeltaNetAndLoraAlignment;
  requirement reqQ2tDirectUpload : ReqQ2tZeroDuplicateDirectUploadAndMemoryBudget;
  requirement reqMmapDecoupledSsm : ReqZeroCopyMmapWeightsAndDecoupledSsmPool;
  requirement reqZeroRamSelfSpec : ReqZeroExtraRamSelfSpecAndDynamicDepth;
  requirement reqQ2tMmapPreludeSkip : ReqQ2tMmapSidecar1SgAmxAndPreludeCore0Skip;
  requirement reqB4TgLutRoofline : ReqPtq1Q2tB1Bm4TgLutAnd0UlpSsmAbFwht;
}
