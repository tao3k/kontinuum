;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature: Domain-Scoped Epistemic Separation (`proposer != endorser`)
;;; (`runtime/dynamical-stability/features/scoped-endorser/objects.ss`, `ADS-6`).
;;;
;;; Bound 1-to-1 with Lean 4 `AbliteratedDynamicalStabilityAndDampingSafety.lean`:
;;;   - `ADS-6`:
;;;       * `'verifiable-claim` (code, math, proof, tool-call): strictly requires
;;;         independent endorser (`proposer-id != endorser-id`) AND `open-defeaters == 0`.
;;;       * `'open-prose` (creative, brainstorming, unconstrained dialogue): ALWAYS admitted
;;;         with zero endorser veto (`RED-NEG-ADS-10`), preserving uncensored responsiveness
;;;         while curing sycophantic contradictions on verifiable engineering tasks.
;;;   - Unknown domains fail closed (`#f`).

(import (only-in :clan/poo/object .def .o object?))

(declare (block) (standard-bindings) (extended-bindings))

(export
  scoped-epistemic-admit?
  EnableScopedEpistemicEndorser
  ScopedEpistemicEndorser.
  ScopedEndorserExports
  EnableScopedEndorser)

;; Bit-identical to Lean 4 `epistemicAdmit` (`ADS-6`, `RED-NEG-ADS-10`).
(def (scoped-epistemic-admit?
       (domain : :symbol)
       proposer-id
       endorser-id
       (open-defeaters : :fixnum)) => :boolean
  (cond
    ((eq? domain 'verifiable-claim)
     (and (not (equal? proposer-id endorser-id))
          (fx= open-defeaters 0)))
    ((eq? domain 'open-prose)
     #t)
    (else #f)))

;; Native POO Mixin decorating any inference/verification orchestrator via `(:: self inherited)`.
(def (EnableScopedEpistemicEndorser (inherited :~ object?))
  (.o (:: self inherited)
      (feature-name := 'scoped-epistemic-endorser)
      (implementation-name := 'domain-scoped-proposer-neq-endorser-separation)
      (admit-claim? := scoped-epistemic-admit?)))

(.def ScopedEpistemicEndorser.
  feature-name:        'dynamical-stability-scoped-endorser
  implementation-name: 'domain-scoped-proposer-neq-endorser-separation
  admit-claim?:        scoped-epistemic-admit?
  decorate-endorser:   EnableScopedEpistemicEndorser)

(def ScopedEndorserExports
  (.o (feature := 'dynamical-stability-scoped-endorser)
      (implementation := 'domain-scoped-proposer-neq-endorser-separation)
      (library := 'tao3k/kontinuum/runtime/dynamical-stability/features/scoped-endorser/interface)
      (endorser-prototype := ScopedEpistemicEndorser.)
      (decorate-endorser := EnableScopedEpistemicEndorser)
      (admit-claim? := scoped-epistemic-admit?)))

(def (EnableScopedEndorser (inherited :~ object?))
  (.o (:: self inherited)
      (scoped-endorser := ScopedEndorserExports)))
