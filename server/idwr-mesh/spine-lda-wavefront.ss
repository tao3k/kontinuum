;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Distribution-Consistent Persistent Hot-Spine + Cost-Aware
;;; Elastic Wavefront MoE (`server/idwr-mesh/spine-lda-wavefront.ss`, `REQ-IDWR-60`).
;;;
;;; Reflexive Gerbil-POO control over `csrc/core/idwr_spine_lda_wavefront.c`:
;;;   - Calibration-Free Analytic L2-LDA (`align-mode = 2`),
;;;   - Tier-0 Persistent Zero-Copy Hot-Spine + 1-CB Multi-Layer Superblocks,
;;;   - Tier-1 E-Core Double-Buffered Async Cold Stage + Scatter-Proof Budgeter.

(export SpineLdaWavefront.
        SLDA-ALIGN-NONE
        SLDA-ALIGN-L1-NAIVE
        SLDA-ALIGN-L2-LDA
        open-spine-lda-wavefront!
        pin-layer-spine!
        migrate-layer-spine-slot!
        run-spine-lda-wavefront!
        run-spine-lda-wavefront-scheme-planned!
        close-spine-lda-wavefront!
        l2-drift-milli
        idwr-spine-lda-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/scheme-expert-planner)

(def SLDA-ALIGN-NONE     0)
(def SLDA-ALIGN-L1-NAIVE 1)
(def SLDA-ALIGN-L2-LDA   2)

