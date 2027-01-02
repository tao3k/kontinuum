;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Zero-Copy Layer-Streaming Dense Skeleton + Real GGUF
;;; F32 NEON Router & Shared-Expert FFN (`runtime/wavefront/features/dense-router/router.ss`):
;;; Pure-Scheme layer orchestration, Softmax,
;;; Top-K, SwiGLU, and RMSNorm over stateless `c-kont-idwr-neon-file-quant-matmul`;
;;; ZERO opaque `kont_idwr_zc_dense_router_t` C struct or open/close FFI!).

(export (import: "types.ss")
        make-dense-router-iface
         ZeroCopyDenseRouter.
        open-zerocopy-dense-router!
        open-zerocopy-dense-router-from-index!
        close-zerocopy-dense-router!
        run-zerocopy-dense-router-all!
        idwr-zc-dense-router-admitted?)

(import :std/sync/atomic :std/interface
        "types.ss"
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(def +zdr-layer-words+ 17)
(def +zdr-page-align+  16384)
(def +zdr-dtype-f32+   0)

(.def (ZeroCopyDenseRouter. self)
  engine-id:         'zerocopy-dense-router
  role:              'zero-copy-layer-streaming-dense-skeleton-and-real-gguf-router
  handle-box:        #f
  gguf-path:         ""
  model-id:          "unknown"
  layers:            0
  hidden-dim:        0
  n-experts:         0
  sh-ffn-dim:        0
  total-dense-bytes: 0
  layers-wire-u64:   #f)

(def (%now-ms) (* (host-clock-now-s) 1000.0))

(def (%page-round-up bytes)
  (let ((ps +zdr-page-align+))
    (* (quotient (+ bytes (- ps 1)) ps) ps)))

;; Unpack 4-word tensor locator from `layers-wire-u64` at `off`:
;;   [0]=abs_off, [1]=byte_len, [2]=dim0|(dim1<<32), [3]=dtype|(present<<32)
(def (%tloc-off  w o) (u64vector-ref w o))
(def (%tloc-len  w o) (u64vector-ref w (fx+ o 1)))
(def (%tloc-d0   w o) (bitwise-and (u64vector-ref w (fx+ o 2)) #xffffffff))
(def (%tloc-d1   w o) (arithmetic-shift (u64vector-ref w (fx+ o 2)) -32))
(def (%tloc-dt   w o) (bitwise-and (u64vector-ref w (fx+ o 3)) #xffffffff))
(def (%tloc-pres w o) (arithmetic-shift (u64vector-ref w (fx+ o 3)) -32))

;; Pure-Scheme open from a shared GGUF index (ZERO C FFI, ZERO persistent fd!).
(def (open-zerocopy-dense-router-from-index! gidx p-model-id p-layers)
  (let-values (((lw tot-b) (gguf-index->dense-router-wire gidx p-layers)))
    (let* ((H  (%tloc-d0 lw 0))
           (E  (%tloc-d1 lw 0))
           (F  (if (= (%tloc-pres lw 4) 1) (%tloc-d1 lw 4) 0)))
      (unless (and (> p-layers 0) (> H 0) (> E 0) (= (%tloc-pres lw 0) 1)
                   (= (%tloc-dt lw 0) +zdr-dtype-f32+))
        (error "open-zerocopy-dense-router-from-index!: invalid router geometry" p-model-id H E))
      (.o (:: @ ZeroCopyDenseRouter.)
          handle-box:        (make-atomic-box #t)
          gguf-path:         (gguf-index-path gidx)
          model-id:          p-model-id
          layers:            p-layers
          hidden-dim:        H
          n-experts:         E
          sh-ffn-dim:        F
          total-dense-bytes: tot-b
          layers-wire-u64:   lw))))

(def (open-zerocopy-dense-router! p-gguf-path p-model-id p-layers)
  (let ((gidx (if (string? p-gguf-path)
                (gguf-parse-header-scheme-cached p-gguf-path)
                p-gguf-path)))
    (open-zerocopy-dense-router-from-index! gidx p-model-id p-layers)))

(def (close-zerocopy-dense-router! dr)
  (when dr
    (let ((bx (.@ dr handle-box)))
      (when bx (atomic-box-set! bx #f)))))

(def (run-zerocopy-dense-router-all! dr emb-wave-f32 wave-tokens k-max
                                     (out-hidden-f32 #f))
  (let* ((bx     (.@ dr handle-box))
         (gguf   (.@ dr gguf-path))
         (layers (.@ dr layers))
         (H      (.@ dr hidden-dim))
         (E      (.@ dr n-experts))
         (F      (.@ dr sh-ffn-dim))
         (tot-b  (.@ dr total-dense-bytes))
         (lw     (.@ dr layers-wire-u64)))
    (unless (and bx (atomic-box-ref bx) lw (> wave-tokens 0) (> k-max 0) (<= k-max E))
      (error "ZeroCopyDenseRouter closed or invalid" (.@ dr model-id) wave-tokens k-max))
    (let* ((act-n    (* wave-tokens H))
           (cur-h    (make-f32vector act-n 0.0))
           (_        (let lp ((i 0))
                       (when (fx< i act-n)
                         (f32vector-set! cur-h i (f32vector-ref emb-wave-f32 i))
                         (lp (fx+ i 1)))))
           (lstride  (* wave-tokens k-max))
           (eids     (make-u32vector (* layers lstride) 0))
           (wts      (make-f32vector (* layers lstride) 0.0))
           (logits   (make-f32vector (* wave-tokens E) 0.0))
           (probs    (make-f64vector E 0.0))
           (used     (make-u8vector E 0))
           (seen2    (make-u8vector E 0))
           (sh-g     (and (> F 0) (make-f32vector F 0.0)))
           (sh-u     (and (> F 0) (make-f32vector F 0.0)))
           (sh-d     (and (> F 0) (make-f32vector H 0.0)))
           (h0-tmp   (and (> F 0) (make-f32vector H 0.0)))
           (t0       (%now-ms))
           (peak-win 0)
           (peak-db  0)
           (tot-u2   0)
           (mass3-s  0.0))
      (let loop-L ((L 0))
        (when (fx< L layers)
          (let* ((lo    (fx* L +zdr-layer-words+))
                 (ldb   (u64vector-ref lw (fx+ lo 16)))
                 (r-off (%tloc-off lw lo))
                 (r-len (%tloc-len lw lo))
                 (lwin  (%page-round-up r-len)))
            (when (> ldb peak-db) (set! peak-db ldb))
            ;; 1. Stateless ARM64 NEON F32 Router Matmul: logits[wave_tokens, E]
            (unless (= 1 (idwr-neon-file-quant-matmul!
                           gguf r-off +zdr-dtype-f32+ E H cur-h wave-tokens 0 E 4 0 logits 0))
              (error "ZeroCopyDenseRouter NEON F32 router matmul failed" L))
            ;; Reset seen_top2
            (let lz ((e 0))
              (when (fx< e E) (u8vector-set! seen2 e 0) (lz (fx+ e 1))))
            ;; Pure-Scheme numerically stable Softmax + exact Top-K per token
            (let loop-b ((b 0))
              (when (fx< b wave-tokens)
                (let* ((lb0 (fx* b E))
                       (mx  (let lm ((e 0) (m -1e30))
                              (if (fx< e E)
                                (let ((v (f32vector-ref logits (fx+ lb0 e))))
                                  (lm (fx+ e 1) (if (fl> v m) v m)))
                                m)))
                       (s-exp (let le ((e 0) (s 0.0))
                                (if (fx< e E)
                                  (let ((ex (flexp (fl- (f32vector-ref logits (fx+ lb0 e)) mx))))
                                    (f64vector-set! probs e ex)
                                    (u8vector-set! used e 0)
                                    (le (fx+ e 1) (fl+ s ex)))
                                  s)))
                       (inv-s (if (fl> s-exp 1e-12) (fl/ 1.0 s-exp) (fl/ 1.0 (exact->inexact E)))))
                  (let ln ((e 0))
                    (when (fx< e E)
                      (f64vector-set! probs e (fl* (f64vector-ref probs e) inv-s))
                      (ln (fx+ e 1))))
                  (let ((eb0   (fx+ (fx* L lstride) (fx* b k-max)))
                        (tksum 0.0)
                        (t3sum 0.0)
                        (k3    (if (fx< k-max 3) k-max 3)))
                    (let lk ((k 0))
                      (when (fx< k k-max)
                        (let ((best 0) (bv -1.0))
                          (let le ((e 0))
                            (when (fx< e E)
                              (when (fx= (u8vector-ref used e) 0)
                                (let ((p (f64vector-ref probs e)))
                                  (when (fl> p bv) (set! bv p) (set! best e))))
                              (le (fx+ e 1))))
                          (u8vector-set! used best 1)
                          (u32vector-set! eids (fx+ eb0 k) best)
                          (f32vector-set! wts  (fx+ eb0 k) bv)
                          (set! tksum (fl+ tksum bv))
                          (when (fx< k k3) (set! t3sum (fl+ t3sum bv)))
                          (when (fx< k 2)  (u8vector-set! seen2 best 1)))
                        (lk (fx+ k 1))))
                    (when (fl> tksum 1e-12)
                      (set! mass3-s (fl+ mass3-s (fl/ t3sum tksum))))))
                (loop-b (fx+ b 1))))
            (let lc ((e 0))
              (when (fx< e E)
                (when (fx= (u8vector-ref seen2 e) 1) (set! tot-u2 (fx+ tot-u2 1)))
                (lc (fx+ e 1))))
            ;; 2. Stateless ARM64 NEON Shared-Expert SwiGLU on Token 0 + RMSNorm!
            (when (and (> F 0)
                       (= (%tloc-pres lw (fx+ lo 4))  1)
                       (= (%tloc-pres lw (fx+ lo 8))  1)
                       (= (%tloc-pres lw (fx+ lo 12)) 1))
              (let ((g-off (%tloc-off lw (fx+ lo 4)))  (g-dt (%tloc-dt lw (fx+ lo 4)))
                    (u-off (%tloc-off lw (fx+ lo 8)))  (u-dt (%tloc-dt lw (fx+ lo 8)))
                    (d-off (%tloc-off lw (fx+ lo 12))) (d-dt (%tloc-dt lw (fx+ lo 12))))
                (set! lwin (+ lwin
                              (%page-round-up (%tloc-len lw (fx+ lo 4)))
                              (%page-round-up (%tloc-len lw (fx+ lo 8)))
                              (%page-round-up (%tloc-len lw (fx+ lo 12)))))
                (let lh ((d 0))
                  (when (fx< d H) (f32vector-set! h0-tmp d (f32vector-ref cur-h d)) (lh (fx+ d 1))))
                (unless (and (= 1 (idwr-neon-file-quant-matmul! gguf g-off g-dt F H h0-tmp 1 0 F 4 0 sh-g 0))
                             (= 1 (idwr-neon-file-quant-matmul! gguf u-off u-dt F H h0-tmp 1 0 F 4 0 sh-u 0)))
                  (error "ZeroCopyDenseRouter NEON Shared-Expert gate/up failed" L))
                ;; SiLU(g) * u in pure Scheme
                (let lf ((f 0))
                  (when (fx< f F)
                    (let* ((gv   (f32vector-ref sh-g f))
                           (uv   (f32vector-ref sh-u f))
                           (silu (fl/ gv (fl+ 1.0 (flexp (fl- gv))))))
                      (f32vector-set! sh-g f (fl* silu uv)))
                    (lf (fx+ f 1))))
                (unless (= 1 (idwr-neon-file-quant-matmul! gguf d-off d-dt H F sh-g 1 0 H 4 0 sh-d 0))
                  (error "ZeroCopyDenseRouter NEON Shared-Expert down failed" L))
                ;; Residual + RMSNorm
                (let ((sq 0.0))
                  (let ld ((d 0))
                    (when (fx< d H)
                      (let ((v (fl+ (f32vector-ref cur-h d) (fl* 0.05 (f32vector-ref sh-d d)))))
                        (f32vector-set! cur-h d v)
                        (set! sq (fl+ sq (fl* v v))))
                      (ld (fx+ d 1))))
                  (let ((inv-r (fl/ 1.0 (flsqrt (fl+ (fl/ sq (exact->inexact H)) 1e-6)))))
                    (let ln ((d 0))
                      (when (fx< d H)
                        (f32vector-set! cur-h d (fl* (f32vector-ref cur-h d) inv-r))
                        (ln (fx+ d 1))))))))
            (when (> lwin peak-win) (set! peak-win lwin)))
          (loop-L (fx+ L 1))))
      (let* ((wall-ms (- (%now-ms) t0))
             (nan     0)
             (l2sq    0.0))
        (let lp ((i 0))
          (when (fx< i act-n)
            (let ((v (f32vector-ref cur-h i)))
              (if (flfinite? v)
                (set! l2sq (fl+ l2sq (fl* v v)))
                (set! nan (fx+ nan 1))))
            (lp (fx+ i 1))))
        (when out-hidden-f32
          (let ((nc (min (f32vector-length out-hidden-f32) act-n)))
            (let lc ((i 0))
              (when (fx< i nc)
                (f32vector-set! out-hidden-f32 i (f32vector-ref cur-h i))
                (lc (fx+ i 1))))))
        (let* ((mb1          (* 1024 1024))
               (peak-d-mb    (quotient (+ peak-db (- mb1 1)) mb1))
               (tot-d-mb     (quotient tot-b mb1))
               (peak-map-mb  (quotient (+ peak-win (- mb1 1)) mb1))
               (mean-top3    (/ mass3-s (* 1.0 layers wave-tokens)))
               (comp-x       (if (> peak-db 0) (/ (* 1.0 tot-b) (* 1.0 peak-db)) 0.0))
               (amort-x      (if (> tot-u2 0) (/ (* 2.0 layers wave-tokens) (* 1.0 tot-u2)) 0.0)))
          `((model-id               . ,(.@ dr model-id))
            (wall-ms                . ,wall-ms)
            (tok-per-sec            . ,(if (> wall-ms 0.0) (/ (* 1.0 wave-tokens) (/ wall-ms 1000.0)) 0.0))
            (hidden-l2              . ,(sqrt l2sq))
            (dense-compression-x    . ,comp-x)
            (mean-top3-mass         . ,mean-top3)
            (top2-union-amort-x     . ,amort-x)
            (layers                 . ,layers)
            (n-experts              . ,E)
            (total-dense-mb         . ,tot-d-mb)
            (peak-layer-dense-mb    . ,peak-d-mb)
            (peak-mapped-mb         . ,peak-map-mb)
            (anon-weight-slab-bytes . 0)
            (total-unique-top2      . ,tot-u2)
            (neon-enabled           . 1)
            (sh-ffn-dim             . ,F)
            (nan-inf                . ,nan)
            (eids-u32               . ,eids)
            (wts-f32                . ,wts)))))))

(def (idwr-zc-dense-router-admitted? anon-bytes total-dense-mb peak-layer-dense-mb
                                     dense-compression-x real-router-layers
                                     real-shexp-executed full-model-working-set-mb
                                     max-active-big total-nan-inf)
  (= 1 (c-kont-idwr-zc-dense-router-admitted
         anon-bytes total-dense-mb peak-layer-dense-mb dense-compression-x
         real-router-layers real-shexp-executed full-model-working-set-mb
         max-active-big total-nan-inf)))

(defstruct dense-router-adapter () final: #t)

(defmethod {open-from-index! dense-router-adapter}
  (lambda (_self gidx model-id layers)
    (open-zerocopy-dense-router-from-index! gidx model-id layers)))

(defmethod {open! dense-router-adapter}
  (lambda (_self gguf-path model-id layers)
    (open-zerocopy-dense-router! gguf-path model-id layers)))

(defmethod {close! dense-router-adapter}
  (lambda (_self dr)
    (close-zerocopy-dense-router! dr)))

(defmethod {run-all! dense-router-adapter}
  (lambda (_self dr emb-wave-f32 wave-tokens k-max)
    (run-zerocopy-dense-router-all! dr emb-wave-f32 wave-tokens k-max)))

(def (make-dense-router-iface)
  (DenseRouterIface (make-dense-router-adapter)))
