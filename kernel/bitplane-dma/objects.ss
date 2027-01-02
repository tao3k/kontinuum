;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core POO Prototype and Tri-Silicon Shannon Channel Resolver for `Kernel.bitplane-dma`
;;; (`kernel/bitplane-dma/objects.ss`, `< 400 LOC`, `KERNEL_IMPORTS_HIGHER == 0`).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 AppleSiliconUnifiedShannonChannelMixin.
                 DiscreteGpuHbmShannonChannelMixin.
                 AsymmetricCubeVectorShannonChannelMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.))

(export
  KernelBitplaneDmaProto.
  bitplane-dma-engine-admissible?
  bitplane-dma-supported-features
  resolve-backend-shannon-channel)

(declare (block) (standard-bindings) (extended-bindings))

(.def (KernelBitplaneDmaProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'kernel-bitplane-dma-descriptor-plane
  implementation-name:    'sealed-256b-super32-bitplane-scatter-gather-dma
  zero-ulp-exact?:        #t
  descriptor-words:       32
  descriptor-bytes:       256)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype KernelBitplaneDmaProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) 32)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) 256)))
    (.defmethod (engine-capabilities (m (prototype KernelBitplaneDmaProto.)))
      (qualifier (policy-append))
      '(sealed-256b-super32-msb-lsb-scatter-gather-dma
        tri-silicon-post-shannon-asymmetric-wave-descriptor-lowering
        epoch-and-fnv60-tamper-evident-ring-submission))))

(force-object KernelBitplaneDmaProto.)

(def (bitplane-dma-engine-admissible? (proto KernelBitplaneDmaProto.) (ctx 'kernel-bitplane-dma)) => :boolean
  (if (engine-contract-admissible? proto ctx) #t #f))

(def (bitplane-dma-supported-features) => :list
  '(super32-scatter-gather cxl-ub-chained-dma vocab-centroid-epilogue wavefront-epilogue-lowering spec-tree-wave-lowering superblock-tape-binding multi-layer-superblock-stitcher))

(def (resolve-backend-shannon-channel (backend : :symbol))
  (case backend
    ((metal apple-uma) AppleSiliconUnifiedShannonChannelMixin.)
    ((ascend npu-ascend) AsymmetricCubeVectorShannonChannelMixin.)
    (else DiscreteGpuHbmShannonChannelMixin.)))
