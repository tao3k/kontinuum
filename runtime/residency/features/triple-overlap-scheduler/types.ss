;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +triple-overlap-scheduler)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out TripleOverlapSchedulerIface)
  ResidencyTripleOverlapSchedulerFeatureContract)

(interface TripleOverlapSchedulerIface
  (open-coordinator! p-workers)
  (close-coordinator! coord)
  (stats coord))

(def ResidencyTripleOverlapSchedulerFeatureContract
  (make-feature-scope-contract
    'residency/triple-overlap-scheduler-feature
    'triple-overlap-scheduler
    'residency-triple-overlap-scheduler
    'residency-three-engine-triple-overlap-wave-coordinator))
