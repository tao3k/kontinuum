;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +memory-governor-policy)`.

(import (only-in :clan/poo/object .o object?)
        "./policy.ss")

(export ResidencyMemoryGovernorPolicyExports
        EnableResidencyMemoryGovernorPolicy)

(def ResidencyMemoryGovernorPolicyExports
  (.o (feature := 'residency-memory-governor-policy)
      (implementation := 'residency-atomic-memory-envelope-policy)
      (library := 'tao3k/kontinuum/runtime/residency/features/memory-governor-policy/interface)
      (memory-governor-policy-iface := (make-memory-governor-policy-iface))
      (memory-governor-policy-snapshot := memory-governor-policy-snapshot)
      (memory-governor-policy-epoch := memory-governor-policy-epoch)
      (memory-governor-closed? := memory-governor-closed?)
      (memory-governor-pressure->thermal-cap-mw := memory-governor-pressure->thermal-cap-mw)
      (gov-policy-evaluate-pressure-level := gov-policy-evaluate-pressure-level)
      (gov-policy-budget-mb := gov-policy-budget-mb)
      (gov-policy-pressure-code := gov-policy-pressure-code)
      (gov-policy-pressure-level := gov-policy-pressure-level)
      (gov-policy-admit-allowed? := gov-policy-admit-allowed?)
      (memory-governor-policy-summary := memory-governor-policy-summary)
      (memory-governor-reset-policy-state! := memory-governor-reset-policy-state!)))

(def (EnableResidencyMemoryGovernorPolicy (inherited :~ object?))
  (.o (:: self inherited)
      (memory-governor-policy := ResidencyMemoryGovernorPolicyExports)))
