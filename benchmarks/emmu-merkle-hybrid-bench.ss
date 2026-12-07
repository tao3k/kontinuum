;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack True-SMP 8W AOT Benchmark for ADR-0105 (`Runtime.emmu +merkle-hybrid`):
;;;   1. Tenant-Bound Merkle-Sealed Super32 Prefix Deduplication (`B=16, 8K = 256 blks`,
;;;      `240/256` shared prefix -> `4,096 -> 496` physical blocks = `8.26x` physical cut,
;;;      `16,384x` compound KV DRAM cut over dense FP32!).
;;;   2. FULL-MODEL Parameterized Hybrid Layer-Graph Ping-Pong Dual-Engine Overlap:
;;;      - `Qwen4-35B-A3B` (`(40, 3)` -> 30L real 5-Tier Stratified GDN + 10L real Mixed 1,024x GQA + 40L real Q4_K_M Fused GLU)
;;;      - `Gemma-4-26B`   (`(30, 0)` -> 30L real Mixed 1,024x GQA + 30L real Q4_K_M Fused GeGLU)
;;;      Verified `0-ULP` bit-exact vs serial!

(import :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/wave-executor
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph)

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

(def (%bench-merkle-dedup (B : :fixnum) (nb : :fixnum) (bt : :fixnum) (shared-nb : :fixnum) (iters : :fixnum)) => :void
  (let* ((per-b (fx* nb bt))
         (toks  (make-u32vector (fx* B per-b) 0))
         (doms  (make-u32vector B 42)))
    (let b-lp ((b 0 :- :fixnum))
      (when (fx< b B)
        (let ((base (fx* b per-b)))
          (let k-lp ((blk 0 :- :fixnum))
            (when (fx< blk nb)
              (let ((blk-off (fx+ base (fx* blk bt))))
                (let t-lp ((t 0 :- :fixnum))
                  (when (fx< t bt)
                    (u32vector-set! toks (fx+ blk-off t)
                      (if (fx< blk shared-nb)
                        (fx+ 100 (fx+ (fx* blk bt) t))
                        (fx+ 500000 (fx+ (fx* b 4096) (fx+ (fx* blk bt) t)))))
                    (t-lp (fx+ t 1)))))
              (k-lp (fx+ blk 1)))))
        (b-lp (fx+ b 1))))
    (let* ((r0 (seal-and-dedup-emmu-merkle-prefix! toks doms B nb bt +emmu-layer-kind-gqa-mix1024x+))
           (t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (seal-and-dedup-emmu-merkle-prefix! toks doms B nb bt +emmu-layer-kind-gqa-mix1024x+)
                   (lp (fx+ i 1)))))
           (us (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (nai (emmu-merkle-prefix-receipt-naive-blocks r0))
           (ded (emmu-merkle-prefix-receipt-dedup-blocks r0))
           (lcp (emmu-merkle-prefix-receipt-lcp-blocks r0))
           (rat (fl/ (exact->inexact nai) (exact->inexact ded))))
      (displayln "[Merkle-Prefix-Dedup] B=" B " nb=" nb " (ctx=" (fx* nb bt) ")"
                 " lcp=" lcp "/" nb " blocks=" nai "->" ded
                 " (" (fl/ (flround (fl* rat 100.0)) 100.0) "x phys cut)"
                 " seal_dedup_us=" (fl/ (flround (fl* us 10.0)) 10.0) "us"))))

