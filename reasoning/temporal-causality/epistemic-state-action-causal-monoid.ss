;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-state-action-causal-monoid
;;;
;;; Pure Core Reasoning State-Action-Effect Causal Monoid (`Theorem 121`).
;;;
;;; Architectural Boundary:
;;;   - Lives strictly in `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;     ZERO Org syntax formatting, ZERO benchmark/site/widget/NL hardcoding).
;;;   - Models arbitrary state-transition observations `(S_{t-1}, A_t, S_t, outcome_t)`
;;;     as an associative monoid `(Δ, ⊕, Δ_id)` with exact cancellation:
;;;       appeared(d1 ⊕ d2)    = appeared(d2) ∪ (appeared(d1) \ disappeared(d2))
;;;       disappeared(d1 ⊕ d2) = disappeared(d2) ∪ (disappeared(d1) \ appeared(d2))
;;;       sig(d1 ⊕ d2)         = sig(d1) ∨ sig(d2)
;;;   - Machine-verified in Lean 4 Submodule 26 (`Theorems 121a-121c`, zero Mathlib,
;;;     zero `sorry`) and Quint/Apalache (`state_action_causal_monoid_premise_refutation_spec.qnt`).

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :std/list/list filter))

(export
  (struct-out causal-transition-delta)
  (struct-out causal-trajectory-summary)
  (struct-out causal-contrast-pair)
  CausalStateActionMonoid.
  causal-monoid-diff              causal-monoid-diff$clos-generic
  causal-monoid-compose           causal-monoid-compose$clos-generic
  causal-monoid-fold-transitions  causal-monoid-fold-transitions$clos-generic
  causal-monoid-pair-contrasts    causal-monoid-pair-contrasts$clos-generic
  causal-delta-identity
  causal-delta-well-formed?
  causal-state-diff-lists
  causal-atom-signature-pair
  causal-state-diff
  causal-delta-compose
  causal-delta-fold
  causal-build-trajectory-summary
  causal-pair-failure-success-trajectories)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Pure Structs & POO MOP Prototype (`Theorem 121`)
;; ============================================================================

;; Pure state-action-effect transition delta over arbitrary string atoms.
;; Signature is stored as two 56-bit fixnum bitmasks `(sig-lo, sig-hi)` (112 bits)
;; for zero-bignum O(1) bitwise OR monoid composition.
(defstruct causal-transition-delta
  ((appeared         : :list)     ;; deduplicated atoms in `S_after \ S_before`
   (disappeared      : :list)     ;; deduplicated atoms in `S_before \ S_after`
   (sig-lo           : :fixnum)   ;; low 56-bit commutative OR routing signature
   (sig-hi           : :fixnum)   ;; high 56-bit commutative OR routing signature
   (action-label     : :string)   ;; opaque caller action label ("" for folded/identity)
   (outcome-polarity : :symbol)   ;; 'neutral | 'success | 'failure
   (step-index       : :fixnum))  ;; originating transition index (-1 for folded/identity)
  transparent: #t
  final: #t)

(defstruct causal-trajectory-summary
  ((traj-id          : :string)
   (scope-key        : :string)
   (outcome-polarity : :symbol)   ;; 'neutral | 'success | 'failure
   (step-count       : :fixnum)
   (net-delta        : causal-transition-delta)
   (step-deltas      : :list))
  transparent: #t
  final: #t)

(defstruct causal-contrast-pair
  ((failure-traj-id  : :string)
   (success-traj-id  : :string)
   (shared-sig-bits  : :fixnum)
   (failure-only-app : :list)
   (success-only-app : :list))
  transparent: #t
  final: #t)

(.def CausalStateActionMonoid.
  feature-name:           'stage3-state-action-effect-causal-monoid
  implementation-name:    'poo-mop-associative-cancellation-monoid
  associative?:           #t
  exact-cancellation?:    #t
  zero-fn-signature-hom?: #t
  domain-agnostic?:       #t)

(.defgeneric causal-monoid-diff (monoid prev-atoms curr-atoms action-label outcome-polarity step-index))
(.defgeneric causal-monoid-compose (monoid d1 d2))
(.defgeneric causal-monoid-fold-transitions (monoid deltas))
(.defgeneric causal-monoid-pair-contrasts (monoid summaries max-pairs))

;; ============================================================================
;; 2. Pure Fixnum Signature Hashing & Exact Set-Difference (`Theorem 121`)
;; ============================================================================

(def (%hash-atom-56 (s : :string) (seed : :fixnum)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (h seed))
      (if (fx>= i n)
        (fxand h #xFFFFFFFFFFFFFF)
        (let* ((c  (char->integer (string-ref s i)))
               (h1 (fxand (fx* (fxxor h c) 16777619) #xFFFFFFFFFFFFFF)))
          (lp (fx+ i 1) h1))))))

(def (causal-atom-signature-pair (atoms : :list))
  (let lp ((xs atoms) (lo 0) (hi 0))
    (if (null? xs)
      (values lo hi)
      (let* ((a  (car xs))
             (s  (if (string? a) a ""))
             (h1 (%hash-atom-56 s 2166136261))
             (h2 (%hash-atom-56 s 1469598103))
             (b1 (fxmodulo h1 56))
             (b2 (fxmodulo h2 56)))
        (lp (cdr xs)
            (fxior lo (fxarithmetic-shift-left 1 b1))
            (fxior hi (fxarithmetic-shift-left 1 b2)))))))

(def (%dedup-preserving-order (xs : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (x)
        (when (and (string? x) (not (hash-key? seen x)))
          (hash-put! seen x #t)
          (set! acc (cons x acc))))
      xs)
    (reverse acc)))

(def (%list-subtract-ht (xs : :list) (sub-ht : :t)) => :list
  (let ((acc '()))
    (for-each
      (lambda (x)
        (unless (hash-key? sub-ht x)
          (set! acc (cons x acc))))
      xs)
    (reverse acc)))

(def (%list->set-ht (xs : :list))
  (let ((ht (make-hash-table)))
    (for-each (lambda (x) (when (string? x) (hash-put! ht x #t))) xs)
    ht))

(def (%popcount-56 (x : :fixnum)) => :fixnum
  (let lp ((v (fxand x #xFFFFFFFFFFFFFF)) (c 0))
    (if (fx= v 0) c
        (lp (fxand v (fx- v 1)) (fx+ c 1)))))

;; Pure O(|S_before| + |S_after|) exact state-transition set difference.
;; Preserves first-occurrence order of both `appeared` and `disappeared`.
(def (causal-state-diff-lists (prev-atoms : :list) (curr-atoms : :list))
  (let ((p-ht (%list->set-ht prev-atoms))
        (c-ht (%list->set-ht curr-atoms))
        (app-seen (make-hash-table))
        (dis-seen (make-hash-table))
        (app '())
        (dis '()))
    (for-each
      (lambda (a)
        (when (and (string? a) (not (hash-key? p-ht a)) (not (hash-key? app-seen a)))
          (hash-put! app-seen a #t)
          (set! app (cons a app))))
      curr-atoms)
    (for-each
      (lambda (a)
        (when (and (string? a) (not (hash-key? c-ht a)) (not (hash-key? dis-seen a)))
          (hash-put! dis-seen a #t)
          (set! dis (cons a dis))))
      prev-atoms)
    (values (reverse app) (reverse dis))))

(def (causal-delta-identity) => causal-transition-delta
  (make-causal-transition-delta '() '() 0 0 "" 'neutral -1))

;; Checks Lean 4 `deltaWellFormed`: `appeared ∩ disappeared = ∅`.
(def (causal-delta-well-formed? (d : causal-transition-delta)) => :boolean
  (let ((a-ht (%list->set-ht (causal-transition-delta-appeared d))))
    (let lp ((ds (causal-transition-delta-disappeared d)))
      (cond
        ((null? ds) #t)
        ((hash-key? a-ht (car ds)) #f)
        (else (lp (cdr ds)))))))

(def (causal-state-diff
       (prev-atoms : :list)
       (curr-atoms : :list)
       action-label:     (act : :string := "")
       outcome-polarity: (pol : :symbol := 'neutral)
       step-index:       (idx : :fixnum := 0)) => causal-transition-delta
  (let-values (((app dis) (causal-state-diff-lists prev-atoms curr-atoms)))
    (let-values (((alo ahi) (causal-atom-signature-pair app))
                 ((dlo dhi) (causal-atom-signature-pair dis)))
      (make-causal-transition-delta
        app dis (fxior alo dlo) (fxior ahi dhi) act pol idx))))

;; Exact associative transition composition `d1 ⊕ d2` (`Theorems 121a-121c`):
;;   appeared(d1 ⊕ d2)    = dedup(appeared(d2) ∪ (appeared(d1) \ disappeared(d2)))
;;   disappeared(d1 ⊕ d2) = dedup(disappeared(d2) ∪ (disappeared(d1) \ appeared(d2)))
;;   sig(d1 ⊕ d2)         = sig(d1) | sig(d2)
(def (causal-delta-compose (d1 : causal-transition-delta)
                           (d2 : causal-transition-delta)) => causal-transition-delta
  (let* ((a1  (causal-transition-delta-appeared d1))
         (x1  (causal-transition-delta-disappeared d1))
         (a2  (causal-transition-delta-appeared d2))
         (x2  (causal-transition-delta-disappeared d2))
         (a2-ht (%list->set-ht a2))
         (x2-ht (%list->set-ht x2))
         (net-a (%dedup-preserving-order (append (%list-subtract-ht a1 x2-ht) a2)))
         (net-x (%dedup-preserving-order (append (%list-subtract-ht x1 a2-ht) x2)))
         (p1  (causal-transition-delta-outcome-polarity d1))
         (p2  (causal-transition-delta-outcome-polarity d2))
         (pol (cond ((or (eq? p1 'failure) (eq? p2 'failure)) 'failure)
                    ((not (eq? p2 'neutral)) p2)
                    (else p1))))
    (make-causal-transition-delta
      net-a net-x
      (fxior (causal-transition-delta-sig-lo d1) (causal-transition-delta-sig-lo d2))
      (fxior (causal-transition-delta-sig-hi d1) (causal-transition-delta-sig-hi d2))
      "" pol -1)))

(def (causal-delta-fold (deltas : :list)) => causal-transition-delta
  (let lp ((xs deltas) (acc (causal-delta-identity)))
    (if (null? xs) acc
        (lp (cdr xs) (causal-delta-compose acc (car xs))))))

(def (causal-build-trajectory-summary
       (traj-id : :string)
       (scope-key : :string)
       (outcome-polarity : :symbol)
       (state-atom-lists : :list)
       action-labels: (acts : :list := '())) => causal-trajectory-summary
  (let lp ((ss state-atom-lists) (as acts) (prev '()) (idx 0) (acc '()))
    (if (null? ss)
      (let* ((ds  (reverse acc))
             (net (causal-delta-fold ds)))
        (make-causal-trajectory-summary
          traj-id scope-key outcome-polarity idx net ds))
      (let* ((cur (car ss))
             (act (if (and (pair? as) (string? (car as))) (car as) ""))
             (d   (if (fx= idx 0)
                    (causal-state-diff '() cur action-label: act outcome-polarity: outcome-polarity step-index: 0)
                    (causal-state-diff prev cur action-label: act outcome-polarity: outcome-polarity step-index: idx))))
        (lp (cdr ss) (if (pair? as) (cdr as) '()) cur (fx+ idx 1) (cons d acc))))))

;; Domain-agnostic failure/success causal contrast pairing:
;; pairs `'failure` summaries with `'success` summaries sharing scope & highest
;; signature overlap so causal gotchas surface from pure structure (0 NL rules!).
(def (causal-pair-failure-success-trajectories
       (summaries : :list)
       max-pairs: (max-p : :fixnum := 4)) => :list
  (let ((fails (filter (lambda (s) (eq? (causal-trajectory-summary-outcome-polarity s) 'failure)) summaries))
        (succs (filter (lambda (s) (eq? (causal-trajectory-summary-outcome-polarity s) 'success)) summaries))
        (pairs '()))
    (for-each
      (lambda (f)
        (let* ((fd (causal-trajectory-summary-net-delta f))
               (fsc (causal-trajectory-summary-scope-key f))
               (best #f)
               (best-bits -1))
          (for-each
            (lambda (s)
              (when (or (fx= (string-length fsc) 0)
                        (string-ci=? fsc (causal-trajectory-summary-scope-key s)))
                (let* ((sd (causal-trajectory-summary-net-delta s))
                       (ov (fx+ (%popcount-56 (fxand (causal-transition-delta-sig-lo fd)
                                                     (causal-transition-delta-sig-lo sd)))
                                (%popcount-56 (fxand (causal-transition-delta-sig-hi fd)
                                                     (causal-transition-delta-sig-hi sd))))))
                  (when (fx> ov best-bits)
                    (set! best-bits ov)
                    (set! best s)))))
            succs)
          (when (and best (fx> best-bits 0))
            (let* ((sd (causal-trajectory-summary-net-delta best))
                   (f-app (causal-transition-delta-appeared fd))
                   (s-app (causal-transition-delta-appeared sd))
                   (f-ht  (%list->set-ht f-app))
                   (s-ht  (%list->set-ht s-app)))
              (set! pairs
                    (cons (make-causal-contrast-pair
                            (causal-trajectory-summary-traj-id f)
                            (causal-trajectory-summary-traj-id best)
                            best-bits
                            (%list-subtract-ht f-app s-ht)
                            (%list-subtract-ht s-app f-ht))
                          pairs))))))
      fails)
    (let lp ((xs (reverse pairs)) (k 0) (out '()))
      (if (or (null? xs) (fx>= k max-p)) (reverse out)
          (lp (cdr xs) (fx+ k 1) (cons (car xs) out))))))

;; ============================================================================
;; 3. POO MOP Method Bindings
;; ============================================================================

(.defmethod (causal-monoid-diff (_m (prototype CausalStateActionMonoid.))
                                prev-atoms curr-atoms action-label outcome-polarity step-index)
  (causal-state-diff prev-atoms curr-atoms
                     action-label: action-label
                     outcome-polarity: outcome-polarity
                     step-index: step-index))

(.defmethod (causal-monoid-compose (_m (prototype CausalStateActionMonoid.)) d1 d2)
  (causal-delta-compose d1 d2))

(.defmethod (causal-monoid-fold-transitions (_m (prototype CausalStateActionMonoid.)) deltas)
  (causal-delta-fold deltas))

(.defmethod (causal-monoid-pair-contrasts (_m (prototype CausalStateActionMonoid.)) summaries max-pairs)
  (causal-pair-failure-success-trajectories summaries max-pairs: max-pairs))
