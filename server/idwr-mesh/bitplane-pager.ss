;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 5D Precision Bit-Plane 16 KiB Physical OS Page Split (`.kbp`)
;;; & Strict Bilinear Zero-Recompute Residual Upgrade
;;; (`server/idwr-mesh/bitplane-pager.ss`, `REQ-IDWR-68` -> `REQ-IDWR-114`:
;;; Pure-Scheme `.kbp` header parser via `:std/vector/u8vector` + stateless
;;; Domain-4 ARM64 NEON bit-plane/Q4_0 primitives; ZERO opaque C struct or open/close FFI!).

(export BitplanePager.
        default-bitplane-smp-threads
        bitplane-split-gguf-tensor!
        bitplane-split-from-index!
        open-bitplane-pager!
        close-bitplane-pager!
        bitplane-matmul-plane0!
        bitplane-upgrade-plane1!
        bitplane-ref-q4-0-matmul!
        bitplane-5d-contract-admitted?)

(import :std/vector/u8vector
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/idwr-mesh/scheme-gguf-index)

(def +kbp-magic+          #x3150424B)
(def +kbp-version+        1)
(def +kbp-page-align+     16384)
(def +neon-dtype-q4-0+    2)
(def +neon-bp-plane0+     0)
(def +neon-bp-plane1-msk+ 1)

(.def (BitplanePager. self)
  engine-id:  'bitplane-pager
  role:       'five-dimensional-16k-bitplane-split-and-zero-recompute-residual
  handle-box: #f
  hdr-u64:    #f
  kbp-path:   "")

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

;; Hardware-dynamic True-SMP thread count derived from active Gambit VM cores.
(def (default-bitplane-smp-threads) => :fixnum
  (fxmax 1 (##current-vm-processor-count)))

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

;; Pure-Scheme `.kbp` header reader via `:std/vector/u8vector` (ZERO C open/close FFI!).
(def (open-bitplane-pager! p-kbp-path)
  (let* ((fsz (file-info-size (file-info p-kbp-path)))
         (buf (make-u8vector 80 0))
         (p   (open-input-file (list path: p-kbp-path)))
         (got (try (read-subu8vector buf 0 80 p)
                   (finally (close-input-port p)))))
    (unless (and (>= fsz +kbp-page-align+) (= got 80))
      (error "open-bitplane-pager!: truncated .kbp header" p-kbp-path))
    (let ((magic   (u8vector-u32-native-ref buf 0))
          (ver     (u8vector-u32-native-ref buf 4))
          (n-rows  (u8vector-u64-native-ref buf 8))
          (n-cols  (u8vector-u64-native-ref buf 16))
          (p0-off  (u8vector-u64-native-ref buf 40))
          (p0-b    (u8vector-u64-native-ref buf 48))
          (p1-off  (u8vector-u64-native-ref buf 56))
          (p1-b    (u8vector-u64-native-ref buf 64)))
      (unless (and (= magic +kbp-magic+) (= ver +kbp-version+)
                   (= (modulo p0-off +kbp-page-align+) 0)
                   (= (modulo p1-off +kbp-page-align+) 0)
                   (<= (+ p1-off p1-b) fsz))
        (error "open-bitplane-pager!: invalid .kbp header" p-kbp-path magic ver))
      (.o (:: @ BitplanePager.)
          handle-box: (box #t)
          hdr-u64:    (u64vector n-rows n-cols p0-off p0-b p1-off p1-b)
          kbp-path:   p-kbp-path))))

(def (close-bitplane-pager! bp)
  (let ((bx (and bp (.@ bp handle-box))))
    (when bx (set-box! bx #f))))

(def (bitplane-matmul-plane0! bp x-f32 wave-tokens row-start row-count
                              n-threads: (n-threads (default-bitplane-smp-threads))
                              out-y0-f32: (out-y0-f32 #f))
  (let* ((bx   (.@ bp handle-box))
         (hdr  (.@ bp hdr-u64))
         (kbp  (.@ bp kbp-path)))
    (unless (and bx (unbox bx) hdr)
      (error "BitplanePager closed" kbp))
    (let* ((n-cols  (u64vector-ref hdr 1))
           (p0-b    (u64vector-ref hdr 3))
           (nb-row  (quotient n-cols 32))
           (y0      (or out-y0-f32 (make-f32vector (* wave-tokens row-count) 0.0)))
           (dummy-c (make-u32vector 1 0))
           (dummy-o (make-u64vector 8 0))
           (t0      (%now-ms)))
      (unless (= 1 (idwr-neon-bitplane-op!
                     +neon-bp-plane0+ "" kbp hdr x-f32 wave-tokens row-start row-count
                     0 dummy-c n-threads y0 dummy-o))
        (error "kont_idwr_neon_bitplane_op (Plane-0) failed" row-start row-count))
      (let* ((wall-ms (- (%now-ms) t0))
             (n-out   (* wave-tokens row-count))
             (nan     0)
             (l2sq    0.0))
        (let lp ((i 0))
          (when (fx< i n-out)
            (let ((v (f32vector-ref y0 i)))
              (if (flfinite? v)
                (set! l2sq (fl+ l2sq (fl* v v)))
                (set! nan (fx+ nan 1))))
            (lp (fx+ i 1))))
        (let ((flops    (* 2.0 wave-tokens row-count n-cols))
              (bytes-rd (* 1.0 row-count nb-row 10.0))
              (v-wms    wall-ms)
              (v-rc     row-count)
              (v-wt     wave-tokens))
          (.o wall-ms:             v-wms
              gflops:              (if (> v-wms 0.0) (/ flops (* v-wms 1e6)) 0.0)
              eff-bw-gb-s:         (if (> v-wms 0.0) (/ bytes-rd (* v-wms 1e6)) 0.0)
              y0-l2:               (sqrt l2sq)
              row-count:           v-rc
              wave-tokens:         v-wt
              plane0-mapped-bytes: p0-b
              plane1-mapped-bytes: 0
              anon-slab-bytes:     0
              nan-inf:             nan
              y0-f32:              y0))))))

(def (bitplane-upgrade-plane1! bp x-f32 dirty-mask-u32 wave-tokens row-start row-count
                               io-y-f32 n-threads: (n-threads (default-bitplane-smp-threads)))
  (let* ((bx   (.@ bp handle-box))
         (hdr  (.@ bp hdr-u64))
         (kbp  (.@ bp kbp-path)))
    (unless (and bx (unbox bx) hdr)
      (error "BitplanePager closed" kbp))
    (let* ((n-cols  (u64vector-ref hdr 1))
           (nb-row  (quotient n-cols 32))
           (slice-b (* row-count nb-row 8))
           (dummy-c (make-u32vector 1 0))
           (dummy-o (make-u64vector 8 0))
           (t0      (%now-ms)))
      (unless (= 1 (idwr-neon-bitplane-op!
                     +neon-bp-plane1-msk+ "" kbp hdr x-f32 wave-tokens row-start row-count
                     dirty-mask-u32 dummy-c n-threads io-y-f32 dummy-o))
        (error "kont_idwr_neon_bitplane_op (Plane-1) failed" dirty-mask-u32 row-start))
      (let* ((wall-ms (- (%now-ms) t0))
             (n-dirty 0)
             (nan     0)
             (l2sq    0.0))
        (let lb ((b 0))
          (when (fx< b wave-tokens)
            (when (fx= (bitwise-and (arithmetic-shift dirty-mask-u32 (- b)) 1) 1)
              (set! n-dirty (fx+ n-dirty 1))
              (let ((base (fx* b row-count)))
                (let lr ((r 0))
                  (when (fx< r row-count)
                    (let ((v (f32vector-ref io-y-f32 (fx+ base r))))
                      (if (flfinite? v)
                        (set! l2sq (fl+ l2sq (fl* v v)))
                        (set! nan (fx+ nan 1))))
                    (lr (fx+ r 1))))))
            (lb (fx+ b 1))))
        (let ((flops (* 2.0 n-dirty row-count n-cols))
              (v-wms wall-ms))
          (.o wall-ms:               v-wms
              gflops:                (if (> v-wms 0.0) (/ flops (* v-wms 1e6)) 0.0)
              eff-bw-gb-s:           (if (> v-wms 0.0) (/ slice-b (* v-wms 1e6)) 0.0)
              upgraded-l2:           (sqrt l2sq)
              dirty-slots:           n-dirty
              clean-slots:           (- wave-tokens n-dirty)
              plane1-bytes-streamed: slice-b
              plane0-recompute-ops:  0
              anon-slab-bytes:       0
              nan-inf:               nan
              y-f32:                 io-y-f32))))))

(def (bitplane-ref-q4-0-matmul! gguf-path tensor-name x-f32 wave-tokens row-start row-count
                                n-threads: (n-threads (default-bitplane-smp-threads)))
  (let* ((gidx (if (string? gguf-path)
                 (gguf-parse-header-scheme-cached gguf-path)
                 gguf-path))
         (t    (gguf-index-find gidx tensor-name)))
    (unless (and t (fx= (gguf-tensor-dtype t) +neon-dtype-q4-0+))
      (error "bitplane-ref-q4-0-matmul!: Q4_0 tensor not found" tensor-name))
    (let* ((n-cols (gguf-tensor-d0 t))
           (n-rows (* (gguf-tensor-d1 t) (gguf-tensor-d2 t) (gguf-tensor-d3 t)))
           (yref   (make-f32vector (* wave-tokens row-count) 0.0))
           (t0     (%now-ms)))
      (unless (= 1 (idwr-neon-file-quant-matmul!
                     (gguf-index-path gidx) (gguf-tensor-abs-off t) +neon-dtype-q4-0+
                     n-rows n-cols x-f32 wave-tokens row-start row-count n-threads 0 yref 0))
        (error "kont_idwr_neon_file_quant_matmul (Q4_0 ref) failed" tensor-name))
      (let* ((wall-ms (- (%now-ms) t0))
             (n-out   (* wave-tokens row-count))
             (l2sq    0.0))
        (let lp ((i 0))
          (when (fx< i n-out)
            (let ((v (f32vector-ref yref i)))
              (set! l2sq (fl+ l2sq (fl* v v))))
            (lp (fx+ i 1))))
        (let ((v-wms wall-ms))
          (.o wall-ms: v-wms
              ref-l2:  (sqrt l2sq)
              y-f32:   yref))))))

(def (bitplane-5d-contract-admitted? anon-bytes page-aligned-16k lossless-exact
                                     plane1-mapped-coarse plane0-saving-pct
                                     plane0-recompute-ops plane0-cos-milli
                                     upgraded-parity-ppm dirty-slots wave-tokens nan-inf)
  (= (c-kont-idwr-bitplane-5d-admitted
      anon-bytes page-aligned-16k lossless-exact plane1-mapped-coarse
      plane0-saving-pct plane0-recompute-ops plane0-cos-milli
      upgraded-parity-ppm dirty-slots wave-tokens nan-inf)
     1))
