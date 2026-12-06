;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 4D Epistemic Depth x Width Early-Exit Wavefront &
;;; Zero-Recompute Continuation Escalation (`server/idwr-mesh/depth-width-wavefront.ss`,
;;; `REQ-IDWR-62`).

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/spine-lda-wavefront)

(export DepthWidthWavefrontController.
        make-depth-width-controller
        run-depth-gated-wavefront!
        run-depth-gated-from-embd!
        escalate-zero-recompute-tail!
        f32vector-rel-ppm
        idwr-depth-width-admitted?)

(.def (DepthWidthWavefrontController. self)
  engine-id:             'depth-width-wavefront-controller
  role:                  'four-dimensional-epistemic-wavefront
  spine-wavefront:       #f
  total-layers:          0
  min-exit-layer:        24
  exit-conf-threshold:   850)

(def (make-depth-width-controller sw p-layers p-min-exit (p-conf-thresh 850))
  (.o (:: @ DepthWidthWavefrontController.)
      spine-wavefront:     sw
      total-layers:        p-layers
      min-exit-layer:      p-min-exit
      exit-conf-threshold: p-conf-thresh))

(def (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                  start-l end-l min-exit conf-milli thresh-milli init-act? in-parity
                  release-cold? out-act-f32)
  (let* ((sw  (.@ ctrl spine-wavefront))
         (h   (unbox (.@ sw handle-box)))
         (_   (unless h (error "SpineLdaWavefront closed" (.@ sw model-id))))
         (cfg (make-u32vector 13 0))
         (f6  (make-f64vector 6 0.0))
         (u14 (make-u64vector 14 0))
         (act (or out-act-f32 (make-f32vector 1 0.0)))
         (cap (if out-act-f32 (f32vector-length out-act-f32) 0)))
    (u32vector-set! cfg 0  k-max)
    (u32vector-set! cfg 1  k-min)
    (u32vector-set! cfg 2  tau-milli)
    (u32vector-set! cfg 3  max-cold)
    (u32vector-set! cfg 4  align-mode)
    (u32vector-set! cfg 5  start-l)
    (u32vector-set! cfg 6  end-l)
    (u32vector-set! cfg 7  min-exit)
    (u32vector-set! cfg 8  conf-milli)
    (u32vector-set! cfg 9  thresh-milli)
    (u32vector-set! cfg 10 (if init-act? 1 0))
    (u32vector-set! cfg 11 in-parity)
    (u32vector-set! cfg 12 (if release-cold? 1 0))
    (let ((ok (c-kont-idwr-depth-width-run h eids-u32 wts-f32 cfg act cap f6 u14)))
      (unless (= ok 1)
        (error "4D depth-width wavefront dispatch failed" (.@ sw model-id) start-l end-l))
      `((wall-ms                . ,(f64vector-ref f6 0))
        (gpu-ms                 . ,(f64vector-ref f6 1))
        (wait-ms                . ,(f64vector-ref f6 2))
        (l2-norm                . ,(f64vector-ref f6 3))
        (tok-per-sec            . ,(f64vector-ref f6 4))
        (load-amortization-x    . ,(f64vector-ref f6 5))
        (layers-executed        . ,(u64vector-ref u14 0))
        (layers-skipped         . ,(u64vector-ref u14 1))
        (early-exited           . ,(= 1 (u64vector-ref u14 2)))
        (peak-phys-mb           . ,(u64vector-ref u14 3))
        (peak-mtl-mb            . ,(u64vector-ref u14 4))
        (anon-weight-slab-bytes . ,(u64vector-ref u14 5))
        (cpu-copy-bytes         . ,(u64vector-ref u14 6))
        (superblock-cbs         . ,(u64vector-ref u14 7))
        (cold-mmap-loads        . ,(u64vector-ref u14 8))
        (spine-hit-loads        . ,(u64vector-ref u14 9))
        (pruned-slots           . ,(u64vector-ref u14 10))
        (final-layer-idx        . ,(u64vector-ref u14 11))
        (final-parity           . ,(u64vector-ref u14 12))
        (nan-inf                . ,(u64vector-ref u14 13))))))

(def (run-depth-gated-wavefront! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold
                                 align-mode openjev-conf-milli
                                 (release-cold? #t) (out-act-f32 #f))
  (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
               0 (.@ ctrl total-layers) (.@ ctrl min-exit-layer)
               openjev-conf-milli (.@ ctrl exit-conf-threshold)
               #t 0 release-cold? out-act-f32))

(def (run-depth-gated-from-embd! ctrl emb-f32 eids-u32 wts-f32 k-max k-min tau-milli max-cold
                                 align-mode openjev-conf-milli
                                 (release-cold? #t) (out-act-f32 #f))
  (let* ((sw ( .@ ctrl spine-wavefront))
         (h  (unbox (.@ sw handle-box)))
         (n  (f32vector-length emb-f32)))
    (unless (= 1 (c-kont-idwr-spine-lda-set-input-act h emb-f32 n))
      (error "Failed to inject real token embeddings into Metal 3 AMX" (.@ sw model-id)))
    (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                 0 (.@ ctrl total-layers) (.@ ctrl min-exit-layer)
                 openjev-conf-milli (.@ ctrl exit-conf-threshold)
                 #f 0 release-cold? out-act-f32)))

;; Zero-Recompute Delimited-Continuation Tail Escalation:
;;   Resumes ONLY `[exit-layer .. total-layers-1]` directly on the live GPU activation
;;   buffer left by an early-exited draft (`init-act? = #f`), guaranteeing `0` prefix
;;   recomputation and `0 ppm` bit-for-bit parity vs full-depth execution!
(def (escalate-zero-recompute-tail! ctrl draft-res eids-u32 wts-f32 k-max k-min
                                    tau-milli max-cold align-mode
                                    (release-cold? #t) (out-act-f32 #f))
  (let ((exit-l (cdr (assq 'final-layer-idx draft-res)))
        (par    (cdr (assq 'final-parity draft-res)))
        (tot-l  (.@ ctrl total-layers)))
    (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                 exit-l tot-l tot-l 0 1000 #f par release-cold? out-act-f32)))

(def (f32vector-rel-ppm ref-v cand-v)
  (let ((n (min (f32vector-length ref-v) (f32vector-length cand-v))))
    (let lp ((i 0) (num 0.0) (den 0.0))
      (if (fx= i n)
        (if (<= den 1e-12)
          0
          (inexact->exact (round (* 1e6 (/ (sqrt num) (sqrt den))))))
        (let* ((a (f32vector-ref ref-v i))
               (b (f32vector-ref cand-v i))
               (d (- a b)))
          (lp (fx+ i 1) (+ num (* d d)) (+ den (* a a))))))))

(def (idwr-depth-width-admitted? anon-bytes copy-bytes peak-mtl-mb ee-skipped
                                 ee-faster resume-prefix-recomp resume-parity-ppm
                                 hard-full-ok max-ab nan-inf)
  (= 1 (c-kont-idwr-depth-width-admitted
         anon-bytes copy-bytes peak-mtl-mb ee-skipped ee-faster
         resume-prefix-recomp resume-parity-ppm hard-full-ok max-ab nan-inf)))
