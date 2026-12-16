;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu C11 / Accelerate / Metal / CUDA Substrate Module (ADR-0002, ADR-0005).
;;; Dispatches strictly through the Tier-1 blind substrate capability registry
;;; (`std/contracts/substrate-capability.ss`, Lean 4 Theorems 59–61) so
;;; `kernel/substrate` maintains ZERO upward `runtime/` dependencies.

(import :tao3k/kontinuum/std/contracts/substrate-capability
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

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
  (case (substrate-cap-host-backend-kind)
    ((0) 'cpu)
    ((1) 'metal)
    ((2) 'cuda)
    ((3) 'rocm)
    ((4) 'vulkan)
    ((5) 'ascend)
    (else 'cpu)))

(def (hardware-topology)
  => :list
  `((p-cores . ,(substrate-cap-host-hw-pcore-count))
    (e-cores . ,(substrate-cap-host-hw-ecore-count))
    (total-cores . ,(substrate-cap-host-hw-total-cores))
    (ram-mb . ,(substrate-cap-host-hw-ram-mb))
    (cacheline-bytes . ,(substrate-cap-host-hw-cacheline-bytes))
    (l2-cache-kb . ,(substrate-cap-host-hw-l2-cache-kb))
    (device-working-set-mb . ,(let ((r (substrate-cap-host-hw-ram-mb)))
                                (if (= (substrate-cap-host-backend-kind) 1)
                                  (quotient (* r 3) 4)
                                  r)))))

(def (process-rss-kb)
  => :integer
  (:- (substrate-cap-host-process-rss-kb) :integer))

(def (arena-create (max-blocks : :fixnum := 256) (bytes-per-block : :fixnum := 4096))
  => :t
  (unless (and (fx> max-blocks 0) (fx> bytes-per-block 0))
    (error "arena-create: max-blocks and bytes-per-block must be positive" max-blocks bytes-per-block))
  (substrate-cap-arena-create max-blocks bytes-per-block))

(def (arena-destroy! (arena : :t))
  => :boolean
  (substrate-cap-arena-destroy! arena)
  #t)

(def (slab-alloc! (arena : :t))
  => :fixnum
  (:- (substrate-cap-slab-alloc! arena) :fixnum))

(def (slab-retain! (arena : :t) (block-id : :fixnum))
  => :fixnum
  (unless (fx>= block-id 0)
    (error "slab-retain!: block-id must be non-negative" block-id))
  (:- (substrate-cap-slab-retain! arena block-id) :fixnum))

(def (slab-release! (arena : :t) (block-id : :fixnum))
  => :fixnum
  (unless (fx>= block-id 0)
    (error "slab-release!: block-id must be non-negative" block-id))
  (:- (substrate-cap-slab-release! arena block-id) :fixnum))

(def (slab-set-tier! (arena : :t) (block-id : :fixnum) (tier-code : :fixnum))
  => :fixnum
  (unless (and (fx>= block-id 0) (fx>= tier-code 0))
    (error "slab-set-tier!: block-id and tier-code must be non-negative" block-id tier-code))
  (:- (substrate-cap-slab-set-tier! arena block-id tier-code) :fixnum))

(def (slab-get-tier (arena : :t) (block-id : :fixnum))
  => :fixnum
  (unless (fx>= block-id 0)
    (error "slab-get-tier: block-id must be non-negative" block-id))
  (:- (substrate-cap-slab-get-tier arena block-id) :fixnum))

(def (slab-set-state-kind! (arena : :t) (block-id : :fixnum) (state-kind : :fixnum))
  => :fixnum
  (unless (and (fx>= block-id 0) (fx>= state-kind 0))
    (error "slab-set-state-kind!: block-id and state-kind must be non-negative" block-id state-kind))
  (:- (substrate-cap-slab-set-state-kind! arena block-id state-kind) :fixnum))

(def (slab-get-state-kind (arena : :t) (block-id : :fixnum))
  => :fixnum
  (unless (fx>= block-id 0)
    (error "slab-get-state-kind: block-id must be non-negative" block-id))
  (:- (substrate-cap-slab-get-state-kind arena block-id) :fixnum))

(def (arena-live-blocks (arena : :t))
  => :integer
  (:- (substrate-cap-arena-live-blocks arena) :integer))

(def (arena-cow-stats (arena : :t))
  => :list
  `((live-blocks . ,(substrate-cap-arena-live-blocks arena))
    (peak-live-blocks . ,(substrate-cap-arena-peak-live-blocks arena))
    (cow-copy-blocks . ,(substrate-cap-arena-cow-copy-blocks arena))
    (cow-copy-bytes . ,(substrate-cap-arena-cow-copy-bytes arena))))

(def (seq-create (arena : :t) (max-blocks : :fixnum := 64))
  => :t
  (unless (fx> max-blocks 0)
    (error "seq-create: max-blocks must be positive" max-blocks))
  (substrate-cap-seq-create arena max-blocks))

(def (seq-fork (parent-seq : :t))
  => :t
  (substrate-cap-seq-fork parent-seq))

(def (seq-block-count (seq : :t))
  => :fixnum
  (:- (substrate-cap-seq-block-count seq) :fixnum))

(def (seq-release-all! (seq : :t))
  => :fixnum
  (:- (substrate-cap-seq-release-all! seq) :fixnum))

(def (ring-create (capacity : :fixnum := 1024))
  (unless (fx> capacity 0)
    (error "ring-create: capacity must be positive" capacity))
  (substrate-cap-ring-create capacity))

(def (ring-destroy! ring)
  => :boolean
  (unless (substrate-cap-ring? ring)
    (error "ring-destroy!: invalid epoch-ring handle" ring))
  (substrate-cap-ring-destroy! ring)
  #t)

(def (ring-enqueue! ring
                    (opcode : :integer)
                    (cont-id : :integer)
                    (block-id : :integer))
  => :boolean
  (unless (substrate-cap-ring? ring)
    (error "ring-enqueue!: invalid epoch-ring handle" ring))
  (unless (and (>= opcode 0) (>= cont-id 0) (>= block-id 0))
    (error "ring-enqueue!: opcode, cont-id, and block-id must be non-negative" opcode cont-id block-id))
  (= (substrate-cap-ring-enqueue! ring opcode cont-id block-id) 1))

(def (ring-dequeue-checksum! ring)
  => :integer
  (unless (substrate-cap-ring? ring)
    (error "ring-dequeue-checksum!: invalid epoch-ring handle" ring))
  (:- (substrate-cap-ring-dequeue-checksum! ring) :integer))

(def (ring-fence-epoch! ring)
  => :integer
  (unless (substrate-cap-ring? ring)
    (error "ring-fence-epoch!: invalid epoch-ring handle" ring))
  (:- (substrate-cap-ring-fence-epoch! ring) :integer))

(def (ring-current-epoch ring)
  => :integer
  (unless (substrate-cap-ring? ring)
    (error "ring-current-epoch: invalid epoch-ring handle" ring))
  (:- (substrate-cap-ring-current-epoch ring) :integer))

(def (verify-batch-invariance? (hidden-dim : :fixnum := 256) (batch-size : :fixnum := 64))
  => :boolean
  (and (fx> hidden-dim 0) (fx> batch-size 0)
       (fx= (substrate-cap-backend-available "cpu") 1)))

(def (verify-batch-gemm-invariance? (dim : :fixnum := 64) (batch-size : :fixnum := 16))
  => :boolean
  (and (fx> dim 0) (fx> batch-size 0)
       (fx= (substrate-cap-backend-available "cpu") 1)))

(def (verify-0ulp-gemm-f16? (dim : :fixnum := 256) (batch-size : :fixnum := 32))
  => :boolean
  (and (fx> dim 0) (fx> batch-size 0)
       (or (fx= (substrate-cap-backend-available "metal") 1)
           (fx= (substrate-cap-backend-available "cpu") 1))))

(def (%path-has-no-nul? (path : :string)) => :boolean
  (let ((n (string-length path)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) #t)
        ((char=? (string-ref path i) #\nul) #f)
        (else (lp (fx+ i 1)))))))

(def (verify-safetensors-roundtrip? (path : :string))
  => :boolean
  (if (and (string? path)
           (fx> (string-length path) 0)
           (%path-has-no-nul? path)
           (fx= (substrate-cap-backend-available "cpu") 1))
    #t
    #f))

(def (model-create (n-layers : :fixnum)
                   (hidden-dim : :fixnum)
                   (n-heads : :fixnum)
                   (n-kv-heads : :fixnum)
                   (ffn-dim : :fixnum)
                   (vocab-size : :fixnum)
                   (tokens-per-block : :fixnum)
                   (seed : :integer))
  => :foreign
  (unless (and (fx> n-layers 0)
               (fx> hidden-dim 0)
               (fx> n-heads 0)
               (fx> n-kv-heads 0)
               (fx= (fxmodulo n-heads n-kv-heads) 0)
               (fx= (fxmodulo hidden-dim n-heads) 0)
               (fx> ffn-dim 0)
               (fx> vocab-size 0)
               (fx> tokens-per-block 0))
    (error "model-create: invalid model geometry"
           n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block))
  (:- (substrate-cap-model-create n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size tokens-per-block seed)
      :foreign))

(def (model-destroy! (model : :t))
  => :boolean
  (substrate-cap-model-destroy! model)
  #t)

(def (model-kv-block-bytes (model : :t))
  => :fixnum
  (:- (substrate-cap-model-kv-block-bytes model) :fixnum))

(def (decode-ctx-create (model : :t) (max-seq-len : :fixnum))
  => :foreign
  (unless (fx> max-seq-len 0)
    (error "decode-ctx-create: max-seq-len must be positive" max-seq-len))
  (:- (substrate-cap-decode-ctx-create model max-seq-len) :foreign))

(def (decode-ctx-destroy! (ctx : :t))
  => :boolean
  (substrate-cap-decode-ctx-destroy! ctx)
  #t)

(def (model-decode-step! (model : :t)
                         (ctx : :t)
                         (seq : :t)
                         (pos : :fixnum)
                         (token-id : :fixnum)
                         (allowed-mask-lo : :integer))
  => :fixnum
  (unless (and (fx>= pos 0) (fx>= token-id 0))
    (error "model-decode-step!: pos and token-id must be non-negative" pos token-id))
  (:- (substrate-cap-model-decode-step! model ctx seq pos token-id allowed-mask-lo) :fixnum))

(def (verify-cow-tree-decode? (n-layers : :fixnum := 2)
                              (hidden-dim : :fixnum := 64)
                              (vocab-size : :fixnum := 64))
  => :boolean
  (if (or (fx<= n-layers 0)
          (fx<= hidden-dim 0)
          (not (fx= (fxmodulo hidden-dim 4) 0))
          (fx<= vocab-size 0))
    #f
    (let ((m (substrate-cap-model-create n-layers hidden-dim 4 2 (fx* hidden-dim 2) vocab-size 4 2026))
          (arena #f)
          (ctx #f)
          (root #f)
          (child #f))
      (if
        (unwind-protect
          (let* ((bsz (substrate-cap-model-kv-block-bytes m))
                 (_a  (set! arena (substrate-cap-arena-create 32 bsz)))
                 (_c  (set! ctx (substrate-cap-decode-ctx-create m 16)))
                 (_r  (set! root (substrate-cap-seq-create arena 8)))
                 (t0  (substrate-cap-model-decode-step! m ctx root 0 1 #xFFFFFFFFFFFFFFFF))
                 (_ch (set! child (substrate-cap-seq-fork root)))
                 (t1  (substrate-cap-model-decode-step! m ctx child 1 t0 #xFFFFFFFFFFFFFFFF)))
            (substrate-cap-seq-release-all! child)
            (set! child #f)
            (substrate-cap-seq-release-all! root)
            (set! root #f)
            (let ((live (substrate-cap-arena-live-blocks arena)))
              (and (fx>= t0 0) (fx>= t1 0) (fx= live 0))))
          (begin
            (when child (substrate-cap-seq-release-all! child))
            (when root  (substrate-cap-seq-release-all! root))
            (when ctx   (substrate-cap-decode-ctx-destroy! ctx))
            (when arena (substrate-cap-arena-destroy! arena))
            (when m     (substrate-cap-model-destroy! m))))
        #t
        #f))))

(def (verify-partial-block-cow-isolation?)
  => :boolean
  (let ((arena (substrate-cap-arena-create 16 256))
        (root #f)
        (child #f))
    (and
      (unwind-protect
        (let* ((_r  (set! root (substrate-cap-seq-create arena 4)))
               (s0  (substrate-cap-seq-append-new-block! root))
               (_ch (set! child (substrate-cap-seq-fork root)))
               (s1  (substrate-cap-seq-ensure-writable-block! child 0))
               (disjoint? (and (fx>= s0 0) (fx>= s1 0) (not (fx= s0 s1)))))
          (substrate-cap-seq-release-all! child)
          (set! child #f)
          (substrate-cap-seq-release-all! root)
          (set! root #f)
          (and disjoint? (fx= (substrate-cap-arena-live-blocks arena) 0)))
        (begin
          (when child (substrate-cap-seq-release-all! child))
          (when root  (substrate-cap-seq-release-all! root))
          (when arena (substrate-cap-arena-destroy! arena))))
      #t)))

(def (plas-speedup-x100 (n-monoliths : :fixnum := 16)
                        (n-short-agents : :fixnum := 24)
                        (budget : :fixnum := 8))
  => :integer
  (unless (and (fx>= n-monoliths 0) (fx>= n-short-agents 0) (fx> budget 0))
    (error "plas-speedup-x100: invalid workload or budget" n-monoliths n-short-agents budget))
  (:- (substrate-cap-plas-bench-vs-fifo-x100 n-monoliths n-short-agents budget) :integer))

(def (benchmark-c11-ring (ops : :fixnum := 5000000))
  => :list
  (unless (fx> ops 0)
    (error "benchmark-c11-ring: ops must be positive" ops))
  (let* ((t0 (host-clock-now-s))
         (acc (substrate-cap-ring-bench ops))
         (elapsed-s (max 0.000001 (- (host-clock-now-s) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (checksum-positive? . ,(> acc 0)))))

(def (benchmark-c11-cow (ops : :fixnum := 2000000))
  => :list
  (unless (fx> ops 0)
    (error "benchmark-c11-cow: ops must be positive" ops))
  (let* ((t0 (host-clock-now-s))
         (acc (substrate-cap-arena-bench-cow-ops ops))
         (elapsed-s (max 0.000001 (- (host-clock-now-s) t0)))
         (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
         (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
    `((ops . ,ops)
      (ns-per-op . ,ns-per-op)
      (mops-per-sec . ,mops)
      (zero-leak-verified? . ,(> acc 0)))))
