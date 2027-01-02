;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/memory-governor/admission-gate
;;; Feature:   Lightweight Lock-Free Serving Admission Gate for `memory-governor`.
;;;            Exposes `%gov-floor-gov`, `memory-governor-floor-governor`,
;;;            `memory-governor-pressure-code`, `memory-governor-admit-allowed?`,
;;;            and `memory-governor-record-reject!` WITHOUT dragging `engine-runtime`,
;;;            `emmu-arena-runtime`, `kv-tiering`, `kv-disk-store`, or `gerbil-ascent`
;;;            into HTTP route dispatch or `residency-wave-guard`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes, ZERO raw boxes.

(import :std/sync/atomic
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy)

(export
  %gov-floor-gov
  memory-governor-floor-governor
  memory-governor-pressure-code
  memory-governor-admit-allowed?
  memory-governor-record-reject!)

;; Single shared atomic slot binding serving-plane admission to `MemoryFloorGovernor`.
(def %gov-floor-gov (make-atomic-box #f))

(def (memory-governor-floor-governor)
  (atomic-box-ref %gov-floor-gov (memory-order acquire)))

(def (memory-governor-pressure-code) => :fixnum
  (gov-policy-pressure-code))

(def (memory-governor-admit-allowed?) => :boolean
  (let ((fg (atomic-box-ref %gov-floor-gov (memory-order acquire))))
    (and (gov-policy-admit-allowed?)
         (or (not fg) (floor-governor-admit-allowed? fg)))))

(def (memory-governor-record-reject!) => :void
  (gov-policy-record-reject!))
