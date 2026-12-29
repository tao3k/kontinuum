;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Actor-Fanout Parity Tests for ADR-0092:
;;;   ARM64 I8MM (`SMMLA`) / `SDOT` `Q6_K` Super-Block GEMM, Fused `Q6_K`
;;;   Down + Residual Add, and Gerbil-Scheme Unified Mixed-Quant FFN Layer Graph.

(import :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/mixed-quant-layer-graph
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export q6k-mixed-quant-layer-test)

(def (%f32-bit-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (if (fx>= i n) #t
               (if (fl= (f32vector-ref a i) (f32vector-ref b i))
                 (lp (fx+ i 1))
                 #f))))))

(def (%make-synth-f32 (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0 :- :fixnum) (s (fx+ seed 1337) :- :fixnum))
      (when (fx< i n)
        (let* ((ns  (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))
               (val (fl* (fl- (fl/ (exact->inexact (fxand ns 2047)) 1024.0) 1.0) 1.25)))
          (f32vector-set! v i val)
          (lp (fx+ i 1) ns))))
    v))

(def (%make-synth-q4k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nsb   (fxarithmetic-shift-right K 8))
         (total (fx* (fx* M nsb) 144))
         (buf   (make-u8vector total 0)))
    (let lp ((sb 0 :- :fixnum) (s (fx+ seed 91) :- :fixnum))
      (when (fx< sb (fx* M nsb))
        (let* ((base (fx* sb 144))
               (dh   (fxior #x2200 (fxand (fx* (fx+ sb 1) 23) #x03FF)))
               (dmh  (fxior #x1E00 (fxand (fx* (fx+ sb 3) 19) #x03FF))))
          (u8vector-set! buf base         (fxand dh #xFF))
          (u8vector-set! buf (fx+ base 1) (fxarithmetic-shift-right dh 8))
          (u8vector-set! buf (fx+ base 2) (fxand dmh #xFF))
          (u8vector-set! buf (fx+ base 3) (fxarithmetic-shift-right dmh 8))
          (let lp-j ((j 4 :- :fixnum) (st s :- :fixnum))
            (if (fx>= j 144)
              (lp (fx+ sb 1) st)
              (let ((ns (fxand (fx+ (fx* st 65539) 1013904223) #x3FFFFFFF)))
                (u8vector-set! buf (fx+ base j) (fxand ns #xFF))
                (lp-j (fx+ j 1) ns)))))))
    buf))

;; Deterministic Q6_K super-block buffer: M * (K/256) * 210 bytes
(def (%make-synth-q6k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nsb   (fxarithmetic-shift-right K 8))
         (total (fx* (fx* M nsb) 210))
         (buf   (make-u8vector total 0)))
    (let lp ((sb 0 :- :fixnum) (s (fx+ seed 53) :- :fixnum))
      (when (fx< sb (fx* M nsb))
        (let* ((base (fx* sb 210))
               (dh   (fxior #x2000 (fxand (fx* (fx+ sb 5) 29) #x03FF))))
          (u8vector-set! buf (fx+ base 208) (fxand dh #xFF))
          (u8vector-set! buf (fx+ base 209) (fxarithmetic-shift-right dh 8))
          (let lp-j ((j 0 :- :fixnum) (st s :- :fixnum))
            (if (fx>= j 208)
              (lp (fx+ sb 1) st)
              (let ((ns (fxand (fx+ (fx* st 65539) 1013904223) #x3FFFFFFF)))
                (u8vector-set! buf (fx+ base j) (fxand ns #xFF))
                (lp-j (fx+ j 1) ns)))))))
    buf))

(def q6k-mixed-quant-layer-test
  (test-suite "ADR-0092 Q6_K I8MM, Fused Residual & Unified Mixed-Quant Layer Graph"
    (test-case "1. Capability manifest advertises Q6_K & Mixed Layer Graph with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (when (substrate-has-i8mm?)
          (check (substrate-has-q6k-i8mm?) => #t)
          (check (substrate-has-mixed-layer-graph?) => #t))
        (let ((pb (spec-batch-compile-mixed-quant-ffn-block-plan 'swiglu 16 2048 2048)))
          (check (mixed-quant-ffn-block-plan-act-symbol pb) => 'swiglu)
          (check (mixed-quant-ffn-block-plan-total-saved-bytes pb) => (+ (* 16 (* 16 2048)) (* 8 (* 16 2048)))))))

    (test-case "2. Q6_K x Q8_0 0-ULP bit-exact parity: SCALAR == SDOT == SMMLA and 1W == 8W"
      (let* ((B 13) (M 75) (K 512)
             (x    (%make-synth-f32 (fx* B K) 19))
             (w    (%make-synth-q6k M K 37))
             (sp   (create-worker-slab-pool 8))
             (p1   (compile-q6k-gemm-plan B M K #f 1))
             (p8   (compile-q6k-gemm-plan B M K #f 8))
             (o-sc (make-f32vector (fx* B M) 0.0))
             (o-sd (make-f32vector (fx* B M) 0.0))
             (o-m1 (make-f32vector (fx* B M) 0.0))
             (o-m8 (make-f32vector (fx* B M) 0.0)))
        (execute-q6k-gemm-plan-fanout! p1 x w o-sc sp +i8mm-mode-scalar+)
        (when (substrate-has-sdot?)
          (execute-q6k-gemm-plan-fanout! p1 x w o-sd sp +i8mm-mode-sdot+)
          (check (%f32-bit-equal? o-sc o-sd) => #t))
        (when (substrate-has-i8mm?)
          (execute-q6k-gemm-plan-fanout! p1 x w o-m1 sp +i8mm-mode-smmla+)
          (execute-q6k-gemm-plan-fanout! p8 x w o-m8 sp +i8mm-mode-smmla+)
          (check (%f32-bit-equal? o-sc o-m1) => #t)
          (check (%f32-bit-equal? o-m1 o-m8) => #t))))

    (test-case "3. Fused Q6_K Down + Residual Add matches Unfused (Q6_K + Residual) with 0-ULP parity"
      (let* ((B 12) (M 67) (K 512)
             (x     (%make-synth-f32 (fx* B K) 41))
             (res   (%make-synth-f32 (fx* B M) 71))
             (w     (%make-synth-q6k M K 83))
             (sp    (create-worker-slab-pool 8))
             (p-no  (compile-q6k-gemm-plan B M K #f 8))
             (p-r1  (compile-q6k-gemm-plan B M K #t 1))
             (p-r8  (compile-q6k-gemm-plan B M K #t 8))
             (unfus (make-f32vector (fx* B M) 0.0))
             (f-sc  (make-f32vector (fx* B M) 0.0))
             (f-1w  (make-f32vector (fx* B M) 0.0))
             (f-8w  (make-f32vector (fx* B M) 0.0)))
        (execute-q6k-gemm-plan-fanout! p-no x w unfus sp)
        (let lp ((i 0 :- :fixnum))
          (when (fx< i (fx* B M))
            (f32vector-set! unfus i (fl+ (f32vector-ref res i) (f32vector-ref unfus i)))
            (lp (fx+ i 1))))
        (execute-q6k-gemm-plan-with-residual-fanout! p-r1 x w res f-sc sp +i8mm-mode-scalar+)
        (execute-q6k-gemm-plan-with-residual-fanout! p-r1 x w res f-1w sp)
        (execute-q6k-gemm-plan-with-residual-fanout! p-r8 x w res f-8w sp)
        (check (%f32-bit-equal? unfus f-sc) => #t)
        (check (%f32-bit-equal? f-sc f-1w) => #t)
        (check (%f32-bit-equal? f-1w f-8w) => #t)))

    (test-case "4. Full Mixed-Quant FFN Block (Q4_K_M Fused SwiGLU/GeGLU -> Q6_K Fused Down+Residual) 1W == 8W"
      (let* ((B 12) (H 256) (Mffn 512)
             (x   (%make-synth-f32 (fx* B H) 101))
             (res (%make-synth-f32 (fx* B H) 103))
             (wg  (%make-synth-q4k Mffn H 107))
             (wu  (%make-synth-q4k Mffn H 109))
             (wd  (%make-synth-q6k H Mffn 113))
             (sp  (create-worker-slab-pool 8)))
        (for-each
          (lambda (act-sym)
            (let* ((p1   (compile-mixed-quant-ffn-block-plan act-sym B H Mffn 1))
                   (p8   (compile-mixed-quant-ffn-block-plan act-sym B H Mffn 8))
                   (mid1 (make-f32vector (fx* B Mffn) 0.0))
                   (mid8 (make-f32vector (fx* B Mffn) 0.0))
                   (y-sc (make-f32vector (fx* B H) 0.0))
                   (y-1w (make-f32vector (fx* B H) 0.0))
                   (y-8w (make-f32vector (fx* B H) 0.0)))
              (execute-mixed-quant-ffn-block-fanout! p1 x res wg wu wd mid1 y-sc sp +i8mm-mode-scalar+)
              (execute-mixed-quant-ffn-block-fanout! p1 x res wg wu wd mid1 y-1w sp)
              (execute-mixed-quant-ffn-block-fanout! p8 x res wg wu wd mid8 y-8w sp)
              (check (%f32-bit-equal? y-sc y-1w) => #t)
              (check (%f32-bit-equal? y-1w y-8w) => #t)))
          '(swiglu geglu))))

    (test-case "5. Fail-closed validation rejects non-256 K in Q6_K and mixed-quant block"
      (check-exception (compile-q6k-gemm-plan 16 128 192 #f) error?)
      (check-exception (compile-mixed-quant-ffn-block-plan 'swiglu 16 256 128) error?))))
