;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Deterministic 0-ULP Batch-Invariant Forward Execution Kernels
;;; (`runtime/inference-engine/forward-kernels.ss`, ADR-0198).
;;;
;;; Delegates ALL core FP32 linear algebra, RMSNorm, RoPE, Softmax, SwiGLU,
;;; Argmax, quantization codecs, COW KV/SSM slab storage, and vocab bitset
;;; masking directly to `std/ops/tensor-ops`, `std/algorithms/quant-codecs`,
;;; `std/lease/emmu-slab-arena`, and `std/algorithms/vocab-bitset`.

(import (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 dot-f32 axpy-f32! argmax-f32 rmsnorm-f32!
                 silu-f64 swiglu-f32! softmax-f32! rope-neox-f32! matvec-f32!)
        (only-in :tao3k/kontinuum/std/algorithms/quant-codecs
                 looped-cd-hidden-eval-f32!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-index? vocab-quotient-build-index
                 vocab-quotient-eval-exact-argmax!
                 vocab-quotient-step-result-winner-id
                 vocab-quotient-step-result-dram-bytes-read
                 vocab-quotient-step-result-full-lmhead-bytes)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.)
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/edvm/forward-manifold
        :tao3k/kontinuum/runtime/edvm/ssm-manifold
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 edvm-seq-manifold-moe-residency-bank edvm-seq-manifold-force-exact-precision?)
        (only-in :tao3k/kontinuum/runtime/edvm/intent-moe-residency
                 intent-moe-bank?
                 intent-moe-bank-physical-slab-store
                 intent-moe-coexist-prewave-sync!
                 intent-moe-route-adaptive!
                 intent-moe-unpin-experts!)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 physical-elastic-moe-store?
                 physical-elastic-moe-exec-expert!)
        (only-in :tao3k/kontinuum/runtime/jepa/types
                 jepa-world-runtime
                 make-jepa-staged-branch-spec
                 jepa-staged-quotient-receipt)
        (only-in :tao3k/kontinuum/runtime/jepa/quotient-manifold
                 jepa-world-coalesce-staged-continuations!))

(export forward-row-step!
        forward-row-step/eval!
        forward-row-embed!
        forward-row-gqa-core-from-qkv!
        forward-row-layer-attn-and-ffn-norm!
        forward-row-layer-ffn-epilogue!
        forward-row-finalize-logits!
        forward-row-ffn-act-fn
        forward-row-sigmoid-f64
        forward-row-exec-dense-ffn!
        forward-jepa-coalesced-continuations!
        forward-read-ssm-state
        forward-write-ssm-state!
        commit-ssm-state-to-seq!
        model-attach-vocab-quotient!
        model-vocab-quotient-index)

(declare (block) (standard-bindings) (extended-bindings))

;; ── GQA Attention Layer (with QK-Norm, V-Norm, Sliding Window, K=V, Softcap) ─