(.def (SpineLdaWavefront. self)
  engine-id:      'spine-lda-wavefront
  role:           'persistent-spine-analytic-l2-lda-wavefront
  handle-box:     #f
  model-id:       "unknown"
  layers:         0
  wave:           32
  max-k:          8
  max-spine:      2
  spine-eids-vec: #f)

(def (open-spine-lda-wavefront! pager p-model-id p-layers p-wave p-max-k (p-max-spine 2))
  (let ((h (c-kont-idwr-spine-lda-open pager p-layers p-wave p-max-k p-max-spine)))
    (unless h
      (error "Failed to open Spine+L2-LDA Wavefront MoE" p-model-id p-layers p-wave))
    (.o (:: @ SpineLdaWavefront.)
        handle-box:     (box h)
        model-id:       p-model-id
        layers:         p-layers
        wave:           p-wave
        max-k:          p-max-k
        max-spine:      p-max-spine
        spine-eids-vec: (make-vector p-layers (make-u32vector 0 0)))))

(def (pin-layer-spine! sw layer-idx eids-u32)
  (let ((h (unbox (.@ sw handle-box)))
        (n (u32vector-length eids-u32)))
    (unless (and h (= 1 (c-kont-idwr-spine-lda-pin-layer h layer-idx eids-u32 n)))
      (error "Failed to pin persistent Tier-0 Hot-Spine" (.@ sw model-id) layer-idx))
    (let ((sv (.@ sw spine-eids-vec)))
      (when (and sv (< layer-idx (vector-length sv)))
        (let ((cp (make-u32vector n 0)))
          (let lp ((i 0))
            (when (< i n)
              (u32vector-set! cp i (u32vector-ref eids-u32 i))
              (lp (+ i 1))))
          (vector-set! sv layer-idx cp))))))

;; Atomically migrate a single Tier-0 Hot-Spine slot via C zero-copy actuator AND
;; keep Scheme's tracked `spine-eids-vec` in lockstep for `scheme-plan-moe-wavefront-all!`.
;; Returns `(values rc qsbr-guards)` where rc: 1=migrated, 2=hysteresis-skip, 0=err.
(def (migrate-layer-spine-slot! sw layer-idx slot-idx new-eid
                                (cooldown-epochs 0) (emergency? #t))
  (let* ((h  (unbox (.@ sw handle-box)))
         (u4 (make-u64vector 4 0))
         (rc (if h
               (c-kont-idwr-spine-lda-migrate-slot
                 h layer-idx slot-idx new-eid cooldown-epochs (if emergency? 1 0) u4)
               0)))
    (when (= rc 1)
      (let ((sv (.@ sw spine-eids-vec)))
        (when (and sv (< layer-idx (vector-length sv)))
          (let ((row (vector-ref sv layer-idx)))
            (when (and row (< slot-idx (u32vector-length row)))
              (u32vector-set! row slot-idx new-eid))))))
    (values rc (u64vector-ref u4 3))))

(def (close-spine-lda-wavefront! sw)
  (when sw
    (let ((h (unbox (.@ sw handle-box))))
      (when h
        (c-kont-idwr-spine-lda-close h)
        (set-box! (.@ sw handle-box) #f)))))

(def (run-spine-lda-wavefront! sw eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                               (release-cold? #t) (out-act-f32 #f))
  (let* ((h   (unbox (.@ sw handle-box)))
         (_   (unless h (error "SpineLdaWavefront already closed" (.@ sw model-id))))
         (f6  (make-f64vector 6 0.0))
         (u14 (make-u64vector 14 0))
         (act (or out-act-f32 (make-f32vector 1 0.0)))
         (cap (if out-act-f32 (f32vector-length out-act-f32) 0))
         (ok  (c-kont-idwr-spine-lda-run
                h eids-u32 wts-f32 k-max k-min tau-milli
                max-cold align-mode (if release-cold? 1 0) act cap f6 u14)))
    (unless (= ok 1)
      (error "Spine+L2-LDA Wavefront dispatch failed" (.@ sw model-id) align-mode))
    (let* ((tot-u (u64vector-ref u14 7))
           (sp-h  (u64vector-ref u14 9))
           (sp-pc (if (> tot-u 0) (quotient (* sp-h 100) tot-u) 0)))
      `((model-id               . ,(.@ sw model-id))
        (wall-ms                . ,(f64vector-ref f6 0))
        (gpu-ms                 . ,(f64vector-ref f6 1))
        (wait-ms                . ,(f64vector-ref f6 2))
        (l2-norm                . ,(f64vector-ref f6 3))
        (tok-per-sec            . ,(f64vector-ref f6 4))
        (load-amortization-x    . ,(f64vector-ref f6 5))
        (layers                 . ,(u64vector-ref u14 0))
        (wave-tokens            . ,(u64vector-ref u14 1))
        (peak-phys-mb           . ,(u64vector-ref u14 2))
        (peak-mtl-mb            . ,(u64vector-ref u14 3))
        (anon-weight-slab-bytes . ,(u64vector-ref u14 4))
        (cpu-copy-bytes         . ,(u64vector-ref u14 5))
        (naive-expert-loads     . ,(u64vector-ref u14 6))
        (total-unique-loads     . ,tot-u)
        (cold-mmap-loads        . ,(u64vector-ref u14 8))
        (spine-hit-loads        . ,sp-h)
        (spine-hit-pct          . ,sp-pc)
        (pruned-slots           . ,(u64vector-ref u14 10))
        (superblock-cbs         . ,(u64vector-ref u14 11))
        (nan-inf                . ,(u64vector-ref u14 12))
        (end-phys-mb            . ,(u64vector-ref u14 13))))))

;; REQ-IDWR-103: Live production AOT Scheme-Planned MoE Wavefront execution.
;; Runs ALL multi-layer cold-tail pruning, Spine slot matching, and Analytic L2-LDA
;; weight alignment in AOT Scheme (`scheme-plan-moe-wavefront-all!`), then dispatches
;; the pure-numeric plan straight into C's `kont_idwr_spine_lda_run_preplanned`
;; Metal 3 AMX + async mmap actuator (ZERO C planner calls!).
(def (run-spine-lda-wavefront-scheme-planned! sw eids-u32 wts-f32 k-max k-min tau-milli
                                              max-cold align-mode
                                              (release-cold? #t) (out-act-f32 #f))
  (let* ((h   (unbox (.@ sw handle-box)))
         (_   (unless h (error "SpineLdaWavefront already closed" (.@ sw model-id))))
         (pol (.o (:: @ +default-expert-planner-policy+)
                  k_max: k-max
                  k_min: k-min
                  tau_milli: tau-milli
                  max_cold_per_layer: max-cold
                  max_spine_per_layer: (.@ sw max-spine)
                  align_mode: align-mode)))
    (let-values (((meta pids pwts pruned _sp _cd max-alpha plan-us)
                  (scheme-plan-moe-wavefront-all!
                    (.@ sw layers) (.@ sw wave) (.@ sw spine-eids-vec)
                    eids-u32 wts-f32 pol)))
      (let* ((f6  (make-f64vector 6 0.0))
             (u14 (make-u64vector 14 0))
             (act (or out-act-f32 (make-f32vector 1 0.0)))
             (cap (if out-act-f32 (f32vector-length out-act-f32) 0))
             (ok  (c-kont-idwr-spine-lda-run-preplanned
                    h k-max (if release-cold? 1 0) meta pids pwts pruned act cap f6 u14)))
        (unless (= ok 1)
          (error "Scheme-planned Spine+L2-LDA Wavefront dispatch failed" (.@ sw model-id) align-mode))
        (let* ((tot-u (u64vector-ref u14 7))
               (sp-h  (u64vector-ref u14 9))
               (sp-pc (if (> tot-u 0) (quotient (* sp-h 100) tot-u) 0)))
          `((model-id               . ,(.@ sw model-id))
            (scheme-planned         . #t)
            (scheme-plan-us         . ,plan-us)
            (scheme-max-l2-alpha    . ,max-alpha)
            (wall-ms                . ,(f64vector-ref f6 0))
            (gpu-ms                 . ,(f64vector-ref f6 1))
            (wait-ms                . ,(f64vector-ref f6 2))
            (l2-norm                . ,(f64vector-ref f6 3))
            (tok-per-sec            . ,(f64vector-ref f6 4))
            (load-amortization-x    . ,(f64vector-ref f6 5))
            (layers                 . ,(u64vector-ref u14 0))
            (wave-tokens            . ,(u64vector-ref u14 1))
            (peak-phys-mb           . ,(u64vector-ref u14 2))
            (peak-mtl-mb            . ,(u64vector-ref u14 3))
            (anon-weight-slab-bytes . ,(u64vector-ref u14 4))
            (cpu-copy-bytes         . ,(u64vector-ref u14 5))
            (naive-expert-loads     . ,(u64vector-ref u14 6))
            (total-unique-loads     . ,tot-u)
            (cold-mmap-loads        . ,(u64vector-ref u14 8))
            (spine-hit-loads        . ,sp-h)
            (spine-hit-pct          . ,sp-pc)
            (pruned-slots           . ,(u64vector-ref u14 10))
            (superblock-cbs         . ,(u64vector-ref u14 11))
            (nan-inf                . ,(u64vector-ref u14 12))
            (end-phys-mb            . ,(u64vector-ref u14 13))))))))

(def (l2-drift-milli ref-l2 cand-l2)
  (if (<= ref-l2 1e-9)
    1000
    (inexact->exact (round (* 1000.0 (/ (abs (- cand-l2 ref-l2)) ref-l2))))))

(def (idwr-spine-lda-admitted? anon-bytes copy-bytes peak-mtl-mb lda-drift-milli
                               cos-sim-milli spine-hit-pct scatter-ok
                               layers-executed max-active-big total-nan-inf)
  (= 1 (c-kont-idwr-spine-lda-admitted
         anon-bytes copy-bytes peak-mtl-mb lda-drift-milli cos-sim-milli
         spine-hit-pct scatter-ok layers-executed max-active-big total-nan-inf)))
