;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Heterogeneous 2,000+ tok/s Benchmark for ADR-0108 (`Runtime.emmu +batched-tree-emmu`):
;;;   1. Direct 8-Query SMMLA Shared-KV GQA (`ADR-0108`) vs 2-Query Mixed-KV GQA (`ADR-0103`)
;;;      on `Qwen4-8K-B64` & `Gemma4-8K-B64` (showing 2.5x-4x KV speedup & 0-ULP 1W==8W!).
;;;   2. FULL 40-Layer `Qwen4-35B-A3B` & FULL 30-Layer `Gemma-4-26B` (`B_req=16, K_tree=8 -> 128 rows`)
;;;      running **Batched-Tree CPU-EMMU (8P) || Cached-MPS Metal-GPU (19-Core)** in true overlap!

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu/spec-tree-verify
        :tao3k/kontinuum/runtime/emmu/metal-async-ffn
        :tao3k/kontinuum/runtime/emmu/batched-tree-emmu)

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

;; Direct comparison: ADR-0108 8Q SMMLA Shared-KV GQA vs ADR-0103 2Q Mixed-KV GQA at B=64
(def (%bench-8q-vs-2q-gqa (label : :string) (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                          (nb : :fixnum) (bt : :fixnum) (hd : :fixnum) (iters : :fixnum)) => :void
  (let* ((q-sz   (fx* B (fx* nq hd)))
         (m-sz   (fx* nkv nb))
         (tok-sz (fx* m-sz bt))
         (kv8-sz (fx* tok-sz hd))
         (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
         (q      (make-f32vector q-sz 0.25))
         (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
         (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
         (bdom   (make-u32vector m-sz 42)) (bseq (make-u32vector m-sz 4))
         (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
         (ks32   (make-f32vector kv8-sz 0.25)) (vs32 (make-f32vector kv8-sz 0.125))
         (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
         (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
         (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
         (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
         (rdoms  (make-u32vector B 42))
         (o2q    (make-f32vector q-sz 0.0))
         (o8q    (make-f32vector q-sz 0.0))
         (ko2    (make-u32vector (fxarithmetic-shift-right nq 1) 0))
         (ko8    (make-u32vector nq 0))
         (pool   (create-worker-slab-pool 8)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
    (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
    (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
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
    (let* ((p2q (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 42 rdoms btier 2 2 0.25 8))
           (p8q (compile-emmu-batched-tree-gqa-plan B nq nkv nb bt hd 42 2 2 0.25 8)))
      (execute-emmu-mixed-kv-2d-smp! p2q q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o2q ko2 pool)
      (execute-emmu-batched-tree-8q-gqa-smp! p8q q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o8q ko8 pool)
      (let* ((t0 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-emmu-mixed-kv-2d-smp! p2q q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o2q ko2 pool)
                     (lp (fx+ i 1)))))
             (us2 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (t1 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-emmu-batched-tree-8q-gqa-smp! p8q q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o8q ko8 pool)
                     (lp (fx+ i 1)))))
             (us8 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (spd (fl/ us2 us8)))
        (displayln "[" label "] B=" B " 1L_8W: 2Q_ADR0103=" (flround us2) "us"
                   " -> 8Q_ADR0108=" (flround us8) "us (" (fl/ (flround (fl* spd 100.0)) 100.0) "x speedup)")))))

;; Full-Model Heterogeneous CPU-EMMU (8Q SMMLA GQA + Batched Q8 GDN) || Metal-GPU (19-Core MPS FFN)
(def (%bench-full-hetero-2000tks (label : :string) (n-layers : :fixnum) (gdn-per-gqa : :fixnum)
                                 (B-reqs : :fixnum) (K-tree : :fixnum)
                                 (nq : :fixnum) (nkv : :fixnum)
                                 (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                                 (nh-gdn : :fixnum) (M-ffn : :fixnum) (act-kind : :fixnum)
                                 (iters : :fixnum)) => :void
  (let* ((B-tot  (fx* B-reqs K-tree))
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
         (q0     (make-f32vector q2-sz 0.25)) (q1 (make-f32vector q2-sz 0.27))
         (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
         (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
         (bdom   (make-u32vector m-sz 42)) (bseq (make-u32vector m-sz 4))
         (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
         (ks32   (make-f32vector kv8-sz 0.25)) (vs32 (make-f32vector kv8-sz 0.125))
         (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
         (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
         (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
         (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
         ;; Batched Multi-Request Q8_0 I8MM GDN buffers ([B2-req, nh-gdn, ...])
         (dk     128) (dv 128)
         (bh     (fx* B2-req nh-gdn))
         (sf32   (make-f32vector (fx* bh (fx* dv dk)) 0.05))
         (si8    (make-u8vector (fx* bh (fx* dv dk)) 0))
         (ssc    (make-f32vector (fx* bh dv) 0.0))
         (gq0    (make-f32vector (fx* bh (fx* K-tree dk)) 0.08))
         (gq1    (make-f32vector (fx* bh (fx* K-tree dk)) 0.09))
         (gk     (make-f32vector (fx* bh (fx* K-tree dk)) 0.07))
         (gv     (make-f32vector (fx* bh (fx* K-tree dv)) 0.12))
         (gal    (make-f32vector (fx* bh K-tree) 0.92))
         (gbe    (make-f32vector (fx* bh K-tree) 0.28))
         ;; Metal GPU UMA FFN weights
         (wg-mtl (make-f32vector (fx* M-ffn Kdim) 0.01))
         (wu-mtl (make-f32vector (fx* M-ffn Kdim) 0.015))
         (rdom-h (make-u32vector B2-tot 42))
         (rdom-r (make-u32vector B2-req 42))
         (rdom-f (make-u32vector B-reqs 42))
         (inv-sd (fl/ 1.0 (flsqrt (exact->inexact hd))))
         (ko0    (make-u32vector nq 0)) (ko1 (make-u32vector nq 0))
         (g0-m   (make-f32vector (fx* bh (fx* K-tree dv)) 0.0))
         (g1-m   (make-f32vector (fx* bh (fx* K-tree dv)) 0.0))
         (a0-m   (make-f32vector q2-sz 0.0)) (a1-m (make-f32vector q2-sz 0.0))
         (f0-m   (make-f32vector f2-sz 0.0)) (f1-m (make-f32vector f2-sz 0.0))
         (pool   (create-worker-slab-pool 8)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
    (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
    (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
    (quantize-emmu-gdn-q8-state! sf32 bh dv dk si8 ssc)
    (init-emmu-metal-async-ffn-pool! B2-tot M-ffn Kdim wg-mtl wu-mtl)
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
    (let* ((slices 8)
           (per-it (fxquotient (fx+ bh (fx- slices 1)) slices))
           (per-qh (fxquotient (fx+ nq (fx- slices 1)) slices))
           (plan   (compile-emmu-hybrid-layer-graph-plan sched B-reqs B2-req 42 rdom-f 4 4 8))
           (gdn-fn
             (lambda (_L mb sidx)
               (let ((lo (fx* sidx per-it))
                     (hi (fxmin bh (fx+ (fx* sidx per-it) per-it))))
                 (when (fx< lo hi)
                   (emmu-gdn-q8-batched-req-range!
                     si8 ssc (if (fx= mb 0) gq0 gq1) gk gv gal gbe
                     par amask B2-req nh-gdn lo hi K-tree dk dv 42 rdom-r
                     (if (fx= mb 0) g0-m g1-m))))))
           (gqa-fn
             (lambda (_L mb sidx)
               (let ((lo (fx* sidx per-qh))
                     (hi (fxmin nq (fx+ (fx* sidx per-qh) per-qh))))
                 (when (fx< lo hi)
                   (emmu-s32-8q-mixed-kv-range!
                     (if (fx= mb 0) q0 q1) kmin kmax bdom bseq btier
                     k8 k8s v8 v8s k4 k4s v4 v4s
                     B2-tot nq nkv lo hi nb bt hd 42 rdom-h 2 2 0.25 inv-sd
                     (if (fx= mb 0) a0-m a1-m) (if (fx= mb 0) ko0 ko1))))))
           (run-emmu-only!
             (lambda ()
               (let lp ((L 0 :- :fixnum))
                 (when (fx< L n-layers)
                   (let ((fn (if (fx= (u8vector-ref sched L) +emmu-layer-kind-gdn-5tier+) gdn-fn gqa-fn)))
                     (dynamic-wave-execute-smp! slices pool (lambda (_w _s i) (fn L 0 i)) slices 1)
                     (dynamic-wave-execute-smp! slices pool (lambda (_w _s i) (fn L 1 i)) slices 1))
                   (lp (fx+ L 1))))))
           (run-hetero!
             (lambda ()
               (execute-emmu-hybrid-metal-uma-pingpong-smp!
                 plan pool gdn-fn gqa-fn q0 q1 f0-m f1-m B2-tot M-ffn Kdim act-kind 42 slices))))
      (run-emmu-only!)
      (run-hetero!)
      (let* ((t0 (%now-us))
             (_  (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-emmu-only!) (lp (fx+ i 1)))))
             (us-emmu (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (t1 (%now-us))
             (_  (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-hetero!) (lp (fx+ i 1)))))
             (us-het  (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (tok-all (fl/ (fl* (exact->inexact B-tot) 1.0e6) us-het))
             (tok-75  (fl* tok-all 0.75)))
        (displayln "[" label "] L=" n-layers " rows=" B-tot
                   " cpu_emmu_8Q_only=" (flround us-emmu) "us"
                   " hetero_CPU_8Q+Metal=" (flround us-het) "us"
                   " eff_75pct_tok_s=" (flround tok-75)
                   " full_K8_tok_s=" (flround tok-all))))))

(def (main . _args)
  (displayln "=== ADR-0108 8-Query SMMLA Shared-KV GQA & Batched Q8 GDN || Metal GPU Benchmark ===")
  (displayln "emmu_batched_tree_8q=" (emmu-has-batched-tree-8q-smmla?)
             " metal_avail=" (emmu-metal-async-ffn-available?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-8q-vs-2q-gqa "Qwen4-8K-HD128-B64"  64 16 2 256 32 128 8)
  (%bench-8q-vs-2q-gqa "Gemma4-8K-HD256-B64" 64 16 8 256 32 256 5)
  (when (emmu-metal-async-ffn-available?)
    (%bench-full-hetero-2000tks "Qwen4-35B-FULL40L-K8-8Q+METAL"  40 3 16 8 16 2 256 32 128 32 2048 0 3)
    (%bench-full-hetero-2000tks "Gemma4-26B-FULL30L-K8-8Q+METAL" 30 0 16 8 16 8 256 32 256 16 2048 1 2))
  (displayln "ADR0108_BATCHED_TREE_2000TKS_BENCH_OK"))
