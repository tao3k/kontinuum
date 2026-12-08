;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Hygienic POO Property-Based Testing, Empirical Asymptotic
;;; Time-Complexity Verification & Allocation-Aware Microbenchmark Suite for
;;; all 12 `Std.Algorithms` zero-FFI engines + POO child adapters.

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/smooth-roofline
        :tao3k/kontinuum/std/algorithms/csr-graph
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls
        :tao3k/kontinuum/std/algorithms/stratified-quant
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/spec-roofline
        :tao3k/kontinuum/std/algorithms/plas-tree-reshaper
        :tao3k/kontinuum/runtime/decode/engram-prior
        :tao3k/kontinuum/runtime/decode/l2-latent-propagator)

(export
  std-testing-framework-soundness-test
  std-algorithms-pbt-complexity-bench-test)

;; =========================================================================
;; 1. Declarative POO Verification Specifications for All 12 Std.Algorithms
;; =========================================================================

(define-algorithm-spec SmoothRooflineSpec. [AlgorithmVerificationSpec.]
  (engine: SmoothRooflineOptimizer.)
  (feature: 'smooth-roofline-optimizer)
  (zero-ulp?: #t)
  (properties
    (property "step-us-monotone-in-bytes-and-strictly-positive" (spec)
      (trials: 48) (seed: 101)
      ((b1 (gen-flonum-range 1e5 5e6))
       (db (gen-flonum-range 1e5 5e6)))
      (let* ((eng (.@ spec engine))
             (t1 (.call eng step-us b1 1e9 200.0 10.0 0.85 1.0))
             (t2 (.call eng step-us (fl+ b1 db) 1e9 200.0 10.0 0.85 1.0)))
        (and (fl> t1 0.0) (fl< t1 t2))))
    (property "bw-scale-bounded-in-unit-interval-and-monotone" (spec)
      (trials: 32) (seed: 102)
      ((occ1 (gen-fixnum-range 1 4))
       (occ2 (gen-fixnum-range 4 8)))
      (let* ((eng (.@ spec engine))
             (s1 (.call eng bw-scale occ1 4))
             (s2 (.call eng bw-scale occ2 4)))
        (and (fl> s1 0.0) (fl<= s2 1.0) (fl<= s1 s2)))))
  (complexity
    (complexity-law "step-us-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (cons (.@ (.@ spec engine) step-us) (exact->inexact (* n 1024))))
      (op: (fx _n)
        ((car fx) (cdr fx) 1e9 200.0 10.0 0.85 1.0))))
  (benchmarks
    (benchmark "step-us-hot-loop" (spec)
      (iters: 5000) (samples: 5) (max-us-per-op: 10.0)
      (setup: () (.@ (.@ spec engine) step-us))
      (op: (fn) (fn 1e6 1e9 200.0 10.0 0.85 1.0)))))

(define-algorithm-spec CsrGraphSpec. [AlgorithmVerificationSpec.]
  (engine: CsrGraphAnalyzerBase.)
  (feature: 'csr-graph-analyzer)
  (zero-ulp?: #t)
  (properties
    (property "chain-dag-is-acyclic-with-valid-topo-order" (spec)
      (trials: 24) (seed: 201)
      ((n (gen-fixnum-range 4 32)))
      (let* ((eng (.@ spec engine))
             (edges (let lp ((i 0) (acc '()))
                      (if (fx>= i (fx- n 1)) (reverse acc)
                        (lp (fx+ i 1) (cons (cons i (fx+ i 1)) acc)))))
             (g (.call eng build-dag n edges))
             (topo (.call eng topo-order g)))
        (and (.call eng acyclic? g)
             (list? topo)
             (fx= (length topo) n)))))
  (complexity
    (complexity-law "topo-order-linear-in-vertices" (spec)
      (class: 'O-linear)
      (sizes: (64 128 256 512))
      (setup: (n)
        (let ((edges (let lp ((i 0) (acc '()))
                       (if (fx>= i (fx- n 1)) (reverse acc)
                         (lp (fx+ i 1) (cons (cons i (fx+ i 1)) acc))))))
          (cons (.@ (.@ spec engine) topo-order)
                (.call (.@ spec engine) build-dag n edges))))
      (op: (fx _n)
        ((car fx) (cdr fx))))))

(define-algorithm-spec SphericalConeGumbelSpec. [AlgorithmVerificationSpec.]
  (engine: SphericalConeGumbelPruner.)
  (feature: 'spherical-cone-gumbel-pruning)
  (zero-ulp?: #t)
  (properties
    (property "pruner-preserves-exact-zero-ulp-argmax" (spec)
      (trials: 16) (seed: 301)
      ((h (gen-f32vector 16 16 -1.0 1.0)))
      (let* ((eng (.@ spec engine))
             (V 64) (H 16) (C 4)
             (w (make-f32vector (* V H) 0.0))
             (assign (make-u32vector V 0))
             (rng (make-seed-rng 301)))
        (do ((v 0 (+ v 1))) ((>= v V))
          (u32vector-set! assign v (modulo v C))
          (do ((d 0 (+ d 1))) ((>= d H))
            (f32vector-set! w (+ (* v H) d) (rng-real-range! rng -1.0 1.0))))
        (let* ((idx (.call eng build-index w V H C assign))
               (eval-logit (lambda (v)
                             (let ((base (* v H)))
                               (let lp ((d 0) (s 0.0))
                                 (if (>= d H) s
                                   (lp (+ d 1) (fl+ s (fl* (f32vector-ref w (+ base d))
                                                           (f32vector-ref h d)))))))))
               (best-v 0) (best-s -1e30))
          (do ((v 0 (+ v 1))) ((>= v V))
            (let ((s (eval-logit v)))
              (when (fl> s best-s) (set! best-s s) (set! best-v v))))
          (let ((res (.call eng exact-argmax idx h eval-logit 0.0 42)))
            (= (cone-prune-result-winning-token res) best-v))))))
  (complexity
    (complexity-law "exact-argmax-linear-upper-bound" (spec)
      (class: 'O-linear)
      (sizes: (64 128 256 512))
      (setup: (V)
        (let* ((H 16) (C 8)
               (w (make-f32vector (* V H) 0.0))
               (h (make-f32vector H 0.25))
               (assign (make-u32vector V 0))
               (rng (make-seed-rng (+ 300 V))))
          (do ((v 0 (+ v 1))) ((>= v V))
            (u32vector-set! assign v (modulo v C))
            (do ((d 0 (+ d 1))) ((>= d H))
              (f32vector-set! w (+ (* v H) d) (rng-real-range! rng -0.5 0.5))))
          (list (.@ (.@ spec engine) exact-argmax)
                (.call (.@ spec engine) build-index w V H C assign)
                h
                (lambda (v)
                  (let ((base (* v H)))
                    (let lp ((d 0) (s 0.0))
                      (if (>= d H) s
                        (lp (+ d 1) (fl+ s (fl* (f32vector-ref w (+ base d))
                                                (f32vector-ref h d)))))))))))
      (op: (fx _V)
        ((car fx) (cadr fx) (caddr fx) (cadddr fx) 0.0 42)))))

(define-algorithm-spec ShermanMorrisonRlsSpec. [AlgorithmVerificationSpec.]
  (engine: ShermanMorrisonRlsProjector.)
  (feature: 'sherman-morrison-rls-projector)
  (zero-ulp?: #t)
  (properties
    (property "rank-one-update-preserves-positive-diagonal-and-finite-prediction" (spec)
      (trials: 24) (seed: 401)
      ((x (gen-f64vector 6 6 -1.0 1.0))
       (y (gen-f64vector 4 4 -1.0 1.0)))
      (let* ((eng (.@ spec engine))
             (st (.call eng make-state 6 4 forgetting: 0.99 reg-lambda: 0.5))
             (out (make-f64vector 4 0.0))
             (err (.call eng update! st x y)))
        (.call eng predict! st x out)
        (and (flfinite? err)
             (flfinite? (f64vector-ref out 0))
             (fl> (f64vector-ref (rls-projector-state-P st) 0) 0.0)))))
  (complexity
    (complexity-law "rls-update-quadratic-in-dim" (spec)
      (class: 'O-quad)
      (sizes: (8 16 32 64))
      (setup: (d)
        (let ((st (.call (.@ spec engine) make-state d 4 forgetting: 0.99 reg-lambda: 1.0))
              (x  (make-f64vector d 0.1))
              (y  (make-f64vector 4 0.2)))
          (list (.@ (.@ spec engine) update!) st x y)))
      (op: (fx _d)
        ((car fx) (cadr fx) (caddr fx) (cadddr fx))))))

(define-algorithm-spec StratifiedQuantSpec. [AlgorithmVerificationSpec.]
  (engine: StratifiedQuantCodec.)
  (feature: 'stratified-quant)
  (properties
    (property "directed-fp16-rounding-encloses-exact-value" (spec)
      (trials: 48) (seed: 501)
      ((x (gen-flonum-range -100.0 100.0)))
      (let* ((eng (.@ spec engine))
             (lo (.call eng f16->f32 (.call eng f32->f16-down x)))
             (hi (.call eng f16->f32 (.call eng f32->f16-up x))))
        (and (fl<= lo x) (fl>= hi x)))))
  (complexity
    (complexity-law "pack-unpack-q8-linear-in-head-dim" (spec)
      (class: 'O-linear)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let* ((eng (.@ spec engine))
               (src (make-f32vector n 0.25))
               (dst (make-f32vector n 0.0))
               (buf (make-u8vector (* n 2) 0)))
          (list (.@ eng pack-head!) (.@ eng unpack-head!) src dst buf)))
      (op: (fx n)
        (let ((w ((car fx) (caddr fx) 0 n +tier-mid-q8+ (list-ref fx 4) 0 (* n 2))))
          ((cadr fx) (list-ref fx 4) 0 w +tier-mid-q8+ #f 0 (cadddr fx) 0 n))))))

(define-algorithm-spec IntervalPrunerSpec. [AlgorithmVerificationSpec.]
  (engine: IntervalBoundPruner.)
  (feature: 'interval-pruner)
  (zero-ulp?: #t)
  (properties
    (property "hot-blocks-are-never-false-negative-pruned" (spec)
      (trials: 24) (seed: 601)
      ((hot-idx (gen-fixnum-range 2 11)))
      (let* ((eng (.@ spec engine))
             (nb 16) (d 16)
             (slab (.call eng create nb d))
             (q    (make-f32vector d 0.5))
             (hot  (make-f32vector d 1.0))
             (cold (make-f32vector d -1.0))
             (kept (make-u32vector nb 0))
             (st5  (make-u32vector 5 0)))
        (do ((b 0 (+ b 1))) ((>= b nb))
          (.call eng build-block! slab b (if (or (< b 2) (>= b 12) (= b hot-idx)) hot cold) 1 42 0))
        (let ((ok (.call eng prune! slab q nb 42 2 4 5.0 kept st5))
              (nk (u32vector-ref st5 2)))
          (.call eng close! slab)
          (and (= ok 1)
               (let lp ((i 0))
                 (cond ((>= i nk) #f)
                       ((= (u32vector-ref kept i) hot-idx) #t)
                       (else (lp (+ i 1))))))))))
  (complexity
    (complexity-law "prune-linear-in-block-count" (spec)
      (class: 'O-linear)
      (sizes: (32 128 512 2048))
      (setup: (nb)
        (let* ((eng (.@ spec engine))
               (d 16)
               (slab (.call eng create nb d))
               (q    (make-f32vector d 0.5))
               (cold (make-f32vector d -1.0))
               (kept (make-u32vector nb 0))
               (st5  (make-u32vector 5 0)))
          (do ((b 0 (+ b 1))) ((>= b nb))
            (.call eng build-block! slab b cold 1 42 0))
          (list (.@ eng prune!) slab q kept st5)))
      (op: (fx nb)
        ((car fx) (cadr fx) (caddr fx) nb 42 2 4 5.0 (cadddr fx) (list-ref fx 4))))))

(define-algorithm-spec ContentPackstoreSpec. [AlgorithmVerificationSpec.]
  (engine: ContentAddressedPackStore.)
  (feature: 'content-packstore)
  (zero-ulp?: #t)
  (properties
    (property "crc32c-is-deterministic-and-sensitive-to-single-bit-flip" (spec)
      (trials: 40) (seed: 701)
      ((buf (gen-u8vector 8 128)))
      (let* ((eng (.@ spec engine))
             (c1 (.call eng crc32c buf))
             (c2 (.call eng crc32c buf)))
        (u8vector-set! buf 0 (fxxor (u8vector-ref buf 0) 1))
        (let ((c3 (.call eng crc32c buf)))
          (and (= c1 c2) (not (= c1 c3)))))))
  (complexity
    (complexity-law "crc32c-linear-in-bytes" (spec)
      (class: 'O-linear)
      (sizes: (256 1024 4096 16384))
      (setup: (n) (cons (.@ (.@ spec engine) crc32c) (make-u8vector n 42)))
      (op: (fx _n)
        ((car fx) (cdr fx))))))

(define-algorithm-spec ResidencyVmSpec. [AlgorithmVerificationSpec.]
  (engine: DemandPagedResidencyGovernor.)
  (feature: 'residency-vm)
  (zero-ulp?: #t)
  (properties
    (property "pinned-blocks-are-never-evicted-and-inward-bounds-are-aligned" (spec)
      (trials: 48) (seed: 801)
      ((off (gen-fixnum-range 0 65536))
       (len (gen-fixnum-range 4096 65536))
       (gen (gen-fixnum-range 0 100)))
      (let ((lo (residency-inward-lo off 4096))
            (hi (residency-inward-hi (+ off len) 4096)))
        (and (= (modulo lo 4096) 0)
             (= (modulo hi 4096) 0)
             (>= lo off)
             (<= hi (+ off len))
             (not (residency-evict-admitted? #t gen gen 0 #t))))))
  (complexity
    (complexity-law "evict-admitted-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (n _sz)
        (residency-evict-admitted? #f n n 0 #t))))
  (benchmarks
    (benchmark "evict-admitted-fast-hot-path" (spec)
      (iters: 5000) (samples: 5) (max-us-per-op: 5.0)
      (setup: () #f)
      (op: (_fx)
        (residency-evict-admitted? #f 10 10 0 #t)))))

(define-algorithm-spec QuantCodecSpec. [AlgorithmVerificationSpec.]
  (engine: QuantCodecEngine.)
  (feature: 'quant-codecs)
  (zero-ulp?: #t)
  (properties
    (property "ptq1-quantize-dequant-is-fixed-point-idempotent" (spec)
      (trials: 16) (seed: 901)
      ((x (gen-f32vector 128 128 -1.0 1.0)))
      (let* ((eng (.@ spec engine))
             (p1 (make-u8vector 28 0))
             (d1 (make-f32vector 128 0.0))
             (p2 (make-u8vector 28 0))
             (d2 (make-f32vector 128 0.0)))
        (.call eng ptq1-quantize-dequant! x p1 d1 128)
        (.call eng ptq1-quantize-dequant! d1 p2 d2 128)
        (equal? d1 d2))))
  (complexity
    (complexity-law "fp8-e4m3-dequant-linear-in-elements" (spec)
      (class: 'O-linear)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (list (.@ (.@ spec engine) fp8-e4m3-dequant-u8!)
              (make-u8vector n #x38)
              (make-f32vector n 0.0)))
      (op: (fx n)
        ((car fx) (cadr fx) (caddr fx) n)))))

(define-algorithm-spec SuffixAutomatonSpec. [AlgorithmVerificationSpec.]
  (engine: SuffixTreeDrafter.)
  (feature: 'suffix-tree-drafter)
  (zero-ulp?: #t)
  (properties
    (property "repeated-motif-proposes-exact-continuation" (spec)
      (trials: 32) (seed: 1001)
      ((a (gen-fixnum-range 1 5000))
       (b (gen-fixnum-range 1 5000))
       (c (gen-fixnum-range 1 5000))
       (d (gen-fixnum-range 1 5000)))
      (let* ((eng (.@ spec engine))
             (sd (.call eng create 2 8 256))
             (out (make-s32vector 4 0)))
        (.call eng ingest-list! sd (list a b c d 99999 a b))
        (let ((k (.call eng propose-into! sd 2 out 0 2)))
          (and (>= k 2)
               (= (s32vector-ref out 0) c)
               (= (s32vector-ref out 1) d))))))
  (complexity
    (complexity-law "ring-ingest-amortized-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((sd (.call (.@ spec engine) create 2 8 8192))
              (fn (.@ (.@ spec engine) ingest!)))
          (do ((i 0 (+ i 1))) ((>= i n))
            (fn sd (+ 1 (modulo i 512))))
          (cons fn sd)))
      (op: (fx _n)
        ((car fx) (cdr fx) 77))))
  (benchmarks
    (benchmark "propose-into-fast-hot-path" (spec)
      (iters: 3000) (samples: 5) (max-us-per-op: 15.0)
      (setup: ()
        (let ((sd (.call (.@ spec engine) create 2 8 512))
              (out (make-s32vector 8 0)))
          (.call (.@ spec engine) ingest-list! sd '(11 22 33 44 55 99 11 22 33 66 77 11 22 33))
          (list (.@ (.@ spec engine) propose-into!) sd out)))
      (op: (fx)
        ((car fx) (cadr fx) 4 (caddr fx) 0 2)))))

(define-algorithm-spec NgramEngramSpec. [AlgorithmVerificationSpec.]
  (engine: OpenAddressedEngramPrior.)
  (feature: 'open-addressed-engram-prior)
  (zero-ulp?: #t)
  (properties
    (property "seed-then-query-recovers-seeded-successor" (spec)
      (trials: 32) (seed: 1101)
      ((a (gen-fixnum-range 1 50000))
       (b (gen-fixnum-range 1 50000))
       (c (gen-fixnum-range 1 50000))
       (d (gen-fixnum-range 1 50000)))
      (let* ((eng (.@ spec engine))
             (tbl (.call eng create 1024 4 2 #f))
             (seq (s32vector a b c d 1 a b c))
             (q   (s32vector a b c))
             (ot  (make-u32vector 2 0))
             (os  (make-u16vector 2 0)))
        (.call eng seed-sequence! tbl seq 900)
        (let ((k (.call eng query-into! tbl q 3 ot os 2)))
          (and (>= k 1) (= (u32vector-ref ot 0) d))))))
  (complexity
    (complexity-law "open-addressed-query-const-time-across-table-capacity" (spec)
      (class: 'O-const)
      (sizes: (512 2048 8192 32768))
      (setup: (cap)
        (let* ((eng (.@ spec engine))
               (tbl (.call eng create cap 4 2 #f))
               (seq (s32vector 10 20 30 40 50 60 10 20 30))
               (q   (s32vector 10 20 30))
               (ot  (make-u32vector 2 0))
               (os  (make-u16vector 2 0)))
          (.call eng seed-sequence! tbl seq 800)
          (list (.@ eng query-into!) tbl q ot os)))
      (op: (fx _cap)
        ((car fx) (cadr fx) (caddr fx) 3 (cadddr fx) (list-ref fx 4) 2))))
  (benchmarks
    (benchmark "engram-query-into-fast-hot-path" (spec)
      (iters: 5000) (samples: 5) (max-us-per-op: 10.0)
      (setup: ()
        (let* ((eng (.@ spec engine))
               (tbl (.call eng create 4096 4 2 #f))
               (seq (s32vector 10 20 30 40 50 60 10 20 30))
               (q   (s32vector 10 20 30))
               (ot  (make-u32vector 2 0))
               (os  (make-u16vector 2 0)))
          (.call eng seed-sequence! tbl seq 800)
          (list (.@ eng query-into!) tbl q ot os)))
      (op: (fx)
        ((car fx) (cadr fx) (caddr fx) 3 (cadddr fx) (list-ref fx 4) 2)))))

;; POO-extensible child spec: inherits ALL properties, O(1) complexity law, and
;; microbenchmark from `NgramEngramSpec.` and automatically redirects them
;; to the downstream `runtime/decode` adapter `EngramPriorTable.`!
(define-algorithm-spec DecodeEngramPriorSpec. [NgramEngramSpec.]
  (engine: EngramPriorTable.)
  (feature: 'open-addressed-engram-prior)
  (properties
    (property "platform-budget-admission-bounds-memory-and-returns-valid-table" (spec)
      (trials: 16) (seed: 1150)
      ((cap (gen-one-of '(512 1024 2048 4096))))
      (let ((tbl (.call (.@ spec engine) create cap 4 2 #f)))
        (and tbl (= (.call (.@ spec engine) footprint-bytes cap) (* cap 14)))))))

(define-algorithm-spec LatentPropagatorSpec. [AlgorithmVerificationSpec.]
  (engine: LatentMicroPropagatorBase.)
  (feature: 'latent-micro-propagator)
  (zero-ulp?: #t)
  (properties
    (property "zero-copy-slice-sketch-bit-matches-isolated-row-sketch" (spec)
      (trials: 24) (seed: 1201)
      ((row-idx (gen-fixnum-range 0 5))
       (vec (gen-f32vector 384 384 -2.0 2.0)))
      (let* ((H 64)
             (row (make-f32vector H 0.0))
             (sa (make-f64vector 32 0.0))
             (sb (make-f64vector 32 0.0)))
        (do ((c 0 (+ c 1))) ((>= c H))
          (f32vector-set! row c (f32vector-ref vec (+ (* row-idx H) c))))
        (latent-sketch-hidden-slice-into! vec (* row-idx H) H sa 32)
        (latent-sketch-hidden-into! row H sb 32)
        (let lp ((j 0))
          (if (>= j 32) #t
            (if (fl= (f64vector-ref sa j) (f64vector-ref sb j))
              (lp (+ j 1))
              #f))))))
  (complexity
    (complexity-law "zero-copy-slice-sketch-linear-in-hidden-dim" (spec)
      (class: 'O-linear)
      (sizes: (256 512 1024 2048))
      (setup: (H)
        (let ((flat (make-f32vector (* 4 H) 0.25))
              (sk   (make-f64vector 32 0.0)))
          (cons flat sk)))
      (op: (fx H)
        (latent-sketch-hidden-slice-into! (car fx) (* 2 H) H (cdr fx) 32))))
  (benchmarks
    (benchmark "zero-copy-slice-sketch-H2560-fast" (spec)
      (iters: 500) (samples: 5) (max-us-per-op: 60.0)
      (setup: ()
        (cons (make-f32vector (* 4 2560) 0.125) (make-f64vector 32 0.0)))
      (op: (fx)
        (latent-sketch-hidden-slice-into! (car fx) 2560 2560 (cdr fx) 32)))))

;; POO child spec inheriting `LatentPropagatorSpec.` against `L2LatentMicroPropagator.`!
(define-algorithm-spec DecodeLatentPropagatorSpec. [LatentPropagatorSpec.]
  (engine: L2LatentMicroPropagator.)
  (feature: 'l2-latent-micro-propagator)
  (properties
    (property "child-adapter-creates-bounded-memory-instance" (spec)
      (trials: 8) (seed: 1250)
      ((dim (gen-one-of '(16 32))))
      (let ((st (.call (.@ spec engine) create dim 128 #f)))
        (< (.call (.@ spec engine) memory-bytes st) (* 4 1024 1024))))))

(define-algorithm-spec SpeculativeRooflineSpec. [AlgorithmVerificationSpec.]
  (engine: SpeculativeRooflineSolver.)
  (feature: 'speculative-roofline-solver)
  (zero-ulp?: #t)
  (properties
    (property "coupon-collector-unique-experts-monotone-and-bounded" (spec)
      (trials: 40) (seed: 1301)
      ((b1 (gen-fixnum-range 1 16))
       (db (gen-fixnum-range 0 16)))
      (let* ((eng (.@ spec engine))
             (u1 (.call eng expected-unique-experts +hw-spec-qwen4-35b+ b1))
             (u2 (.call eng expected-unique-experts +hw-spec-qwen4-35b+ (+ b1 db))))
        (and (fl>= u1 8.0) (fl<= u2 256.0) (fl<= u1 (fl+ u2 1e-9)))))
    (property "expected-accept-length-monotone-in-alpha-and-gamma" (spec)
      (trials: 40) (seed: 1302)
      ((g (gen-fixnum-range 1 16))
       (a1 (gen-flonum-range 0.05 0.50))
       (a2 (gen-flonum-range 0.50 0.95)))
      (let* ((eng (.@ spec engine))
             (t1 (.call eng expected-accept-length g a1))
             (t2 (.call eng expected-accept-length g a2)))
        (and (fl>= t1 1.0) (fl<= t1 t2) (fl<= t2 (exact->inexact (+ g 1)))))))
  (complexity
    (complexity-law "estimate-decode-roofline-const-time" (spec)
      (class: 'O-const)
      (sizes: (4 16 64 256))
      (setup: (b) (cons (.@ (.@ spec engine) estimate-roofline) b))
      (op: (fx _b)
        ((car fx) +hw-spec-qwen4-35b+ (cdr fx) 0.75 0.5 165.0))))
  (benchmarks
    (benchmark "estimate-decode-roofline-hot-loop" (spec)
      (iters: 3000) (samples: 5) (max-us-per-op: 10.0)
      (setup: () (.@ (.@ spec engine) estimate-roofline))
      (op: (fn) (fn +hw-spec-qwen4-35b+ 16 0.75 0.5 165.0)))))

(define-algorithm-spec PlasTreeReshaperSpec. [AlgorithmVerificationSpec.]
  (engine: PlasTreeReshaper.)
  (feature: 'plas-tree-reshaper)
  (zero-ulp?: #t)
  (properties
    (property "bw-amortized-score-strictly-favors-free-rider-zero-marginal-experts" (spec)
      (trials: 40) (seed: 1401)
      ((surv (gen-fixnum-range 100 1000))
       (marg (gen-fixnum-range 1 16)))
      (let* ((eng (.@ spec engine))
             (s0 (.call eng bw-amortized-score surv 0 667.0 85.0))
             (sm (.call eng bw-amortized-score surv marg 667.0 85.0)))
        (fl> s0 sm)))
    (property "canonical-sort-is-permutation-invariant-zero-ulp" (spec)
      (trials: 16) (seed: 1402)
      ((t1 (gen-fixnum-range 10 500))
       (t2 (gen-fixnum-range 501 1000))
       (t3 (gen-fixnum-range 1001 1500)))
      (let* ((eng (.@ spec engine))
             (r  (make-draft-candidate 1 0 -1 0 1000 (u8vector 65) #f 'root))
             (c1 (make-draft-candidate t1 1 0 1 800 (u8vector 67) #f 'engram))
             (c2 (make-draft-candidate t2 2 0 1 700 (u8vector 66) #f 'suffix))
             (c3 (make-draft-candidate t3 3 1 2 600 (u8vector 68) #f 'mtp)))
        (let-values (((n-a p-a) (.call eng canonical-sort (list r c1 c2 c3)))
                     ((n-b p-b) (.call eng canonical-sort (list c3 c2 r c1))))
          (and (equal? (map draft-candidate-token-id n-a)
                       (map draft-candidate-token-id n-b))
               (equal? p-a p-b))))))
  (complexity
    (complexity-law "plas-sketch-popcnt-linear-in-words" (spec)
      (class: 'O-linear)
      (sizes: (8 32 128 512))
      (setup: (w)
        (let ((sk (make-plas-sketch w)))
          (plas-sketch-set! sk 3)
          (plas-sketch-set! sk 17)
          (cons (.@ (.@ spec engine) sketch-popcnt) sk)))
      (op: (fx _w)
        ((car fx) (cdr fx))))))

(def +std-test-profile+
  (.o ridge-batch: 32
      expert-sketch-words: 8
      backend-id: "std-testing-synthetic"))

;; POO child specs inheriting `PlasTreeReshaperSpec.` against both concrete regime reshapers!
(define-algorithm-spec SingleUserReshaperSpec. [PlasTreeReshaperSpec.]
  (engine: SingleUserConstantBudgetReshaper.)
  (feature: 'plas-tree-reshaper)
  (properties
    (property "single-user-regime-never-raises-truncation-threshold" (spec)
      (trials: 16) (seed: 1450)
      ((w (gen-one-of '(8 16 32))))
      (= (.call (.@ spec engine) effective-threshold +std-test-profile+ 1 w) 0))))

(define-algorithm-spec CloudTruncateReshaperSpec. [PlasTreeReshaperSpec.]
  (engine: CloudConfidenceTruncateReshaper.)
  (feature: 'plas-tree-reshaper)
  (properties
    (property "cloud-saturated-regime-threshold-monotone-in-tenants" (spec)
      (trials: 16) (seed: 1460)
      ((t1 (gen-fixnum-range 1 8))
       (dt (gen-fixnum-range 1 16)))
      (let* ((eng (.@ spec engine))
             (th1 (.call eng effective-threshold +std-test-profile+ t1 16))
             (th2 (.call eng effective-threshold +std-test-profile+ (+ t1 dt) 16)))
        (and (>= th1 350) (<= th1 th2) (<= th2 850))))))

;; =========================================================================
;; 2. Framework Soundness, Negative Rejection & Macro Hygiene Suite
;; =========================================================================

(def std-testing-framework-soundness-test
  (test-suite "Std.Testing Hygienic Macro Soundness & Negative Complexity Guards"
    (test-case "Negative Complexity Gate: O(N) loop is strictly rejected as O-const"
      (let* ((bad-const-entry
              (make-complexity-entry
               "linear-falsely-claimed-const" 'O-const '(64 256 1024 4096)
               (lambda (_s n) (make-s32vector n 1))
               (lambda (_s v n)
                 (let lp ((i 0) (acc 0))
                   (if (fx>= i n) acc
                     (lp (fx+ i 1) (fx+ acc (s32vector-ref v i))))))
               min-sample-ms: 1.5 samples: 5))
             (rep (run-complexity-entry AlgorithmVerificationSpec. bad-const-entry)))
        (displayln "[STD-COMPLEXITY-NEG] linear-as-O-const | passed="
                   (ComplexityReport-passed? rep)
                   " | slope=" (format-fixed-dec (ComplexityReport-empirical-slope rep))
                   " (max=" (format-fixed-dec (ComplexityReport-max-slope rep)) ")")
        (check (ComplexityReport-passed? rep) => #f)
        (check (fl> (ComplexityReport-empirical-slope rep) 0.65) => #t)))

    (test-case "Negative Complexity Gate: O(N^2) loop is strictly rejected as O-linear"
      (let* ((bad-lin-entry
              (make-complexity-entry
               "quad-falsely-claimed-linear" 'O-linear '(32 64 128 256)
               (lambda (_s _n) #f)
               (lambda (_s _fx n)
                 (let lp-i ((i 0) (acc 0))
                   (if (fx>= i n) acc
                     (let lp-j ((j 0) (a acc))
                       (if (fx>= j n) (lp-i (fx+ i 1) a)
                         (lp-j (fx+ j 1) (fx+ a (fxand (fx+ i j) 7))))))))
               min-sample-ms: 1.5 samples: 5))
             (rep (run-complexity-entry AlgorithmVerificationSpec. bad-lin-entry)))
        (displayln "[STD-COMPLEXITY-NEG] quad-as-O-linear | passed="
                   (ComplexityReport-passed? rep)
                   " | slope=" (format-fixed-dec (ComplexityReport-empirical-slope rep))
                   " (max=" (format-fixed-dec (ComplexityReport-max-slope rep)) ")")
        (check (ComplexityReport-passed? rep) => #f)
        (check (fl> (ComplexityReport-empirical-slope rep) 1.55) => #t)))

    (test-case "Negative PBT Gate: falsifiable property reports reproducible seed & counterexample"
      (let* ((bad-prop
              (make-property-entry
               "intentionally-false-bound" 32 777
               '(x) (list (gen-fixnum-range 0 1000))
               (lambda (_s x) (< x 500))))
             (r1 (run-property-entry AlgorithmVerificationSpec. bad-prop))
             (r2 (run-property-entry AlgorithmVerificationSpec. bad-prop)))
        (check (PropertyReport-passed? r1) => #f)
        (check (PropertyReport-seed r1) => 777)
        (check (PropertyReport-failed-trial r1) => (PropertyReport-failed-trial r2))
        (check (PropertyReport-counterexample r1) => (PropertyReport-counterexample r2))))

    (test-case "Negative Zero-Alloc Gate: allocating closure fails max-bytes-per-op: 0.0"
      (let* ((alloc-bench
              (make-benchmark-entry
               "allocates-vector"
               (lambda (_s) #f)
               (lambda (_s _fx) (make-s32vector 64 0))
               iters: 200 warmup: 10 samples: 5 max-bytes-per-op: 0.0
               baseline-fn: (lambda (_s _fx) #f)))
             (rep (run-benchmark-entry AlgorithmVerificationSpec. alloc-bench)))
        (check (BenchmarkReport-passed? rep) => #f)
        (check (fl> (BenchmarkReport-bytes-per-op rep) 200.0) => #t)))

    (test-case "Standalone Hygienic Macros: check-property, check-complexity & check-benchmark"
      (check-property "addition-commutativity"
        (trials: 32) (seed: 42)
        ((a (gen-fixnum-range -1000 1000))
         (b (gen-fixnum-range -1000 1000)))
        (= (+ a b) (+ b a)))
      (check-complexity "vector-ref-const-time"
        (class: 'O-const)
        (sizes: (64 256 1024 4096))
        (setup: (n) (make-s32vector n 7))
        (op: (v n) (s32vector-ref v (fxquotient n 2))))
      (check-benchmark "fixnum-arith-zero-alloc"
        (iters: 5000) (max-bytes-per-op: 0.0)
        (setup: () 12345)
        (op: (x) (fx+ (fx* x 3) 1))))

    (test-case "POO Spec Inheritance verifies additive composition & dynamic engine rebinding"
      (check (> (length (.@ DecodeEngramPriorSpec. properties))
                (length (.@ NgramEngramSpec. properties))) => #t)
      (check (= (length (.@ DecodeEngramPriorSpec. complexity-laws))
                (length (.@ NgramEngramSpec. complexity-laws))) => #t)
      (check (eq? (.@ DecodeEngramPriorSpec. engine) EngramPriorTable.) => #t)
      (check (> (length (.@ DecodeLatentPropagatorSpec. properties))
                (length (.@ LatentPropagatorSpec. properties))) => #t)
      (check (eq? (.@ DecodeLatentPropagatorSpec. engine) L2LatentMicroPropagator.) => #t))))

;; =========================================================================
;; 3. Declarative Hygienic Test Suite Across All 12 Std.Algorithms + Children
;; =========================================================================

(define-algorithm-test-suite std-algorithms-pbt-complexity-bench-test
  "Std.Algorithms 12-Engine POO PBT, Asymptotic Complexity & Benchmark Suite"
  SmoothRooflineSpec.
  CsrGraphSpec.
  SphericalConeGumbelSpec.
  ShermanMorrisonRlsSpec.
  StratifiedQuantSpec.
  IntervalPrunerSpec.
  ContentPackstoreSpec.
  ResidencyVmSpec.
  QuantCodecSpec.
  SuffixAutomatonSpec.
  NgramEngramSpec.
  DecodeEngramPriorSpec.
  LatentPropagatorSpec.
  DecodeLatentPropagatorSpec.
  SpeculativeRooflineSpec.
  PlasTreeReshaperSpec.
  SingleUserReshaperSpec.
  CloudTruncateReshaperSpec.)
