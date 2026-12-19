;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Actor-Fanout 8W AOT Benchmark for ADR-0101:
;;;   Native FP16 Plane-B KV 2D (4-Batch x 2-QHead = 8-Way) Register-Shared
;;;   Fused EMMU Super32 vs FP32 Plane-B 1D (`Qwen4-35B-A3B` 16Q/2KV &
;;;   `Gemma-4-26B-A4B-it` 16Q/8KV, 8K ctx, 16/256 kept = 256x compound DRAM cut).

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/pipeline-compiler
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor)

(export main)

(def (%now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1.0e6))

(def (%f32-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)
(def +fp16-pos-025+   #x3400)
(def +fp16-pos-0125+  #x3000)

(def (%bench-fp16-2d (label : :string) (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                     (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                     (n-layers : :fixnum) (iters : :fixnum)) => :void
  (let* ((q     (make-f32vector (fx* B (fx* nq hd)) 0.25))
         (kmin  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-neg-small+))
         (kmax  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-pos-small+))
         (bdom  (make-u32vector (fx* nkv nb) 42))
         (bseq  (make-u32vector (fx* nkv nb) 0))
         (ks32  (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.25))
         (vs32  (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.125))
         (ks16  (make-u16vector (fx* nkv (fx* nb (fx* bt hd))) +fp16-pos-025+))
         (vs16  (make-u16vector (fx* nkv (fx* nb (fx* bt hd))) +fp16-pos-0125+))
         (rdoms (make-u32vector B 42))
         (o32   (make-f32vector (fx* B (fx* nq hd)) 0.0))
         (o1    (make-f32vector (fx* B (fx* nq hd)) 0.0))
         (o8    (make-f32vector (fx* B (fx* nq hd)) 0.0))
         (k32   (make-u32vector nq 0))
         (k1    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (k8    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (pool  (create-worker-slab-pool 9)))
    ;; 12 hot interior + 2 sink + 2 local = 16/256 kept (93.75% skip -> 256x compound DRAM cut)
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
    (let ((p32 (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 42 rdoms 2 2 0.5 8))
          (p1  (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 42 rdoms 2 2 0.5 1))
          (p8  (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd 42 rdoms 2 2 0.5 8)))
      (execute-emmu-fused-pipeline-fanout! p32 q kmin kmax bdom bseq ks32 vs32 rdoms o32 k32 pool)
      (execute-emmu-fp16-kv-2d-fanout! p1 q kmin kmax bdom bseq ks16 vs16 rdoms o1 k1 pool)
      (execute-emmu-fp16-kv-2d-fanout! p8 q kmin kmax bdom bseq ks16 vs16 rdoms o8 k8 pool)
      (unless (%f32-eq? o1 o8) (error "ADR-0101 bench: FP16-2D 1W != 8W" label))
      (let* ((t0 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-emmu-fused-pipeline-fanout! p32 q kmin kmax bdom bseq ks32 vs32 rdoms o32 k32 pool)
                     (lp (fx+ i 1)))))
             (u32 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (t1 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-emmu-fp16-kv-2d-fanout! p1 q kmin kmax bdom bseq ks16 vs16 rdoms o1 k1 pool)
                     (lp (fx+ i 1)))))
             (u1 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (t2 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-emmu-fp16-kv-2d-fanout! p8 q kmin kmax bdom bseq ks16 vs16 rdoms o8 k8 pool)
                     (lp (fx+ i 1)))))
             (u8 (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
             (us-tok (fl/ u8 (exact->inexact B)))
             (tks    (fl/ 1.0e6 (fl* us-tok (exact->inexact n-layers)))))
        (displayln "[ADR-0101 FP16-KV-2D " label "] B=" B
                   " kept=" (u32vector-ref k8 0) "/" nb
                   " fp32_8W=" u32 "us fp16_1W=" u1 "us fp16_8W=" u8 "us"
                   " (" us-tok "us/tok/L) fanout=" (fl/ u1 u8) "x vs_fp32_8W=" (fl/ u32 u8) "x"
                   " " n-layers "L_equiv=" tks " tok/s 1W==8W=0-ULP")))))

(def (main . _args)
  (displayln "=== ADR-0101 Native FP16 Plane-B 2D (8-Way) EMMU Super32 8W Benchmark ===")
  (displayln "cap_emmu_fp16_kv_2d=" (substrate-has-emmu-fp16-kv-2d?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-fp16-2d "Qwen4-8K" 16 16 2 256 32 128 10 20)
  (%bench-fp16-2d "Qwen4-8K" 32 16 2 256 32 128 10 15)
  (%bench-fp16-2d "Gemma4-8K" 16 16 8 256 32 256 26 10)
  (displayln "EMMU_FP16_KV_2D_BENCH_OK"))
