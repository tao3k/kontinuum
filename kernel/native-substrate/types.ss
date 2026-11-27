;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly)
        (only-in :clan/poo/number Integer))
(export NativeBackendSymbol
        ForeignHandleValue
        NativeBenchAlist
        NativeSubstrateScopeType)

(define-type NativeBackendSymbol
  (Or (Exactly 'cpu-c11)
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
               native-arena-live-blocks: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-ring-create: [(.cc Function. inputs: [] optional: [Integer] outputs: [ForeignHandleValue])]
               native-ring-destroy!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Bool])]
               native-ring-enqueue!: [(.cc Function. inputs: [ForeignHandleValue Integer Integer Integer] outputs: [Bool])]
               native-ring-dequeue-checksum!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-ring-fence-epoch!: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-ring-current-epoch: [(.cc Function. inputs: [ForeignHandleValue] outputs: [Integer])]
               native-verify-batch-invariance?: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [Bool])]
               native-benchmark-c11-ring: [(.cc Function. inputs: [] optional: [Integer] outputs: [NativeBenchAlist])]
               native-benchmark-c11-cow: [(.cc Function. inputs: [] optional: [Integer] outputs: [NativeBenchAlist])])
       identity: 'native-substrate/scope
       sealed: #t))
