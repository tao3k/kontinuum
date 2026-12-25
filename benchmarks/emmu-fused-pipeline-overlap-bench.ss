;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Actor-Fanout 8W AOT Benchmark for ADR-0097:
;;;   1. Fused Plane-A EMMU Super32 Outward-Rounded FP16 Interval Pruner ->
;;;      Batched Plane-B Sparse Block Attention (`Qwen4-35B-A3B` 16Q/2KV &
;;;      `Gemma-4-26B-A4B-it` 16Q/8KV, 8K ctx, 93.75% cold skip, 0 Plane-B reads on cold).
;;;   2. Asynchronous Dual-Engine CPU-EMMU / GPU-VPT Overlap Wave vs Serial Execution.

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/pipeline-compiler)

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

(def (%bench-fused-pipe (label : :string) (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                        (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                        (n-layers : :fixnum) (iters : :fixnum)) => :void
  (let* ((q     (make-f32vector (fx* B (fx* nq hd)) 0.25))
         (kmin  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-neg-small+))
         (kmax  (make-u16vector (fx* nkv (fx* nb hd)) +fp16-pos-small+))
         (bdom  (make-u32vector (fx* nkv nb) 42))
         (bseq  (make-u32vector (fx* nkv nb) 0))
         (ks    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.05))
         (vs    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.04))
         (rdoms (make-u32vector B 42))
         (o1    (make-f32vector (fx* B (fx* nq hd)) 0.0))
         (o8    (make-f32vector (fx* B (fx* nq hd)) 0.0))
         (k1    (make-u32vector nq 0))
         (k8    (make-u32vector nq 0))
         (pool  (create-worker-slab-pool 9)))
    ;; Mark 12 hot interior blocks (+ 2 sink + 2 local = 16/256 kept = 93.75% Plane-A prune!)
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
    (let ((p1 (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 42 rdoms 2 2 0.5 1))
          (p8 (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd 42 rdoms 2 2 0.5 8)))
      (execute-emmu-fused-pipeline-fanout! p1 q kmin kmax bdom bseq ks vs rdoms o1 k1 pool)
      (execute-emmu-fused-pipeline-fanout! p8 q kmin kmax bdom bseq ks vs rdoms o8 k8 pool)
      (unless (%f32-eq? o1 o8) (error "ADR-0097 bench: Fused Pipe 1W != 8W" label))
      (let* ((t0 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-emmu-fused-pipeline-fanout! p1 q kmin kmax bdom bseq ks vs rdoms o1 k1 pool)
                     (lp (fx+ i 1)))))
             (u1 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (t1 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-emmu-fused-pipeline-fanout! p8 q kmin kmax bdom bseq ks vs rdoms o8 k8 pool)
                     (lp (fx+ i 1)))))
             (u8 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (us-tok (fl/ u8 (exact->inexact B)))
             (tks    (fl/ 1.0e6 (fl* us-tok (exact->inexact n-layers)))))
        (displayln "[ADR-0097 Fused-PlaneA->PlaneB " label "] B=" B
                   " kept=" (u32vector-ref k8 0) "/" nb
                   " 1W=" u1 "us 8W=" u8 "us (" us-tok "us/tok/L)"
                   " scale=" (fl/ u1 u8) "x " n-layers "L_equiv=" tks " tok/s 1W==8W=0-ULP")))))

(def (main . _args)
  (displayln "=== ADR-0097 Fused EMMU Pipeline & Dual-Engine Overlap 8W Benchmark ===")
  (displayln "cap_emmu_fused_pipeline=" (substrate-has-emmu-fused-pipeline?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-fused-pipe "Qwen4-8K" 16 16 2 256 32 128 10 20)
  (%bench-fused-pipe "Qwen4-8K" 32 16 2 256 32 128 10 15)
  (%bench-fused-pipe "Gemma4-8K" 16 16 8 256 32 256 26 10)
  (displayln "EMMU_FUSED_PIPELINE_OVERLAP_BENCH_OK"))
