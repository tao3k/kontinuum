;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(http-plane +causal-operator)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 EpistemicEnvelopeContractMixin.))

(export CausalOperatorPolicy.
        CausalOperatorExports
        EnableCausalOperator)

(.def (CausalOperatorPolicy. self [EpistemicEnvelopeContractMixin.])
  feature-name:        'http-causal-operator
  implementation-name: 'schema-keyed-tenant-isolated-causal-operator
  zero-ulp-exact?:     #t)

(def CausalOperatorExports
  (force-object
    (.o (feature := 'causal-operator)
        (implementation := 'schema-keyed-tenant-isolated-causal-operator)
        (engine := CausalOperatorPolicy.)
        (library := 'tao3k/kontinuum/server/http-plane/features/causal-operator/interface))))

(def (EnableCausalOperator (inherited :~ object?))
  (.o (:: self inherited)
      (causal-operator := CausalOperatorExports)))
