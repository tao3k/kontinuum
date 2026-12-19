;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +expert-planner)`.

(import (only-in :clan/poo/object .o object?)
        "./planner.ss")

(export DecodeExpertPlannerExports
        EnableDecodeExpertPlanner)

(def DecodeExpertPlannerExports
  (.o (feature := 'decode-expert-planner)
      (implementation := 'decode-moe-expert-planner-l2-lda-and-spine-hysteresis-ring)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/expert-planner/interface)
      (expert-planner-iface := (make-expert-planner-iface))
      (ExpertPlannerPolicyContract := ExpertPlannerPolicyContract)
      (+default-expert-planner-policy+ := +default-expert-planner-policy+)
      (plan-wavefront-layer! := scheme-plan-moe-wavefront-layer!)
      (plan-wavefront-range! := scheme-plan-moe-wavefront-range!)
      (plan-wavefront-all! := scheme-plan-moe-wavefront-all!)
      (make-spine-ring := make-scheme-spine-ring)
      (spine-ring-layer-eids := scheme-spine-ring-layer-eids)
      (spine-ring-record-wave! := scheme-spine-ring-record-wave!)
      (spine-ring-propose-migration! := scheme-spine-ring-propose-migration!)
      (spine-ring-stats := scheme-spine-ring-stats)))

(def (EnableDecodeExpertPlanner (inherited :~ object?))
  (.o (:: self inherited)
      (expert-planner := DecodeExpertPlannerExports)))
