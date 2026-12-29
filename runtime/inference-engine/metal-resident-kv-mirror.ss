;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Deferred Dirty-Range `emmu-slab-arena`-Coherent GPU-Resident KV Mirror
;;; (`WM-2` / `DKF-1`, `runtime/inference-engine/metal-resident-kv-mirror.ss`).
;;;
;;; Maintains per-`(ctx, seq)` Metal UMA KV buffers with block-signature coherence,
;;; automatic prefix hydration from `emmu-slab-arena` on cold/forked/reclaimed
;;; sequences, deferred dirty-range write-back (`0` steady-decode host KV syncs),
;;; O(1) lock-free dirty tracking (`+kv-dirty-seq-ctx+`) with automatic pre-fork /
;;; pre-read / pre-CPU-fallback / pre-reclaim lossless flush under strict acyclic
;;; lock order `ctx-gate -> arena-mu`, and zero-I/O discard on private seq release.
;;; Strictly `< 260` LOC, zero OS mutexes, `CSRC_DIFF = 0`.

(import :std/sync/atomic :std/sync/concurrent
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor)

(export metal-resident-kv-ensure-seq!
        metal-resident-kv-mark-dirty!
        metal-resident-kv-flush-seq!
        metal-resident-kv-flush-all-locked!
        metal-resident-kv-sync-to-arena!)

(declare (block) (standard-bindings) (extended-bindings))

;; O(1) lock-free map `seq -> ctx` for sequences with unflushed GPU KV ranges.
(def +kv-dirty-seq-ctx+ (make-concurrent-table 32 eq? eq?-hash))

;; Entry layout (`12` slots):
;;   0:bk 1:bv 2:cap-pos 3:nl 4:max-kv 5:valid-len 6:bsig
;;   7:dirty-start 8:dirty-end 9:dirty-sl-s 10:dirty-sl-e 11:model
(def (%kv-next-cap (need : :fixnum)) => :fixnum
  (let lp ((c 64)) (if (fx>= c need) c (lp (fx* c 2)))))

(def (%kv-seq-released? seq) => :boolean
  (and (emmu-seq? seq)
       (fx= (atomic-fxbox-ref (:- (emmu-seq-released-b seq) AtomicFxBox) (memory-order acquire)) 1)))

(def (%kv-seq-block-sig seq)
  (if (not (emmu-seq? seq)) #f
    (let ((nb (emmu-seq-block-count seq)) (pb (emmu-seq-prefix-blocks seq)))
      (vector nb pb (if (fx> nb 0) (emmu-seq-block-at seq (fx- nb 1)) -1)))))

(def (%kv-ent-dirty? ent) => :boolean
  (and (vector? ent) (fx>= (vector-ref ent 7) 0) (fx< (vector-ref ent 7) (vector-ref ent 8))))

(def (%kv-clear-dirty! seq ent) => :void
  (when (vector? ent)
    (vector-set! ent 7 -1) (vector-set! ent 8 -1)
    (vector-set! ent 9 0)  (vector-set! ent 10 0))
  (concurrent-table-delete! +kv-dirty-seq-ctx+ seq)
  (void))

