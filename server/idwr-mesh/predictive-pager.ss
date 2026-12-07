;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 7D Epistemic Predictive User-Space Pager (`F_RDADVISE` /
;;; `MADV_WILLNEED` Lookahead + `MADV_FREE`/`MADV_DONTNEED` Eviction + XNU `mincore()`)
;;; & 5D Bit-Plane Progressive Top-K Candidate Refinement
;;; (`server/idwr-mesh/predictive-pager.ss`, `REQ-IDWR-69`).

(export PredictivePager.
        predictive-pager-benchmark!
        bitplane-topk-refine!
        predictive-5d-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu)

(.def (PredictivePager. self)
  engine-id: 'predictive-pager
  role:      'seven-dimensional-predictive-pager-and-5d-topk-refinement)

(def (predictive-pager-benchmark! pager eids-u32 total-layers wave-tokens k-max
                                  lookahead-layers: (lookahead-layers 2)
                                  max-cold-per-layer: (max-cold-per-layer 3))
  (let ((f6  (make-f64vector 6 0.0))
        (u10 (make-u64vector 10 0)))
    (unless (= (c-kont-idwr-predictive-pager-bench
                pager eids-u32 total-layers wave-tokens k-max
                lookahead-layers max-cold-per-layer f6 u10)
               1)
      (error "kont_idwr_predictive_pager_benchmark failed" total-layers lookahead-layers))
    (.o blind-fault-ms:               (f64vector-ref f6 0)
        predictive-fault-ms:          (f64vector-ref f6 1)
        fault-speedup-x:              (f64vector-ref f6 2)
        mincore-before-pct:           (f64vector-ref f6 3)
        mincore-after-prefetch-pct:   (f64vector-ref f6 4)
        evicted-mb:                   (f64vector-ref f6 5)
        layers-tested:                (u64vector-ref u10 0)
        experts-prefetched:           (u64vector-ref u10 1)
        total-16k-pages:              (u64vector-ref u10 2)
        incore-before-pages:          (u64vector-ref u10 3)
        incore-after-prefetch-pages:  (u64vector-ref u10 4)
        evicted-cold-pages:           (u64vector-ref u10 5)
        lookahead-layers:             (u64vector-ref u10 6)
        anon-slab-bytes:              (u64vector-ref u10 7)
        os-page-size:                 (u64vector-ref u10 8)
        nan-inf:                      (u64vector-ref u10 9))))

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
