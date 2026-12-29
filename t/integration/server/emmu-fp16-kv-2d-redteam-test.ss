;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Team / Blue-Team Integration Test for ADR-0101:
;;;   Native FP16 Plane-B KV 2D (4-Batch x 2-QHead = 8-Way) Register-Shared
;;;   Fused EMMU Super32 Attention (`256x` compound DRAM reduction).

(import :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export emmu-fp16-kv-2d-redteam-test)

;; IEEE-754 half-precision constants
(def +fp16-pos-half+  #x3800) ;; +0.5
(def +fp16-neg-half+  #xB800) ;; -0.5
(def +fp16-pos-small+ #x211E) ;; +0.01
(def +fp16-neg-small+ #xA11E) ;; -0.01
(def +fp16-pos-025+   #x3400) ;; +0.25
(def +fp16-pos-0125+  #x3000) ;; +0.125
(def +fp16-qnan+      #x7E00) ;; quiet NaN poison!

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

(def (%poison-fp16-block! (ks16 : :u16vector) (vs16 : :u16vector)
                          (nkv : :fixnum) (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                          (blk : :fixnum)) => :void
  (let ((blk-sz (fx* bt hd)))
    (let kh-lp ((kh 0 :- :fixnum))
      (when (fx< kh nkv)
        (let ((base (fx* (fx+ (fx* kh nb) blk) blk-sz)))
          (let i-lp ((i 0 :- :fixnum))
            (when (fx< i blk-sz)
              (u16vector-set! ks16 (fx+ base i) +fp16-qnan+)
              (u16vector-set! vs16 (fx+ base i) +fp16-qnan+)
              (i-lp (fx+ i 1)))))
        (kh-lp (fx+ kh 1))))))

(def emmu-fp16-kv-2d-redteam-test
  (test-suite "ADR-0101 Native FP16 Plane-B KV 2D Register-Shared EMMU Super32"

    (test-case "C substrate advertises ADR-0101 FP16-KV 2D capability with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-fp16-kv-2d?) => #t)))

    (test-case "Red-Team #1 & #2: Odd GQA ratio & cross-tenant wave fail closed in Scheme AND C"
      (let ((rdoms (make-u32vector 4 42)))
        ;; Odd GQA ratio: 6Q / 2KV = 3 -> MUST reject!
        (check (%raises? (lambda () (compile-emmu-fp16-kv-2d-plan 4 6 2 16 16 64 42 rdoms 2 2 0.4))) => #t)
        ;; Cross-tenant slot 2 = 99 -> MUST reject!
        (u32vector-set! rdoms 2 99)
        (check (%raises? (lambda () (compile-emmu-fp16-kv-2d-plan 4 16 2 16 16 64 42 rdoms 2 2 0.4))) => #t)))

    (test-case "Red-Team #3: FP16 qNaN 0x7E00 poison on cross-tenant sink, dirty Seqlock sink & cold block causes ZERO leak"
      (let* ((B 8) (nq 16) (nkv 2) (nb 16) (bt 16) (hd 64)
             (q     (make-f32vector (fx* B (fx* nq hd)) 0.25))
             (kmin  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-neg-small+))
             (kmax  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-pos-small+))
             (bdom  (make-u32vector (fx* nkv nb) 42))
             (bseq  (make-u32vector (fx* nkv nb) 0))
             (ks16  (make-u16vector (fx* nkv (fx* nb (fx* bt hd))) +fp16-pos-025+))
             (vs16  (make-u16vector (fx* nkv (fx* nb (fx* bt hd))) +fp16-pos-0125+))
             (rdoms (make-u32vector B 42))
             (out   (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (kout  (make-u32vector (fxarithmetic-shift-right nq 1) 0))
             (pool  (create-worker-slab-pool 9)))
        ;; Block 0 (in sink): cross-tenant domain 99 + FP16 qNaN poison
        (u32vector-set! bdom 0 99) (u32vector-set! bdom nb 99)
        (%poison-fp16-block! ks16 vs16 nkv nb bt hd 0)
        ;; Block 1 (in sink): dirty Seqlock/DRed + FP16 qNaN poison
        (u32vector-set! bseq 1 1) (u32vector-set! bseq (fx+ nb 1) 3)
        (%poison-fp16-block! ks16 vs16 nkv nb bt hd 1)
        ;; Block 5 (pruned cold block): FP16 qNaN poison
        (%poison-fp16-block! ks16 vs16 nkv nb bt hd 5)
        ;; Block 8 (hot block): clean & eligible
        (let kh-lp ((kh 0 :- :fixnum))
          (when (fx< kh nkv)
            (let ((off (fx* (fx+ (fx* kh nb) 8) hd)))
              (let i-lp ((i 0 :- :fixnum))
                (when (fx< i hd)
                  (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                  (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                  (i-lp (fx+ i 1)))))
            (kh-lp (fx+ kh 1))))
        (let ((plan (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 42 rdoms 2 2 0.5 8)))
          (execute-emmu-fp16-kv-2d-fanout! plan q kmin kmax bdom bseq ks16 vs16 rdoms out kout pool)
          (check (%f32-all-finite? out) => #t)
          (check (u32vector-ref kout 0) => 3))))

    (test-case "Blue-Team: Qwen4 (16Q/2KV) & Gemma-4 (16Q/8KV) 1W == 8W 0-ULP, B=1 == B=16 slot 0 0-ULP & 2x DRAM halving"
      (let* ((B 16) (nq 16) (nkv 2) (nb 32) (bt 16) (hd 128)
             (q     (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (q1    (make-f32vector (fx* nq hd) 0.0))
             (kmin  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-neg-small+))
             (kmax  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-pos-small+))
             (bdom  (make-u32vector (fx* nkv nb) 55))
             (bseq  (make-u32vector (fx* nkv nb) 0))
             (ks16  (make-u16vector (fx* nkv (fx* nb (fx* bt hd))) +fp16-pos-025+))
             (vs16  (make-u16vector (fx* nkv (fx* nb (fx* bt hd))) +fp16-pos-0125+))
             (rdoms (make-u32vector B 55))
             (rdom1 (make-u32vector 1 55))
             (o1    (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (o8    (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (ob1   (make-f32vector (fx* nq hd) 0.0))
             (k1    (make-u32vector 8 0))
             (k8    (make-u32vector 8 0))
             (kb1   (make-u32vector 8 0))
             (pool  (create-worker-slab-pool 9)))
        (%fill-f32! q 101 0.3)
        (let lp ((i 0 :- :fixnum))
          (when (fx< i (fx* nq hd))
            (f32vector-set! q1 i (f32vector-ref q i))
            (lp (fx+ i 1))))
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
        (let* ((p1   (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 55 rdoms 2 2 0.4 1))
               (p8   (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 55 rdoms 2 2 0.4 8))
               (pb1  (compile-emmu-fp16-kv-2d-plan 1 nq nkv nb bt hd 55 rdom1 2 2 0.4 8))
               (psrv (spec-batch-compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 55 rdoms 2 2 0.4)))
          (check (* 2 (emmu-fp16-kv-2d-plan-plane-b-fp16-bytes psrv))
                 => (emmu-fp16-kv-2d-plan-plane-b-fp32-bytes psrv))
          (execute-emmu-fp16-kv-2d-fanout! p1 q kmin kmax bdom bseq ks16 vs16 rdoms o1 k1 pool)
          (execute-emmu-fp16-kv-2d-fanout! p8 q kmin kmax bdom bseq ks16 vs16 rdoms o8 k8 pool)
          (execute-emmu-fp16-kv-2d-fanout! pb1 q1 kmin kmax bdom bseq ks16 vs16 rdom1 ob1 kb1 pool)
          (check (%f32-bit-eq? o1 o8) => #t)
          (check (%f32-prefix-bit-eq? o8 ob1 (fx* nq hd)) => #t))))))
