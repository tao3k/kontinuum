;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time CLOS-MOP Multi-Dispatch Protocol for Fused Tile Operators
;;; (`kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch.ss`).
;;;
;;; Pairs native POO C3-MRO `.mix` (single-operator orthogonal assembly) with
;;; ANSI CLOS-like `:clan/poo/mop` multiple dispatch (cross-entity interaction):
;;;   1. `op-fusion-admissible?`   (`contract-and` fail-closed guard conjunction)
;;;   2. `fuse-op-pair`            (2-arg Producer x Consumer + `around` guard)
;;;   3. `select-execution-track`  (3-arg Op x Backend x MachineProfile routing)
;;;   4. `plan-tier-migration`     (3-arg SrcTier x DstTier x QuantCodec effect)
;;;   5. `clos-gen-cache` lowering -> Zero-POO / Zero-MOP `CompiledTileOpPlan`
;;;
;;; Strictly ZERO vendor GPU shader syntax, ZERO C/FFI, ZERO `Any`, ZERO raw locks.

(import (only-in :clan/poo/object .def .@ .call .mix .cc object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :tao3k/kontinuum/std/contracts/protocols contract-and)
        (only-in :tao3k/kontinuum/std/protocols/objects
                 clos-gen-cache-create
                 clos-gen-cache-call-fast!
                 clos-gen-cache-generation
                 clos-gen-cache-hits
                 clos-gen-cache-misses
                 clos-gen-cache-refreshes)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  ;; Pure Compile-Time Dispatch Prototypes
  BackendTargetBase.
  MetalBackendTarget.
  CudaBackendTarget.
  RocmBackendTarget.
  AscendBackendTarget.
  VulkanBackendTarget.
  ResidencyTierProtoBase.
  HotGpuTier.
  WarmUmaTier.
  ColdBitplaneTier.
  PackStoreTier.
  residency-tier-symbol->proto
  DispatchMachineProfileBase.
  UnifiedWorkstationProfile.
  DiscreteAcceleratorProfile.
  AscendNpuProfile.
  Ascend910BProfile.
  Ascend910CProfile.
  RmsNormStageOp.
  SwiGluStageOp.
  DenseFp16LinearOp.
  ;; Open CLOS-MOP Multi-Dispatch Generics (+ `$clos-generic` for downstream extension)
  op-fusion-admissible?   op-fusion-admissible?$clos-generic
  fuse-op-pair            fuse-op-pair$clos-generic
  select-execution-track  select-execution-track$clos-generic
  plan-tier-migration     plan-tier-migration$clos-generic
  ;; Generation-Checked Dispatch Caches & Zero-POO Plan Bridge
  +execution-track-dispatch-cache+
  +tier-migration-dispatch-cache+
  resolve-execution-track/cached
  resolve-tier-migration/cached
  compile-fused-pair->plan-iface)

;; ---------------------------------------------------------------------------
;; 1. Pure Compile-Time Prototype Hierarchies (Zero Runtime State)
;; ---------------------------------------------------------------------------

;; Unified Backend Targets: each target inherits its canonical `STileLang.` lowering
;; prototype FIRST (single source of truth for `has-vendor-dense-blas?`, execution model,
;; and lowering combinators) plus the `BackendTargetBase.` CLOS-MOP dispatch tag mixin.
(.def (BackendTargetBase.   self [])
  backend-id: (.@ self backend-sym))
(.def (MetalBackendTarget.  self [MetalTileLowering.      BackendTargetBase.]) backend-id: (.@ self backend-sym))
(.def (CudaBackendTarget.   self [CudaTileLowering.       BackendTargetBase.]) backend-id: (.@ self backend-sym))
(.def (RocmBackendTarget.   self [RocmTileLowering.       BackendTargetBase.]) backend-id: (.@ self backend-sym))
(.def (AscendBackendTarget. self [AscendPipeTileLowering. BackendTargetBase.]) backend-id: (.@ self backend-sym))
(.def (VulkanBackendTarget. self [VulkanTileLowering.     BackendTargetBase.]) backend-id: (.@ self backend-sym))

