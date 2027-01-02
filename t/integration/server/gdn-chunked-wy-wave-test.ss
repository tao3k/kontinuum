;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration test for ADR-0094:
;;;   Stateless Chunked-WY Gated DeltaNet (GDN) Microkernels with Zero-Rollback
;;;   Speculative Prefix Commit + Gerbil-Scheme Dynamic GDN Chunk-Wave Compiler.

(import :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export gdn-chunked-wy-wave-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))

(def (%fill-f32! (v : :f32vector) (seed : :fixnum) (scale : :flonum)) => :void
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum) (s seed :- :fixnum))
      (when (fx< i n)
        (let* ((s2 (%lcg s))
               (u  (fl- (fl/ (exact->inexact (fxand s2 1023)) 512.0) 1.0)))
          (f32vector-set! v i (fl* u scale))
          (lp (fx+ i 1) s2))))))

(def (%f32-copy (src : :f32vector)) => :f32vector
  (let* ((n (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (f32vector-set! dst i (f32vector-ref src i))
        (lp (fx+ i 1))))
    dst))

(def (%f32-bit-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-max-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum) (md 0.0 :- :flonum)) => :flonum
      (if (fx>= i n) md
        (lp (fx+ i 1) (flmax md (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))))))

;; Pure Scheme serial GDN reference for exact prefix & output cross-checking
(def (%serial-gdn-ref! (s-all : :f32vector) (q-all : :f32vector) (k-all : :f32vector)
                       (v-all : :f32vector) (a-all : :f32vector) (b-all : :f32vector)
                       (nh : :fixnum) (T : :fixnum) (steps : :fixnum)
                       (dk : :fixnum) (dv : :fixnum) (out-all : :f32vector)) => :void
  (let ((s-str (fx* dk dv))
        (qk-str (fx* T dk))
        (v-str (fx* T dv)))
    (let hlp ((h 0 :- :fixnum))
      (when (fx< h nh)
        (let ((sb (fx* h s-str))
              (qkb (fx* h qk-str))
              (vb (fx* h v-str))
              (ab (fx* h T)))
          (let tlp ((t 0 :- :fixnum))
            (when (fx< t steps)
              (let ((at (f32vector-ref a-all (fx+ ab t)))
                    (bt (f32vector-ref b-all (fx+ ab t)))
                    (qt (fx+ qkb (fx* t dk)))
                    (kt (fx+ qkb (fx* t dk)))
                    (vt (fx+ vb (fx* t dv)))
                    (ot (fx+ vb (fx* t dv))))
                (let jlp ((j 0 :- :fixnum))
                  (when (fx< j dv)
                    (let* ((pred (let ilp ((i 0 :- :fixnum) (acc 0.0 :- :flonum)) => :flonum
                                   (if (fx>= i dk) acc
                                     (let* ((idx (fx+ sb (fx+ (fx* i dv) j)))
                                            (sd  (fl* at (f32vector-ref s-all idx))))
                                       (f32vector-set! s-all idx sd)
                                       (ilp (fx+ i 1) (fl+ acc (fl* sd (f32vector-ref k-all (fx+ kt i)))))))))
                           (del  (fl* bt (fl- (f32vector-ref v-all (fx+ vt j)) pred)))
                           (ro   (let ilp2 ((i 0 :- :fixnum) (acc 0.0 :- :flonum)) => :flonum
                                   (if (fx>= i dk) acc
                                     (let* ((idx (fx+ sb (fx+ (fx* i dv) j)))
                                            (sn  (fl+ (f32vector-ref s-all idx)
                                                      (fl* (f32vector-ref k-all (fx+ kt i)) del))))
                                       (f32vector-set! s-all idx sn)
                                       (ilp2 (fx+ i 1) (fl+ acc (fl* sn (f32vector-ref q-all (fx+ qt i))))))))))
                      (f32vector-set! out-all (fx+ ot j) ro)
                      (jlp (fx+ j 1))))))
              (tlp (fx+ t 1)))))
        (hlp (fx+ h 1))))))