;; Per-sequence GQA core (QK-Norm, V-Norm, RoPE, KV slab/EDVM SDPA -> `attn-o`).
(def (forward-row-gqa-core-from-qkv! m lw lslot seq pos q k v attn-o
                                     nh nkv hd kvdim grp tpb kvdt sw acap rtheta (row-sc #f))
  (let ((sc?     (forward-row-scratch? row-sc))
        (edvm-mf (seq-edvm-manifold seq))
        (qn      (layer-weights-q-norm lw))
        (kn      (layer-weights-k-norm lw))
        (vn      (layer-weights-v-norm lw)))
    (let hlp ((h 0))
      (when (fx< h nh)
        (let ((off (fx* h hd)))
          (when (and qn (>= (f32vector-length qn) hd)) (rmsnorm-f32! q off qn 0 q off hd 1e-5))
          (unless edvm-mf (rope-neox-f32! q off q off hd pos rtheta)))
        (hlp (fx+ h 1))))
    (let klp ((h 0))
      (when (fx< h nkv)
        (let ((off (fx* h hd)))
          (when (and kn (>= (f32vector-length kn) hd)) (rmsnorm-f32! k off kn 0 k off hd 1e-5))
          (when (and vn (>= (f32vector-length vn) hd)) (rmsnorm-f32! v off vn 0 v off hd 1e-5))
          (unless edvm-mf (rope-neox-f32! k off k off hd pos rtheta)))
        (klp (fx+ h 1))))
    (if edvm-mf
      (begin
        (when sc?
          (forward-row-scratch-ensure-edvm-gqa! row-sc (fx* nh hd) kvdim (fx+ pos 1))
          (let ((ar (and (emmu-seq? seq) (emmu-seq-arena seq))))
            (when ar (forward-row-scratch-ensure-blk! row-sc (emmu-slab-arena-bytes-per-block ar)))))
        (exec-edvm-gqa-attention!
          edvm-mf m lw lslot seq pos q k v attn-o
          nh nkv hd kvdim grp tpb kvdt sw acap rtheta (forward-layer-kv-offset m lslot)
          forward-read-block-u8 forward-write-block-u8! forward-encode-vec-into! forward-decode-vec-from forward-ensure-seq-blocks!
          (and sc? (forward-row-scratch-q-rot row-sc))
          (and sc? (forward-row-scratch-k-st row-sc))
          (and sc? (forward-row-scratch-scores row-sc))
          (and sc? (forward-row-scratch-v-src row-sc))
          (and sc? (forward-row-scratch-active row-sc))
          (and sc? (forward-row-scratch-sc-c row-sc))
          (and sc? (forward-row-scratch-pr-c row-sc))
          (and sc? (forward-row-scratch-k-hist row-sc))
          (and sc? (forward-row-scratch-v-hist row-sc))
          (and sc? (forward-row-scratch-vis-ts row-sc))
          (and sc? (forward-row-scratch-vis-lp row-sc))
          (and sc? (forward-row-scratch-ac-idx row-sc))
          (and sc? (forward-row-scratch-blk-u8 row-sc))
          (and sc? (forward-row-scratch-k-slab row-sc))
          (and sc? (forward-row-scratch-v-slab row-sc))
          (and sc? (forward-row-scratch-k-loaded row-sc))
          (and sc? (forward-row-scratch-acc-cell row-sc))
          (and sc? (forward-row-scratch-q-b row-sc))
          (and sc? forward-read-block-into-u8!)
          (and sc? forward-decode-vec-into!)
          (and sc? (forward-row-scratch-edvm-part-vec row-sc))))
      (let* ((arena  (and (emmu-seq? seq) (emmu-seq-arena seq)))
             (sb     (kv-slot-bytes kvdim kvdt))
             (half-b (quotient sb 2))
             (lbase  (forward-layer-kv-offset m lslot))
             (cur-b  (fxquotient pos tpb))
             (cur-s  (fxmodulo pos tpb)))
        (when (and arena (> sb 0))
          (let* ((bid (forward-ensure-seq-blocks! seq cur-b))
                 (buf (if sc?
                        (let* ((bpb (emmu-slab-arena-bytes-per-block arena))
                               (rb  (forward-row-scratch-ensure-blk! row-sc bpb)))
                          (emmu-slab-read-bytes! arena bid rb 0 bpb)
                          rb)
                        (forward-read-block-u8 arena bid)))
                 (off (+ lbase (* cur-s sb))))
            (when (<= (+ off sb) (u8vector-length buf))
              (forward-encode-vec-into! k 0 buf off kvdim kvdt)
              (forward-encode-vec-into! v 0 buf (+ off half-b) kvdim kvdt)
              (emmu-slab-write-bytes! arena bid buf 0 (emmu-slab-arena-bytes-per-block arena)))))
        (let* ((t-lo  (if (and (> sw 0) (>= pos sw)) (+ (- pos sw) 1) 0))
               (t-len (+ (- pos t-lo) 1)))
          (forward-gqa-slab-sdpa!
            arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt
            nh hd grp acap q k v attn-o
            (if sc? row-sc (make-empty-forward-row-scratch))))))))

(def (%exec-gqa-layer! m lw lslot seq pos x xb out-buf (row-sc #f))
  (let* ((hdim   (model-hidden-dim m))
         (nh     (model-prop m 'n-heads))
         (nkv    (model-prop m 'n-kv-heads))
         (wq     (layer-weights-wq lw))
         (wk     (layer-weights-wk lw))
         (wv     (layer-weights-wv lw))
         (qdim   (if (and wq (> hdim 0)) (quotient (f32vector-length wq) hdim) (* nh (model-head-dim m))))
         (hd     (max 1 (quotient qdim nh)))
         (kvdim  (if (and wk (> hdim 0)) (quotient (f32vector-length wk) hdim) (* nkv hd)))
         (grp    (max 1 (quotient nh nkv)))
         (tpb    (max 1 (model-tokens-per-block m)))
         (kvdt   (model-kv-dtype m))
         (k-eq-v (or (not (fx= (model-attention-k-eq-v m) 0)) (not wv)))
         (sw     (model-sliding-window m))
         (acap   (model-attn-logit-softcap m))
         (rtheta (model-prop m 'rope-theta 10000.0))
         (sc?    (forward-row-scratch? row-sc))
         (_ens   (when sc? (forward-row-scratch-ensure-gqa! row-sc qdim kvdim)))
         (q      (if sc? (forward-row-scratch-q row-sc) (make-f32vector qdim 0.0)))
         (k      (if sc? (forward-row-scratch-k row-sc) (make-f32vector kvdim 0.0)))
         (v      (if sc? (forward-row-scratch-v row-sc) (make-f32vector kvdim 0.0)))
         (attn-o (if sc? (forward-row-scratch-attn-o row-sc) (make-f32vector qdim 0.0))))
    (matvec-f32! wq xb q qdim hdim)
    (matvec-f32! wk xb k kvdim hdim)
    (if k-eq-v
      (let lp ((i 0)) (when (fx< i kvdim) (f32vector-set! v i (f32vector-ref k i)) (lp (fx+ i 1))))
      (matvec-f32! wv xb v kvdim hdim))
    (forward-row-gqa-core-from-qkv!
      m lw lslot seq pos q k v attn-o nh nkv hd kvdim grp tpb kvdt sw acap rtheta row-sc)
    (matvec-f32! (layer-weights-wo lw) attn-o out-buf hdim qdim)))

;; ── MLA Latent Attention Layer (with DSA Top-K Sparse Blocks) ────────────────

(def (%exec-mla-layer! m lw lslot seq pos xb out-buf)
  (let* ((hdim   (model-hidden-dim m))
         (nh     (model-prop m 'n-heads))
         (kvl    (model-prop m 'mla-kv-lora-rank))
         (npd    (model-prop m 'mla-qk-nope-dim))
         (rpd    (model-prop m 'mla-qk-rope-dim))
         (lat    (model-mla-latent-dim m))
         (hd     (+ npd rpd))
         (qdim   (* nh hd))
         (vdim   (* nh npd))
         (tpb    (max 1 (model-tokens-per-block m)))
         (kvdt   (model-kv-dtype m))
         (q      (make-f32vector qdim 0.0))
         (c-kv   (make-f32vector kvl 0.0))
         (k-rope (make-f32vector rpd 0.0))
         (lat-v  (make-f32vector lat 0.0))
         (k-full (make-f32vector vdim 0.0))
         (v-full (make-f32vector vdim 0.0))
         (attn-o (make-f32vector vdim 0.0)))
    (matvec-f32! (layer-weights-mla-wq lw)   xb q qdim hdim)
    (matvec-f32! (layer-weights-mla-wdkv lw) xb c-kv kvl hdim)
    (rmsnorm-f32! c-kv 0 (layer-weights-mla-kv-norm lw) 0 c-kv 0 kvl 1e-5)
    (matvec-f32! (layer-weights-mla-wkr lw)  xb k-rope rpd hdim)
    (rope-neox-f32! k-rope 0 k-rope 0 rpd pos 10000.0)
    (let lp ((i 0)) (when (fx< i kvl) (f32vector-set! lat-v i (f32vector-ref c-kv i)) (lp (fx+ i 1))))
    (let lp ((i 0)) (when (fx< i rpd) (f32vector-set! lat-v (fx+ kvl i) (f32vector-ref k-rope i)) (lp (fx+ i 1))))
    ;; Store compressed latent into COW MLA slab
    (let* ((arena (and (emmu-seq? seq) (emmu-seq-arena seq)))
           (sb    (mla-slot-bytes lat kvdt))
           (lbase (forward-layer-kv-offset m lslot))
           (cur-b (fxquotient pos tpb))
           (cur-s (fxmodulo pos tpb)))
      (when (and arena (> sb 0))
        (let* ((bid (forward-ensure-seq-blocks! seq cur-b))
               (buf (forward-read-block-u8 arena bid))
               (off (+ lbase (* cur-s sb))))
          (when (<= (+ off sb) (u8vector-length buf))
            (forward-encode-vec-into! lat-v 0 buf off lat kvdt)
            (forward-write-block-u8! arena bid buf))))
      ;; Compute attention over active latent tokens (DSA sparse topk pins sink block 0 + tail)
      (let* ((topk-b  (model-mla-sparse-topk-blocks m))
             (n-blks  (+ cur-b 1))
             (active-ts
               (let lp ((t 0) (acc '()))
                 (if (fx> t pos)
                   (reverse acc)
                   (let ((bi (fxquotient t tpb)))
                     (if (or (fx= topk-b 0) (<= n-blks topk-b)
                             (fx= bi 0) (>= bi (- n-blks (- topk-b 1))))
                       (lp (fx+ t 1) (cons t acc))
                       (lp (fx+ t 1) acc))))))
             (nt     (max 1 (length active-ts)))
             (scores (make-f32vector nt 0.0))
             (probs  (make-f32vector nt 0.0))
             (scale  (fl/ 1.0 (flsqrt (exact->inexact hd))))
             (v-hist (make-vector nt #f))
             (k-hist (make-vector nt #f))
             (r-hist (make-vector nt #f)))
        (let ((blk-cache (make-hash-table-eq)))
          (let lp ((ts active-ts) (idx 0))
            (when (pair? ts)
              (let* ((t   (car ts))
                     (bi  (fxquotient t tpb))
                     (si  (fxmodulo t tpb))
                     (lv  (if (and arena (> sb 0))
                            (let* ((bid (emmu-seq-block-at seq bi))
                                   (buf (or (hash-ref blk-cache bid #f)
                                            (let ((b (if (fx>= bid 0) (forward-read-block-u8 arena bid) #f)))
                                              (when b (hash-put! blk-cache bid b)) b)))
                                   (off (+ lbase (* si sb))))
                              (if (and buf (<= (+ off sb) (u8vector-length buf)))
                                (forward-decode-vec-from buf off lat kvdt)
                                lat-v))
                            lat-v))
                     (ck  (make-f32vector kvl 0.0))
                     (kr  (make-f32vector rpd 0.0))
                     (kf  (make-f32vector vdim 0.0))
                     (vf  (make-f32vector vdim 0.0)))
                (let c1 ((i 0)) (when (fx< i kvl) (f32vector-set! ck i (f32vector-ref lv i)) (c1 (fx+ i 1))))
                (let c2 ((i 0)) (when (fx< i rpd) (f32vector-set! kr i (f32vector-ref lv (fx+ kvl i))) (c2 (fx+ i 1))))
                (matvec-f32! (layer-weights-mla-wuk lw) ck kf vdim kvl)
                (matvec-f32! (layer-weights-mla-wuv lw) ck vf vdim kvl)
                (vector-set! k-hist idx kf)
                (vector-set! v-hist idx vf)
                (vector-set! r-hist idx kr)
                (lp (cdr ts) (fx+ idx 1))))))
        (let hlp ((h 0))
          (when (fx< h nh)
            (let* ((qoff (fx* h hd))
                   (voff (fx* h npd)))
              (rope-neox-f32! q (fx+ qoff npd) q (fx+ qoff npd) rpd pos 10000.0)
              (let ilp ((i 0))
                (when (fx< i nt)
                  (let ((s (fl* (fl+ (dot-f32 q qoff (vector-ref k-hist i) voff npd)
                                     (dot-f32 q (fx+ qoff npd) (vector-ref r-hist i) 0 rpd))
                                scale)))
                    (f32vector-set! scores i s)
                    (ilp (fx+ i 1)))))
              (softmax-f32! scores 0 probs 0 nt)
              (let ilp ((i 0))
                (when (fx< i nt)
                  (axpy-f32! (f32vector-ref probs i) (vector-ref v-hist i) voff attn-o voff npd)
                  (ilp (fx+ i 1)))))
            (hlp (fx+ h 1))))))
    (matvec-f32! (layer-weights-wo lw) attn-o out-buf hdim vdim)))

;; ── Hybrid Gated DeltaNet SSM Layer (with COW SSM Pool & Spec Ring Capture) ──

(def (%read-ssm-state m lslot seq pos)
  (let* ((ssm-sb (model-ssm-snapshot-bytes m))
         (nelem  (quotient ssm-sb 4))
         (state  (make-f32vector (max 1 nelem) 0.0)))
    (when (and (emmu-seq? seq) (> pos 0))
      (let* ((arena (emmu-seq-arena seq))
             (dec?  (not (fx= (model-ssm-decoupled m) 0)))
             (tpb   (max 1 (model-tokens-per-block m)))
             (prev-b (fxquotient (- pos 1) tpb)))
        (if dec?
          (let ((pool (emmu-slab-arena-ssm-pool arena))
                (sid  (emmu-seq-ssm-slot-id seq))
                (offs (model-prop m 'layer-ssm-offsets #f)))
            (when (and pool (fx>= sid 0) offs (< lslot (vector-length offs)))
              (let* ((buf (forward-read-block-u8 pool sid))
                     (off (vector-ref offs lslot)))
                (when (<= (+ off ssm-sb) (u8vector-length buf))
                  (let ((dec (forward-decode-vec-from buf off nelem +dtype-f32+)))
                    (let lp ((i 0)) (when (fx< i nelem) (f32vector-set! state i (f32vector-ref dec i)) (lp (fx+ i 1)))))))))
          (let ((bid  (emmu-seq-block-at seq prev-b))
                (offs (model-prop m 'layer-slab-offsets #f)))
            (when (and (fx>= bid 0) offs (< lslot (vector-length offs)))
              (let* ((buf (forward-read-block-u8 arena bid))
                     (off (vector-ref offs lslot)))
                (when (<= (+ off ssm-sb) (u8vector-length buf))
                  (let ((dec (forward-decode-vec-from buf off nelem +dtype-f32+)))
                    (let lp ((i 0)) (when (fx< i nelem) (f32vector-set! state i (f32vector-ref dec i)) (lp (fx+ i 1))))))))))))
    state))

(def (%write-ssm-state! m lslot seq pos state)
  (when (emmu-seq? seq)
    (let* ((arena  (emmu-seq-arena seq))
           (ssm-sb (model-ssm-snapshot-bytes m))
           (nelem  (min (f32vector-length state) (quotient ssm-sb 4)))
           (dec?   (not (fx= (model-ssm-decoupled m) 0)))
           (tpb    (max 1 (model-tokens-per-block m)))
           (cur-b  (fxquotient pos tpb)))
      (if dec?
        (let ((pool (emmu-slab-arena-ssm-pool arena))
              (offs (model-prop m 'layer-ssm-offsets #f)))
          (when (and pool offs (< lslot (vector-length offs)))
            (let* ((sid (emmu-seq-ensure-writable-ssm-slot! seq)))
              (when (fx>= sid 0)
                (let* ((buf (forward-read-block-u8 pool sid))
                       (off (vector-ref offs lslot)))
                  (when (<= (+ off (* nelem 4)) (u8vector-length buf))
                    (forward-encode-vec-into! state 0 buf off nelem +dtype-f32+)
                    (forward-write-block-u8! pool sid buf)))))))
        (let ((offs (model-prop m 'layer-slab-offsets #f)))
          (when (and offs (< lslot (vector-length offs)))
            (let* ((bid (forward-ensure-seq-blocks! seq cur-b))
                   (buf (forward-read-block-u8 arena bid))
                   (off (vector-ref offs lslot)))
              (when (<= (+ off (* nelem 4)) (u8vector-length buf))
                (forward-encode-vec-into! state 0 buf off nelem +dtype-f32+)
                (forward-write-block-u8! arena bid buf)))))))))

(def (%exec-ssm-layer! m lw lslot seq pos xb out-buf capture-vec)
  (let ((edvm-mf (seq-edvm-manifold seq)))
    (if edvm-mf
      (exec-edvm-ssm-layer! edvm-mf m lw lslot seq pos xb out-buf capture-vec %write-ssm-state!)
      (let* ((hdim   (model-hidden-dim m))
         (snh    (max 1 (model-ssm-n-heads m)))
         (shk    (max 1 (model-ssm-head-k-dim m)))
         (shv    (max 1 (model-ssm-head-v-dim m)))
         (ck     (max 1 (model-ssm-conv-kernel m)))
         (dk     (* snh shk))
         (dv     (* snh shv))
         (dqkv   (+ (* 2 dk) dv))
         (qkv    (make-f32vector dqkv 0.0))
         (z      (make-f32vector dv 0.0))
         (a-raw  (make-f32vector snh 0.0))
         (b-raw  (make-f32vector snh 0.0))
         (y-out  (make-f32vector dv 0.0))
         (state  (%read-ssm-state m lslot seq pos))
         (conv-n (* (max 0 (- ck 1)) dqkv)))
    (matvec-f32! (layer-weights-ssm-wqkv lw) xb qkv dqkv hdim)
    (matvec-f32! (layer-weights-ssm-wz lw)   xb z   dv   hdim)
    (matvec-f32! (layer-weights-ssm-wa lw)   xb a-raw snh hdim)
    (matvec-f32! (layer-weights-ssm-wb lw)   xb b-raw snh hdim)
    ;; Causal depthwise Conv1D + SiLU on qkv
    (let ((cw (layer-weights-ssm-conv-w lw))
          (qkv-act (make-f32vector dqkv 0.0)))
      (let lp ((c 0))
        (when (fx< c dqkv)
          (let ((acc (fl* (f32vector-ref qkv c) (f32vector-ref cw (fx+ (fx* c ck) (fx- ck 1))))))
            (let tap ((k 0) (s acc))
              (if (fx>= k (fx- ck 1))
                (begin
                  (f32vector-set! qkv-act c (silu-f64 s))
                  ;; Shift conv history ring in state[0 .. conv-n)
                  (when (> ck 1)
                    (let sh ((j 0))
                      (when (fx< j (fx- ck 2))
                        (f32vector-set! state (fx+ (fx* j dqkv) c)
                                        (f32vector-ref state (fx+ (fx* (fx+ j 1) dqkv) c)))
                        (sh (fx+ j 1))))
                    (f32vector-set! state (fx+ (fx* (fx- ck 2) dqkv) c) (f32vector-ref qkv c))))
                (tap (fx+ k 1)
                     (fl+ s (fl* (f32vector-ref state (fx+ (fx* k dqkv) c))
                                 (f32vector-ref cw (fx+ (fx* c ck) k))))))))
          (lp (fx+ c 1))))
      ;; Per-head Gated DeltaNet recurrent state update
      (let ((abias  (layer-weights-ssm-a-bias lw))
            (ascale (layer-weights-ssm-a-scale lw))
            (snorm  (layer-weights-ssm-norm-w lw)))
        (let hlp ((h 0))
          (when (fx< h snh)
            (let* ((decay (flexp (fl- 0.0 (fl* (flabs (f32vector-ref ascale h))
                                               (fl+ 0.01 (flabs (fl+ (f32vector-ref a-raw h) (f32vector-ref abias h))))))))
                   (beta  (forward-sigmoid-f64 (f32vector-ref b-raw h)))
                   (qoff  (fx* h shk))
                   (koff  (fx+ dk (fx* h shk)))
                   (voff  (fx+ (* 2 dk) (fx* h shv)))
                   (soff  (fx+ conv-n (fx* h shk shv)))
                   (yh    (make-f32vector shv 0.0)))
              ;; Decay + Delta update + Readout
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
            (hlp (fx+ h 1))))))
    (%write-ssm-state! m lslot seq pos state)
    (when (and (vector? capture-vec) (< lslot (vector-length capture-vec)))
      (vector-set! capture-vec lslot state))
    (matvec-f32! (layer-weights-wo lw) y-out out-buf hdim dv)))))

(def (forward-read-ssm-state m lslot seq pos)
  (%read-ssm-state m lslot seq pos))

(def (forward-write-ssm-state! m lslot seq pos state)
  (%write-ssm-state! m lslot seq pos state))

;; Commit captured speculative SSM snapshot back into `seq` at `blk-idx`
(def (commit-ssm-state-to-seq! m seq blk-idx cap-vec)
  (if (or (not (model-instance? m)) (not (emmu-seq? seq)) (not (vector? cap-vec)))
    0
    (let ((tpb (max 1 (model-tokens-per-block m)))
          (n   (vector-length cap-vec)))
      (let lp ((s 0))
        (when (fx< s n)
          (let ((st (vector-ref cap-vec s)))
            (when (f32vector? st)
              (%write-ssm-state! m s seq (* blk-idx tpb) st)))
          (lp (fx+ s 1))))
      1)))

;; ── Dense / Sparse MoE FFN (SwiGLU or GeGLU-tanh, Softmax or Sigmoid+Bias) ───

(def (%exec-ffn-or-moe! m lw xb out-buf (seq #f) (lslot 0) (grammar-constrained? #f))
  (let* ((hdim  (model-hidden-dim m))
         (nexp  (model-n-routed-experts m))
         (topk  (model-n-experts-per-tok m))
         (moed  (model-prop m 'moe-ffn-dim 0))
         (shd   (model-prop m 'shared-ffn-dim 0))
         (geglu? (fx= (model-ffn-act-kind m) 1)))
    (let lp ((i 0)) (when (fx< i hdim) (f32vector-set! out-buf i 0.0) (lp (fx+ i 1))))
    (if (> nexp 0)
      (let* ((rlogits (make-f32vector nexp 0.0))
             (rscores (make-f32vector nexp 0.0))
             (sig?    (fx= (model-moe-routing-kind m) 1))
             (rbias   (layer-weights-moe-router-bias lw)))
        (matvec-f32! (layer-weights-moe-router lw) xb rlogits nexp hdim)
        (if sig?
          (let lp ((e 0))
            (when (fx< e nexp)
              (f32vector-set! rscores e (fl+ (forward-sigmoid-f64 (f32vector-ref rlogits e))
                                             (if rbias (f32vector-ref rbias e) 0.0)))
              (lp (fx+ e 1))))
          (softmax-f32! rlogits 0 rscores 0 nexp))
        ;; Intent- & Reasoning-Driven Shannon Adaptive-K hot-reload routing when
        ;; `moe-residency-bank` is attached; falls back to canonical fixed Top-K otherwise.
        (let* ((edvm-mf  (and seq (seq-edvm-manifold seq)))
               (moe-bank (and edvm-mf (edvm-seq-manifold-moe-residency-bank edvm-mf)))
               (strict-p (or grammar-constrained? (and edvm-mf (edvm-seq-manifold-force-exact-precision? edvm-mf)))))
          (let-values (((chosen pinned)
                        (if (intent-moe-bank? moe-bank)
                          (intent-moe-route-adaptive! moe-bank lslot rscores nexp topk strict-p)
                          (values
                            (let lp ((k 0) (picked '()))
                              (if (fx>= k topk)
                                (reverse picked)
                                (let find-best ((e 0) (bi -1) (bv -inf.0))
                                  (if (fx>= e nexp)
                                    (lp (fx+ k 1) (cons bi picked))
                                    (let ((sc (f32vector-ref rscores e)))
                                      (if (and (not (memv e picked)) (or (fx< bi 0) (fl> sc bv)))
                                        (find-best (fx+ e 1) e sc)
                                        (find-best (fx+ e 1) bi bv)))))))
                            '()))))
            (let* ((wsum   (let lp ((es chosen) (s 0.0))
                             (if (null? es) (if (fl> s 0.0) s 1.0)
                               (lp (cdr es) (fl+ s (f32vector-ref rscores (car es)))))))
                   (gate-b (make-f32vector moed 0.0))
                   (up-b   (make-f32vector moed 0.0))
                   (act-b  (make-f32vector moed 0.0))
                   (tmp-o  (make-f32vector hdim 0.0))
                   (wg     (layer-weights-moe-w-gate lw))
                   (wu     (layer-weights-moe-w-up lw))
                   (wd     (layer-weights-moe-w-down lw))
                   (pstore (and (intent-moe-bank? moe-bank)
                                (intent-moe-bank-physical-slab-store moe-bank)))
                   (act-fn (if geglu?
                             forward-geglu-f32!
                             (lambda (gb ub ab n) (swiglu-f32! gb 0 ub 0 ab 0 n)))))
              (when edvm-mf
                (edvm-manifold-observe-moe-experts! edvm-mf lslot chosen))
              (try
                (for-each
                  (lambda (e)
                    (let ((wt (fl/ (f32vector-ref rscores e) wsum)))
                      (if (physical-elastic-moe-store? pstore)
                        (physical-elastic-moe-exec-expert!
                          pstore moe-bank lslot e xb gate-b up-b act-b tmp-o act-fn strict-p)
                        (let ((go (fx* e moed hdim))
                              (do (fx* e hdim moed)))
                          (let rlp ((r 0))
                            (when (fx< r moed)
                              (f32vector-set! gate-b r (dot-f32 wg (fx+ go (fx* r hdim)) xb 0 hdim))
                              (f32vector-set! up-b   r (dot-f32 wu (fx+ go (fx* r hdim)) xb 0 hdim))
                              (rlp (fx+ r 1))))
                          (act-fn gate-b up-b act-b moed)
                          (let rlp ((r 0))
                            (when (fx< r hdim)
                              (f32vector-set! tmp-o r (dot-f32 wd (fx+ do (fx* r moed)) act-b 0 moed))
                              (rlp (fx+ r 1))))))
                      (axpy-f32! wt tmp-o 0 out-buf 0 hdim)))
                  chosen)
                (finally
                  (when (and (intent-moe-bank? moe-bank) (not (null? pinned)))
                    (intent-moe-unpin-experts! moe-bank lslot pinned)))))))
        ;; Optional shared expert
        (when (and (> shd 0) (layer-weights-moe-sh-gate lw))
          (let ((sg (make-f32vector shd 0.0))
                (su (make-f32vector shd 0.0))
                (sa (make-f32vector shd 0.0))
                (so (make-f32vector hdim 0.0)))
            (matvec-f32! (layer-weights-moe-sh-gate lw) xb sg shd hdim)
            (matvec-f32! (layer-weights-moe-sh-up lw)   xb su shd hdim)
            (if geglu? (forward-geglu-f32! sg su sa shd) (swiglu-f32! sg 0 su 0 sa 0 shd))
            (matvec-f32! (layer-weights-moe-sh-down lw) sa so hdim shd)
            (axpy-f32! 1.0 so 0 out-buf 0 hdim))))
      (forward-row-exec-dense-ffn! m lw xb out-buf))))

(def (forward-row-sigmoid-f64 x) (forward-sigmoid-f64 x))

(def (forward-row-ffn-act-fn m)
  (if (fx= (model-ffn-act-kind m) 1)
    forward-geglu-f32!
    (lambda (gb ub ab n) (swiglu-f32! gb 0 ub 0 ab 0 n))))

(def (forward-row-exec-dense-ffn! m lw xb out-buf (row-sc #f))
  (let* ((hdim   (model-hidden-dim m))
         (ffn-d  (model-prop m 'ffn-dim))
         (geglu? (fx= (model-ffn-act-kind m) 1))
         (sc?    (forward-row-scratch? row-sc))
         (_ens   (when sc? (forward-row-scratch-ensure-ffn! row-sc ffn-d)))
         (gate-b (if sc? (forward-row-scratch-ffn-gate row-sc) (make-f32vector ffn-d 0.0)))
         (up-b   (if sc? (forward-row-scratch-ffn-up row-sc)   (make-f32vector ffn-d 0.0)))
         (act-b  (if sc? (forward-row-scratch-ffn-act row-sc)  (make-f32vector ffn-d 0.0))))
    (matvec-f32! (layer-weights-w-gate lw) xb gate-b ffn-d hdim)
    (matvec-f32! (layer-weights-w-up lw)   xb up-b   ffn-d hdim)
    (if geglu? (forward-geglu-f32! gate-b up-b act-b ffn-d) (swiglu-f32! gate-b 0 up-b 0 act-b 0 ffn-d))
    (matvec-f32! (layer-weights-w-down lw) act-b out-buf hdim ffn-d)))

(def (forward-row-embed! m tok x)
  (let* ((hdim (model-hidden-dim m)) (vsz (model-vocab-size m))
         (emb  (model-prop m 'tok-embed)) (esc (model-embed-scale m))
         (eoff (fx* (fxmodulo (max 0 tok) (max 1 vsz)) hdim)))
    (let lp ((i 0))
      (when (fx< i hdim)
        (f32vector-set! x i (fl* (f32vector-ref emb (fx+ eoff i)) esc))
        (lp (fx+ i 1))))))

(def (forward-row-layer-attn-and-ffn-norm! m l lslot seq pos x xb xb2 capture-ssm-vec (row-sc #f))
  (let* ((hdim (model-hidden-dim m))
         (sk   (model-state-kind m))
         (lw   (vector-ref (model-prop m 'layers) l)))
    (rmsnorm-f32! x 0 (layer-weights-rms-att lw) 0 xb 0 hdim 1e-5)
    (cond
      ((fx= sk +state-mla-latent+) (%exec-mla-layer! m lw lslot seq pos xb xb2))
      ((fx= (layer-weights-kind lw) +layer-linear-ssm+)
       (%exec-ssm-layer! m lw lslot seq pos xb xb2 capture-ssm-vec))
      (else (%exec-gqa-layer! m lw lslot seq pos x xb xb2 row-sc)))
    (when (layer-weights-post-attn-norm lw)
      (rmsnorm-f32! xb2 0 (layer-weights-post-attn-norm lw) 0 xb2 0 hdim 1e-5))
    (axpy-f32! 1.0 xb2 0 x 0 hdim)
    (rmsnorm-f32! x 0 (layer-weights-rms-ffn lw) 0 xb 0 hdim 1e-5)))

(def (forward-row-layer-ffn-epilogue! m l seq xb xb2 x)
  (let* ((hdim    (model-hidden-dim m))
         (lw      (vector-ref (model-prop m 'layers) l))
         (edvm-mf (seq-edvm-manifold seq)))
    (when edvm-mf (edvm-apply-plasticity-cone-epilogue! edvm-mf xb2 xb))
    (when (layer-weights-post-ffn-norm lw)
      (rmsnorm-f32! xb2 0 (layer-weights-post-ffn-norm lw) 0 xb2 0 hdim 1e-5))
    (axpy-f32! 1.0 xb2 0 x 0 hdim)))

(def (forward-row-finalize-logits! m x xb mask-or-u64 want-logits? (row-sc #f))
  (let ((hdim (model-hidden-dim m)) (vsz (model-vocab-size m)))
    (rmsnorm-f32! x 0 (model-prop m 'rms-final) 0 xb 0 hdim 1e-5)
    (let* ((vq-idx    (model-prop m 'vocab-quotient-index #f))
           (fcap      (model-final-logit-softcap m))
           (unmasked? (and (not (vocab-bitset? mask-or-u64))
                           (not (and (integer? mask-or-u64) (> mask-or-u64 0))))))
      (if (and (vocab-quotient-index? vq-idx) (not want-logits?) unmasked?)
        (let* ((vq-res  (vocab-quotient-eval-exact-argmax! vq-idx (model-prop m 'lm-head) xb))
               (tok-out (fxmax 0 (vocab-quotient-step-result-winner-id vq-res))))
          (model-set-prop! m 'vq-dram-bytes-read
                           (+ (model-prop m 'vq-dram-bytes-read 0)
                              (vocab-quotient-step-result-dram-bytes-read vq-res)))
          (model-set-prop! m 'vq-full-lmhead-bytes
                           (+ (model-prop m 'vq-full-lmhead-bytes 0)
                              (vocab-quotient-step-result-full-lmhead-bytes vq-res)))
          (values tok-out #f 0))
        (let* ((reuse-lg? (and (not want-logits?) (forward-row-scratch? row-sc)))
               (_ens      (when reuse-lg? (forward-row-scratch-ensure-logits! row-sc vsz)))
               (logits    (if reuse-lg? (forward-row-scratch-logits row-sc) (make-f32vector vsz 0.0))))
          (matvec-f32! (model-prop m 'lm-head) xb logits vsz hdim)
          (when (vocab-quotient-index? vq-idx)
            (let ((full-b (* vsz hdim 4)))
              (model-set-prop! m 'vq-dram-bytes-read (+ (model-prop m 'vq-dram-bytes-read 0) full-b))
              (model-set-prop! m 'vq-full-lmhead-bytes (+ (model-prop m 'vq-full-lmhead-bytes 0) full-b))))
          (when (fl> fcap 0.0)
            (let lp ((i 0))
              (when (fx< i vsz)
                (f32vector-set! logits i (forward-softcap-f64 (f32vector-ref logits i) fcap))
                (lp (fx+ i 1)))))
          (let* ((fnv (fnv64-f32vector logits vsz))
                 (tok-out
                   (cond
                     ((vocab-bitset? mask-or-u64)
                      (let lp ((i 0) (best -1) (bv -inf.0))
                        (if (fx>= i vsz) (if (fx>= best 0) best 0)
                          (if (fx= (vocab-bitset-allows? mask-or-u64 i) 1)
                            (let ((v (f32vector-ref logits i)))
                              (if (and (finite? v) (or (fx< best 0) (fl> v bv)))
                                (lp (fx+ i 1) i v) (lp (fx+ i 1) best bv)))
                            (lp (fx+ i 1) best bv)))))
                     ((and (integer? mask-or-u64) (> mask-or-u64 0))
                      (let lp ((i 0) (best -1) (bv -inf.0))
                        (if (fx>= i (min vsz 64)) (if (fx>= best 0) best 0)
                          (if (not (= (bitwise-and (arithmetic-shift mask-or-u64 (- i)) 1) 0))
                            (let ((v (f32vector-ref logits i)))
                              (if (and (finite? v) (or (fx< best 0) (fl> v bv)))
                                (lp (fx+ i 1) i v) (lp (fx+ i 1) best bv)))
                            (lp (fx+ i 1) best bv)))))
                     (else (let ((a (argmax-f32 logits 0 vsz))) (if (fx>= a 0) a 0))))))
            (values tok-out (if reuse-lg? #f logits) fnv)))))))

;; ── Single-Row Deterministic Forward Pass (0-ULP B=1 == B=N!) ────────────────

(def (forward-row-step! m seq pos tok mask-or-u64 want-logits? slice-start slice-end capture-ssm-vec
                        (hidden-io #f) (moe-exit-layer #f))
  (forward-row-step/eval!
    m seq pos tok mask-or-u64 want-logits? slice-start slice-end capture-ssm-vec
    hidden-io moe-exit-layer #t))

(def (forward-row-step/eval! m seq pos tok mask-or-u64 want-logits? slice-start slice-end capture-ssm-vec
                             hidden-io moe-exit-layer eval-logits?)
  (let* ((hdim   (model-hidden-dim m)) (nl (model-n-layers m))
         (lvec   (model-prop m 'layers))
         (ad     (model-prop m 'loop-adapter #f))
         (passes (model-loop-passes m))
         (cstart (if ad (looped-adapter-core-start ad) 0))
         (cend   (if ad (looped-adapter-core-end ad) nl))
         (x      (if (and (f32vector? hidden-io) (fx= (f32vector-length hidden-io) hdim))
                   hidden-io (make-f32vector hdim 0.0)))
         (xb     (make-f32vector hdim 0.0))
         (xb2    (make-f32vector hdim 0.0)))
    (when (fx= slice-start 0) (forward-row-embed! m tok x))
    (def (run-layer! l lslot)
      (when (and (>= l slice-start) (< l slice-end))
        (when (fx= l slice-start)
          (let* ((mf0   (seq-edvm-manifold seq))
                 (bank0 (and mf0 (edvm-seq-manifold-moe-residency-bank mf0))))
            (when (intent-moe-bank? bank0) (intent-moe-coexist-prewave-sync! bank0))))
        (forward-row-layer-attn-and-ffn-norm! m l lslot seq pos x xb xb2 capture-ssm-vec)
        (unless (and (fixnum? moe-exit-layer) (fx>= l moe-exit-layer))
          (%exec-ffn-or-moe! m (vector-ref lvec l) xb xb2 seq lslot
                             (not (or (not mask-or-u64) (and (integer? mask-or-u64) (<= mask-or-u64 0)))))
          (forward-row-layer-ffn-epilogue! m l seq xb xb2 x))))
    (if (and ad (> passes 1))
      (let ((ncore (- cend cstart)) (s-ref (make-f32vector hdim 0.0)))
        (let plp ((l 0)) (when (fx< l cstart) (run-layer! l l) (plp (fx+ l 1))))
        (when (and (< slice-start cend) (> slice-end cstart))
          (let ml ((p 0))
            (when (fx< p passes)
              (when (fx= p 1)
                (let cp ((i 0)) (when (fx< i hdim) (f32vector-set! s-ref i (f32vector-ref x i)) (cp (fx+ i 1)))))
              (when (and (fx> p 0) (not (looped-adapter-zero-init? ad)))
                (axpy-f32! (looped-adapter-gate-scale ad) (looped-adapter-mixer-proj ad) 0 x 0 hdim))
              (let clp ((l cstart))
                (when (fx< l cend) (run-layer! l (+ cstart (* p ncore) (- l cstart))) (clp (fx+ l 1))))
              (ml (fx+ p 1)))))
        (when (and (< slice-start cend) (>= slice-end cend)
                   (not (looped-adapter-zero-init? ad)) (> (looped-adapter-loop-cd-omega ad) 0.0))
          (looped-cd-hidden-eval-f32! x s-ref x 1 hdim (looped-adapter-loop-cd-omega ad) 1))
        (let dlp ((l cend)) (when (fx< l nl) (run-layer! l (+ l (* (- passes 1) ncore))) (dlp (fx+ l 1)))))
      (let lp ((l 0)) (when (fx< l nl) (run-layer! l l) (lp (fx+ l 1)))))
    (if (or (fx< slice-end nl) (not eval-logits?))
      (values 0 #f 0)
      (forward-row-finalize-logits! m x xb mask-or-u64 want-logits?))))
(def (model-vocab-quotient-index m)
  (and (model-instance? m) (model-prop m 'vocab-quotient-index #f)))

(def (model-attach-vocab-quotient! m hot-id-seq (num-cold-clusters 64))
  (if (not (model-instance? m))
    #f
    (let* ((vsz  (model-vocab-size m))
           (hdim (model-hidden-dim m))
           (lmh  (model-prop m 'lm-head #f)))
      (if (not (and (f32vector? lmh) (> vsz 0) (> hdim 0)))
        #f
        (let ((idx (vocab-quotient-build-index lmh vsz hdim hot-id-seq num-cold-clusters)))
          (model-set-prop! m 'vocab-quotient-index idx)
          idx)))))

;; Unidirectional consumer hook (`InferenceEngine -> Runtime.Jepa`):
;; Executes shallow Ordered-Spine layers `[0 .. probe-layers)` per branch to extract
;; its intermediate neural hidden state, coalesces semantically equivalent continuations
;; in mid-air via `Runtime.Jepa` (`jepa-world-coalesce-staged-continuations!`), and runs
;; the heavy MoE trunk `[probe-layers .. n-layers)` + `0-ULP` `VocabQuotient` LM-Head
;; strictly once (`O(U)`) per quotient class!
;; Each element of `branch-rows` is `(list branch-id seq pos first-tok plasticity-cone causal-mask bytes-per-layer)`.
(def (forward-jepa-coalesced-continuations!
       (jepa-rt : jepa-world-runtime)
       m
       (branch-rows : :list)
       (probe-layers : :fixnum := 1))
  => jepa-staged-quotient-receipt
  (let* ((nl   (fxmax 2 (:- (model-n-layers m) :fixnum)))
         (hdim (fxmax 1 (:- (model-hidden-dim m) :fixnum)))
         (pl   (fxmin (fx- nl 1) (fxmax 1 probe-layers)))
         (copy-f32
           (lambda (src)
             (let* ((n (f32vector-length src))
                    (d (make-f32vector n 0.0)))
               (let lp ((i 0))
                 (if (fx>= i n)
                   d
                   (begin
                     (f32vector-set! d i (f32vector-ref src i))
                     (lp (fx+ i 1)))))))))
    (jepa-world-coalesce-staged-continuations!
      jepa-rt
      (map (lambda (row)
             (let ((bid   (car row))
                   (seq   (cadr row))
                   (pos   (:- (caddr row) :fixnum))
                   (ftok  (:- (list-ref row 3) :fixnum))
                   (pcone (list-ref row 4))
                   (cmask (list-ref row 5))
                   (bpl   (:- (list-ref row 6) :fixnum)))
               (make-jepa-staged-branch-spec
                 bid ftok pcone cmask pl nl bpl
                 (lambda ()
                   (let ((hbuf (make-f32vector hdim 0.0)))
                     (forward-row-step! m seq pos ftok #f #f 0 pl #f hbuf)
                     hbuf))
                 (lambda (probed-fvec)
                   (let ((hcopy (copy-f32 probed-fvec)))
                     (let-values (((tok-out _lg _fnv)
                                   (forward-row-step! m seq pos ftok #f #f pl nl #f hcopy)))
                       tok-out))))))
           branch-rows))))
