;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Substrate)

(.def Substrate
  identity: 'substrate
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.c11-substrate
          kontinuum.cap.accelerate-blas
          kontinuum.cap.zero-copy-ring
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: SubstrateScopeType
      exports:
      (.o backend-symbol: impl.backend-symbol
          hardware-topology: impl.hardware-topology
          process-rss-kb: impl.process-rss-kb
          arena-create: impl.arena-create
          arena-destroy!: impl.arena-destroy!
          slab-alloc!: impl.slab-alloc!
          slab-retain!: impl.slab-retain!
          slab-release!: impl.slab-release!
          slab-set-tier!: impl.slab-set-tier!
          slab-get-tier: impl.slab-get-tier
          slab-set-state-kind!: impl.slab-set-state-kind!
          slab-get-state-kind: impl.slab-get-state-kind
          arena-live-blocks: impl.arena-live-blocks
          arena-cow-stats: impl.arena-cow-stats
          seq-create: impl.seq-create
          seq-fork: impl.seq-fork
          seq-block-count: impl.seq-block-count
          seq-release-all!: impl.seq-release-all!
          ring-create: impl.ring-create
          ring-destroy!: impl.ring-destroy!
          ring-enqueue!: impl.ring-enqueue!
          ring-dequeue-checksum!: impl.ring-dequeue-checksum!
          ring-fence-epoch!: impl.ring-fence-epoch!
          ring-current-epoch: impl.ring-current-epoch
          verify-batch-invariance?: impl.verify-batch-invariance?
          verify-batch-gemm-invariance?: impl.verify-batch-gemm-invariance?
          verify-metal-0ulp-f16?: impl.verify-metal-0ulp-f16?
          verify-safetensors-roundtrip?: impl.verify-safetensors-roundtrip?
          model-create: impl.model-create
          model-destroy!: impl.model-destroy!
          model-kv-block-bytes: impl.model-kv-block-bytes
          decode-ctx-create: impl.decode-ctx-create
          decode-ctx-destroy!: impl.decode-ctx-destroy!
          model-decode-step!: impl.model-decode-step!
          verify-cow-tree-decode?: impl.verify-cow-tree-decode?
          verify-partial-block-cow-isolation?: impl.verify-partial-block-cow-isolation?
          plas-speedup-x100: impl.plas-speedup-x100
          benchmark-c11-ring: impl.benchmark-c11-ring
          benchmark-c11-cow: impl.benchmark-c11-cow))
  features: (.o))