(.def (ResidencyTierProtoBase. self []) tier-sym: 'hot-gpu)
(.def (HotGpuTier.       self [ResidencyTierProtoBase.]) tier-sym: 'hot-gpu)
(.def (WarmUmaTier.      self [ResidencyTierProtoBase.]) tier-sym: 'warm-uma)
(.def (ColdBitplaneTier. self [ResidencyTierProtoBase.]) tier-sym: 'cold-bitplane)
(.def (PackStoreTier.    self [ResidencyTierProtoBase.]) tier-sym: 'packstore)

(def (residency-tier-symbol->proto (t : :symbol))
  (case t
    ((hot-gpu)       HotGpuTier.)
    ((warm-uma)      WarmUmaTier.)
    ((cold-bitplane) ColdBitplaneTier.)
    ((packstore)     PackStoreTier.)
    (else #f)))

(.def (DispatchMachineProfileBase. self [])
  profile-class:     'generic
  unified-memory?:   #f
  max-sram-bytes:    32768
  max-live-mmas:     8)

(.def (UnifiedWorkstationProfile. self [DispatchMachineProfileBase.])
  profile-class:   'unified-workstation
  unified-memory?: #t
  max-sram-bytes:  32768
  max-live-mmas:   8)

(.def (DiscreteAcceleratorProfile. self [DispatchMachineProfileBase.])
  profile-class:   'discrete-accelerator
  unified-memory?: #f
  max-sram-bytes:  65536
  max-live-mmas:   16)

(.def (AscendNpuProfile. self [DiscreteAcceleratorProfile.])
  profile-class:   'ascend-npu
  unified-memory?: #f
  max-sram-bytes:  180224
  max-live-mmas:   16)

(.def (Ascend910BProfile. self [AscendNpuProfile.])
  profile-class:   'ascend-910b
  max-sram-bytes:  196608
  max-live-mmas:   16)

(.def (Ascend910CProfile. self [AscendNpuProfile.])
  profile-class:   'ascend-910c
  max-sram-bytes:  180224
  max-live-mmas:   32)

;; Specialized Operator Prototypes for Binary Fusion & Dual-Track Dispatch
(.def (RmsNormStageOp. self [TileOpBase.])
  op-family: 'rmsnorm-stage
  sram-bytes: 2048
  live-mmas: 0)

(.def (SwiGluStageOp. self [TileOpBase.])
  op-family: 'swiglu-stage
  sram-bytes: 2048
  live-mmas: 0)

(.def (DenseFp16LinearOp. self [TileOpBase.])
  op-family:     'dense-linear
  dtype-sym:     'fp16
  qname:         "fp16"
  pk-supported?: #f)

;; ---------------------------------------------------------------------------
;; 2. Open CLOS-MOP Multi-Dispatch Generic Declarations
;; ---------------------------------------------------------------------------

(.defgeneric op-fusion-admissible? (producer consumer limits)
  (method-combination contract-and))

(.defgeneric fuse-op-pair (producer consumer))

(.defgeneric select-execution-track (op backend profile))

(.defgeneric plan-tier-migration (src-tier dst-tier quant))

;; ---------------------------------------------------------------------------
;; 3. Fail-Closed `contract-and` Guards & Multi-Dispatch Methods
;; ---------------------------------------------------------------------------

(without-observation
  (lambda ()
    ;; Guard A (base): producer output tier MUST equal consumer input tier (zero silent migration)
    ;; and combined SRAM/MMA footprint must stay within limits.
    (.defmethod (op-fusion-admissible? (producer (prototype TileOpBase.))
                                       (consumer (prototype TileOpBase.))
                                       limits)
      (qualifier (contract-and))
      (let* ((outs     (tile-op-dps-output-slots producer))
             (ins      (.@ consumer port-slots))
             (max-sram (if (object? limits) (.@ limits max-sram-bytes) 32768))
             (max-mma  (if (object? limits) (.@ limits max-live-mmas) 8)))
        (and (pair? outs)
             (pair? ins)
             (can-fuse-port-tiers?
               (tensor-port-slot-residency-tier (car outs))
               (tensor-port-slot-residency-tier (car ins)))
             (fx<= (fx+ (.@ producer sram-bytes) (.@ consumer sram-bytes)) max-sram)
             (fx<= (fxmax (.@ producer live-mmas) (.@ consumer live-mmas)) max-mma))))

    ;; Guard B (CoW boundary): a stateful CoW producer (RecurrentGdn or AttentionSuper)
    ;; cannot be fused into another stateful consumer (preserves 0-ULP branch rollback).
    (.defmethod (op-fusion-admissible? (producer (prototype RecurrentGdnTileOp.))
                                       (consumer (prototype TileOpBase.))
                                       _limits)
      (qualifier (contract-and))
      (null? (tile-op-state-slots consumer)))

    (.defmethod (op-fusion-admissible? (producer (prototype AttentionSuperTileOp.))
                                       (consumer (prototype TileOpBase.))
                                       _limits)
      (qualifier (contract-and))
      (null? (tile-op-state-slots consumer)))

    ;; Unified `around` contract gate on `fuse-op-pair`: any admitted fused blueprint
    ;; MUST satisfy `TileOpContract` and disjoint linear DPS port aliasing.
    (.defmethod (fuse-op-pair (producer (prototype TileOpBase.))
                              (consumer (prototype TileOpBase.)))
      (qualifier around)
      (let ((fused (call-next-method)))
        (when fused
          (unless (and (element? TileOpContract fused)
                       (port-slots-aliasing-sound? (.@ fused port-slots)))
            (error "CLOS-MOP fuse-op-pair violated TileOpContract or port aliasing"
                   (.@ producer pso-name) (.@ consumer pso-name))))
        fused))

    ;; Default fallback: leave pair unfused
    (.defmethod (fuse-op-pair (producer (prototype TileOpBase.))
                              (consumer (prototype TileOpBase.)))
      #f)

    ;; Binary dispatch 1: RmsNorm + PairedKVerifyMatrixOp -> Prologue fusion
    (.defmethod (fuse-op-pair (producer (prototype RmsNormStageOp.))
                              (consumer (prototype PairedKVerifyMatrixOp.)))
      (.mix RmsNormQ8Prologue. consumer))

    ;; Binary dispatch 2: PairedKVerifyMatrixOp + SwiGluStageOp -> Epilogue fusion
    (.defmethod (fuse-op-pair (producer (prototype PairedKVerifyMatrixOp.))
                              (consumer (prototype SwiGluStageOp.)))
      (.mix SwiGluEpilogue. producer))

    ;; Ternary dispatch: Dual-Track Backend Routing (Op x Backend x MachineProfile)
    (.defmethod (select-execution-track (op      (prototype TileOpBase.))
                                        (backend (prototype BackendTargetBase.))
                                        (profile (prototype DispatchMachineProfileBase.)))
      (let ((base-track (tile-op-execution-track op)))
        (if (and (eq? base-track 'vendor-blas-primitive)
                 (.@ backend has-vendor-dense-blas?))
          'vendor-blas-primitive
          'portable-tile-ast)))

    ;; Discrete accelerator + CUDA + dense FP16 linear -> thin vendor BLAS primitive
    (.defmethod (select-execution-track (op      (prototype DenseFp16LinearOp.))
                                        (backend (prototype CudaBackendTarget.))
                                        (profile (prototype DiscreteAcceleratorProfile.)))
      (if (and (.@ op identity-prologue?) (null? (.@ op transforms)))
        'vendor-blas-primitive
        'portable-tile-ast))

    ;; Unified-memory workstation + Metal + small-batch dense linear -> portable synthesized tile
    (.defmethod (select-execution-track (op      (prototype DenseFp16LinearOp.))
                                        (backend (prototype MetalBackendTarget.))
                                        (profile (prototype UnifiedWorkstationProfile.)))
      (if (fx<= (.@ op bm) 8)
        'portable-tile-ast
        'vendor-blas-primitive))

    ;; Ascend NPU + Bulk-Pipe lowering -> zero-TPipe Bare-CCE super-wave track
    (.defmethod (select-execution-track (op      (prototype TileOpBase.))
                                        (backend (prototype AscendBackendTarget.))
                                        (profile (prototype AscendNpuProfile.)))
      'ascend-bare-cce-super-wave)

    ;; Ascend NPU + dense FP16 linear -> Bare-CCE super-wave for fused/small-batch,
    ;; vendor BLAS only for un-fused large-batch GEMM (eliminating TPipe launch floor!)
    (.defmethod (select-execution-track (op      (prototype DenseFp16LinearOp.))
                                        (backend (prototype AscendBackendTarget.))
                                        (profile (prototype AscendNpuProfile.)))
      (if (and (.@ op identity-prologue?) (null? (.@ op transforms)) (fx> (.@ op bm) 32))
        'vendor-blas-primitive
        'ascend-bare-cce-super-wave))

    ;; Ternary dispatch: Explicit Residency Tier Migration Effects (SrcTier x DstTier x Quant)
    (.defmethod (plan-tier-migration (src   (prototype ResidencyTierProtoBase.))
                                     (dst   (prototype ResidencyTierProtoBase.))
                                     (quant (prototype QuantizerBase.)))
      (if (eq? (.@ src tier-sym) (.@ dst tier-sym))
        'no-migration-needed
        'emmu/explicit-staged-transfer))

    (.defmethod (plan-tier-migration (src   (prototype ColdBitplaneTier.))
                                     (dst   (prototype HotGpuTier.))
                                     (quant (prototype QuantQ2Lm64.)))
      'emmu/stream-bitplane-unpack)

    (.defmethod (plan-tier-migration (src   (prototype ColdBitplaneTier.))
                                     (dst   (prototype HotGpuTier.))
                                     (quant (prototype QuantQ4_0.)))
      'emmu/stream-bitplane-unpack)

    (.defmethod (plan-tier-migration (src   (prototype WarmUmaTier.))
                                     (dst   (prototype HotGpuTier.))
                                     (quant (prototype QuantizerBase.)))
      'emmu/zero-copy-uma-map)

    (.defmethod (plan-tier-migration (src   (prototype PackStoreTier.))
                                     (dst   (prototype WarmUmaTier.))
                                     (quant (prototype QuantizerBase.)))
      'emmu/async-mmap-page-in)))

;; ---------------------------------------------------------------------------
;; 4. Generation-Checked Dispatch Caches & Zero-POO / Zero-MOP Plan Bridge
;; ---------------------------------------------------------------------------

(def +execution-track-dispatch-cache+
  (clos-gen-cache-create
    'select-execution-track
    (lambda (_gf _gen)
      (lambda (op backend profile)
        (select-execution-track op backend profile)))))

(def +tier-migration-dispatch-cache+
  (clos-gen-cache-create
    'plan-tier-migration
    (lambda (_gf _gen)
      (lambda (src dst quant)
        (plan-tier-migration src dst quant)))))

(def (resolve-execution-track/cached op backend profile) => :symbol
  (:- (clos-gen-cache-call-fast! +execution-track-dispatch-cache+ op backend profile) :symbol))

(def (resolve-tier-migration/cached src-tier dst-tier quant) => :symbol
  (:- (clos-gen-cache-call-fast! +tier-migration-dispatch-cache+ src-tier dst-tier quant) :symbol))

;; Compile-time end-to-end bridge:
;;   1. Check `contract-and` admissibility
;;   2. Run `fuse-op-pair` (guarded by `around`)
;;   3. Resolve execution track via generation-checked CLOS cache
;;   4. Lower into immutable Zero-POO / Zero-MOP `TileOpPlanIface`
(def (compile-fused-pair->plan-iface producer consumer backend profile
                                     (limits DispatchMachineProfileBase.))
  (if (not (op-fusion-admissible? producer consumer limits))
    #f
    (let ((fused (fuse-op-pair producer consumer)))
      (if (not fused)
        #f
        (let* ((track (resolve-execution-track/cached fused backend profile))
               (bound (.cc fused execution-track: track))
               (plan  (compile-tile-op-blueprint->plan bound)))
          (make-tile-op-plan-iface plan))))))
