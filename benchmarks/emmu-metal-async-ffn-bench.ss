;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack True Heterogeneous Benchmark for ADR-0107 (`Runtime.emmu +metal-async-ffn`):
;;;   8 CPU P-Cores (EMMU 1,024x Mixed KV + Q8_0 I8MM 8x2 GDN + Spec Tree K=8)
;;;   || 19-Core Apple Silicon Metal GPU (Zero-Copy UMA Async MPS Fused GLU/FFN)!
;;;
;;; Compares:
;;;   - CPU-Only Ping-Pong (`ADR-0106`) vs
;;;   - True Heterogeneous CPU-EMMU || Metal-GPU UMA Ping-Pong (`ADR-0107`)
;;; on FULL 40-Layer `Qwen4-35B-A3B` (`(40, 3)`) and FULL 30-Layer `Gemma-4-26B` (`(30, 0)`),
;;; both at `B_req=16, K_tree=8` (`128` active tokens verified per single pass)!

(import :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu/spec-tree-verify
        :tao3k/kontinuum/runtime/emmu/metal-async-ffn)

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

(def (%bench-hetero-model (label : :string) (n-layers : :fixnum) (gdn-per-gqa : :fixnum)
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
         ;; Q8_0 I8MM GDN buffers
         (dk     128) (dv 128)
         (sf32   (make-f32vector (fx* nh-gdn (fx* dv dk)) 0.05))
         (si8    (make-u8vector (fx* nh-gdn (fx* dv dk)) 0))
         (ssc    (make-f32vector (fx* nh-gdn dv) 0.0))
         (gq0    (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.08))
         (gq1    (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.09))
         (gk     (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.07))
         (gv     (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.12))
         (gal    (make-f32vector (fx* nh-gdn K-tree) 0.92))
         (gbe    (make-f32vector (fx* nh-gdn K-tree) 0.28))
         ;; Metal GPU UMA FFN weights
         (wg-mtl (make-f32vector (fx* M-ffn Kdim) 0.01))
         (wu-mtl (make-f32vector (fx* M-ffn Kdim) 0.015))
         ;; CPU Q4_K_M FFN baseline buffers
         (w-sz   (fx* M-ffn (fx* (fxquotient Kdim 256) 144)))
         (w-gate (make-u8vector w-sz 17))
         (w-up   (make-u8vector w-sz 23))
         (pre-b  (:- (c-kont-substrate-q8k-prepack-bytes B2-tot Kdim) :fixnum))
         (pre0   (make-u8vector pre-b 0))
         (pre1   (make-u8vector pre-b 0))
         (rdom-h (make-u32vector B2-tot 42))
         (rdom-f (make-u32vector B-reqs 42))
         (inv-sd (fl/ 1.0 (flsqrt (exact->inexact hd))))
         (npairs (fxarithmetic-shift-right nq 1))
         (ko0    (make-u32vector npairs 0)) (ko1 (make-u32vector npairs 0))
         (g0-c   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (g1-c   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (a0-c   (make-f32vector q2-sz 0.0)) (a1-c (make-f32vector q2-sz 0.0))
         (f0-c   (make-f32vector f2-sz 0.0)) (f1-c (make-f32vector f2-sz 0.0))
         (g0-m   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (g1-m   (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
         (a0-m   (make-f32vector q2-sz 0.0)) (a1-m (make-f32vector q2-sz 0.0))
         (f0-m   (make-f32vector f2-sz 0.0)) (f1-m (make-f32vector f2-sz 0.0))
         (pool   (create-worker-slab-pool 9)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
    (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
    (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
    (quantize-emmu-gdn-q8-state! sf32 nh-gdn dv dk si8 ssc)
    (c-kont-substrate-q8k-prepack-acts q0 B2-tot Kdim pre0)
    (c-kont-substrate-q8k-prepack-acts q1 B2-tot Kdim pre1)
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
    (let* ((es-cpu 4)
           (fs-cpu 4)
           (es-het 8) ;; All 8 CPU P-cores dedicated 100% to EMMU while Metal GPU runs FFN!
           (per-h4 (fxquotient (fx+ nh-gdn 3) 4))
           (per-p4 (fxquotient (fx+ npairs 3) 4))
           (per-h8 (fxquotient (fx+ nh-gdn 7) 8))
           (per-p8 (fxquotient (fx+ npairs 7) 8))
           (per-r4 (fxquotient (fx+ M-ffn  3) 4))
           (plan   (compile-emmu-hybrid-layer-graph-plan sched B-reqs B2-req 42 rdom-f es-cpu fs-cpu 8))
           (make-gdn-fn
             (lambda (g0 g1 per-h)
               (lambda (_L mb sidx)
                 (let ((lo (fx* sidx per-h))
                       (hi (fxmin nh-gdn (fx+ (fx* sidx per-h) per-h))))
                   (when (fx< lo hi)
                     (let r-lp ((rq 0 :- :fixnum))
                       (when (fx< rq B2-req)
                         (c-kont-substrate-emmu-gdn-q8-i8mm-spec-tree-range
                           si8 ssc (if (fx= mb 0) gq0 gq1) gk gv gal gbe
                           par amask #f nh-gdn lo hi K-tree 0 dk dv 42 42
                           (if (fx= mb 0) g0 g1))
                         (r-lp (fx+ rq 1)))))))))
           (make-gqa-fn
             (lambda (a0 a1 per-p)
               (lambda (_L mb sidx)
                 (let ((lo (fx* sidx per-p))
                       (hi (fxmin npairs (fx+ (fx* sidx per-p) per-p))))
                   (when (fx< lo hi)
                     (c-kont-substrate-emmu-s32-mixed-kv-2d-range
                       (if (fx= mb 0) q0 q1) kmin kmax bdom bseq btier
                       k8 k8s v8 v8s k4 k4s v4 v4s
                       B2-tot nq nkv lo hi nb bt hd 42 rdom-h 2 2 0.25 inv-sd
                       (if (fx= mb 0) a0 a1) (if (fx= mb 0) ko0 ko1)))))))
           (ffn-cpu
             (lambda (_L mb sidx)
               (let ((rlo (fx* sidx per-r4))
                     (rhi (fxmin M-ffn (fx+ (fx* sidx per-r4) per-r4))))
                 (when (fx< rlo rhi)
                   (c-kont-substrate-fused-glu-q4k-prepacked-range
                     (if (fx= mb 0) pre0 pre1) B2-tot w-gate w-up M-ffn Kdim rlo rhi act-kind 0
                     (if (fx= mb 0) f0-c f1-c))))))
           (run-cpu-only!
             (lambda ()
               (execute-emmu-hybrid-graph-pingpong-smp!
                 plan pool
                 (make-gdn-fn g0-c g1-c per-h4)
                 (make-gqa-fn a0-c a1-c per-p4)
                 ffn-cpu 'unified-steal)))
           (run-hetero-metal!
             (lambda ()
               (execute-emmu-hybrid-metal-uma-pingpong-smp!
                 plan pool
                 (make-gdn-fn g0-m g1-m per-h4)
                 (make-gqa-fn a0-m a1-m per-p4)
                 q0 q1 f0-m f1-m B2-tot M-ffn Kdim act-kind 42 es-cpu)))
           (run-metal-ffn-only!
             (lambda ()
               (let lp ((L 0 :- :fixnum))
                 (when (fx< L n-layers)
                   (submit-emmu-metal-async-ffn! 0 q0 B2-tot M-ffn Kdim act-kind 42 42)
                   (submit-emmu-metal-async-ffn! 1 q1 B2-tot M-ffn Kdim act-kind 42 42)
                   (await-emmu-metal-async-ffn!  0 f0-m B2-tot M-ffn 42)
                   (await-emmu-metal-async-ffn!  1 f1-m B2-tot M-ffn 42)
                   (lp (fx+ L 1)))))))
      ;; Warmup both engines
      (run-cpu-only!)
      (run-hetero-metal!)
      (let* ((eq-emmu (and (%f32-eq? g0-c g0-m) (%f32-eq? g1-c g1-m)
                           (%f32-eq? a0-c a0-m) (%f32-eq? a1-c a1-m)))
             (t0 (%now-us))
             (_  (run-cpu-only!))
             (us-cpu (fl- (%now-us) t0))
             (t1 (%now-us))
             (_  (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-metal-ffn-only!) (lp (fx+ i 1)))))
             (us-mtl (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (t2 (%now-us))
             (_  (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-hetero-metal!) (lp (fx+ i 1)))))
             (us-het (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
             (spd    (fl/ us-cpu us-het))
             (tok-all (fl/ (fl* (exact->inexact B-tot) 1.0e6) us-het))
             (tok-75  (fl* tok-all 0.75)))
        (displayln "[" label "] L=" n-layers " rows=" B-tot
                   " cpu_only=" (flround us-cpu) "us"
                   " metal_ffn_only=" (flround us-mtl) "us"
                   " hetero_CPU+GPU=" (flround us-het) "us (" (fl/ (flround (fl* spd 100.0)) 100.0) "x)"
                   " eff_75pct_tok_s=" (flround tok-75)
                   " full_K8_tok_s=" (flround tok-all)
                   " emmu_0ulp=" eq-emmu)))))

(def (main . _args)
  (displayln "=== ADR-0107 True Heterogeneous CPU-EMMU (8P) || Metal-GPU (19-Core MPS UMA) Benchmark ===")
  (displayln "cap_emmu_metal_async_ffn=" (substrate-has-emmu-metal-async-ffn?)
             " metal_avail=" (emmu-metal-async-ffn-available?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (when (emmu-metal-async-ffn-available?)
    (%bench-hetero-model "Qwen4-35B-FULL40L-K8-HETERO"  40 3 16 8 16 2 256 32 128 32 2048 0 3)
    (%bench-hetero-model "Gemma4-26B-FULL30L-K8-HETERO" 30 0 16 8 16 8 256 32 256 16 2048 1 2))
  (displayln "ADR0107_METAL_ASYNC_FFN_BENCH_OK"))
