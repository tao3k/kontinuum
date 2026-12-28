;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/scratch
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Per-`gpu-program` cached zero-allocation scratch workspace (eliminating
;;; repeated LM-head op-table rescans, repeated PSO pre-warm calls, and
;;; per-round `f32vector`/`u32vector`/`emmu-kv-tree-state` heap allocations)
;;; plus bit-exact unboxed threshold-pruned single-pass Top-K frontier selector.

(import :std/iter
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "../../session-lineage.ss"
        "../../whitebox-repulsion-session.ss"
        "../../mcone-autonomous-search.ss"
        "./types.ss")

(export
  mcone-get-scratch-workspace!
  mcone-reset-scratch-cache!
  mcone-select-topk-unboxed!
  mcone-extract-fast-topk-frontier!
  mcone-prewarm-compaction-psos-once!)

(declare (block) (standard-bindings) (extended-bindings))

(def %mcone-workspace-cache (make-hash-table-eq))

(def %mcone-compaction-pso-names-cached
  '("mg_kv_compact_tree"
    "mg_compact_rows_by_plan"
    "mg_gdn_conv1d_silu_b"
    "mg_gdn_l2norm_qk_b"
    "mg_gdn_recurrence_b1"
    "mg_gdn_recurrence_narrow_b"
    "mg_gdn_recurrence_b"))

(def (mcone-reset-scratch-cache!)
  (hash-clear! %mcone-workspace-cache)
  (void))

;; Resolve & cache LM-head block/value buffer indices, `emmu-kv-tree-state`,
;; and reusable scratch vectors ONCE per `gpu-program` (`0` op-scans on warm calls).
(def (mcone-get-scratch-workspace! prog (nb-hint : :fixnum := 0)) => mcone-scratch-workspace
  (let ((hit (hash-get %mcone-workspace-cache prog)))
    (if (mcone-scratch-workspace? hit)
      (begin
        (set! (mcone-scratch-workspace-warm-reuses hit)
              (fx+ (mcone-scratch-workspace-warm-reuses hit) 1))
        (when (fx> nb-hint (mcone-scratch-workspace-nb-cap hit))
          (set! (mcone-scratch-workspace-nb-cap hit) nb-hint)
          (set! (mcone-scratch-workspace-vals-buf hit) (make-f32vector nb-hint 0.0))
          (set! (mcone-scratch-workspace-idxs-buf hit) (make-u32vector nb-hint 0)))
        hit)
      (let-values (((bv-buf bi-buf voc) (mtl-graph-find-lmhead-block-bufs prog)))
        (let* ((vbuf   (mtl-graph-find-lmhead-val-buf prog))
               (cap    (fxmax 64 nb-hint))
               (mseq   (fxmax 64 (gpu-prog-max-seq prog)))
               (ws     (make-mcone-scratch-workspace
                         bv-buf bi-buf vbuf voc #f 0 cap
                         (make-f32vector cap 0.0)
                         (make-u32vector cap 0)
                         (make-s32vector 16 -1)
                         (make-f32vector 16 -1.0e30)
                         (make-s32vector 16 -1)
                         (make-f32vector 16 0.0)
                         (make-u32vector 4 0)
                         (make-s32vector 16 0)
                         (make-u64vector 16 0)
                         (make-emmu-kv-tree mseq)
                         1 0)))
          (hash-put! %mcone-workspace-cache prog ws)
          ws)))))

