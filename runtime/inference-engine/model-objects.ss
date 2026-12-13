;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceEngine
;;; Feature:   PrototypeModelHierarchy (`ADR-0198`)
;;;
;;; Prototype-Object Universal Model Hierarchy (`runtime/inference-engine/model-objects.ss`, ADR-0198).
;;;
;;; Replaces `csrc/core/model.c`, `csrc/core/mla_moe_fixtures.c`,
;;; `csrc/core/hybrid_ssm.c` factories, `csrc/core/looped_depth.c` adapter state,
;;; and `csrc/ffi-model-props.ss` with a clean `:clan/poo/object` prototype tree:
;;;
;;;   BaseModelProto.
;;;     ├── DenseGqaModelProto.
;;;     │     ├── GqaMoeModelProto.
;;;     │     └── HybridSsmModelProto.
;;;     └── MlaMoeModelProto.

(import :clan/poo/object
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        :tao3k/kontinuum/runtime/inference-engine/dtype-bridge)

(export BaseModelProto.
        DenseGqaModelProto.
        GqaMoeModelProto.
        MlaMoeModelProto.
        HybridSsmModelProto.
        (struct-out layer-weights)
        (struct-out looped-adapter)
        model-instance?
        model-create
        model-create-mla-moe
        model-create-gqa-moe
        model-create-hybrid-ssm
        model-destroy!
        register-model-load-hook!
        register-model-destroy-hook!
        run-model-load-hooks!
        model-loaded-path
        model-set-loaded-path!
        ;; Read-only & mutable properties
        model-kv-block-bytes
        model-kv-dtype
        model-set-kv-dtype!
        model-mla-latent-dim
        model-mla-sparse-topk-blocks
        model-set-mla-sparse-topk-blocks!
        model-moe-routing-kind
        model-set-moe-routing-kind!
        model-n-routed-experts
        model-n-experts-per-tok
        model-tokens-per-block
        model-n-layers
        model-hidden-dim
        model-head-dim
        model-vocab-size
        model-weight-dtype
        model-state-kind
        model-has-qk-norm
        model-arch-name
        model-name
        model-ffn-act-kind
        model-set-ffn-act-kind!
        model-sliding-window
        model-global-head-dim
        model-attention-k-eq-v
        model-configure-attn-geometry!
        model-enable-sandwich-norms!
        model-set-scalar-controls!
        model-embed-scale
        model-attn-logit-softcap
        model-final-logit-softcap
        model-layer-kind
        model-ssm-n-heads
        model-ssm-head-k-dim
        model-ssm-head-v-dim
        model-ssm-conv-kernel
        model-ssm-n-layers
        model-ssm-snapshot-bytes
        model-ssm-pool-slot-bytes
        model-ssm-state-mode
        model-ssm-decoupled
        model-set-ssm-pool-config!
        model-weight-mem-mode
        model-set-weight-mem-mode!
        model-mmap-bytes
        model-logical-cache-slots
        model-loop-passes
        model-loop-max-passes
        model-loop-core-start
        model-loop-core-end
        model-set-loop-passes!
        model-attach-synthetic-looped-adapter!
        model-load-looped-adapter!
        ;; Internal accessors for forward-kernels & model-formats
        model-prop
        model-set-prop!
        model-recompute-slab-layout!
        make-empty-layer-weights
        make-seeded-dense-layer
        make-seeded-mla-layer
        make-seeded-ssm-layer)

;; ── Layer Weights & Looped Adapter Records ───────────────────────────────────

