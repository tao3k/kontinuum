;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(config +policy-envelope)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ConfigPolicyEnvelopeFeatureContract)

(def ConfigPolicyEnvelopeFeatureContract
  (make-feature-scope-contract
    'config/policy-envelope-feature
    'policy-envelope
    'config-two-tier-capability-separated-policy-envelope
    'config-lalr-json-gated-srfi230-atomic-policy-envelope
    required-export-slot: 'policy-envelope-registry))
