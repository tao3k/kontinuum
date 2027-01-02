;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; AOT Benchmark for ADR-0092:
;;;   ARM64 I8MM (`SMMLA`) / `SDOT` `Q6_K` Super-Block GEMM & Full Mixed-Quant
;;;   FFN Layer Wave Graph (`Q4_K_M` Fused SwiGLU/GeGLU -> `Q6_K` Fused Down+Residual)
;;;   on `Qwen4-35B-A3B` & `Gemma-4-26B/31B` shapes across Actor-Fanout Chase-Lev.

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/mixed-quant-layer-graph)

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
        (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact (fxand (fx* i 37) 1023)) 512.0) 1.0) 1.25))
        (lp (fx+ i 1))))
    v))

(def (%fill-q4k (M : :fixnum) (K : :fixnum)) => :u8vector
  (let* ((nsb (fxarithmetic-shift-right K 8))
         (buf (make-u8vector (fx* (fx* M nsb) 144) #x5A)))
    (let lp ((sb 0 :- :fixnum))
      (when (fx< sb (fx* M nsb))
        (let ((base (fx* sb 144)))
          (u8vector-set! buf base #x00) (u8vector-set! buf (fx+ base 1) #x22)
          (u8vector-set! buf (fx+ base 2) #x00) (u8vector-set! buf (fx+ base 3) #x1E))
        (lp (fx+ sb 1))))
    buf))

(def (%fill-q6k (M : :fixnum) (K : :fixnum)) => :u8vector
  (let* ((nsb (fxarithmetic-shift-right K 8))
         (buf (make-u8vector (fx* (fx* M nsb) 210) #x37)))
    (let lp ((sb 0 :- :fixnum))
      (when (fx< sb (fx* M nsb))
        (let ((base (fx* sb 210)))
          (u8vector-set! buf (fx+ base 208) #x00)
          (u8vector-set! buf (fx+ base 209) #x20))
        (lp (fx+ sb 1))))
    buf))

(def (%bench-q6k (label : :string) (B : :fixnum) (M : :fixnum) (K : :fixnum)
                 (iters : :fixnum) (sp : worker-slab-pool))
  (let* ((x   (%fill-f32 (fx* B K)))
         (w   (%fill-q6k M K))
         (p1  (compile-q6k-gemm-plan B M K #f 1))
         (p8  (compile-q6k-gemm-plan B M K #f 8))
         (o-sd1 (make-f32vector (fx* B M) 0.0))
         (o-mm1 (make-f32vector (fx* B M) 0.0))
         (o-mm8 (make-f32vector (fx* B M) 0.0)))
    (execute-q6k-gemm-plan-fanout! p1 x w o-sd1 sp +i8mm-mode-sdot+)
    (execute-q6k-gemm-plan-fanout! p1 x w o-mm1 sp +i8mm-mode-smmla+)
    (execute-q6k-gemm-plan-fanout! p8 x w o-mm8 sp +i8mm-mode-smmla+)
    (unless (and (%f32-eq? o-sd1 o-mm1) (%f32-eq? o-mm1 o-mm8))
      (error "Q6_K 0-ULP parity violation" label))
    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-q6k-gemm-plan-fanout! p1 x w o-sd1 sp +i8mm-mode-sdot+)
                   (lp (fx+ i 1)))))
           (sd1-us (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-q6k-gemm-plan-fanout! p1 x w o-mm1 sp +i8mm-mode-smmla+)
                   (lp (fx+ i 1)))))
           (mm1-us (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
           (t2 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-q6k-gemm-plan-fanout! p8 x w o-mm8 sp +i8mm-mode-smmla+)
                   (lp (fx+ i 1)))))
           (mm8-us (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
           (gops   (fl/ (fl* 2.0 (fl* (exact->inexact B) (fl* (exact->inexact M) (exact->inexact K))))
                        (fl* mm8-us 1000.0))))
      (displayln "BENCH_Q6K " label " B=" B " M=" M " K=" K
                 " sdot_1W_us=" (fl/ (flround (fl* sd1-us 10.0)) 10.0)
                 " smmla_1W_us=" (fl/ (flround (fl* mm1-us 10.0)) 10.0)
                 " smmla_8W_us=" (fl/ (flround (fl* mm8-us 10.0)) 10.0)
                 " fanout_scale=" (fl/ (flround (fl* (fl/ mm1-us mm8-us) 100.0)) 100.0) "x"
                 " GOPs=" (fl/ (flround (fl* gops 10.0)) 10.0)
                 " 0ULP_SDOT_EQ_SMMLA_1W_EQ_8W_OK"))))

(def (%bench-mixed-block (label : :string) (act-sym : :symbol)
                         (B : :fixnum) (H : :fixnum) (Mffn : :fixnum)
                         (iters : :fixnum) (sp : worker-slab-pool))
  (let* ((x   (%fill-f32 (fx* B H)))
         (res (%fill-f32 (fx* B H)))
         (wg  (%fill-q4k Mffn H))
         (wu  (%fill-q4k Mffn H))
         (wd  (%fill-q6k H Mffn))
         (mid (make-f32vector (fx* B Mffn) 0.0))
         (y1  (make-f32vector (fx* B H) 0.0))
         (y8  (make-f32vector (fx* B H) 0.0))
         (p1  (compile-mixed-quant-ffn-block-plan act-sym B H Mffn 1))
         (p8  (compile-mixed-quant-ffn-block-plan act-sym B H Mffn 8)))
    (execute-mixed-quant-ffn-block-fanout! p1 x res wg wu wd mid y1 sp)
    (execute-mixed-quant-ffn-block-fanout! p8 x res wg wu wd mid y8 sp)
    (unless (%f32-eq? y1 y8) (error "Mixed block 1W == 8W parity violation" label))
    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-mixed-quant-ffn-block-fanout! p1 x res wg wu wd mid y1 sp)
                   (lp (fx+ i 1)))))
           (t1-us (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-mixed-quant-ffn-block-fanout! p8 x res wg wu wd mid y8 sp)
                   (lp (fx+ i 1)))))
           (t8-us (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
           ;; 3 projections (Gate + Up + Down) = 6 * B * H * Mffn FLOPs
           (gops  (fl/ (fl* 6.0 (fl* (exact->inexact B) (fl* (exact->inexact H) (exact->inexact Mffn))))
                       (fl* t8-us 1000.0))))
      (displayln "BENCH_MIXED_FFN " label " act=" act-sym " B=" B " H=" H " Mffn=" Mffn
                 " 1W_us=" (fl/ (flround (fl* t1-us 10.0)) 10.0)
                 " 8W_us=" (fl/ (flround (fl* t8-us 10.0)) 10.0)
                 " fanout_scale=" (fl/ (flround (fl* (fl/ t1-us t8-us) 100.0)) 100.0) "x"
                 " GOPs=" (fl/ (flround (fl* gops 10.0)) 10.0)
                 " saved_KiB=" (quotient (mixed-quant-ffn-block-plan-total-saved-bytes p8) 1024)
                 " 1W_EQ_8W_0ULP_OK"))))

(def (main . _args)
  (let ((caps (active-substrate-caps))
        (sp   (create-worker-slab-pool 8)))
    (displayln "SUBSTRATE_Q6K_CAPS policy_bits=" (substrate-caps-policy-bits caps)
               " q6k_i8mm=" (substrate-has-q6k-i8mm?)
               " mixed_graph=" (substrate-has-mixed-layer-graph?)
               " pool_threads=" (substrate-caps-pool-threads caps))
    (%bench-q6k "Qwen4_Q6K_LMH_Slice8192"   16 8192 2048 4 sp)
    (%bench-q6k "Gemma4_Q6K_LMH_Slice8192"  16 8192 3840 3 sp)
    (%bench-mixed-block "Qwen4_35B_FullFFN_B16"  'swiglu 16 2048 2048 4 sp)
    (%bench-mixed-block "Gemma4_26B_FullFFN_B16" 'geglu  16 3840 3840 2 sp)
    (displayln "ALL_ADR0092_BENCH_AND_PARITY_OK")))
