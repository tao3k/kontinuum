;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: CEGAR Counterexample Micro-Slice Surgical Tail Escalation,
;;; Async Parked Continuation Frame, Empirical Discrete Lyapunov Contraction Gate,
;;; and Control-Barrier Function (CBF) Dual-Model Co-Residency
;;; (`server/idwr-mesh/cegar-microslice-cbf.ss`, `REQ-IDWR-67`).

(export CegarMicrosliceCbf.
        continuation-park!
        cegar-microslice-resume!
        lyapunov-loop-probe!
        cbf-admit-or-breathe!
        cegar-cbf-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu)

(.def (CegarMicrosliceCbf. self)
  engine-id: 'cegar-microslice-cbf
  role:      'cegar-microslice-lyapunov-and-cbf-dual-model-coresidency)

(def (%sw-handle sw)
  (let ((h (unbox (.@ sw handle-box))))
    (unless h (error "SpineLdaWavefront closed" (.@ sw model-id)))
    h))

(def (continuation-park! sw parked-layer parity frame-f32)
  (let ((h    (%sw-handle sw))
        (meta (make-u64vector 4 0)))
    (unless (= (c-kont-idwr-continuation-park h parked-layer parity
                                              frame-f32 (f32vector-length frame-f32) meta)
               1)
      (error "kont_idwr_continuation_park failed" parked-layer parity))
    (.o parked-layer:     (u64vector-ref meta 0)
        parity:           (u64vector-ref meta 1)
        fp32-frame-bytes: (u64vector-ref meta 2)
        fp16-equiv-bytes: (u64vector-ref meta 3))))

(def (cegar-microslice-resume! sw parked-frame-f32 dirty-mask-u32
                               eids-u32 wts-f32
                               k-max: (k-max 4)
                               k-min: (k-min 2)
                               tau-milli: (tau-milli 850)
                               max-cold: (max-cold 4)
                               align-mode: (align-mode 2)
                               start-layer: (start-layer 24)
                               end-layer: (end-layer 40)
                               release-cold-after: (release-cold-after 1)
                               full-wave-tokens: (full-wave-tokens 32)
                               out-merged-f32: (out-merged-f32 #f))
  (let* ((h   (%sw-handle sw))
         (out (or out-merged-f32 (make-f32vector (f32vector-length parked-frame-f32) 0.0)))
         (cfg (u32vector k-max k-min tau-milli max-cold align-mode
                         start-layer end-layer release-cold-after full-wave-tokens))
         (f64 (make-f64vector 6 0.0))
         (u64 (make-u64vector 12 0)))
    (unless (= (c-kont-idwr-cegar-microslice-resume
                h parked-frame-f32 dirty-mask-u32 eids-u32 wts-f32
                cfg out (f32vector-length out) f64 u64)
               1)
      (error "kont_idwr_cegar_microslice_resume failed" start-layer end-layer dirty-mask-u32))
    (.o wall-ms:            (f64vector-ref f64 0)
        gpu-ms:             (f64vector-ref f64 1)
        wait-ms:            (f64vector-ref f64 2)
        dirty-l2:           (f64vector-ref f64 3)
        clean-max-diff-ppm: (f64vector-ref f64 4)
        dirty-tok-s:        (f64vector-ref f64 5)
        layers-exec:        (u64vector-ref u64 0)
        dirty-slots:        (u64vector-ref u64 1)
        clean-slots:        (u64vector-ref u64 2)
        cold-mmaps:         (u64vector-ref u64 3)
        spine-hits:         (u64vector-ref u64 4)
        superblock-cbs:     (u64vector-ref u64 5)
        peak-phys-mb:       (u64vector-ref u64 6)
        peak-mtl-mb:        (u64vector-ref u64 7)
        anon-bytes:         (u64vector-ref u64 8)
        raw-cold-demand:    (u64vector-ref u64 9)
        parked-frame-kb:    (u64vector-ref u64 10)
        nan-inf:            (u64vector-ref u64 11)
        merged-f32:         out)))

(def (lyapunov-loop-probe! sw parked-frame-f32 dirty-mask-u32
                           eids-u32 wts-f32
                           k-max: (k-max 4)
                           k-min: (k-min 2)
                           tau-milli: (tau-milli 850)
                           max-cold: (max-cold 4)
                           align-mode: (align-mode 2)
                           loop-start: (loop-start 16)
                           loop-end: (loop-end 24)
                           max-iters: (max-iters 2)
                           damping-milli: (damping-milli 250)
                           rho-max-milli: (rho-max-milli 950)
                           release-cold-after: (release-cold-after 1))
  (let* ((h   (%sw-handle sw))
         (cfg (u32vector k-max k-min tau-milli max-cold align-mode
                         loop-start loop-end max-iters damping-milli
                         rho-max-milli release-cold-after))
         (f64 (make-f64vector 6 0.0))
         (u64 (make-u64vector 6 0)))
    (unless (= (c-kont-idwr-lyapunov-loop-probe
                h parked-frame-f32 dirty-mask-u32 eids-u32 wts-f32 cfg f64 u64)
               1)
      (error "kont_idwr_lyapunov_loop_probe failed" loop-start loop-end))
    (.o wall-ms:             (f64vector-ref f64 0)
        gpu-ms:              (f64vector-ref f64 1)
        delta1-norm:         (f64vector-ref f64 2)
        delta2-norm:         (f64vector-ref f64 3)
        rho-ratio:           (f64vector-ref f64 4)
        rel-step-d1:         (f64vector-ref f64 5)
        iters-run:           (u64vector-ref u64 0)
        contracted-admitted: (= (u64vector-ref u64 1) 1)
        fallback-to-tail:    (= (u64vector-ref u64 2) 1)
        cold-mmaps:          (u64vector-ref u64 3)
        dirty-slots:         (u64vector-ref u64 4)
        nan-inf:             (u64vector-ref u64 5))))

(def (cbf-admit-or-breathe! sw-parked incoming-est-mb barrier-limit-mb
                            min-headroom-mb: (min-headroom-mb 4096))
  (let ((h   (%sw-handle sw-parked))
        (u64 (make-u64vector 8 0)))
    (unless (= (c-kont-idwr-cbf-admit-or-breathe
                h incoming-est-mb barrier-limit-mb min-headroom-mb u64)
               1)
      (error "kont_idwr_cbf_admit_or_breathe failed" incoming-est-mb barrier-limit-mb))
    (.o admitted?:          (= (u64vector-ref u64 0) 1)
        breathed-steps:     (u64vector-ref u64 1)
        mtl-before-mb:      (u64vector-ref u64 2)
        mtl-after-mb:       (u64vector-ref u64 3)
        projected-total-mb: (u64vector-ref u64 4)
        barrier-limit-mb:   (u64vector-ref u64 5)
        phys-after-mb:      (u64vector-ref u64 6)
        headroom-after-mb:  (u64vector-ref u64 7))))

(def (cegar-cbf-contract-admitted? anon-bytes full-wave-tokens cegar-dirty-slots
                                   clean-freeze-ppm dirty-parity-ppm cold-red-pct
                                   lyapunov-checked co-resident-models barrier-limit-mb
                                   dual-mtl-mb dual-phys-mb darwin-headroom-mb nan-inf)
  (= (c-kont-idwr-cegar-cbf-admitted
      anon-bytes full-wave-tokens cegar-dirty-slots clean-freeze-ppm
      dirty-parity-ppm cold-red-pct lyapunov-checked co-resident-models
      barrier-limit-mb dual-mtl-mb dual-phys-mb darwin-headroom-mb nan-inf)
     1))
