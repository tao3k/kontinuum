;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Types: `reasoning/temporal-causality/features/declarative-operator/types.ss`
;;;
;;; Domain-agnostic declarative operator schema, slot specifications, fail-closed
;;; resource delta envelopes, structured lift outcomes, and Proof-AST render
;;; verification verdicts (`REQ-DELC-60`).
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO hardcoded domain vocabulary.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export
  (struct-out causal-slot-spec)
  (struct-out resource-delta-envelope)
  (struct-out declarative-operator-schema)
  (struct-out declarative-lifter-outcome)
  (struct-out render-invariant-verdict)
  DeclarativeOperatorScopeType)

(declare (block) (standard-bindings) (extended-bindings))

;; Declarative telemetry slot contract.
;;   `kind`: `'fact-enum` (maps wire string token -> Kleene/symbol value on `(subject, pred-or-resource)`)
;;        or `'resource-int` (maps bounded signed integer -> resource symbol `pred-or-resource`).
;;   `enum-map`: alist `((wire-token-downcase-str . canonical-symbol) ...)` for `'fact-enum`.
(defstruct causal-slot-spec
  ((wire-key             : :string)
   (kind                 : :symbol)
   (subject              : :symbol)
   (pred-or-resource     : :symbol)
   (enum-map             : :list)
   (min-val              : :fixnum)
   (max-val              : :fixnum)
   (required?            : :boolean)
   (default-window-before : :fixnum)
   (default-window-after  : :fixnum))
  final: #t)

;; Fail-closed per-resource abduction delta envelope.
;; Any resource absent from `resource-envelopes` defaults to `[0.0, 0.0]`
;; so neural abduction can NEVER fabricate undeclared resources.
(defstruct resource-delta-envelope
  ((resource  : :symbol)
   (min-delta : :real)
   (max-delta : :real))
  final: #t)

;; Domain-agnostic declarative causal operator schema.
;; Compiled into content-addressed star-root prompts (`schema-digest`),
;; high-authority slot grounding predicates, ambiguity-preserving tokenized
;; lifter parsers, and universal anti-god-mode abduction guards.
(defstruct declarative-operator-schema
  ((schema-id             : :symbol)
   (schema-digest         : :string)
   (safety-floor          : :list)
   (slot-specs            : :list)
   (resource-envelopes    : :list)
   (repairable-predicates : :list)     ;; list of `(subject . pred)` explicitly repairable by abduction
   (min-egress-cost       : :real)
   (max-egress-cost       : :real)
   (default-fallback-action : :symbol)
   (abduction-template    : :string))
  final: #t)

;; Output of structured, injection-resistant, ambiguity-preserving lifting.
;; Contradictory duplicate keys NEVER silently collapse; instead they populate
;; `ambiguous-slots`, `assumptions`, and `belief-branches` for Dusa multi-world solving.
(defstruct declarative-lifter-outcome
  ((facts              : :list)
   (resources          : :list)        ;; alist `((res-sym . fixnum) ...)`
   (assumptions        : :list)
   (belief-branches    : :list)        ;; list of `belief-branch` structs for contradictory/ambiguous slots
   (ambiguous-slots    : :list)        ;; list of wire-keys with conflicting/ambiguous values
   (rejected-tokens    : :fixnum))
  final: #t)

;; Post-verification verdict for optional neural prose rendering against
;; a certified Proof-AST plan.
(defstruct render-invariant-verdict
  ((valid?     : :boolean)
   (violations : :list))
  final: #t)

(def DeclarativeOperatorScopeType
  (make-feature-scope-contract
    'temporal-causality/declarative-operator-feature
    'declarative-operator
    'declarative-operator
    'domain-agnostic-declarative-causal-operator
    required-export-slot: 'operator))
