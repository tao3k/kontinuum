;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Gerbil-Scheme Actor-Fanout 8W AOT Benchmark for ADR-0095:
;;;   100% EMMU-Native Super32-Pruned Sparse Block Attention (`Gemma-4-26B/31B`
;;;   `head_dim=256` & `Qwen4-35B-A3B` `head_dim=128`, `8,192` ctx, 87.5% cold
;;;   KV skip) + EMMU 5-Tier Stratified Chunked-WY GDN (`Qwen4-35B-A3B` 32H).

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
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

(def (%bench-super32 (label : :string) (nq : :fixnum) (nkv : :fixnum)
                     (nb : :fixnum) (nk : :fixnum) (bt : :fixnum) (hd : :fixnum) (iters : :fixnum)) => :void
  (let* ((q      (make-f32vector (fx* nq hd) 0.1))
         (kslab  (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.05))
         (vslab  (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.04))
         (all-b  (make-u32vector nb 0))
         (kept-b (make-u32vector nk 0))
         (od     (make-f32vector (fx* nq hd) 0.0))
         (os1    (make-f32vector (fx* nq hd) 0.0))
         (os8    (make-f32vector (fx* nq hd) 0.0))
         (pool   (create-worker-slab-pool 8))
         (pd     (compile-emmu-super32-attn-plan nq nkv nb nb bt hd 7 8))
         (p1     (compile-emmu-super32-attn-plan nq nkv nb nk bt hd 7 1))
         (p8     (compile-emmu-super32-attn-plan nq nkv nb nk bt hd 7 8)))
    (let lp ((i 0 :- :fixnum)) (when (fx< i nb) (u32vector-set! all-b i i) (lp (fx+ i 1))))
    (let lp ((i 0 :- :fixnum)) (when (fx< i nk) (u32vector-set! kept-b i (fxquotient (fx* i nb) nk)) (lp (fx+ i 1))))

    (execute-emmu-super32-attn-fanout! p1 q kslab vslab kept-b os1 pool)
    (execute-emmu-super32-attn-fanout! p8 q kslab vslab kept-b os8 pool)
    (unless (%f32-eq? os1 os8) (error "ADR-0095 bench: Super32 1W != 8W" label))
    (execute-emmu-super32-attn-fanout! pd q kslab vslab all-b od pool)

    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-emmu-super32-attn-fanout! pd q kslab vslab all-b od pool)
                   (lp (fx+ i 1)))))
           (ud (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i (fx* iters 4))
                   (execute-emmu-super32-attn-fanout! p8 q kslab vslab kept-b os8 pool)
                   (lp (fx+ i 1)))))
           (us (fl/ (fl- (%now-us) t1) (exact->inexact (fx* iters 4))))
           (sp (fl/ ud us)))
      (displayln label " (ctx=" (fx* nb bt) " kept=" nk "/" nb " skip=" (emmu-super32-attn-plan-kv-skip-milli p8) "‰ hd=" hd "):"
                 " dense_8W=" (fl/ (flround (fl* ud 10.0)) 10.0) " us"
                 " | emmu_super32_8W=" (fl/ (flround (fl* us 10.0)) 10.0) " us"
                 " (" (fl/ (flround (fl* sp 100.0)) 100.0) "x speedup)"
                 " | 1W_EQ_8W_0ULP_OK"))))

(def (%bench-strat-gdn (label : :string) (nh : :fixnum) (T : :fixnum) (dk : :fixnum) (dv : :fixnum) (iters : :fixnum)) => :void
  (let* ((tiers  (make-u8vector nh 0))
         (_      (let lp ((h 0 :- :fixnum))
                   (when (fx< h nh)
                     ;; Realistic EMMU stratified mix: 50% FAST_ELIDED (0B) + 50% COW_PARENT (0B immutable)
                     (u8vector-set! tiers h (if (fx< h (fxquotient nh 2)) +emmu-tier-cow-parent+ +emmu-tier-fast-elided+))
                     (lp (fx+ h 1)))))
         (packed (make-u8vector 64 0))
         (offs   (make-u32vector nh 0))
         (caps   (make-u32vector nh 0))
         (par-s  (make-f32vector (fx* nh (fx* dk dv)) 0.05))
         (q      (make-f32vector (fx* nh (fx* T dk)) 0.08))
         (k      (make-f32vector (fx* nh (fx* T dk)) 0.07))
         (v      (make-f32vector (fx* nh (fx* T dv)) 0.12))
         (al     (make-f32vector (fx* nh T) 0.92))
         (be     (make-f32vector (fx* nh T) 0.28))
         (d1     (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (o1     (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (d8     (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (o8     (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (pool   (create-worker-slab-pool 8))
         (pd     (compile-gdn-chunk-wave-plan nh T dk dv #t 8))
         (p1     (compile-emmu-strat-gdn-plan tiers nh T dk dv 1))
         (p8     (compile-emmu-strat-gdn-plan tiers nh T dk dv 8)))
    (execute-emmu-strat-gdn-wy-fanout! p1 tiers packed offs caps par-s q k v al be 0 d1 o1 pool)
    (execute-emmu-strat-gdn-wy-fanout! p8 tiers packed offs caps par-s q k v al be 0 d8 o8 pool)
    (unless (%f32-eq? o1 o8) (error "ADR-0095 bench: Strat GDN 1W != 8W" label))
    (execute-gdn-wy-eval-fanout! pd par-s q k v al be d8 o8 pool)

    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-gdn-wy-eval-fanout! pd par-s q k v al be d8 o8 pool)
                   (lp (fx+ i 1)))))
           (ud (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-emmu-strat-gdn-wy-fanout! p8 tiers packed offs caps par-s q k v al be 0 d8 o8 pool)
                   (lp (fx+ i 1)))))
           (us (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
           (toks-30l (fl/ (fl* (exact->inexact T) 1.0e6) (fl* us 30.0))))
      (displayln label " (H=" nh " T=" T " 128x128):"
                 " dense_wy_8W=" (fl/ (flround (fl* ud 10.0)) 10.0) " us"
                 " | emmu_strat_8W=" (fl/ (flround (fl* us 10.0)) 10.0) " us"
                 " (" (fl/ (flround (fl* (fl/ ud us) 100.0)) 100.0) "x vs dense WY,"
                 " 30L_equiv=" (fl/ (flround (fl* toks-30l 10.0)) 10.0) " tok/s)"
                 " | 1W_EQ_8W_0ULP_OK"))))

(def (main . _args)
  (displayln "=== ADR-0095 100% EMMU-Native Actor-Fanout 8W Benchmark (Qwen4 & Gemma-4) ===")
  (%bench-super32 "Qwen4_EMMU_Super32_8K"  32 8 256 32 32 128 10)
  (%bench-super32 "Gemma4_EMMU_Super32_8K" 16 8 256 32 32 256 10)
  (%bench-strat-gdn "Qwen4_EMMU_StratGDN_T16" 32 16 128 128 20)
  (displayln "ALL_ADR0095_BENCH_AND_PARITY_OK"))
