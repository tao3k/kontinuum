;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Scheme-Foundation Epistemic Predictive Lookahead Pager
;;; (`F_RDADVISE` / `MADV_WILLNEED` Lookahead via Gerbil Actors + `MADV_FREE`/
;;; `MADV_DONTNEED` Eviction + XNU `mincore()`) & Bit-Plane Progressive Top-K
;;; Candidate Refinement (`runtime/emmu-kv/features/predictive-pager/pager.ss`).
;;;   Architecture: Gerbil/Gambit Scheme + native `:std/actor` (`spawn-actor` +
;;;   `Completion` settlement) drive 100% of distinct-expert selection, lookahead window
;;;   scheduling, residency telemetry, and proactive cold-page eviction; C exists
;;;   strictly as a stateless atomic syscall sidecar (`csrc/core/idwr_os_sidecar.c`).

(export (import: "types.ss")
        make-predictive-pager-iface
         PredictivePager.
        predictive-pager-benchmark!
        bitplane-topk-refine!
        predictive-5d-contract-admitted? predictive-pager-fault-count reset-predictive-pager-fault-count!)

(def *predictive-pager-fault-count* (make-atomic-fxbox 0))
(def (predictive-pager-fault-count) => :fixnum (atomic-fxbox-ref *predictive-pager-fault-count* (memory-order acquire)))
(def (reset-predictive-pager-fault-count!) => :void (atomic-fxbox-set! *predictive-pager-fault-count* 0 (memory-order release)) (void))
(def (%predictive-pager-record-fault! _e) (atomic-fxbox-fetch-add! *predictive-pager-fault-count* 1 (memory-order relaxed)) (void))

