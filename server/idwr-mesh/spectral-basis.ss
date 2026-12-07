;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 8D Manifold Holographic Spectral Deduplication —
;;; Pure-Scheme Cyclic Jacobi PCA Orthonormal Basis `V_r` + Compact Q4_0
;;; Per-Expert Spectral Quotient `C_e = W_e V_r^T` + Exact Zero-Recompute
;;; Orthogonal Residual Upgrade (`server/idwr-mesh/spectral-basis.ss`,
;;; `REQ-IDWR-70` / `REQ-IDWR-111`: ZERO C GGUF parser & ZERO C Jacobi FFI!).

(export SpectralBank.
        build-spectral-bank!
        build-spectral-bank-from-index!
        build-spectral-bank-from-context!
        build-spectral-basis-only!
        close-spectral-bank!
        spectral-manifold-forward!
        spectral-orthogonal-upgrade!
        spectral-8d-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/scheme-gguf-index)

(.def (SpectralBank. self)
  engine-id:       'spectral-basis
  role:            'eight-dimensional-router-manifold-spectral-deduplication
  handle-box:      #f
  vr-f32:          #f
  rank-r:          0
  hidden-dim:      0
  rows-per-expert: 0)

;; Pure-Scheme Jacobi PCA + Pure-Numeric Q4_0 projection (ZERO C GGUF parsing!).
(def (build-spectral-bank-from-index! gidx router-tensor exps-tensor r-k n-experts rpe)
  (let-values (((h f4 u6 vr-vec)
                (gguf-index->spectral-bank-build+vr gidx router-tensor exps-tensor
                                                    r-k n-experts rpe)))
    (.o (:: @ SpectralBank.)
        handle-box:          (box h)
        vr-f32:              vr-vec
        rank-r:              (u64vector-ref u6 0)
        hidden-dim:          (u64vector-ref u6 1)
        rows-per-expert:     (u64vector-ref u6 2)
        n-experts-built:     (u64vector-ref u6 3)
        per-expert-fp16-kb:  (u64vector-ref u6 4)
        per-expert-q4-0-kb:  (u64vector-ref u6 5)
        build-ms:            (f64vector-ref f4 0)
        ortho-max-err:       (f64vector-ref f4 1)
        basis-energy-pct:    (f64vector-ref f4 2)
        coeff-compression-x: (f64vector-ref f4 3))))

(def (build-spectral-bank! gguf-path router-tensor exps-tensor r-k n-experts rpe)
  (let ((gidx (if (string? gguf-path)
                (gguf-parse-header-scheme-cached gguf-path)
                gguf-path)))
    (build-spectral-bank-from-index! gidx router-tensor exps-tensor r-k n-experts rpe)))

;; Pure-Scheme Jacobi PCA on live session context + Pure-Numeric Q4_0 projection!
(def (build-spectral-bank-from-context! gguf-path exps-tensor ctx-x-f32 n-ctx-tokens
                                        r-k n-experts rpe)
  (let* ((gidx (if (string? gguf-path)
                 (gguf-parse-header-scheme-cached gguf-path)
                 gguf-path))
         (meta (gguf-index->spectral-exps-wire gidx exps-tensor))
         (hdim (u64vector-ref meta 6)))
    (let-values (((vr-vec oerr epct pca-ms)
                  (scheme-jacobi-orthonormal-basis ctx-x-f32 n-ctx-tokens hdim r-k)))
      (let* ((f4 (make-f64vector 4 0.0))
             (u6 (make-u64vector 6 0))
             (h  (c-kont-idwr-spectral-bank-build-at-offsets
                  (gguf-index-path gidx) meta vr-vec r-k n-experts rpe f4 u6)))
        (unless h (error "kont_idwr_spectral_bank_build_at_offsets (ctx) failed" exps-tensor))
        (.o (:: @ SpectralBank.)
            handle-box:          (box h)
            vr-f32:              vr-vec
            rank-r:              (u64vector-ref u6 0)
            hidden-dim:          (u64vector-ref u6 1)
            rows-per-expert:     (u64vector-ref u6 2)
            n-experts-built:     (u64vector-ref u6 3)
            per-expert-fp16-kb:  (u64vector-ref u6 4)
            per-expert-q4-0-kb:  (u64vector-ref u6 5)
            build-ms:            (+ (f64vector-ref f4 0) pca-ms)
            ortho-max-err:       oerr
            basis-energy-pct:    epct
            coeff-compression-x: (f64vector-ref f4 3))))))

