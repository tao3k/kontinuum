;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
;;;
;;; Pure Core Reasoning Closed-World Premise-Refutation Verifier (`Theorem 122`).
;;;
;;; Architectural Boundary:
;;;   - Lives strictly in `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;     ZERO Org formatting, ZERO natural-language/site/widget hardcoding).
;;;   - Evaluates a structured premise `(scope-atoms, required-predicates)` against
;;;     a closed-world observed state inventory `(covered-scopes, observed-predicates)`
;;;     with exact three-valued trichotomy (`Theorems 122a-122b`):
;;;       1. `'supported`:          `scope ⊆ covered ∧ required ⊆ observed`
;;;       2. `'premise-refuted`:    `scope ⊆ covered ∧ (required \ observed ≠ ∅)`
;;;                                 (emits explicit `missing-witnesses`; NEVER collapses
;;;                                  to bare `UNKNOWN`!)
;;;       3. `'insufficient-scope`: `scope ⊈ covered` (`UNKNOWN` admissible ONLY here)
;;;   - Machine-verified in Lean 4 Submodule 26 (`Theorems 122a-122b`) and
;;;     Quint/Apalache (`state_action_causal_monoid_premise_refutation_spec.qnt`).

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :std/string/misc string-trim))

(export
  (struct-out closed-world-premise-receipt)
  ClosedWorldPremiseVerifier.
  premise-verifier-evaluate       premise-verifier-evaluate$clos-generic
  premise-verifier-merge-observed premise-verifier-merge-observed$clos-generic
  epistemic-verify-closed-world-premise
  epistemic-premise-receipt-allows-unknown?
  epistemic-premise-receipt-summary-alist)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Pure Struct & POO MOP Prototype (`Theorem 122`)
;; ============================================================================

(defstruct closed-world-premise-receipt
  ((verdict                 : :symbol)   ;; 'supported | 'premise-refuted | 'insufficient-scope
   (scope-covered?          : :boolean)
   (scope-atoms             : :list)
   (missing-scope-atoms     : :list)
   (required-predicates     : :list)
   (observed-matched        : :list)
   (missing-witnesses       : :list)     ;; exact `required \ observed` when scope covered
   (observed-inventory-size : :fixnum))
  transparent: #t
  final: #t)

(.def ClosedWorldPremiseVerifier.
  feature-name:               'stage3-closed-world-premise-refutation-verifier
  implementation-name:        'poo-mop-three-valued-closed-world-verifier
  exhaustive-trichotomy?:     #t
  forbids-spurious-unknown?:  #t
  monotone-under-addition?:   #t
  domain-agnostic?:           #t)

(.defgeneric premise-verifier-evaluate
  (verifier scope-atoms required-predicates covered-scopes observed-predicates))
(.defgeneric premise-verifier-merge-observed
  (verifier base-observed extra-observed))

;; ============================================================================
;; 2. Pure Case-Insensitive Canonical Atom Normalization & Trichotomy
;; ============================================================================

(def (%norm-atom a) => :string
  (string-downcase (string-trim (cond ((string? a) a)
                                      ((symbol? a) (symbol->string a))
                                      (else "")))))

(def (%atoms->set-ht (atoms : :list))
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (a)
        (let ((na (%norm-atom a)))
          (when (fx> (string-length na) 0)
            (hash-put! ht na #t))))
      atoms)
    ht))

(def (%dedup-norm-atoms (atoms : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (a)
        (let ((na (%norm-atom a)))
          (when (and (fx> (string-length na) 0) (not (hash-key? seen na)))
            (hash-put! seen na #t)
            (set! acc (cons na acc)))))
      atoms)
    (reverse acc)))

;; Pure O(|scope| + |required| + |covered| + |observed|) Closed-World Verifier.
;; Matches Lean 4 `verifyClosedWorldPremise` & `premise_refutation_iff_covered_and_missing`:
;;   - `scope-atoms` empty => scope vacuously covered iff `covered-scopes` is non-empty.
;;   - `verdict = 'premise-refuted` iff `scope-covered? = #t ∧ pair? missing-witnesses`.
(def (epistemic-verify-closed-world-premise
       (scope-atoms : :list)
       (required-predicates : :list)
       (covered-scopes : :list)
       (observed-predicates : :list)) => closed-world-premise-receipt
  (let* ((sc-norm  (%dedup-norm-atoms scope-atoms))
         (req-norm (%dedup-norm-atoms required-predicates))
         (cov-ht   (%atoms->set-ht covered-scopes))
         (obs-ht   (%atoms->set-ht observed-predicates))
         (miss-sc  (let lp ((xs sc-norm) (acc '()))
                     (if (null? xs) (reverse acc)
                         (lp (cdr xs) (if (hash-key? cov-ht (car xs)) acc (cons (car xs) acc))))))
         (sc-ok?   (and (fx> (hash-length cov-ht) 0) (null? miss-sc)))
         (matched  '())
         (missing  '()))
    (for-each
      (lambda (p)
        (if (hash-key? obs-ht p)
          (set! matched (cons p matched))
          (set! missing (cons p missing))))
      req-norm)
    (let* ((matched-r (reverse matched))
           (missing-r (reverse missing))
           (verdict   (cond
                        ((not sc-ok?)     'insufficient-scope)
                        ((null? missing-r) 'supported)
                        (else             'premise-refuted))))
      (make-closed-world-premise-receipt
        verdict sc-ok? sc-norm miss-sc req-norm matched-r missing-r (hash-length obs-ht)))))

;; Theorem 122a corollary: bare `UNKNOWN` is admissible ONLY on `'insufficient-scope`.
(def (epistemic-premise-receipt-allows-unknown? (r : closed-world-premise-receipt)) => :boolean
  (eq? (closed-world-premise-receipt-verdict r) 'insufficient-scope))

;; Structured domain-agnostic attestation alist for downstream projectors/templates.
(def (epistemic-premise-receipt-summary-alist (r : closed-world-premise-receipt)) => :list
  (list (cons 'verdict                 (closed-world-premise-receipt-verdict r))
        (cons 'scope-covered?          (closed-world-premise-receipt-scope-covered? r))
        (cons 'allows-unknown?         (epistemic-premise-receipt-allows-unknown? r))
        (cons 'missing-scope-atoms     (closed-world-premise-receipt-missing-scope-atoms r))
        (cons 'observed-matched        (closed-world-premise-receipt-observed-matched r))
        (cons 'missing-witnesses       (closed-world-premise-receipt-missing-witnesses r))
        (cons 'observed-inventory-size (closed-world-premise-receipt-observed-inventory-size r))))

;; ============================================================================
;; 3. POO MOP Method Bindings
;; ============================================================================

(.defmethod (premise-verifier-evaluate (_v (prototype ClosedWorldPremiseVerifier.))
                                       scope-atoms required-predicates covered-scopes observed-predicates)
  (epistemic-verify-closed-world-premise
    scope-atoms required-predicates covered-scopes observed-predicates))

(.defmethod (premise-verifier-merge-observed (_v (prototype ClosedWorldPremiseVerifier.))
                                             base-observed extra-observed)
  (%dedup-norm-atoms (append base-observed extra-observed)))