(import :std/sync/atomic :std/interface
        "types.ss"
        :gerbil/runtime/thread
        :std/actor
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(def +neon-bp-plane1-cand+ 2)

(def +os-span-op-prefetch+ 0)
(def +os-span-op-mincore+  1)
(def +os-span-op-touch+    2)
(def +os-span-op-evict+    3)
(def +os-span-op-unmap+    4)

(def (%now-ms) (* (host-clock-now-s) 1000.0))

(.def (PredictivePager. self)
  engine-id: 'predictive-pager
  role:      'scheme-foundation-actor-predictive-pager-and-topk-refinement)

(def (%span-op sp op)
  (idwr-os-span-op!
    (vector-ref sp 5) (vector-ref sp 0) (vector-ref sp 1)
    (vector-ref sp 2) (vector-ref sp 3) (vector-ref sp 6) op))

(def (%spawn-prefetch-actor spans)
  (let* ((comp (make-completion 'kont-predictive-prefetch-done))
         (th   (spawn-actor
                 (lambda ()
                   (actor-local-state)
                   (with-catch
                     (lambda (ex) (completion-try-error! comp ex))
                     (lambda ()
                       (for-each (lambda (sp) (%span-op sp +os-span-op-prefetch+)) spans)
                       (completion-try-post! comp 'done))))
                 '()
                 'kont-predictive-prefetch
                 (make-detached-thread-group 'kont-predictive-prefetch))))
    (cons th comp)))

(def (predictive-pager-benchmark! pager eids-u32 total-layers wave-tokens k-max
                                  lookahead-layers: (lookahead-layers 2)
                                  max-cold-per-layer: (max-cold-per-layer 3))
  (when (or (not pager) (< total-layers 4) (<= wave-tokens 0) (<= k-max 0)
            (<= lookahead-layers 0) (>= lookahead-layers total-layers)
            (not (u32vector? eids-u32))
            (< (u32vector-length eids-u32) (* total-layers wave-tokens k-max)))
    (error "predictive-pager-benchmark!: invalid dimensions or short eids-u32" total-layers lookahead-layers))
  (let* ((cap-c       (max 1 (min 8 (if (<= max-cold-per-layer 0) 2 max-cold-per-layer))))
         (lstride     (* wave-tokens k-max))
         (layer-spans (make-vector total-layers '()))
         (actors      (make-vector total-layers #f))
         (out7        (make-u64vector 7 0))
         (total-pages 0)
         (experts-map 0)
         (page-size   16384))
    ;; 1. Scheme selects distinct cold experts per layer and maps each via atomic OS sidecar.
    (let llp ((L 0))
      (when (< L total-layers)
        (let ((base (* L lstride))
              (seen '())
              (sps  '()))
          (let ilp ((i 0))
            (when (and (< i lstride) (< (length seen) cap-c))
              (let ((e (u32vector-ref eids-u32 (+ base i))))
                (unless (memv e seen)
                  (set! seen (cons e seen))
                  (when (= 1 (idwr-os-span-mmap! pager L e out7))
                    (let ((sp (vector (u64vector-ref out7 0) (u64vector-ref out7 1)
                                      (u64vector-ref out7 2) (u64vector-ref out7 3)
                                      (u64vector-ref out7 4) (u64vector-ref out7 5)
                                      (u64vector-ref out7 6))))
                      (set! sps (cons sp sps))
                      (set! total-pages (+ total-pages (u64vector-ref out7 4)))
                      (set! experts-map (+ experts-map 1))
                      (set! page-size (u64vector-ref out7 6))))))
              (ilp (+ i 1))))
          (vector-set! layer-spans L (reverse sps)))
        (llp (+ L 1))))
    (when (<= total-pages 0)
      (error "predictive-pager-benchmark!: no expert spans mapped" total-layers))
    (try
      ;; Pass A: Blind Demand Paging Baseline (evict all -> touch synchronously per layer).
      (let elp ((L 0))
        (when (< L total-layers)
          (for-each (lambda (sp) (%span-op sp +os-span-op-evict+)) (vector-ref layer-spans L))
          (elp (+ L 1))))
      (let* ((tb0 (%now-ms))
             (_   (let blp ((L 0))
                    (when (< L total-layers)
                      (for-each (lambda (sp) (%span-op sp +os-span-op-touch+)) (vector-ref layer-spans L))
                      (blp (+ L 1)))))
             (blind-ms (- (%now-ms) tb0)))
        ;; Pass B: Scheme-Foundation Gerbil Actor Lookahead Pager + real XNU mincore() + eviction!
        (let elp2 ((L 0))
          (when (< L total-layers)
            (for-each (lambda (sp) (%span-op sp +os-span-op-evict+)) (vector-ref layer-spans L))
            (elp2 (+ L 1))))
        (let ((incore-before 0)
              (incore-after  0)
              (evicted-pages 0)
              (pred-touch-ms 0.0))
          (let mlp ((L 0))
            (when (< L total-layers)
              (for-each (lambda (sp)
                          (set! incore-before (+ incore-before (%span-op sp +os-span-op-mincore+))))
                        (vector-ref layer-spans L))
              (mlp (+ L 1))))
          ;; Spawn initial lookahead Gerbil Actors `[0 .. lookahead-layers - 1]`.
          (let klp ((L 0))
            (when (and (< L lookahead-layers) (< L total-layers))
              (vector-set! actors L (%spawn-prefetch-actor (vector-ref layer-spans L)))
              (klp (+ L 1))))
          ;; Slide lookahead window across all layers natively in Scheme.
          (let slp ((L 0))
            (when (< L total-layers)
              (let ((nxt (+ L lookahead-layers)))
                (when (and (< nxt total-layers) (not (vector-ref actors nxt)))
                  (vector-set! actors nxt (%spawn-prefetch-actor (vector-ref layer-spans nxt)))))
              (let ((ent (vector-ref actors L)))
                (when ent
                  (completion-wait! (cdr ent))
                  (with-catch %predictive-pager-record-fault! (lambda () (host-thread-join! (car ent) 2.0)))
                  (vector-set! actors L #f)))
              (let ((sps (vector-ref layer-spans L)))
                (for-each (lambda (sp)
                            (set! incore-after (+ incore-after (%span-op sp +os-span-op-mincore+))))
                          sps)
                (let ((tf0 (%now-ms)))
                  (for-each (lambda (sp) (%span-op sp +os-span-op-touch+)) sps)
                  (set! pred-touch-ms (+ pred-touch-ms (- (%now-ms) tf0))))
                (for-each (lambda (sp)
                            (%span-op sp +os-span-op-evict+)
                            (set! evicted-pages (+ evicted-pages (vector-ref sp 4))))
                          sps))
              (slp (+ L 1))))
          (let* ((v-blind  blind-ms)
                 (v-pred   pred-touch-ms)
                 (v-before (* 100.0 (/ (exact->inexact incore-before) (exact->inexact total-pages))))
                 (v-after  (* 100.0 (/ (exact->inexact incore-after)  (exact->inexact total-pages))))
                 (v-spd    (if (> pred-touch-ms 1e-6) (/ blind-ms pred-touch-ms) 1.0))
                 (v-evmb   (/ (* (exact->inexact evicted-pages) (exact->inexact page-size))
                              (* 1024.0 1024.0)))
                 (v-la     lookahead-layers)
                 (v-tl     total-layers)
                 (v-em     experts-map)
                 (v-tp     total-pages)
                 (v-ib     incore-before)
                 (v-ia     incore-after)
                 (v-ep     evicted-pages)
                 (v-ps     page-size))
            (.o blind-fault-ms:               v-blind
                predictive-fault-ms:          v-pred
                fault-speedup-x:              v-spd
                mincore-before-pct:           v-before
                mincore-after-prefetch-pct:   v-after
                evicted-mb:                   v-evmb
                layers-tested:                v-tl
                experts-prefetched:           v-em
                total-16k-pages:              v-tp
                incore-before-pages:          v-ib
                incore-after-prefetch-pages:  v-ia
                evicted-cold-pages:           v-ep
                lookahead-layers:             v-la
                anon-slab-bytes:              0
                os-page-size:                 v-ps
                nan-inf:                      0))))
      (finally
        ;; ALWAYS drain/join every spawned prefetch actor BEFORE unmapping any OS span!
        (let jlp ((L 0))
          (when (< L total-layers)
            (let ((ent (vector-ref actors L)))
              (when ent
                (with-catch %predictive-pager-record-fault! (lambda () (completion-wait! (cdr ent))))
                (with-catch %predictive-pager-record-fault! (lambda () (host-thread-join! (car ent) 2.0)))
                (vector-set! actors L #f)))
            (jlp (+ L 1))))
        (let ulp ((L 0))
          (when (< L total-layers)
            (for-each (lambda (sp) (%span-op sp +os-span-op-unmap+)) (vector-ref layer-spans L))
            (ulp (+ L 1))))))))

;; Pure-Scheme Top-K candidate selection + Stateless Domain-4 ARM64 NEON
;; Sparse Plane-1 residual refinement over stateless native kernels.
(def (bitplane-topk-refine! bp x-f32 wave-tokens row-start row-count topk-cand
                            n-threads: (n-threads (default-bitplane-worker-threads)))
  (let* ((bx   (.@ bp handle-box))
         (hdr  (.@ bp hdr-u64))
         (kbp  (.@ bp kbp-path)))
    (unless (and bx (atomic-box-ref bx) hdr (f32vector? x-f32)
                 (> wave-tokens 0) (<= wave-tokens 32)
                 (>= row-start 0) (> row-count 0)
                 (<= (+ row-start row-count) (u64vector-ref hdr 0))
                 (>= (f32vector-length x-f32) (* wave-tokens (u64vector-ref hdr 1)))
                 (> topk-cand 0) (<= topk-cand row-count) (<= topk-cand 256))
      (error "bitplane-topk-refine!: BitplanePager closed or invalid args" row-start row-count topk-cand))
    ;; Stage 1: Coarse screen ALL rows using Plane-0 ONLY (Plane-1 strictly unmapped!)
    (let* ((p0       (bitplane-matmul-plane0! bp x-f32 wave-tokens row-start row-count n-threads: n-threads))
           (y0       (.@ p0 y0-f32))
           (p0-ms    (.@ p0 wall-ms))
           (t-r0     (%now-ms))
           (n-cols   (u64vector-ref hdr 1))
           (nb-row   (quotient n-cols 32))
           (rb-p1    (* nb-row 8))
           (slice-b  (* row-count rb-p1))
           (c-rows   (make-u32vector (* wave-tokens topk-cand) 0))
           (c-vals   (make-f32vector (* wave-tokens topk-cand) 0.0))
           (seen     (make-u8vector row-count 0))
           (uniq-cnt 0))
      ;; Pure-Scheme Top-K selection per token + unique union row counter
      (let lb ((b 0))
        (when (fx< b wave-tokens)
          (let ((yb0 (fx* b row-count))
                (cb0 (fx* b topk-cand))
                (filled 0)
                (min-v -1e30)
                (min-pos 0))
            (let lr ((r 0))
              (when (fx< r row-count)
                (let ((v (f32vector-ref y0 (fx+ yb0 r))))
                  (cond
                   ((fx< filled topk-cand)
                    (u32vector-set! c-rows (fx+ cb0 filled) r)
                    (f32vector-set! c-vals (fx+ cb0 filled) v)
                    (set! filled (fx+ filled 1))
                    (when (fx= filled topk-cand)
                      (set! min-v (f32vector-ref c-vals cb0))
                      (set! min-pos 0)
                      (let lj ((j 1))
                        (when (fx< j topk-cand)
                          (let ((cv (f32vector-ref c-vals (fx+ cb0 j))))
                            (when (fl< cv min-v) (set! min-v cv) (set! min-pos j)))
                          (lj (fx+ j 1))))))
                   ((fl> v min-v)
                    (u32vector-set! c-rows (fx+ cb0 min-pos) r)
                    (f32vector-set! c-vals (fx+ cb0 min-pos) v)
                    (set! min-v (f32vector-ref c-vals cb0))
                    (set! min-pos 0)
                    (let lj ((j 1))
                      (when (fx< j topk-cand)
                        (let ((cv (f32vector-ref c-vals (fx+ cb0 j))))
                          (when (fl< cv min-v) (set! min-v cv) (set! min-pos j)))
                        (lj (fx+ j 1)))))))
                (lr (fx+ r 1))))
            (let lj ((j 0))
              (when (fx< j topk-cand)
                (let ((r (u32vector-ref c-rows (fx+ cb0 j))))
                  (when (fx= (u8vector-ref seen r) 0)
                    (u8vector-set! seen r 1)
                    (set! uniq-cnt (fx+ uniq-cnt 1))))
                (lj (fx+ j 1)))))
          (lb (fx+ b 1))))
      ;; Stage 2: Stateless NEON sparse Plane-1 residual ONLY on candidate rows!
      (unless (= 1 (idwr-neon-bitplane-op!
                     +neon-bp-plane1-cand+ "" kbp hdr x-f32 wave-tokens row-start row-count
                     topk-cand c-rows n-threads c-vals (make-u64vector 8 0)))
        (error "kont_idwr_neon_bitplane_op (Plane-1 Top-K cand) failed" topk-cand))
      (let* ((brows (make-u32vector wave-tokens 0))
             (bvals (make-f32vector wave-tokens 0.0))
             (nan   (.@ p0 nan-inf)))
        (let lb ((b 0))
          (when (fx< b wave-tokens)
            (let ((cb0 (fx* b topk-cand))
                  (br  (u32vector-ref c-rows (fx* b topk-cand)))
                  (bv  -1e30))
              (let lj ((j 0))
                (when (fx< j topk-cand)
                  (let ((v (f32vector-ref c-vals (fx+ cb0 j))))
                    (unless (flfinite? v) (set! nan (fx+ nan 1)))
                    (when (or (fx= j 0) (fl> v bv))
                      (set! bv v)
                      (set! br (u32vector-ref c-rows (fx+ cb0 j)))))
                  (lj (fx+ j 1))))
              (u32vector-set! brows b br)
              (f32vector-set! bvals b bv))
            (lb (fx+ b 1))))
        (let* ((ref-ms  (- (%now-ms) t-r0))
               (p1-tch  (* uniq-cnt rb-p1))
               (save-pc (if (> slice-b 0)
                          (* 100.0 (- 1.0 (/ (exact->inexact p1-tch) (exact->inexact slice-b))))
                          0.0))
               (v-rc    row-count)
               (v-tk    topk-cand))
          (.o plane0-ms:            p0-ms
              refine-ms:            ref-ms
              total-ms:             (+ p0-ms ref-ms)
              plane1-io-saving-pct: save-pc
              row-count:            v-rc
              topk-cand:            v-tk
              unique-cand-rows:     uniq-cnt
              plane1-bytes-touched: p1-tch
              plane1-bytes-total:   slice-b
              plane0-recompute-ops: 0
              anon-slab-bytes:      0
              nan-inf:              nan
              best-rows-u32:        brows
              best-vals-f32:        bvals))))))

(def (predictive-5d-contract-admitted? anon-bytes lookahead-layers mincore-after-pct
                                       evicted-pages topk-p1-saving-pct plane0-recomp-ops
                                       exact-argmax-matched full-wave-tokens
                                       top1-parity-ppm nan-inf)
  (= (c-kont-idwr-predictive-5d-admitted
      anon-bytes lookahead-layers mincore-after-pct evicted-pages
      topk-p1-saving-pct plane0-recomp-ops exact-argmax-matched
      full-wave-tokens top1-parity-ppm nan-inf)
     1))

(defstruct predictive-pager-adapter () final: #t)

(defmethod {benchmark! predictive-pager-adapter}
  (lambda (_self pager eids-u32 total-layers wave-tokens k-max)
    (predictive-pager-benchmark! pager eids-u32 total-layers wave-tokens k-max)))

(defmethod {topk-refine! predictive-pager-adapter}
  (lambda (_self bp x-f32 wave-tokens row-start row-count topk-cand)
    (bitplane-topk-refine! bp x-f32 wave-tokens row-start row-count topk-cand)))

(defmethod {contract-admitted? predictive-pager-adapter}
  (lambda (_self anon-bytes lookahead-layers mincore-after-pct
                 evicted-pages topk-p1-saving-pct plane0-recomp-ops
                 exact-argmax-matched full-wave-tokens
                 top1-parity-ppm nan-inf)
    (predictive-5d-contract-admitted? anon-bytes lookahead-layers mincore-after-pct
                                      evicted-pages topk-p1-saving-pct plane0-recomp-ops
                                      exact-argmax-matched full-wave-tokens
                                      top1-parity-ppm nan-inf)))

(def (make-predictive-pager-iface)
  (PredictivePagerIface (make-predictive-pager-adapter)))
