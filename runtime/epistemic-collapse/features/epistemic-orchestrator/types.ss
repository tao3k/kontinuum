;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(decode +epistemic-orchestrator)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export DecodeEpistemicOrchestratorFeatureContract)

(def DecodeEpistemicOrchestratorFeatureContract
  (make-feature-scope-contract
    'decode/epistemic-orchestrator-feature
    'epistemic-orchestrator
    'epistemic-decode-orchestrator
    'four-tier-forced-first-tlb-vsync-decode-orchestrator
    required-export-slot: 'orchestrator))
