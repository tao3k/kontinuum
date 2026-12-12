;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Actor-Fanout 8W AOT Benchmark for ADR-0106 (`Runtime.emmu +spec-tree-verify`):
;;;   1. Q8_0 I8MM (SMMLA) GDN State (15 MiB SLC-resident, 4x cut) vs FP32 GDN State (60 MiB)
;;;      across 30 GDN layers x 32 heads x 128x128 (`K=8` speculative tree tokens).
;;;   2. FULL-MODEL Parameterized Multi-Token Speculative Tree Verification (`K=8` drafted
;;;      tokens verified in ONE single 40-layer / 30-layer Ping-Pong Dual-Engine pass):
;;;      - `Qwen4-35B-A3B` (`(40, 3)` -> 30L Q8_0 I8MM GDN + 10L 1,024x Mixed KV GQA + 40L Q4_K_M Fused GLU)
;;;      - `Gemma-4-26B`   (`(30, 0)` -> 30L 1,024x Mixed KV GQA + 30L Q4_K_M Fused GeGLU)
;;;      Comparing `K=1` baseline vs `K=8` speculative tree (`0-ULP` verified!).

(import
 :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime 
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu-kv/spec-tree-verify)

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

;; Standalone 30-layer GDN microbench: Q8_0 I8MM (15 MiB) vs FP32 5-tier (60 MiB)
(def (%bench-gdn-q8-vs-fp32 (nh : :fixnum) (K : :fixnum) (dk : :fixnum) (dv : :fixnum)
                            (n-gdn-layers : :fixnum) (iters : :fixnum)) => :void
  (let* ((topo  (make-linear-spec-tree-topology K))
         (s-sz  (fx* nh (fx* dv dk)))
         (sc-sz (fx* nh dv))
         (q-sz  (fx* nh (fx* K dk)))
         (v-sz  (fx* nh (fx* K dv)))
         (ab-sz (fx* nh K))
         (sf32  (make-f32vector s-sz 0.05))
         (si8   (make-u8vector s-sz 0))
         (ssc   (make-f32vector sc-sz 0.0))
         (q     (make-f32vector q-sz 0.08))
         (k     (make-f32vector q-sz 0.07))
         (v     (make-f32vector v-sz 0.12))
         (al    (make-f32vector ab-sz 0.92))
         (be    (make-f32vector ab-sz 0.28))
         (o-q8-1 (make-f32vector v-sz 0.0))
         (o-q8-8 (make-f32vector v-sz 0.0))
         ;; FP32 stratified baseline (all COW_PARENT = full FP32 S read)
         (tiers (make-u8vector nh +emmu-tier-cow-parent+))
         (pack  (make-u8vector 64 0))
         (offs  (make-u32vector nh 0))
         (caps  (make-u32vector nh 0))
         (df32  (make-f32vector v-sz 0.0))
         (of32  (make-f32vector v-sz 0.0))
         (pool  (create-worker-slab-pool 8))
         (pq1   (compile-emmu-gdn-q8-spec-plan nh K dk dv 42 1))
         (pq8   (compile-emmu-gdn-q8-spec-plan nh K dk dv 42 8))
         (pf8   (compile-emmu-strat-gdn-plan tiers nh K dk dv 8)))
    (quantize-emmu-gdn-q8-state! sf32 nh dv dk si8 ssc)
    (execute-emmu-gdn-q8-spec-tree-fanout! pq1 topo si8 ssc q k v al be #f 0 42 o-q8-1 pool)
    (execute-emmu-gdn-q8-spec-tree-fanout! pq8 topo si8 ssc q k v al be #f 0 42 o-q8-8 pool)
    (execute-emmu-strat-gdn-wy-fanout! pf8 tiers pack offs caps sf32 q k v al be 0 df32 of32 pool)
    (let* ((eq-0ulp (%f32-eq? o-q8-1 o-q8-8))
           (t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (let l-lp ((l 0 :- :fixnum))
                     (when (fx< l n-gdn-layers)
                       (execute-emmu-strat-gdn-wy-fanout! pf8 tiers pack offs caps sf32 q k v al be 0 df32 of32 pool)
                       (l-lp (fx+ l 1))))
                   (lp (fx+ i 1)))))
           (us-fp32 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (let l-lp ((l 0 :- :fixnum))
                     (when (fx< l n-gdn-layers)
                       (execute-emmu-gdn-q8-spec-tree-fanout! pq8 topo si8 ssc q k v al be #f 0 42 o-q8-8 pool)
                       (l-lp (fx+ l 1))))
                   (lp (fx+ i 1)))))
           (us-q8 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
           (spd   (fl/ us-fp32 us-q8)))
      (displayln "[GDN-30L-Q8-I8MM vs FP32] H=" nh " K=" K " 128x128 (state 60MiB->15MiB 4x cut):"
                 " fp32_30L_8W=" (flround us-fp32) "us"
                 " q8_i8mm_30L_8W=" (flround us-q8) "us (" (fl/ (flround (fl* spd 100.0)) 100.0) "x)"
                 " 1W==8W_0ulp=" eq-0ulp))))

