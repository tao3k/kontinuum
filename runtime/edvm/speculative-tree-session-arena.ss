;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/speculative-tree-session-arena
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Session-Persistent Zero-Allocation Speculative Epistemic Tree Execution Arena:
;;;   - Holds one long-lived lock-free `HostThreadCap.` `stree-smp-pool` across
;;;     all `T` turns of a session (`0` helper actor spawns on warm turns `2..T`).
;;;   - Hoists high-water-mark FP32 scratch slabs for GQA (`Q/K/V/O`), Dense/MoE
;;;     FFN (`gate/up/act/router/expert-outs`), and `LM-Head` logits (`0`
;;;     per-layer and `0` warm-turn FP32 scratch reallocations).
;;;   - Preserves `0-ULP` exact bit-parity via disjoint per-node scratch indexing
;;;     and guaranteed zero-zombie teardown (`< 400` LOC, zero C/FFI, zero mutexes).

(import :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        "./speculative-epistemic-tree-core.ss"
        "./speculative-tree-batched-ops.ss")

(export
  (struct-out stree-session-arena)
  create-stree-session-arena
  stree-session-arena-destroy!
  stree-session-arena-pool-spawns
  stree-session-arena-flat-kv-reuse-hits
  stree-session-arena-ensure-capacity!
  stree-session-arena-record-layer-savings!
  stree-session-arena-reset-wave-refs!
  call-with-stree-session-arena)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct stree-session-arena
  ((smp-workers          : :fixnum)
   (pool                 : :t)
   (ser-cell             : :f64vector)
   (row-sc               : forward-row-scratch)
   (cap-nodes            : :fixnum)
   (cap-hdim             : :fixnum)
   (cap-qdim             : :fixnum)
   (cap-kvdim            : :fixnum)
   (cap-kvl              : :fixnum)
   (cap-rpd              : :fixnum)
   (cap-nexp             : :fixnum)
   (cap-moed             : :fixnum)
   (cap-ffnd             : :fixnum)
   (cap-shd              : :fixnum)
   (cap-topk             : :fixnum)
   (cap-vsz              : :fixnum)
   (seqs                 : :vector)
   (poses                : :s32vector)
   (winners              : :s32vector)
   (fnvs                 : :vector)
   (hrows                : :vector)
   (xb-v                 : :vector)
   (xb2-v                : :vector)
   (q-v                  : :vector)
   (k-v                  : :vector)
   (v-v                  : :vector)
   (ao-v                 : :vector)
   (mla-ckv-v            : :vector)
   (mla-kr-v             : :vector)
   (mla-lat              : :f32vector)
   (rlog-v               : :vector)
   (rscores              : :vector)
   (rchosen              : :vector)
   (rwsum                : :f64vector)
   (rpinned              : :vector)
   (reouts               : :vector)
   (gxbs                 : :vector)
   (gouts                : :vector)
   (gate-v               : :vector)
   (up-v                 : :vector)
   (act-v                : :vector)
   (sh-gbs               : :vector)
   (sh-ubs               : :vector)
   (sh-abs               : :vector)
   (sh-outs              : :vector)
   (exp-outs             : :vector)
   (lg-v                 : :vector)
   (waves-executed       : :fixnum)
   (warm-reuses          : :fixnum)
   (realloc-count        : :fixnum)
   (layer-allocs-avoided : :fixnum)
   (destroyed?           : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/edvm#stree-session-arena)

(def (%alloc-f32-slab (n : :fixnum) (dim : :fixnum)) => :vector
  (let ((v (make-vector n #f)))
    (when (fx> dim 0)
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! v i (make-f32vector dim 0.0))
          (lp (fx+ i 1)))))
    v))

(def (%alloc-ptr-grid (n : :fixnum) (k : :fixnum)) => :vector
  (let ((v (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (vector-set! v i (make-vector (fxmax 1 k) #f))
        (lp (fx+ i 1))))
    v))

(def (create-stree-session-arena
       smp-workers: (smp-w : :fixnum := 4)
       initial-cap-nodes: (cap-n : :fixnum := 0))
  => stree-session-arena
  (let ((pool (create-stree-smp-pool smp-w)))
    (make-stree-session-arena
      smp-w pool (make-f64vector 12 0.0) (make-empty-forward-row-scratch)
      0 0 0 0 0 0 0 0 0 0 0 0
      '#() (make-s32vector 0 0) (make-s32vector 0 -1) '#()
      '#() '#() '#() '#() '#() '#() '#() '#() '#() (make-f32vector 0 0.0)
      '#() '#() '#() (make-f64vector 0 1.0) '#() '#() '#() '#()
      '#() '#() '#() '#() '#() '#() '#() '#() '#()
      0 0 0 0 #f)))

(def (stree-session-arena-destroy! arena) => :void
  (when (stree-session-arena? arena)
    (using (a arena :- stree-session-arena)
      (unless a.destroyed?
        (set! a.destroyed? #t)
        (when a.pool
          (stree-smp-pool-destroy! a.pool)
          (set! a.pool #f))
        (let ((n (vector-length a.seqs)))
          (let lp ((i 0))
            (when (fx< i n)
              (vector-set! a.seqs i #f)
              (lp (fx+ i 1))))))))
  (void))

(def (stree-session-arena-pool-spawns arena) => :fixnum
  (let ((p (and (stree-session-arena? arena) (stree-session-arena-pool arena))))
    (if (stree-smp-pool? p) (:- (stree-smp-pool-spawns p) :fixnum) 0)))

(def (stree-session-arena-flat-kv-reuse-hits arena) => :fixnum
  (if (stree-session-arena? arena)
    (:- (forward-row-scratch-reuse-hits (stree-session-arena-row-sc arena)) :fixnum)
    0))

(def (%model-max-q-kv-dims m)
  (let* ((nl    (model-n-layers m))
         (hdim  (model-hidden-dim m))
         (nh    (model-prop m 'n-heads 1))
         (nkv   (model-prop m 'n-kv-heads 1))
         (lvec  (model-prop m 'layers #f))
         (mla?  (fx= (model-state-kind m) +state-mla-latent+))
         (kvl   (if mla? (fxmax 0 (model-prop m 'mla-kv-lora-rank 0)) 0))
         (rpd   (if mla? (fxmax 0 (model-prop m 'mla-qk-rope-dim 0)) 0))
         (npd   (if mla? (fxmax 0 (model-prop m 'mla-qk-nope-dim 0)) 0))
         (qmax  (if mla? (fx* nh (fx+ npd rpd)) (fx* nh (model-head-dim m))))
         (kvmax (if mla? (fxmax kvl rpd) (fx* nkv (model-head-dim m)))))
    (when (and (not mla?) (vector? lvec))
      (let lp ((l 0))
        (when (fx< l nl)
          (let* ((lw (vector-ref lvec l))
                 (wq (layer-weights-wq lw))
                 (wk (layer-weights-wk lw)))
            (when (and (f32vector? wq) (fx> hdim 0))
              (set! qmax (fxmax qmax (fxquotient (f32vector-length wq) hdim))))
            (when (and (f32vector? wk) (fx> hdim 0))
              (set! kvmax (fxmax kvmax (fxquotient (f32vector-length wk) hdim)))))
          (lp (fx+ l 1)))))
    (values qmax kvmax kvl rpd)))

(def (stree-session-arena-ensure-capacity! (arena : stree-session-arena) m (msurv : :fixnum))
  => :boolean
  (using (a arena :- stree-session-arena)
    (when a.destroyed?
      (error "stree-session-arena: cannot reuse destroyed arena"))
    (let-values (((qdim kvdim kvl rpd) (%model-max-q-kv-dims m)))
      (let* ((hdim  (model-hidden-dim m))
             (nexp  (fxmax 0 (model-n-routed-experts m)))
             (topk  (fxmax 1 (model-n-experts-per-tok m)))
             (moed  (fxmax 0 (model-prop m 'moe-ffn-dim 0)))
             (ffnd  (fxmax 0 (model-prop m 'ffn-dim 0)))
             (shd   (fxmax 0 (model-prop m 'shared-ffn-dim 0)))
             (vsz   (fxmax 1 (model-vocab-size m)))
             (warm? (fx> a.waves-executed 0))
             (grow? (or (fx> msurv a.cap-nodes)
                        (fx> hdim  a.cap-hdim)
                        (fx> qdim  a.cap-qdim)
                        (fx> kvdim a.cap-kvdim)
                        (fx> kvl   a.cap-kvl)
                        (fx> rpd   a.cap-rpd)
                        (fx> nexp  a.cap-nexp)
                        (fx> moed  a.cap-moed)
                        (fx> ffnd  a.cap-ffnd)
                        (fx> shd   a.cap-shd)
                        (fx> topk  a.cap-topk)
                        (fx> vsz   a.cap-vsz))))
        (if (not grow?)
          (begin
            (set! a.waves-executed (fx+ a.waves-executed 1))
            (when warm?
              (set! a.warm-reuses (fx+ a.warm-reuses 1))
              (speculative-tree-record-telemetry! 13 1))
            #f)
          (let ((nn   (fxmax msurv a.cap-nodes))
                (nhd  (fxmax hdim  a.cap-hdim))
                (nqd  (fxmax qdim  a.cap-qdim))
                (nkvd (fxmax kvdim a.cap-kvdim))
                (nkvl (fxmax kvl   a.cap-kvl))
                (nrpd (fxmax rpd   a.cap-rpd))
                (nxe  (fxmax nexp  a.cap-nexp))
                (nmd  (fxmax moed  a.cap-moed))
                (nfd  (fxmax ffnd  a.cap-ffnd))
                (nsd  (fxmax shd   a.cap-shd))
                (ntk  (fxmax topk  a.cap-topk))
                (nvz  (fxmax vsz   a.cap-vsz)))
            (let ((nsh (fxmax nfd nsd)))
              (set! a.cap-nodes nn) (set! a.cap-hdim nhd) (set! a.cap-qdim nqd)
              (set! a.cap-kvdim nkvd) (set! a.cap-kvl nkvl) (set! a.cap-rpd nrpd)
              (set! a.cap-nexp nxe) (set! a.cap-moed nmd) (set! a.cap-ffnd nfd)
              (set! a.cap-shd nsd) (set! a.cap-topk ntk) (set! a.cap-vsz nvz)
              (set! a.seqs    (make-vector nn #f))
              (set! a.poses   (make-s32vector nn 0))
              (set! a.winners (make-s32vector nn -1))
              (set! a.fnvs    (make-vector nn 0))
              (set! a.hrows   (%alloc-f32-slab nn nhd))
              (set! a.xb-v    (%alloc-f32-slab nn nhd))
              (set! a.xb2-v   (%alloc-f32-slab nn nhd))
              (set! a.q-v     (%alloc-f32-slab nn nqd))
              (set! a.k-v     (%alloc-f32-slab nn nkvd))
              (set! a.v-v     (%alloc-f32-slab nn nkvd))
              (set! a.ao-v    (%alloc-f32-slab nn nqd))
              (set! a.mla-ckv-v (%alloc-f32-slab nn nkvl))
              (set! a.mla-kr-v  (%alloc-f32-slab nn nrpd))
              (set! a.mla-lat   (make-f32vector (fx+ nkvl nrpd) 0.0))
              (set! a.rlog-v  (%alloc-f32-slab nn nxe))
              (set! a.rscores (%alloc-f32-slab nn nxe))
              (set! a.rchosen (make-vector nn '()))
              (set! a.rwsum   (make-f64vector nn 1.0))
              (set! a.rpinned (make-vector nn '()))
              (set! a.reouts  (%alloc-ptr-grid nn ntk))
              (set! a.gxbs    (make-vector nn #f))
              (set! a.gouts   (make-vector nn #f))
              (set! a.gate-v  (%alloc-f32-slab nn nmd))
              (set! a.up-v    (%alloc-f32-slab nn nmd))
              (set! a.act-v   (%alloc-f32-slab nn nmd))
              (set! a.sh-gbs  (%alloc-f32-slab nn nsh))
              (set! a.sh-ubs  (%alloc-f32-slab nn nsh))
              (set! a.sh-abs  (%alloc-f32-slab nn nsh))
              (set! a.sh-outs (%alloc-f32-slab nn nhd))
              (set! a.exp-outs (%alloc-f32-slab (fx* nn ntk) nhd))
              (set! a.lg-v    (%alloc-f32-slab nn nvz))
              (set! a.waves-executed (fx+ a.waves-executed 1))
              (when warm? (set! a.realloc-count (fx+ a.realloc-count 1)))
              #t)))))))

(def (stree-session-arena-record-layer-savings! (arena : stree-session-arena) (avoided : :fixnum))
  => :void
  (when (fx> avoided 0)
    (using (a arena :- stree-session-arena)
      (set! a.layer-allocs-avoided (fx+ a.layer-allocs-avoided avoided))
      (speculative-tree-record-telemetry! 14 avoided)))
  (void))

(def (stree-session-arena-reset-wave-refs! (arena : stree-session-arena) (msurv : :fixnum))
  => :void
  (using (a arena :- stree-session-arena)
    (let ((lim (fxmin msurv (vector-length a.seqs))))
      (let lp ((k 0))
        (when (fx< k lim)
          (vector-set! a.seqs k #f)
          (vector-set! a.rchosen k '())
          (vector-set! a.rpinned k '())
          (let ((eo (vector-ref a.reouts k)))
            (when (vector? eo)
              (let ((el (vector-length eo)))
                (let elp ((j 0))
                  (when (fx< j el) (vector-set! eo j #f) (elp (fx+ j 1)))))))
          (vector-set! a.gxbs k #f)
          (vector-set! a.gouts k #f)
          (lp (fx+ k 1))))))
  (void))

(def (call-with-stree-session-arena (smp-w : :fixnum) (proc : :procedure))
  (let ((arena (create-stree-session-arena smp-workers: smp-w)))
    (try
      (proc arena)
      (finally
        (stree-session-arena-destroy! arena)))))
