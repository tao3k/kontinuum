;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Objects for `Runtime.InferenceContext` Feature (`+reasoning-causality`).

(import (only-in :clan/poo/object .def .o .mix)
        "./types.ss"
        "./unified-causality-graph.ss")

(export
  (import: "./types.ss")
  (import: "./unified-causality-graph.ss")
  ReasoningCausalityEngine.
  reasoning-causality-feature
  EnableReasoningCausality)

(.def ReasoningCausalityEngine.
  unifies-temporal-evidence-lineage?: #t
  project-org-ssot:                   ics-project-opt-session-to-org-ssot
  build-unified-view:                 ics-build-unified-causality-view
  hydrate-gql-store!:                 ics-hydrate-opt-session-into-gql-store!)

(.def reasoning-causality-feature
  feature:        'reasoning-causality
  implementation: 'unified-temporal-evidence-lineage-org-gql-causality
  causality:      ReasoningCausalityEngine.)

(def (EnableReasoningCausality scope)
  (.mix (.o reasoning-causality: reasoning-causality-feature)
        scope))
