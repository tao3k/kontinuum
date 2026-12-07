;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Zero-Copy Layer-Streaming Dense Skeleton + Real GGUF
;;; F32 NEON Router & Shared-Expert FFN (`server/idwr-mesh/zerocopy-dense-router.ss`,
;;; `REQ-IDWR-66`).
;;;
;;; Conquers the LAST remaining static dense weight fortress (`1,565 MiB` on
;;; Qwen4-35B-A3B, `710 MiB` on Gemma-4-26B-A4B) down to `<= 48 MiB` peak
;;; zero-copy window (`0 B` MAP_ANON), executes 100% REAL GGUF F32 router
;;; weights (`blk.L.ffn_gate_inp.weight`) + real `Q8_0`/`Q4_0` Shared-Expert
;;; SwiGLU residual, and feeds real empirical expert IDs/weights straight into
;;; our 4D Zero-Copy Metal 3 AMX MoE engine!

(export ZeroCopyDenseRouter.
        open-zerocopy-dense-router!
        open-zerocopy-dense-router-from-index!
        close-zerocopy-dense-router!
        run-zerocopy-dense-router-all!
        idwr-zc-dense-router-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/scheme-gguf-index)

(.def (ZeroCopyDenseRouter. self)
  engine-id:  'zerocopy-dense-router
  role:       'zero-copy-layer-streaming-dense-skeleton-and-real-gguf-router
  handle-box: #f
  model-id:   "unknown"
  layers:     0)

;; REQ-IDWR-103: Open from a shared AOT Scheme GGUF index (ZERO C GGUF parsing!).
(def (open-zerocopy-dense-router-from-index! gidx p-model-id p-layers)
  (let ((h (gguf-index->dense-router-open gidx p-layers)))
    (.o (:: @ ZeroCopyDenseRouter.)
        handle-box: (box h)
        model-id:   p-model-id
        layers:     p-layers)))

(def (open-zerocopy-dense-router! p-gguf-path p-model-id p-layers)
  (let ((gidx (if (string? p-gguf-path)
                (gguf-parse-header-scheme p-gguf-path)
                p-gguf-path)))
    (open-zerocopy-dense-router-from-index! gidx p-model-id p-layers)))

(def (close-zerocopy-dense-router! dr)
  (when dr
    (let ((h (unbox (.@ dr handle-box))))
      (when h
        (c-kont-idwr-zc-dense-router-close h)
        (set-box! (.@ dr handle-box) #f)))))

(def (run-zerocopy-dense-router-all! dr emb-wave-f32 wave-tokens k-max
                                     (out-hidden-f32 #f))
  (let* ((h      (unbox (.@ dr handle-box)))
         (_      (unless h (error "ZeroCopyDenseRouter already closed" (.@ dr model-id))))
         (layers (.@ dr layers))
         (n-slot (* layers wave-tokens k-max))
         (eids   (make-u32vector n-slot 0))
         (wts    (make-f32vector n-slot 0.0))
         (h-out  (or out-hidden-f32 (make-f32vector 1 0.0)))
         (h-cap  (if out-hidden-f32 (f32vector-length out-hidden-f32) 0))
         (f6     (make-f64vector 6 0.0))
         (u10    (make-u64vector 10 0))
         (ok     (c-kont-idwr-zc-dense-router-run-all
                   h emb-wave-f32 wave-tokens k-max eids wts h-out h-cap f6 u10)))
    (unless (= ok 1)
      (error "ZeroCopyDenseRouter run-all failed" (.@ dr model-id) wave-tokens k-max))
    `((model-id               . ,(.@ dr model-id))
      (wall-ms                . ,(f64vector-ref f6 0))
      (tok-per-sec            . ,(f64vector-ref f6 1))
      (hidden-l2              . ,(f64vector-ref f6 2))
      (dense-compression-x    . ,(f64vector-ref f6 3))
      (mean-top3-mass         . ,(f64vector-ref f6 4))
      (top2-union-amort-x     . ,(f64vector-ref f6 5))
      (layers                 . ,(u64vector-ref u10 0))
      (n-experts              . ,(u64vector-ref u10 1))
      (total-dense-mb         . ,(u64vector-ref u10 2))
      (peak-layer-dense-mb    . ,(u64vector-ref u10 3))
      (peak-mapped-mb         . ,(u64vector-ref u10 4))
      (anon-weight-slab-bytes . ,(u64vector-ref u10 5))
      (total-unique-top2      . ,(u64vector-ref u10 6))
      (neon-enabled           . ,(u64vector-ref u10 7))
      (sh-ffn-dim             . ,(u64vector-ref u10 8))
      (nan-inf                . ,(u64vector-ref u10 9))
      (eids-u32               . ,eids)
      (wts-f32                . ,wts))))

(def (idwr-zc-dense-router-admitted? anon-bytes total-dense-mb peak-layer-dense-mb
                                     dense-compression-x real-router-layers
                                     real-shexp-executed full-model-working-set-mb
                                     max-active-big total-nan-inf)
  (= 1 (c-kont-idwr-zc-dense-router-admitted
         anon-bytes total-dense-mb peak-layer-dense-mb dense-compression-x
         real-router-layers real-shexp-executed full-model-working-set-mb
         max-active-big total-nan-inf)))
