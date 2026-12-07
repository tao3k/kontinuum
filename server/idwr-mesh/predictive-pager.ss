;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Scheme-Foundation Epistemic Predictive Lookahead Pager
;;; (`F_RDADVISE` / `MADV_WILLNEED` Lookahead via Gerbil Actors + `MADV_FREE`/
;;; `MADV_DONTNEED` Eviction + XNU `mincore()`) & Bit-Plane Progressive Top-K
;;; Candidate Refinement (`server/idwr-mesh/predictive-pager.ss`, `REQ-IDWR-69` -> `REQ-IDWR-107`).
;;;   Architecture: Gerbil/Gambit Scheme + native Actors (`spawn`/`thread-send`/
;;;   `thread-receive`) drive 100% of distinct-expert selection, lookahead window
;;;   scheduling, residency telemetry, and proactive cold-page eviction; C exists
;;;   strictly as a stateless atomic syscall sidecar (`csrc/core/idwr_os_sidecar.c`).

(export PredictivePager.
        predictive-pager-benchmark!
        bitplane-topk-refine!
        predictive-5d-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu)

(def +os-span-op-prefetch+ 0)
(def +os-span-op-mincore+  1)
(def +os-span-op-touch+    2)
(def +os-span-op-evict+    3)
(def +os-span-op-unmap+    4)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(.def (PredictivePager. self)
  engine-id: 'predictive-pager
  role:      'scheme-foundation-actor-predictive-pager-and-topk-refinement)

(def (%span-op sp op)
  (c-kont-idwr-os-span-op
    (vector-ref sp 5) (vector-ref sp 0) (vector-ref sp 1)
    (vector-ref sp 2) (vector-ref sp 3) (vector-ref sp 6) op))

(def (%spawn-prefetch-actor spans)
  (spawn
    (lambda ()
      (for-each (lambda (sp) (%span-op sp +os-span-op-prefetch+)) spans)
      'done)))

(def (predictive-pager-benchmark! pager eids-u32 total-layers wave-tokens k-max
                                  lookahead-layers: (lookahead-layers 2)
                                  max-cold-per-layer: (max-cold-per-layer 3))
  (when (or (not pager) (< total-layers 4) (<= wave-tokens 0) (<= k-max 0)
            (<= lookahead-layers 0) (>= lookahead-layers total-layers))
    (error "predictive-pager-benchmark!: invalid dimensions" total-layers lookahead-layers))
  (let* ((cap-c       (max 1 (min 8 (if (<= max-cold-per-layer 0) 2 max-cold-per-layer))))
         (lstride     (* wave-tokens k-max))
         (layer-spans (make-vector total-layers '()))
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
                  (when (= 1 (c-kont-idwr-os-span-mmap pager L e out7))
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
              (pred-touch-ms 0.0)
              (actors (make-vector total-layers #f)))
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
              (let ((th (vector-ref actors L)))
                (when th
                  (thread-join! th)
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
        (let ulp ((L 0))
          (when (< L total-layers)
            (for-each (lambda (sp) (%span-op sp +os-span-op-unmap+)) (vector-ref layer-spans L))
            (ulp (+ L 1))))))))

(def (bitplane-topk-refine! bp x-f32 wave-tokens row-start row-count topk-cand
                            n-threads: (n-threads 8))
  (let* ((h     (unbox (.@ bp handle-box)))
         (_     (unless h (error "BitplanePager closed" (.@ bp kbp-path))))
         (brows (make-u32vector wave-tokens 0))
         (bvals (make-f32vector wave-tokens 0.0))
         (f4    (make-f64vector 4 0.0))
         (u8    (make-u64vector 8 0)))
    (unless (= (c-kont-idwr-bitplane-topk-refine
                h x-f32 wave-tokens row-start row-count topk-cand n-threads
                brows bvals f4 u8)
               1)
      (error "kont_idwr_bitplane_topk_refine failed" row-start row-count topk-cand))
    (.o plane0-ms:            (f64vector-ref f4 0)
        refine-ms:            (f64vector-ref f4 1)
        total-ms:             (f64vector-ref f4 2)
        plane1-io-saving-pct: (f64vector-ref f4 3)
        row-count:            (u64vector-ref u8 0)
        topk-cand:            (u64vector-ref u8 1)
        unique-cand-rows:     (u64vector-ref u8 2)
        plane1-bytes-touched: (u64vector-ref u8 3)
        plane1-bytes-total:   (u64vector-ref u8 4)
        plane0-recompute-ops: (u64vector-ref u8 5)
        anon-slab-bytes:      (u64vector-ref u8 6)
        nan-inf:              (u64vector-ref u8 7)
        best-rows-u32:        brows
        best-vals-f32:        bvals)))

(def (predictive-5d-contract-admitted? anon-bytes lookahead-layers mincore-after-pct
                                       evicted-pages topk-p1-saving-pct plane0-recomp-ops
                                       exact-argmax-matched full-wave-tokens
                                       top1-parity-ppm nan-inf)
  (= (c-kont-idwr-predictive-5d-admitted
      anon-bytes lookahead-layers mincore-after-pct evicted-pages
      topk-p1-saving-pct plane0-recomp-ops exact-argmax-matched
      full-wave-tokens top1-parity-ppm nan-inf)
     1))