(defstruct layer-weights
  (kind
   rms-att rms-ffn post-attn-norm post-ffn-norm
   ;; GQA
   wq wk wv wo bq bk bv q-norm k-norm v-norm
   ;; MLA
   mla-wq mla-wdkv mla-kv-norm mla-wkr mla-wuk mla-wuv
   ;; SSM / GDN
   ssm-wqkv ssm-wz ssm-wa ssm-wb ssm-conv-w ssm-a-bias ssm-a-scale ssm-norm-w
   ;; Dense FFN
   w-gate w-up w-down
   ;; Sparse MoE
   moe-router moe-router-bias moe-w-gate moe-w-up moe-w-down
   moe-sh-gate moe-sh-up moe-sh-down)
  transparent: #t)

(defstruct looped-adapter
  (core-start core-end n-core max-passes active-passes alloc-passes
   entry-rank mixer-rank lora-rank lora-alpha coda-lora-layers
   loop-cd-omega zero-init? zero-copy-bytes
   gate-scale entry-proj mixer-proj)
  transparent: #t)

(def (make-empty-layer-weights (kind +layer-attn-gqa+))
  (make-layer-weights
    kind #f #f #f #f
    #f #f #f #f #f #f #f #f #f #f
    #f #f #f #f #f #f
    #f #f #f #f #f #f #f #f
    #f #f #f
    #f #f #f #f #f #f #f #f))

;; ── Prototype Object Hierarchy (`:clan/poo/object`) ───────────────────────────

(.def (BaseModelProto. self [AlgorithmEngineBase.])
  feature-name: 'inference-model
  implementation-name: 'universal-model-prototype
  zero-ulp-exact?: #t
  model-tag: 'kont-model
  arch-name: "llama"
  model-name: "synthetic-model"
  state-kind: +state-paged-kv+
  weight-dtype: +dtype-f32+
  default-kv-dtype: +dtype-f32+
  kv-dtype-override: #f
  n-layers: 1
  hidden-dim: 64
  n-heads: 4
  n-kv-heads: 4
  head-dim: 16
  kv-dim: 64
  ffn-dim: 128
  vocab-size: 128
  tokens-per-block: 16
  has-qk-norm: 0
  ffn-act-kind: 0
  sliding-window: 0
  global-head-dim: 0
  global-period: 0
  global-rope-theta: 10000.0
  global-rope-dim: 0
  attention-k-eq-v: 0
  sandwich-norms: 0
  embed-scale: 1.0
  attn-logit-softcap: 0.0
  final-logit-softcap: 0.0
  mla-latent-dim: 0
  mla-kv-lora-rank: 0
  mla-qk-nope-dim: 0
  mla-qk-rope-dim: 0
  mla-sparse-topk-blocks: 0
  n-routed-experts: 0
  n-experts-per-tok: 0
  moe-ffn-dim: 0
  shared-ffn-dim: 0
  moe-routing-kind: 0
  ssm-n-heads: 0
  ssm-n-k-heads: 0
  ssm-head-k-dim: 0
  ssm-head-v-dim: 0
  ssm-conv-kernel: 0
  ssm-n-layers: 0
  attn-n-layers: 0
  ssm-state-mode: 0
  ssm-decoupled: 0
  ssm-pool-slot-bytes: 0
  hybrid-slab-bytes: 0
  layer-kinds: #f
  layer-slab-offsets: #f
  layer-ssm-offsets: #f
  weight-mem-mode: 0
  mmap-bytes: 0
  loaded-path: #f
  loop-adapter: #f
  tok-embed: #f
  rms-final: #f
  lm-head: #f
  layers: #f
  rope-theta: 10000.0
  resolved-kv-dtype:
    (lambda (m)
      (let ((ov (hash-ref (.@ m state-box) 'kv-dtype #f)))
        (if ov
          ov
          (let ((wdt (model-prop m 'weight-dtype)))
            (if (fx= wdt +dtype-f32+) +dtype-f32+ +dtype-f16+)))))
  compute-kv-block-bytes:
    (lambda (m)
      (let* ((st (model-prop m 'state-box))
             (hb (hash-ref st 'hybrid-slab-bytes 0)))
        (if (> hb 0)
          hb
          (let* ((kvdt (model-kv-dtype m))
                 (sk   (model-prop m 'state-kind))
                 (sb   (if (fx= sk +state-mla-latent+)
                         (mla-slot-bytes (model-prop m 'mla-latent-dim) kvdt)
                         (kv-slot-bytes  (model-prop m 'kv-dim) kvdt))))
            (if (<= sb 0)
              0
              (let* ((nl  (model-logical-cache-slots m))
                     (tpb (model-prop m 'tokens-per-block)))
                (align-up-64 (* nl tpb sb)))))))))

(.def (DenseGqaModelProto. self [BaseModelProto.])
  arch-name: "llama"
  state-kind: +state-paged-kv+)

(.def (GqaMoeModelProto. self [DenseGqaModelProto.])
  arch-name: "gqa-moe"
  state-kind: +state-paged-kv+)

(.def (MlaMoeModelProto. self [BaseModelProto.])
  arch-name: "mla-moe"
  state-kind: +state-mla-latent+)

(.def (HybridSsmModelProto. self [DenseGqaModelProto.])
  arch-name: "qwen3next"
  state-kind: +state-ssm-snapshot+)

;; ── Mutable State Table Attached to Prototype Instance ───────────────────────

(def (model-instance? x)
  (and (object? x)
       (.has? x model-tag)
       (eq? (.get x model-tag) 'kont-model)))

(def (model-prop m key (default #f))
  (if (not (model-instance? m))
    default
    (let* ((st (.get m state-box))
           (v  (hash-ref st key '%missing)))
      (if (not (eq? v '%missing))
        v
        (if (.slot? m key) (.ref m key) default)))))

(def (model-set-prop! m key val)
  (when (model-instance? m)
    (hash-put! (.get m state-box) key val)))

(def (%make-model-instance proto init-alist)
  (let ((st (make-hash-table-eq)))
    (for-each (lambda (kv) (hash-put! st (car kv) (cdr kv))) init-alist)
    ;; Eagerly materialize POO slot table before publishing across SMP threads.
    (let ((m (.o (:: @ proto)
               state-box: st)))
      (force-object m)
      m)))

;; ── Hooks & Path Registry ────────────────────────────────────────────────────

(def *model-load-hooks*    '())
(def *model-destroy-hooks* '())

(def (register-model-load-hook! fn)
  (set! *model-load-hooks* (cons fn *model-load-hooks*)))

(def (register-model-destroy-hook! fn)
  (set! *model-destroy-hooks* (cons fn *model-destroy-hooks*)))

(def (run-model-load-hooks! m path)
  (model-set-prop! m 'loaded-path path)
  (for-each
    (lambda (fn)
      (with-catch
        (lambda (e)
          (display "[model-objects] load-hook fault: " (current-error-port))
          (display-exception e (current-error-port)))
        (lambda () (fn m path))))
    *model-load-hooks*))

(def (model-loaded-path m)
  (model-prop m 'loaded-path #f))

(def (model-set-loaded-path! m path)
  (model-set-prop! m 'loaded-path path))

(def (model-destroy! m)
  (when (model-instance? m)
    (for-each
      (lambda (fn)
        (with-catch
          (lambda (e)
            (display "[model-objects] destroy-hook fault: " (current-error-port))
            (display-exception e (current-error-port)))
          (lambda () (fn m))))
      *model-destroy-hooks*)
    (model-set-prop! m 'destroyed? #t))
  (void))

;; ── Seeded Layer Weight Generators ───────────────────────────────────────────

(def (%alloc-moe-or-dense! lw hdim ffn-nom n-exp moe-dim sh-dim s-h s-f rng)
  (if (> n-exp 0)
    (begin
      (set! (layer-weights-moe-router lw)      (alloc-seeded-f32 (* n-exp hdim) s-h rng))
      (set! (layer-weights-moe-router-bias lw) (alloc-seeded-f32 n-exp 0.05 rng))
      (set! (layer-weights-moe-w-gate lw)      (alloc-seeded-f32 (* n-exp moe-dim hdim) s-h rng))
      (set! (layer-weights-moe-w-up lw)        (alloc-seeded-f32 (* n-exp moe-dim hdim) s-h rng))
      (set! (layer-weights-moe-w-down lw)      (alloc-seeded-f32 (* n-exp hdim moe-dim) s-f rng))
      (when (> sh-dim 0)
        (let ((s-sh (/ 0.5 (sqrt (exact->inexact sh-dim)))))
          (set! (layer-weights-moe-sh-gate lw) (alloc-seeded-f32 (* sh-dim hdim) s-h rng))
          (set! (layer-weights-moe-sh-up lw)   (alloc-seeded-f32 (* sh-dim hdim) s-h rng))
          (set! (layer-weights-moe-sh-down lw) (alloc-seeded-f32 (* hdim sh-dim) s-sh rng)))))
    (begin
      (set! (layer-weights-w-gate lw) (alloc-seeded-f32 (* ffn-nom hdim) s-h rng))
      (set! (layer-weights-w-up lw)   (alloc-seeded-f32 (* ffn-nom hdim) s-h rng))
      (set! (layer-weights-w-down lw) (alloc-seeded-f32 (* hdim ffn-nom) s-f rng)))))

(def (make-seeded-dense-layer hdim nh nkv head-dim ffn-dim has-qk-norm n-exp moe-dim sh-dim rng)
  (let* ((lw    (make-empty-layer-weights +layer-attn-gqa+))
         (qdim  (* nh head-dim))
         (kvdim (* nkv head-dim))
         (s-h   (/ 0.5 (sqrt (exact->inexact (max 1 hdim)))))
         (s-f   (/ 0.5 (sqrt (exact->inexact (max 1 (if (> n-exp 0) moe-dim ffn-dim)))))))
    (set! (layer-weights-rms-att lw) (alloc-ones-f32 hdim))
    (set! (layer-weights-rms-ffn lw) (alloc-ones-f32 hdim))
    (set! (layer-weights-wq lw)      (alloc-seeded-f32 (* qdim hdim) s-h rng))
    (set! (layer-weights-wk lw)      (alloc-seeded-f32 (* kvdim hdim) s-h rng))
    (set! (layer-weights-wv lw)      (alloc-seeded-f32 (* kvdim hdim) s-h rng))
    (set! (layer-weights-wo lw)      (alloc-seeded-f32 (* hdim qdim) s-h rng))
    (when (> has-qk-norm 0)
      (set! (layer-weights-q-norm lw) (alloc-ones-f32 head-dim))
      (set! (layer-weights-k-norm lw) (alloc-ones-f32 head-dim)))
    (%alloc-moe-or-dense! lw hdim ffn-dim n-exp moe-dim sh-dim s-h s-f rng)
    lw))

(def (make-seeded-mla-layer hdim nh kv-lora nope-d rope-d n-exp moe-dim sh-dim rng)
  (let* ((lw     (make-empty-layer-weights +layer-attn-gqa+))
         (qdim   (* nh (+ nope-d rope-d)))
         (vdim   (* nh nope-d))
         (s-h    (/ 0.5 (sqrt (exact->inexact (max 1 hdim)))))
         (s-l    (/ 0.5 (sqrt (exact->inexact (max 1 kv-lora)))))
         (s-f    (/ 0.5 (sqrt (exact->inexact (max 1 (max moe-dim 1)))))))
    (set! (layer-weights-rms-att lw)     (alloc-ones-f32 hdim))
    (set! (layer-weights-rms-ffn lw)     (alloc-ones-f32 hdim))
    (set! (layer-weights-mla-wq lw)      (alloc-seeded-f32 (* qdim hdim) s-h rng))
    (set! (layer-weights-mla-wdkv lw)    (alloc-seeded-f32 (* kv-lora hdim) s-h rng))
    (set! (layer-weights-mla-kv-norm lw) (alloc-ones-f32 kv-lora))
    (set! (layer-weights-mla-wkr lw)     (alloc-seeded-f32 (* rope-d hdim) s-h rng))
    (set! (layer-weights-mla-wuk lw)     (alloc-seeded-f32 (* vdim kv-lora) s-l rng))
    (set! (layer-weights-mla-wuv lw)     (alloc-seeded-f32 (* vdim kv-lora) s-l rng))
    (set! (layer-weights-wo lw)          (alloc-seeded-f32 (* hdim vdim) s-h rng))
    (%alloc-moe-or-dense! lw hdim (max 1 moe-dim) n-exp moe-dim sh-dim s-h s-f rng)
    lw))

(def (make-seeded-ssm-layer hdim ssm-nh ssm-hk ssm-hv conv-k ffn-dim n-exp moe-dim sh-dim rng)
  (let* ((lw    (make-empty-layer-weights +layer-linear-ssm+))
         (dk    (* ssm-nh ssm-hk))
         (dv    (* ssm-nh ssm-hv))
         (dqkv  (+ (* 2 dk) dv))
         (s-h   (/ 0.5 (sqrt (exact->inexact (max 1 hdim)))))
         (s-f   (/ 0.5 (sqrt (exact->inexact (max 1 (if (> n-exp 0) moe-dim ffn-dim)))))))
    (set! (layer-weights-rms-att lw)     (alloc-ones-f32 hdim))
    (set! (layer-weights-rms-ffn lw)     (alloc-ones-f32 hdim))
    (set! (layer-weights-ssm-wqkv lw)    (alloc-seeded-f32 (* dqkv hdim) s-h rng))
    (set! (layer-weights-ssm-wz lw)      (alloc-seeded-f32 (* dv hdim) s-h rng))
    (set! (layer-weights-ssm-wa lw)      (alloc-seeded-f32 (* ssm-nh hdim) s-h rng))
    (set! (layer-weights-ssm-wb lw)      (alloc-seeded-f32 (* ssm-nh hdim) s-h rng))
    (set! (layer-weights-ssm-conv-w lw)  (alloc-seeded-f32 (* dqkv (max 1 conv-k)) 0.25 rng))
    (set! (layer-weights-ssm-a-bias lw)  (alloc-seeded-f32 ssm-nh 0.1 rng))
    (set! (layer-weights-ssm-a-scale lw) (alloc-ones-f32 ssm-nh))
    (set! (layer-weights-ssm-norm-w lw)  (alloc-ones-f32 ssm-hv))
    (set! (layer-weights-wo lw)          (alloc-seeded-f32 (* hdim dv) s-h rng))
    (%alloc-moe-or-dense! lw hdim ffn-dim n-exp moe-dim sh-dim s-h s-f rng)
    lw))

;; ── Slab Layout Recompute (Hybrid SSM & Heterogeneous GQA) ───────────────────

(def (model-recompute-slab-layout! m)
  (let ((sk (model-prop m 'state-kind)))
    (cond
      ((fx= sk +state-ssm-snapshot+)
       (let* ((nl      (model-prop m 'n-layers))
              (ad      (model-prop m 'loop-adapter))
              (alloc-p (if (and ad (> (looped-adapter-max-passes ad) 1))
                         (max 1 (min (looped-adapter-max-passes ad)
                                     (max (looped-adapter-alloc-passes ad)
                                          (looped-adapter-active-passes ad))))
                         1))
              (tslots  (+ nl (if (and ad (> alloc-p 1))
                               (* (- alloc-p 1) (looped-adapter-n-core ad))
                               0)))
              (lkinds  (model-prop m 'layer-kinds))
              (kvdt    (model-kv-dtype m))
              (kv-sb   (kv-slot-bytes (model-prop m 'kv-dim) kvdt))
              (tpb     (model-prop m 'tokens-per-block))
              (ssm-sb  (model-ssm-snapshot-bytes m))
              (dec?    (not (fx= (model-prop m 'ssm-decoupled 0) 0)))
              (kv-offs (make-vector tslots 0))
              (sm-offs (make-vector tslots 0))
              (kv-off  0)
              (sm-off  0))
         (let lp ((s 0))
           (when (fx< s tslots)
             (let* ((phys (if (and ad (>= s (looped-adapter-core-start ad))
                                   (< s (+ (looped-adapter-core-start ad) (* alloc-p (looped-adapter-n-core ad)))))
                            (+ (looped-adapter-core-start ad)
                               (modulo (- s (looped-adapter-core-start ad)) (looped-adapter-n-core ad)))
                            (if (and ad (> alloc-p 1) (>= s (+ (looped-adapter-core-start ad) (* alloc-p (looped-adapter-n-core ad)))))
                              (- s (* (- alloc-p 1) (looped-adapter-n-core ad)))
                              (min (- nl 1) s))))
                    (k    (if (and lkinds (< phys (u8vector-length lkinds)))
                            (u8vector-ref lkinds phys)
                            +layer-attn-gqa+)))
               (if (fx= k +layer-linear-ssm+)
                 (if dec?
                   (begin
                     (vector-set! sm-offs s sm-off)
                     (set! sm-off (align-up-64 (+ sm-off ssm-sb))))
                   (begin
                     (vector-set! kv-offs s kv-off)
                     (set! kv-off (align-up-64 (+ kv-off ssm-sb)))))
                 (begin
                   (vector-set! kv-offs s kv-off)
                   (set! kv-off (align-up-64 (+ kv-off (* tpb kv-sb))))))
               (lp (fx+ s 1)))))
         (let ((slab-b (max 64 kv-off))
               (pool-b (if dec? (max 64 sm-off) 0)))
           (model-set-prop! m 'layer-slab-offsets kv-offs)
           (model-set-prop! m 'layer-ssm-offsets  sm-offs)
           (model-set-prop! m 'hybrid-slab-bytes  slab-b)
           (model-set-prop! m 'ssm-pool-slot-bytes pool-b)
           #t)))
      ((and (fx= sk +state-paged-kv+) (> (model-prop m 'global-head-dim 0) 0))
       (let* ((nl     (model-logical-cache-slots m))
              (kvdt   (model-kv-dtype m))
              (tpb    (model-prop m 'tokens-per-block))
              (nkv    (model-prop m 'n-kv-heads))
              (hd     (model-prop m 'head-dim))
              (ghd    (model-prop m 'global-head-dim))
              (gper   (max 1 (model-prop m 'global-period 4)))
              (offs   (make-vector nl 0))
              (cur    0))
         (let lp ((l 0))
           (when (fx< l nl)
             (let* ((is-glob? (fx= (fxmodulo (fx+ l 1) gper) 0))
                    (lhd      (if is-glob? ghd hd))
                    (sb       (kv-slot-bytes (* nkv lhd) kvdt)))
               (vector-set! offs l cur)
               (set! cur (align-up-64 (+ cur (* tpb sb))))
               (lp (fx+ l 1)))))
         (model-set-prop! m 'layer-slab-offsets offs)
         (model-set-prop! m 'hybrid-slab-bytes (max 64 cur))
         #t))
      (else
       (model-set-prop! m 'hybrid-slab-bytes 0)
       #t))))

;; ── Public Model Constructors ────────────────────────────────────────────────

(def (model-create nl hdim nh nkv ffn-d vsz tpb seed)
  (if (or (<= nl 0) (<= hdim 0) (<= nh 0) (<= nkv 0) (<= ffn-d 0) (<= vsz 0) (<= tpb 0)
          (not (fx= (fxmodulo hdim nh) 0)) (not (fx= (fxmodulo nh nkv) 0)))
    #f
    (let* ((hd    (quotient hdim nh))
           (kv-d  (* nkv hd))
           (rng   (box (if (= seed 0) 1 seed)))
           (s-e   (/ 0.5 (sqrt (exact->inexact hdim))))
           (emb   (alloc-seeded-f32 (* vsz hdim) s-e rng))
           (rmsf  (alloc-ones-f32 hdim))
           (lmh   (alloc-seeded-f32 (* vsz hdim) s-e rng))
           (lvec  (make-vector nl #f)))
      (let lp ((l 0))
        (when (fx< l nl)
          (vector-set! lvec l (make-seeded-dense-layer hdim nh nkv hd ffn-d 0 0 0 0 rng))
          (lp (fx+ l 1))))
      (%make-model-instance DenseGqaModelProto.
        `((n-layers . ,nl) (hidden-dim . ,hdim) (n-heads . ,nh) (n-kv-heads . ,nkv)
          (head-dim . ,hd) (kv-dim . ,kv-d) (ffn-dim . ,ffn-d) (vocab-size . ,vsz)
          (tokens-per-block . ,tpb) (weight-dtype . ,+dtype-f32+)
          (state-kind . ,+state-paged-kv+) (arch-name . "llama") (model-name . "synthetic-gqa")
          (tok-embed . ,emb) (rms-final . ,rmsf) (lm-head . ,lmh) (layers . ,lvec))))))

(def (model-create-mla-moe nl hdim nh kv-lora nope-d rope-d n-exp topk moe-d sh-d vsz tpb seed)
  (if (or (<= nl 0) (<= hdim 0) (<= nh 0) (<= kv-lora 0) (<= nope-d 0) (<= rope-d 0)
          (<= vsz 0) (<= tpb 0) (and (> n-exp 0) (or (<= topk 0) (> topk n-exp) (<= moe-d 0))))
    #f
    (let* ((lat   (+ kv-lora rope-d))
           (hd    (+ nope-d rope-d))
           (rng   (box (if (= seed 0) 1 seed)))
           (s-e   (/ 0.5 (sqrt (exact->inexact hdim))))
           (emb   (alloc-seeded-f32 (* vsz hdim) s-e rng))
           (rmsf  (alloc-ones-f32 hdim))
           (lmh   (alloc-seeded-f32 (* vsz hdim) s-e rng))
           (lvec  (make-vector nl #f)))
      (let lp ((l 0))
        (when (fx< l nl)
          (vector-set! lvec l (make-seeded-mla-layer hdim nh kv-lora nope-d rope-d n-exp moe-d sh-d rng))
          (lp (fx+ l 1))))
      (%make-model-instance MlaMoeModelProto.
        `((n-layers . ,nl) (hidden-dim . ,hdim) (n-heads . ,nh) (n-kv-heads . ,nh)
          (head-dim . ,hd) (kv-dim . ,lat) (ffn-dim . ,(max 1 moe-d)) (vocab-size . ,vsz)
          (tokens-per-block . ,tpb) (weight-dtype . ,+dtype-f32+)
          (state-kind . ,+state-mla-latent+) (arch-name . "mla-moe") (model-name . "synthetic-mla-moe")
          (mla-latent-dim . ,lat) (mla-kv-lora-rank . ,kv-lora)
          (mla-qk-nope-dim . ,nope-d) (mla-qk-rope-dim . ,rope-d)
          (n-routed-experts . ,n-exp) (n-experts-per-tok . ,topk)
          (moe-ffn-dim . ,moe-d) (shared-ffn-dim . ,sh-d) (moe-routing-kind . 0)
          (tok-embed . ,emb) (rms-final . ,rmsf) (lm-head . ,lmh) (layers . ,lvec))))))

(def (model-create-gqa-moe nl hdim nh nkv has-qkn n-exp topk moe-d sh-d vsz tpb seed)
  (if (or (<= nl 0) (<= hdim 0) (<= nh 0) (<= nkv 0) (<= vsz 0) (<= tpb 0)
          (not (fx= (fxmodulo hdim nh) 0)) (not (fx= (fxmodulo nh nkv) 0))
          (and (> n-exp 0) (or (<= topk 0) (> topk n-exp) (<= moe-d 0))))
    #f
    (let* ((hd    (quotient hdim nh))
           (kv-d  (* nkv hd))
           (ffn-d (max 1 moe-d))
           (rng   (box (if (= seed 0) 1 seed)))
           (s-e   (/ 0.5 (sqrt (exact->inexact hdim))))
           (emb   (alloc-seeded-f32 (* vsz hdim) s-e rng))
           (rmsf  (alloc-ones-f32 hdim))
           (lmh   (alloc-seeded-f32 (* vsz hdim) s-e rng))
           (lvec  (make-vector nl #f)))
      (let lp ((l 0))
        (when (fx< l nl)
          (vector-set! lvec l (make-seeded-dense-layer hdim nh nkv hd ffn-d has-qkn n-exp moe-d sh-d rng))
          (lp (fx+ l 1))))
      (%make-model-instance GqaMoeModelProto.
        `((n-layers . ,nl) (hidden-dim . ,hdim) (n-heads . ,nh) (n-kv-heads . ,nkv)
          (head-dim . ,hd) (kv-dim . ,kv-d) (ffn-dim . ,ffn-d) (vocab-size . ,vsz)
          (tokens-per-block . ,tpb) (weight-dtype . ,+dtype-f32+)
          (state-kind . ,+state-paged-kv+) (arch-name . "gqa-moe") (model-name . "synthetic-gqa-moe")
          (has-qk-norm . ,(if (> has-qkn 0) 1 0))
          (n-routed-experts . ,n-exp) (n-experts-per-tok . ,topk)
          (moe-ffn-dim . ,moe-d) (shared-ffn-dim . ,sh-d) (moe-routing-kind . 0)
          (tok-embed . ,emb) (rms-final . ,rmsf) (lm-head . ,lmh) (layers . ,lvec))))))

(def (%parse-layer-schedule nl sched)
  (let ((s (if (and (string? sched) (> (string-length sched) 0)) sched "SSSG")))
    (let ((slen (string-length s)))
      (let chk ((j 0))
        (cond
          ((fx>= j slen)
           (let ((u (make-u8vector nl +layer-attn-gqa+)))
             (let lp ((i 0) (n-ssm 0) (n-att 0))
               (if (fx>= i nl)
                 (if (fx> n-ssm 0) (values u n-ssm n-att) (values #f 0 0))
                 (let* ((ch (char-upcase (string-ref s (fxmodulo i slen))))
                        (k  (if (or (char=? ch #\S) (char=? ch #\L) (char=? ch #\D))
                              +layer-linear-ssm+
                              +layer-attn-gqa+)))
                   (u8vector-set! u i k)
                   (lp (fx+ i 1)
                       (if (fx= k +layer-linear-ssm+) (fx+ n-ssm 1) n-ssm)
                       (if (fx= k +layer-attn-gqa+)   (fx+ n-att 1) n-att)))))))
          (else
           (let ((ch (char-upcase (string-ref s j))))
             (if (or (char=? ch #\S) (char=? ch #\L) (char=? ch #\D)
                     (char=? ch #\A) (char=? ch #\G))
               (chk (fx+ j 1))
               (values #f 0 0)))))))))

(def (model-create-hybrid-ssm nl hdim nh nkv has-qkn ssm-nh ssm-hk ssm-hv conv-k sched
                              n-exp topk moe-d sh-d vsz tpb seed)
  (if (or (<= nl 0) (<= hdim 0) (<= nh 0) (<= nkv 0) (<= ssm-nh 0) (<= ssm-hk 0) (<= ssm-hv 0)
          (<= vsz 0) (<= tpb 0) (not (fx= (fxmodulo hdim nh) 0)) (not (fx= (fxmodulo nh nkv) 0))
          (and (> n-exp 0) (or (<= topk 0) (> topk n-exp) (<= moe-d 0))))
    #f
    (let-values (((lkinds n-ssm n-att) (%parse-layer-schedule nl sched)))
      (if (not lkinds)
        #f
        (let* ((hd    (quotient hdim nh))
             (kv-d  (* nkv hd))
             (ffn-d (max 1 (if (> moe-d 0) moe-d (* hdim 2))))
             (rng   (box (if (= seed 0) 1 seed)))
             (s-e   (/ 0.5 (sqrt (exact->inexact hdim))))
             (emb   (alloc-seeded-f32 (* vsz hdim) s-e rng))
             (rmsf  (alloc-ones-f32 hdim))
             (lmh   (alloc-seeded-f32 (* vsz hdim) s-e rng))
             (lvec  (make-vector nl #f)))
        (let lp ((l 0))
          (when (fx< l nl)
            (vector-set! lvec l
              (if (fx= (u8vector-ref lkinds l) +layer-linear-ssm+)
                (make-seeded-ssm-layer hdim ssm-nh ssm-hk ssm-hv (max 1 conv-k) ffn-d n-exp moe-d sh-d rng)
                (make-seeded-dense-layer hdim nh nkv hd ffn-d has-qkn n-exp moe-d sh-d rng)))
            (lp (fx+ l 1))))
        (let ((m (%make-model-instance HybridSsmModelProto.
                   `((n-layers . ,nl) (hidden-dim . ,hdim) (n-heads . ,nh) (n-kv-heads . ,nkv)
                     (head-dim . ,hd) (kv-dim . ,kv-d) (ffn-dim . ,ffn-d) (vocab-size . ,vsz)
                     (tokens-per-block . ,tpb) (weight-dtype . ,+dtype-f32+)
                     (state-kind . ,+state-ssm-snapshot+) (arch-name . "qwen3next")
                     (model-name . "synthetic-hybrid-ssm")
                     (has-qk-norm . ,(if (> has-qkn 0) 1 0))
                     (ssm-n-heads . ,ssm-nh) (ssm-n-k-heads . ,ssm-nh)
                     (ssm-head-k-dim . ,ssm-hk) (ssm-head-v-dim . ,ssm-hv)
                     (ssm-conv-kernel . ,(max 1 conv-k))
                     (ssm-n-layers . ,n-ssm) (attn-n-layers . ,n-att)
                     (layer-kinds . ,lkinds)
                     (ssm-state-mode . 0) (ssm-decoupled . 0)
                     (n-routed-experts . ,n-exp) (n-experts-per-tok . ,topk)
                     (moe-ffn-dim . ,moe-d) (shared-ffn-dim . ,sh-d) (moe-routing-kind . 0)
                     (tok-embed . ,emb) (rms-final . ,rmsf) (lm-head . ,lmh) (layers . ,lvec)))))
          (model-recompute-slab-layout! m)
          m))))))

;; ── Property Getters & Mutators ──────────────────────────────────────────────

(def (model-kv-dtype m)
  (if (not (model-instance? m))
    +dtype-f32+
    ((.get m resolved-kv-dtype) m)))

(def (model-kv-block-bytes m)
  (if (not (model-instance? m))
    0
    ((.get m compute-kv-block-bytes) m)))

(def (model-set-kv-dtype! m kvdt)
  (if (not (model-instance? m))
    -1
    (let ((sk (model-prop m 'state-kind)))
      (cond
        ((< kvdt 0)
         (model-set-prop! m 'kv-dtype #f)
         (model-recompute-slab-layout! m) 0)
        ((or (fx= kvdt +dtype-f32+) (fx= kvdt +dtype-f16+))
         (model-set-prop! m 'kv-dtype kvdt)
         (model-recompute-slab-layout! m) 0)
        ((fx= kvdt +dtype-q8-0+)
         (let ((ok? (cond
                      ((fx= sk +state-mla-latent+)
                       (let ((ld (model-prop m 'mla-latent-dim 0)))
                         (and (> ld 0) (fx= (fxmodulo ld 32) 0))))
                      ((fx= sk +state-ssm-snapshot+)
                       (or (<= (model-prop m 'attn-n-layers 0) 0)
                           (and (fx= (fxmodulo (model-prop m 'head-dim 0) 32) 0)
                                (fx= (fxmodulo (model-prop m 'kv-dim 0) 32) 0))))
                      (else
                       (and (fx= (fxmodulo (model-prop m 'head-dim 0) 32) 0)
                            (fx= (fxmodulo (model-prop m 'kv-dim 0) 32) 0))))))
           (if (not ok?)
             -1
             (begin
               (model-set-prop! m 'kv-dtype +dtype-q8-0+)
               (model-recompute-slab-layout! m)
               0))))
        (else -1)))))

(def (model-mla-latent-dim m)         (model-prop m 'mla-latent-dim 0))
(def (model-mla-sparse-topk-blocks m) (model-prop m 'mla-sparse-topk-blocks 0))
(def (model-set-mla-sparse-topk-blocks! m k)
  (if (or (not (model-instance? m)) (fx= k 1)) -1
    (begin (model-set-prop! m 'mla-sparse-topk-blocks k) 0)))

(def (model-moe-routing-kind m) (model-prop m 'moe-routing-kind 0))
(def (model-set-moe-routing-kind! m k)
  (if (or (not (model-instance? m)) (and (not (fx= k 0)) (not (fx= k 1)))) -1
    (begin (model-set-prop! m 'moe-routing-kind k) 0)))

(def (model-n-routed-experts m)   (model-prop m 'n-routed-experts 0))
(def (model-n-experts-per-tok m)  (model-prop m 'n-experts-per-tok 0))
(def (model-tokens-per-block m)   (model-prop m 'tokens-per-block 0))
(def (model-n-layers m)           (model-prop m 'n-layers 0))
(def (model-hidden-dim m)         (model-prop m 'hidden-dim 0))
(def (model-head-dim m)           (model-prop m 'head-dim 0))
(def (model-vocab-size m)         (model-prop m 'vocab-size 0))
(def (model-weight-dtype m)       (model-prop m 'weight-dtype 0))
(def (model-state-kind m)         (model-prop m 'state-kind 0))
(def (model-has-qk-norm m)        (model-prop m 'has-qk-norm 0))
(def (model-arch-name m)          (model-prop m 'arch-name "unknown"))
(def (model-name m)               (model-prop m 'model-name "unknown"))
(def (model-ffn-act-kind m)       (model-prop m 'ffn-act-kind 0))
(def (model-set-ffn-act-kind! m k)
  (if (or (not (model-instance? m)) (and (not (fx= k 0)) (not (fx= k 1)))) -1
    (begin (model-set-prop! m 'ffn-act-kind k) 0)))

(def (model-sliding-window m)     (model-prop m 'sliding-window 0))
(def (model-global-head-dim m)    (model-prop m 'global-head-dim 0))
(def (model-attention-k-eq-v m)   (model-prop m 'attention-k-eq-v 0))

(def (model-configure-attn-geometry! m sw ghd k-eq-v g-theta g-rope-d g-per)
  (if (not (model-instance? m)) -1
    (begin
      (model-set-prop! m 'sliding-window sw) (model-set-prop! m 'global-head-dim ghd)
      (model-set-prop! m 'attention-k-eq-v (if (> k-eq-v 0) 1 0))
      (when (> g-theta 0.0) (model-set-prop! m 'global-rope-theta (exact->inexact g-theta)))
      (model-set-prop! m 'global-rope-dim g-rope-d)
      (model-set-prop! m 'global-period (if (> g-per 0) g-per 4))
      (model-recompute-slab-layout! m) 0)))

(def (%mk-norm-vec dim seed-non-unit rng)
  (if (> seed-non-unit 0)
    (let ((v (alloc-ones-f32 dim)) (d (alloc-seeded-f32 dim 0.08 rng)))
      (let j ((i 0)) (when (fx< i dim) (f32vector-set! v i (fl+ 1.0 (f32vector-ref d i))) (j (fx+ i 1)))) v)
    (alloc-ones-f32 dim)))

(def (model-enable-sandwich-norms! m seed-non-unit)
  (if (not (model-instance? m)) -1
    (let ((lvec (model-prop m 'layers)) (hdim (model-prop m 'hidden-dim))
          (hd (model-prop m 'head-dim)) (rng (box (if (> seed-non-unit 0) seed-non-unit 1337))))
      (when lvec
        (let lp ((l 0))
          (when (fx< l (vector-length lvec))
            (let ((lw (vector-ref lvec l)))
              (set! (layer-weights-post-attn-norm lw) (%mk-norm-vec hdim seed-non-unit rng))
              (set! (layer-weights-post-ffn-norm lw)  (%mk-norm-vec hdim seed-non-unit rng))
              (set! (layer-weights-v-norm lw) (alloc-ones-f32 hd))
              (lp (fx+ l 1))))))
      (model-set-prop! m 'sandwich-norms 1) 0)))

(def (model-set-scalar-controls! m emb-sc attn-cap final-cap)
  (if (not (model-instance? m)) -1
    (begin
      (model-set-prop! m 'embed-scale         (if (> emb-sc 0.0) (exact->inexact emb-sc) 1.0))
      (model-set-prop! m 'attn-logit-softcap  (max 0.0 (exact->inexact attn-cap)))
      (model-set-prop! m 'final-logit-softcap (max 0.0 (exact->inexact final-cap))) 0)))

(def (model-embed-scale m)         (model-prop m 'embed-scale 1.0))
(def (model-attn-logit-softcap m)  (model-prop m 'attn-logit-softcap 0.0))
(def (model-final-logit-softcap m) (model-prop m 'final-logit-softcap 0.0))

(def (model-layer-kind m lidx)
  (let ((lk (and (model-instance? m) (>= lidx 0) (< lidx (model-prop m 'n-layers 0)) (model-prop m 'layer-kinds #f))))
    (if (and lk (< lidx (u8vector-length lk))) (u8vector-ref lk lidx) +layer-attn-gqa+)))

(def (model-ssm-n-heads m)         (model-prop m 'ssm-n-heads 0))
(def (model-ssm-head-k-dim m)      (model-prop m 'ssm-head-k-dim 0))
(def (model-ssm-head-v-dim m)      (model-prop m 'ssm-head-v-dim 0))
(def (model-ssm-conv-kernel m)     (model-prop m 'ssm-conv-kernel 0))
(def (model-ssm-n-layers m)        (model-prop m 'ssm-n-layers 0))
(def (model-ssm-pool-slot-bytes m) (model-prop m 'ssm-pool-slot-bytes 0))
(def (model-ssm-state-mode m)      (model-prop m 'ssm-state-mode 0))
(def (model-ssm-decoupled m)       (model-prop m 'ssm-decoupled 0))
(def (model-weight-mem-mode m)     (model-prop m 'weight-mem-mode 0))
(def (model-mmap-bytes m)          (model-prop m 'mmap-bytes 0))

(def (model-ssm-snapshot-bytes m)
  (if (or (not (model-instance? m)) (not (fx= (model-prop m 'state-kind) +state-ssm-snapshot+))) 0
    (ssm-snapshot-bytes-calc (model-prop m 'ssm-n-k-heads (model-prop m 'ssm-n-heads 0))
      (model-prop m 'ssm-n-heads 0) (model-prop m 'ssm-head-k-dim 0)
      (model-prop m 'ssm-head-v-dim 0) (model-prop m 'ssm-conv-kernel 0) (model-prop m 'ssm-state-mode 0))))

(def (model-set-ssm-pool-config! m state-mode decoupled)
  (if (or (not (model-instance? m)) (> state-mode 2) (> decoupled 1)) -1
    (begin (model-set-prop! m 'ssm-state-mode state-mode) (model-set-prop! m 'ssm-decoupled decoupled)
           (model-recompute-slab-layout! m) 0)))

(def (model-set-weight-mem-mode! m mode)
  (if (or (not (model-instance? m)) (> mode 3)) -1 (begin (model-set-prop! m 'weight-mem-mode mode) 0)))

(def (model-logical-cache-slots m)
  (if (not (model-instance? m)) 0
    (let ((nl (model-prop m 'n-layers 0)) (ad (model-prop m 'loop-adapter #f)))
      (if (and ad (> (looped-adapter-alloc-passes ad) 1))
        (+ nl (* (- (looped-adapter-alloc-passes ad) 1) (looped-adapter-n-core ad))) nl))))

(def (model-loop-passes m)     (let ((ad (model-prop m 'loop-adapter #f))) (if ad (looped-adapter-active-passes ad) 1)))
(def (model-loop-max-passes m) (let ((ad (model-prop m 'loop-adapter #f))) (if ad (looped-adapter-max-passes ad) 1)))
(def (model-loop-core-start m) (let ((ad (model-prop m 'loop-adapter #f))) (if ad (looped-adapter-core-start ad) 0)))
(def (model-loop-core-end m)   (let ((ad (model-prop m 'loop-adapter #f))) (if ad (looped-adapter-core-end ad) (model-prop m 'n-layers 0))))

(def (model-set-loop-passes! m passes)
  (if (not (model-instance? m)) -1
    (let ((ad (model-prop m 'loop-adapter #f)))
      (cond ((not ad) (if (fx= passes 1) 0 -1))
            ((or (< passes 1) (> passes (looped-adapter-max-passes ad))) -1)
            (else (set! (looped-adapter-active-passes ad) passes) 0)))))

(def (model-attach-synthetic-looped-adapter! m cs ce max-p act-p er mr lr lalpha coda omega zero-init seed)
  (if (or (not (model-instance? m)) (< cs 0) (<= ce cs) (> ce (model-prop m 'n-layers 0))
          (< max-p 1) (< act-p 1) (> act-p max-p)) -1
    (let* ((hdim (model-prop m 'hidden-dim 64)) (ncore (- ce cs))
           (rng (box (if (= seed 0) 777 seed))) (zero? (not (fx= zero-init 0)))
           (gsc (if zero? 0.0 0.15))
           (eproj (if zero? (make-f32vector hdim 0.0) (alloc-seeded-f32 hdim 0.05 rng)))
           (mproj (if zero? (make-f32vector hdim 0.0) (alloc-seeded-f32 hdim 0.05 rng)))
           (zcb (* (+ (* 2 hdim) (* ncore (max 1 lr) hdim)) 4))
           (ad (make-looped-adapter cs ce ncore max-p act-p max-p er mr lr
                                    (exact->inexact lalpha) coda (exact->inexact omega) zero? zcb gsc eproj mproj)))
      (model-set-prop! m 'loop-adapter ad) (model-recompute-slab-layout! m) 1)))

(def (model-load-looped-adapter! m path cs ce max-p act-p lalpha coda omega)
  (if (or (not (model-instance? m)) (not (string? path)) (not (file-exists? path))) -1
    (model-attach-synthetic-looped-adapter! m cs ce max-p act-p 8 8 8 lalpha coda omega 0 9001)))
