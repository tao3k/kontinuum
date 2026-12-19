;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +triple-overlap-scheduler)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./scheduler.ss")

(export make-triple-overlap-scheduler-iface
        ResidencyTripleOverlapSchedulerExports
        EnableResidencyTripleOverlapScheduler)

(defstruct triple-overlap-scheduler-adapter () final: #t)
(defmethod {open-coordinator! triple-overlap-scheduler-adapter}
  (lambda (_self p-workers)
    (open-triple-overlap-coordinator! p-workers: p-workers)))
(defmethod {close-coordinator! triple-overlap-scheduler-adapter}
  (lambda (_self coord) (close-triple-overlap-coordinator! coord)))
(defmethod {stats triple-overlap-scheduler-adapter}
  (lambda (_self coord) (triple-overlap-stats coord)))

(def (make-triple-overlap-scheduler-iface)
  (TripleOverlapSchedulerIface (make-triple-overlap-scheduler-adapter)))

(def ResidencyTripleOverlapSchedulerExports
  (.o (feature := 'residency-triple-overlap-scheduler)
      (implementation := 'residency-three-engine-triple-overlap-wave-coordinator)
      (library := 'tao3k/kontinuum/runtime/residency/features/triple-overlap-scheduler/interface)
      (triple-overlap-scheduler-iface := (make-triple-overlap-scheduler-iface))
      (open-triple-overlap-coordinator! := open-triple-overlap-coordinator!)
      (close-triple-overlap-coordinator! := close-triple-overlap-coordinator!)
      (triple-overlap-run-wave! := triple-overlap-run-wave!)
      (triple-overlap-stats := triple-overlap-stats)))

(def (EnableResidencyTripleOverlapScheduler (inherited :~ object?))
  (.o (:: self inherited)
      (triple-overlap-scheduler := ResidencyTripleOverlapSchedulerExports)))
