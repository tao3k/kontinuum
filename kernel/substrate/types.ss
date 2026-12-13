;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/substrate-capability
                 substrate-cap-arena?
                 substrate-cap-seq?
                 substrate-cap-ring?))
(export BackendSymbol
        ForeignHandleValue
        EpochRingValue
        SubstrateBenchAlist
        HardwareTopologyAlist
        ArenaCowStatsAlist
        SubstrateScopeType)

(define-type BackendSymbol
  (Or (Exactly 'cpu)
      (Exactly 'metal)
      (Exactly 'cuda)
      (Exactly 'rocm)
      (Exactly 'vulkan)
      (Exactly 'ascend)))

(define-type (ForeignHandleValue @ Type.)
  .element?: (lambda (x) (or (foreign? x) (substrate-cap-arena? x) (substrate-cap-seq? x))))

(define-type (EpochRingValue @ Type.)
  .element?: substrate-cap-ring?)

(define-type (SubstrateBenchAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'ops v)
                    (assq 'ns-per-op v)
                    (assq 'mops-per-sec v)
                    #t)))

(define-type (HardwareTopologyAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'p-cores v)
                    (assq 'e-cores v)
                    (assq 'total-cores v)
                    (assq 'ram-mb v)
                    (assq 'cacheline-bytes v)
                    (assq 'l2-cache-kb v)
                    #t)))

(define-type (ArenaCowStatsAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'live-blocks v)
                    (assq 'peak-live-blocks v)
                    (assq 'cow-copy-blocks v)
                    (assq 'cow-copy-bytes v)
                    #t)))

(define-type SubstrateScopeType
  (.cc (Record backend-symbol: [(.cc Function. inputs: [] outputs: [BackendSymbol])]
               hardware-topology: [(.cc Function. inputs: [] outputs: [HardwareTopologyAlist])]
               process-rss-kb: [(.cc Function. inputs: [] outputs: [Integer])]
               arena-create: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [ForeignHandleValue])]
               arena-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               slab-alloc!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               slab-retain!: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               slab-release!: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               slab-set-tier!: [(.cc Function. inputs: [ForeignHandleValue Integer Integer] outputs: [Integer])]
               slab-get-tier: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               slab-set-state-kind!: [(.cc Function. inputs: [ForeignHandleValue Integer Integer] outputs: [Integer])]
               slab-get-state-kind: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               arena-live-blocks: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               arena-cow-stats: [(.cc Function. inputs: [ForeignHandleValue] outputs: [ArenaCowStatsAlist])]
               seq-create: [(.cc Function. inputs: [ForeignHandleValue] optional: [Integer] outputs: [ForeignHandleValue])]
               seq-fork: [(.cc Function. inputs: [ForeignHandleValue] outputs: [ForeignHandleValue])]
               seq-block-count: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               seq-release-all!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               ring-create: [(.cc Function. inputs: [] optional: [Integer] outputs: [EpochRingValue])]
               ring-destroy!: [(.cc Function. inputs: [EpochRingValue] outputs: [Bool])]
               ring-enqueue!: [(.cc Function. inputs: [EpochRingValue Integer Integer Integer] outputs: [Bool])]
               ring-dequeue-checksum!: [(.cc Function. inputs: [EpochRingValue] outputs: [Integer])]
               ring-fence-epoch!: [(.cc Function. inputs: [EpochRingValue] outputs: [Integer])]
               ring-current-epoch: [(.cc Function. inputs: [EpochRingValue] outputs: [Integer])]
               verify-batch-invariance?: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [Bool])]
               verify-batch-gemm-invariance?: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [Bool])]
               verify-0ulp-gemm-f16?: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [Bool])]
               verify-safetensors-roundtrip?: [(.cc Function. inputs: [String] outputs: [Bool])]
               model-create: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [ForeignHandleValue])]
               model-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               model-kv-block-bytes: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               decode-ctx-create: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [ForeignHandleValue])]
               decode-ctx-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               model-decode-step!: [(.cc Function. inputs: [ForeignHandleValue ForeignHandleValue ForeignHandleValue Integer Integer Integer] outputs: [Integer])]
               verify-cow-tree-decode?: [(.cc Function. inputs: [] optional: [Integer Integer Integer] outputs: [Bool])]
               verify-partial-block-cow-isolation?: [(.cc Function. inputs: [] outputs: [Bool])]
               plas-speedup-x100: [(.cc Function. inputs: [] optional: [Integer Integer Integer] outputs: [Integer])]
               benchmark-c11-ring: [(.cc Function. inputs: [] optional: [Integer] outputs: [SubstrateBenchAlist])]
               benchmark-c11-cow: [(.cc Function. inputs: [] optional: [Integer] outputs: [SubstrateBenchAlist])])
       identity: 'substrate/scope
       sealed: #t))
