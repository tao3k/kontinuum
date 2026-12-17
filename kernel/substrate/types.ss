;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc force-object)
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
        SubstrateScopeType
        ;; Hardened single-pass domain validators
        substrate-backend-symbol?
        substrate-power-of-two?
        substrate-nonneg-finite-real?
        substrate-bench-alist-valid?
        hardware-topology-alist-valid?
        arena-cow-stats-alist-valid?)

(def (substrate-backend-symbol? v) => :boolean
  (or (eq? v 'cpu)
      (eq? v 'metal)
      (eq? v 'cuda)
      (eq? v 'rocm)
      (eq? v 'vulkan)
      (eq? v 'ascend)))

(def (substrate-power-of-two? n) => :boolean
  (and (fixnum? n)
       (fx> n 0)
       (fx= (fxand n (fx- n 1)) 0)))

(def (substrate-nonneg-finite-real? x) => :boolean
  (and (real? x)
       (finite? x)
       (>= x 0)))

;; Single-pass zero-allocation bitmask alist validators (eliminate 3x-6x repeated `assq` scans).
(def (substrate-bench-alist-valid? v) => :boolean
  (if (and (list? v)
           (let lp ((xs v) (seen 0))
             (cond
               ((null? xs) (fx= seen 7))
               ((not (pair? (car xs))) #f)
               (else
                 (let ((k (caar xs)) (val (cdar xs)))
                   (cond
                     ((eq? k 'ops)
                      (and (fx= (fxand seen 1) 0)
                           (exact-integer? val) (>= val 0)
                           (lp (cdr xs) (fxior seen 1))))
                     ((eq? k 'ns-per-op)
                      (and (fx= (fxand seen 2) 0)
                           (substrate-nonneg-finite-real? val)
                           (lp (cdr xs) (fxior seen 2))))
                     ((eq? k 'mops-per-sec)
                      (and (fx= (fxand seen 4) 0)
                           (substrate-nonneg-finite-real? val)
                           (lp (cdr xs) (fxior seen 4))))
                     (else
                       (and (symbol? k) (lp (cdr xs) seen)))))))))
    #t #f))

(def (hardware-topology-alist-valid? v) => :boolean
  (if (and (list? v)
           (let lp ((xs v) (seen 0) (pc 0) (ec 0) (tc 0))
             (cond
               ((null? xs)
                (and (fx= seen 63) (fx>= tc (fx+ pc ec))))
               ((not (pair? (car xs))) #f)
               (else
                 (let ((k (caar xs)) (val (cdar xs)))
                   (cond
                     ((eq? k 'p-cores)
                      (and (fx= (fxand seen 1) 0)
                           (fixnum? val) (fx>= val 0)
                           (lp (cdr xs) (fxior seen 1) val ec tc)))
                     ((eq? k 'e-cores)
                      (and (fx= (fxand seen 2) 0)
                           (fixnum? val) (fx>= val 0)
                           (lp (cdr xs) (fxior seen 2) pc val tc)))
                     ((eq? k 'total-cores)
                      (and (fx= (fxand seen 4) 0)
                           (fixnum? val) (fx> val 0)
                           (lp (cdr xs) (fxior seen 4) pc ec val)))
                     ((eq? k 'ram-mb)
                      (and (fx= (fxand seen 8) 0)
                           (exact-integer? val) (> val 0)
                           (lp (cdr xs) (fxior seen 8) pc ec tc)))
                     ((eq? k 'cacheline-bytes)
                      (and (fx= (fxand seen 16) 0)
                           (substrate-power-of-two? val)
                           (lp (cdr xs) (fxior seen 16) pc ec tc)))
                     ((eq? k 'l2-cache-kb)
                      (and (fx= (fxand seen 32) 0)
                           (exact-integer? val) (> val 0)
                           (lp (cdr xs) (fxior seen 32) pc ec tc)))
                     (else
                       (and (symbol? k) (lp (cdr xs) seen pc ec tc)))))))))
    #t #f))

(def (arena-cow-stats-alist-valid? v) => :boolean
  (if (and (list? v)
           (let lp ((xs v) (seen 0) (live 0) (peak 0) (cblks 0) (cbytes 0))
             (cond
               ((null? xs)
                (and (fx= seen 15)
                     (>= peak live)
                     (or (= cblks 0) (> cbytes 0))))
               ((not (pair? (car xs))) #f)
               (else
                 (let ((k (caar xs)) (val (cdar xs)))
                   (cond
                     ((eq? k 'live-blocks)
                      (and (fx= (fxand seen 1) 0)
                           (exact-integer? val) (>= val 0)
                           (lp (cdr xs) (fxior seen 1) val peak cblks cbytes)))
                     ((eq? k 'peak-live-blocks)
                      (and (fx= (fxand seen 2) 0)
                           (exact-integer? val) (>= val 0)
                           (lp (cdr xs) (fxior seen 2) live val cblks cbytes)))
                     ((eq? k 'cow-copy-blocks)
                      (and (fx= (fxand seen 4) 0)
                           (exact-integer? val) (>= val 0)
                           (lp (cdr xs) (fxior seen 4) live peak val cbytes)))
                     ((eq? k 'cow-copy-bytes)
                      (and (fx= (fxand seen 8) 0)
                           (exact-integer? val) (>= val 0)
                           (lp (cdr xs) (fxior seen 8) live peak cblks val)))
                     (else
                       (and (symbol? k) (lp (cdr xs) seen live peak cblks cbytes)))))))))
    #t #f))

(define-type (BackendSymbol @ Type.)
  .element?: substrate-backend-symbol?)

(define-type (ForeignHandleValue @ Type.)
  .element?: (lambda (x) (or (foreign? x) (substrate-cap-arena? x) (substrate-cap-seq? x))))

(define-type (EpochRingValue @ Type.)
  .element?: substrate-cap-ring?)

(define-type (SubstrateBenchAlist @ Type.)
  .element?: substrate-bench-alist-valid?)

(define-type (HardwareTopologyAlist @ Type.)
  .element?: hardware-topology-alist-valid?)

(define-type (ArenaCowStatsAlist @ Type.)
  .element?: arena-cow-stats-alist-valid?)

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

(for-each force-object
          (list BackendSymbol
                ForeignHandleValue
                EpochRingValue
                SubstrateBenchAlist
                HardwareTopologyAlist
                ArenaCowStatsAlist
                SubstrateScopeType))
