;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(scheduler-plane +speculative-cascade)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ThermodynamicContinuumMixin.))

(export SpeculativeCascadePolicy.
        SpeculativeCascadeExports
        EnableSpeculativeCascade)

(.def (SpeculativeCascadePolicy. self [ThermodynamicContinuumMixin.])
  feature-name:        'scheduler-speculative-cascade
  implementation-name: 'actor-self-spec-and-jepa-cascade
  zero-ulp-exact?:     #t)

(def SpeculativeCascadeExports
  (force-object
    (.o (feature := 'speculative-cascade)
        (implementation := 'actor-self-spec-and-jepa-cascade)
        (policy := SpeculativeCascadePolicy.))))

(def (EnableSpeculativeCascade (inherited :~ object?))
  (.o (:: self inherited)
                 (speculative-cascade := SpeculativeCascadeExports)))
