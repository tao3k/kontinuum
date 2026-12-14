;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-FFI Property-Based Testing, Empirical Asymptotic Complexity Verifier
;;; & Allocation-Aware Microbenchmark Engine (`std/testing/property-bench.ss`).
;;;
;;; Highlights:
;;;   1. Deterministic SplitMix-style fixnum PRNG & composable generators so
;;;      every property failure is 100% reproducible from its seed & trial.
;;;   2. Multi-scale empirical complexity verification (`O-const`, `O-log-n`,
;;;      `O-linear`, `O-n-log-n`, `O-quad`) with adaptive timing calibration,
;;;      trimmed lower-quartile medians, OLS log-log slope estimation, and
;;;      strict upper/lower envelope guards.
;;;   3. Exact Gambit heap allocation tracking (`##process-statistics` slot 7)
;;;      and GC counting (slot 6) for hard zero-allocation hot-path gates.

(import "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-vm-statistics))

(export
  ;; Deterministic PRNG
  (struct-out SeedRng)
  make-seed-rng
  rng-next-nat!
  rng-int-range!
  rng-real-range!
  rng-bool!
  ;; Composable PBT generators
  gen-fixnum-range
  gen-flonum-range
  gen-bool
  gen-one-of
  gen-list-of
  gen-s32vector
  gen-f32vector
  gen-f64vector
  gen-u8vector
  gen-token-sequence
  ;; Declarative entry records & POO-merge helper
  (struct-out PropertyEntry)
  (struct-out ComplexityEntry)
  (struct-out BenchmarkEntry)
  make-property-entry
  make-complexity-entry
  make-benchmark-entry
  merge-named-entries
  ;; Runners & report records
  (struct-out PropertyReport)
  (struct-out ComplexityReport)
  (struct-out BenchmarkReport)
  run-property-entry
  run-complexity-entry
  run-benchmark-entry
  ;; Statistical helpers
  compute-log-log-slope
  complexity-class-max-slope
  complexity-class-model-value)

;; -------------------------------------------------------------------------
;; 1. Deterministic Pure-Scheme PRNG (30-bit fixnum safe, zero bignum alloc)
;; -------------------------------------------------------------------------

(defstruct SeedRng (state) transparent: #t)

(def +rng-mask+ #x3FFFFFFF)

(def (make-seed-rng seed)
  (let* ((s (fxand (fx+ (if (exact-integer? seed) seed 1337) #x1B873593) +rng-mask+))
         (st (if (fx= s 0) #x27D4EB2D s)))
    (make-SeedRng st)))

;; XorShift30 + Weyl increment, stays strictly inside 30-bit unsigned fixnum.
(def (rng-next-nat! rng)
  (let* ((x (SeedRng-state rng))
         (x (fxand (fxxor x (fxarithmetic-shift-left x 13)) +rng-mask+))
         (x (fxand (fxxor x (fxarithmetic-shift-right x 17)) +rng-mask+))
         (x (fxand (fxxor x (fxarithmetic-shift-left x 5)) +rng-mask+))
         (x (fxand (fx+ x #x165667B1) +rng-mask+)))
    (set! (SeedRng-state rng) (if (fx= x 0) 1 x))
    x))

(def (rng-int-range! rng lo hi)
  (if (fx>= lo hi)
    lo
    (let ((span (fx+ (fx- hi lo) 1)))
      (fx+ lo (fxmodulo (rng-next-nat! rng) span)))))

(def (rng-real-range! rng lo hi)
  (let* ((u (fl/ (exact->inexact (rng-next-nat! rng))
                 (exact->inexact (fx+ +rng-mask+ 1))))
         (flo (exact->inexact lo))
         (fhi (exact->inexact hi)))
    (fl+ flo (fl* u (fl- fhi flo)))))

(def (rng-bool! rng)
  (fx= (fxand (rng-next-nat! rng) 1) 1))

;; -------------------------------------------------------------------------
;; 2. Composable Property-Based Testing Generators
;; -------------------------------------------------------------------------

(def (gen-fixnum-range lo hi)
  (lambda (rng) (rng-int-range! rng lo hi)))

(def (gen-flonum-range lo hi)
  (lambda (rng) (rng-real-range! rng lo hi)))

(def (gen-bool)
  (lambda (rng) (rng-bool! rng)))

(def (gen-one-of vals)
  (let* ((vec (list->vector vals))
         (n   (vector-length vec)))
    (when (fx<= n 0)
      (error "gen-one-of requires non-empty list"))
    (lambda (rng)
      (vector-ref vec (fxmodulo (rng-next-nat! rng) n)))))

(def (gen-list-of len-lo len-hi elem-gen)
  (lambda (rng)
    (let ((len (rng-int-range! rng len-lo len-hi)))
      (let lp ((i 0) (acc '()))
        (if (fx>= i len)
          (reverse acc)
          (lp (fx+ i 1) (cons (elem-gen rng) acc)))))))

(def (gen-s32vector len-lo len-hi val-lo val-hi)
  (lambda (rng)
    (let* ((len (rng-int-range! rng len-lo len-hi))
           (v   (make-s32vector len 0)))
      (let lp ((i 0))
        (when (fx< i len)
          (s32vector-set! v i (rng-int-range! rng val-lo val-hi))
          (lp (fx+ i 1))))
      v)))

(def (gen-f32vector len-lo len-hi val-lo val-hi)
  (lambda (rng)
    (let* ((len (rng-int-range! rng len-lo len-hi))
           (v   (make-f32vector len 0.0)))
      (let lp ((i 0))
        (when (fx< i len)
          (f32vector-set! v i (rng-real-range! rng val-lo val-hi))
          (lp (fx+ i 1))))
      v)))

(def (gen-f64vector len-lo len-hi val-lo val-hi)
  (lambda (rng)
    (let* ((len (rng-int-range! rng len-lo len-hi))
           (v   (make-f64vector len 0.0)))
      (let lp ((i 0))
        (when (fx< i len)
          (f64vector-set! v i (rng-real-range! rng val-lo val-hi))
          (lp (fx+ i 1))))
      v)))

(def (gen-u8vector len-lo len-hi)
  (lambda (rng)
    (let* ((len (rng-int-range! rng len-lo len-hi))
           (v   (make-u8vector len 0)))
      (let lp ((i 0))
        (when (fx< i len)
          (u8vector-set! v i (fxand (rng-next-nat! rng) #xFF))
          (lp (fx+ i 1))))
      v)))

;; Generates realistic token streams containing recurring motifs so suffix
;; automata, engram tables, and bigram caches exercise both hits and misses.
(def (gen-token-sequence len-lo len-hi vocab-size (motif-len 4))
  (lambda (rng)
    (let* ((len (rng-int-range! rng len-lo len-hi))
           (v   (make-s32vector len 0))
           (ml  (fxmax 2 motif-len))
           (motif (make-s32vector ml 0)))
      (let lp-m ((j 0))
        (when (fx< j ml)
          (s32vector-set! motif j (rng-int-range! rng 1 (fxmax 2 vocab-size)))
          (lp-m (fx+ j 1))))
      (let lp ((i 0))
        (when (fx< i len)
          (if (and (fx<= (fx+ i ml) len)
                   (fx= (fxmodulo (rng-next-nat! rng) 3) 0))
            (begin
              (let lp-c ((j 0))
                (when (fx< j ml)
                  (s32vector-set! v (fx+ i j) (s32vector-ref motif j))
                  (lp-c (fx+ j 1))))
              (lp (fx+ i ml)))
            (begin
              (s32vector-set! v i (rng-int-range! rng 1 (fxmax 2 vocab-size)))
              (lp (fx+ i 1))))))
      v)))

;; -------------------------------------------------------------------------
;; 3. Declarative Specification Entries & POO Inheritance Merger
;; -------------------------------------------------------------------------

;; Each entry holds a name (string/symbol) and a late-bound factory/runner
;; receiving `spec` so child POO specs automatically redirect `engine:` and
;; custom helper slots when inheriting parent specs!

(defstruct PropertyEntry (name trials seed var-names generators predicate)
  transparent: #t)

(defstruct ComplexityEntry
  (name complexity-class sizes min-sample-ms samples max-slope min-slope setup-fn op-fn)
  transparent: #t)

(defstruct BenchmarkEntry
  (name iters warmup samples max-us-per-op max-bytes-per-op setup-fn op-fn baseline-fn)
  transparent: #t)

(def (make-property-entry name trials seed var-names generators predicate)
  (PropertyEntry name trials seed var-names generators predicate))

(def (make-complexity-entry name complexity-class sizes setup-fn op-fn
                            min-sample-ms: (min-sample-ms 1.5)
                            samples: (samples 5)
                            max-slope: (max-slope #f)
                            min-slope: (min-slope #f))
  (let ((cls (normalize-complexity-class complexity-class)))
    (ComplexityEntry name cls sizes
                     (exact->inexact min-sample-ms)
                     samples
                     (if max-slope (exact->inexact max-slope) #f)
                     (if min-slope (exact->inexact min-slope) #f)
                     setup-fn op-fn)))

(def (make-benchmark-entry name setup-fn op-fn
                           iters: (iters 200)
                           warmup: (warmup 20)
                           samples: (samples 5)
                           max-us-per-op: (max-us-per-op #f)
                           max-bytes-per-op: (max-bytes-per-op #f)
                           baseline-fn: (baseline-fn #f))
  (BenchmarkEntry name iters warmup samples
                  (if max-us-per-op (exact->inexact max-us-per-op) #f)
                  (if max-bytes-per-op (exact->inexact max-bytes-per-op) #f)
                  setup-fn op-fn baseline-fn))

(def (entry-name e)
  (cond
    ((PropertyEntry? e)   (PropertyEntry-name e))
    ((ComplexityEntry? e) (ComplexityEntry-name e))
    ((BenchmarkEntry? e)  (BenchmarkEntry-name e))
    (else (error "Unknown verification entry" e))))

;; Merges inherited + local entries while preserving declaration order and
;; allowing child entries with the same name to override parent entries.
(def (merge-named-entries parent-lists local-entries)
  (let* ((all (apply append (append parent-lists (list local-entries))))
         (latest (make-hash-table)))
    (for-each (lambda (e) (hash-put! latest (entry-name e) e)) all)
    (let ((seen (make-hash-table)))
      (let lp ((xs all) (acc '()))
        (if (null? xs)
          (reverse acc)
          (let ((nm (entry-name (car xs))))
            (if (hash-key? seen nm)
              (lp (cdr xs) acc)
              (begin
                (hash-put! seen nm #t)
                (lp (cdr xs) (cons (hash-ref latest nm) acc))))))))))

;; -------------------------------------------------------------------------
;; 4. Property-Based Testing Runner
;; -------------------------------------------------------------------------

(defstruct PropertyReport (name passed? trials seed failed-trial counterexample message)
  transparent: #t)

(def (fmt-msg . parts)
  (call-with-output-string
    (lambda (p)
      (for-each (lambda (x) (display x p)) parts))))

(def (run-property-entry spec entry)
  (let* ((name       (PropertyEntry-name entry))
         (trials     (PropertyEntry-trials entry))
         (seed       (PropertyEntry-seed entry))
         (var-names  (PropertyEntry-var-names entry))
         (generators (PropertyEntry-generators entry))
         (pred       (PropertyEntry-predicate entry))
         (rng        (make-seed-rng seed)))
    (let lp ((t 0))
      (if (fx>= t trials)
        (PropertyReport name #t trials seed #f #f "ok")
        (let* ((vals (map (lambda (g) (g rng)) generators))
               (res  (with-catch
                      (lambda (ex) (cons 'exception ex))
                      (lambda () (apply pred spec vals)))))
          (cond
            ((and (pair? res) (eq? (car res) 'exception))
             (PropertyReport name #f trials seed t
                             (map cons var-names vals)
                             (fmt-msg "exception on trial " t " (seed " seed "): " (cdr res))))
            ((not res)
             (PropertyReport name #f trials seed t
                             (map cons var-names vals)
                             (fmt-msg "property falsified on trial " t " (seed " seed ")")))
            (else
             (lp (fx+ t 1)))))))))

;; -------------------------------------------------------------------------
;; 5. Gambit High-Resolution Timing & Exact Heap Allocation Probes
;; -------------------------------------------------------------------------

;; Returns `(values wall-seconds bytes-allocated gc-count)` from Gambit runtime.
(def (sample-runtime-counters)
  (let ((st (host-os-port-vm-statistics)))
    (values (f64vector-ref st 2)
            (f64vector-ref st 7)
            (f64vector-ref st 6))))

(def (insert-sorted x xs)
  (cond
    ((null? xs) (list x))
    ((< x (car xs)) (cons x xs))
    (else (cons (car xs) (insert-sorted x (cdr xs))))))

(def (sort-ascending xs)
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      acc
      (lp (cdr rem) (insert-sorted (car rem) acc)))))

(def (sorted-quantile xs frac)
  (let* ((s (sort-ascending xs))
         (n (length s)))
    (if (fx= n 0)
      0.0
      (let* ((idx (min (fx- n 1)
                       (max 0 (inexact->exact (floor (fl* frac (exact->inexact n))))))))
        (list-ref s idx)))))

;; Measures one operation with warm-up and `samples` independent batches.
;; Returns `(values q25-ns-per-op median-ns-per-op median-bytes-per-op total-gcs)`.
(def (measure-op-batches op-thunk iters warmup samples)
  ;; Warm-up
  (let lp-w ((i 0))
    (when (fx< i warmup)
      (op-thunk)
      (lp-w (fx+ i 1))))
  ;; Independent sample batches
  (let lp-s ((s 0) (ns-list '()) (bytes-list '()) (gc-acc 0.0))
    (if (fx>= s samples)
      (values (sorted-quantile ns-list 0.25)
              (sorted-quantile ns-list 0.50)
              (sorted-quantile bytes-list 0.50)
              (inexact->exact (round gc-acc)))
      (let-values (((t0 b0 g0) (sample-runtime-counters)))
        (let lp-i ((i 0))
          (when (fx< i iters)
            (op-thunk)
            (lp-i (fx+ i 1))))
        (let-values (((t1 b1 g1) (sample-runtime-counters)))
          (let* ((dt-ns (flmax 1.0 (fl* (fl- t1 t0) 1e9)))
                 (db    (flmax 0.0 (fl- b1 b0)))
                 (dg    (flmax 0.0 (fl- g1 g0)))
                 (fi    (exact->inexact (fxmax 1 iters))))
            (lp-s (fx+ s 1)
                  (cons (fl/ dt-ns fi) ns-list)
                  (cons (fl/ db fi) bytes-list)
                  (fl+ gc-acc dg))))))))

;; Calibrates iteration count so each measurement batch runs for at least
;; `min-sample-ms` milliseconds, avoiding timer-resolution distortion on fast
;; `O(1)` operations while capping very slow sizes.
(def (calibrate-iters op-thunk min-sample-ms)
  (let ((target-sec (fl* (exact->inexact min-sample-ms) 1e-3)))
    ;; Single warm-up probe
    (op-thunk)
    (let lp ((k 1))
      (let-values (((t0 _b0 _g0) (sample-runtime-counters)))
        (let lp-i ((i 0))
          (when (fx< i k)
            (op-thunk)
            (lp-i (fx+ i 1))))
        (let-values (((t1 _b1 _g1) (sample-runtime-counters)))
          (let ((dt (fl- t1 t0)))
            (cond
              ((fl>= dt target-sec) k)
              ((fx>= k 200000) k)
              ((fl<= dt 1e-6) (lp (fxmin 200000 (fx* k 8))))
              (else
               (let* ((est (inexact->exact (ceiling (fl* (exact->inexact k)
                                                         (fl/ target-sec dt)))))
                      (next-k (fxmin 200000 (fxmax (fx* k 2) est))))
                 (if (fx>= next-k 200000)
                   200000
                   next-k))))))))))

;; -------------------------------------------------------------------------
;; 6. Empirical Asymptotic Time-Complexity Verifier
;; -------------------------------------------------------------------------

(def (complexity-class-max-slope cls)
  (case (normalize-complexity-class cls)
    ((O-const)   0.35)
    ((O-log-n)   0.55)
    ((O-linear)  1.35)
    ((O-n-log-n) 1.55)
    ((O-quad)    2.35)))

(def (complexity-class-model-value cls n)
  (let ((fn (exact->inexact (max 2 n))))
    (case (normalize-complexity-class cls)
      ((O-const)   1.0)
      ((O-log-n)   (fl/ (fllog fn) (fllog 2.0)))
      ((O-linear)  fn)
      ((O-n-log-n) (fl* fn (fl/ (fllog fn) (fllog 2.0))))
      ((O-quad)    (fl* fn fn)))))

;; Ordinary Least Squares log-log slope `p` in `T(N) ~ c * N^p`.
(def (compute-log-log-slope sizes times-ns)
  (let* ((xs (map (lambda (n) (fllog (exact->inexact (max 1 n)))) sizes))
         (ys (map (lambda (t) (fllog (flmax 1.0 (exact->inexact t)))) times-ns))
         (k  (exact->inexact (length xs)))
         (mx (fl/ (foldl fl+ 0.0 xs) k))
         (my (fl/ (foldl fl+ 0.0 ys) k)))
    (let lp ((lx xs) (ly ys) (num 0.0) (den 0.0))
      (if (null? lx)
        (if (fl> den 1e-12) (fl/ num den) 0.0)
        (let ((dx (fl- (car lx) mx))
              (dy (fl- (car ly) my)))
          (lp (cdr lx) (cdr ly)
              (fl+ num (fl* dx dy))
              (fl+ den (fl* dx dx))))))))

(defstruct ComplexityReport
  (name complexity-class passed? sizes ns-per-op empirical-slope max-slope min-slope
        normalized-spread bytes-per-op message)
  transparent: #t)

(def (run-complexity-entry spec entry)
  (let* ((name     (ComplexityEntry-name entry))
         (cls      (ComplexityEntry-complexity-class entry))
         (sizes    (ComplexityEntry-sizes entry))
         (min-ms   (ComplexityEntry-min-sample-ms entry))
         (samples  (ComplexityEntry-samples entry))
         (max-slp  (or (ComplexityEntry-max-slope entry)
                       (complexity-class-max-slope cls)))
         (min-slp  (ComplexityEntry-min-slope entry))
         (setup-fn (ComplexityEntry-setup-fn entry))
         (op-fn    (ComplexityEntry-op-fn entry)))
    (when (fx< (length sizes) 2)
      (error "Complexity law requires at least 2 input sizes" name sizes))
    (let lp ((rem sizes) (ns-acc '()) (b-acc '()))
      (if (null? rem)
        (let* ((ns-list (reverse ns-acc))
               (b-list  (reverse b-acc))
               (slope   (compute-log-log-slope sizes ns-list))
               (norms   (map (lambda (n t)
                               (fl/ t (complexity-class-model-value cls n)))
                             sizes ns-list))
               (nmin    (foldl flmin (car norms) (cdr norms)))
               (nmax    (foldl flmax (car norms) (cdr norms)))
               (spread  (if (fl> nmin 1e-12) (fl/ nmax nmin) 1.0))
               (hi-ok?  (fl<= slope max-slp))
               (lo-ok?  (or (not min-slp) (fl>= slope min-slp)))
               (ok?     (and hi-ok? lo-ok?))
               (msg     (cond
                          ((not hi-ok?)
                           (fmt-msg "empirical slope " slope " exceeds " cls
                                    " upper bound " max-slp
                                    " (sizes=" sizes " ns/op=" ns-list ")"))
                          ((not lo-ok?)
                           (fmt-msg "empirical slope " slope " below lower bound " min-slp
                                    " (sizes=" sizes " ns/op=" ns-list ")"))
                          (else "ok"))))
          (ComplexityReport name cls ok? sizes ns-list slope max-slp min-slp spread b-list msg))
        (let* ((n      (car rem))
               (fx     (setup-fn spec n))
               (thunk  (lambda () (op-fn spec fx n)))
               (iters  (calibrate-iters thunk min-ms)))
          (let-values (((q25-ns _med-ns med-bytes _gcs)
                        (measure-op-batches thunk iters (fxmax 2 (fxquotient iters 4)) samples)))
            (lp (cdr rem) (cons q25-ns ns-acc) (cons med-bytes b-acc))))))))

;; -------------------------------------------------------------------------
;; 7. Allocation-Aware Microbenchmark Runner
;; -------------------------------------------------------------------------

(defstruct BenchmarkReport
  (name passed? iters us-per-op ops-per-sec bytes-per-op gc-count
        max-us-per-op max-bytes-per-op message)
  transparent: #t)

(def (run-benchmark-entry spec entry)
  (let* ((name     (BenchmarkEntry-name entry))
         (iters    (BenchmarkEntry-iters entry))
         (warmup   (BenchmarkEntry-warmup entry))
         (samples  (BenchmarkEntry-samples entry))
         (max-us   (BenchmarkEntry-max-us-per-op entry))
         (max-b    (BenchmarkEntry-max-bytes-per-op entry))
         (setup-fn (BenchmarkEntry-setup-fn entry))
         (op-fn    (BenchmarkEntry-op-fn entry))
         (base-fn  (BenchmarkEntry-baseline-fn entry))
         (fx       (setup-fn spec))
         (thunk    (lambda () (op-fn spec fx)))
         (base-bytes
          (if base-fn
            (let-values (((_q _m b _g)
                          (measure-op-batches (lambda () (base-fn spec fx))
                                              (fxmin iters 1000) 10 3)))
              b)
            0.0)))
    (let-values (((_q25-ns med-ns raw-bytes gcs)
                  (measure-op-batches thunk iters warmup samples)))
      (let* ((med-bytes   (flmax 0.0 (fl- raw-bytes base-bytes)))
             (us-per-op   (fl/ med-ns 1000.0))
             (ops-per-sec (if (fl> med-ns 0.0) (fl/ 1e9 med-ns) 0.0))
             (time-ok?    (or (not max-us) (fl<= us-per-op max-us)))
             (alloc-ok?   (or (not max-b) (fl<= med-bytes max-b)))
             (ok?         (and time-ok? alloc-ok?))
             (msg         (cond
                            ((not time-ok?)
                             (fmt-msg "latency " us-per-op " us/op exceeds budget " max-us " us/op"))
                            ((not alloc-ok?)
                             (fmt-msg "allocation " med-bytes " bytes/op exceeds budget " max-b " bytes/op"))
                            (else "ok"))))
        (BenchmarkReport name ok? iters us-per-op ops-per-sec med-bytes gcs
                         max-us max-b msg)))))
