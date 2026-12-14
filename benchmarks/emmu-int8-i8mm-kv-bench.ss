;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Actor-Fanout 8W AOT Benchmark for ADR-0102:
;;;   EMMU Plane-B Q8_0 INT8 KV + ARM64 I8MM (SMMLA) 2D (`512x` compound DRAM cut)
;;;   vs ADR-0101 FP16 2D (`256x`) vs ADR-0100 FP32 1D (`128x`) on:
;;;     - `Qwen4-35B-A3B` (`16Q/2KV, HD=128, 10L GQA`, 8K ctx, `B=16` & `B=32`)
;;;     - `Gemma-4-26B-A4B-it` (`16Q/8KV, HD=256, 30L GQA`, 8K ctx, `B=16`)

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/pipeline-compiler
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor)

(export main)

(def (%now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1.0e6))

(def (%f32-eq? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (let lp ((i 0 :- :fixnum)) => :boolean
    (cond ((fx>= i n) #t)
          ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
          (else #f))))

(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)
(def +fp16-pos-025+   #x3400)
(def +fp16-pos-0125+  #x3000)

(def (%bench-int8-i8mm (label : :string) (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                       (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                       (n-layers : :fixnum) (iters : :fixnum)) => :void
  (let* ((q-sz   (fx* B (fx* nq hd)))
         (m-sz   (fx* nkv nb))
         (tok-sz (fx* m-sz bt))
         (kv-sz  (fx* tok-sz hd))
         (q      (make-f32vector q-sz 0.25))
         (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
         (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
         (bdom   (make-u32vector m-sz 42))
         (bseq   (make-u32vector m-sz 4))
         (ks32   (make-f32vector kv-sz 0.25))
         (vs32   (make-f32vector kv-sz 0.125))
         (ks16   (make-u16vector kv-sz +fp16-pos-025+))
         (vs16   (make-u16vector kv-sz +fp16-pos-0125+))
         (ki8    (make-u8vector kv-sz 0))
         (vi8    (make-u8vector kv-sz 0))
         (ksc    (make-f32vector tok-sz 0.0))
         (vsc    (make-f32vector tok-sz 0.0))
         (rdoms  (make-u32vector B 42))
         (rdom1  (make-u32vector 1 42))
         (o32    (make-f32vector q-sz 0.0))
         (o16    (make-f32vector q-sz 0.0))
         (o1     (make-f32vector q-sz 0.0))
         (o8     (make-f32vector q-sz 0.0))
         (ob1    (make-f32vector (fx* nq hd) 0.0))
         (k32    (make-u32vector nq 0))
         (k16    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (k1     (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (k8     (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (kb1    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (pool   (create-worker-slab-pool 9)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd ki8 ksc)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd vi8 vsc)
    ;; 12 hot interior + 2 sink + 2 local = 16/256 kept (93.75% skip -> 512x compound DRAM cut)
    (let m-lp ((m 0 :- :fixnum))
      (when (fx< m 12)
        (let ((blk (fx+ 10 (fx* m 18))))
          (let kh-lp ((kh 0 :- :fixnum))
            (when (fx< kh nkv)
              (let ((off (fx* (fx+ (fx* kh nb) blk) hd)))
                (let i-lp ((i 0 :- :fixnum))
                  (when (fx< i hd)
                    (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                    (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                    (i-lp (fx+ i 1)))))
              (kh-lp (fx+ kh 1)))))
        (m-lp (fx+ m 1))))
    (let* ((pf32 (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 42 rdoms 2 2 0.25 8))
           (pf16 (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 42 rdoms 2 2 0.25 8))
           (pi1  (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 42 rdoms 2 2 0.25 1))
           (pi8  (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 42 rdoms 2 2 0.25 8))
           (pib1 (compile-emmu-int8-i8mm-kv-2d-plan 1 nq nkv nb bt hd 42 rdom1 2 2 0.25 8)))
      ;; Warmup + invariance checks
      (execute-emmu-fused-pipeline-fanout! pf32 q kmin kmax bdom bseq ks32 vs32 rdoms o32 k32 pool)
      (execute-emmu-fp16-kv-2d-fanout! pf16 q kmin kmax bdom bseq ks16 vs16 rdoms o16 k16 pool)
      (execute-emmu-int8-i8mm-kv-2d-fanout! pi1 q kmin kmax bdom bseq ki8 ksc vi8 vsc rdoms o1 k1 pool)
      (execute-emmu-int8-i8mm-kv-2d-fanout! pi8 q kmin kmax bdom bseq ki8 ksc vi8 vsc rdoms o8 k8 pool)
      (execute-emmu-int8-i8mm-kv-2d-fanout! pib1 q kmin kmax bdom bseq ki8 ksc vi8 vsc rdom1 ob1 kb1 pool)
      (let* ((inv-8w (%f32-eq? o1 o8 q-sz))
             (inv-b1 (%f32-eq? ob1 o8 (fx* nq hd)))
             (t0 (%now-us))
             (_ (let lp ((i 0 :- :fixnum))
                  (when (fx< i iters)
                    (execute-emmu-fused-pipeline-fanout! pf32 q kmin kmax bdom bseq ks32 vs32 rdoms o32 k32 pool)
                    (lp (fx+ i 1)))))
             (us-f32 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (t1 (%now-us))
             (_ (let lp ((i 0 :- :fixnum))
                  (when (fx< i iters)
                    (execute-emmu-fp16-kv-2d-fanout! pf16 q kmin kmax bdom bseq ks16 vs16 rdoms o16 k16 pool)
                    (lp (fx+ i 1)))))
             (us-f16 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (t2 (%now-us))
             (_ (let lp ((i 0 :- :fixnum))
                  (when (fx< i iters)
                    (execute-emmu-int8-i8mm-kv-2d-fanout! pi8 q kmin kmax bdom bseq ki8 ksc vi8 vsc rdoms o8 k8 pool)
                    (lp (fx+ i 1)))))
             (us-i8 (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
             (spd-f32 (fl/ us-f32 us-i8))
             (spd-f16 (fl/ us-f16 us-i8))
             (tok-s   (fl/ (fl* (exact->inexact B) 1.0e6)
                           (fl* us-i8 (exact->inexact n-layers)))))
        (displayln "[" label "] B=" B " kept=" (u32vector-ref k8 0) "/" nb
                   " fp32_8w=" (flround us-f32) "us"
                   " fp16_8w=" (flround us-f16) "us"
                   " int8_i8mm_8w=" (flround us-i8) "us"
                   " vs_f32=" (fl/ (flround (fl* spd-f32 100.0)) 100.0) "x"
                   " vs_f16=" (fl/ (flround (fl* spd-f16 100.0)) 100.0) "x"
                   " equiv_tok_s=" (flround tok-s)
                   " 1w==8w=" inv-8w " b1==bN=" inv-b1)))))

(def (main . _args)
  (displayln "=== ADR-0102 EMMU INT8 I8MM (SMMLA) 2D 512x Full-Stack Actor-Fanout 8W Benchmark ===")
  (displayln "cap_emmu_int8_i8mm_kv=" (substrate-has-emmu-int8-i8mm-kv?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-int8-i8mm "Qwen4-8K-B16"  16 16 2 256 32 128 10 15)
  (%bench-int8-i8mm "Qwen4-8K-B32"  32 16 2 256 32 128 10 10)
  (%bench-int8-i8mm "Gemma4-8K-B16" 16 16 8 256 32 256 30 8)
  (displayln "ADR0102_INT8_I8MM_KV_BENCH_OK"))
