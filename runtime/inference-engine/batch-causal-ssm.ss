;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Causal Chunked Weight-Shared & Parallel-Head Hybrid-SSM Layer Execution
;;; (`runtime/inference-engine/batch-causal-ssm.ss`).
;;;
;;; Executes Pre-Attn RMSNorm + `ssm-wqkv/wz/wa/wb` + `wo` weight-shared across
;;; all `m >= 1` tokens (`1x` DRAM weight read, `eff-w`-core row-block SMP!),
;;; hoists reusable zero-alloc `batch-ssm-scratch` per `batch-wave-scratch`,
;;; and parallelizes disjoint `snh` Gated DeltaNet heads across `eff-w` cores
;;; during `M=1` interactive decode (`0-ULP` exact).
;;; Strictly ZERO C/FFI, ZERO OS mutexes, `< 270` LOC.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! rmsnorm-f32! rmsnorm-f32/cell! silu-f64)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-prefill
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-superblocks
                 metal-resident-ssm-pre-proj! metal-resident-post-attn-norm!))

(export batch-layer-ssm-batch-eligible?
        batch-exec-causal-ssm-layer!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Wait-Free Hoisted Zero-Alloc SSM Wave Scratch (Keyed by `wsc`) ───────────

(defstruct batch-ssm-scratch
  (cap-m cap-dqkv cap-dv cap-snh cap-shv cap-ng
   qkv-v z-v a-v b-v y-v qkv-acts yhs rms-cells)
  transparent: #t
  final: #t)

(def *ssm-scratch-cache* (make-atomic-box '()))

(def (%make-ssm-scratch m dqkv dv snh shv ng)
  (let* ((cm (fxmax 1 m)) (cq (fxmax 1 dqkv)) (cv (fxmax 1 dv))
         (ch (fxmax 1 snh)) (cs (fxmax 1 shv)) (cg (fxmax 1 ng))
         (qkv-v (make-vector cm #f)) (z-v (make-vector cm #f))
         (a-v   (make-vector cm #f)) (b-v (make-vector cm #f))
         (y-v   (make-vector cm #f))
         (qacts (make-vector cg #f))
         (yhs   (make-vector (fxmax cg ch) #f))
         (cells (make-vector (fxmax cg ch) #f)))
    (let lp ((p 0))
      (when (fx< p cm)
        (vector-set! qkv-v p (make-f32vector cq 0.0))
        (vector-set! z-v   p (make-f32vector cv 0.0))
        (vector-set! a-v   p (make-f32vector ch 0.0))
        (vector-set! b-v   p (make-f32vector ch 0.0))
        (vector-set! y-v   p (make-f32vector cv 0.0))
        (lp (fx+ p 1))))
    (let glp ((i 0))
      (when (fx< i cg)
        (vector-set! qacts i (make-f32vector cq 0.0))
        (glp (fx+ i 1))))
    (let ylp ((i 0) (ny (fxmax cg ch)))
      (when (fx< i ny)
        (vector-set! yhs i (make-f32vector cs 0.0))
        (vector-set! cells i (make-f64vector 2 0.0))
        (ylp (fx+ i 1) ny)))
    (make-batch-ssm-scratch cm cq cv ch cs cg qkv-v z-v a-v b-v y-v qacts yhs cells)))

(def (%take-n xs n)
  (if (or (fx<= n 0) (null? xs)) '() (cons (car xs) (%take-n (cdr xs) (fx- n 1)))))

(def (%ensure-ssm-scratch! wsc m dqkv dv snh shv ng)
  (let* ((tbl  (atomic-box-ref *ssm-scratch-cache* (memory-order acquire)))
         (cell (assq wsc tbl))
         (cur  (and cell (cdr cell))))
    (if (and (batch-ssm-scratch? cur)
             (fx>= (batch-ssm-scratch-cap-m cur) m)
             (fx>= (batch-ssm-scratch-cap-dqkv cur) dqkv)
             (fx>= (batch-ssm-scratch-cap-dv cur) dv)
             (fx>= (batch-ssm-scratch-cap-snh cur) snh)
             (fx>= (batch-ssm-scratch-cap-shv cur) shv)
             (fx>= (batch-ssm-scratch-cap-ng cur) ng))
      (begin
        (record-ssm-scratch-reuse!)
        cur)
      (let* ((nm (if cur (fxmax m (batch-ssm-scratch-cap-m cur)) m))
             (nq (if cur (fxmax dqkv (batch-ssm-scratch-cap-dqkv cur)) dqkv))
             (nv (if cur (fxmax dv (batch-ssm-scratch-cap-dv cur)) dv))
             (nh (if cur (fxmax snh (batch-ssm-scratch-cap-snh cur)) snh))
             (ns (if cur (fxmax shv (batch-ssm-scratch-cap-shv cur)) shv))
             (ng* (if cur (fxmax ng (batch-ssm-scratch-cap-ng cur)) ng))
             (fresh (%make-ssm-scratch nm nq nv nh ns ng*)))
        (let cas-lp ()
          (let* ((old  (atomic-box-ref *ssm-scratch-cache* (memory-order acquire)))
                 (rest (let flt ((xs old) (acc '()))
                         (if (null? xs) (reverse acc)
                           (if (eq? (caar xs) wsc)
                             (flt (cdr xs) acc)
                             (flt (cdr xs) (cons (car xs) acc))))))
                 (next (cons (cons wsc fresh) (%take-n rest 63))))
            (unless (eq? (atomic-box-compare-and-swap! *ssm-scratch-cache* old next (memory-order acquire-release)) old)
              (cas-lp))))
        fresh))))

(def (%ssm-shard-lo total shards k)
  (cond ((fx<= k 0) 0) ((fx>= k shards) total) (else (fxquotient (fx* k total) shards))))

;; Causal Conv1D + SiLU step in-place on `state[0 .. conv-n)` -> `qkv-act`.
(def (%ssm-conv1d-step! state qkv cw qkv-act dqkv ck)
  (declare (not safe))
  (let clp ((c 0))
    (when (##fx< c dqkv)
      (let ((acc (##fl* (##f32vector-ref qkv c)
                        (##f32vector-ref cw (##fx+ (##fx* c ck) (##fx- ck 1))))))
        (let tap ((k 0) (s acc))
          (if (##fx>= k (##fx- ck 1))
            (begin
              (##f32vector-set! qkv-act c (silu-f64 s))
              (when (##fx> ck 1)
                (let sh ((j 0))
                  (when (##fx< j (##fx- ck 2))
                    (##f32vector-set! state (##fx+ (##fx* j dqkv) c)
                                      (##f32vector-ref state (##fx+ (##fx* (##fx+ j 1) dqkv) c)))
                    (sh (##fx+ j 1))))
                (##f32vector-set! state (##fx+ (##fx* (##fx- ck 2) dqkv) c)
                                  (##f32vector-ref qkv c))))
            (tap (##fx+ k 1)
                 (##fl+ s (##fl* (##f32vector-ref state (##fx+ (##fx* k dqkv) c))
                                 (##f32vector-ref cw (##fx+ (##fx* c ck) k))))))))
      (clp (##fx+ c 1)))))

;; Disjoint per-head Gated DeltaNet recurrent update for head `h`.
(def (%ssm-deltanet-head-step! state qkv-act z a-raw b-raw abias ascale snorm
                               y-out yh rcell h dk shk shv conv-n)
  (declare (not safe))
  (let* ((decay (##flexp (##fl- 0.0 (##fl* (##flabs (##f32vector-ref ascale h))
                                           (##fl+ 0.01 (##flabs (##fl+ (##f32vector-ref a-raw h)
                                                                       (##f32vector-ref abias h))))))))
         (beta  (forward-sigmoid-f64 (##f32vector-ref b-raw h)))
         (qoff  (##fx* h shk))
         (koff  (##fx+ dk (##fx* h shk)))
         (voff  (##fx+ (##fx* 2 dk) (##fx* h shv)))
         (soff  (##fx+ conv-n (##fx* h shk shv))))
    (let vlp ((j 0))
      (when (##fx< j shv)
        (let* ((col-off (##fx+ soff (##fx* j shk)))
               (pred (let klp ((i 0) (acc 0.0))
                       (if (##fx>= i shk) acc
                         (let ((sv (##fl* decay (##f32vector-ref state (##fx+ col-off i)))))
                           (##f32vector-set! state (##fx+ col-off i) sv)
                           (klp (##fx+ i 1) (##fl+ acc (##fl* sv (##f32vector-ref qkv-act (##fx+ koff i)))))))))
               (delta (##fl* beta (##fl- (##f32vector-ref qkv-act (##fx+ voff j)) pred))))
          (let ulp ((i 0) (ro 0.0))
            (if (##fx>= i shk)
              (##f32vector-set! yh j ro)
              (let ((nv (##fl+ (##f32vector-ref state (##fx+ col-off i))
                               (##fl* delta (##f32vector-ref qkv-act (##fx+ koff i))))))
                (##f32vector-set! state (##fx+ col-off i) nv)
                (ulp (##fx+ i 1) (##fl+ ro (##fl* nv (##f32vector-ref qkv-act (##fx+ qoff i)))))))))
        (vlp (##fx+ j 1))))
    (rmsnorm-f32/cell! yh 0 snorm 0 yh 0 shv 1e-5 rcell)
    (let glp ((j 0))
      (when (##fx< j shv)
        (##f32vector-set! y-out (##fx+ (##fx* h shv) j)
                          (##fl* (##f32vector-ref yh j)
                                 (silu-f64 (##f32vector-ref z (##fx+ (##fx* h shv) j)))))
        (glp (##fx+ j 1))))))

(def (batch-layer-ssm-batch-eligible? model lw m rows p-idxs)
  (and (fx>= m 1)
       (fx= (layer-weights-kind lw) +layer-linear-ssm+)
       (f32vector? (layer-weights-ssm-wqkv lw))
       (f32vector? (layer-weights-ssm-wz lw))
       (f32vector? (layer-weights-ssm-wa lw))
       (f32vector? (layer-weights-ssm-wb lw))
       (f32vector? (layer-weights-wo lw))
       (not (batch-any-edvm-manifold? rows p-idxs m))))

(def (batch-exec-causal-ssm-layer!
       model bc pool eff-w l lw rows p-idxs hrows wsc m ser-mc (h-v #f) (h-res-box #f))
  (let* ((hdim   (model-hidden-dim model))
         (snh    (fxmax 1 (model-ssm-n-heads model)))
         (shk    (fxmax 1 (model-ssm-head-k-dim model)))
         (shv    (fxmax 1 (model-ssm-head-v-dim model)))
         (ck     (fxmax 1 (model-ssm-conv-kernel model)))
         (dk     (fx* snh shk))
         (dv     (fx* snh shv))
         (dqkv   (fx+ (fx* 2 dk) dv))
         (conv-n (fx* (fxmax 0 (fx- ck 1)) dqkv))
         (tpb    (fxmax 1 (model-tokens-per-block model)))
         (dec?   (not (fx= (model-ssm-decoupled model) 0)))
         (rms-a  (layer-weights-rms-att lw))
         (panorm (layer-weights-post-attn-norm lw))
         (rms-f  (layer-weights-rms-ffn lw))
         (cw     (layer-weights-ssm-conv-w lw))
         (abias  (layer-weights-ssm-a-bias lw))
         (ascale (layer-weights-ssm-a-scale lw))
         (snorm  (layer-weights-ssm-norm-w lw))
         (xb-v   (batch-wave-scratch-xb-v wsc))
         (xb2-v  (batch-wave-scratch-xb2-v wsc))
         (groups (batch-group-indices-by-seq rows p-idxs m))
         (ng     (vector-length groups))
         (ssc    (%ensure-ssm-scratch! wsc m dqkv dv snh shv ng))
         (qkv-v  (batch-ssm-scratch-qkv-v ssc))
         (z-v    (batch-ssm-scratch-z-v ssc))
         (a-v    (batch-ssm-scratch-a-v ssc))
         (b-v    (batch-ssm-scratch-b-v ssc))
         (y-v    (batch-ssm-scratch-y-v ssc))
         (qacts  (batch-ssm-scratch-qkv-acts ssc))
         (yhs    (batch-ssm-scratch-yhs ssc))
         (rcells (batch-ssm-scratch-rms-cells ssc)))
    ;; 1. Pre-Attn RMSNorm + SSM input projections: 1-CB Super-Block (`SBF-4`, `4 -> 1` CB) or SMP fallback.
    (if (and h-v (metal-resident-ssm-pre-proj!
                   rms-a (layer-weights-ssm-wqkv lw) (layer-weights-ssm-wz lw)
                   (layer-weights-ssm-wa lw) (layer-weights-ssm-wb lw)
                   h-v qkv-v z-v a-v b-v m dqkv dv snh hdim
                   (and (box? h-res-box) (unbox h-res-box))))
      (when (box? h-res-box) (set-box! h-res-box #t))
      (begin
        (when (box? h-res-box) (set-box! h-res-box #f))
        (batch-pool-dispatch! bc pool m
          (lambda (p sc)
            (let ((cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-mc)))
              (rmsnorm-f32/cell! (vector-ref hrows (vector-ref p-idxs p)) 0 rms-a 0 (vector-ref xb-v p) 0 hdim 1e-5 cell))))
        (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wqkv lw) 0 xb-v qkv-v m dqkv hdim ser-mc)
        (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wz lw)   0 xb-v z-v   m dv   hdim ser-mc)
        (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wa lw)   0 xb-v a-v   m snh  hdim ser-mc)
        (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wb lw)   0 xb-v b-v   m snh  hdim ser-mc)))
    ;; 2. Chunk-hot causal Conv1D + Gated DeltaNet scan (parallel across `snh` heads when `ng=1, m=1`!).
    (if (and (fx= ng 1) (fx= m 1) (batch-smp-pool? pool) (fx>= eff-w 2) (fx>= snh 2))
      (let* ((cell    (vector-ref groups 0))
             (seq     (car cell))
             (p       (car (cdr cell)))
             (pos     (batch-row-pos (vector-ref rows (vector-ref p-idxs p))))
             (state   (forward-read-ssm-state model l seq pos))
             (qkv-act (vector-ref qacts 0))
             (z       (vector-ref z-v p))
             (a-raw   (vector-ref a-v p))
             (b-raw   (vector-ref b-v p))
             (y-out   (vector-ref y-v p))
             (n-w     (fxmin eff-w snh)))
        (record-ssm-head-par-wave!)
        (%ssm-conv1d-step! state (vector-ref qkv-v p) cw qkv-act dqkv ck)
        (batch-pool-dispatch! bc pool n-w
          (lambda (w _sc)
            (let ((h-lo (%ssm-shard-lo snh n-w w))
                  (h-hi (%ssm-shard-lo snh n-w (fx+ w 1)))
                  (yh   (vector-ref yhs w))
                  (rc   (vector-ref rcells w)))
              (let hlp ((h h-lo))
                (when (fx< h h-hi)
                  (%ssm-deltanet-head-step!
                    state qkv-act z a-raw b-raw abias ascale snorm
                    y-out yh rc h dk shk shv conv-n)
                  (hlp (fx+ h 1)))))))
        (forward-write-ssm-state! model l seq pos state))
      (batch-pool-dispatch! bc pool ng
        (lambda (gi _sc)
          (let* ((cell     (vector-ref groups gi))
                 (seq      (car cell))
                 (ps       (cdr cell))
                 (pos0     (batch-row-pos (vector-ref rows (vector-ref p-idxs (car ps)))))
                 (state    (forward-read-ssm-state model l seq pos0))
                 (qkv-act  (vector-ref qacts gi))
                 (yh       (vector-ref yhs gi))
                 (rc       (vector-ref rcells gi))
                 (last-pos pos0))
            (let slp ((xs ps))
              (when (pair? xs)
                (let* ((p     (car xs))
                       (pos   (batch-row-pos (vector-ref rows (vector-ref p-idxs p))))
                       (qkv   (vector-ref qkv-v p))
                       (z     (vector-ref z-v p))
                       (a-raw (vector-ref a-v p))
                       (b-raw (vector-ref b-v p))
                       (y-out (vector-ref y-v p)))
                  (set! last-pos pos)
                  (%ssm-conv1d-step! state qkv cw qkv-act dqkv ck)
                  (let hlp ((h 0))
                    (when (fx< h snh)
                      (%ssm-deltanet-head-step!
                        state qkv-act z a-raw b-raw abias ascale snorm
                        y-out yh rc h dk shk shv conv-n)
                      (hlp (fx+ h 1))))
                  (when (and (not dec?) (pair? (cdr xs))
                             (not (fx= (fxquotient pos tpb)
                                       (fxquotient (batch-row-pos (vector-ref rows (vector-ref p-idxs (cadr xs)))) tpb))))
                    (forward-write-ssm-state! model l seq pos state)))
                (slp (cdr xs))))
            (forward-write-ssm-state! model l seq last-pos state)))))
    ;; 3. Post-Attn `wo` + Norm + Residual + FFN RMSNorm: 1-CB Super-Block (`SBF-2a`) or SMP fallback.
    (if (and h-v (metal-resident-post-attn-norm!
                   (layer-weights-wo lw) panorm rms-f y-v h-v xb-v m hdim dv
                   (and (box? h-res-box) (unbox h-res-box)) #t))
      (when (box? h-res-box) (set-box! h-res-box #t))
      (begin
        (when (box? h-res-box) (set-box! h-res-box #f))
        (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-wo lw) 0 y-v xb2-v m hdim dv ser-mc)
        (batch-pool-dispatch! bc pool m
          (lambda (p sc)
            (let ((x    (vector-ref hrows (vector-ref p-idxs p)))
                  (xb   (vector-ref xb-v p))
                  (xb2  (vector-ref xb2-v p))
                  (cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-mc)))
              (when panorm (rmsnorm-f32/cell! xb2 0 panorm 0 xb2 0 hdim 1e-5 cell))
              (axpy-f32! 1.0 xb2 0 x 0 hdim)
              (rmsnorm-f32/cell! x 0 rms-f 0 xb 0 hdim 1e-5 cell))))))
    (void)))
