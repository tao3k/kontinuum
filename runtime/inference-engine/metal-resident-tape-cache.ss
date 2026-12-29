;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pre-Baked In-Place Patchable Whole-Model `256B` Dispatch Tape Cache
;;; (`runtime/inference-engine/metal-resident-tape-cache.ss`, `PTC-1`).
;;;
;;; Compiles a whole-model `1-CB` `256B` dispatch tape once per invariant
;;; `(ctx, model, sl-s, sl-e, m, n-eval, eval-p0, do-lm?, gpu-epi?, f16?, single-contig?)`
;;; shape and patches strictly the `2 * L * K` attention records' `(kcb, vcb, pos0, kloff)`
;;; `u32` fields in-place with ZERO per-step weight hash lookups and ZERO Scheme
;;; allocations, invalidating automatically on reclaim, release, or scratch reallocation.
;;; Strictly `< 180` LOC, zero OS mutexes, zero raw shader strings.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor)

(export metal-resident-tape-shape-key
        metal-resident-tape-cache-lookup
        metal-resident-tape-cache-put!
        metal-resident-tape-cache-patch-and-submit!
        metal-resident-tape-cache-invalidate-ctx!
        metal-resident-tape-entry-sdpa-n
        metal-resident-tape-entry-f16-n
        metal-resident-tape-entry-g9-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; Byte offsets inside a `256B` `kont_gpu_dispatch_t` record (`std/ops/binary-cursor-ops.ss`):
;;   `buf_handles[i]` @ `44 + 4*i`; `imm_data[w]` @ `176 + 4*w`.
;;   `attn-prep`: `kcb` = buf[6] (+68), `vcb` = buf[7] (+72), `pos0` = imm[7] (+204), `kloff` = imm[8] (+208)
;;   `sdpa` (+256): `kcb` = buf[1] (+48), `vcb` = buf[2] (+52), `pos0` = imm[7] (+204), `kloff` = imm[8] (+208)
(def +ptc-prep-kcb+   68)
(def +ptc-prep-vcb+   72)
(def +ptc-sdpa-kcb+   48)
(def +ptc-sdpa-vcb+   52)
(def +ptc-imm-pos0+  204)
(def +ptc-imm-kloff+ 208)

(defstruct metal-resident-tape-entry
  (dev tape-u8 n-recs sdpa-n f16-n g9-stats sbufs-snap wt-len wf16-len
   patch-bases patch-layers patch-rows)
  final: #t)

;; Lock-free outer index `ctx -> (model-eq-table -> (shape-fixnum-key -> entry))`.
;; Inner hash tables are mutated strictly under `ctx`'s FIFO completion gate.
(def +ptc-ctx-table+ (make-concurrent-table 16 eq? eq?-hash))

(def (metal-resident-tape-cache-invalidate-ctx! ctx) => :void
  (when (metal-resident-ctx? ctx)
    (concurrent-table-delete! +ptc-ctx-table+ ctx))
  (void))

;; Unboxed fixnum shape key (56 bits <= 61-bit Gambit fixnum, ZERO allocation on lookup).
(def (metal-resident-tape-shape-key (sl-s : :fixnum) (sl-e : :fixnum) (m : :fixnum)
                                    (n-eval : :fixnum) (eval-p0 : :fixnum)
                                    (do-lm? : :boolean) (gpu-epi? : :boolean)
                                    (f16? : :boolean) (single-contig? : :boolean))
  (if (or (fx< sl-s 0) (fx>= sl-s 256) (fx< sl-e 0) (fx>= sl-e 256)
          (fx< m 0) (fx>= m 4096) (fx< n-eval 0) (fx>= n-eval 4096)
          (fx< eval-p0 0) (fx>= eval-p0 4096))
    #f
    (let ((flags (fx+ (if do-lm? 1 0) (if gpu-epi? 2 0) (if f16? 4 0) (if single-contig? 8 0))))
      (fxior flags
             (fxarithmetic-shift-left sl-s 4)
             (fxarithmetic-shift-left sl-e 12)
             (fxarithmetic-shift-left m 20)
             (fxarithmetic-shift-left n-eval 32)
             (fxarithmetic-shift-left eval-p0 44)))))

(def (%ptc-sbufs-match? (snap : :s32vector) (cur : :s32vector)) => :boolean
  (and (##fx= (##s32vector-ref snap 0) (##s32vector-ref cur 0))
       (##fx= (##s32vector-ref snap 1) (##s32vector-ref cur 1))
       (##fx= (##s32vector-ref snap 2) (##s32vector-ref cur 2))
       (##fx= (##s32vector-ref snap 3) (##s32vector-ref cur 3))
       (##fx= (##s32vector-ref snap 4) (##s32vector-ref cur 4))
       (##fx= (##s32vector-ref snap 5) (##s32vector-ref cur 5))
       (##fx= (##s32vector-ref snap 6) (##s32vector-ref cur 6))
       (##fx= (##s32vector-ref snap 7) (##s32vector-ref cur 7))))

(def (%ptc-snapshot-sbufs (cur : :s32vector)) => :s32vector
  (let ((s (make-s32vector 8 -1)))
    (let lp ((i 0))
      (when (##fx< i 8)
        (##s32vector-set! s i (##s32vector-ref cur i))
        (lp (##fx+ i 1))))
    s))

(def (metal-resident-tape-cache-lookup ctx model shape-key)
  (and (fixnum? shape-key)
       (let ((mtbl (concurrent-table-ref +ptc-ctx-table+ ctx #f)))
         (and mtbl
              (let ((stbl (hash-get mtbl model)))
                (and stbl
                     (let ((ent (hash-get stbl shape-key)))
                       (and (metal-resident-tape-entry? ent)
                            (eq? (metal-resident-tape-entry-dev ent) (metal-resident-ctx-dev ctx))
                            (%ptc-sbufs-match? (metal-resident-tape-entry-sbufs-snap ent)
                                               (metal-resident-ctx-sbufs ctx))
                            (fx<= (metal-resident-tape-entry-wt-len ent)
                                  (hash-length (metal-resident-ctx-weight-tbl ctx)))
                            (fx<= (metal-resident-tape-entry-wf16-len ent)
                                  (hash-length (metal-resident-ctx-weight-f16-tbl ctx)))
                            ent))))))))

(def (metal-resident-tape-cache-put! ctx model shape-key (tape-u8 : :u8vector)
                                     (n-recs : :fixnum) (sdpa-n : :fixnum) (f16-n : :fixnum)
                                     g9-stats
                                     (patch-bases : :s32vector) (patch-layers : :s32vector)
                                     (patch-rows : :s32vector)) => :void
  (when (fixnum? shape-key)
    (let* ((mtbl (or (concurrent-table-ref +ptc-ctx-table+ ctx #f)
                     (let ((t (make-hash-table-eq)))
                       (concurrent-table-set! +ptc-ctx-table+ ctx t)
                       t)))
           (stbl (or (hash-get mtbl model)
                     (let ((t (make-hash-table-eq)))
                       (hash-put! mtbl model t)
                       t)))
           (ent  (make-metal-resident-tape-entry
                   (metal-resident-ctx-dev ctx) tape-u8 n-recs sdpa-n f16-n g9-stats
                   (%ptc-snapshot-sbufs (metal-resident-ctx-sbufs ctx))
                   (hash-length (metal-resident-ctx-weight-tbl ctx))
                   (hash-length (metal-resident-ctx-weight-f16-tbl ctx))
                   patch-bases patch-layers patch-rows)))
      (hash-put! stbl shape-key ent)))
  (void))

;; Patch all `K` attention `(attn-prep, sdpa)` record pairs in-place and submit!
;; Zero Scheme allocations, zero weight hash lookups.
(def (metal-resident-tape-cache-patch-and-submit!
       ctx (ent : metal-resident-tape-entry) (single-contig? : :boolean)
       seq-ents rows p-idxs (pos0 : :fixnum) (max-kv : :fixnum)) => :boolean
  (let* ((tape   (metal-resident-tape-entry-tape-u8 ent))
         (pbases (metal-resident-tape-entry-patch-bases ent))
         (plyrs  (metal-resident-tape-entry-patch-layers ent))
         (prows  (metal-resident-tape-entry-patch-rows ent))
         (np     (s32vector-length pbases)))
    (if single-contig?
      (let* ((kv-e  (cdar seq-ents))
             (kcb   (vector-ref kv-e 0))
             (vcb   (vector-ref kv-e 1))
             (cap   (vector-ref kv-e 2))
             (strd  (fx* cap max-kv)))
        (let lp ((k 0))
          (when (##fx< k np)
            (let* ((bp    (##s32vector-ref pbases k))
                   (bs    (##fx+ bp 256))
                   (kloff (##fx* (##s32vector-ref plyrs k) strd)))
              (u8-put-u32-le! tape (##fx+ bp +ptc-prep-kcb+)   kcb)
              (u8-put-u32-le! tape (##fx+ bp +ptc-prep-vcb+)   vcb)
              (u8-put-u32-le! tape (##fx+ bp +ptc-imm-pos0+)   pos0)
              (u8-put-u32-le! tape (##fx+ bp +ptc-imm-kloff+)  kloff)
              (u8-put-u32-le! tape (##fx+ bs +ptc-sdpa-kcb+)   kcb)
              (u8-put-u32-le! tape (##fx+ bs +ptc-sdpa-vcb+)   vcb)
              (u8-put-u32-le! tape (##fx+ bs +ptc-imm-pos0+)   pos0)
              (u8-put-u32-le! tape (##fx+ bs +ptc-imm-kloff+)  kloff))
            (lp (##fx+ k 1)))))
      (let lp ((k 0))
        (when (##fx< k np)
          (let* ((bp    (##s32vector-ref pbases k))
                 (bs    (##fx+ bp 256))
                 (l     (##s32vector-ref plyrs k))
                 (p     (##s32vector-ref prows k))
                 (r     (##vector-ref rows (##vector-ref p-idxs p)))
                 (kv-e  (cdr (assq (batch-row-seq r) seq-ents)))
                 (kcb   (vector-ref kv-e 0))
                 (vcb   (vector-ref kv-e 1))
                 (rpos  (batch-row-pos r))
                 (kloff (##fx* l (##fx* (vector-ref kv-e 2) max-kv))))
            (u8-put-u32-le! tape (##fx+ bp +ptc-prep-kcb+)   kcb)
            (u8-put-u32-le! tape (##fx+ bp +ptc-prep-vcb+)   vcb)
            (u8-put-u32-le! tape (##fx+ bp +ptc-imm-pos0+)   rpos)
            (u8-put-u32-le! tape (##fx+ bp +ptc-imm-kloff+)  kloff)
            (u8-put-u32-le! tape (##fx+ bs +ptc-sdpa-kcb+)   kcb)
            (u8-put-u32-le! tape (##fx+ bs +ptc-sdpa-vcb+)   vcb)
            (u8-put-u32-le! tape (##fx+ bs +ptc-imm-pos0+)   rpos)
            (u8-put-u32-le! tape (##fx+ bs +ptc-imm-kloff+)  kloff))
          (lp (##fx+ k 1)))))
    (and (metal-resident-submit-tape-and-wait! ctx tape (metal-resident-tape-entry-n-recs ent))
         (begin
           (metal-resident-record-tape-hit! np)
           #t))))

;; Self-register invalidation hook with `metal-resident-executor` so every
;; `reclaim` / `release` purges all cached pre-baked tapes for `ctx`.
(metal-resident-register-tape-invalidate-hook! metal-resident-tape-cache-invalidate-ctx!)
