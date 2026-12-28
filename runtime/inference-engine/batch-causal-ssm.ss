;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Causal Chunked Weight-Shared Hybrid-SSM Layer Execution for 35B Qwen3.5
;;; (`runtime/inference-engine/batch-causal-ssm.ss`).
;;;
;;; Executes Pre-Attn RMSNorm + `ssm-wqkv/wz/wa/wb` + `wo` weight-shared across
;;; all `m` tokens (`1x` DRAM weight read) while running Conv1D + Gated DeltaNet
;;; recurrence on a single chunk-hot `f32vector` state per sequence (`1` SSM pool
;;; read + `1` write per layer, parallel across distinct sequences, `0-ULP` exact).
;;; Strictly ZERO C/FFI, ZERO OS mutexes, `< 180` LOC.

(import (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! rmsnorm-f32! silu-f64)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-prefill)

(export batch-layer-ssm-batch-eligible?
        batch-exec-causal-ssm-layer!)

(declare (block) (standard-bindings) (extended-bindings))

(def (batch-layer-ssm-batch-eligible? model lw m rows p-idxs)
  (and (fx>= m 2)
       (fx= (layer-weights-kind lw) +layer-linear-ssm+)
       (f32vector? (layer-weights-ssm-wqkv lw))
       (f32vector? (layer-weights-ssm-wz lw))
       (f32vector? (layer-weights-ssm-wa lw))
       (f32vector? (layer-weights-ssm-wb lw))
       (f32vector? (layer-weights-wo lw))
       (not (batch-any-edvm-manifold? rows p-idxs m))))

