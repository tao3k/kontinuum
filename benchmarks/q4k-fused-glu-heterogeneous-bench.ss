;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; AOT Benchmark for ADR-0091:
;;;   ARM64 I8MM (`SMMLA`) / `SDOT` `Q4_K_M` Super-Block GEMM & Zero-Intermediate
;;;   Fused `Gate + Up + SwiGLU / GeGLU` on `Qwen4-35B-A3B-Q4_K_M` &
;;;   `Gemma-4-26B/31B-Q4_K_M` shapes across Gerbil-Scheme Actor-Fanout Chase-Lev.

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph)

(export main)

(def (%now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1000000.0))

(def (%f32-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (if (fx>= i n) #t
               (if (fl= (f32vector-ref a i) (f32vector-ref b i))
                 (lp (fx+ i 1))
                 #f))))))

(def (%fill-f32 (n : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact (fxand (fx* i 37) 1023)) 512.0) 1.0) 1.4))
        (lp (fx+ i 1))))
    v))

(def (%fill-q4k (M : :fixnum) (K : :fixnum)) => :u8vector
  (let* ((nsb (fxarithmetic-shift-right K 8))
         (buf (make-u8vector (fx* (fx* M nsb) 144) #x5A)))
    (let lp ((sb 0 :- :fixnum))
      (when (fx< sb (fx* M nsb))
        (let ((base (fx* sb 144)))
          (u8vector-set! buf base #x00)
          (u8vector-set! buf (fx+ base 1) #x24)
          (u8vector-set! buf (fx+ base 2) #x00)
          (u8vector-set! buf (fx+ base 3) #x20))
        (lp (fx+ sb 1))))
    buf))

(def (%bench-q4k-fused (label : :string) (act-sym : :symbol)
                       (B : :fixnum) (M : :fixnum) (K : :fixnum)
                       (iters : :fixnum) (sp : worker-slab-pool))
  (let* ((x   (%fill-f32 (fx* B K)))
         (wg  (%fill-q4k M K))
         (wu  (%fill-q4k M K))
         (p1  (compile-fused-ffn-wave-plan act-sym B M K 1))
         (p8  (compile-fused-ffn-wave-plan act-sym B M K 8))
         (y-sd1 (make-f32vector (fx* B M) 0.0))
         (y-mm1 (make-f32vector (fx* B M) 0.0))
         (y-mm8 (make-f32vector (fx* B M) 0.0)))
    (execute-fused-ffn-wave-plan-fanout! p1 x wg wu y-sd1 sp +i8mm-mode-sdot+)
    (execute-fused-ffn-wave-plan-fanout! p1 x wg wu y-mm1 sp +i8mm-mode-smmla+)
    (execute-fused-ffn-wave-plan-fanout! p8 x wg wu y-mm8 sp +i8mm-mode-smmla+)
    (unless (and (%f32-eq? y-sd1 y-mm1) (%f32-eq? y-mm1 y-mm8))
      (error "Fused Q4_K_M GLU 0-ULP parity violation" label))
    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-fused-ffn-wave-plan-fanout! p1 x wg wu y-sd1 sp +i8mm-mode-sdot+)
                   (lp (fx+ i 1)))))
           (sd1-us (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-fused-ffn-wave-plan-fanout! p1 x wg wu y-mm1 sp +i8mm-mode-smmla+)
                   (lp (fx+ i 1)))))
           (mm1-us (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
           (t2 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-fused-ffn-wave-plan-fanout! p8 x wg wu y-mm8 sp +i8mm-mode-smmla+)
                   (lp (fx+ i 1)))))
           (mm8-us (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
           ;; 2 projections (Gate + Up) = 4 * B * M * K MAC-FLOPs
           (gops   (fl/ (fl* 4.0 (fl* (exact->inexact B) (fl* (exact->inexact M) (exact->inexact K))))
                        (fl* mm8-us 1000.0))))
      (displayln "BENCH_Q4K_FUSED " label
                 " act=" act-sym " B=" B " M=" M " K=" K
                 " sdot_1W_us=" (fl/ (flround (fl* sd1-us 10.0)) 10.0)
                 " smmla_1W_us=" (fl/ (flround (fl* mm1-us 10.0)) 10.0)
                 " smmla_8W_us=" (fl/ (flround (fl* mm8-us 10.0)) 10.0)
                 " fanout_scale=" (fl/ (flround (fl* (fl/ mm1-us mm8-us) 100.0)) 100.0) "x"
                 " GOPs=" (fl/ (flround (fl* gops 10.0)) 10.0)
                 " saved_KiB=" (quotient (fused-ffn-wave-plan-saved-dram-bytes p8) 1024)
                 " 0ULP_SDOT_EQ_SMMLA_1W_EQ_8W_OK"))))

(def (main . _args)
  (let ((caps (active-substrate-caps))
        (sp   (create-worker-slab-pool 8)))
    (displayln "SUBSTRATE_Q4K_GLU_CAPS policy_bits=" (substrate-caps-policy-bits caps)
               " q4k_i8mm=" (substrate-has-q4k-i8mm?)
               " fused_glu=" (substrate-has-fused-glu-i8mm?)
               " pool_threads=" (substrate-caps-pool-threads caps))
    (%bench-q4k-fused "Qwen4_SharedFFN_Q4KM_B16"  'swiglu 16 2048 2048 6 sp)
    (%bench-q4k-fused "Qwen4_SharedFFN_Q4KM_B32"  'swiglu 32 2048 2048 4 sp)
    (%bench-q4k-fused "Gemma4_26B_FFN_Q4KM_B16"   'geglu  16 3840 3840 4 sp)
    (%bench-q4k-fused "Gemma4_31B_FFN_Q4KM_B16"   'geglu  16 5376 5376 2 sp)
    (let ((hq (compile-heterogeneous-split-plan 151665 1200.0 515.0 8))
          (hg (compile-heterogeneous-split-plan 262144 1200.0 515.0 8)))
      (displayln "HET_SPLIT Qwen4_LMH_151665 gpu=" (heterogeneous-split-plan-gpu-row-hi hq)
                 " cpu=" (fx- (heterogeneous-split-plan-cpu-row-hi hq) (heterogeneous-split-plan-cpu-row-lo hq))
                 " Gemma4_LMH_262144 gpu=" (heterogeneous-split-plan-gpu-row-hi hg)
                 " cpu=" (fx- (heterogeneous-split-plan-cpu-row-hi hg) (heterogeneous-split-plan-cpu-row-lo hg))))
    (displayln "ALL_ADR0091_BENCH_AND_PARITY_OK")))
