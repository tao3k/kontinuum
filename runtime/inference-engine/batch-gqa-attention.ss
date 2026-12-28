;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cache-Line-Aligned (`64B`) Weight-Shared Batched GQA `Q/K/V/O` Execution
;;; (`runtime/inference-engine/batch-gqa-attention.ss`).
;;;
;;; Reads `wq`, `wk`, `wv`, and `wo` ONCE per `8`-row tile across all `m` active
;;; sequences while preserving strict `0-ULP` bit-exact equivalence with per-row
;;; GQA execution (`forward-row-layer-attn-and-ffn-norm!`), cleanly falling back
;;; for `m < 2`, MLA latent layers, and linear SSM layers.

(import :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-prefill
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-ssm
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! rmsnorm-f32!))

(export batch-layer-gqa-eligible?
        batch-exec-layer-attn-and-ffn-norm!)

(declare (block) (standard-bindings) (extended-bindings))

(def (batch-layer-gqa-eligible? model lw (m : :fixnum)) => :boolean
  (and (fx>= m 2)
       (not (fx= (model-state-kind model) +state-mla-latent+))
       (not (fx= (layer-weights-kind lw) +layer-linear-ssm+))
       (f32vector? (layer-weights-wq lw))
       (f32vector? (layer-weights-wk lw))
       (f32vector? (layer-weights-wo lw))))

(def (batch-exec-layer-attn-and-ffn-norm!
       model bc pool eff-w l lw rows p-idxs hrows wsc m ser-sc ser-mc (same-seq? #f)) => :void
  (let ((xb-v  (batch-wave-scratch-xb-v wsc))
        (xb2-v (batch-wave-scratch-xb2-v wsc)))
    (cond
      ((batch-layer-ssm-batch-eligible? model lw m rows p-idxs)
       (batch-exec-causal-ssm-layer!
         model bc pool eff-w l lw rows p-idxs hrows wsc m ser-mc))
      ((and same-seq? (batch-layer-gqa-eligible? model lw m))
       (batch-exec-causal-gqa-layer!
         model bc pool eff-w l lw rows p-idxs hrows wsc m ser-sc ser-mc))
      ((not (batch-layer-gqa-eligible? model lw m))
       (if same-seq?
         (let* ((groups (batch-group-indices-by-seq rows p-idxs m))
                (ng     (vector-length groups)))
           (batch-pool-dispatch! bc pool ng
             (lambda (gi sc)
               (let ((rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
                 (for-each
                   (lambda (p)
                     (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx)))
                       (forward-row-layer-attn-and-ffn-norm!
                         model l l (batch-row-seq r) (batch-row-pos r)
                         (vector-ref hrows idx) (vector-ref xb-v p) (vector-ref xb2-v p) #f rsc)))
                   (cdr (vector-ref groups gi)))))))
         (batch-pool-dispatch! bc pool m
           (lambda (p sc)
             (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
                    (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
               (forward-row-layer-attn-and-ffn-norm!
                 model l l (batch-row-seq r) (batch-row-pos r)
                 (vector-ref hrows idx) (vector-ref xb-v p) (vector-ref xb2-v p) #f rsc))))))
      (else
       (let* ((hdim   (model-hidden-dim model))
             (nh     (model-prop model 'n-heads))
             (nkv    (model-prop model 'n-kv-heads))
             (wq     (layer-weights-wq lw))
             (wk     (layer-weights-wk lw))
             (wv     (layer-weights-wv lw))
             (wo     (layer-weights-wo lw))
             (qdim   (if (fx> hdim 0) (fxquotient (f32vector-length wq) hdim) (fx* nh (model-head-dim model))))
             (hd     (fxmax 1 (fxquotient qdim nh)))
             (kvdim  (if (fx> hdim 0) (fxquotient (f32vector-length wk) hdim) (fx* nkv hd)))
             (grp    (fxmax 1 (fxquotient nh nkv)))
             (tpb    (fxmax 1 (model-tokens-per-block model)))
             (kvdt   (model-kv-dtype model))
             (k-eq-v (or (not (fx= (model-attention-k-eq-v model) 0)) (not (f32vector? wv))))
             (sw     (model-sliding-window model))
             (acap   (model-attn-logit-softcap model))
             (rtheta (model-prop model 'rope-theta 10000.0))
             (rms-a  (layer-weights-rms-att lw))
             (panorm (layer-weights-post-attn-norm lw))
             (rms-f  (layer-weights-rms-ffn lw))
             (q-v    (batch-wave-scratch-q-v wsc))
             (k-v    (batch-wave-scratch-k-v wsc))
             (v-v    (batch-wave-scratch-v-v wsc))
             (ao-v   (batch-wave-scratch-attn-o-v wsc)))
        ;; Pre-Attn RMSNorm in parallel across all `m` disjoint rows.
        (batch-pool-dispatch! bc pool m
          (lambda (p _sc)
            (let ((idx (vector-ref p-idxs p)))
              (rmsnorm-f32! (vector-ref hrows idx) 0 rms-a 0 (vector-ref xb-v p) 0 hdim 1e-5))))
        ;; Weight-shared 64B cache-line-aligned SMP output-row-block Q/K/V projections.
        (batch-dispatch-row-block-matvec! bc pool eff-w wq 0 xb-v q-v m qdim hdim ser-mc)
        (batch-dispatch-row-block-matvec! bc pool eff-w wk 0 xb-v k-v m kvdim hdim ser-mc)
        (if k-eq-v
          (batch-pool-dispatch! bc pool m
            (lambda (p _sc)
              (let ((kp (vector-ref k-v p)) (vp (vector-ref v-v p)))
                (let clp ((i 0))
                  (when (##fx< i kvdim)
                    (##f32vector-set! vp i (##f32vector-ref kp i))
                    (clp (##fx+ i 1)))))))
          (batch-dispatch-row-block-matvec! bc pool eff-w wv 0 xb-v v-v m kvdim hdim ser-mc))
        ;; Disjoint per-sequence QK-Norm, V-Norm, RoPE, KV slab/EDVM SDPA -> `ao-v[p]`.
        (batch-pool-dispatch! bc pool m
          (lambda (p sc)
            (let* ((idx (vector-ref p-idxs p)) (r (vector-ref rows idx))
                   (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc))
                   (ao  (vector-ref ao-v p)))
              (let zlp ((i 0))
                (when (##fx< i qdim)
                  (##f32vector-set! ao i 0.0)
                  (zlp (##fx+ i 1))))
              (forward-row-gqa-core-from-qkv!
                model lw l (batch-row-seq r) (batch-row-pos r)
                (vector-ref q-v p) (vector-ref k-v p) (vector-ref v-v p) ao
                nh nkv hd kvdim grp tpb kvdt sw acap rtheta rsc))))
        ;; Weight-shared 64B cache-line-aligned SMP output-row-block `wo` projection.
        (batch-dispatch-row-block-matvec! bc pool eff-w wo 0 ao-v xb2-v m hdim qdim ser-mc)
        ;; Post-Attn norm + residual add + FFN RMSNorm in parallel across all `m` disjoint rows.
        (batch-pool-dispatch! bc pool m
          (lambda (p _sc)
            (let ((x   (vector-ref hrows (vector-ref p-idxs p)))
                  (xb  (vector-ref xb-v p))
                  (xb2 (vector-ref xb2-v p)))
              (when panorm (rmsnorm-f32! xb2 0 panorm 0 xb2 0 hdim 1e-5))
              (axpy-f32! 1.0 xb2 0 x 0 hdim)
              (rmsnorm-f32! x 0 rms-f 0 xb 0 hdim 1e-5))))))))
  (void))
