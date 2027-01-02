;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production-Grade Declarative POO Tile Crucible Suites for Real Fused
;;; Operators in `kernel/tile-pipeline` (`kernel/tile-crucible/presets.ss`).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        "./formal-cas.ss"
        "./crucible.ss"
        "./macros.ss"
        "./platform-adaptation.ss")

(export
  FusedRmsNormGemmCrucible.
  FusedRmsNormSwiGluFfnCrucible.
  FusedRopeShortlistDecodeCrucible.
  FormalVerifiedFusedRmsNormGemmCrucible.
  AppleSiliconCombatCrucible.
  FusedSparseMoeGateUpCrucible.
  FusedMoeMegaPrefillCrucible.
  RecurrentGdnCowStateCrucible.
  EpistemicSuperAttentionCrucible.)

;; 1. Real Fused RMSNorm + Quantized GEMM Multi-Axis Crucible
(def-tile-crucible FusedRmsNormGemmCrucible.
  axes:
    (precision  [Fp16HighThroughput. Fp32ZeroUlp.])
    (prologue   [IdentityPrologue. RmsNormQ8Prologue.])
    (quant      [QuantQ4_0. QuantQ8_0. QuantQ4_K.])
    (schedule   [NarrowVerify8Pad4Schedule.
                 NarrowVerify16Pad4Schedule.
                 NarrowVerify32Pad4Schedule.
                 NarrowVerify16Pad0Schedule.])
    (epilogue   [LinearStoreEpilogue.])
    (skeleton   [TiledMmaSkeleton.])
    (transforms '(() ((scale 0.5) (bias 0.125))))
  workload:
    (shapes       '((4096 . 4096) (11008 . 4096)))
    (batches      '(4 8 16 32))
    (cache-regime 'cold-dram)
  invariants:
    (dps-canary-guard?       #t)
    (five-backend-bijection? #t)
    (fp64-batch-invariance?  #t)
    (cow-fusion-safe?        #t))

;; 2. Child Crucible: Dual-Weight Fused RMSNorm + SwiGLU FFN (`Wg` + `Wu`)
(def-tile-crucible FusedRmsNormSwiGluFfnCrucible. [FusedRmsNormGemmCrucible.]
  axes:
    (prologue   [RmsNormQ8Prologue.])
    (quant      [QuantQ4_0. QuantQ8_0.])
    (schedule   [NarrowVerify8Pad4Schedule. NarrowVerify16Pad4Schedule.])
    (epilogue   [SwiGluEpilogue.])
    (transforms '(()))
  workload:
    (shapes       '((11008 . 4096)))
    (batches      '(4 8 16))
    (cache-regime 'cold-dram))

;; 3. Fused RoPE Rotation + Closed-Set R1 Shortlist / Softcap Argmax Decode Crucible
(def-tile-crucible FusedRopeShortlistDecodeCrucible.
  axes:
    (precision  [Fp16HighThroughput.])
    (prologue   [RopeRotatePrologue.])
    (quant      [QuantQ4_0. QuantQ6_K.])
    (schedule   [NarrowVerify8Pad4Schedule. NarrowVerify16Pad4Schedule.])
    (epilogue   [SoftcapArgmaxEpilogue. ClosedSetShortlistEpilogue.])
    (skeleton   [TiledMmaSkeleton.])
  workload:
    (shapes       '((32000 . 4096)))
    (batches      '(4 8 16))
    (cache-regime 'cold-dram)
  invariants:
    (dps-canary-guard?       #t)
    (five-backend-bijection? #t)
    (fp64-batch-invariance?  #t)
    (cow-fusion-safe?        #t))

;; 4. Full Lean-4 + Quint FunFlow CAS-Gated Variant binding all 6 co-located proofs
(def-tile-crucible FormalVerifiedFusedRmsNormGemmCrucible. [FusedRmsNormGemmCrucible.]
  formal-funflow:
    (units  [TileGeometryFormalUnit.
             FusedBlueprintDpsFormalUnit.
             ZeroShiftNarrowMmaFormalUnit.
             ShannonBoundaryFormalUnit.
             TileCrucibleCasCoherencyQuintUnit.
             ShannonBoundaryOpenTuningQuintUnit.])
    (policy 'cas-skip-unchanged))

;; 5. Battle-Ready Apple Silicon Combat Crucible bound directly to `AppleSiliconProMachine.`
(def-tile-crucible AppleSiliconCombatCrucible. [FusedRmsNormSwiGluFfnCrucible.]
  hardware: (crucible-hardware-from-machine 'macos-apple-pro)
  axes:
    (precision  [Fp16HighThroughput. Fp32ZeroUlp.])
    (prologue   [RmsNormQ8Prologue.])
    (quant      [QuantQ4_0. QuantQ8_0.])
    (schedule   [NarrowVerify8Pad4Schedule.
                 NarrowVerify16Pad4Schedule.
                 NarrowVerify16Pad0Schedule.])
    (epilogue   [LinearStoreEpilogue. SwiGluEpilogue.])
    (skeleton   [TiledMmaSkeleton.])
    (transforms '(()))
  workload:
    (shapes       '((4096 . 4096) (11008 . 4096)))
    (batches      '(8 16))
    (cache-regime 'cold-dram))

;; 6. Sparse-Routed MoE Expert Gate-Up / Down Decode & Speculative Verify Crucible
(def-tile-crucible FusedSparseMoeGateUpCrucible.
  hardware: (crucible-hardware-from-machine 'macos-apple-pro)
  axes:
    (precision  [Fp16HighThroughput. Fp32ZeroUlp.])
    (prologue   [SparseIndexGatherPrologue. RmsNormQ8Prologue.])
    (quant      [QuantQ4_0. QuantQ8_0. QuantIQ4_XS.])
    (schedule   [NarrowVerify8Pad4Schedule.
                 NarrowVerify16Pad4Schedule.
                 NarrowVerify32Pad4Schedule.])
    (epilogue   [SwiGluEpilogue. LinearStoreEpilogue.])
    (skeleton   [TiledMmaSkeleton.])
    (transforms '(()))
  workload:
    (shapes       '((2816 . 2048) (4096 . 2048)))
    (batches      '(4 8 16 32))
    (cache-regime 'cold-dram)
  invariants:
    (dps-canary-guard?       #t)
    (five-backend-bijection? #t)
    (fp64-batch-invariance?  #t)
    (cow-fusion-safe?        #t))

;; 7. High-Throughput MoE Mega-Wave Prefill Crucible (`BM=64`, `PairedKMegaMatrixOp.`)
(def-tile-crucible FusedMoeMegaPrefillCrucible.
  hardware: (crucible-hardware-from-machine 'macos-apple-pro)
  axes:
    (precision  [Fp16HighThroughput. Fp32ZeroUlp.])
    (prologue   [SparseIndexGatherPrologue. IdentityPrologue.])
    (quant      [QuantQ4_0. QuantQ4_K. QuantIQ4_XS.])
    (schedule   [MegaPrefill64Schedule.])
    (epilogue   [SwiGluEpilogue. LinearStoreEpilogue.])
    (skeleton   [PairedKMegaMatrixOp.])
    (transforms '(()))
  workload:
    (shapes       '((2816 . 2048) (4096 . 2048)))
    (batches      '(64 128 256))
    (cache-regime 'cold-dram)
  invariants:
    (dps-canary-guard?       #t)
    (five-backend-bijection? #t)
    (fp64-batch-invariance?  #t)
    (cow-fusion-safe?        #t))

;; 8. Stateful `RecurrentGdnTileOp.` Copy-on-Write (CoW) Linear-Attention Crucible
(def-tile-crucible RecurrentGdnCowStateCrucible.
  hardware: (crucible-hardware-from-machine 'macos-apple-pro)
  axes:
    (precision  [Fp32ZeroUlp.])
    (prologue   [IdentityPrologue. RmsNormQ8Prologue.])
    (quant      [QuantQ4_0. QuantQ8_0.])
    (schedule   [HoistedGemv1Schedule.
                 HoistedGemv2Schedule.
                 HoistedGemv4Schedule.])
    (epilogue   [LinearStoreEpilogue.])
    (skeleton   [RecurrentGdnTileOp.])
    (transforms '(()))
  json-specs:
    '("{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"recurrent-gdn\",\"prologue\":\"identity\",\"quant\":\"q8_0\",\"epilogue\":\"linear-store\",\"profile\":\"hoisted-gemv-1\",\"accum_prec\":\"fp32-zero-ulp\",\"overrides\":{\"bm\":1,\"bn\":128,\"bk\":128,\"bank_pad\":0,\"warps\":4,\"min_batch\":1,\"max_batch\":1}}")
  workload:
    (shapes       '((2048 . 2048) (4096 . 2048)))
    (batches      '(1 2 4))
    (cache-regime 'cold-dram)
  invariants:
    (dps-canary-guard?       #t)
    (five-backend-bijection? #t)
    (fp64-batch-invariance?  #t)
    (cow-fusion-safe?        #t))

;; 9. Epistemic Super32 Exact Interval-Pruning & GQA-Folded CoW Attention Crucible
(def-tile-crucible EpistemicSuperAttentionCrucible.
  hardware: (crucible-hardware-from-machine 'macos-apple-pro)
  axes:
    (precision  [Fp16HighThroughput. Fp32ZeroUlp.])
    (prologue   [IdentityPrologue. RmsNormQ8Prologue.])
    (quant      [QuantQ4_0. QuantQ8_0.])
    (schedule   [NarrowVerify8Pad4Schedule.
                 NarrowVerify16Pad4Schedule.])
    (epilogue   [LinearStoreEpilogue.])
    (skeleton   [AttentionSuperTileOp.])
    (transforms '(()))
  json-specs:
    '("{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"epistemic-super-attention\",\"prologue\":\"rmsnorm-q8\",\"quant\":\"q8_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-16-pad4\",\"accum_prec\":\"fp32-zero-ulp\",\"overrides\":{\"bm\":16,\"bn\":64,\"bk\":128,\"bank_pad\":4,\"warps\":8,\"min_batch\":1,\"max_batch\":32}}")
  workload:
    (shapes       '((2048 . 2048) (4096 . 2048)))
    (batches      '(8 16))
    (cache-regime 'cold-dram)
  invariants:
    (dps-canary-guard?       #t)
    (five-backend-bijection? #t)
    (fp64-batch-invariance?  #t)
    (cow-fusion-safe?        #t))
