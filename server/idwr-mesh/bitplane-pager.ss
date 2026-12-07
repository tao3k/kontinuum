;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 5D Precision Bit-Plane 16 KiB Physical OS Page Split (`.kbp`)
;;; & Strict Bilinear Zero-Recompute Residual Upgrade
;;; (`server/idwr-mesh/bitplane-pager.ss`, `REQ-IDWR-68`).

(export BitplanePager.
        bitplane-split-gguf-tensor!
        bitplane-split-from-index!
        open-bitplane-pager!
        close-bitplane-pager!
        bitplane-matmul-plane0!
        bitplane-upgrade-plane1!
        bitplane-ref-q4-0-matmul!
        bitplane-5d-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/scheme-gguf-index)

(.def (BitplanePager. self)
  engine-id:  'bitplane-pager
  role:       'five-dimensional-16k-bitplane-split-and-zero-recompute-residual
  handle-box: #f
  kbp-path:   "")

;; REQ-IDWR-103: Split Q4_0 tensor using a pre-parsed Scheme GGUF index (ZERO C GGUF parsing!).
(def (bitplane-split-from-index! gidx tensor-name kbp-path)
  (let ((u8 (gguf-index->bitplane-split gidx tensor-name kbp-path)))
    (.o n-rows:         (u64vector-ref u8 0)
        n-cols:         (u64vector-ref u8 1)
        src-q4-0-bytes: (u64vector-ref u8 2)
        plane0-off:     (u64vector-ref u8 3)
        plane0-bytes:   (u64vector-ref u8 4)
        plane1-off:     (u64vector-ref u8 5)
        plane1-bytes:   (u64vector-ref u8 6)
        os-page-size:   (u64vector-ref u8 7))))

(def (bitplane-split-gguf-tensor! gguf-path tensor-name kbp-path)
  (let ((gidx (if (string? gguf-path)
                (gguf-parse-header-scheme-cached gguf-path)
                gguf-path)))
    (bitplane-split-from-index! gidx tensor-name kbp-path)))

(def (open-bitplane-pager! kbp-path)
  (let ((h (c-kont-idwr-bitplane-open kbp-path)))
    (unless h (error "kont_idwr_bitplane_open failed" kbp-path))
    (.o (:: @ BitplanePager.)
        handle-box: (box h)
        kbp-path:   kbp-path)))

(def (close-bitplane-pager! bp)
  (let* ((bx (.@ bp handle-box))
         (h  (unbox bx)))
    (when h
      (c-kont-idwr-bitplane-close h)
      (set-box! bx #f))))

(def (bitplane-matmul-plane0! bp x-f32 wave-tokens row-start row-count
                              n-threads: (n-threads 8)
                              out-y0-f32: (out-y0-f32 #f))
  (let* ((h   (unbox (.@ bp handle-box)))
         (_   (unless h (error "BitplanePager closed" (.@ bp kbp-path))))
         (y0  (or out-y0-f32 (make-f32vector (* wave-tokens row-count) 0.0)))
         (f4  (make-f64vector 4 0.0))
         (u6  (make-u64vector 6 0)))
    (unless (= (c-kont-idwr-bitplane-matmul-plane0
                h x-f32 wave-tokens row-start row-count n-threads y0 f4 u6)
               1)
      (error "kont_idwr_bitplane_matmul_plane0 failed" row-start row-count))
    (.o wall-ms:             (f64vector-ref f4 0)
        gflops:              (f64vector-ref f4 1)
        eff-bw-gb-s:         (f64vector-ref f4 2)
        y0-l2:               (f64vector-ref f4 3)
        row-count:           (u64vector-ref u6 0)
        wave-tokens:         (u64vector-ref u6 1)
        plane0-mapped-bytes: (u64vector-ref u6 2)
        plane1-mapped-bytes: (u64vector-ref u6 3)
        anon-slab-bytes:     (u64vector-ref u6 4)
        nan-inf:             (u64vector-ref u6 5)
        y0-f32:              y0)))

(def (bitplane-upgrade-plane1! bp x-f32 dirty-mask-u32 wave-tokens row-start row-count
                               io-y-f32 n-threads: (n-threads 8))
  (let* ((h   (unbox (.@ bp handle-box)))
         (_   (unless h (error "BitplanePager closed" (.@ bp kbp-path))))
         (f4  (make-f64vector 4 0.0))
         (u6  (make-u64vector 6 0)))
    (unless (= (c-kont-idwr-bitplane-upgrade-plane1
                h x-f32 dirty-mask-u32 wave-tokens row-start row-count n-threads io-y-f32 f4 u6)
               1)
      (error "kont_idwr_bitplane_upgrade_plane1 failed" dirty-mask-u32 row-start))
    (.o wall-ms:               (f64vector-ref f4 0)
        gflops:                (f64vector-ref f4 1)
        eff-bw-gb-s:           (f64vector-ref f4 2)
        upgraded-l2:           (f64vector-ref f4 3)
        dirty-slots:           (u64vector-ref u6 0)
        clean-slots:           (u64vector-ref u6 1)
        plane1-bytes-streamed: (u64vector-ref u6 2)
        plane0-recompute-ops:  (u64vector-ref u6 3)
        anon-slab-bytes:       (u64vector-ref u6 4)
        nan-inf:               (u64vector-ref u6 5)
        y-f32:                 io-y-f32)))

(def (bitplane-ref-q4-0-matmul! gguf-path tensor-name x-f32 wave-tokens row-start row-count
                                n-threads: (n-threads 8))
  (let* ((gidx (if (string? gguf-path)
                 (gguf-parse-header-scheme-cached gguf-path)
                 gguf-path))
         (t    (gguf-index-find gidx tensor-name)))
    (unless (and t (fx= (gguf-tensor-dtype t) 2))
      (error "bitplane-ref-q4-0-matmul!: Q4_0 tensor not found" tensor-name))
    (let* ((n-cols (gguf-tensor-d0 t))
           (n-rows (* (gguf-tensor-d1 t) (gguf-tensor-d2 t) (gguf-tensor-d3 t)))
           (yref   (make-f32vector (* wave-tokens row-count) 0.0))
           (f2     (make-f64vector 2 0.0)))
      (unless (= (c-kont-idwr-bitplane-ref-q4-0-matmul
                  (gguf-index-path gidx) (gguf-tensor-abs-off t) n-rows n-cols
                  x-f32 wave-tokens row-start row-count n-threads yref f2)
                 1)
        (error "kont_idwr_bitplane_ref_q4_0_matmul failed" tensor-name))
      (.o wall-ms: (f64vector-ref f2 0)
          ref-l2:  (f64vector-ref f2 1)
          y-f32:   yref))))

(def (bitplane-5d-contract-admitted? anon-bytes page-aligned-16k lossless-exact
                                     plane1-mapped-coarse plane0-saving-pct
                                     plane0-recompute-ops plane0-cos-milli
                                     upgraded-parity-ppm dirty-slots wave-tokens nan-inf)
  (= (c-kont-idwr-bitplane-5d-admitted
      anon-bytes page-aligned-16k lossless-exact plane1-mapped-coarse
      plane0-saving-pct plane0-recompute-ops plane0-cos-milli
      upgraded-parity-ppm dirty-slots wave-tokens nan-inf)
     1))
