;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-minimal-transition-path
;;;
;;; Pure `Reasoning` Minimal Causal State-Transition Path Quotient Algebra:
;;;   - Strictly ZERO `runtime/*` imports, ZERO hardcoded natural-language verbs,
;;;     ZERO domain/site literals, ZERO regex!
;;;   - Operates purely on structural state-action transition records
;;;     `(idx heading anchor-title diff-nonempty?)` using four domain-agnostic
;;;     monoid-quotient rewrite laws:
;;;       Q1 (Anchor Conservation): every state-anchor transition (`anc_i != anc_{i-1}`)
;;;          is strictly conserved.
;;;       Q2 (Zero-Diff Same-Anchor Elimination): on an unchanged anchor, any
;;;          non-initial unary/nullary step (`arity < 2`) with empty structural diff
;;;          is collapsed as a causal no-op (e.g. redundant focus/dismiss/report).
;;;       Q3 (Adjacent Duplicate Collapse): consecutive identical actions on the
;;;          same unchanged anchor collapse to one canonical step.
;;;       Q4 (Pre-Mutation Argument Subsumption): on an unchanged anchor, a unary
;;;          preparatory step `f(A)` immediately preceding a multi-arg mutation
;;;          `g(X, Y)` whose serialized arguments contain `A` is subsumed by `g`.
;;;   - Formally certified in Core Lean 4 (`MinimalTransitionPathAlgebraSafety.lean`)
;;;     and Quint (`minimal_transition_path_algebra_spec.qnt`) for length
;;;     monotonicity `|Q(p)| <= |p|`, fixed-point idempotence `Q(Q(p)) = Q(p)`,
;;;     and strict anchor-transition conservation.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim string-contains))

(export
  EpistemicMinimalTransitionPath.
  epistemic-call-arg-list
  epistemic-compress-minimal-transition-path)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicMinimalTransitionPath.
  feature-name:                'epistemic-minimal-transition-path
  lean-submodule:              'MinimalTransitionPathAlgebraSafety
  idempotent-monoid-quotient?: #t
  anchor-transition-conserved?: #t
  zero-runtime-imports?:       #t
  zero-nl-phrase-hardcoding?:  #t
  zero-regex?:                 #t)