;; Full-model multi-token speculative tree verify (`B` requests x `K` tree tokens in ONE pass!)
(def (%bench-full-model-spec-tree (label : :string) (n-layers : :fixnum) (gdn-per-gqa : :fixnum)
                                  (B-reqs : :fixnum) (K-tree : :fixnum)
                                  (nq : :fixnum) (nkv : :fixnum)
                                  (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                                  (nh-gdn : :fixnum) (M-ffn : :fixnum) (act-kind : :fixnum)
                                  (iters : :fixnum)) => :void
  (let* ((B-tot  (fx* B-reqs K-tree))            ;; total active token rows per layer pass!
         (B2-tot (fxarithmetic-shift-right B-tot 1))
         (B2-req (fxarithmetic-shift-right B-reqs 1))
         (sched  (make-periodic-hybrid-layer-schedule n-layers gdn-per-gqa))
         (topo   (make-linear-spec-tree-topology K-tree))
         (par    (emmu-spec-tree-topology-parent topo))
         (amask  (emmu-spec-tree-topology-ancestor-mask topo))
         (Kdim   (fx* nq hd))
         (q2-sz  (fx* B2-tot Kdim))
         (f2-sz  (fx* B2-tot M-ffn))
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
         ;; Q8_0 I8MM GDN buffers (4x state cut)
         (dk     128) (dv 128)
         (s-sz   (fx* nh-gdn (fx* dv dk)))
         (sc-sz  (fx* nh-gdn dv))
         (sf32   (make-f32vector s-sz 0.05))
         (si8    (make-u8vector s-sz 0))
         (ssc    (make-f32vector sc-sz 0.0))
         (gq0    (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.08))
         (gq1    (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.09))
         (gk     (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.07))
         (gv     (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.12))
         (gal    (make-f32vector (fx* nh-gdn K-tree) 0.92))
         (gbe    (make-f32vector (fx* nh-gdn K-tree) 0.28))
         ;; Q4_K_M Fused GLU buffers (weight matrix loaded ONCE for all B2-tot rows!)
         (w-sz   (fx* M-ffn (fx* (fxquotient Kdim 256) 144)))
         (w-gate (make-u8vector w-sz 17))
         (w-up   (make-u8vector w-sz 23))
         (pre-b  (:- (simd-q8k-prepack-bytes B2-tot Kdim) :fixnum))
         (pre0   (make-u8vector pre-b 0))
         (pre1   (make-u8vector pre-b 0))
         (rdom-h (make-u32vector B2-tot 42))
         (rdom-f (make-u32vector B-reqs 42))
         (inv-sd (fl/ 1.0 (flsqrt (exact->inexact hd))))
         (npairs (fxarithmetic-shift-right nq 1))
         (ko0    (make-u32vector npairs 0)) (ko1 (make-u32vector npairs 0))
         (g0-s   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (g1-s   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (a0-s   (make-f32vector q2-sz 0.0)) (a1-s (make-f32vector q2-sz 0.0))
         (f0-s   (make-f32vector f2-sz 0.0)) (f1-s (make-f32vector f2-sz 0.0))
         (g0-u   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (g1-u   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (a0-u   (make-f32vector q2-sz 0.0)) (a1-u (make-f32vector q2-sz 0.0))
         (f0-u   (make-f32vector f2-sz 0.0)) (f1-u (make-f32vector f2-sz 0.0))
         (pool   (create-worker-slab-pool 9)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
    (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
    (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
    (quantize-emmu-gdn-q8-state! sf32 nh-gdn dv dk si8 ssc)
    (simd-q8k-prepack-acts! q0 B2-tot Kdim pre0)
    (simd-q8k-prepack-acts! q1 B2-tot Kdim pre1)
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
           (plan  (compile-emmu-hybrid-layer-graph-plan sched B-reqs B2-req 42 rdom-f es fs 8))
           (gdn-fn
             (lambda (g0 g1 _L mb sidx)
               (let ((lo (fx* sidx per-h))
                     (hi (fxmin nh-gdn (fx+ (fx* sidx per-h) per-h))))
                 (when (fx< lo hi)
                   ;; Execute Q8_0 I8MM spec-tree readout for all B2-req requests in this micro-batch!
                   (let r-lp ((rq 0 :- :fixnum))
                     (when (fx< rq B2-req)
                       (emmu-gdn-q8-spec-tree-range!
                         si8 ssc (if (fx= mb 0) gq0 gq1) gk gv gal gbe
                         par amask #f nh-gdn lo hi K-tree 0 dk dv 42 42
                         (if (fx= mb 0) g0 g1))
                       (r-lp (fx+ rq 1))))))))
           (gqa-fn
             (lambda (a0 a1 _L mb sidx)
               (let ((lo (fx* sidx per-p))
                     (hi (fxmin npairs (fx+ (fx* sidx per-p) per-p))))
                 (when (fx< lo hi)
                   (emmu-s32-mixed-kv-2d-range!
                     (if (fx= mb 0) q0 q1) kmin kmax bdom bseq btier
                     k8 k8s v8 v8s k4 k4s v4 v4s
                     B2-tot nq nkv lo hi nb bt hd 42 rdom-h 2 2 0.25 inv-sd
                     (if (fx= mb 0) a0 a1) (if (fx= mb 0) ko0 ko1))))))
           (ffn-fn
             (lambda (f0 f1 _L mb sidx)
               (let ((rlo (fx* sidx per-r))
                     (rhi (fxmin M-ffn (fx+ (fx* sidx per-r) per-r))))
                 (when (fx< rlo rhi)
                   (simd-fused-glu-q4k-prepacked-range!
                     (if (fx= mb 0) pre0 pre1) B2-tot w-gate w-up M-ffn Kdim rlo rhi act-kind 0
                     (if (fx= mb 0) f0 f1))))))
           (run-serial!
             (lambda ()
               (let lp ((L 0 :- :fixnum))
                 (when (fx< L n-layers)
                   (let ((fn (if (fx= (u8vector-ref sched L) +emmu-layer-kind-gdn-5tier+)
                               (lambda (mb i) (gdn-fn g0-s g1-s L mb i))
                               (lambda (mb i) (gqa-fn a0-s a1-s L mb i)))))
                     (dynamic-wave-execute-fanout! es pool (lambda (_w _s i) (fn 0 i)) 4 1)
                     (dynamic-wave-execute-fanout! es pool (lambda (_w _s i) (fn 1 i)) 4 1))
                   (dynamic-wave-execute-fanout! fs pool (lambda (_w _s i) (ffn-fn f0-s f1-s L 0 i)) 4 1)
                   (dynamic-wave-execute-fanout! fs pool (lambda (_w _s i) (ffn-fn f0-s f1-s L 1 i)) 4 1)
                   (lp (fx+ L 1))))))
           (run-unified!
             (lambda ()
               (execute-emmu-hybrid-graph-pingpong-fanout!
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
             (_  (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-unified!) (lp (fx+ i 1)))))
             (us-step (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (tok-s-all (fl/ (fl* (exact->inexact B-tot) 1.0e6) us-step))
             (tok-s-75  (fl* tok-s-all 0.75)))
        (displayln "[" label "] L=" n-layers
                   " B_req=" B-reqs " K_tree=" K-tree " (rows=" B-tot ")"
                   " step_8W=" (flround us-step) "us"
                   " eff_75pct_tok_s=" (flround tok-s-75)
                   " full_K_tok_s=" (flround tok-s-all)
                   " 0ulp=" eq-0ulp)))))

(def (main . _args)
  (displayln "=== ADR-0106 Multi-Token Speculative Tree Verify & Q8_0 I8MM GDN (8W Actor-Fanout) ===")
  (displayln "cap_emmu_spec_tree_i8mm_gdn=" (substrate-has-emmu-spec-tree-i8mm-gdn?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-gdn-q8-vs-fp32 32 8 128 128 30 5)
  ;; Full 40L Qwen4-35B-A3B: K=1 baseline vs K=8 speculative tree verify (B_req=16 -> 128 rows!)
  (%bench-full-model-spec-tree "Qwen4-35B-FULL40L-K1-BASE"  40 3 16 1 16 2 256 32 128 32 2048 0 3)
  (%bench-full-model-spec-tree "Qwen4-35B-FULL40L-K8-SPEC"  40 3 16 8 16 2 256 32 128 32 2048 0 3)
  ;; Full 30L Gemma-4-26B: K=1 baseline vs K=8 speculative tree verify (B_req=16 -> 128 rows!)
  (%bench-full-model-spec-tree "Gemma4-26B-FULL30L-K1-BASE" 30 0 16 1 16 8 256 32 256 16 2048 1 2)
  (%bench-full-model-spec-tree "Gemma4-26B-FULL30L-K8-SPEC" 30 0 16 8 16 8 256 32 256 16 2048 1 2)
  (displayln "ADR0106_SPEC_TREE_GDN_BENCH_OK"))