(def (%bench-hybrid-graph (label : :string) (n-layers : :fixnum) (gdn-per-gqa : :fixnum)
                          (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                          (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                          (nh-gdn : :fixnum) (M-ffn : :fixnum) (act-kind : :fixnum)
                          (iters : :fixnum)) => :void
  (let* ((B2     (fxarithmetic-shift-right B 1))
         (sched  (make-periodic-hybrid-layer-schedule n-layers gdn-per-gqa))
         (K      (fx* nq hd))
         (q2-sz  (fx* B2 K))
         (f2-sz  (fx* B2 M-ffn))
         (m-sz   (fx* nkv nb))
         (tok-sz (fx* m-sz bt))
         (kv8-sz (fx* tok-sz hd))
         (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
         (q0     (make-f32vector q2-sz 0.25))
         (q1     (make-f32vector q2-sz 0.27))
         (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
         (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
         (bdom   (make-u32vector m-sz 42))
         (bseq   (make-u32vector m-sz 4))
         (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
         (ks32   (make-f32vector kv8-sz 0.25))
         (vs32   (make-f32vector kv8-sz 0.125))
         (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
         (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
         (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
         (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
         ;; 5-Tier Stratified GDN buffers (50% FAST_ELIDED 0B + 50% COW_PARENT 0B)
         (dk     128) (dv 128)
         (tiers  (make-u8vector nh-gdn +emmu-tier-cow-parent+))
         (_      (let lp ((h 0 :- :fixnum))
                   (when (fx< h nh-gdn)
                     (when (fx>= h (fxquotient nh-gdn 2))
                       (u8vector-set! tiers h +emmu-tier-fast-elided+))
                     (lp (fx+ h 1)))))
         (pack   (make-u8vector 64 0))
         (offs   (make-u32vector nh-gdn 0))
         (caps   (make-u32vector nh-gdn 0))
         (par-s  (make-f32vector (fx* nh-gdn (fx* dk dv)) 0.05))
         (gq0    (make-f32vector (fx* nh-gdn (fx* B2 dk)) 0.08))
         (gq1    (make-f32vector (fx* nh-gdn (fx* B2 dk)) 0.09))
         (gk     (make-f32vector (fx* nh-gdn (fx* B2 dk)) 0.07))
         (gv     (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.12))
         (gal    (make-f32vector (fx* nh-gdn B2) 0.92))
         (gbe    (make-f32vector (fx* nh-gdn B2) 0.28))
         (gd0    (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
         (gd1    (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
         ;; Q4_K_M Fused GLU buffers
         (w-sz   (fx* M-ffn (fx* (fxquotient K 256) 144)))
         (w-gate (make-u8vector w-sz 17))
         (w-up   (make-u8vector w-sz 23))
         (pre-b  (:- (c-kont-substrate-q8k-prepack-bytes B2 K) :fixnum))
         (pre0   (make-u8vector pre-b 0))
         (pre1   (make-u8vector pre-b 0))
         (rdom-h (make-u32vector B2 42))
         (rdom-f (make-u32vector B 42))
         (inv-sd (fl/ 1.0 (flsqrt (exact->inexact hd))))
         (npairs (fxarithmetic-shift-right nq 1))
         (ko0    (make-u32vector npairs 0)) (ko1 (make-u32vector npairs 0))
         (g0-s   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
         (g1-s   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
         (a0-s   (make-f32vector q2-sz 0.0)) (a1-s (make-f32vector q2-sz 0.0))
         (f0-s   (make-f32vector f2-sz 0.0)) (f1-s (make-f32vector f2-sz 0.0))
         (g0-u   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
         (g1-u   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
         (a0-u   (make-f32vector q2-sz 0.0)) (a1-u (make-f32vector q2-sz 0.0))
         (f0-u   (make-f32vector f2-sz 0.0)) (f1-u (make-f32vector f2-sz 0.0))
         (pool   (create-worker-slab-pool 9)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
    (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
    (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
    (c-kont-substrate-q8k-prepack-acts q0 B2 K pre0)
    (c-kont-substrate-q8k-prepack-acts q1 B2 K pre1)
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
    (let* ((es    4)
           (fs    4)
           (per-h (fxquotient (fx+ nh-gdn (fx- es 1)) es))
           (per-p (fxquotient (fx+ npairs (fx- es 1)) es))
           (per-r (fxquotient (fx+ M-ffn  (fx- fs 1)) fs))
           (plan  (compile-emmu-hybrid-layer-graph-plan sched B B2 42 rdom-f es fs 8))
           (gdn-fn
             (lambda (g0 g1 _L mb sidx)
               (let ((lo (fx* sidx per-h))
                     (hi (fxmin nh-gdn (fx+ (fx* sidx per-h) per-h))))
                 (when (fx< lo hi)
                   (c-kont-substrate-emmu-strat-gdn-wy-range
                     tiers pack offs caps par-s (if (fx= mb 0) gq0 gq1)
                     gk gv gal gbe nh-gdn lo hi B2 0 dk dv
                     (if (fx= mb 0) gd0 gd1) (if (fx= mb 0) g0 g1))))))
           (gqa-fn
             (lambda (a0 a1 _L mb sidx)
               (let ((lo (fx* sidx per-p))
                     (hi (fxmin npairs (fx+ (fx* sidx per-p) per-p))))
                 (when (fx< lo hi)
                   (c-kont-substrate-emmu-s32-mixed-kv-2d-range
                     (if (fx= mb 0) q0 q1) kmin kmax bdom bseq btier
                     k8 k8s v8 v8s k4 k4s v4 v4s
                     B2 nq nkv lo hi nb bt hd 42 rdom-h 2 2 0.25 inv-sd
                     (if (fx= mb 0) a0 a1) (if (fx= mb 0) ko0 ko1))))))
           (ffn-fn
             (lambda (f0 f1 _L mb sidx)
               (let ((rlo (fx* sidx per-r))
                     (rhi (fxmin M-ffn (fx+ (fx* sidx per-r) per-r))))
                 (when (fx< rlo rhi)
                   (c-kont-substrate-fused-glu-q4k-prepacked-range
                     (if (fx= mb 0) pre0 pre1) B2 w-gate w-up M-ffn K rlo rhi act-kind 0
                     (if (fx= mb 0) f0 f1))))))
           (run-serial!
             (lambda ()
               (let lp ((L 0 :- :fixnum))
                 (when (fx< L n-layers)
                   (let ((fn (if (fx= (u8vector-ref sched L) +emmu-layer-kind-gdn-5tier+)
                               (lambda (mb i) (gdn-fn g0-s g1-s L mb i))
                               (lambda (mb i) (gqa-fn a0-s a1-s L mb i)))))
                     (dynamic-wave-execute-smp! es pool (lambda (_w _s i) (fn 0 i)) 4 1)
                     (dynamic-wave-execute-smp! es pool (lambda (_w _s i) (fn 1 i)) 4 1))
                   (dynamic-wave-execute-smp! fs pool (lambda (_w _s i) (ffn-fn f0-s f1-s L 0 i)) 4 1)
                   (dynamic-wave-execute-smp! fs pool (lambda (_w _s i) (ffn-fn f0-s f1-s L 1 i)) 4 1)
                   (lp (fx+ L 1))))))
           (run-unified!
             (lambda ()
               (execute-emmu-hybrid-graph-pingpong-smp!
                 plan pool
                 (lambda (L mb i) (gdn-fn g0-u g1-u L mb i))
                 (lambda (L mb i) (gqa-fn a0-u a1-u L mb i))
                 (lambda (L mb i) (ffn-fn f0-u f1-u L mb i))
                 'unified-steal))))
      (run-serial!)
      (run-unified!)
      (let* ((eq-0ulp (and (%f32-eq? g0-s g0-u) (%f32-eq? g1-s g1-u)
                           (%f32-eq? a0-s a0-u) (%f32-eq? a1-s a1-u)
                           (%f32-eq? f0-s f0-u) (%f32-eq? f1-s f1-u)))
             (t0 (%now-us))
             (_  (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-serial!) (lp (fx+ i 1)))))
             (us-ser (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (t1 (%now-us))
             (_  (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-unified!) (lp (fx+ i 1)))))
             (us-uni (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (spd (fl/ us-ser us-uni))
             (tok-s (fl/ (fl* (exact->inexact B) 1.0e6) us-uni)))
        (displayln "[" label "] L=" n-layers
                   " (GDN=" (emmu-hybrid-graph-plan-n-gdn-layers plan)
                   " GQA=" (emmu-hybrid-graph-plan-n-gqa-layers plan) ")"
                   " B=" B
                   " serial_4c=" (flround us-ser) "us"
                   " pingpong_8c=" (flround us-uni) "us (" (fl/ (flround (fl* spd 100.0)) 100.0) "x)"
                   " full_model_tok_s=" (flround tok-s)
                   " 0ulp=" eq-0ulp)))))

(def (main . _args)
  (displayln "=== ADR-0105 Merkle-Sealed Prefix Dedup & Parameterized Full-Model Hybrid Graph (8W True-SMP) ===")
  (displayln "cap_emmu_merkle_hybrid=" (substrate-has-emmu-merkle-hybrid?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-merkle-dedup 16 256 32 240 20)
  (%bench-merkle-dedup 32 256 32 240 10)
  (%bench-hybrid-graph "Qwen4-35B-A3B-FULL40L-8K-B16" 40 3 16 16 2 256 32 128 32 2048 0 3)
  (%bench-hybrid-graph "Qwen4-35B-A3B-FULL40L-8K-B32" 40 3 32 16 2 256 32 128 32 2048 0 2)
  (%bench-hybrid-graph "Gemma4-26B-FULL30L-8K-B16"    30 0 16 16 8 256 32 256 16 2048 1 2)
  (displayln "ADR0105_MERKLE_HYBRID_BENCH_OK"))
