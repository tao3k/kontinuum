;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
;;; Feature:   Full Residency Wave Guard facade re-exporting `core.ss` plus the
;;;            guarded `WaveActuatorIface`, `BatchedWaveActuatorIface`, and
;;;            `ProgressiveBitPlaneIface` adapters.

(import :std/interface
        :tao3k/kontinuum/std/telemetry/objects
        "./types.ss"
        "./core.ss"
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop)

(export
  (import: "./core.ss")
  wrap-residency-guarded-wave-actuator
  wrap-residency-guarded-batched-actuator
  wrap-residency-guarded-kbp-decoder)

;; ============================================================================
;; 4. Guarded Real-Weight Actuator & Progressive `.kbp` Decoder Adapters
;; ============================================================================

(defstruct residency-guarded-wave-actuator
  ((inner   : :t)       ;; WaveActuatorIface
   (fg-opt  : :t)       ;; #f (process default) or memory-floor-gov
   (track   : :symbol))
  final: #t)

(def (%rwg-exec-wave! (self : residency-guarded-wave-actuator)
                      sync-s32 sync-n draft-s32 draft-n mcde-ok?)
  (using (g self :- residency-guarded-wave-actuator)
    (let* ((budget (residency-wave-guard-snapshot-budget #f (:- draft-n :fixnum) #f g.fg-opt g.track))
           (eff-dn (fxmin (:- draft-n :fixnum) (residency-wave-budget-max-gamma budget))))
      (residency-wave-guard-execute!
        (lambda ()
          (using (act (:- g.inner WaveActuatorIface) :- WaveActuatorIface)
            (act.exec-coalesced-wave! sync-s32 sync-n draft-s32 eff-dn mcde-ok?)))
        (lambda (_reason) (vector 0 -1 0 #f 0))
        g.fg-opt g.track))))

(implement WaveActuatorIface residency-guarded-wave-actuator
  (exec-coalesced-wave! %rwg-exec-wave!))

(def (wrap-residency-guarded-wave-actuator inner-iface (fg-opt #f) (track-id : :symbol := 'primary-gen))
  (WaveActuatorIface (make-residency-guarded-wave-actuator inner-iface fg-opt track-id)))

(defstruct residency-guarded-batched-actuator
  ((inner   : :t)       ;; BatchedWaveActuatorIface
   (fg-opt  : :t)
   (track   : :symbol))
  final: #t)

(def (%rwg-exec-batched! (self : residency-guarded-batched-actuator)
                         hole-ids sync-vecs sync-lens draft-vecs draft-lens cone-masks batch-n mcde-flags)
  (using (g self :- residency-guarded-batched-actuator)
    (let ((bn (:- batch-n :fixnum)))
      (residency-wave-guard-execute!
        (lambda ()
          (using (act (:- g.inner BatchedWaveActuatorIface) :- BatchedWaveActuatorIface)
            (act.exec-batched-mcone-wave!
              hole-ids sync-vecs sync-lens draft-vecs draft-lens cone-masks bn mcde-flags)))
        (lambda (_reason)
          (vector (make-vector bn (vector 0 -1 0 #f 0)) 0))
        g.fg-opt g.track))))

(implement BatchedWaveActuatorIface residency-guarded-batched-actuator
  (exec-batched-mcone-wave! %rwg-exec-batched!))

(def (wrap-residency-guarded-batched-actuator inner-iface (fg-opt #f) (track-id : :symbol := 'primary-gen))
  (BatchedWaveActuatorIface (make-residency-guarded-batched-actuator inner-iface fg-opt track-id)))

(defstruct residency-guarded-kbp-decoder
  ((inner   : :t)       ;; ProgressiveBitPlaneIface
   (fg-opt  : :t)
   (track   : :symbol))
  final: #t)

(def (%rwg-eval-msb! (self : residency-guarded-kbp-decoder) req-id step-idx prompt-hash)
  (using (g self :- residency-guarded-kbp-decoder)
    (residency-wave-guard-execute!
      (lambda ()
        (using (dec (:- g.inner ProgressiveBitPlaneIface) :- ProgressiveBitPlaneIface)
          (dec.eval-msb-plane! req-id step-idx prompt-hash)))
      (lambda (_reason)
        ;; Fail-closed wide-separated sentinel with 0 bytes so caller aborts cleanly
        (make-msb-plane-probe
          (:- req-id :string) (:- step-idx :fixnum) -1 0 0 0 0 0 0 ""))
      g.fg-opt g.track)))

(def (%rwg-upgrade-lsb! (self : residency-guarded-kbp-decoder) reqs)
  (using (g self :- residency-guarded-kbp-decoder)
    (let ((budget (residency-wave-guard-snapshot-budget #f #f #f g.fg-opt g.track)))
      (if (not (residency-wave-budget-allow-plane1-lsb? budget))
        (begin
          (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 9 1)
          (map (lambda (r)
                 (let ((lr (:- r lsb-upgrade-request)))
                   (make-lsb-upgrade-result
                     (lsb-upgrade-request-req-id lr)
                     (lsb-upgrade-request-step-idx lr)
                     0 0 0 "" 0 'aborted-residency-pressure)))
               (:- reqs :list)))
        (residency-wave-guard-execute!
          (lambda ()
            (using (dec (:- g.inner ProgressiveBitPlaneIface) :- ProgressiveBitPlaneIface)
              (dec.upgrade-lsb-batch! reqs)))
          (lambda (_reason)
            (map (lambda (r)
                   (let ((lr (:- r lsb-upgrade-request)))
                     (make-lsb-upgrade-result
                       (lsb-upgrade-request-req-id lr)
                       (lsb-upgrade-request-step-idx lr)
                       0 0 0 "" 0 'aborted-residency-pressure)))
                 (:- reqs :list)))
          g.fg-opt g.track)))))

(implement ProgressiveBitPlaneIface residency-guarded-kbp-decoder
  (eval-msb-plane!   %rwg-eval-msb!)
  (upgrade-lsb-batch! %rwg-upgrade-lsb!))

(def (wrap-residency-guarded-kbp-decoder inner-iface (fg-opt #f) (track-id : :symbol := 'primary-gen))
  (ProgressiveBitPlaneIface (make-residency-guarded-kbp-decoder inner-iface fg-opt track-id)))