(def (batch-exec-causal-ssm-layer!
       model bc pool eff-w l lw rows p-idxs hrows wsc m ser-mc)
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
         (qkv-v  (make-vector m #f))
         (z-v    (make-vector m #f))
         (a-v    (make-vector m #f))
         (b-v    (make-vector m #f))
         (y-v    (make-vector m #f))
         (groups (batch-group-indices-by-seq rows p-idxs m))
         (ng     (vector-length groups)))
    (let ilp ((p 0))
      (when (fx< p m)
        (vector-set! qkv-v p (make-f32vector dqkv 0.0))
        (vector-set! z-v   p (make-f32vector dv 0.0))
        (vector-set! a-v   p (make-f32vector snh 0.0))
        (vector-set! b-v   p (make-f32vector snh 0.0))
        (vector-set! y-v   p (make-f32vector dv 0.0))
        (ilp (fx+ p 1))))
    ;; 1. Weight-shared Pre-Attn RMSNorm + SSM input projections (`1x` DRAM read!).
    (batch-pool-dispatch! bc pool m
      (lambda (p _sc)
        (rmsnorm-f32! (vector-ref hrows (vector-ref p-idxs p)) 0 rms-a 0 (vector-ref xb-v p) 0 hdim 1e-5)))
    (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wqkv lw) 0 xb-v qkv-v m dqkv hdim ser-mc)
    (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wz lw)   0 xb-v z-v   m dv   hdim ser-mc)
    (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wa lw)   0 xb-v a-v   m snh  hdim ser-mc)
    (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-ssm-wb lw)   0 xb-v b-v   m snh  hdim ser-mc)
    ;; 2. Chunk-hot causal Conv1D + Gated DeltaNet scan: ONE read + ONE write per seq!
    (batch-pool-dispatch! bc pool ng
      (lambda (gi _sc)
        (let* ((cell    (vector-ref groups gi))
               (seq     (car cell))
               (ps      (cdr cell))
               (pos0    (batch-row-pos (vector-ref rows (vector-ref p-idxs (car ps)))))
               (state   (forward-read-ssm-state model l seq pos0))
               (qkv-act (make-f32vector dqkv 0.0))
               (yh      (make-f32vector shv 0.0))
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
                ;; Causal Conv1D + SiLU
                (let clp ((c 0))
                  (when (fx< c dqkv)
                    (let ((acc (fl* (f32vector-ref qkv c) (f32vector-ref cw (fx+ (fx* c ck) (fx- ck 1))))))
                      (let tap ((k 0) (s acc))
                        (if (fx>= k (fx- ck 1))
                          (begin
                            (f32vector-set! qkv-act c (silu-f64 s))
                            (when (fx> ck 1)
                              (let sh ((j 0))
                                (when (fx< j (fx- ck 2))
                                  (f32vector-set! state (fx+ (fx* j dqkv) c)
                                                  (f32vector-ref state (fx+ (fx* (fx+ j 1) dqkv) c)))
                                  (sh (fx+ j 1))))
                              (f32vector-set! state (fx+ (fx* (fx- ck 2) dqkv) c) (f32vector-ref qkv c))))
                          (tap (fx+ k 1)
                               (fl+ s (fl* (f32vector-ref state (fx+ (fx* k dqkv) c))
                                           (f32vector-ref cw (fx+ (fx* c ck) k))))))))
                    (clp (fx+ c 1))))
                ;; Per-head Gated DeltaNet recurrent update
                (let hlp ((h 0))
                  (when (fx< h snh)
                    (let* ((decay (flexp (fl- 0.0 (fl* (flabs (f32vector-ref ascale h))
                                                       (fl+ 0.01 (flabs (fl+ (f32vector-ref a-raw h) (f32vector-ref abias h))))))))
                           (beta  (forward-sigmoid-f64 (f32vector-ref b-raw h)))
                           (qoff  (fx* h shk))
                           (koff  (fx+ dk (fx* h shk)))
                           (voff  (fx+ (fx* 2 dk) (fx* h shv)))
                           (soff  (fx+ conv-n (fx* h shk shv))))
                      (let vlp ((j 0))
                        (when (fx< j shv)
                          (let* ((col-off (fx+ soff (fx* j shk)))
                                 (pred (let klp ((i 0) (acc 0.0))
                                         (if (fx>= i shk) acc
                                           (let ((sv (fl* decay (f32vector-ref state (fx+ col-off i)))))
                                             (f32vector-set! state (fx+ col-off i) sv)
                                             (klp (fx+ i 1) (fl+ acc (fl* sv (f32vector-ref qkv-act (fx+ koff i)))))))))
                                 (delta (fl* beta (fl- (f32vector-ref qkv-act (fx+ voff j)) pred))))
                            (let ulp ((i 0) (ro 0.0))
                              (if (fx>= i shk)
                                (f32vector-set! yh j ro)
                                (let ((nv (fl+ (f32vector-ref state (fx+ col-off i))
                                               (fl* delta (f32vector-ref qkv-act (fx+ koff i))))))
                                  (f32vector-set! state (fx+ col-off i) nv)
                                  (ulp (fx+ i 1) (fl+ ro (fl* nv (f32vector-ref qkv-act (fx+ qoff i)))))))))
                          (vlp (fx+ j 1))))
                      (rmsnorm-f32! yh 0 snorm 0 yh 0 shv 1e-5)
                      (let glp ((j 0))
                        (when (fx< j shv)
                          (f32vector-set! y-out (fx+ (fx* h shv) j)
                                          (fl* (f32vector-ref yh j) (silu-f64 (f32vector-ref z (fx+ (fx* h shv) j)))))
                          (glp (fx+ j 1)))))
                    (hlp (fx+ h 1))))
                ;; For non-decoupled slab SSM, flush at block boundary if next token enters a new block.
                (when (and (not dec?) (pair? (cdr xs))
                           (not (fx= (fxquotient pos tpb)
                                     (fxquotient (batch-row-pos (vector-ref rows (vector-ref p-idxs (cadr xs)))) tpb))))
                  (forward-write-ssm-state! model l seq pos state)))
              (slp (cdr xs))))
          ;; Single final SSM state commit per sequence per layer!
          (forward-write-ssm-state! model l seq last-pos state))))
    ;; 3. Weight-shared `wo` + Post-Attn Norm + Residual + FFN RMSNorm.
    (batch-dispatch-row-block-matvec! bc pool eff-w (layer-weights-wo lw) 0 y-v xb2-v m hdim dv ser-mc)
    (batch-pool-dispatch! bc pool m
      (lambda (p _sc)
        (let ((x   (vector-ref hrows (vector-ref p-idxs p)))
              (xb  (vector-ref xb-v p))
              (xb2 (vector-ref xb2-v p)))
          (when panorm (rmsnorm-f32! xb2 0 panorm 0 xb2 0 hdim 1e-5))
          (axpy-f32! 1.0 xb2 0 x 0 hdim)
          (rmsnorm-f32! x 0 rms-f 0 xb 0 hdim 1e-5))))
    (void)))
