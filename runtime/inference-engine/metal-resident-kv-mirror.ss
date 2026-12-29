;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `emmu-slab-arena`-Coherent GPU-Resident KV Mirror (`WM-2`,
;;; `runtime/inference-engine/metal-resident-kv-mirror.ss`).
;;;
;;; Maintains per-`(ctx, seq)` Metal UMA KV buffers with block-signature coherence,
;;; automatic prefix hydration from `emmu-slab-arena` on cold/forked/reclaimed
;;; sequences, lazy GC of released `emmu-seq` handles, and zero-extra-CB UMA
;;; write-through sync back to `emmu-slab-arena` after `1-CB` completion.
;;; Strictly `< 200` LOC, zero OS mutexes, `CSRC_DIFF = 0`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor)

(export metal-resident-kv-ensure-seq!
        metal-resident-kv-sync-to-arena!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%kv-next-cap (need : :fixnum)) => :fixnum
  (let lp ((c 64)) (if (fx>= c need) c (lp (fx* c 2)))))

(def (%kv-seq-released? seq) => :boolean
  (and (emmu-seq? seq)
       (fx= (atomic-fxbox-ref (:- (emmu-seq-released-b seq) AtomicFxBox) (memory-order acquire)) 1)))

(def (%kv-seq-block-sig seq)
  (if (not (emmu-seq? seq)) #f
    (let ((nb (emmu-seq-block-count seq)) (pb (emmu-seq-prefix-blocks seq)))
      (vector nb pb (if (fx> nb 0) (emmu-seq-block-at seq (fx- nb 1)) -1)))))

