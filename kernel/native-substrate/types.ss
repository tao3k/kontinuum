;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly String)
        (only-in :clan/poo/number Integer))
(export NativeBackendSymbol
        ForeignHandleValue
        NativeBenchAlist
        NativeSubstrateScopeType)

(define-type NativeBackendSymbol
  (Or (Exactly 'cpu-c11)
      (Exactly 'cpu-accelerate)
      (Exactly 'metal)
      (Exactly 'cuda-vmm)))

(define-type (ForeignHandleValue @ Type.)
  .element?: foreign?)

(define-type (NativeBenchAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'ops v)
                    (assq 'ns-per-op v)
                    (assq 'mops-per-sec v)
                    #t)))

(define-type NativeSubstrateScopeType
  (.cc (Record native-backend-symbol: [(.cc Function. inputs: [] outputs: [NativeBackendSymbol])]
               native-arena-create: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [ForeignHandleValue])]
               native-arena-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               native-slab-alloc!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-slab-retain!: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               native-slab-release!: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               native-slab-set-tier!: [(.cc Function. inputs: [ForeignHandleValue Integer Integer] outputs: [Integer])]
               native-slab-get-tier: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               native-slab-set-state-kind!: [(.cc Function. inputs: [ForeignHandleValue Integer Integer] outputs: [Integer])]
               native-slab-get-state-kind: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [Integer])]
               native-arena-live-blocks: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-seq-create: [(.cc Function. inputs: [ForeignHandleValue] optional: [Integer] outputs: [ForeignHandleValue])]
               native-seq-fork: [(.cc Function. inputs: [ForeignHandleValue] outputs: [ForeignHandleValue])]
               native-seq-block-count: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-seq-release-all!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-ring-create: [(.cc Function. inputs: [] optional: [Integer] outputs: [ForeignHandleValue])]
               native-ring-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               native-ring-enqueue!: [(.cc Function. inputs: [ForeignHandleValue Integer Integer Integer] outputs: [Bool])]
               native-ring-dequeue-checksum!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-ring-fence-epoch!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-ring-current-epoch: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-verify-batch-invariance?: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [Bool])]
               native-verify-batch-gemm-invariance?: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [Bool])]
               native-verify-metal-0ulp-f16?: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [Bool])]
               native-verify-safetensors-roundtrip?: [(.cc Function. inputs: [String] outputs: [Bool])]
               native-model-create: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [ForeignHandleValue])]
               native-model-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               native-model-kv-block-bytes: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-decode-ctx-create: [(.cc Function. inputs: [ForeignHandleValue Integer] outputs: [ForeignHandleValue])]
               native-decode-ctx-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               native-model-decode-step!: [(.cc Function. inputs: [ForeignHandleValue ForeignHandleValue ForeignHandleValue Integer Integer Integer] outputs: [Integer])]
               native-verify-cow-tree-decode?: [(.cc Function. inputs: [] optional: [Integer Integer Integer] outputs: [Bool])]
               native-plas-speedup-x100: [(.cc Function. inputs: [] optional: [Integer Integer Integer] outputs: [Integer])]
               native-benchmark-c11-ring: [(.cc Function. inputs: [] optional: [Integer] outputs: [NativeBenchAlist])]
               native-benchmark-c11-cow: [(.cc Function. inputs: [] optional: [Integer] outputs: [NativeBenchAlist])])
       identity: 'native-substrate/scope
       sealed: #t))
