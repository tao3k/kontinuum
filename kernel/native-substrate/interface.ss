;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export NativeSubstrate)

(.def NativeSubstrate
  identity: 'native-substrate
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.native-c11
          kontinuum.cap.accelerate-blas
          kontinuum.cap.zero-copy-ring
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: NativeSubstrateScopeType
      exports:
      (.o native-backend-symbol: impl.native-backend-symbol
          native-arena-create: impl.native-arena-create
          native-arena-destroy!: impl.native-arena-destroy!
          native-slab-alloc!: impl.native-slab-alloc!
          native-slab-retain!: impl.native-slab-retain!
          native-slab-release!: impl.native-slab-release!
          native-slab-set-tier!: impl.native-slab-set-tier!
          native-slab-get-tier: impl.native-slab-get-tier
          native-slab-set-state-kind!: impl.native-slab-set-state-kind!
          native-slab-get-state-kind: impl.native-slab-get-state-kind
          native-arena-live-blocks: impl.native-arena-live-blocks
          native-seq-create: impl.native-seq-create
          native-seq-fork: impl.native-seq-fork
          native-seq-block-count: impl.native-seq-block-count
          native-seq-release-all!: impl.native-seq-release-all!
          native-ring-create: impl.native-ring-create
          native-ring-destroy!: impl.native-ring-destroy!
          native-ring-enqueue!: impl.native-ring-enqueue!
          native-ring-dequeue-checksum!: impl.native-ring-dequeue-checksum!
          native-ring-fence-epoch!: impl.native-ring-fence-epoch!
          native-ring-current-epoch: impl.native-ring-current-epoch
          native-verify-batch-invariance?: impl.native-verify-batch-invariance?
          native-verify-batch-gemm-invariance?: impl.native-verify-batch-gemm-invariance?
          native-verify-metal-0ulp-f16?: impl.native-verify-metal-0ulp-f16?
          native-verify-safetensors-roundtrip?: impl.native-verify-safetensors-roundtrip?
          native-model-create: impl.native-model-create
          native-model-destroy!: impl.native-model-destroy!
          native-model-kv-block-bytes: impl.native-model-kv-block-bytes
          native-decode-ctx-create: impl.native-decode-ctx-create
          native-decode-ctx-destroy!: impl.native-decode-ctx-destroy!
          native-model-decode-step!: impl.native-model-decode-step!
          native-verify-cow-tree-decode?: impl.native-verify-cow-tree-decode?
          native-plas-speedup-x100: impl.native-plas-speedup-x100
          native-benchmark-c11-ring: impl.native-benchmark-c11-ring
          native-benchmark-c11-cow: impl.native-benchmark-c11-cow))
  features: (.o))
