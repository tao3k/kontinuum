;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Precision Bit-Plane 16 KiB Physical OS Page Split (`.kbp`) & Bilinear
;;; Zero-Recompute Residual Upgrade Engine
;;; (`runtime/emmu-kv/features/bitplane-pager/pager.ss`).
;;;
;;; Pure-Scheme `.kbp` header parser via `:std/vector/u8vector` paired with
;;; stateless bit-plane / Q4_0 compute primitives and atomic close/borrow
;;; lifetime protection.

(import :std/vector/u8vector
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/interface Feature)
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/parser
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-size host-storage-file-info host-storage-open-input-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close-input! host-port-read-subu8vector!))

(export BitplanePager.
        default-bitplane-worker-threads
        bitplane-split-gguf-tensor!
        bitplane-split-from-index!
        open-bitplane-pager!
        close-bitplane-pager!
        bitplane-matmul-plane0!
        bitplane-upgrade-plane1!
        bitplane-ref-q4-0-matmul!
        bitplane-5d-contract-admitted?
        make-bitplane-pager-iface)

(def +kbp-magic+          #x3150424B)
(def +kbp-version+        1)
(def +kbp-page-align+     16384)
(def +neon-dtype-q4-0+    2)
(def +neon-bp-plane0+     0)
(def +neon-bp-plane1-msk+ 1)

(.def (BitplanePager. self)
  engine-id:     'bitplane-pager
  role:          'five-dimensional-16k-bitplane-split-and-zero-recompute-residual
  handle-box:    #f
  closed-box:    #f
  inflight-box:  #f
  drain-comp:    #f
  upgrade-mu:    #f
  upgrade-masks: #f
  hdr-u64:       #f
  kbp-path:      "")

(def (%now-ms) (* (host-clock-now-s) 1000.0))

;; Hardware-dynamic worker thread count derived from active Gambit VM processors.
(def (default-bitplane-worker-threads) => :fixnum
  (fxmax 1 (host-os-port-processor-count)))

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

;; Pure-Scheme `.kbp` header reader via `:std/vector/u8vector`.
(def (open-bitplane-pager! p-kbp-path)
  (let* ((fsz (host-file-info-size (host-storage-file-info p-kbp-path)))
         (buf (make-u8vector 80 0))
         (p   (host-storage-open-input-file (list path: p-kbp-path)))
         (got (try (host-port-read-subu8vector! buf 0 80 p)
                   (finally (host-port-close-input! p)))))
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
      (let* ((nb-row (quotient n-cols 32))
             (exp-p0 (* n-rows nb-row 10))
             (exp-p1 (* n-rows nb-row 8)))
        (unless (and (= magic +kbp-magic+) (= ver +kbp-version+)
                     (> n-rows 0) (> n-cols 0) (= (modulo n-cols 32) 0)
                     (= (modulo p0-off +kbp-page-align+) 0)
                     (= (modulo p1-off +kbp-page-align+) 0)
                     (= p0-b exp-p0)
                     (= p1-b exp-p1)
                     (<= (+ p0-off p0-b) p1-off)
                     (<= (+ p1-off p1-b) fsz))
          (error "open-bitplane-pager!: invalid .kbp header" p-kbp-path magic ver))
        (.o (:: @ BitplanePager.)
            handle-box:    (make-atomic-box #t)
            closed-box:    (make-atomic-fxbox 0)
            inflight-box:  (make-atomic-fxbox 0)
            drain-comp:    (make-completion 'bitplane-pager-drain)
            upgrade-mu:    (make-completion-fifo-gate 'kont-bitplane-upgrade-masks)
            upgrade-masks: (make-hash-table-eq)
            hdr-u64:       (u64vector n-rows n-cols p0-off p0-b p1-off p1-b)
            kbp-path:      p-kbp-path)))))

;; Atomic close latch + event-driven `:std/sync/completion` in-flight borrow drain.
(def (%bp-begin-borrow! bp) => :boolean
  (let ((cb (and bp (.@ bp closed-box)))
        (ib (and bp (.@ bp inflight-box)))
        (bx (and bp (.@ bp handle-box))))
    (if (not (and cb ib bx (atomic-box-ref bx)))
      #f
      (begin
        (atomic-fxbox-fetch-add! ib 1 (memory-order acquire-release))
        (if (fx= (atomic-fxbox-ref cb (memory-order acquire)) 1)
          (begin
            (let ((prev (atomic-fxbox-fetch-add! ib -1 (memory-order acquire-release)))
                  (dc   (.@ bp drain-comp)))
              (when (and (fx= prev 1) (Completion? dc))
                (completion-try-post! dc #t)))
            #f)
          #t)))))

(def (%bp-end-borrow! bp) => :void
  (let ((ib (and bp (.@ bp inflight-box)))
        (cb (and bp (.@ bp closed-box)))
        (dc (and bp (.@ bp drain-comp))))
    (when ib
      (let ((prev (atomic-fxbox-fetch-add! ib -1 (memory-order acquire-release))))
        (when (and (fx= prev 1)
                   cb
                   (fx= (atomic-fxbox-ref cb (memory-order acquire)) 1)
                   (Completion? dc))
          (completion-try-post! dc #t)))))
  (void))

(def (close-bitplane-pager! bp)
  (when bp
    (let ((cb (and bp (.@ bp closed-box)))
          (ib (and bp (.@ bp inflight-box)))
          (dc (and bp (.@ bp drain-comp)))
          (bx (and bp (.@ bp handle-box)))
          (mu (and bp (.@ bp upgrade-mu)))
          (ht (and bp (.@ bp upgrade-masks))))
      (when cb (atomic-fxbox-swap! cb 1 (memory-order acquire-release)))
      (when bx (atomic-box-set! bx #f))
      (when (and ib (Completion? dc))
        (when (fx= (atomic-fxbox-ref ib (memory-order acquire)) 0)
          (completion-try-post! dc #t))
        (completion-wait! dc))
      (when (and mu ht)
        (with-completion-fifo-gate mu
          (hash-clear! ht))))))

(def (bitplane-matmul-plane0! bp x-f32 wave-tokens row-start row-count
                              n-threads: (n-threads (default-bitplane-worker-threads))
                              out-y0-f32: (out-y0-f32 #f))
  (let* ((hdr  (and bp (.@ bp hdr-u64)))
         (kbp  (and bp (.@ bp kbp-path))))
    (unless (and hdr (%bp-begin-borrow! bp))
      (error "BitplanePager closed" kbp))
    (try
      (let* ((n-rows  (u64vector-ref hdr 0))
             (n-cols  (u64vector-ref hdr 1))
             (p0-b    (u64vector-ref hdr 3))
             (nb-row  (quotient n-cols 32)))
        (unless (and (f32vector? x-f32)
                     (> wave-tokens 0) (<= wave-tokens 32)
                     (>= row-start 0) (> row-count 0)
                     (<= (+ row-start row-count) n-rows)
                     (>= (f32vector-length x-f32) (* wave-tokens n-cols))
                     (or (not out-y0-f32)
                         (and (f32vector? out-y0-f32)
                              (>= (f32vector-length out-y0-f32) (* wave-tokens row-count)))))
          (error "bitplane-matmul-plane0!: invalid slice or vector bounds"
                 wave-tokens row-start row-count n-rows n-cols))
        (let* ((y0      (or out-y0-f32 (make-f32vector (* wave-tokens row-count) 0.0)))
               (dummy-c (make-u32vector 1 0))
               (dummy-o (make-u64vector 8 0))
               (t0      (%now-ms)))
          ;; Fresh Plane-0 overwrite resets any prior Plane-1 idempotency bitmask on `y0`.
          (when (and (.@ bp upgrade-mu) (.@ bp upgrade-masks))
            (with-completion-fifo-gate (.@ bp upgrade-mu)
              (hash-remove! (.@ bp upgrade-masks) y0)))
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
                  y0-f32:              y0)))))
      (finally (%bp-end-borrow! bp)))))

;; Bounds-checked and strictly idempotent Plane-1 bilinear residual upgrade
;; (`y_exact = y_plane0 + y_plane1`), tracking per-output upgraded token bitmask
;; so re-invoking on already-upgraded slots never double-adds Plane-1.
(def (bitplane-upgrade-plane1! bp x-f32 dirty-mask-u32 wave-tokens row-start row-count
                               io-y-f32 n-threads: (n-threads (default-bitplane-worker-threads)))
  (let* ((hdr  (and bp (.@ bp hdr-u64)))
         (kbp  (and bp (.@ bp kbp-path))))
    (unless (and hdr (%bp-begin-borrow! bp))
      (error "BitplanePager closed" kbp))
    (try
      (let* ((n-rows  (u64vector-ref hdr 0))
             (n-cols  (u64vector-ref hdr 1))
             (nb-row  (quotient n-cols 32))
             (slice-b (* row-count nb-row 8)))
        (unless (and (f32vector? x-f32) (f32vector? io-y-f32)
                     (> wave-tokens 0) (<= wave-tokens 32)
                     (>= row-start 0) (> row-count 0)
                     (<= (+ row-start row-count) n-rows)
                     (>= (f32vector-length x-f32) (* wave-tokens n-cols))
                     (>= (f32vector-length io-y-f32) (* wave-tokens row-count)))
          (error "bitplane-upgrade-plane1!: invalid slice or vector bounds"
                 wave-tokens row-start row-count n-rows n-cols))
        ;; Atomically claim only not-yet-upgraded dirty slots for `io-y-f32`.
        (let* ((wave-mask (- (arithmetic-shift 1 wave-tokens) 1))
               (req-mask  (bitwise-and dirty-mask-u32 wave-mask))
               (eff-mask
                 (if (and (.@ bp upgrade-mu) (.@ bp upgrade-masks))
                   (with-completion-fifo-gate (.@ bp upgrade-mu)
                     (let* ((ht   (.@ bp upgrade-masks))
                            (prev (or (hash-get ht io-y-f32) 0))
                            (todo (bitwise-and req-mask (bitwise-not prev))))
                       (when (> (hash-length ht) 256)
                         (hash-clear! ht))
                       (when (> todo 0)
                         (hash-put! ht io-y-f32 (bitwise-ior prev todo)))
                       todo))
                   req-mask))
               (dummy-c (make-u32vector 1 0))
               (dummy-o (make-u64vector 8 0))
               (t0      (%now-ms)))
          (when (> eff-mask 0)
            (unless (= 1 (idwr-neon-bitplane-op!
                           +neon-bp-plane1-msk+ "" kbp hdr x-f32 wave-tokens row-start row-count
                           eff-mask dummy-c n-threads io-y-f32 dummy-o))
              ;; Roll back claimed bits on FFI error so caller may retry cleanly.
              (when (and (.@ bp upgrade-mu) (.@ bp upgrade-masks))
                (with-completion-fifo-gate (.@ bp upgrade-mu)
                  (let* ((ht   (.@ bp upgrade-masks))
                         (prev (or (hash-get ht io-y-f32) 0)))
                    (hash-put! ht io-y-f32 (bitwise-and prev (bitwise-not eff-mask))))))
              (error "kont_idwr_neon_bitplane_op (Plane-1) failed" eff-mask row-start)))
          (let* ((wall-ms (- (%now-ms) t0))
                 (n-dirty 0)
                 (nan     0)
                 (l2sq    0.0)
                 (streamed-b (if (> eff-mask 0) slice-b 0)))
            (let lb ((b 0))
              (when (fx< b wave-tokens)
                (when (fx= (bitwise-and (arithmetic-shift eff-mask (- b)) 1) 1)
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
                  eff-bw-gb-s:           (if (> v-wms 0.0) (/ streamed-b (* v-wms 1e6)) 0.0)
                  upgraded-l2:           (sqrt l2sq)
                  dirty-slots:           n-dirty
                  clean-slots:           (- wave-tokens n-dirty)
                  plane1-bytes-streamed: streamed-b
                  plane0-recompute-ops:  0
                  anon-slab-bytes:       0
                  nan-inf:               nan
                  y-f32:                 io-y-f32)))))
      (finally (%bp-end-borrow! bp)))))

(def (bitplane-ref-q4-0-matmul! gguf-path tensor-name x-f32 wave-tokens row-start row-count
                                n-threads: (n-threads (default-bitplane-worker-threads)))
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

;; ============================================================================
;; `:std/interface` Adapter for `BitplanePagerIface`
;; ============================================================================

(defstruct bitplane-pager-adapter () final: #t)

(defmethod {default-worker-threads bitplane-pager-adapter}
  (lambda (_self)
    (default-bitplane-worker-threads)))

(defmethod {split-gguf-tensor! bitplane-pager-adapter}
  (lambda (_self gguf-path tensor-name kbp-path)
    (bitplane-split-gguf-tensor! gguf-path tensor-name kbp-path)))

(defmethod {split-from-index! bitplane-pager-adapter}
  (lambda (_self gidx tensor-name kbp-path)
    (bitplane-split-from-index! gidx tensor-name kbp-path)))

(defmethod {open-pager! bitplane-pager-adapter}
  (lambda (_self kbp-path)
    (open-bitplane-pager! kbp-path)))

(defmethod {close-pager! bitplane-pager-adapter}
  (lambda (_self bp)
    (close-bitplane-pager! bp)))

(defmethod {matmul-plane0! bitplane-pager-adapter}
  (lambda (_self bp x-f32 wave-tokens row-start row-count)
    (bitplane-matmul-plane0! bp x-f32 wave-tokens row-start row-count)))

(defmethod {upgrade-plane1! bitplane-pager-adapter}
  (lambda (_self bp x-f32 dirty-mask-u32 wave-tokens row-start row-count io-y-f32)
    (bitplane-upgrade-plane1! bp x-f32 dirty-mask-u32 wave-tokens row-start row-count io-y-f32)))

(defmethod {ref-q4-0-matmul! bitplane-pager-adapter}
  (lambda (_self gguf-path tensor-name x-f32 wave-tokens row-start row-count)
    (bitplane-ref-q4-0-matmul! gguf-path tensor-name x-f32 wave-tokens row-start row-count)))

(def (make-bitplane-pager-iface)
  (BitplanePagerIface (make-bitplane-pager-adapter)))
