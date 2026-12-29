;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(http-plane +mcone-serving)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.
                 EpistemicEnvelopeContractMixin.))

(export MconeServingPolicy.
        MconeServingExports
        EnableMconeServing)

(.def (MconeServingPolicy. self
        [ShannonSourceChannelContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'http-mcone-serving
  implementation-name: 'poo-prefix-mcone-and-l0-whitebox-serving
  zero-ulp-exact?:     #t)

(def MconeServingExports
  (force-object
    (.o (feature := 'mcone-serving)
        (implementation := 'poo-prefix-mcone-and-l0-whitebox-serving)
        (policy := MconeServingPolicy.)
        (library := 'tao3k/kontinuum/server/http-plane/features/mcone-serving/interface))))

(def (EnableMconeServing (inherited :~ object?))
  (.o (:: self inherited)
      (mcone-serving := MconeServingExports)))
