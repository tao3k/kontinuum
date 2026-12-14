;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Gerbil-Scheme Actor-Fanout 8W AOT Benchmark for ADR-0096:
;;;   Breaking the 2,000+ TKS Ceiling under 100% EMMU-Native Memory-Compute:
;;;   1. Batched Shared-Prefix EMMU Super32 Sparse Attention (`B=16/32`, `Qwen4-35B-A3B`
;;;      `16Q/2KV, hd=128` & `Gemma-4-26B-A4B-it` `16Q/8KV, hd=256`, `8,192` ctx, 93.75% skip).
;;;   2. Zero-Stack-Probe ARM64 NEON/FP16 5-Tier EMMU Stratified Chunked-WY GDN
;;;      (`Qwen4-35B-A3B` 32H, `T=16`, `commit=8`, 7.64x state compression).

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor)

(export main)

(def (%now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1.0e6))

(def (%f32-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%bench-batched-s32 (label : :string) (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                         (nb : :fixnum) (nk : :fixnum) (bt : :fixnum) (hd : :fixnum)
                         (n-attn-layers : :fixnum) (iters : :fixnum)) => :void
  (let* ((q      (make-f32vector (fx* B (fx* nq hd)) 0.12))
         (kslab  (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.05))
         (vslab  (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.04))
         (kept   (make-u32vector nk 0))
         (rdoms  (make-u32vector B 42))
         (vis    (make-u8vector (fx* B nk) 1))
         (o1     (make-f32vector (fx* B (fx* nq hd)) 0.0))
         (o8     (make-f32vector (fx* B (fx* nq hd)) 0.0))
         (pool   (create-worker-slab-pool 9))
         (p1     (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 rdoms 1))
         (p8     (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 rdoms 8)))
    (let lp ((m 0 :- :fixnum))
      (when (fx< m nk)
        (u32vector-set! kept m (fxquotient (fx* m nb) nk))
        (lp (fx+ m 1))))
    (execute-emmu-super32-batched-attn-fanout! p1 q kslab vslab rdoms kept vis o1 pool)
    (execute-emmu-super32-batched-attn-fanout! p8 q kslab vslab rdoms kept vis o8 pool)
    (unless (%f32-eq? o1 o8)
      (error "ADR-0096 bench: Batched Super32 1W != 8W" label))
    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-emmu-super32-batched-attn-fanout! p1 q kslab vslab rdoms kept vis o1 pool)
                   (lp (fx+ i 1)))))
           (u1 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-emmu-super32-batched-attn-fanout! p8 q kslab vslab rdoms kept vis o8 pool)
                   (lp (fx+ i 1)))))
           (u8 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
           (us-per-tok-8w (fl/ u8 (exact->inexact B)))
           (layer-tks-8w  (fl/ 1.0e6 (fl* us-per-tok-8w (exact->inexact n-attn-layers))))
           (scale         (fl/ u1 u8)))
      (displayln "[ADR-0096 Batched-Super32 " label "] B=" B
                 " 1W=" u1 "us 8W=" u8 "us (" us-per-tok-8w "us/tok/L)"
                 " scale=" scale "x " n-attn-layers "L_equiv=" layer-tks-8w " tok/s"
                 " compound_save_milli=" (emmu-batched-super32-plan-compound-saving-milli p8)
                 " 1W==8W=0-ULP"))))

