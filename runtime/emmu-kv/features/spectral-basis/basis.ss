;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 8D Manifold Holographic Spectral Deduplication —
;;; 100% Scheme-Owned Spectral Bank (`vr-f32` + `coeffs-f32` in Scheme!)
;;; driven over the stateless Domain-4 ARM64 NEON sidecar
;;; (`runtime/emmu-kv/features/spectral-basis/basis.ss`:
;;; ZERO C `kont_idwr_spectral_bank_t` struct, ZERO C `open`/`close` FFI!).

(export (import: "types.ss")
        make-spectral-basis-iface
         SpectralBank.
        build-spectral-bank!
        build-spectral-bank-from-index!
        build-spectral-bank-from-context!
        build-spectral-basis-only!
        close-spectral-bank!
        spectral-manifold-forward!
        spectral-orthogonal-upgrade!
        spectral-8d-contract-admitted?)

(import :std/sync/atomic :std/interface
        "types.ss"
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(def +neon-gemm-trans-b+ 1)
(def +neon-gemm-sub+     4)
(def +neon-dtype-q4-0+   2)
(def +neon-qm-trans-out+ 2)

(.def (SpectralBank. self)
  engine-id:            'spectral-basis
  role:                 'eight-dimensional-router-manifold-spectral-deduplication
  handle-box:           #f
  vr-f32:               #f
  coeffs-f32:           #f
  rank-r:               0
  hidden-dim:           0
  rows-per-expert:      0
  full-rows-per-expert: 0
  n-experts-built:      0
  et-file-off:          0
  et-dtype:             0)

(def (%now-ms) (* (host-clock-now-s) 1000.0))

;; Pure-Scheme Jacobi PCA + Stateless 8-Thread ARM64 NEON Q4_0 Quotient Projection
;; (`C_e = W_e V_r^T`, ZERO opaque C struct, ZERO C `malloc`/`free`!).
(def (%build-coeffs-neon! gguf-path meta vr-vec r-k n-experts rpe)
  (let* ((et-off   (u64vector-ref meta 5))
         (H        (u64vector-ref meta 6))
         (R-exp    (u64vector-ref meta 7))
         (E-tot    (u64vector-ref meta 8))
         (et-dtype (u64vector-ref meta 9)))
    (unless (and (= et-dtype +neon-dtype-q4-0+) (> H 0) (= (modulo H 32) 0)
                 (> r-k 0) (> n-experts 0) (<= n-experts E-tot)
                 (> rpe 0) (<= rpe R-exp))
      (error "build-spectral-bank: invalid Q4_0 expert geometry" H R-exp E-tot et-dtype))
    (let* ((t0        (%now-ms))
           (row-bytes (* (quotient H 32) 18))
           (exp-bytes (* R-exp row-bytes))
           (coeffs    (make-f32vector (* n-experts rpe r-k) 0.0)))
      (let lp ((e 0))
        (when (< e n-experts)
          (unless (= 1 (idwr-neon-file-quant-matmul!
                         gguf-path (+ et-off (* e exp-bytes)) +neon-dtype-q4-0+
                         R-exp H vr-vec r-k 0 rpe 8 +neon-qm-trans-out+
                         coeffs (* e rpe r-k)))
            (error "kont_idwr_neon_file_quant_matmul failed building spectral coeffs" e))
          (lp (+ e 1))))
      (let* ((proj-ms  (- (%now-ms) t0))
             (fp16-b   (* rpe r-k 2))
             (q4-b     (* rpe row-bytes))
             (comp-x   (if (> fp16-b 0) (/ (exact->inexact q4-b) (exact->inexact fp16-b)) 1.0)))
        (values coeffs et-off R-exp et-dtype H proj-ms
                (quotient (+ fp16-b 1023) 1024)
                (quotient (+ q4-b 1023) 1024)
                comp-x)))))

(def (build-spectral-bank-from-index! gidx router-tensor exps-tensor r-k n-experts rpe)
  (let-values (((g-f32 n-rows h-dim) (gguf-index-read-f32-tensor gidx router-tensor)))
    (let-values (((vr-vec oerr epct pca-ms) (scheme-jacobi-orthonormal-basis g-f32 n-rows h-dim r-k)))
      (let ((meta (gguf-index->spectral-meta-wire gidx router-tensor exps-tensor)))
        (let-values (((coeffs v-et-off R-exp v-et-dt H proj-ms fp16-kb q4-kb comp-x)
                      (%build-coeffs-neon! (gguf-index-path gidx) meta vr-vec r-k n-experts rpe)))
          (.o (:: @ SpectralBank.)
              handle-box:           (make-atomic-box #t)
              vr-f32:               vr-vec
              coeffs-f32:           coeffs
              rank-r:               r-k
              hidden-dim:           H
              rows-per-expert:      rpe
              full-rows-per-expert: R-exp
              n-experts-built:      n-experts
              et-file-off:          v-et-off
              et-dtype:             v-et-dt
              per-expert-fp16-kb:   fp16-kb
              per-expert-q4-0-kb:   q4-kb
              build-ms:             (+ proj-ms pca-ms)
              ortho-max-err:        oerr
              basis-energy-pct:     epct
              coeff-compression-x:  comp-x))))))

(def (build-spectral-bank! gguf-path router-tensor exps-tensor r-k n-experts rpe)
  (let ((gidx (if (string? gguf-path)
                (gguf-parse-header-scheme-cached gguf-path)
                gguf-path)))
    (build-spectral-bank-from-index! gidx router-tensor exps-tensor r-k n-experts rpe)))

(def (build-spectral-bank-from-context! gguf-path exps-tensor ctx-x-f32 n-ctx-tokens
                                        r-k n-experts rpe)
  (let* ((gidx (if (string? gguf-path)
                 (gguf-parse-header-scheme-cached gguf-path)
                 gguf-path))
         (meta (gguf-index->spectral-exps-wire gidx exps-tensor))
         (hdim (u64vector-ref meta 6)))
    (let-values (((vr-vec oerr epct pca-ms)
                  (scheme-jacobi-orthonormal-basis ctx-x-f32 n-ctx-tokens hdim r-k)))
      (let-values (((coeffs v-et-off R-exp v-et-dt H proj-ms fp16-kb q4-kb comp-x)
                    (%build-coeffs-neon! (gguf-index-path gidx) meta vr-vec r-k n-experts rpe)))
        (.o (:: @ SpectralBank.)
            handle-box:           (make-atomic-box #t)
            vr-f32:               vr-vec
            coeffs-f32:           coeffs
            rank-r:               r-k
            hidden-dim:           H
            rows-per-expert:      rpe
            full-rows-per-expert: R-exp
            n-experts-built:      n-experts
            et-file-off:          v-et-off
            et-dtype:             v-et-dt
            per-expert-fp16-kb:   fp16-kb
            per-expert-q4-0-kb:   q4-kb
            build-ms:             (+ proj-ms pca-ms)
            ortho-max-err:        oerr
            basis-energy-pct:     epct
            coeff-compression-x:  comp-x)))))

;; 100% Pure-Scheme Quantization-Agnostic Orthonormal Basis (ZERO C FFI!)
(def (build-spectral-basis-only! ctx-x-f32 n-ctx-tokens h-dim r-k)
  (let-values (((vr-vec oerr epct pca-ms)
                (scheme-jacobi-orthonormal-basis ctx-x-f32 n-ctx-tokens h-dim r-k)))
    (.o (:: @ SpectralBank.)
        handle-box:           (make-atomic-box #f)
        vr-f32:               vr-vec
        coeffs-f32:           #f
        rank-r:               r-k
        hidden-dim:           h-dim
        rows-per-expert:      0
        full-rows-per-expert: 0
        n-experts-built:      0
        et-file-off:          0
        et-dtype:             0
        per-expert-fp16-kb:   (quotient (+ (* r-k h-dim 4) 1023) 1024)
        per-expert-q4-0-kb:   0
        build-ms:             pca-ms
        ortho-max-err:        oerr
        basis-energy-pct:     epct
        coeff-compression-x:  1.0)))

(def (close-spectral-bank! sb)
  (let ((bx (and sb (.@ sb handle-box))))
    (when bx (atomic-box-set! bx #f))))

(def (spectral-manifold-forward! sb expert-idx x-f32 wave-tokens)
  (let* ((bx     (.@ sb handle-box))
         (vr     (.@ sb vr-f32))
         (coeffs (.@ sb coeffs-f32))
         (M      (.@ sb rows-per-expert))
         (R      (.@ sb rank-r))
         (H      (.@ sb hidden-dim))
         (n-exp  (.@ sb n-experts-built)))
    (unless (and bx (atomic-box-ref bx) vr coeffs (< expert-idx n-exp) (> wave-tokens 0))
      (error "SpectralBank closed or invalid expert-idx" expert-idx))
    (let* ((t0  (%now-ms))
           (z   (make-f32vector (* wave-tokens R) 0.0))
           (yp  (make-f32vector (* wave-tokens M) 0.0))
           (_   (unless (= 1 (idwr-neon-f32-gemm!
                               x-f32 0 vr 0 wave-tokens R H +neon-gemm-trans-b+ z 0))
                  (error "spectral-manifold-forward!: z = x * V_r^T failed")))
           (proj-ms (- (%now-ms) t0))
           (_   (unless (= 1 (idwr-neon-f32-gemm!
                               z 0 coeffs (* expert-idx M R) wave-tokens M R +neon-gemm-trans-b+ yp 0))
                  (error "spectral-manifold-forward!: y_par = z * C_e^T failed")))
           (wall-ms (- (%now-ms) t0))
           (n-out   (* wave-tokens M))
           (nan     0)
           (l2sq    0.0))
      (let lp ((i 0))
        (when (fx< i n-out)
          (let ((v (f32vector-ref yp i)))
            (if (flfinite? v)
              (set! l2sq (fl+ l2sq (fl* v v)))
              (set! nan (fx+ nan 1))))
          (lp (fx+ i 1))))
      (let ((flops (* 2.0 wave-tokens (+ (* R H) (* M R))))
            (v-wms wall-ms)
            (v-ei  expert-idx)
            (v-wt  wave-tokens))
        (.o wall-ms:                 v-wms
            gflops:                  (if (> v-wms 0.0) (/ flops (* v-wms 1e6)) 0.0)
            y-par-l2:                (sqrt l2sq)
            basis-proj-ms:           proj-ms
            expert-idx:              v-ei
            wave-tokens:             v-wt
            rows-per-expert:         M
            rank-r:                  R
            gguf-cold-bytes-touched: 0
            nan-inf:                 nan
            y-par-f32:               yp
            z-f32:                   z)))))

(def (spectral-orthogonal-upgrade! sb gguf-path _exps-tensor expert-idx x-f32 z-f32
                                   dirty-mask-u32 wave-tokens io-y-f32)
  (let* ((bx     (.@ sb handle-box))
         (vr     (.@ sb vr-f32))
         (R      (.@ sb rank-r))
         (H      (.@ sb hidden-dim))
         (M      (.@ sb rows-per-expert))
         (R-exp  (.@ sb full-rows-per-expert))
         (n-exp  (.@ sb n-experts-built))
         (et-off (.@ sb et-file-off)))
    (unless (and bx (atomic-box-ref bx) vr (< expert-idx n-exp) (> wave-tokens 0) (<= wave-tokens 32))
      (error "spectral-orthogonal-upgrade!: SpectralBank closed or invalid" expert-idx))
    (let ((dlist (let lp ((b 0) (acc '()))
                   (if (fx< b wave-tokens)
                     (if (fx= (bitwise-and (arithmetic-shift dirty-mask-u32 (- b)) 1) 1)
                       (lp (fx+ b 1) (cons b acc))
                       (lp (fx+ b 1) acc))
                     (reverse acc)))))
      (when (null? dlist)
        (error "spectral-orthogonal-upgrade!: empty dirty mask" dirty-mask-u32))
      (let* ((t0       (%now-ms))
             (n-dirty  (length dlist))
             (dvec     (list->vector dlist))
             (x-perp   (make-f32vector (* n-dirty H) 0.0))
             (z-dirty  (make-f32vector (* n-dirty R) 0.0))
             (x-nsq    0.0)
             (xp-nsq   0.0))
        ;; Gather dirty rows of x and z
        (let lp ((i 0))
          (when (fx< i n-dirty)
            (let* ((b   (vector-ref dvec i))
                   (xb0 (fx* b H)) (xp0 (fx* i H))
                   (zb0 (fx* b R)) (zd0 (fx* i R)))
              (let ld ((d 0))
                (when (fx< d H)
                  (let ((v (f32vector-ref x-f32 (fx+ xb0 d))))
                    (f32vector-set! x-perp (fx+ xp0 d) v)
                    (set! x-nsq (fl+ x-nsq (fl* v v))))
                  (ld (fx+ d 1))))
              (let lk ((k 0))
                (when (fx< k R)
                  (f32vector-set! z-dirty (fx+ zd0 k) (f32vector-ref z-f32 (fx+ zb0 k)))
                  (lk (fx+ k 1)))))
            (lp (fx+ i 1))))
        ;; x_perp -= z_dirty * V_r via stateless ARM64 NEON GEMM!
        (unless (= 1 (idwr-neon-f32-gemm!
                       z-dirty 0 vr 0 n-dirty H R +neon-gemm-sub+ x-perp 0))
          (error "spectral-orthogonal-upgrade!: NEON x_perp subtract failed"))
        (let lp ((i 0) (n (* n-dirty H)))
          (when (fx< i n)
            (let ((v (f32vector-ref x-perp i)))
              (set! xp-nsq (fl+ xp-nsq (fl* v v))))
            (lp (fx+ i 1) n)))
        ;; Stateless 8-thread zero-copy Q4_0 matmul: dy = W_e * x_perp
        (let* ((row-bytes (* (quotient H 32) 18))
               (exp-bytes (* R-exp row-bytes))
               (slice-off (+ et-off (* expert-idx exp-bytes)))
               (slice-len (* M row-bytes))
               (dy-f32    (make-f32vector (* n-dirty M) 0.0))
               (_         (unless (= 1 (idwr-neon-file-quant-matmul!
                                         gguf-path slice-off +neon-dtype-q4-0+
                                         R-exp H x-perp n-dirty 0 M 8 0 dy-f32 0))
                            (error "spectral-orthogonal-upgrade!: NEON Q4_0 matmul failed")))
               (nan       0)
               (l2sq      0.0))
          ;; Zero-recompute residual accumulation into dirty slots ONLY!
          (let li ((i 0))
            (when (fx< i n-dirty)
              (let* ((b   (vector-ref dvec i))
                     (yb0 (fx* b M))
                     (dy0 (fx* i M)))
                (let lr ((r 0))
                  (when (fx< r M)
                    (let ((v (fl+ (f32vector-ref io-y-f32 (fx+ yb0 r))
                                  (f32vector-ref dy-f32   (fx+ dy0 r)))))
                      (f32vector-set! io-y-f32 (fx+ yb0 r) v)
                      (if (flfinite? v)
                        (set! l2sq (fl+ l2sq (fl* v v)))
                        (set! nan (fx+ nan 1))))
                    (lr (fx+ r 1)))))
              (li (fx+ i 1))))
          (let* ((v-wms (- (%now-ms) t0))
                 (flops (* 2.0 n-dirty M H)))
            (.o wall-ms:                v-wms
                ortho-x-ratio:          (if (> x-nsq 1e-12) (sqrt (/ xp-nsq x-nsq)) 0.0)
                upgraded-l2:            (sqrt l2sq)
                gflops:                 (if (> v-wms 0.0) (/ flops (* v-wms 1e6)) 0.0)
                dirty-slots:            n-dirty
                clean-slots:            (- wave-tokens n-dirty)
                gguf-bytes-streamed:    slice-len
                manifold-recompute-ops: 0
                anon-slab-bytes:        0
                nan-inf:                nan
                y-f32:                  io-y-f32)))))))

(def (spectral-8d-contract-admitted? anon-bytes ortho-err-ppm coeff-comp-x
                                     cold-bytes-touched manifold-cos-milli
                                     manifold-recomp-ops upgraded-parity-ppm
                                     dirty-slots wave-tokens nan-inf)
  (= (c-kont-idwr-spectral-8d-admitted
      anon-bytes ortho-err-ppm coeff-comp-x cold-bytes-touched
      manifold-cos-milli manifold-recomp-ops upgraded-parity-ppm
      dirty-slots wave-tokens nan-inf)
     1))

(defstruct spectral-basis-adapter () final: #t)

(defmethod {build-from-index! spectral-basis-adapter}
  (lambda (_self gidx router-tensor exps-tensor r-k n-experts rpe)
    (build-spectral-bank-from-index! gidx router-tensor exps-tensor r-k n-experts rpe)))

(defmethod {build! spectral-basis-adapter}
  (lambda (_self gguf-path router-tensor exps-tensor r-k n-experts rpe)
    (build-spectral-bank! gguf-path router-tensor exps-tensor r-k n-experts rpe)))

(defmethod {build-from-context! spectral-basis-adapter}
  (lambda (_self gguf-path exps-tensor ctx-x-f32 n-ctx-tokens r-k n-experts rpe)
    (build-spectral-bank-from-context! gguf-path exps-tensor ctx-x-f32 n-ctx-tokens r-k n-experts rpe)))

(defmethod {build-basis-only! spectral-basis-adapter}
  (lambda (_self ctx-x-f32 n-ctx-tokens h-dim r-k)
    (build-spectral-basis-only! ctx-x-f32 n-ctx-tokens h-dim r-k)))

(defmethod {close! spectral-basis-adapter}
  (lambda (_self sb)
    (close-spectral-bank! sb)))

(defmethod {manifold-forward! spectral-basis-adapter}
  (lambda (_self sb expert-idx x-f32 wave-tokens)
    (spectral-manifold-forward! sb expert-idx x-f32 wave-tokens)))

(defmethod {orthogonal-upgrade! spectral-basis-adapter}
  (lambda (_self sb gguf-path exps-tensor expert-idx x-f32 z-f32
                 dirty-mask-u32 wave-tokens io-y-f32)
    (spectral-orthogonal-upgrade! sb gguf-path exps-tensor expert-idx x-f32 z-f32
                                  dirty-mask-u32 wave-tokens io-y-f32)))

(def (make-spectral-basis-iface)
  (SpectralBasisIface (make-spectral-basis-adapter)))