;; Flush `[dirty-start .. dirty-end)` across `dirty-sl-s .. dirty-sl-e` into `emmu-slab-arena`.
;; Caller MUST hold `metal-resident-ctx-gate` (strict lock order `ctx-gate -> arena-mu`).
(def (%kv-flush-ent-locked! dev seq ent (opt-sc #f)) => :void
  (when (%kv-ent-dirty? ent)
    (if (or (not (emmu-seq? seq)) (%kv-seq-released? seq))
      (%kv-clear-dirty! seq ent)
      (let* ((model  (vector-ref ent 11))
             (arena  (emmu-seq-arena seq))
             (d-s    (vector-ref ent 7))
             (d-e    (vector-ref ent 8))
             (sl-s   (vector-ref ent 9))
             (sl-e   (vector-ref ent 10))
             (bk     (vector-ref ent 0))
             (bv     (vector-ref ent 1))
             (cap-p  (vector-ref ent 2))
             (max-kv (vector-ref ent 4)))
        (when (and model arena (fx>= bk 0) (fx>= bv 0) (fx< sl-s sl-e))
          (let* ((tpb   (fxmax 1 (model-tokens-per-block model)))
                 (kvdt  (model-kv-dtype model))
                 (hdim  (model-hidden-dim model))
                 (lvec  (model-prop model 'layers))
                 (bpb   (emmu-slab-arena-bytes-per-block arena))
                 (buf   (if opt-sc (forward-row-scratch-ensure-blk! opt-sc bpb) (make-u8vector bpb 0)))
                 (k-tmp (make-f32vector max-kv 0.0))
                 (v-tmp (make-f32vector max-kv 0.0))
                 (cur-bi -1) (cur-bid -1))
            (let tlp ((pos d-s))
              (when (fx< pos d-e)
                (let ((bi (fxquotient pos tpb)) (si (fxmodulo pos tpb)))
                  (unless (fx= bi cur-bi)
                    (when (fx>= cur-bid 0) (emmu-slab-write-bytes! arena cur-bid buf 0 bpb))
                    (set! cur-bid (forward-ensure-seq-blocks! seq bi))
                    (when (fx>= cur-bid 0) (emmu-slab-read-bytes! arena cur-bid buf 0 bpb))
                    (set! cur-bi bi))
                  (when (fx>= cur-bid 0)
                    (let llp ((l sl-s))
                      (when (fx< l sl-e)
                        (let* ((lw  (vector-ref lvec l))
                               (kvd (fxquotient (f32vector-length (layer-weights-wk lw)) hdim))
                               (sb  (kv-slot-bytes kvd kvdt)) (hb (fxquotient sb 2))
                               (off (fx+ (forward-layer-kv-offset model l) (fx* si sb)))
                               (g-off (fx* (fx+ (fx* l cap-p max-kv) (fx* pos kvd)) 4)))
                          (when (fx<= (fx+ off sb) bpb)
                            (blind-gpu-dev-read-buf! dev bk g-off k-tmp (fx* kvd 4))
                            (blind-gpu-dev-read-buf! dev bv g-off v-tmp (fx* kvd 4))
                            (forward-encode-vec-into! k-tmp 0 buf off kvd kvdt)
                            (forward-encode-vec-into! v-tmp 0 buf (fx+ off hb) kvd kvdt)))
                        (llp (fx+ l 1))))))
                (tlp (fx+ pos 1))))
            (when (fx>= cur-bid 0) (emmu-slab-write-bytes! arena cur-bid buf 0 bpb))
            (vector-set! ent 6 (%kv-seq-block-sig seq))
            (metal-resident-record-kv-flush!)))
        (%kv-clear-dirty! seq ent))))
  (void))

(def (metal-resident-kv-flush-seq! seq) => :void
  (let ((ctx (concurrent-table-ref +kv-dirty-seq-ctx+ seq #f)))
    (when (metal-resident-ctx? ctx)
      (metal-resident-run-locked-raw! ctx
        (lambda (c dev)
          (let ((ent (hash-get (metal-resident-ctx-kv-tbl c) seq)))
            (if (vector? ent)
              (%kv-flush-ent-locked! dev seq ent #f)
              (concurrent-table-delete! +kv-dirty-seq-ctx+ seq)))
          #t))))
  (void))

(def (metal-resident-kv-flush-all-locked! ctx dev) => :void
  (let ((kt (metal-resident-ctx-kv-tbl ctx)))
    (hash-for-each (lambda (s ent) (%kv-flush-ent-locked! dev s ent #f)) kt))
  (void))

(def (%kv-sweep-released! ctx dev) => :void
  (let ((kt (metal-resident-ctx-kv-tbl ctx)))
    (when (fx> (hash-length kt) 16)
      (let ((dead '()))
        (hash-for-each (lambda (s _e) (when (%kv-seq-released? s) (set! dead (cons s dead)))) kt)
        (for-each (lambda (s)
                    (let ((ent (hash-get kt s)))
                      (concurrent-table-delete! +kv-dirty-seq-ctx+ s)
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
                    (let* ((lw  (vector-ref lvec l))
                           (kvd (fxquotient (f32vector-length (layer-weights-wk lw)) hdim))
                           (sb  (kv-slot-bytes kvd kvdt)) (hb (fxquotient sb 2))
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

;; Ensure per-sequence GPU KV mirror is allocated, sized for `max-pos + 1`, and hydrated through `min-pos`.
(def (metal-resident-kv-ensure-seq! ctx dev model seq (min-pos : :fixnum) (max-pos : :fixnum)
                                    (nl-phys : :fixnum) (sl-s : :fixnum) (sl-e : :fixnum)
                                    (max-kv : :fixnum) ser-sc)
  (%kv-sweep-released! ctx dev)
  (let* ((kt    (metal-resident-ctx-kv-tbl ctx))
         (need  (fx+ max-pos 1))
         (hit   (hash-get kt seq))
         (same-shape? (and (vector? hit)
                           (fx= (vector-ref hit 3) nl-phys)
                           (fx= (vector-ref hit 4) max-kv)))
         (need-alloc? (or (not same-shape?) (fx< (vector-ref hit 2) need)))
         (_fl   (when (and need-alloc? (%kv-ent-dirty? hit))
                  (%kv-flush-ent-locked! dev seq hit ser-sc)))
         (bsig  (%kv-seq-block-sig seq))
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
                   (let ((ne (vector nbk nbv ncap nl-phys max-kv 0 #f -1 -1 0 0 model)))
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

;; Deferred dirty-range mark (`DKF-1`): zero GPU KV readbacks and zero `emmu-slab-arena` writes
;; during steady decode/prefill; exact dirty span is flushed on demand before fork/fallback/reclaim.
(def (metal-resident-kv-mark-dirty! ctx model seq-ents rows p-idxs (m : :fixnum) (sl-s : :fixnum) (sl-e : :fixnum)) => :void
  (for-each
    (lambda (se)
      (let* ((seq (car se)) (ent (cdr se)) (lo 1000000000) (hi -1))
        (let plp ((p 0))
          (when (fx< p m)
            (let ((r (vector-ref rows (vector-ref p-idxs p))))
              (when (eq? (batch-row-seq r) seq)
                (let ((pos (batch-row-pos r)))
                  (when (fx< pos lo) (set! lo pos))
                  (when (fx> pos hi) (set! hi pos)))))
            (plp (fx+ p 1))))
        (when (fx>= hi 0)
          (let ((new-end (fx+ hi 1))
                (old-ds  (vector-ref ent 7))
                (old-de  (vector-ref ent 8)))
            (vector-set! ent 5 (fxmax (vector-ref ent 5) new-end))
            (vector-set! ent 11 model)
            (if (and (fx>= old-ds 0) (fx< old-ds old-de))
              (begin
                (vector-set! ent 7 (fxmin old-ds lo))
                (vector-set! ent 8 (fxmax old-de new-end))
                (vector-set! ent 9 (fxmin (vector-ref ent 9) sl-s))
                (vector-set! ent 10 (fxmax (vector-ref ent 10) sl-e)))
              (begin
                (vector-set! ent 7 lo) (vector-set! ent 8 new-end)
                (vector-set! ent 9 sl-s) (vector-set! ent 10 sl-e)))
            (concurrent-table-set! +kv-dirty-seq-ctx+ seq ctx)
            (metal-resident-record-kv-deferred!)))))
    seq-ents)
  (void))

;; Explicit synchronous arena write-through helper (marks dirty and flushes immediately).
(def (metal-resident-kv-sync-to-arena! dev model seq-list rows p-idxs m sl-s sl-e max-kv ser-sc) => :void
  (for-each
    (lambda (se)
      (let* ((seq (car se)) (ent (cdr se)) (lo 1000000000) (hi -1))
        (let plp ((p 0))
          (when (fx< p m)
            (let ((r (vector-ref rows (vector-ref p-idxs p))))
              (when (eq? (batch-row-seq r) seq)
                (let ((pos (batch-row-pos r)))
                  (when (fx< pos lo) (set! lo pos))
                  (when (fx> pos hi) (set! hi pos)))))
            (plp (fx+ p 1))))
        (when (fx>= hi 0)
          (vector-set! ent 5 (fxmax (vector-ref ent 5) (fx+ hi 1)))
          (vector-set! ent 7 lo) (vector-set! ent 8 (fx+ hi 1))
          (vector-set! ent 9 sl-s) (vector-set! ent 10 sl-e) (vector-set! ent 11 model)
          (%kv-flush-ent-locked! dev seq ent ser-sc))))
    seq-list)
  (void))

;; Register zero-layer-violation coherence hooks once at module load.
(emmu-seq-register-kv-sync-hook! metal-resident-kv-flush-seq!)
(metal-resident-register-kv-flush-hook! metal-resident-kv-flush-all-locked!)
