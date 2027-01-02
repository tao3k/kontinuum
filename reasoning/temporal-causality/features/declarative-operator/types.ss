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

(import (only-in :clan/poo/object force-object)
        (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export
  (struct-out causal-slot-spec)
  (struct-out resource-delta-envelope)
  (struct-out declarative-operator-schema)
  (struct-out declarative-lifter-outcome)
  (struct-out render-invariant-verdict)
  causal-slot-kind-valid?
  causal-slot-spec-coherent?
  resource-delta-envelope-coherent?
  declarative-operator-schema-coherent?
  declarative-lifter-outcome-coherent?
  render-invariant-verdict-coherent?
  make-checked-causal-slot-spec
  make-checked-resource-delta-envelope
  make-checked-render-invariant-verdict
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

;; Load-time immutable O(1) `eq?` set of closed declarative slot kinds.
(def +causal-slot-kind-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'fact-enum #t)
    (hash-put! ht 'resource-int #t)
    ht))

(def (%nonempty-sym? v) => :boolean
  (if (and (symbol? v) (fx> (string-length (symbol->string v)) 0)) #t #f))

(def (%nonempty-str? v) => :boolean
  (if (and (string? v) (fx> (string-length v) 0)) #t #f))

(def (causal-slot-kind-valid? k) => :boolean
  (if (and (symbol? k) (hash-get +causal-slot-kind-set+ k)) #t #f))

(def (%enum-map-valid? emap) => :boolean
  (if (and (pair? emap)
           (let ((seen (make-hash-table)))
             (let lp ((xs emap))
               (cond
                ((null? xs) #t)
                ((and (pair? xs)
                      (pair? (car xs))
                      (%nonempty-str? (caar xs))
                      (%nonempty-sym? (cdar xs))
                      (not (hash-get seen (caar xs))))
                 (hash-put! seen (caar xs) #t)
                 (lp (cdr xs)))
                (else #f)))))
    #t #f))

(def (causal-slot-spec-coherent? s) => :boolean
  (if (and (causal-slot-spec? s)
           (%nonempty-str? (causal-slot-spec-wire-key s))
           (causal-slot-kind-valid? (causal-slot-spec-kind s))
           (%nonempty-sym? (causal-slot-spec-subject s))
           (%nonempty-sym? (causal-slot-spec-pred-or-resource s))
           (fixnum? (causal-slot-spec-default-window-before s))
           (fx>= (causal-slot-spec-default-window-before s) 0)
           (fixnum? (causal-slot-spec-default-window-after s))
           (fx>= (causal-slot-spec-default-window-after s) 0)
           (if (eq? (causal-slot-spec-kind s) 'fact-enum)
             (%enum-map-valid? (causal-slot-spec-enum-map s))
             (and (fixnum? (causal-slot-spec-min-val s))
                  (fixnum? (causal-slot-spec-max-val s))
                  (fx<= (causal-slot-spec-min-val s) (causal-slot-spec-max-val s)))))
    #t #f))

(def (resource-delta-envelope-coherent? env) => :boolean
  (if (and (resource-delta-envelope? env)
           (%nonempty-sym? (resource-delta-envelope-resource env))
           (let ((lo (resource-delta-envelope-min-delta env))
                 (hi (resource-delta-envelope-max-delta env)))
             (and (real? lo) (finite? lo)
                  (real? hi) (finite? hi)
                  (<= lo hi))))
    #t #f))

(def (%slot-specs-unique-and-coherent? specs) => :boolean
  (if (and (pair? specs)
           (let ((seen (make-hash-table)))
             (let lp ((xs specs))
               (cond
                ((null? xs) #t)
                ((and (pair? xs)
                      (causal-slot-spec-coherent? (car xs))
                      (let ((wk (causal-slot-spec-wire-key (car xs))))
                        (and (not (hash-get seen wk))
                             (begin (hash-put! seen wk #t) #t))))
                 (lp (cdr xs)))
                (else #f)))))
    #t #f))

(def (%resource-envelopes-unique-and-coherent? envs) => :boolean
  (if (let ((seen (make-hash-table-eq)))
        (let lp ((xs envs))
          (cond
           ((null? xs) #t)
           ((and (pair? xs)
                 (resource-delta-envelope-coherent? (car xs))
                 (let ((r (resource-delta-envelope-resource (car xs))))
                   (and (not (hash-get seen r))
                        (begin (hash-put! seen r #t) #t))))
            (lp (cdr xs)))
           (else #f))))
    #t #f))

(def (%repairable-predicates-valid? preds) => :boolean
  (if (let lp ((xs preds))
        (cond
         ((null? xs) #t)
         ((and (pair? xs) (pair? (car xs))
               (%nonempty-sym? (caar xs)) (%nonempty-sym? (cdar xs)))
          (lp (cdr xs)))
         (else #f)))
    #t #f))

(def (declarative-operator-schema-coherent? sch) => :boolean
  (if (and (declarative-operator-schema? sch)
           (%nonempty-sym? (declarative-operator-schema-schema-id sch))
           (%nonempty-str? (declarative-operator-schema-schema-digest sch))
           (%nonempty-sym? (declarative-operator-schema-default-fallback-action sch))
           (%nonempty-str? (declarative-operator-schema-abduction-template sch))
           (list? (declarative-operator-schema-safety-floor sch))
           (let ((lo (declarative-operator-schema-min-egress-cost sch))
                 (hi (declarative-operator-schema-max-egress-cost sch)))
             (and (real? lo) (finite? lo) (>= lo 0)
                  (real? hi) (finite? hi) (<= lo hi)))
           (%slot-specs-unique-and-coherent? (declarative-operator-schema-slot-specs sch))
           (%resource-envelopes-unique-and-coherent? (declarative-operator-schema-resource-envelopes sch))
           (%repairable-predicates-valid? (declarative-operator-schema-repairable-predicates sch)))
    #t #f))

(def (declarative-lifter-outcome-coherent? out) => :boolean
  (if (and (declarative-lifter-outcome? out)
           (list? (declarative-lifter-outcome-facts out))
           (list? (declarative-lifter-outcome-assumptions out))
           (list? (declarative-lifter-outcome-belief-branches out))
           (let ((rej (declarative-lifter-outcome-rejected-tokens out)))
             (and (fixnum? rej) (fx>= rej 0)))
           (let lp ((xs (declarative-lifter-outcome-resources out)))
             (cond ((null? xs) #t)
                   ((and (pair? xs) (pair? (car xs))
                         (%nonempty-sym? (caar xs)) (fixnum? (cdar xs)))
                    (lp (cdr xs)))
                   (else #f)))
           (let lp ((xs (declarative-lifter-outcome-ambiguous-slots out)))
             (cond ((null? xs) #t)
                   ((and (pair? xs) (%nonempty-str? (car xs)))
                    (lp (cdr xs)))
                   (else #f))))
    #t #f))

(def (render-invariant-verdict-coherent? v) => :boolean
  (if (and (render-invariant-verdict? v)
           (list? (render-invariant-verdict-violations v))
           (eq? (render-invariant-verdict-valid? v)
                (null? (render-invariant-verdict-violations v))))
    #t #f))

(def (make-checked-causal-slot-spec
       wire-key kind subject pred-or-resource enum-map
       min-val max-val required? default-window-before default-window-after)
  (let ((s (make-causal-slot-spec
             wire-key kind subject pred-or-resource enum-map
             min-val max-val required? default-window-before default-window-after)))
    (unless (causal-slot-spec-coherent? s)
      (error "declarative-operator: incoherent causal-slot-spec" wire-key kind))
    s))

(def (make-checked-resource-delta-envelope resource min-delta max-delta)
  (let ((env (make-resource-delta-envelope resource min-delta max-delta)))
    (unless (resource-delta-envelope-coherent? env)
      (error "declarative-operator: incoherent resource-delta-envelope" resource min-delta max-delta))
    env))

(def (make-checked-render-invariant-verdict valid? violations)
  (let ((v (make-render-invariant-verdict valid? violations)))
    (unless (render-invariant-verdict-coherent? v)
      (error "declarative-operator: render-invariant-verdict valid? disagrees with violations" valid? violations))
    v))

(def DeclarativeOperatorScopeType
  (make-feature-scope-contract
    'temporal-causality/declarative-operator-feature
    'declarative-operator
    'declarative-operator
    'domain-agnostic-declarative-causal-operator
    required-export-slot: 'operator))

(force-object DeclarativeOperatorScopeType)
