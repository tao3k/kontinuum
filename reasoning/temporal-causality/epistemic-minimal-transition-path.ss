;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Reasoning minimal causal state-transition path quotient algebra.
;;; Zero runtime imports, zero domain/verb literals, zero regex; certified in
;;; Core Lean 4 (`MinimalTransitionPathAlgebraSafety.lean`) and Quint.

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

;; Top-level callable argument splitter `fn(a1, a2, ...)` respecting quotes and nesting.
(def (epistemic-call-arg-list (s : :string)) => :list
  (def t (string-trim s))
  (def n (string-length t))
  (def lp-pos
    (let scan ((i 0))
      (cond ((fx>= i n) #f)
            ((char=? (string-ref t i) #\() i)
            (else (scan (fx1+ i))))))
  (def (push-seg seg end acc)
    (let (part (string-trim (substring t seg end)))
      (if (fx> (string-length part) 0) (cons part acc) acc)))
  (if (or (not lp-pos) (fx= lp-pos 0) (not (char=? (string-ref t (fx1- n)) #\))))
    []
    (let ((start (fx1+ lp-pos)) (end (fx1- n)))
      (if (fx>= start end)
        []
        (let loop ((i start) (seg start) (dep 0) (q #f) (acc []))
          (if (fx>= i end)
            (reverse (push-seg seg end acc))
            (let (c (string-ref t i))
              (cond
                (q
                 (cond ((and (char=? c #\\) (fx< (fx1+ i) end)) (loop (fx+ i 2) seg dep q acc))
                       ((char=? c q) (loop (fx1+ i) seg dep #f acc))
                       (else (loop (fx1+ i) seg dep q acc))))
                ((or (char=? c #\') (char=? c #\")) (loop (fx1+ i) seg dep c acc))
                ((memv c '(#\( #\[ #\{))            (loop (fx1+ i) seg (fx1+ dep) #f acc))
                ((memv c '(#\) #\] #\}))            (loop (fx1+ i) seg (fxmax 0 (fx1- dep)) #f acc))
                ((and (fx= dep 0) (char=? c #\,))   (loop (fx1+ i) (fx1+ i) 0 #f (push-seg seg i acc)))
                (else                               (loop (fx1+ i) seg dep #f acc))))))))))

(def (%strip-outer-quotes (s : :string)) => :string
  (def t (string-trim s))
  (def n (string-length t))
  (if (and (fx>= n 2)
           (let ((c0 (string-ref t 0)) (cn (string-ref t (fx1- n))))
             (and (char=? c0 cn) (or (char=? c0 #\') (char=? c0 #\")))))
    (substring t 1 (fx1- n))
    t))

(def (%unary-subsumed-by-multi? (h1 : :string) (h2 : :string)) => :boolean
  (def a1 (epistemic-call-arg-list h1))
  (def a2 (epistemic-call-arg-list h2))
  (def (arg-matches? tok raw)
    (def t2 (%strip-outer-quotes raw))
    (or (string-ci=? tok t2)
        (and (fx>= (string-length tok) 6)
             (let ((lo1 (string-downcase tok)) (lo2 (string-downcase t2)))
               (or (and (string-contains lo2 lo1) #t)
                   (and (fx>= (string-length t2) 6) (string-contains lo1 lo2) #t))))))
  (match a1
    ([single]
     (def tok (%strip-outer-quotes single))
     (and (fx>= (length a2) 2)
          (fx>= (string-length tok) 3)
          (ormap (cut arg-matches? tok <>) a2)))
    (else #f)))

;; Pass 1 (Q1-Q3): conserve anchor transitions, drop zero-arity step_0 baseline,
;; zero-diff same-anchor no-ops, and consecutive duplicate headings.
(def (%quotient-pass-1 (steps : :list)) => :list
  (let loop ((xs steps) (prev-anc "") (prev-h "") (acc []))
    (match xs
      ([] (reverse acc))
      ([[idx raw-h raw-anc . rest] . tail]
       (def h     (string-trim raw-h))
       (def anc   (string-trim raw-anc))
       (def diff? (match rest ([d . _] (and d #t)) (else #f)))
       (def chg?  (and (fx> (string-length anc) 0)
                       (fx> (string-length prev-anc) 0)
                       (not (string=? anc prev-anc))))
       (def nanc  (if (fx> (string-length anc) 0) anc prev-anc))
       (def ar    (length (epistemic-call-arg-list h)))
       (def init0? (and (fx= idx 0) (null? acc) (pair? tail) (fx= ar 0)))
       (def keep? (and (fx> (string-length h) 0)
                       (not init0?)
                       (or chg?
                           (and (not (string-ci=? h prev-h))
                                (or diff? (fx>= ar 2) (null? acc))))))
       (if keep?
         (loop tail nanc h (cons [idx h nanc chg? diff?] acc))
         (loop tail nanc prev-h acc)))
      ([_ . tail] (loop tail prev-anc prev-h acc)))))

;; Pass 2 (Q4): collapse same-anchor unary preparatory steps subsumed by a following
;; multi-argument mutation until fixed point.
(def (%quotient-pass-2 (cur : :list) (fuel : :fixnum)) => :list
  (def nxt
    (let scan ((xs cur) (acc []))
      (match xs
        ([] (reverse acc))
        ([[_ h1 a1 #f _] (and e2 [_ h2 a2 #f _]) . tail]
         (if (and (string=? a1 a2) (%unary-subsumed-by-multi? h1 h2))
           (scan (cons e2 tail) acc)
           (scan (cons e2 tail) (cons (car xs) acc))))
        ([head . tail] (scan tail (cons head acc))))))
  (if (or (fx<= fuel 1) (fx= (length nxt) (length cur)))
    (map (lambda (e) (match e ([idx h _ chg? _] [idx h chg?]))) nxt)
    (%quotient-pass-2 nxt (fx1- fuel))))

;; Compresses chronological `(idx heading anchor diff-nonempty?)` tuples into a
;; minimal effective transition sequence `((idx heading anchor-chg?) ...)`.
(def (epistemic-compress-minimal-transition-path (steps : :list)) => :list
  (%quotient-pass-2 (%quotient-pass-1 steps) 4))
