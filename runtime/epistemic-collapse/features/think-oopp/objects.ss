;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(epistemic-collapse +think-oopp)`.

(import (only-in :clan/poo/object .o object?)
        "policy.ss"
        "controller.ss"
        "live-stream-adapter.ss")

(export EpistemicCollapseThinkOoppExports
        EnableEpistemicCollapseThinkOopp)

(def EpistemicCollapseThinkOoppExports
  (.o (feature := 'epistemic-collapse-think-oopp)
      (implementation := 'phase-stratified-think-collapse-and-oopp-policy)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/interface)
      (policy := EpistemicThinkOoppPolicy.)
      (encode-effort-wire := ect-encode-effort-wire)
      (decode-effort-wire := ect-decode-effort-wire)
      (answer-headroom-reserve := ect-answer-headroom-reserve)
      (clamp-think-budgets := ect-clamp-think-budgets-for-max-tokens)
      (think-grammar-two-phase-admissible? := ect-think-grammar-two-phase-admissible?)
      (phase-effective-cert-rank := ect-phase-effective-cert-rank)
      (query-prefill-oopp-admissible? := ect-query-prefill-oopp-admissible?)
      (think-collapse-action := ect-think-collapse-action)
      (allow-think-bkl? := ect-stream-allow-think-bkl?)
      (create-stream-guard := ect-stream-create-guard)
      (prepare-phase-cert! := ect-stream-prepare-phase-cert!)
      (observe-token! := ect-stream-observe-token!)
      (classify-token! := ect-stream-classify-token!)
      (in-think-phase? := ect-stream-in-think-phase?)
      (think-tokens := ect-stream-think-tokens)
      (last-tok := ect-stream-last-tok)
      (open-think-tok := ect-stream-open-think-tok)
      (core-close-tok := ect-stream-core-close-tok)
      (post-close-ban-toks := ect-stream-post-close-ban-toks)
      (force-close-ready? := ect-stream-force-close-ready?)
      (force-close! := ect-stream-force-close!)
      (close-toks := ect-live-stream-guard-close-toks)
      (finalize! := ect-stream-finalize!)))

(def (EnableEpistemicCollapseThinkOopp (inherited :~ object?))
  (.o (:: self inherited)
      (think-oopp := EpistemicCollapseThinkOoppExports)))
