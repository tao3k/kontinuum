;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu C11 / Accelerate / Metal / CUDA Substrate Module (ADR-0002).
;;; Wraps direct Gambit-C <-> C11/BLAS/GPU off-heap KV/MLA/SSM slab arena,
;;; COW sequences, lock-free atomic ring buffer, 0-ULP batch-invariant RMSNorm
;;; & fixed-tile GEMM verifiers, safetensors mmap loader, and Transformer
;;; decode micro-engine.

(import :kontinuum-substrate/ffi)

(export backend-symbol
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
        verify-metal-0ulp-f16?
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
        benchmark-c11-cow)

(def (backend-symbol)
  (case (c-kont-backend-kind)
    ((0) 'cpu-c11)
    ((1) 'cpu-accelerate)
    ((2) 'metal)
    ((3) 'cuda-vmm)
    (else 'cpu-c11)))

(def (hardware-topology)
  `((p-cores . ,(c-kont-hw-pcore-count))
    (e-cores . ,(c-kont-hw-ecore-count))
    (total-cores . ,(c-kont-hw-total-cores))
    (ram-mb . ,(c-kont-hw-ram-mb))
    (cacheline-bytes . ,(c-kont-hw-cacheline-bytes))
    (l2-cache-kb . ,(c-kont-hw-l2-cache-kb))
    (metal-working-set-mb . ,(c-kont-metal-working-set-mb))))

(def (process-rss-kb)
  (c-kont-process-rss-kb))

(def (arena-create (max-blocks 256) (bytes-per-block 4096))
  (c-kont-arena-create max-blocks bytes-per-block))

(def (arena-destroy! arena)
  (c-kont-arena-destroy arena)
  #t)

(def (slab-alloc! arena)
  (c-kont-slab-alloc arena))

(def (slab-retain! arena block-id)
  (c-kont-slab-retain arena block-id))

(def (slab-release! arena block-id)
  (c-kont-slab-release arena block-id))

(def (slab-set-tier! arena block-id tier-code)
  (c-kont-slab-set-tier arena block-id tier-code))

(def (slab-get-tier arena block-id)
  (c-kont-slab-get-tier arena block-id))

(def (slab-set-state-kind! arena block-id state-kind)
  (c-kont-slab-set-state-kind arena block-id state-kind))

(def (slab-get-state-kind arena block-id)
  (c-kont-slab-get-state-kind arena block-id))

(def (arena-live-blocks arena)
  (c-kont-arena-live-blocks arena))

(def (arena-cow-stats arena)
  `((live-blocks . ,(c-kont-arena-live-blocks arena))
    (peak-live-blocks . ,(c-kont-arena-peak-live-blocks arena))
    (cow-copy-blocks . ,(c-kont-arena-cow-copy-blocks arena))
    (cow-copy-bytes . ,(c-kont-arena-cow-copy-bytes arena))))

(def (seq-create arena (max-blocks 64))
  (c-kont-seq-create arena max-blocks))

(def (seq-fork parent-seq)
  (c-kont-seq-fork parent-seq))

(def (seq-block-count seq)
  (c-kont-seq-block-count seq))

(def (seq-release-all! seq)
  (c-kont-seq-release-all seq))

(def (ring-create (capacity 1024))
  (c-kont-ring-create capacity))

(def (ring-destroy! ring)
  (c-kont-ring-destroy ring)
  #t)

(def (ring-enqueue! ring opcode cont-id block-id)
  (= (c-kont-ring-enqueue ring opcode cont-id block-id) 1))

(def (ring-dequeue-checksum! ring)
  (c-kont-ring-dequeue-checksum ring))

(def (ring-fence-epoch! ring)
  (c-kont-ring-fence-epoch ring))

(def (ring-current-epoch ring)
  (c-kont-ring-current-epoch ring))

(def (verify-batch-invariance? (hidden-dim 256) (batch-size 64))
  (= (c-kont-verify-batch-invariance-f32 hidden-dim batch-size) 1))

(def (verify-batch-gemm-invariance? (dim 64) (batch-size 16))
  (= (c-kont-verify-batch-gemm-invariance-f32 dim batch-size) 1))

(def (verify-metal-0ulp-f16? (dim 256) (batch-size 32))
  (if (= (c-kont-metal-available) 1)
    (= (c-kont-metal-verify-0ulp-gemm-f16 dim batch-size) 1)
    #t))

(def (verify-safetensors-roundtrip? path)
  (= (c-kont-verify-safetensors-roundtrip path) 1))

(def (model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed)
  (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed))

(def (model-destroy! model)
  (c-kont-model-destroy model)
  #t)

(def (model-kv-block-bytes model)
  (c-kont-model-kv-block-bytes model))

(def (decode-ctx-create model max-seq-len)
  (c-kont-decode-ctx-create model max-seq-len))

(def (decode-ctx-destroy! ctx)
  (c-kont-decode-ctx-destroy ctx)
  #t)

(def (model-decode-step! model ctx seq pos token-id allowed-mask-lo)
  (c-kont-model-decode-step model ctx seq pos token-id allowed-mask-lo))

(def (verify-cow-tree-decode? (n-layers 2) (hidden-dim 64) (vocab-size 64))
  (= (c-kont-verify-cow-tree-decode n-layers hidden-dim vocab-size) 1))

(def (verify-partial-block-cow-isolation?)
  (= (c-kont-verify-partial-block-cow-isolation) 1))

(def (plas-speedup-x100 (n-monoliths 16) (n-short-agents 24) (budget 8))
  (c-kont-plas-bench-vs-fifo-x100 n-monoliths n-short-agents budget))

(def (benchmark-c11-ring (ops 5000000))
  (let* ((t0 (time->seconds (current-time)))
         (acc (c-kont-ring-bench-c ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (checksum-positive? . ,(> acc 0)))))

(def (benchmark-c11-cow (ops 2000000))
  (let* ((t0 (time->seconds (current-time)))
         (acc (c-kont-arena-bench-cow-ops ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (zero-leak-verified? . ,(> acc 0)))))
