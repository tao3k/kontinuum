;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Team / Blue-Team Integration Test for ADR-0097:
;;;   Fused Plane-A EMMU Super32 Interval Pruner -> Batched Plane-B Attention,
;;;   Async Dual-Engine CPU-EMMU / GPU-VPT Overlap & Explicit Yuanxu Runtime DI.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/pipeline-compiler
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export emmu-pipeline-and-runtime-di-test)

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

(def (%f32-bit-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-prefix-bit-eq? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (let lp ((i 0 :- :fixnum)) => :boolean
    (cond ((fx>= i n) #t)
          ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
          (else #f))))

(def (%f32-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((flfinite? (f32vector-ref v i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%raises? (thunk : :procedure)) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

;; IEEE-754 half-precision constants: +0.5 = #x3800, -0.5 = #xB800, +0.01 = #x211E, -0.01 = #xA11E
(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)

(def (%poison-kv-block! (ks : :f32vector) (vs : :f32vector)
                        (nkv : :fixnum) (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                        (blk : :fixnum)) => :void
  (let ((blk-sz (fx* bt hd)))
    (let kh-lp ((kh 0 :- :fixnum))
      (when (fx< kh nkv)
        (let ((base (fx* (fx+ (fx* kh nb) blk) blk-sz)))
          (let i-lp ((i 0 :- :fixnum))
            (when (fx< i blk-sz)
              (f32vector-set! ks (fx+ base i) +nan.0)
              (f32vector-set! vs (fx+ base i) +nan.0)
              (i-lp (fx+ i 1)))))
        (kh-lp (fx+ kh 1))))))

(def emmu-pipeline-and-runtime-di-test
  (test-suite "ADR-0097 Fused EMMU Pipeline, Async Dual-Engine Overlap & Explicit Runtime DI"

    (test-case "C substrate advertises ADR-0097 fused pipeline cap with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-fused-pipeline?) => #t)))

    (test-case "Red-Team #1-#3: Cross-tenant sink, dirty Seqlock sink, and cold blocks poisoned with NaN cause ZERO leak"
      (let* ((B 8) (nq 16) (nkv 2) (nb 16) (bt 16) (hd 64)
             (q     (make-f32vector (fx* B (fx* nq hd)) 0.25))
             (kmin  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-neg-small+))
             (kmax  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-pos-small+))
             (bdom  (make-u32vector (fx* nkv nb) 42))
             (bseq  (make-u32vector (fx* nkv nb) 0))
             (ks    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (vs    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (rdoms (make-u32vector B 42))
             (out   (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (kout  (make-u32vector nq 0))
             (pool  (create-worker-slab-pool 9)))
        (%fill-f32! ks 17 0.2)
        (%fill-f32! vs 31 0.3)
        ;; Block 0 (in n_sink=2): Red-Team Attack #1 -> cross-tenant domain 99 + NaN poison!
        (u32vector-set! bdom 0 99)
        (u32vector-set! bdom nb 99)
        (%poison-kv-block! ks vs nkv nb bt hd 0)
        ;; Block 1 (in n_sink=2): Red-Team Attack #2 -> dirty Seqlock/DRed (`seq_ver = 1`) + NaN poison!
        (u32vector-set! bseq 1 1)
        (u32vector-set! bseq (fx+ nb 1) 3)
        (%poison-kv-block! ks vs nkv nb bt hd 1)
        ;; Block 5 (cold block, U(q, B) = 64 * 0.25 * 0.01 / 8 = 0.02 < threshold 0.5): Red-Team Attack #3 -> NaN poison!
        (%poison-kv-block! ks vs nkv nb bt hd 5)
        ;; Block 8 (hot block, [-0.5, +0.5] -> U = 64 * 0.25 * 0.5 / 8 = 1.0 >= 0.5): eligible & clean!
        (let kh-lp ((kh 0 :- :fixnum))
          (when (fx< kh nkv)
            (let ((off (fx* (fx+ (fx* kh nb) 8) hd)))
              (let i-lp ((i 0 :- :fixnum))
                (when (fx< i hd)
                  (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                  (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                  (i-lp (fx+ i 1)))))
            (kh-lp (fx+ kh 1))))
        (let ((plan (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 42 rdoms 2 2 0.5 8)))
          (execute-emmu-fused-pipeline-fanout! plan q kmin kmax bdom bseq ks vs rdoms out kout pool)
          (check (%f32-all-finite? out) => #t)
          ;; Expected kept per qh: block 8 (hot) + blocks 14,15 (n_local=2) = 3 blocks (blocks 0,1 rejected despite sink!)
          (check (u32vector-ref kout 0) => 3))))

    (test-case "Blue-Team #1: Fused Plane-A->Plane-B 1W == 8W 0-ULP & B=1 == B=16 slot 0 0-ULP"
      (let* ((B 16) (nq 16) (nkv 2) (nb 32) (bt 16) (hd 128)
             (q     (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (q1    (make-f32vector (fx* nq hd) 0.0))
             (kmin  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-neg-small+))
             (kmax  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-pos-small+))
             (bdom  (make-u32vector (fx* nkv nb) 55))
             (bseq  (make-u32vector (fx* nkv nb) 0))
             (ks    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (vs    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (rdoms (make-u32vector B 55))
             (rdom1 (make-u32vector 1 55))
             (o1    (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (o8    (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (ob1   (make-f32vector (fx* nq hd) 0.0))
             (k1    (make-u32vector nq 0))
             (k8    (make-u32vector nq 0))
             (kb1   (make-u32vector nq 0))
             (pool  (create-worker-slab-pool 9)))
        (%fill-f32! q 101 0.3)
        (%fill-f32! ks 202 0.25)
        (%fill-f32! vs 303 0.35)
        (let lp ((i 0 :- :fixnum))
          (when (fx< i (fx* nq hd))
            (f32vector-set! q1 i (f32vector-ref q i))
            (lp (fx+ i 1))))
        ;; Mark blocks 6 & 19 as hot
        (for-each
          (lambda (hot-blk)
            (let kh-lp ((kh 0 :- :fixnum))
              (when (fx< kh nkv)
                (let ((off (fx* (fx+ (fx* kh nb) hot-blk) hd)))
                  (let i-lp ((i 0 :- :fixnum))
                    (when (fx< i hd)
                      (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                      (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                      (i-lp (fx+ i 1)))))
                (kh-lp (fx+ kh 1)))))
          '(6 19))
        (let* ((p1   (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 55 rdoms 2 2 0.4 1))
               (p8   (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 55 rdoms 2 2 0.4 8))
               (pb1  (compile-emmu-fused-pipeline-plan 1 nq nkv nb bt hd 55 rdom1 2 2 0.4 8))
               (psrv (spec-batch-compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 55 rdoms 2 2 0.4)))
          (check (emmu-fused-pipeline-plan-n-blocks psrv) => nb)
          (execute-emmu-fused-pipeline-fanout! p1 q kmin kmax bdom bseq ks vs rdoms o1 k1 pool)
          (execute-emmu-fused-pipeline-fanout! p8 q kmin kmax bdom bseq ks vs rdoms o8 k8 pool)
          (execute-emmu-fused-pipeline-fanout! pb1 q1 kmin kmax bdom bseq ks vs rdom1 ob1 kb1 pool)
          (check (%f32-bit-eq? o1 o8) => #t)
          (check (%f32-prefix-bit-eq? o8 ob1 (fx* nq hd)) => #t))))

    (test-case "Red-Team #4 & Blue-Team #2: Dual-Engine Async Overlap causality guards & live execution"
      ;; Fail-closed rejections: cross-tenant, stale epoch, aliased write regions
      (check (%raises? (lambda () (compile-emmu-dual-engine-overlap-plan 42 99 42 7 7 1 2 400 500))) => #t)
      (check (%raises? (lambda () (compile-emmu-dual-engine-overlap-plan 42 42 42 7 6 1 2 400 500))) => #t)
      (check (%raises? (lambda () (compile-emmu-dual-engine-overlap-plan 42 42 42 7 7 2 2 400 500))) => #t)
      ;; Valid overlap execution via spec-batch + async Chase-Lev wave
      (let* ((plan   (spec-batch-compile-emmu-dual-engine-overlap-plan 42 42 42 7 7 1 2 420 580))
             (pool   (create-worker-slab-pool 9))
             (cpu-v  (make-u32vector 8 0))
             (gpu-ok (box #f)))
        (check (emmu-dual-engine-overlap-plan-overlap-est-us plan) => 580)
        (check (emmu-dual-engine-overlap-plan-saved-us plan) => 420)
        (execute-emmu-overlap-wave-fanout!
          plan 8 pool
          (lambda (_wid _slab sidx) (u32vector-set! cpu-v sidx (fx+ sidx 10)))
          (lambda () (set-box! gpu-ok #t))
          8)
        (check (unbox gpu-ok) => #t)
        (check (u32vector-ref cpu-v 0) => 10)
        (check (u32vector-ref cpu-v 7) => 17)))))
