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

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-prefill
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-ssm
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-superblocks
                 metal-resident-pre-attn-qkv! metal-resident-post-attn-norm!)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state seq-edvm-manifold)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! rmsnorm-f32! rope-neox-f32!))

(export batch-layer-gqa-eligible?
        batch-exec-layer-attn-and-ffn-norm!)

(declare (block) (standard-bindings) (extended-bindings))

(def (batch-layer-gqa-eligible? model lw (m : :fixnum)) => :boolean
  (and (fx>= m 1)
       (not (fx= (model-state-kind model) +state-mla-latent+))
       (not (fx= (layer-weights-kind lw) +layer-linear-ssm+))
       (f32vector? (layer-weights-wq lw))
       (f32vector? (layer-weights-wk lw))
       (f32vector? (layer-weights-wo lw))))

(def (batch-exec-layer-attn-and-ffn-norm!
       model bc pool eff-w l lw rows p-idxs hrows wsc m ser-sc ser-mc
       (same-seq? #f) (h-v #f) (pre-qkv-done? #f) (defer-post-attn? #f) (h-res-box #f)) => :void
  (let ((xb-v  (batch-wave-scratch-xb-v wsc))
        (xb2-v (batch-wave-scratch-xb2-v wsc)))
    (cond
      ((batch-layer-ssm-batch-eligible? model lw m rows p-idxs)
       (batch-exec-causal-ssm-layer!
         model bc pool eff-w l lw rows p-idxs hrows wsc m ser-mc h-v h-res-box))
      ((and same-seq? (batch-layer-gqa-eligible? model lw m))
       (batch-exec-causal-gqa-layer!
         model bc pool eff-w l lw rows p-idxs hrows wsc m ser-sc ser-mc h-v pre-qkv-done? defer-post-attn? h-res-box))
      ((not (batch-layer-gqa-eligible? model lw m))
       (when (box? h-res-box) (set-box! h-res-box #f))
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
        ;; Pre-Attn RMSNorm + QKV: 1-CB Metal Super-Block (`SBF-1`) or SMP CPU fallback.
        (unless pre-qkv-done?
          (if (and h-v (metal-resident-pre-attn-qkv!
                         rms-a wq wk wv k-eq-v h-v q-v k-v v-v m qdim kvdim hdim
                         (and (box? h-res-box) (unbox h-res-box))))
            (when (box? h-res-box) (set-box! h-res-box #t))
            (begin
              (when (box? h-res-box) (set-box! h-res-box #f))
              (batch-pool-dispatch! bc pool m
                (lambda (p _sc)
                  (let ((idx (vector-ref p-idxs p)))
                    (rmsnorm-f32! (vector-ref hrows idx) 0 rms-a 0 (vector-ref xb-v p) 0 hdim 1e-5))))
              (batch-dispatch-fused-qkv! bc pool eff-w wq wk wv k-eq-v xb-v q-v k-v v-v m qdim kvdim hdim ser-mc))))
        ;; Disjoint per-sequence QK-Norm, V-Norm, RoPE, KV slab/EDVM SDPA -> `ao-v[p]`.
        ;; For `m == 1` non-EDVM interactive decode, run KV-head-parallel (`det=1`)
        ;; or Split-KV parallel online decode (`det=0`) across `eff-w` P-cores!
        (if (and (fx= m 1) (not (seq-edvm-manifold (batch-row-seq (vector-ref rows (vector-ref p-idxs 0))))))
          (let* ((r      (vector-ref rows (vector-ref p-idxs 0)))
                 (seq    (batch-row-seq r))
                 (pos    (batch-row-pos r))
                 (q      (vector-ref q-v 0))
                 (k      (vector-ref k-v 0))
                 (v      (vector-ref v-v 0))
                 (ao     (vector-ref ao-v 0))
                 (qn     (layer-weights-q-norm lw))
                 (kn     (layer-weights-k-norm lw))
                 (vn     (layer-weights-v-norm lw))
                 (arena  (and (emmu-seq? seq) (emmu-seq-arena seq)))
                 (sb     (kv-slot-bytes kvdim kvdt))
                 (half-b (quotient sb 2))
                 (lbase  (forward-layer-kv-offset model l))
                 (t-lo   (if (and (fx> sw 0) (fx>= pos sw)) (fx+ (fx- pos sw) 1) 0))
                 (t-len  (fx+ (fx- pos t-lo) 1)))
            (let zlp ((i 0)) (when (##fx< i qdim) (##f32vector-set! ao i 0.0) (zlp (##fx+ i 1))))
            (let hlp ((h 0))
              (when (fx< h nh)
                (let ((off (fx* h hd)))
                  (when (and qn (fx>= (f32vector-length qn) hd)) (rmsnorm-f32! q off qn 0 q off hd 1e-5))
                  (rope-neox-f32! q off q off hd pos rtheta))
                (hlp (fx+ h 1))))
            (let klp ((h 0))
              (when (fx< h nkv)
                (let ((off (fx* h hd)))
                  (when (and kn (fx>= (f32vector-length kn) hd)) (rmsnorm-f32! k off kn 0 k off hd 1e-5))
                  (when (and vn (fx>= (f32vector-length vn) hd)) (rmsnorm-f32! v off vn 0 v off hd 1e-5))
                  (rope-neox-f32! k off k off hd pos rtheta))
                (klp (fx+ h 1))))
            (when (and arena (fx> sb 0))
              (let* ((bi  (fxquotient pos tpb))
                     (si  (fxmodulo pos tpb))
                     (bid (forward-ensure-seq-blocks! seq bi))
                     (bpb (emmu-slab-arena-bytes-per-block arena))
                     (buf (forward-row-scratch-ensure-blk! ser-sc bpb))
                     (off (fx+ lbase (fx* si sb))))
                (emmu-slab-read-bytes! arena bid buf 0 bpb)
                (when (fx<= (fx+ off sb) bpb)
                  (forward-encode-vec-into! k 0 buf off kvdim kvdt)
                  (forward-encode-vec-into! v 0 buf (fx+ off half-b) kvdim kvdt)
                  (emmu-slab-write-bytes! arena bid buf 0 bpb))))
            (if (current-splitk-online-sdpa-enabled?)
              (tiled-splitk-online-sdpa!
                bc pool eff-w arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt
                nh nkv hd grp acap q k v ao ser-sc)
              (tiled-headpar-online-sdpa!
                bc pool eff-w arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt
                nh nkv hd grp acap q k v ao ser-sc)))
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
                  nh nkv hd kvdim grp tpb kvdt sw acap rtheta rsc)))))
        ;; Post-Attn `WO` + Norm + Residual + FFN RMSNorm (deferred when dense super-block chains FFN).
        (unless defer-post-attn?
          (if (and h-v (metal-resident-post-attn-norm!
                         wo panorm rms-f ao-v h-v xb-v m hdim qdim
                         (and (box? h-res-box) (unbox h-res-box)) #t))
            (when (box? h-res-box) (set-box! h-res-box #t))
            (begin
              (when (box? h-res-box) (set-box! h-res-box #f))
              (batch-dispatch-row-block-matvec! bc pool eff-w wo 0 ao-v xb2-v m hdim qdim ser-mc)
              (batch-pool-dispatch! bc pool m
                (lambda (p _sc)
                  (let ((x   (vector-ref hrows (vector-ref p-idxs p)))
                        (xb  (vector-ref xb-v p))
                        (xb2 (vector-ref xb2-v p)))
                    (when panorm (rmsnorm-f32! xb2 0 panorm 0 xb2 0 hdim 1e-5))
                    (axpy-f32! 1.0 xb2 0 x 0 hdim)
                    (rmsnorm-f32! x 0 rms-f 0 xb 0 hdim 1e-5)))))))))))
  (void))
