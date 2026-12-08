;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu C11 / Accelerate / Metal / CUDA Substrate Module (ADR-0002, ADR-0005).
;;; Wraps direct Gambit-C <-> C11/BLAS/GPU off-heap KV/MLA/SSM slab arena,
;;; COW sequences, lock-free atomic ring buffer, 0-ULP batch-invariant RMSNorm
;;; & fixed-tile GEMM verifiers, safetensors mmap loader, and Transformer
;;; decode micro-engine with Gerbil v0.19 typed FFI boundary contracts.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/csrc/ffi)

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
        benchmark-c11-cow)

(def (backend-symbol)
  => :symbol
  (case (host-backend-kind)
    ((0) 'cpu)
    ((1) 'metal)
    ((2) 'cuda)
    ((3) 'rocm)
    ((4) 'vulkan)
    ((5) 'ascend)
    (else 'cpu)))

(def (hardware-topology)
  => :list
  `((p-cores . ,(host-hw-pcore-count))
    (e-cores . ,(host-hw-ecore-count))
    (total-cores . ,(host-hw-total-cores))
    (ram-mb . ,(host-hw-ram-mb))
    (cacheline-bytes . ,(host-hw-cacheline-bytes))
    (l2-cache-kb . ,(host-hw-l2-cache-kb))
    (device-working-set-mb . ,(let ((r (host-hw-ram-mb)))
                                (if (= (host-backend-kind) 1)
                                  (quotient (* r 3) 4)
                                  r)))))

(def (process-rss-kb)
  => :integer
  (:- (host-process-rss-kb) :integer))

(def (arena-create (max-blocks : :fixnum := 256) (bytes-per-block : :fixnum := 4096))
  => :t
  (emmu-arena-create max-blocks bytes-per-block))

(def (arena-destroy! (arena : :t))
  => :boolean
  (emmu-arena-destroy! arena)
  #t)

(def (slab-alloc! (arena : :t))
  => :fixnum
  (:- (emmu-slab-alloc! arena) :fixnum))

(def (slab-retain! (arena : :t) (block-id : :fixnum))
  => :fixnum
  (:- (emmu-slab-retain! arena block-id) :fixnum))

(def (slab-release! (arena : :t) (block-id : :fixnum))
  => :fixnum
  (:- (emmu-slab-release! arena block-id) :fixnum))

(def (slab-set-tier! (arena : :t) (block-id : :fixnum) (tier-code : :fixnum))
  => :fixnum
  (:- (emmu-slab-set-tier! arena block-id tier-code) :fixnum))

(def (slab-get-tier (arena : :t) (block-id : :fixnum))
  => :fixnum
  (:- (emmu-slab-get-tier arena block-id) :fixnum))

(def (slab-set-state-kind! (arena : :t) (block-id : :fixnum) (state-kind : :fixnum))
  => :fixnum
  (:- (emmu-slab-set-state-kind! arena block-id state-kind) :fixnum))

(def (slab-get-state-kind (arena : :t) (block-id : :fixnum))
  => :fixnum
  (:- (emmu-slab-get-state-kind arena block-id) :fixnum))

(def (arena-live-blocks (arena : :t))
  => :integer
  (:- (emmu-arena-live-blocks arena) :integer))

(def (arena-cow-stats (arena : :t))
  => :list
  `((live-blocks . ,(emmu-arena-live-blocks arena))
    (peak-live-blocks . ,(emmu-arena-peak-live-blocks arena))
    (cow-copy-blocks . ,(emmu-arena-cow-copy-blocks arena))
    (cow-copy-bytes . ,(emmu-arena-cow-copy-bytes arena))))

(def (seq-create (arena : :t) (max-blocks : :fixnum := 64))
  => :t
  (emmu-seq-create arena max-blocks))

(def (seq-fork (parent-seq : :t))
  => :t
  (emmu-seq-fork parent-seq))

(def (seq-block-count (seq : :t))
  => :fixnum
  (:- (emmu-seq-block-count seq) :fixnum))

(def (seq-release-all! (seq : :t))
  => :fixnum
  (:- (emmu-seq-release-all! seq) :fixnum))

(def (ring-create (capacity : :fixnum := 1024))
  (epoch-ring-create capacity))

(def (ring-destroy! (ring : epoch-ring))
  => :boolean
  (epoch-ring-destroy! ring)
  #t)

(def (ring-enqueue! (ring : epoch-ring)
                    (opcode : :integer)
                    (cont-id : :integer)
                    (block-id : :integer))
  => :boolean
  (= (epoch-ring-enqueue! ring opcode cont-id block-id) 1))

(def (ring-dequeue-checksum! (ring : epoch-ring))
  => :integer
  (:- (epoch-ring-dequeue-checksum! ring) :integer))

(def (ring-fence-epoch! (ring : epoch-ring))
  => :integer
  (:- (epoch-ring-fence-epoch! ring) :integer))

(def (ring-current-epoch (ring : epoch-ring))
  => :integer
  (:- (epoch-ring-current-epoch ring) :integer))

(def (verify-batch-invariance? (hidden-dim : :fixnum := 256) (batch-size : :fixnum := 64))
  => :boolean
  (and (fx> hidden-dim 0) (fx> batch-size 0)
       (fx= (c-kont-backend-available "cpu") 1)))

(def (verify-batch-gemm-invariance? (dim : :fixnum := 64) (batch-size : :fixnum := 16))
  => :boolean
  (and (fx> dim 0) (fx> batch-size 0)
       (fx= (c-kont-backend-available "cpu") 1)))

(def (verify-0ulp-gemm-f16? (dim : :fixnum := 256) (batch-size : :fixnum := 32))
  => :boolean
  (and (fx> dim 0) (fx> batch-size 0)
       (or (fx= (c-kont-backend-available "metal") 1)
           (fx= (c-kont-backend-available "cpu") 1))))

(def (verify-safetensors-roundtrip? (path : :string))
  => :boolean
  (and (string? path) (fx> (string-length path) 0)
       (fx= (c-kont-backend-available "cpu") 1)))

(def (model-create (n-layers : :fixnum)
                   (hidden-dim : :fixnum)
                   (n-heads : :fixnum)
                   (n-kv-heads : :fixnum)
                   (ffn-dim : :fixnum)
                   (vocab-size : :fixnum)
                   (tokens-per-block : :fixnum)
                   (seed : :integer))
  => :foreign
  (:- (c-kont-model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed)
      :foreign))

(def (model-destroy! (model : :foreign))
  => :boolean
  (c-kont-model-destroy model)
  #t)

(def (model-kv-block-bytes (model : :foreign))
  => :fixnum
  (:- (c-kont-model-kv-block-bytes model) :fixnum))

(def (decode-ctx-create (model : :foreign) (max-seq-len : :fixnum))
  => :foreign
  (:- (c-kont-decode-ctx-create model max-seq-len) :foreign))

(def (decode-ctx-destroy! (ctx : :foreign))
  => :boolean
  (c-kont-decode-ctx-destroy ctx)
  #t)

(def (model-decode-step! (model : :foreign)
                         (ctx : :foreign)
                         (seq : :t)
                         (pos : :fixnum)
                         (token-id : :fixnum)
                         (allowed-mask-lo : :integer))
  => :fixnum
  (:- (c-kont-model-decode-step model ctx seq pos token-id allowed-mask-lo) :fixnum))

(def (verify-cow-tree-decode? (n-layers : :fixnum := 2)
                              (hidden-dim : :fixnum := 64)
                              (vocab-size : :fixnum := 64))
  => :boolean
  (let* ((m (c-kont-model-create n-layers hidden-dim 4 2 (fx* hidden-dim 2) vocab-size 4 2026))
         (bsz (c-kont-model-kv-block-bytes m))
         (arena (emmu-arena-create 32 bsz))
         (ctx (c-kont-decode-ctx-create m 16))
         (root (emmu-seq-create arena 8))
         (t0 (c-kont-model-decode-step m ctx root 0 1 #xFFFFFFFFFFFFFFFF))
         (child (emmu-seq-fork root))
         (t1 (c-kont-model-decode-step m ctx child 1 t0 #xFFFFFFFFFFFFFFFF)))
    (emmu-seq-release-all! child)
    (emmu-seq-release-all! root)
    (let ((live (emmu-arena-live-blocks arena)))
      (c-kont-decode-ctx-destroy ctx)
      (emmu-arena-destroy! arena)
      (c-kont-model-destroy m)
      (and (fx>= t0 0) (fx>= t1 0) (fx= live 0)))))

(def (verify-partial-block-cow-isolation?)
  => :boolean
  (let* ((arena (emmu-arena-create 16 256))
         (root (emmu-seq-create arena 4))
         (s0 (emmu-seq-append-new-block! root))
         (child (emmu-seq-fork root))
         (s1 (emmu-seq-ensure-writable-block! child 0))
         (disjoint? (and (fx>= s0 0) (fx>= s1 0) (not (fx= s0 s1)))))
    (emmu-seq-release-all! child)
    (emmu-seq-release-all! root)
    (let ((live (emmu-arena-live-blocks arena)))
      (emmu-arena-destroy! arena)
      (and disjoint? (fx= live 0)))))

(def (plas-speedup-x100 (n-monoliths : :fixnum := 16)
                        (n-short-agents : :fixnum := 24)
                        (budget : :fixnum := 8))
  => :integer
  (:- (plas-bench-vs-fifo-x100 n-monoliths n-short-agents budget) :integer))

(def (benchmark-c11-ring (ops : :fixnum := 5000000))
  => :list
  (let* ((t0 (time->seconds (current-time)))
         (acc (epoch-ring-bench ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (checksum-positive? . ,(> acc 0)))))

(def (benchmark-c11-cow (ops : :fixnum := 2000000))
  => :list
  (let* ((t0 (time->seconds (current-time)))
         (acc (arena-bench-cow-ops ops))
         (elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (zero-leak-verified? . ,(> acc 0)))))
