;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Actor-Fanout 8W AOT Benchmark for ADR-0103:
;;;   EMMU Plane-B Dual-Tier Mixed-Precision KV (`Q8_0` Hot Sink/Local +
;;;   Split-8 Nibble `Q4_0` Warm Interior, `1,024x` compound DRAM cut)
;;;   vs ADR-0102 uniform `Q8_0` (`512x`) vs ADR-0100 FP32 (`128x`) on:
;;;     - `Qwen4-35B-A3B` (`16Q/2KV, HD=128, 10L GQA`, 8K ctx, `B=16` & `B=32`)
;;;     - `Gemma-4-26B-A4B-it` (`16Q/8KV, HD=256, 30L GQA`, 8K ctx, `B=16`)

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/pipeline-compiler
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor)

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

(def (%bench-mixed-kv (label : :string) (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                      (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                      (n-layers : :fixnum) (iters : :fixnum)) => :void
  (let* ((q-sz   (fx* B (fx* nq hd)))
         (m-sz   (fx* nkv nb))
         (tok-sz (fx* m-sz bt))
         (kv8-sz (fx* tok-sz hd))
         (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
         (q      (make-f32vector q-sz 0.25))
         (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
         (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
         (bdom   (make-u32vector m-sz 42))
         (bseq   (make-u32vector m-sz 4))
         (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
         (ks32   (make-f32vector kv8-sz 0.25))
         (vs32   (make-f32vector kv8-sz 0.125))
         (k8     (make-u8vector kv8-sz 0))
         (v8     (make-u8vector kv8-sz 0))
         (k8s    (make-f32vector tok-sz 0.0))
         (v8s    (make-f32vector tok-sz 0.0))
         (k4     (make-u8vector kv4-sz 0))
         (v4     (make-u8vector kv4-sz 0))
         (k4s    (make-f32vector tok-sz 0.0))
         (v4s    (make-f32vector tok-sz 0.0))
         (rdoms  (make-u32vector B 42))
         (rdom1  (make-u32vector 1 42))
         (o32    (make-f32vector q-sz 0.0))
         (oi8    (make-f32vector q-sz 0.0))
         (o1     (make-f32vector q-sz 0.0))
         (o8     (make-f32vector q-sz 0.0))
         (ob1    (make-f32vector (fx* nq hd) 0.0))
         (k32    (make-u32vector nq 0))
         (ki8    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (k1     (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (k8o    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (kb1    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (pool   (create-worker-slab-pool 9)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
    (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
    (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
    ;; 12 hot interior (Q4_WARM) + 2 sink (Q8_HOT) + 2 local (Q8_HOT) = 16/256 kept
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
           (pi8  (compile-emmu-int8-i8mm-kv-2d-plan B nq nkv nb bt hd 42 rdoms 2 2 0.25 8))
           (pm1  (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 42 rdoms btier 2 2 0.25 1))
           (pm8  (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 42 rdoms btier 2 2 0.25 8))
           (pmb1 (compile-emmu-mixed-kv-2d-plan 1 nq nkv nb bt hd 42 rdom1 btier 2 2 0.25 8)))
      (execute-emmu-fused-pipeline-fanout! pf32 q kmin kmax bdom bseq ks32 vs32 rdoms o32 k32 pool)
      (execute-emmu-int8-i8mm-kv-2d-fanout! pi8 q kmin kmax bdom bseq k8 k8s v8 v8s rdoms oi8 ki8 pool)
      (execute-emmu-mixed-kv-2d-fanout! pm1 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o1 k1 pool)
      (execute-emmu-mixed-kv-2d-fanout! pm8 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o8 k8o pool)
      (execute-emmu-mixed-kv-2d-fanout! pmb1 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdom1 ob1 kb1 pool)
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
                    (execute-emmu-int8-i8mm-kv-2d-fanout! pi8 q kmin kmax bdom bseq k8 k8s v8 v8s rdoms oi8 ki8 pool)
                    (lp (fx+ i 1)))))
             (us-i8 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (t2 (%now-us))
             (_ (let lp ((i 0 :- :fixnum))
                  (when (fx< i iters)
                    (execute-emmu-mixed-kv-2d-fanout! pm8 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o8 k8o pool)
                    (lp (fx+ i 1)))))
             (us-mix (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
             (spd-f32 (fl/ us-f32 us-mix))
             (spd-i8  (fl/ us-i8  us-mix))
             (tok-s   (fl/ (fl* (exact->inexact B) 1.0e6)
                           (fl* us-mix (exact->inexact n-layers)))))
        (displayln "[" label "] B=" B " kept=" (u32vector-ref k8o 0) "/" nb
                   " dram_pct_vs_q8=" (quotient (* (emmu-mixed-kv-2d-plan-plane-b-mixed-bytes pm8) 100)
                                                (emmu-mixed-kv-2d-plan-plane-b-q8-bytes pm8)) "%"
                   " fp32_8w=" (flround us-f32) "us"
                   " int8_8w=" (flround us-i8) "us"
                   " mixed1024x_8w=" (flround us-mix) "us"
                   " vs_f32=" (fl/ (flround (fl* spd-f32 100.0)) 100.0) "x"
                   " vs_i8="  (fl/ (flround (fl* spd-i8  100.0)) 100.0) "x"
                   " equiv_tok_s=" (flround tok-s)
                   " 1w==8w=" inv-8w " b1==bN=" inv-b1)))))

(def (main . _args)
  (displayln "=== ADR-0103 EMMU Dual-Tier Mixed KV (Q8_0 Hot + Q4_0 Warm) 1,024x Full-Stack 8W Benchmark ===")
  (displayln "cap_emmu_mixed_kv_1024x=" (substrate-has-emmu-mixed-kv-1024x?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-mixed-kv "Qwen4-8K-B16"  16 16 2 256 32 128 10 15)
  (%bench-mixed-kv "Qwen4-8K-B32"  32 16 2 256 32 128 10 10)
  (%bench-mixed-kv "Gemma4-8K-B16" 16 16 8 256 32 256 30 8)
  (displayln "ADR0103_MIXED_KV_1024X_BENCH_OK"))
