;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../reversible-epistemic-continuation.ss")

(export reversible-epistemic-continuation-feature EnableReversibleEpistemicContinuation)

(def %reversible-engine ReversibleContinuationEngine.)

(.def reversible-epistemic-continuation-feature
  feature: 'reversible-epistemic-continuation
  implementation: 'still-audit-slab-unboxed-delta-ring-and-srfi226-fork
  ReversibleContinuationEngine.: %reversible-engine)

(def (EnableReversibleEpistemicContinuation (inherited :~ object?))
  (.mix (.o reversible-epistemic-continuation: reversible-epistemic-continuation-feature)
        inherited))