(def gdn-chunked-wy-wave-test
  (test-suite "ADR-0094 Chunked-WY Gated DeltaNet & Zero-Rollback Prefix Commit"

    (test-case "C substrate capability bits & policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-gdn-chunked-wy?) => #t)
        (check (substrate-has-gdn-prefix-commit?) => #t)))

    (test-case "Gerbil-Scheme dynamic GDN chunk-wave planner (Qwen4-35B-A3B 32 heads x 128x128)"
      (let ((p-spec (spec-batch-compile-gdn-chunk-wave-plan 32 16 128 128 #t))
            (p-pref (spec-batch-compile-gdn-chunk-wave-plan 32 32 128 128 #f)))
        (check (gdn-chunk-wave-plan-mode p-spec) => 'speculative-readonly-verify)
        (check (gdn-chunk-wave-plan-mode p-pref) => 'chunked-prefill-fused)
        (check (gdn-chunk-wave-plan-sweeps-saved p-spec) => 62)
        (check (gdn-chunk-wave-plan-sweeps-saved p-pref) => 126)
        (check (gdn-chunk-wave-plan-cow-saved-bytes p-spec) => 2097152)
        (check (fx<= (gdn-chunk-wave-plan-gram-bytes p-pref) 8192) => #t)))

    (test-case "Read-only eval preserves S_0, partial prefix commit a=5 & reject a=0 match serial ref, 1W == 8W 0-ULP"
      (let* ((nh 16) (T 12) (dk 32) (dv 32)
             (s0    (make-f32vector (fx* nh (fx* dk dv)) 0.0))
             (q     (make-f32vector (fx* nh (fx* T dk)) 0.0))
             (k     (make-f32vector (fx* nh (fx* T dk)) 0.0))
             (v     (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (al    (make-f32vector (fx* nh T) 0.90))
             (be    (make-f32vector (fx* nh T) 0.30))
             (pool  (create-worker-slab-pool 8))
             (p1    (compile-gdn-chunk-wave-plan nh T dk dv #t 1))
             (p8    (compile-gdn-chunk-wave-plan nh T dk dv #t 8)))
        (%fill-f32! s0 11 0.25)
        (%fill-f32! q  22 0.15)
        (%fill-f32! k  33 0.15)
        (%fill-f32! v  44 0.35)
        ;; Inject hard reset alpha=0.0 at t=7 to verify division-free backward decay!
        (let hlp ((h 0 :- :fixnum))
          (when (fx< h nh)
            (f32vector-set! al (fx+ (fx* h T) 7) 0.0)
            (hlp (fx+ h 1))))
        (let ((s-ev1 (%f32-copy s0))
              (s-ev8 (%f32-copy s0))
              (d1    (make-f32vector (fx* nh (fx* T dv)) 0.0))
              (o1    (make-f32vector (fx* nh (fx* T dv)) 0.0))
              (d8    (make-f32vector (fx* nh (fx* T dv)) 0.0))
              (o8    (make-f32vector (fx* nh (fx* T dv)) 0.0))
              (s-ref (%f32-copy s0))
              (o-ref (make-f32vector (fx* nh (fx* T dv)) 0.0)))
          ;; 1. Read-only eval: S_0 bit-identical, 1W == 8W 0-ULP, matches serial ref
          (execute-gdn-wy-eval-fanout! p1 s-ev1 q k v al be d1 o1 pool)
          (execute-gdn-wy-eval-fanout! p8 s-ev8 q k v al be d8 o8 pool)
          (check (%f32-bit-eq? s-ev1 s0) => #t)
          (check (%f32-bit-eq? s-ev8 s0) => #t)
          (check (%f32-bit-eq? o1 o8) => #t)
          (check (%f32-bit-eq? d1 d8) => #t)
          (%serial-gdn-ref! s-ref q k v al be nh T T dk dv o-ref)
          (check (fl< (%f32-max-diff o8 o-ref) 1.0e-4) => #t)
          ;; 2. Zero-rollback rejection (`commit-len = 0`) leaves S_0 untouched
          (check (execute-gdn-wy-commit-prefix-fanout! p8 s-ev8 k d8 al 0 pool) => 0)
          (check (%f32-bit-eq? s-ev8 s0) => #t)
          ;; 3. Partial prefix commit (`commit-len = 5` < T=12): 1W == 8W 0-ULP & matches 5 serial steps!
          (execute-gdn-wy-commit-prefix-fanout! p1 s-ev1 k d1 al 5 pool)
          (execute-gdn-wy-commit-prefix-fanout! p8 s-ev8 k d8 al 5 pool)
          (check (%f32-bit-eq? s-ev1 s-ev8) => #t)
          (let ((s-ref5 (%f32-copy s0))
                (o-tmp  (make-f32vector (fx* nh (fx* T dv)) 0.0)))
            (%serial-gdn-ref! s-ref5 q k v al be nh T 5 dk dv o-tmp)
            (check (fl< (%f32-max-diff s-ev8 s-ref5) 1.0e-4) => #t))
          ;; 4. Fused full commit (`commit-len = T`, crossing alpha=0.0 hard reset): 1W == 8W 0-ULP & matches serial!
          (let ((sf1 (%f32-copy s0))
                (sf8 (%f32-copy s0))
                (df1 (make-f32vector (fx* nh (fx* T dv)) 0.0))
                (of1 (make-f32vector (fx* nh (fx* T dv)) 0.0))
                (df8 (make-f32vector (fx* nh (fx* T dv)) 0.0))
                (of8 (make-f32vector (fx* nh (fx* T dv)) 0.0)))
            (execute-gdn-wy-fused-fanout! p1 sf1 q k v al be df1 of1 pool)
            (execute-gdn-wy-fused-fanout! p8 sf8 q k v al be df8 of8 pool)
            (check (%f32-bit-eq? sf1 sf8) => #t)
            (check (%f32-bit-eq? of1 of8) => #t)
            (check (fl< (%f32-max-diff sf8 s-ref) 1.0e-4) => #t)))))))
