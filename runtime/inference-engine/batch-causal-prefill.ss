;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Causal Same-Sequence Chunked Layer-Major Prefill (GQA + Hybrid-SSM),
;;; Exact Four-Mode Selective LM-Head Predicate, and Zero-Wave Greedy Top-2
;;; Margin Local Entropy Extractor (`runtime/inference-engine/batch-causal-prefill.ss`).
;;;
;;; Eliminates the serial `M=1` fallback for single-request and multi-request
;;; coalesced prefill chunks on 26B GQA-MoE (Gemma-4) and 35B Hybrid-SSM-MoE
;;; (Qwen3.5) while preserving strict `0-ULP` bit-exact equivalence to sequential
;;; `forward-row-step!`. Strictly ZERO C/FFI, ZERO OS mutexes, `< 360` LOC.

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! rmsnorm-f32! rope-neox-f32!)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention
        :tao3k/kontinuum/runtime/inference-engine/tiled-causal-gqa-chunk
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-superblocks
                 metal-resident-pre-attn-qkv! metal-resident-post-attn-norm!)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state seq-edvm-manifold))

(export batch-rows-causal-chunk-admissible?
        batch-row-needs-lm-eval?
        batch-row-needs-dense-logits?
        batch-group-indices-by-seq
        batch-any-edvm-manifold?
        margin->entropy-mbits
        batch-logits-argmax-and-entropy-mbits
        batch-exec-causal-gqa-layer!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Causal Chunk Admissibility & Four-Mode Selective LM-Head Predicates ───

;; Returns `(values admissible? has-same-seq?)`.
;; Admits both distinct-seq decode waves AND same-seq ascending-position prefill
;; chunks (single-request or coalesced multi-request) into Layer-Major execution.
(def (batch-rows-causal-chunk-admissible? rows pend)
  (let lp ((ps pend) (last-by-seq '()) (same-seq? #f))
    (if (null? ps)
      (values #t same-seq?)
      (let* ((r    (vector-ref rows (car ps)))
             (seq  (batch-row-seq r))
             (pos  (batch-row-pos r))
             (cell (assq seq last-by-seq)))
        (if cell
          (if (fx> pos (cdr cell))
            (begin
              (set-cdr! cell pos)
              (lp (cdr ps) last-by-seq #t))
            (values #f #f))
          (lp (cdr ps) (cons (cons seq pos) last-by-seq) same-seq?))))))

;; Exact 4-mode `compute-logits` contract (`SLM-1`):
;;   0 => intermediate prefill chunk: NEVER run LM-Head (`0%` work)
;;   1 => decode argmax: ALL rows run LM-Head
;;   2 => coalesced prefill selective final-token logits: strictly `want-logits != 0`
;;   3 => dense logits / host sampler / logprobs: ALL rows run LM-Head
(def (%want-logits-on? v)
  (and v (not (eqv? v 0))))

(def (batch-row-needs-lm-eval? compute-logits row-want-logits)
  (cond
    ((or (not compute-logits) (eqv? compute-logits 0)) #f)
    ((eqv? compute-logits 2) (%want-logits-on? row-want-logits))
    (else #t)))

(def (batch-row-needs-dense-logits? compute-logits row-want-logits)
  (cond
    ((or (not compute-logits) (eqv? compute-logits 0)) #f)
    ((eqv? compute-logits 3) #t)
    (else (%want-logits-on? row-want-logits))))

;; Group wave-local indices `0..m-1` by `eq?` sequence preserving ascending order.
;; Returns a vector of `(seq . rev-reversed-p-list)` pairs for parallel dispatch.
(def (batch-group-indices-by-seq rows p-idxs m)
  (let ((groups '()))
    (let lp ((p 0))
      (when (fx< p m)
        (let* ((r    (vector-ref rows (vector-ref p-idxs p)))
               (seq  (batch-row-seq r))
               (cell (assq seq groups)))
          (if cell
            (set-cdr! cell (cons p (cdr cell)))
            (set! groups (cons (cons seq (list p)) groups))))
        (lp (fx+ p 1))))
    (let* ((rev-g (reverse groups))
           (ng    (length rev-g))
           (out   (make-vector ng #f)))
      (let flp ((xs rev-g) (k 0))
        (when (pair? xs)
          (vector-set! out k (cons (caar xs) (reverse (cdar xs))))
          (flp (cdr xs) (fx+ k 1))))
      out)))

(def (batch-any-edvm-manifold? rows p-idxs m)
  (let lp ((p 0))
    (cond
      ((fx>= p m) #f)
      ((seq-edvm-manifold (batch-row-seq (vector-ref rows (vector-ref p-idxs p)))) #t)
      (else (lp (fx+ p 1))))))

;; ── 2. Zero-Wave Single-Pass Masked/Unmasked Argmax + Top-2 Margin Entropy ──

;; Binary Shannon entropy in millibits `[0..1000]` from logit gap `delta = best1 - best2 >= 0`:
;;   p1 = 1 / (1 + exp(-delta)), H2(p1) = -(p1 log2 p1 + (1-p1) log2 (1-p1)) * 1000.
;; Monotone decreasing in `delta`, 0 extra GPU waves, 0 extra DRAM reads!
(def (%margin->entropy-mbits delta)
  (cond
    ((not (finite? delta)) 0)
    ((fl<= delta 0.0) 1000)
    ((fl>= delta 14.0) 0)
    (else
     (let* ((p1  (fl/ 1.0 (fl+ 1.0 (flexp (fl- 0.0 delta)))))
            (p2  (fl- 1.0 p1))
            (inv-ln2 1.4426950408889634))
       (if (or (fl<= p1 1e-12) (fl<= p2 1e-12))
         0
         (let* ((h-bits (fl* (fl- 0.0 (fl+ (fl* p1 (fllog p1)) (fl* p2 (fllog p2)))) inv-ln2))
                (mb     (inexact->exact (round (fl* h-bits 1000.0)))))
           (fxmax 0 (fxmin 1000 mb))))))))

(def (margin->entropy-mbits delta)
  (%margin->entropy-mbits delta))

;; Single-pass argmax + top-2 margin entropy over `logits[0..vsz)` honoring `mask-or-u64`.
;; Returns `(values winner-tok entropy-mbits)`.
(def (batch-logits-argmax-and-entropy-mbits logits vsz mask-or-u64)
  (cond
    ((vocab-bitset? mask-or-u64)
     (let lp ((i 0) (best -1) (b1 -inf.0) (b2 -inf.0))
       (if (fx>= i vsz)
         (values (if (fx>= best 0) best 0)
                 (if (and (fx>= best 0) (finite? b2)) (%margin->entropy-mbits (fl- b1 b2)) 0))
         (if (fx= (vocab-bitset-allows? mask-or-u64 i) 1)
           (let ((v (f32vector-ref logits i)))
             (if (finite? v)
               (cond
                 ((or (fx< best 0) (fl> v b1)) (lp (fx+ i 1) i v b1))
                 ((fl> v b2)                   (lp (fx+ i 1) best b1 v))
                 (else                         (lp (fx+ i 1) best b1 b2)))
               (lp (fx+ i 1) best b1 b2)))
           (lp (fx+ i 1) best b1 b2)))))
    ((and (integer? mask-or-u64) (> mask-or-u64 0))
     (let ((lim (fxmin vsz 64)))
       (let lp ((i 0) (best -1) (b1 -inf.0) (b2 -inf.0))
         (if (fx>= i lim)
           (values (if (fx>= best 0) best 0)
                   (if (and (fx>= best 0) (finite? b2)) (%margin->entropy-mbits (fl- b1 b2)) 0))
           (if (not (= (bitwise-and (arithmetic-shift mask-or-u64 (- i)) 1) 0))
             (let ((v (f32vector-ref logits i)))
               (if (finite? v)
                 (cond
                   ((or (fx< best 0) (fl> v b1)) (lp (fx+ i 1) i v b1))
                   ((fl> v b2)                   (lp (fx+ i 1) best b1 v))
                   (else                         (lp (fx+ i 1) best b1 b2)))
                 (lp (fx+ i 1) best b1 b2)))
             (lp (fx+ i 1) best b1 b2))))))
    (else
     (let lp ((i 0) (best -1) (b1 -inf.0) (b2 -inf.0))
       (if (fx>= i vsz)
         (values (if (fx>= best 0) best 0)
                 (if (and (fx>= best 0) (finite? b2)) (%margin->entropy-mbits (fl- b1 b2)) 0))
         (let ((v (f32vector-ref logits i)))
           (if (finite? v)
             (cond
               ((or (fx< best 0) (fl> v b1)) (lp (fx+ i 1) i v b1))
               ((fl> v b2)                   (lp (fx+ i 1) best b1 v))
               (else                         (lp (fx+ i 1) best b1 b2)))
             (lp (fx+ i 1) best b1 b2))))))))

;; ── 3. Causal Same-Seq Chunked Weight-Shared GQA Layer (`0-ULP` Exact) ──────

;; Commit K/V for one sequence's ascending chunk rows, coalescing consecutive
;; tokens inside the same KV block into a SINGLE slab read-modify-write!
(def (%commit-seq-kv-chunk! seq ps rows p-idxs k-v v-v lbase sb half-b tpb kvdim kvdt rsc)
  (let ((arena (and (emmu-seq? seq) (emmu-seq-arena seq))))
    (when (and arena (fx> sb 0))
      (let* ((bpb (emmu-slab-arena-bytes-per-block arena))
             (buf (if (forward-row-scratch? rsc)
                    (forward-row-scratch-ensure-blk! rsc bpb)
                    (make-u8vector bpb 0)))
             (cur-blk -1)
             (cur-bid -1))
        (def (flush-blk!)
          (when (fx>= cur-bid 0)
            (emmu-slab-write-bytes! arena cur-bid buf 0 bpb)
            (set! cur-bid -1)
            (set! cur-blk -1)))
        (let lp ((xs ps))
          (when (pair? xs)
            (let* ((p   (car xs))
                   (r   (vector-ref rows (vector-ref p-idxs p)))
                   (pos (batch-row-pos r))
                   (bi  (fxquotient pos tpb))
                   (si  (fxmodulo pos tpb)))
              (unless (fx= bi cur-blk)
                (flush-blk!)
                (let ((bid (forward-ensure-seq-blocks! seq bi)))
                  (emmu-slab-read-bytes! arena bid buf 0 bpb)
                  (set! cur-blk bi)
                  (set! cur-bid bid)))
              (let ((off (fx+ lbase (fx* si sb))))
                (when (fx<= (fx+ off sb) bpb)
                  (forward-encode-vec-into! (vector-ref k-v p) 0 buf off kvdim kvdt)
                  (forward-encode-vec-into! (vector-ref v-v p) 0 buf (fx+ off half-b) kvdim kvdt))))
            (lp (cdr xs))))
        (flush-blk!)))))

(def (batch-exec-causal-gqa-layer!
       model bc pool eff-w l lw rows p-idxs hrows wsc m ser-sc ser-mc
       (h-v #f) (pre-qkv-done? #f) (defer-post-attn? #f) (h-res-box #f))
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
         (qn     (layer-weights-q-norm lw))
         (kn     (layer-weights-k-norm lw))
         (vn     (layer-weights-v-norm lw))
         (xb-v   (batch-wave-scratch-xb-v wsc))
         (xb2-v  (batch-wave-scratch-xb2-v wsc))
         (q-v    (batch-wave-scratch-q-v wsc))
         (k-v    (batch-wave-scratch-k-v wsc))
         (v-v    (batch-wave-scratch-v-v wsc))
         (ao-v   (batch-wave-scratch-attn-o-v wsc))
         (groups (batch-group-indices-by-seq rows p-idxs m))
         (ng     (vector-length groups))
         (edvm?  (batch-any-edvm-manifold? rows p-idxs m)))
    ;; 1. Pre-Attn RMSNorm + QKV: 1-CB Metal Super-Block (`SBF-1`) or SMP CPU fallback.
    (unless pre-qkv-done?
      (if (and h-v (metal-resident-pre-attn-qkv!
                     rms-a wq wk wv k-eq-v h-v q-v k-v v-v m qdim kvdim hdim
                     (and (box? h-res-box) (unbox h-res-box))))
        (when (box? h-res-box) (set-box! h-res-box #t))
        (begin
          (when (box? h-res-box) (set-box! h-res-box #f))
          (batch-pool-dispatch! bc pool m
            (lambda (p _sc)
              (rmsnorm-f32! (vector-ref hrows (vector-ref p-idxs p)) 0 rms-a 0 (vector-ref xb-v p) 0 hdim 1e-5)))
          (batch-dispatch-fused-qkv! bc pool eff-w wq wk wv k-eq-v xb-v q-v k-v v-v m qdim kvdim hdim ser-mc))))
    ;; 2. Causal per-seq state update + read-only parallel SDPA (`0-ULP` bit-exact!).
    (if edvm?
      ;; EDVM manifold mutates per-token virtual-memory state -> step per-seq in order, parallel across seqs.
      (batch-pool-dispatch! bc pool ng
        (lambda (gi sc)
          (let* ((cell (vector-ref groups gi))
                 (rsc  (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
            (for-each
              (lambda (p)
                (let* ((r  (vector-ref rows (vector-ref p-idxs p)))
                       (ao (vector-ref ao-v p)))
                  (let zlp ((i 0)) (when (##fx< i qdim) (##f32vector-set! ao i 0.0) (zlp (##fx+ i 1))))
                  (forward-row-gqa-core-from-qkv!
                    model lw l (batch-row-seq r) (batch-row-pos r)
                    (vector-ref q-v p) (vector-ref k-v p) (vector-ref v-v p) ao
                    nh nkv hd kvdim grp tpb kvdt sw acap rtheta rsc)))
              (cdr cell)))))
      (let* ((sb     (kv-slot-bytes kvdim kvdt))
             (half-b (quotient sb 2))
             (lbase  (forward-layer-kv-offset model l)))
        ;; 2a. Parallel QK-Norm, V-Norm, RoPE across all `m` tokens.
        (batch-pool-dispatch! bc pool m
          (lambda (p _sc)
            (let* ((r   (vector-ref rows (vector-ref p-idxs p)))
                   (pos (batch-row-pos r))
                   (q   (vector-ref q-v p))
                   (k   (vector-ref k-v p))
                   (v   (vector-ref v-v p)))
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
                  (klp (fx+ h 1)))))))
        ;; 2b. Coalesced per-block KV commit (parallel across distinct sequences).
        (batch-pool-dispatch! bc pool ng
          (lambda (gi sc)
            (let* ((cell (vector-ref groups gi))
                   (rsc  (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
              (%commit-seq-kv-chunk!
                (car cell) (cdr cell) rows p-idxs k-v v-v lbase sb half-b tpb kvdim kvdt rsc))))
        ;; 2c. 2D `B_r × B_c` Block-Tiled Online-Softmax Attention (`TOA-1`, `0-ULP` exact!).
        (tiled-online-causal-gqa-chunk!
          bc pool eff-w groups ng rows p-idxs q-v k-v v-v ao-v
          lbase sb half-b tpb kvdim kvdt nh nkv hd grp sw acap ser-sc)))
    ;; 3. Post-Attn `wo` + Norm + Residual + FFN RMSNorm (deferred when dense super-block chains FFN).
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
                (rmsnorm-f32! x 0 rms-f 0 xb 0 hdim 1e-5)))))))
    (void)))
