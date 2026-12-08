;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0107 Red-Team / Blue-Team & Heterogeneous CPU-EMMU || Metal-GPU UMA
;;; Qualification Suite (`Runtime.emmu +metal-async-ffn`).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu/spec-tree-verify
        :tao3k/kontinuum/runtime/emmu/metal-async-ffn)

(export emmu-metal-async-ffn-redteam-test)

(def +fp16-pos-half+ #x3800)
(def +fp16-neg-half+ #xB800)

(def (%raises? thunk) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%cpu-ref-glu (x : :f32vector) (wg : :f32vector) (wu : :f32vector)
                   (B : :fixnum) (M : :fixnum) (K : :fixnum) (act : :fixnum)) => :f32vector
  (let ((out (make-f32vector (fx* B M) 0.0)))
    (let b-lp ((b 0 :- :fixnum))
      (when (fx< b B)
        (let m-lp ((m 0 :- :fixnum))
          (when (fx< m M)
            (let ((g 0.0) (u 0.0)
                  (xb (fx* b K)) (wm (fx* m K)))
              (let k-lp ((k 0 :- :fixnum))
                (when (fx< k K)
                  (let ((xv (f32vector-ref x (fx+ xb k))))
                    (set! g (fl+ g (fl* xv (f32vector-ref wg (fx+ wm k)))))
                    (set! u (fl+ u (fl* xv (f32vector-ref wu (fx+ wm k))))))
                  (k-lp (fx+ k 1))))
              (let ((val (if (fx= act 0)
                           (fl* (fl/ g (fl+ 1.0 (flexp (fl- g)))) u)
                           (let* ((c (fl* 0.7978845608 (fl+ g (fl* 0.044715 (fl* g (fl* g g))))))
                                  (e2 (flexp (fl* 2.0 c)))
                                  (th (fl/ (fl- e2 1.0) (fl+ e2 1.0))))
                             (fl* (fl* 0.5 (fl* g (fl+ 1.0 th))) u)))))
                (f32vector-set! out (fx+ (fx* b M) m) val)))
            (m-lp (fx+ m 1))))
        (b-lp (fx+ b 1))))
    out))

(def emmu-metal-async-ffn-redteam-test
  (test-suite "ADR-0107 Zero-Copy UMA Async Metal GPU FFN || CPU EMMU Ping-Pong"

    (test-case "C substrate advertises CAP_EMMU_METAL_ASYNC_FFN with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-metal-async-ffn?) => #t)))

    (test-case "Red-Team RT-1..4: Linear UMA slot FSM, tenant binding, and Metal MPS accuracy"
      (when (emmu-metal-async-ffn-available?)
        (let* ((B 16) (M 64) (K 64)
               (wg (make-f32vector (fx* M K) 0.0))
               (wu (make-f32vector (fx* M K) 0.0))
               (x  (make-f32vector (fx* B K) 0.0))
               (o0 (make-f32vector (fx* B M) 0.0))
               (o1 (make-f32vector (fx* B M) 0.0)))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i (fx* M K))
              (f32vector-set! wg i (fl* 0.05 (flsin (fl* (exact->inexact i) 0.017))))
              (f32vector-set! wu i (fl* 0.05 (flcos (fl* (exact->inexact i) 0.013))))
              (lp (fx+ i 1))))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i (fx* B K))
              (f32vector-set! x i (fl* 0.25 (flsin (fl* (exact->inexact i) 0.011))))
              (lp (fx+ i 1))))
          (init-emmu-metal-async-ffn-pool! B M K wg wu)
          ;; RT-2: Premature await on IDLE slot 0 rejected fail-closed
          (check (%raises? (lambda () (await-emmu-metal-async-ffn! 0 o0 B M 42))) => #t)
          ;; RT-1: Zero domain and cross-tenant submit rejected fail-closed
          (check (%raises? (lambda () (submit-emmu-metal-async-ffn! 0 x B M K 0 0 0))) => #t)
          (check (%raises? (lambda () (submit-emmu-metal-async-ffn! 0 x B M K 0 42 43))) => #t)
          ;; RT-3 & RT-4: OOB slot 2 and B > max_B rejected fail-closed
          (check (%raises? (lambda () (submit-emmu-metal-async-ffn! 2 x B M K 0 42 42))) => #t)
          (check (%raises? (lambda () (submit-emmu-metal-async-ffn! 0 x (fx+ B 1) M K 0 42 42))) => #t)
          ;; Submit legitimate SiLU on slot 0 and GeGLU on slot 1 concurrently!
          (submit-emmu-metal-async-ffn! 0 x B M K +emmu-mtl-act-silu+  42 42)
          (submit-emmu-metal-async-ffn! 1 x B M K +emmu-mtl-act-geglu+ 42 42)
          ;; RT-2: Double-submit on inflight slot 0 rejected fail-closed
          (check (%raises? (lambda () (submit-emmu-metal-async-ffn! 0 x B M K 0 42 42))) => #t)
          ;; RT-1: Cross-tenant await theft on slot 0 rejected fail-closed (slot stays intact!)
          (check (%raises? (lambda () (await-emmu-metal-async-ffn! 0 o0 B M 99))) => #t)
          ;; RT-4: Output shape mismatch on await rejected fail-closed
          (check (%raises? (lambda () (await-emmu-metal-async-ffn! 0 o0 8 M 42))) => #t)
          ;; Rightful tenant completes both slots cleanly
          (await-emmu-metal-async-ffn! 0 o0 B M 42)
          (await-emmu-metal-async-ffn! 1 o1 B M 42)
          ;; Numerical accuracy vs exact FP32 CPU reference (FP16 MPS tolerance < 5e-3)
          (let ((ref0 (%cpu-ref-glu x wg wu B M K +emmu-mtl-act-silu+))
                (ref1 (%cpu-ref-glu x wg wu B M K +emmu-mtl-act-geglu+))
                (md0  0.0)
                (md1  0.0))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i (fx* B M))
                (let ((d0 (flabs (fl- (f32vector-ref o0 i) (f32vector-ref ref0 i))))
                      (d1 (flabs (fl- (f32vector-ref o1 i) (f32vector-ref ref1 i)))))
                  (when (fl> d0 md0) (set! md0 d0))
                  (when (fl> d1 md1) (set! md1 d1)))
                (lp (fx+ i 1))))
            (check (fl< md0 5.0e-3) => #t)
            (check (fl< md1 5.0e-3) => #t)))))

    (test-case "Live 8-Layer Heterogeneous CPU-EMMU || Metal-GPU UMA Ping-Pong 0-ULP vs Serial"
      (when (emmu-metal-async-ffn-available?)
        (let* ((B-mb 8) (nq 8) (nkv 2) (nb 16) (bt 32) (hd 64)
               (nh-gdn 8) (dk 64) (dv 64) (K-tree 4) (M-ffn 128) (K-dim (fx* nq hd))
               (sched (make-periodic-hybrid-layer-schedule 8 3)) ;; 6 GDN + 2 GQA
               (topo  (make-linear-spec-tree-topology K-tree))
               (par   (emmu-spec-tree-topology-parent topo))
               (amask (emmu-spec-tree-topology-ancestor-mask topo))
               (q2-sz (fx* B-mb K-dim))
               (f2-sz (fx* B-mb M-ffn))
               (m-sz  (fx* nkv nb))
               (tok-sz (fx* m-sz bt))
               (kv8-sz (fx* tok-sz hd))
               (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
               (q0    (make-f32vector q2-sz 0.21)) (q1 (make-f32vector q2-sz 0.23))
               (kmin  (make-u16vector (fx* m-sz hd) +fp16-neg-half+))
               (kmax  (make-u16vector (fx* m-sz hd) +fp16-pos-half+))
               (bdom  (make-u32vector m-sz 42)) (bseq (make-u32vector m-sz 4))
               (btier (make-emmu-mixed-kv-tier-table nkv nb 2 2))
               (ks32  (make-f32vector kv8-sz 0.15)) (vs32 (make-f32vector kv8-sz 0.11))
               (k8    (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
               (k8s   (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
               (k4    (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
               (k4s   (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
               (sf32  (make-f32vector (fx* nh-gdn (fx* dv dk)) 0.05))
               (si8   (make-u8vector (fx* nh-gdn (fx* dv dk)) 0))
               (ssc   (make-f32vector (fx* nh-gdn dv) 0.0))
               (gq0   (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.07))
               (gq1   (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.09))
               (gk    (make-f32vector (fx* nh-gdn (fx* K-tree dk)) 0.06))
               (gv    (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.12))
               (gal   (make-f32vector (fx* nh-gdn K-tree) 0.90))
               (gbe   (make-f32vector (fx* nh-gdn K-tree) 0.25))
               (wg    (make-f32vector (fx* M-ffn K-dim) 0.03))
               (wu    (make-f32vector (fx* M-ffn K-dim) 0.04))
               (rdom-h (make-u32vector B-mb 42))
               (rdom-f (make-u32vector (fx* B-mb 2) 42))
               (inv-sd (fl/ 1.0 (flsqrt (exact->inexact hd))))
               (ko0   (make-u32vector 4 0)) (ko1 (make-u32vector 4 0))
               (g0-s  (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
               (g1-s  (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
               (a0-s  (make-f32vector q2-sz 0.0)) (a1-s (make-f32vector q2-sz 0.0))
               (f0-s  (make-f32vector f2-sz 0.0)) (f1-s (make-f32vector f2-sz 0.0))
               (g0-p  (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
               (g1-p  (make-f32vector (fx* nh-gdn (fx* K-tree dv)) 0.0))
               (a0-p  (make-f32vector q2-sz 0.0)) (a1-p (make-f32vector q2-sz 0.0))
               (f0-p  (make-f32vector f2-sz 0.0)) (f1-p (make-f32vector f2-sz 0.0))
               (pool  (create-worker-slab-pool 8))
               (plan  (compile-emmu-hybrid-layer-graph-plan sched (fx* B-mb 2) B-mb 42 rdom-f 4 4 8)))
          (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
          (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
          (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
          (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
          (quantize-emmu-gdn-q8-state! sf32 nh-gdn dv dk si8 ssc)
          (init-emmu-metal-async-ffn-pool! B-mb M-ffn K-dim wg wu)
          (let ((gdn-fn
                  (lambda (g0 g1 _L mb sidx)
                    (let ((lo (fx* sidx 2)) (hi (fx+ (fx* sidx 2) 2)))
                      (emmu-gdn-q8-spec-tree-range!
                        si8 ssc (if (fx= mb 0) gq0 gq1) gk gv gal gbe
                        par amask #f nh-gdn lo hi K-tree 0 dk dv 42 42
                        (if (fx= mb 0) g0 g1)))))
                (gqa-fn
                  (lambda (a0 a1 _L mb sidx)
                    (emmu-s32-mixed-kv-2d-range!
                      (if (fx= mb 0) q0 q1) kmin kmax bdom bseq btier
                      k8 k8s v8 v8s k4 k4s v4 v4s
                      B-mb nq nkv sidx (fx+ sidx 1) nb bt hd 42 rdom-h 2 2 0.25 inv-sd
                      (if (fx= mb 0) a0 a1) (if (fx= mb 0) ko0 ko1)))))
            ;; Serial CPU-EMMU + Serial Metal-FFN baseline
            (let lp ((L 0 :- :fixnum))
              (when (fx< L 8)
                (let ((fn (if (fx= (u8vector-ref sched L) +emmu-layer-kind-gdn-5tier+)
                            (lambda (mb i) (gdn-fn g0-s g1-s L mb i))
                            (lambda (mb i) (gqa-fn a0-s a1-s L mb i)))))
                  (let s ((i 0 :- :fixnum)) (when (fx< i 4) (fn 0 i) (fn 1 i) (s (fx+ i 1)))))
                (submit-emmu-metal-async-ffn! 0 q0 B-mb M-ffn K-dim 0 42 42)
                (await-emmu-metal-async-ffn!  0 f0-s B-mb M-ffn 42)
                (submit-emmu-metal-async-ffn! 1 q1 B-mb M-ffn K-dim 0 42 42)
                (await-emmu-metal-async-ffn!  1 f1-s B-mb M-ffn 42)
                (lp (fx+ L 1))))
            ;; Overlapped CPU-EMMU || Metal-GPU UMA Ping-Pong
            (let ((n-subs (execute-emmu-hybrid-metal-uma-pingpong-smp!
                            plan pool
                            (lambda (L mb i) (gdn-fn g0-p g1-p L mb i))
                            (lambda (L mb i) (gqa-fn a0-p a1-p L mb i))
                            q0 q1 f0-p f1-p B-mb M-ffn K-dim 0 42 4)))
              (check n-subs => 16)
              (check (%f32-exact-eq? g0-s g0-p) => #t)
              (check (%f32-exact-eq? g1-s g1-p) => #t)
              (check (%f32-exact-eq? a0-s a0-p) => #t)
              (check (%f32-exact-eq? a1-s a1-p) => #t)
              (check (%f32-exact-eq? f0-s f0-p) => #t)
              (check (%f32-exact-eq? f1-s f1-p) => #t))))))))
