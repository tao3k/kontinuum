;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/reasoning-lineage-evidence-memory
;;;
;;; Thin Decoupled Facade Re-Exporting Boundary L0 (`swa-envelope-policy`) and
;;; Boundary L3 (`epistemic-causal-lineage-frontier`). Zero monolithic logic!

(import (only-in :clan/poo/object .def)
        "./swa-envelope-policy.ss"
        "./epistemic-causal-lineage-frontier.ss")

(export
  ReasoningLineageEvidencePolicy.
  (import: "./swa-envelope-policy.ss")
  (import: "./epistemic-causal-lineage-frontier.ss"))

(declare (block) (standard-bindings) (extended-bindings))

(.def ReasoningLineageEvidencePolicy.
  feature-name:                   'reasoning-lineage-evidence-memory
  decoupled-l0-l3-facade?:        #t
  reasoning-lineage-ascent-dag?:  #t
  reasoning-evidence-provenance?: #t
  bayesian-posterior-link-math?:  #t
  two-hop-chrono-closure?:        #t
  outcome-contrast-pairing?:      #t
  zero-nl-phrase-hardcoding?:     #t
  zero-regex?:                    #t)