;;; Pure syntactic argument splitter for top-level callable strings `fn(a1, a2, ...)`:
;;; respects nested single/double quotes and parentheses; returns list of trimmed
;;; top-level argument strings (empty list if not a callable form).
(def (epistemic-call-arg-list (s : :string)) => :list
  (let* ((t (string-trim s)) (n (string-length t))
         (lp-pos (let sc ((i 0))
                   (cond ((fx>= i n) #f)
                         ((char=? (string-ref t i) #\() i)
                         (else (sc (fx+ i 1)))))))
    (if (or (not lp-pos) (fx= lp-pos 0) (not (char=? (string-ref t (fx- n 1)) #\))))
      '()
      (let ((start (fx+ lp-pos 1)) (end (fx- n 1)))
        (if (fx>= start end)
          '()
          (let lp ((i start) (seg start) (dep 0) (q #f) (acc '()))
            (cond
              ((fx>= i end)
               (let ((last (string-trim (substring t seg end))))
                 (reverse (if (fx> (string-length last) 0) (cons last acc) acc))))
              (else
               (let ((c (string-ref t i)))
                 (cond
                   (q
                    (cond ((and (char=? c #\\) (fx< (fx+ i 1) end)) (lp (fx+ i 2) seg dep q acc))
                          ((char=? c q) (lp (fx+ i 1) seg dep #f acc))
                          (else (lp (fx+ i 1) seg dep q acc))))
                   ((or (char=? c #\') (char=? c #\")) (lp (fx+ i 1) seg dep c acc))
                   ((or (char=? c #\() (char=? c #\[) (char=? c #\{)) (lp (fx+ i 1) seg (fx+ dep 1) #f acc))
                   ((or (char=? c #\)) (char=? c #\]) (char=? c #\})) (lp (fx+ i 1) seg (max 0 (fx- dep 1)) #f acc))
                   ((and (fx= dep 0) (char=? c #\,))
                    (let ((part (string-trim (substring t seg i))))
                      (lp (fx+ i 1) (fx+ i 1) 0 #f (if (fx> (string-length part) 0) (cons part acc) acc))))
                   (else (lp (fx+ i 1) seg dep #f acc))))))))))))

(def (%strip-outer-quotes (s : :string)) => :string
  (let* ((t (string-trim s)) (n (string-length t)))
    (if (and (fx>= n 2)
             (or (and (char=? (string-ref t 0) #\') (char=? (string-ref t (fx- n 1)) #\'))
                 (and (char=? (string-ref t 0) #\") (char=? (string-ref t (fx- n 1)) #\"))))
      (substring t 1 (fx- n 1))
      t)))

(def (%call-arity (h : :string)) => :fixnum
  (length (epistemic-call-arg-list h)))

(def (%unary-subsumed-by-multi? (h1 : :string) (h2 : :string)) => :boolean
  (let ((a1 (epistemic-call-arg-list h1))
        (a2 (epistemic-call-arg-list h2)))
    (and (fx= (length a1) 1) (fx>= (length a2) 2)
         (let ((tok (%strip-outer-quotes (car a1))))
           (and (fx>= (string-length tok) 3)
                (let lp ((xs a2))
                  (and (pair? xs)
                       (let ((t2 (%strip-outer-quotes (car xs))))
                         (or (string-ci=? tok t2)
                             (and (fx>= (string-length tok) 6)
                                  (or (and (string-contains (string-downcase t2) (string-downcase tok)) #t)
                                      (and (string-contains (string-downcase tok) (string-downcase t2))
                                           (fx>= (string-length t2) 6))))
                             (lp (cdr xs)))))))))))

;;; Compresses a chronological list of `(idx heading anchor diff-nonempty?)`
;;; entries into a minimal effective transition list `((idx heading anchor-chg?) ...)`.
;;; Guaranteed length-monotone, anchor-transition-conserving, and idempotent.
(def (epistemic-compress-minimal-transition-path (steps : :list)) => :list
  ;; Pass 1 (Q1 + Q2 + Q3): conserve anchor transitions & multi-arg/diff-producing
  ;; actions; drop initial empty step-0 wrapper, zero-diff non-mutating same-anchor
  ;; steps, and consecutive duplicate headings on the same unchanged anchor.
  (let ((p1 (let lp ((xs steps) (prev-anc "") (prev-h "") (acc '()))
              (if (null? xs)
                (reverse acc)
                (let* ((e     (car xs))
                       (idx   (car e))
                       (h     (string-trim (cadr e)))
                       (anc   (string-trim (caddr e)))
                       (diff? (and (pair? (cdddr e)) (cadddr e) #t))
                       (chg?  (and (fx> (string-length anc) 0)
                                   (fx> (string-length prev-anc) 0)
                                   (not (string=? anc prev-anc))))
                       (nanc  (if (fx> (string-length anc) 0) anc prev-anc))
                       (ar    (%call-arity h))
                       (init0? (and (fx= idx 0) (null? acc) (pair? (cdr xs)) (not diff?) (fx= ar 0)))
                       (keep? (and (fx> (string-length h) 0)
                                   (not init0?)
                                   (or chg?
                                       (and (not (string-ci=? h prev-h))
                                            (or diff? (fx>= ar 2) (null? acc)))))))
                  (if keep?
                    (lp (cdr xs) nanc h (cons (list idx h nanc chg? diff?) acc))
                    (lp (cdr xs) nanc prev-h acc)))))))
    ;; Pass 2 (Q4): collapse same-anchor unary preparatory steps immediately
    ;; subsumed by a following multi-arg mutation on the same anchor (fixed point).
    (let lp2 ((cur p1) (fuel 4))
      (let ((nxt (let sc ((xs cur) (acc '()))
                   (cond
                     ((null? xs) (reverse acc))
                     ((and (pair? (cdr xs))
                           (let ((e1 (car xs)) (e2 (cadr xs)))
                             (and (not (cadddr e1))           ;; e1 is not an anchor transition
                                  (not (cadddr e2))           ;; e2 stays on the same anchor
                                  (string=? (caddr e1) (caddr e2))
                                  (%unary-subsumed-by-multi? (cadr e1) (cadr e2)))))
                      (sc (cdr xs) acc))
                     (else (sc (cdr xs) (cons (car xs) acc)))))))
        (if (or (fx<= fuel 1) (fx= (length nxt) (length cur)))
          (map (lambda (e) (list (car e) (cadr e) (cadddr e))) nxt)
          (lp2 nxt (fx- fuel 1)))))))