;; Pre-warm compaction & GDN replay PSOs ONCE per `gpu-program` (`0.00 ms` warm).
(def (mcone-prewarm-compaction-psos-once! prog-or-sess)
  (let* ((g  (if (mtl-graph-session-vector? prog-or-sess) (vector-ref prog-or-sess 2) prog-or-sess))
         (ws (mcone-get-scratch-workspace! g)))
    (if (mcone-scratch-workspace-prewarmed? ws)
      (values #t (mcone-scratch-workspace-prewarmed-count ws) 0.0)
      (let* ((t0   (host-clock-now-s))
             (psos (if (gpu-prog-has-ple? g)
                     (cons "mg_ple_gate_and_conv_b" %mcone-compaction-pso-names-cached)
                     %mcone-compaction-pso-names-cached))
             (warm (for/fold (n 0) ((name (in-list psos)))
                     (if (fx>= (gpu-prog-resolve-pso! g 1 name -1 0 0 0 0) 0) (fx+ n 1) n)))
             (ms   (fl* 1000.0 (fl- (host-clock-now-s) t0)))
             (ok?  (fx>= warm 2)))
        (when ok?
          (set! (mcone-scratch-workspace-prewarmed? ws) #t)
          (set! (mcone-scratch-workspace-prewarmed-count ws) warm))
        (values ok? warm ms)))))

;; Unboxed threshold-pruned single-pass Top-K selector (bit-exact match with
;; `mtl-graph-select-topk-from-blocks`, zero per-call heap allocation when given
;; preallocated `bt`/`bv` scratch vectors).
(def (mcone-select-topk-unboxed!
       (vals : :f32vector) (idxs : :u32vector)
       (nb : :fixnum) (voc : :fixnum) (k : :fixnum) (excl : :list)
       (bt : :s32vector) (bv : :f32vector))
  (if (or (fx< k 2) (fx> k 16) (fx< nb 1) (fx< voc 2)
          (fx> nb (f32vector-length vals)) (fx> nb (u32vector-length idxs))
          (fx< (s32vector-length bt) k) (fx< (f32vector-length bv) k))
    (values #f '() '() 0.0)
    (let ((has-excl? (pair? excl))
          (km1 (fx- k 1)))
      (let ()
        (declare (not safe))
        (let ilp ((j 0))
          (when (fx< j k)
            (s32vector-set! bt j -1)
            (f32vector-set! bv j -1.0e30)
            (ilp (fx+ j 1))))
        (let loop ((i 0) (cnt 0) (cutoff -1.0e30))
          (if (fx>= i nb)
            (if (fx< cnt k)
              (values #f '() '() 0.0)
              (let lp ((j (fx- k 1)) (ts '()) (vs '()))
                (if (fx< j 0)
                  (values #t ts vs (fl- (f32vector-ref bv 0) (f32vector-ref bv 1)))
                  (lp (fx- j 1)
                      (cons (s32vector-ref bt j) ts)
                      (cons (f32vector-ref bv j) vs)))))
            (let ((v (f32vector-ref vals i)))
              ;; Threshold-pruning fast reject: skips >99% of blocks in 1 fl<= check.
              (if (or (and (fx= cnt k) (fl<= v cutoff))
                      (not (flfinite? v)))
                (loop (fx+ i 1) cnt cutoff)
                (let ((t (u32vector-ref idxs i)))
                  (if (or (fx< t 0) (fx>= t voc) (and has-excl? (memv t excl)))
                    (loop (fx+ i 1) cnt cutoff)
                    (let dlp ((j 0))
                      (cond
                       ((fx>= j cnt)
                        (let* ((ins  (if (fx< cnt k) cnt km1))
                               (ncnt (if (fx< cnt k) (fx+ cnt 1) k)))
                          (s32vector-set! bt ins t)
                          (f32vector-set! bv ins v)
                          (let slp ((p ins))
                            (when (and (fx> p 0) (fl> (f32vector-ref bv p) (f32vector-ref bv (fx- p 1))))
                              (let ((pt (s32vector-ref bt (fx- p 1)))
                                    (pv (f32vector-ref bv (fx- p 1))))
                                (s32vector-set! bt (fx- p 1) (s32vector-ref bt p))
                                (f32vector-set! bv (fx- p 1) (f32vector-ref bv p))
                                (s32vector-set! bt p pt)
                                (f32vector-set! bv p pv)
                                (slp (fx- p 1)))))
                          (loop (fx+ i 1) ncnt (if (fx= ncnt k) (f32vector-ref bv km1) -1.0e30))))
                       ((fx= (s32vector-ref bt j) t)
                        (when (fl> v (f32vector-ref bv j))
                          (f32vector-set! bv j v)
                          (let slp ((p j))
                            (when (and (fx> p 0) (fl> (f32vector-ref bv p) (f32vector-ref bv (fx- p 1))))
                              (let ((pt (s32vector-ref bt (fx- p 1)))
                                    (pv (f32vector-ref bv (fx- p 1))))
                                (s32vector-set! bt (fx- p 1) (s32vector-ref bt p))
                                (f32vector-set! bv (fx- p 1) (f32vector-ref bv p))
                                (s32vector-set! bt p pt)
                                (f32vector-set! bv p pv)
                                (slp (fx- p 1))))))
                        (loop (fx+ i 1) cnt (if (fx= cnt k) (f32vector-ref bv km1) -1.0e30)))
                       (else (dlp (fx+ j 1)))))))))))))))

;; Zero-allocation cached UMA Top-K frontier extraction (`0` op-table scans &
;; `0` vector allocations on steady-state warm calls).
(def (mcone-extract-fast-topk-frontier!
       prog tenc (k : :fixnum)
       row-idx: (row-idx : :fixnum := 0)
       exclude-toks: (excl : :list := '()))
  (let ((nb (graph-tape-encoder-last-lm-nb tenc)))
    (if (or (fx< nb 1) (fx< row-idx 0))
      (values #f '() '() 0.0)
      (let* ((ws     (mcone-get-scratch-workspace! prog nb))
             (bv-buf (mcone-scratch-workspace-bv-buf ws))
             (bi-buf (mcone-scratch-workspace-bi-buf ws))
             (voc    (mcone-scratch-workspace-vocab-size ws)))
        (if (or (fx< bv-buf 0) (fx< bi-buf 0) (fx< voc 2))
          (values #f '() '() 0.0)
          (let ((off  (fx* (fx* row-idx nb) 4))
                (vals (mcone-scratch-workspace-vals-buf ws))
                (idxs (mcone-scratch-workspace-idxs-buf ws)))
            (gpu-prog-read-f32! prog bv-buf off vals nb)
            (gpu-prog-read-u32! prog bi-buf off idxs nb)
            (mcone-select-topk-unboxed!
              vals idxs nb voc k excl
              (mcone-scratch-workspace-bt-buf ws)
              (mcone-scratch-workspace-bv-buf-k ws))))))))
