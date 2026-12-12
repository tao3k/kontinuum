;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +oopp-effect-handlers)`.

(import (only-in :clan/poo/object .o object?)
        "./handlers.ss"
        "./hybrid-wave.ss")

(export ResidencyOoppEffectHandlersExports
        EnableResidencyOoppEffectHandlers)

(def ResidencyOoppEffectHandlersExports
  (.o (feature := 'residency-oopp-effect-handlers)
      (implementation := 'residency-oopp-delta-strata-and-hybrid-wave-algebraic-effect-handlers)
      (library := 'tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/interface)
      (oopp-effect-handlers-iface := (make-oopp-effect-handlers-iface))
      (make-exfold-cold-expert-handler := make-exfold-cold-expert-handler)
      (make-audit-0ulp-cold-expert-handler := make-audit-0ulp-cold-expert-handler)
      (make-delta-strata-resolver-handler := make-delta-strata-resolver-handler)
      (make-weaver-lease-slice-handler := make-weaver-lease-slice-handler)
      (make-epistemic-sink-alarm-handler := make-epistemic-sink-alarm-handler)
      (with-oopp-effect-policy := with-oopp-effect-policy)
      (compute-candidate-epistemic-stats := compute-candidate-epistemic-stats)
      (compute-sparse-reverse-kl := compute-sparse-reverse-kl)
      (execute-unified-hybrid-oopp-wave! := execute-unified-hybrid-oopp-wave!)))

(def (EnableResidencyOoppEffectHandlers (inherited :~ object?))
  (.o (:: self inherited)
      (oopp-effect-handlers := ResidencyOoppEffectHandlersExports)))
