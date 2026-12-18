;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(epistemic-collapse +think-oopp)`.

(import (only-in :clan/poo/object .o object?)
        "policy.ss"
        "controller.ss")

(export EpistemicCollapseThinkOoppExports
        EnableEpistemicCollapseThinkOopp)

(def EpistemicCollapseThinkOoppExports
  (.o (feature := 'epistemic-collapse-think-oopp)
      (implementation := 'phase-stratified-think-collapse-and-oopp-policy)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/interface)
      (policy := EpistemicThinkOoppPolicy.)
      (phase-effective-cert-rank := ect-phase-effective-cert-rank)
      (query-prefill-oopp-admissible? := ect-query-prefill-oopp-admissible?)
      (think-collapse-action := ect-think-collapse-action)))

(def (EnableEpistemicCollapseThinkOopp (inherited :~ object?))
  (.o (:: self inherited)
      (think-oopp := EpistemicCollapseThinkOoppExports)))