;; 100% Pure-Scheme Quantization-Agnostic Orthonormal Basis (ZERO C FFI!)
(def (build-spectral-basis-only! ctx-x-f32 n-ctx-tokens h-dim r-k)
  (let-values (((vr-vec oerr epct pca-ms)
                (scheme-jacobi-orthonormal-basis ctx-x-f32 n-ctx-tokens h-dim r-k)))
    (.o (:: @ SpectralBank.)
        handle-box:          (box #f)
        vr-f32:              vr-vec
        rank-r:              r-k
        hidden-dim:          h-dim
        rows-per-expert:     0
        n-experts-built:     0
        per-expert-fp16-kb:  (quotient (+ (* r-k h-dim 4) 1023) 1024)
        per-expert-q4-0-kb:  0
        build-ms:            pca-ms
        ortho-max-err:       oerr
        basis-energy-pct:    epct
        coeff-compression-x: 1.0)))

(def (close-spectral-bank! sb)
  (let* ((bx (.@ sb handle-box))
         (h  (and bx (unbox bx))))
    (when h
      (c-kont-idwr-spectral-bank-close h)
      (set-box! bx #f))))

(def (spectral-manifold-forward! sb expert-idx x-f32 wave-tokens)
  (let* ((h   (unbox (.@ sb handle-box)))
         (_   (unless h (error "SpectralBank closed")))
         (M   (.@ sb rows-per-expert))
         (R   (.@ sb rank-r))
         (yp  (make-f32vector (* wave-tokens M) 0.0))
         (z   (make-f32vector (* wave-tokens R) 0.0))
         (f4  (make-f64vector 4 0.0))
         (u6  (make-u64vector 6 0)))
    (unless (= (c-kont-idwr-spectral-manifold-forward h expert-idx x-f32 wave-tokens yp z f4 u6) 1)
      (error "kont_idwr_spectral_manifold_forward failed" expert-idx))
    (.o wall-ms:                 (f64vector-ref f4 0)
        gflops:                  (f64vector-ref f4 1)
        y-par-l2:                (f64vector-ref f4 2)
        basis-proj-ms:           (f64vector-ref f4 3)
        expert-idx:              (u64vector-ref u6 0)
        wave-tokens:             (u64vector-ref u6 1)
        rows-per-expert:         (u64vector-ref u6 2)
        rank-r:                  (u64vector-ref u6 3)
        gguf-cold-bytes-touched: (u64vector-ref u6 4)
        nan-inf:                 (u64vector-ref u6 5)
        y-par-f32:               yp
        z-f32:                   z)))

(def (spectral-orthogonal-upgrade! sb gguf-path _exps-tensor expert-idx x-f32 z-f32
                                   dirty-mask-u32 wave-tokens io-y-f32)
  (let* ((h  (unbox (.@ sb handle-box)))
         (_  (unless h (error "SpectralBank closed")))
         (f4 (make-f64vector 4 0.0))
         (u6 (make-u64vector 6 0)))
    (unless (= (c-kont-idwr-spectral-ortho-upgrade
                h gguf-path expert-idx x-f32 z-f32
                dirty-mask-u32 wave-tokens io-y-f32 f4 u6)
               1)
      (error "kont_idwr_spectral_orthogonal_upgrade failed" expert-idx))
    (.o wall-ms:                (f64vector-ref f4 0)
        ortho-x-ratio:          (f64vector-ref f4 1)
        upgraded-l2:            (f64vector-ref f4 2)
        gflops:                 (f64vector-ref f4 3)
        dirty-slots:            (u64vector-ref u6 0)
        clean-slots:            (u64vector-ref u6 1)
        gguf-bytes-streamed:    (u64vector-ref u6 2)
        manifold-recompute-ops: (u64vector-ref u6 3)
        anon-slab-bytes:        (u64vector-ref u6 4)
        nan-inf:                (u64vector-ref u6 5)
        y-f32:                  io-y-f32)))

(def (spectral-8d-contract-admitted? anon-bytes ortho-err-ppm coeff-comp-x
                                     cold-bytes-touched manifold-cos-milli
                                     manifold-recomp-ops upgraded-parity-ppm
                                     dirty-slots wave-tokens nan-inf)
  (= (c-kont-idwr-spectral-8d-admitted
      anon-bytes ortho-err-ppm coeff-comp-x cold-bytes-touched
      manifold-cos-milli manifold-recomp-ops upgraded-parity-ppm
      dirty-slots wave-tokens nan-inf)
     1))
