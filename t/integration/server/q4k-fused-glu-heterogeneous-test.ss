;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Actor-Fanout Parity Tests for ADR-0091:
;;;   ARM64 I8MM (`SMMLA`) / `SDOT` `Q4_K_M` Super-Block GEMM,
;;;   Zero-Intermediate Fused `Gate + Up + SwiGLU / GeGLU`, and
;;;   Gerbil-Scheme Heterogeneous CPU-GPU Wave-Graph Compiler.

(import :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export q4k-fused-glu-heterogeneous-test)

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
               (val (fl* (fl- (fl/ (exact->inexact (fxand ns 2047)) 1024.0) 1.0) 1.5)))
          (f32vector-set! v i val)
          (lp (fx+ i 1) ns))))
    v))

;; Deterministic Q4_K_M super-block buffer: M * (K/256) * 144 bytes
(def (%make-synth-q4k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nsb   (fxarithmetic-shift-right K 8))
         (total (fx* (fx* M nsb) 144))
         (buf   (make-u8vector total 0)))
    (let lp ((sb 0 :- :fixnum) (s (fx+ seed 91) :- :fixnum))
      (when (fx< sb (fx* M nsb))
        (let* ((base (fx* sb 144))
               (dh   (fxior #x2400 (fxand (fx* (fx+ sb 1) 23) #x03FF)))
               (dmh  (fxior #x2000 (fxand (fx* (fx+ sb 3) 19) #x03FF))))
          (u8vector-set! buf base       (fxand dh #xFF))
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

(def q4k-fused-glu-heterogeneous-test
  (test-suite "ADR-0091 Q4_K_M I8MM, Fused SwiGLU/GeGLU & Heterogeneous Wave-Graph"
    (test-case "1. Capability manifest advertises Q4_K_M & Fused GLU with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (when (substrate-has-i8mm?)
          (check (substrate-has-q4k-i8mm?) => #t)
          (check (substrate-has-fused-glu-i8mm?) => #t))
        (let ((pq (compile-fused-ffn-wave-plan 'swiglu 16 2048 2048))
              (pg (compile-fused-ffn-wave-plan 'geglu  16 3840 3840)))
          (check (fused-ffn-wave-plan-act-kind pq) => +glu-act-swiglu+)
          (check (fused-ffn-wave-plan-act-kind pg) => +glu-act-geglu+)
          (check (fused-ffn-wave-plan-saved-dram-bytes pq) => (* 16 (* 16 2048)))
          (check (fused-ffn-wave-plan-saved-dram-bytes pg) => (* 16 (* 16 3840))))))

    (test-case "2. Q4_K_M x Q8_0 0-ULP bit-exact parity: SCALAR == SDOT == SMMLA and 1W == 8W"
      (let* ((B 13) (M 75) (K 512)
             (x    (%make-synth-f32 (fx* B K) 17))
             (w    (%make-synth-q4k M K 31))
             (sp   (create-worker-slab-pool 8))
             (p1   (compile-fused-ffn-wave-plan 'swiglu B M K 1))
             (p8   (compile-fused-ffn-wave-plan 'swiglu B M K 8))
             (o-sc (make-f32vector (fx* B M) 0.0))
             (o-sd (make-f32vector (fx* B M) 0.0))
             (o-m1 (make-f32vector (fx* B M) 0.0))
             (o-m8 (make-f32vector (fx* B M) 0.0)))
        (execute-q4k-gemm-plan-fanout! p1 x w o-sc sp +i8mm-mode-scalar+)
        (when (substrate-has-sdot?)
          (execute-q4k-gemm-plan-fanout! p1 x w o-sd sp +i8mm-mode-sdot+)
          (check (%f32-bit-equal? o-sc o-sd) => #t))
        (when (substrate-has-i8mm?)
          (execute-q4k-gemm-plan-fanout! p1 x w o-m1 sp +i8mm-mode-smmla+)
          (execute-q4k-gemm-plan-fanout! p8 x w o-m8 sp +i8mm-mode-smmla+)
          (check (%f32-bit-equal? o-sc o-m1) => #t)
          (check (%f32-bit-equal? o-m1 o-m8) => #t))))

    (test-case "3. Zero-Intermediate Fused Q4_K_M SwiGLU (Qwen4) & GeGLU (Gemma-4) 0-ULP parity"
      (let* ((B 12) (M 67) (K 512)
             (x  (%make-synth-f32 (fx* B K) 43))
             (wg (%make-synth-q4k M K 61))
             (wu (%make-synth-q4k M K 79))
             (sp (create-worker-slab-pool 8)))
        (for-each
          (lambda (act-sym)
            (let* ((p1   (compile-fused-ffn-wave-plan act-sym B M K 1))
                   (p8   (compile-fused-ffn-wave-plan act-sym B M K 8))
                   (y-sc (make-f32vector (fx* B M) 0.0))
                   (y-sd (make-f32vector (fx* B M) 0.0))
                   (y-m1 (make-f32vector (fx* B M) 0.0))
                   (y-m8 (make-f32vector (fx* B M) 0.0)))
              (execute-fused-ffn-wave-plan-fanout! p1 x wg wu y-sc sp +i8mm-mode-scalar+)
              (when (substrate-has-sdot?)
                (execute-fused-ffn-wave-plan-fanout! p1 x wg wu y-sd sp +i8mm-mode-sdot+)
                (check (%f32-bit-equal? y-sc y-sd) => #t))
              (when (substrate-has-i8mm?)
                (execute-fused-ffn-wave-plan-fanout! p1 x wg wu y-m1 sp +i8mm-mode-smmla+)
                (execute-fused-ffn-wave-plan-fanout! p8 x wg wu y-m8 sp +i8mm-mode-smmla+)
                (check (%f32-bit-equal? y-sc y-m1) => #t)
                (check (%f32-bit-equal? y-m1 y-m8) => #t))))
          '(swiglu geglu))))

    (test-case "4. Heterogeneous CPU-GPU Split Partitioning & Closed-Loop EMA (Qwen4/Gemma-4 LMH)"
      (let ((pq (spec-batch-compile-heterogeneous-split-plan 151665 1200.0 515.0 8))
            (pg (spec-batch-compile-heterogeneous-split-plan 262144 1200.0 515.0 8))
            (p-cpu (spec-batch-compile-heterogeneous-split-plan 2048 0.0 500.0 8))
            (p-gpu (spec-batch-compile-heterogeneous-split-plan 2048 1200.0 0.0 8)))
        (check (fx= (heterogeneous-split-plan-gpu-row-lo pq) 0) => #t)
        (check (fx= (heterogeneous-split-plan-gpu-row-hi pq) (heterogeneous-split-plan-cpu-row-lo pq)) => #t)
        (check (fx= (heterogeneous-split-plan-cpu-row-hi pq) 151665) => #t)
        (check (fx= (fxmodulo (heterogeneous-split-plan-gpu-row-hi pq) 8) 0) => #t)
        (check (fx= (heterogeneous-split-plan-cpu-row-hi pg) 262144) => #t)
        (check (fx= (fxmodulo (heterogeneous-split-plan-gpu-row-hi pg) 8) 0) => #t)
        (check (fx= (heterogeneous-split-plan-gpu-row-hi p-cpu) 0) => #t)
        (check (fx= (heterogeneous-split-plan-gpu-row-hi p-gpu) 2048) => #t)
        ;; Concurrent GPU+CPU split wave execution writes strictly disjoint slices
        (let* ((M 256)
               (out (make-s32vector M 0))
               (plan (compile-heterogeneous-split-plan M 700.0 300.0 8))
               (done (execute-heterogeneous-split-wave!
                       plan
                       (lambda (lo hi)
                         (let lp ((r lo :- :fixnum))
                           (when (fx< r hi) (s32vector-set! out r (fx+ r 1000)) (lp (fx+ r 1)))))
                       (lambda (lo hi)
                         (let lp ((r lo :- :fixnum))
                           (when (fx< r hi) (s32vector-set! out r (fx+ r 2000)) (lp (fx+ r 1))))))))
          (check done => M)
          (let ((sp (heterogeneous-split-plan-gpu-row-hi plan)))
            (let lp ((r 0 :- :fixnum))
              (when (fx< r M)
                (check (s32vector-ref out r) => (if (fx< r sp) (fx+ r 1000) (fx+ r 2000)))
                (lp (fx+ r 1))))))
        ;; Closed-loop EMA throughput recalibration
        (let ((ema (create-heterogeneous-throughput-ema 1000.0 500.0 0.5)))
          (update-heterogeneous-throughput-ema! ema 1400.0 600.0)
          (check (heterogeneous-throughput-ema-samples ema) => 1)
          (check (fl= (heterogeneous-throughput-ema-gpu-gops ema) 1200.0) => #t)
          (check (fl= (heterogeneous-throughput-ema-cpu-gops ema) 550.0) => #t))))

    (test-case "5. Fail-closed validation rejects bad activation, non-256 K, and negative throughput"
      (check-exception (compile-fused-ffn-wave-plan 'relu 16 128 256) error?)
      (check-exception (compile-fused-ffn-wave-plan 'swiglu 16 128 192) error?)
      (check-exception (compile-heterogeneous-split-plan 256 -1.0 500.0 8) error?))))
