;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Contract & Types for `Runtime.InferenceContext` (`+reasoning-causality`).
;;; Unifies `Reasoning.temporal-causality`, `Reasoning.evidence`, and `Reasoning.lineage`
;;; into `Runtime.InferenceContext` core (`org-context-snapshot` + `org-packstore` +
;;; `ics-org-gql-store` + ISO GQL).

(import (only-in :clan/poo/object force-object)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (struct-out ics-unified-causality-view)
  ReasoningCausalityFeatureContract)

;; Unified Runtime.InferenceContext projection correlating ALL THREE Reasoning
;; causality pillars (`TemporalCausality` + `Evidence` + `Lineage`) with core
;; `org-context-snapshot` (`SCC = 0`), lossless `org-packstore` (F14 demotion of
;; superseded incumbents), and live `ics-org-gql-store`.
(defstruct ics-unified-causality-view
  ((snapshot                : :t)       ;; `org-context-snapshot` (Stratum-0 immutable + grounded S1)
   (packstore               : :t)       ;; `org-packstore` (non-destructively demoted retired incumbents)
   (gql-store               : :t)       ;; live `ics-org-gql-store` (`SCC = 0`)
   (org-ssot-doc            : :string)  ;; parser-verified `.org` SSOT from `org-document-from-specs`
   (grounded-gql-query      : :string)  ;; ISO IEC 39075 GQL query from `IsoGqlOrgTranslator.`
   (scc-zero?               : :boolean) ;; verified `(org-snapshot-scc-zero? snapshot)`
   (lineage-dag-valid?      : :boolean) ;; verified `:gerbil-ascent` `causal-lineage-verify-dag`
   (evidence-sealed-count   : :fixnum)  ;; Rank-3 SHA-256 seals in `Reasoning.evidence`
   (lineage-immortal-bans   : :fixnum)  ;; Seam-3 60-bit `noneOf` bans in `Reasoning.lineage`
   (demoted-incumbent-count : :fixnum)  ;; F14 retired incumbents safely demoted to `org-packstore`
   (grounded-atom-count     : :fixnum))
  transparent: #t
  final: #t)

(def ReasoningCausalityFeatureContract
  (make-feature-scope-contract
    'inference-context/reasoning-causality-feature
    'reasoning-causality
    'reasoning-causality
    'unified-temporal-evidence-lineage-org-gql-causality
    required-export-slot: 'causality))

(force-object ReasoningCausalityFeatureContract)
