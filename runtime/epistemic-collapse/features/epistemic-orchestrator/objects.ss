;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +epistemic-orchestrator)`.

(import (only-in :clan/poo/object .o object?)
        "engine.ss")

(export DecodeEpistemicOrchestratorExports
        EnableDecodeEpistemicOrchestrator)

(def DecodeEpistemicOrchestratorExports
  (.o (feature := 'epistemic-decode-orchestrator)
      (implementation := 'four-tier-forced-first-tlb-vsync-decode-orchestrator)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/interface)
      (orchestrator := EpistemicDecodeOrchestrator.)
      (make-hooks := make-default-epistemic-hooks)
      (depth-exit-admissible? := margin-certified-depth-exit-admissible?)
      (run! := epistemic-decode-run!)))

(def (EnableDecodeEpistemicOrchestrator (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-orchestrator := DecodeEpistemicOrchestratorExports)))
