;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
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
      (export-impl-slots impl.
        backend-symbol
        hardware-topology
        process-rss-kb
        arena-create
        arena-destroy!
        slab-alloc!
        slab-retain!
        slab-release!
        slab-set-tier!
        slab-get-tier
        slab-set-state-kind!
        slab-get-state-kind
        arena-live-blocks
        arena-cow-stats
        seq-create
        seq-fork
        seq-block-count
        seq-release-all!
        ring-create
        ring-destroy!
        ring-enqueue!
        ring-dequeue-checksum!
        ring-fence-epoch!
        ring-current-epoch
        verify-batch-invariance?
        verify-batch-gemm-invariance?
        verify-0ulp-gemm-f16?
        verify-safetensors-roundtrip?
        model-create
        model-destroy!
        model-kv-block-bytes
        decode-ctx-create
        decode-ctx-destroy!
        model-decode-step!
        verify-cow-tree-decode?
        verify-partial-block-cow-isolation?
        plas-speedup-x100
        benchmark-c11-ring
        benchmark-c11-cow))
  features: (.o))