(def (%kv-sweep-released! ctx dev) => :void
  (let ((kt (metal-resident-ctx-kv-tbl ctx)))
    (when (fx> (hash-length kt) 16)
      (let ((dead '()))
        (hash-for-each (lambda (s _e) (when (%kv-seq-released? s) (set! dead (cons s dead)))) kt)
        (for-each (lambda (s)
                    (let ((ent (hash-get kt s)))
                      (when (vector? ent)
                        (metal-resident-retire-buf! dev (vector-ref ent 0))
                        (metal-resident-retire-buf! dev (vector-ref ent 1)))
                      (hash-remove! kt s)))
                  dead))))
  (void))

;; Hydrate `[t-start .. t-end)` across `sl-s .. sl-e` from `emmu-slab-arena` into `(bk-buf, bv-buf)`.
(def (%kv-hydrate-range! dev model seq bk-buf bv-buf (cap-pos : :fixnum)
                         (sl-s : :fixnum) (sl-e : :fixnum) (max-kv : :fixnum)
                         (t-start : :fixnum) (t-end : :fixnum) ser-sc) => :void
  (when (and (emmu-seq? seq) (fx< t-start t-end))
    (let* ((arena (emmu-seq-arena seq))
           (tpb   (fxmax 1 (model-tokens-per-block model)))
           (kvdt  (model-kv-dtype model))
           (hdim  (model-hidden-dim model))
           (lvec  (model-prop model 'layers))
           (bpb   (and arena (emmu-slab-arena-bytes-per-block arena)))
           (buf   (and bpb (forward-row-scratch-ensure-blk! ser-sc bpb)))
           (k-tmp (make-f32vector max-kv 0.0))
           (v-tmp (make-f32vector max-kv 0.0))
           (cur-bi -1))
      (when (and arena buf)
        (let tlp ((t t-start))
          (when (fx< t t-end)
            (let* ((bi (fxquotient t tpb)) (si (fxmodulo t tpb))
                   (bid (if (fx< bi (emmu-seq-block-count seq)) (emmu-seq-block-at seq bi) -1)))
              (when (fx>= bid 0)
                (unless (fx= bi cur-bi)
                  (emmu-slab-read-bytes! arena bid buf 0 bpb)
                  (set! cur-bi bi))
                (let llp ((l sl-s))
                  (when (fx< l sl-e)
                    (let* ((lw (vector-ref lvec l))
                           (kvd (fxquotient (f32vector-length (layer-weights-wk lw)) hdim))
                           (sb (kv-slot-bytes kvd kvdt)) (hb (fxquotient sb 2))
                           (off (fx+ (forward-layer-kv-offset model l) (fx* si sb)))
                           (g-off (fx* (fx+ (fx* l cap-pos max-kv) (fx* t kvd)) 4)))
                      (when (fx<= (fx+ off sb) bpb)
                        (forward-decode-vec-into! buf off k-tmp 0 kvd kvdt)
                        (forward-decode-vec-into! buf (fx+ off hb) v-tmp 0 kvd kvdt)
                        (blind-gpu-dev-write-buf! dev bk-buf g-off k-tmp (fx* kvd 4))
                        (blind-gpu-dev-write-buf! dev bv-buf g-off v-tmp (fx* kvd 4))))
                    (llp (fx+ l 1))))))
            (tlp (fx+ t 1)))))))
  (void))

;; Ensure per-sequence GPU KV mirror `#(bk bv cap-pos nl max-kv valid-len bsig)` is
;; allocated, sized for `max-pos + 1`, and hydrated through `min-pos`.
(def (metal-resident-kv-ensure-seq! ctx dev model seq (min-pos : :fixnum) (max-pos : :fixnum)
                                    (nl-phys : :fixnum) (sl-s : :fixnum) (sl-e : :fixnum)
                                    (max-kv : :fixnum) ser-sc)
  (%kv-sweep-released! ctx dev)
  (let* ((kt    (metal-resident-ctx-kv-tbl ctx))
         (need  (fx+ max-pos 1))
         (hit   (hash-get kt seq))
         (bsig  (%kv-seq-block-sig seq))
         (same-shape? (and (vector? hit)
                           (fx= (vector-ref hit 3) nl-phys)
                           (fx= (vector-ref hit 4) max-kv)))
         (need-alloc? (or (not same-shape?) (fx< (vector-ref hit 2) need)))
         (ent
           (if (not need-alloc?) hit
             (let* ((ncap (%kv-next-cap need))
                    (nb   (fx* nl-phys ncap max-kv 4))
                    (nbk  (blind-gpu-dev-alloc-buf! dev nb 0))
                    (nbv  (if (fx>= nbk 0) (blind-gpu-dev-alloc-buf! dev nb 0) -1)))
               (if (or (fx< nbk 0) (fx< nbv 0))
                 (begin (when (fx>= nbk 0) (metal-resident-retire-buf! dev nbk)) #f)
                 (begin
                   (when (vector? hit)
                     (metal-resident-retire-buf! dev (vector-ref hit 0))
                     (metal-resident-retire-buf! dev (vector-ref hit 1)))
                   (let ((ne (vector nbk nbv ncap nl-phys max-kv 0 #f)))
                     (hash-put! kt seq ne) ne)))))))
    (if (not ent)
      (values #f #f #f)
      (let* ((vlen (vector-ref ent 5))
             (sig-ok? (and (not need-alloc?) (equal? (vector-ref ent 6) bsig))))
        (cond
          ((fx= min-pos 0)
           (vector-set! ent 5 0) (vector-set! ent 6 bsig)
           (values ent (not need-alloc?) #f))
          ((and sig-ok? (fx= vlen min-pos))
           (values ent #t #f))
          ((and sig-ok? (fx< vlen min-pos))
           (%kv-hydrate-range! dev model seq (vector-ref ent 0) (vector-ref ent 1)
                               (vector-ref ent 2) sl-s sl-e max-kv vlen min-pos ser-sc)
           (vector-set! ent 5 min-pos) (vector-set! ent 6 bsig)
           (values ent #f #t))
          (else
           (%kv-hydrate-range! dev model seq (vector-ref ent 0) (vector-ref ent 1)
                               (vector-ref ent 2) sl-s sl-e max-kv 0 min-pos ser-sc)
           (vector-set! ent 5 min-pos) (vector-set! ent 6 bsig)
           (values ent #f #t)))))))

;; Zero-extra-CB UMA write-through sync of newly appended `(K, V)` into `emmu-slab-arena`.
(def (metal-resident-kv-sync-to-arena! dev model seq-list rows p-idxs m sl-s sl-e max-kv ser-sc) => :void
  (let* ((tpb   (fxmax 1 (model-tokens-per-block model)))
         (kvdt  (model-kv-dtype model))
         (hdim  (model-hidden-dim model))
         (lvec  (model-prop model 'layers))
         (k-tmp (make-f32vector max-kv 0.0))
         (v-tmp (make-f32vector max-kv 0.0)))
    (for-each
      (lambda (se)
        (let* ((seq (car se)) (ent (cdr se))
               (arena (and (emmu-seq? seq) (emmu-seq-arena seq)))
               (bk (vector-ref ent 0)) (bv (vector-ref ent 1)) (cap-pos (vector-ref ent 2))
               (bpb (and arena (emmu-slab-arena-bytes-per-block arena)))
               (buf (and bpb (forward-row-scratch-ensure-blk! ser-sc bpb)))
               (cur-bi -1) (cur-bid -1) (max-p -1))
          (when (and arena buf)
            (let plp ((p 0))
              (when (fx< p m)
                (let* ((r (vector-ref rows (vector-ref p-idxs p))))
                  (when (eq? (batch-row-seq r) seq)
                    (let* ((pos (batch-row-pos r)) (bi (fxquotient pos tpb)) (si (fxmodulo pos tpb)))
                      (when (fx> pos max-p) (set! max-p pos))
                      (unless (fx= bi cur-bi)
                        (when (fx>= cur-bid 0) (emmu-slab-write-bytes! arena cur-bid buf 0 bpb))
                        (set! cur-bid (forward-ensure-seq-blocks! seq bi))
                        (emmu-slab-read-bytes! arena cur-bid buf 0 bpb)
                        (set! cur-bi bi))
                      (let llp ((l sl-s))
                        (when (fx< l sl-e)
                          (let* ((lw (vector-ref lvec l))
                                 (kvd (fxquotient (f32vector-length (layer-weights-wk lw)) hdim))
                                 (sb (kv-slot-bytes kvd kvdt)) (hb (fxquotient sb 2))
                                 (off (fx+ (forward-layer-kv-offset model l) (fx* si sb)))
                                 (g-off (fx* (fx+ (fx* l cap-pos max-kv) (fx* pos kvd)) 4)))
                            (when (fx<= (fx+ off sb) bpb)
                              (blind-gpu-dev-read-buf! dev bk g-off k-tmp (fx* kvd 4))
                              (blind-gpu-dev-read-buf! dev bv g-off v-tmp (fx* kvd 4))
                              (forward-encode-vec-into! k-tmp 0 buf off kvd kvdt)
                              (forward-encode-vec-into! v-tmp 0 buf (fx+ off hb) kvd kvdt)))
                          (llp (fx+ l 1)))))))
                (plp (fx+ p 1))))
            (when (fx>= cur-bid 0) (emmu-slab-write-bytes! arena cur-bid buf 0 bpb))
            (when (fx>= max-p 0)
              (vector-set! ent 5 (fx+ max-p 1))
              (vector-set! ent 6 (%kv-seq-block-sig seq))))))
      seq-list))
  (void))