(def (%bench-neon-strat-gdn (T : :fixnum) (commit-len : :fixnum) (iters : :fixnum)) => :void
  ;; Qwen4-35B-A3B 32H realistic EMMU mix: 12 COW_PARENT + 8 FAST_ELIDED + 4 FAST_Q4 + 4 MID_Q8 + 4 SLOW_FP16
  (let* ((nh 32) (dk 128) (dv 128) (s-elems (fx* dk dv))
         (tiers (make-u8vector nh 0))
         (offs  (make-u32vector nh 0))
         (caps  (make-u32vector nh 0))
         (par   (make-f32vector (fx* nh s-elems) 0.02))
         (q     (make-f32vector (fx* nh (fx* T dk)) 0.08))
         (k     (make-f32vector (fx* nh (fx* T dk)) 0.07))
         (v     (make-f32vector (fx* nh (fx* T dv)) 0.06))
         (a     (make-f32vector (fx* nh T) 0.92))
         (b     (make-f32vector (fx* nh T) 0.14))
         (d1    (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (o1    (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (d8    (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (o8    (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (pool  (create-worker-slab-pool 8)))
    (let lp ((h 0 :- :fixnum))
      (when (fx< h nh)
        (u8vector-set! tiers h
          (cond ((fx< h 12) +emmu-tier-cow-parent+)
                ((fx< h 20) +emmu-tier-fast-elided+)
                ((fx< h 24) +emmu-tier-fast-q4+)
                ((fx< h 28) +emmu-tier-mid-q8+)
                (else       +emmu-tier-slow-fp16+)))
        (lp (fx+ h 1))))
    (let ((total
           (let lp ((h 0 :- :fixnum) (off 0 :- :fixnum)) => :fixnum
             (if (fx>= h nh) off
               (let ((cb (emmu-tier-serialized-bytes (u8vector-ref tiers h))))
                 (u32vector-set! offs h off)
                 (u32vector-set! caps h cb)
                 (lp (fx+ h 1) (fx+ off cb)))))))
      (let* ((slab1 (make-u8vector total 0))
             (slab8 (make-u8vector total 0))
             (p1    (compile-emmu-strat-gdn-plan tiers nh T dk dv 1))
             (p8    (compile-emmu-strat-gdn-plan tiers nh T dk dv 8)))
        (execute-emmu-strat-gdn-wy-fanout! p1 tiers slab1 offs caps par q k v a b commit-len d1 o1 pool)
        (execute-emmu-strat-gdn-wy-fanout! p8 tiers slab8 offs caps par q k v a b commit-len d8 o8 pool)
        (unless (%f32-eq? o1 o8)
          (error "ADR-0096 bench: NEON Strat GDN 1W != 8W" T))
        (let* ((t0 (%now-us))
               (_  (let lp ((i 0 :- :fixnum))
                     (when (fx< i iters)
                       (execute-emmu-strat-gdn-wy-fanout! p1 tiers slab1 offs caps par q k v a b commit-len d1 o1 pool)
                       (lp (fx+ i 1)))))
               (u1 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
               (t1 (%now-us))
               (_  (let lp ((i 0 :- :fixnum))
                     (when (fx< i iters)
                       (execute-emmu-strat-gdn-wy-fanout! p8 tiers slab8 offs caps par q k v a b commit-len d8 o8 pool)
                       (lp (fx+ i 1)))))
               (u8 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
               (tks-30l (fl/ (fl* (exact->inexact T) 1.0e6) (fl* u8 30.0)))
               (scale   (fl/ u1 u8)))
          (displayln "[ADR-0096 NEON-Strat-GDN Qwen4-32H] T=" T " commit=" commit-len
                     " 1W=" u1 "us 8W=" u8 "us scale=" scale "x"
                     " 30L_equiv=" tks-30l " tok/s"
                     " mem=" (emmu-strat-gdn-plan-emmu-bytes p8) "/" (emmu-strat-gdn-plan-raw-fp32-bytes p8) "B"
                     " 1W==8W=0-ULP"))))))

(def (main . _args)
  (displayln "=== ADR-0096 Actor-Fanout 8W EMMU 2,000+ TKS Benchmark ===")
  (displayln "caps: batched_s32=" (substrate-has-emmu-batched-super32?)
             " neon_strat_codec=" (substrate-has-emmu-neon-strat-codec?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-batched-s32 "Qwen4-8K-16of256" 16 16 2 256 16 32 128 10 30)
  (%bench-batched-s32 "Qwen4-8K-16of256" 32 16 2 256 16 32 128 10 20)
  (%bench-batched-s32 "Gemma4-8K-16of256" 16 16 8 256 16 32 256 26 15)
  (%bench-neon-strat-gdn 16 8 30)
  (%bench-neon-strat-gdn 32 16 20)
  (displayln "EMMU_2000TKS_WAVE_BENCH_OK"))
