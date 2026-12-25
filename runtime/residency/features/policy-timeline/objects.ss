;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +policy-timeline)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./timeline.ss")

(export make-policy-timeline-iface
        ResidencyPolicyTimelineExports
        EnableResidencyPolicyTimeline)

(defstruct policy-timeline-adapter () final: #t)
(defmethod {parse-model-spec policy-timeline-adapter}
  (lambda (_self spec)
    (parse-adapted-model-spec spec)))
(defmethod {create-timeline policy-timeline-adapter}
  (lambda (_self)
    (make-policy-bound-timeline)))

(def (make-policy-timeline-iface)
  (PolicyTimelineIface (make-policy-timeline-adapter)))

(def ResidencyPolicyTimelineExports
  (.o (feature := 'residency-policy-timeline)
      (implementation := 'residency-atomic-fnv64-policy-bound-session-timeline)
      (library := 'tao3k/kontinuum/runtime/residency/features/policy-timeline/interface)
      (policy-timeline-iface := (make-policy-timeline-iface))
      (parse-adapted-model-spec := parse-adapted-model-spec)
      (PolicyBoundTimelineProto. := PolicyBoundTimelineProto.)
      (make-policy-bound-timeline := make-policy-bound-timeline)))

(def (EnableResidencyPolicyTimeline (inherited :~ object?))
  (.o (:: self inherited)
      (policy-timeline := ResidencyPolicyTimelineExports)))
