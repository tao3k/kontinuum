;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Distribution-Consistent Persistent Hot-Spine + Cost-Aware
;;; Elastic Wavefront MoE (`runtime feature module`, runtime feature contract).
;;;
;;; Reflexive Gerbil-POO control over `csrc/core/idwr_spine_lda_wavefront.c`:
;;;   - Calibration-Free Analytic L2-LDA (`align-mode = 2`),
;;;   - Tier-0 Persistent Zero-Copy Hot-Spine + 1-CB Multi-Layer Superblocks,
;;;   - Tier-1 E-Core Double-Buffered Async Cold Stage + Scatter-Proof Budgeter.

(export
  (import: "types.ss")
  make-spine-lda-wavefront-iface
 SpineLdaWavefront.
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

(import :std/sync/atomic :std/interface
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "types.ss"
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/expert-planner/planner
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/runtime)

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
  (let ((h (idwr-spine-lda-open pager p-layers p-wave p-max-k p-max-spine)))
    (unless h
      (error "Failed to open Spine+L2-LDA Wavefront MoE" p-model-id p-layers p-wave))
    (.o (:: @ SpineLdaWavefront.)
        handle-box:     (make-atomic-box h)
        model-id:       p-model-id
        layers:         p-layers
        wave:           p-wave
        max-k:          p-max-k
        max-spine:      p-max-spine
        spine-eids-vec: (make-vector p-layers (make-u32vector 0 0)))))

(def (pin-layer-spine! sw layer-idx eids-u32)
  (let ((h   (atomic-box-ref (.@ sw handle-box)))
        (n   (u32vector-length eids-u32))
        (u4  (make-u64vector 4 0)))
    (unless (and h (= 1 (slda-hw-slot-ctrl! h 0 layer-idx n 0 0 0 eids-u32 0 u4)))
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
  (let* ((h  (atomic-box-ref (.@ sw handle-box)))
         (u4 (make-u64vector 4 0))
         (dum (make-u32vector 1 0))
         (rc (if h
               (slda-hw-slot-ctrl!
                 h 1 layer-idx slot-idx new-eid cooldown-epochs (if emergency? 1 0) dum 0 u4)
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
    (let ((h (atomic-box-take! (.@ sw handle-box))))
      (when h
        (idwr-spine-lda-close! h)))))

;; runtime feature contract: BOTH entrypoints execute 100% through AOT Scheme Wavefront Runtime
;; over the razor-thin atomic Metal 3 AMX hardware primitives (ZERO C planner, ZERO C loop!).
(def (run-spine-lda-wavefront-scheme-planned! sw eids-u32 wts-f32 k-max k-min tau-milli
                                              max-cold align-mode
                                              (release-cold? #t) (out-act-f32 #f))
  (scheme-run-wavefront-range!
    sw eids-u32 wts-f32
    k-max: k-max k-min: k-min tau-milli: tau-milli max-cold: max-cold
    align-mode: align-mode init-act?: #t in-parity: 0
    release-cold?: release-cold? out-act-f32: out-act-f32))

(def (run-spine-lda-wavefront! sw eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                               (release-cold? #t) (out-act-f32 #f))
  (run-spine-lda-wavefront-scheme-planned!
    sw eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode release-cold? out-act-f32))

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

;; Canonical `:std/interface` adapter for `(decode +spine-lda-wavefront)`.
(defstruct spine-lda-wavefront-adapter () final: #t)

(defmethod {open-wavefront! spine-lda-wavefront-adapter}
  (lambda (_self pager model-id layers wave max-k max-spine)
    (open-spine-lda-wavefront! pager model-id layers wave max-k max-spine)))

(defmethod {pin-spine! spine-lda-wavefront-adapter}
  (lambda (_self sw layer-idx eids-u32)
    (pin-layer-spine! sw layer-idx eids-u32)))

(defmethod {migrate-slot! spine-lda-wavefront-adapter}
  (lambda (_self sw layer-idx slot-idx new-eid cooldown-epochs emergency?)
    (migrate-layer-spine-slot! sw layer-idx slot-idx new-eid cooldown-epochs emergency?)))

(defmethod {run-scheme-planned! spine-lda-wavefront-adapter}
  (lambda (_self sw eids-u32 wts-f32 k-max k-min tau-milli max-cold
                 align-mode release-cold? out-act-f32)
    (run-spine-lda-wavefront-scheme-planned!
      sw eids-u32 wts-f32 k-max k-min tau-milli max-cold
      align-mode release-cold? out-act-f32)))

(defmethod {run-wavefront! spine-lda-wavefront-adapter}
  (lambda (_self sw eids-u32 wts-f32 k-max k-min tau-milli max-cold
                 align-mode release-cold? out-act-f32)
    (run-spine-lda-wavefront!
      sw eids-u32 wts-f32 k-max k-min tau-milli max-cold
      align-mode release-cold? out-act-f32)))

(defmethod {close! spine-lda-wavefront-adapter}
  (lambda (_self sw) (close-spine-lda-wavefront! sw)))

(defmethod {l2-drift-milli spine-lda-wavefront-adapter}
  (lambda (_self ref-l2 cand-l2) (l2-drift-milli ref-l2 cand-l2)))

(defmethod {contract-admitted? spine-lda-wavefront-adapter}
  (lambda (_self anon-bytes copy-bytes peak-mtl-mb lda-drift-milli
                 cos-sim-milli spine-hit-pct scatter-ok layers-executed
                 max-active-big total-nan-inf)
    (idwr-spine-lda-admitted? anon-bytes copy-bytes peak-mtl-mb lda-drift-milli
                              cos-sim-milli spine-hit-pct scatter-ok layers-executed
                              max-active-big total-nan-inf)))

(def (make-spine-lda-wavefront-iface)
  (SpineLdaWavefrontIface (make-spine-lda-wavefront-adapter)))
