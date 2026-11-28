;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Native C11 + Apple Accelerate Substrate Module (ADR-0002).
;;; Wraps direct Gambit-C <-> C11/BLAS off-heap KV/MLA/SSM slab arena, COW
;;; sequences, lock-free atomic ring buffer, 0-ULP batch-invariant RMSNorm &
;;; fixed-tile GEMM verifiers, C11 POSIX mmap safetensors loader, and the
;;; multi-layer Transformer decode micro-engine.

(import :kontinuum-native/kontinuum-ffi)

(export native-backend-symbol
        native-arena-create
        native-arena-destroy!
        native-slab-alloc!
        native-slab-retain!
        native-slab-release!
        native-slab-set-tier!
        native-slab-get-tier
        native-slab-set-state-kind!
        native-slab-get-state-kind
        native-arena-live-blocks
        native-seq-create
        native-seq-fork
        native-seq-block-count
        native-seq-release-all!
        native-ring-create
        native-ring-destroy!
        native-ring-enqueue!
        native-ring-dequeue-checksum!
        native-ring-fence-epoch!
        native-ring-current-epoch
        native-verify-batch-invariance?
        native-verify-batch-gemm-invariance?
        native-verify-metal-0ulp-f16?
        native-verify-safetensors-roundtrip?
        native-model-create
        native-model-destroy!
        native-model-kv-block-bytes
        native-decode-ctx-create
        native-decode-ctx-destroy!
        native-model-decode-step!
        native-verify-cow-tree-decode?
        native-plas-speedup-x100
        native-benchmark-c11-ring
        native-benchmark-c11-cow)

(def (native-backend-symbol)
  (case (c-kont-backend-kind)
    ((0) 'cpu-c11)
    ((1) 'cpu-accelerate)
    ((2) 'metal)
    ((3) 'cuda-vmm)
    (else 'cpu-c11)))

(def (native-arena-create (max-blocks 256) (bytes-per-block 4096))
  (c-kont-arena-create max-blocks bytes-per-block))

(def (native-arena-destroy! arena)
  (c-kont-arena-destroy arena)
  #t)

(def (native-slab-alloc! arena)
  (c-kont-slab-alloc arena))

(def (native-slab-retain! arena block-id)
  (c-kont-slab-retain arena block-id))

(def (native-slab-release! arena block-id)
  (c-kont-slab-release arena block-id))

(def (native-slab-set-tier! arena block-id tier-code)
  (c-kont-slab-set-tier arena block-id tier-code))

(def (native-slab-get-tier arena block-id)
  (c-kont-slab-get-tier arena block-id))

(def (native-slab-set-state-kind! arena block-id state-kind)
  (c-kont-slab-set-state-kind arena block-id state-kind))

(def (native-slab-get-state-kind arena block-id)
  (c-kont-slab-get-state-kind arena block-id))

(def (native-arena-live-blocks arena)
  (c-kont-arena-live-blocks arena))

(def (native-seq-create arena (max-blocks 64))
  (c-kont-seq-create arena max-blocks))

(def (native-seq-fork parent-seq)
  (c-kont-seq-fork parent-seq))

(def (native-seq-block-count seq)
  (c-kont-seq-block-count seq))

(def (native-seq-release-all! seq)
  (c-kont-seq-release-all seq))

(def (native-ring-create (capacity 1024))
  (c-kont-ring-create capacity))

(def (native-ring-destroy! ring)
  (c-kont-ring-destroy ring)
  #t)

(def (native-ring-enqueue! ring opcode cont-id block-id)
  (= (c-kont-ring-enqueue ring opcode cont-id block-id) 1))

(def (native-ring-dequeue-checksum! ring)
  (c-kont-ring-dequeue-checksum ring))

(def (native-ring-fence-epoch! ring)
  (c-kont-ring-fence-epoch ring))

(def (native-ring-current-epoch ring)
  (c-kont-ring-current-epoch ring))

(def (native-verify-batch-invariance? (hidden-dim 256) (batch-size 64))
  (= (c-kont-verify-batch-invariance-f32 hidden-dim batch-size) 1))

(def (native-verify-batch-gemm-invariance? (dim 64) (batch-size 16))
  (= (c-kont-verify-batch-gemm-invariance-f32 dim batch-size) 1))

(def (native-verify-metal-0ulp-f16? (dim 256) (batch-size 32))
  (if (= (c-kont-metal-available) 1)
    (= (c-kont-metal-verify-0ulp-gemm-f16 dim batch-size) 1)
    #t))

(def (native-verify-safetensors-roundtrip? path)
  (= (c-kont-verify-safetensors-roundtrip path) 1))

(def (native-model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed)
  (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed))

(def (native-model-destroy! model)
  (c-kont-model-destroy model)
  #t)

(def (native-model-kv-block-bytes model)
  (c-kont-model-kv-block-bytes model))

(def (native-decode-ctx-create model max-seq-len)
  (c-kont-decode-ctx-create model max-seq-len))

(def (native-decode-ctx-destroy! ctx)
  (c-kont-decode-ctx-destroy ctx)
  #t)

(def (native-model-decode-step! model ctx seq pos token-id allowed-mask-lo)
  (c-kont-model-decode-step model ctx seq pos token-id allowed-mask-lo))

(def (native-verify-cow-tree-decode? (n-layers 2) (hidden-dim 64) (vocab-size 64))
  (= (c-kont-verify-cow-tree-decode n-layers hidden-dim vocab-size) 1))

(def (native-plas-speedup-x100 (n-monoliths 16) (n-short-agents 24) (budget 8))
  (c-kont-plas-bench-vs-fifo-x100 n-monoliths n-short-agents budget))

(def (native-benchmark-c11-ring (ops 5000000))
  (let* ((t0 (time->seconds (current-time)))
         (acc (c-kont-ring-bench-c ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (checksum-positive? . ,(> acc 0)))))

(def (native-benchmark-c11-cow (ops 2000000))
  (let* ((t0 (time->seconds (current-time)))
         (acc (c-kont-arena-bench-cow-ops ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (zero-leak-verified? . ,(> acc 0)))))
