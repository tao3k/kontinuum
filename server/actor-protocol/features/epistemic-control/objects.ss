;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(actor-protocol +epistemic-control)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.)
        (only-in "./unified-dual-timescale-plane.ss"
                 UnifiedDualTimescalePlane.))

(export EpistemicControlPolicy.
        EpistemicControlExports
        EnableEpistemicControl)

(.def (EpistemicControlPolicy. self [ShannonSourceChannelContractMixin.])
  feature-name:        'actor-epistemic-dfa-and-think-control
  implementation-name: 'byte-dfa-dag-think-substrate-control
  zero-ulp-exact?:     #t
  dfa-jump-forward?:   #t
  cot-clean-boundary?: #t)

(def EpistemicControlExports
  (force-object
    (.o (feature := 'epistemic-control)
        (implementation := 'byte-dfa-dag-think-substrate-control)
        (policy := EpistemicControlPolicy.)
        (dual-timescale-plane := UnifiedDualTimescalePlane.))))

(def (EnableEpistemicControl (inherited :~ object?))
  (.o (:: self inherited)
                 (epistemic-control := EpistemicControlExports)))
