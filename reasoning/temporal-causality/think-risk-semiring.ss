;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain `Reasoning` / Subdomain `temporal-causality` (RFC-0004 Axiom III+):
;;; Unboxed 60-Bit Gambit Fixnum Conformal Risk Semiring, Open-World Stratified
;;; Negation `CompletenessWitness` Gate & Culprit-Directed `cut-pos` Finder
;;; (`reasoning/temporal-causality/think-risk-semiring.ss`).
;;;
;;; Pure Gerbil Scheme: ZERO external C/FFI, ZERO Bignum heap allocations on 64-bit
;;; Gambit (`word < 2^60` -> `(fixnum? word) == #t`), ZERO `server/` coupling.

(export +ascent-risk-top32+
        +ascent-tau-cert-default-milli+
        +ascent-mahal-ood-max-x100+
        +ascent-gambit-fixnum-ceiling60+
        (struct-out ascent-conformal-report)
        ascent-pack-provenance-60
        ascent-provenance-epoch
        ascent-provenance-cut-pos
        ascent-provenance-risk-milli
        ascent-risk-oplus
        ascent-risk-otimes
        ascent-conformal-lcb-risk-milli
        ascent-open-world-negation-risk-milli
        ascent-evaluate-conformal-semiring)

(def +ascent-risk-top32+              #xFFFFFFFF)
(def +ascent-tau-cert-default-milli+  105)
(def +ascent-mahal-ood-max-x100+      300)
(def +ascent-gambit-fixnum-ceiling60+ (arithmetic-shift 1 60))

;; Structured Axiom III+ conformal semiring evaluation report:
;;   - `admitted?`:            `#t` iff all target goals solved, `not unsat?`, AND `total-risk-milli <= tau-cert-milli`
;;   - `unsat?`:               `#t` iff at least one `contradictions` pair is jointly derived
;;   - `total-risk-milli`:     correlation-free Boole union risk (milli-nats) including Open-World negation risk
;;   - `culprit-cut-pos`:      `SRFI-226` / `GDN` continuation cut position (`0..65535`) of maximal-risk `UNSAT` premise
;;   - `culprit-risk-milli`:   milli-nat risk of the culprit hypothesis (`0` if none)
;;   - `stale-epoch-dropped`:  count of retracted stale-epoch tuples filtered out (`Defect M6` fence)
;;   - `solved-goals`:         list of solved `(subj pred obj)` target goals
;;   - `conflicts`:            list of `(subj p1 p2)` contradiction witnesses
(defstruct ascent-conformal-report
  ((admitted?           : :boolean)
   (unsat?              : :boolean)
   (total-risk-milli    : :integer)
   (culprit-cut-pos     : :fixnum)
   (culprit-risk-milli  : :integer)
   (stale-epoch-dropped : :fixnum)
   (solved-goals        : :list)
   (conflicts           : :list))
  final: #t
  id: tao3k/kontinuum#ascent-conformal-report)

;;; Pack `(epoch12, cut-pos16, risk32)` into a single 60-bit unboxed Gambit fixnum:
;;;   bits `[48..59]` : 12-bit `lineage-epoch` (`0..4095`)
;;;   bits `[32..47]` : 16-bit `cut-pos` (`0..65535`)
;;;   bits `[0..31]`  : 32-bit `risk-milli` (`0..#xFFFFFFFF`)
(def (ascent-pack-provenance-60 (epoch : :fixnum)
                                (cut-pos : :fixnum)
                                (risk-milli : :integer)) => :integer
  (let ((ep12  (bitwise-and (max 0 epoch) #xFFF))
        (cut16 (bitwise-and (max 0 cut-pos) #xFFFF))
        (r32   (if (>= risk-milli +ascent-risk-top32+)
                 +ascent-risk-top32+
                 (bitwise-and (max 0 risk-milli) #xFFFFFFFF))))
    (bitwise-ior (arithmetic-shift ep12 48)
                 (arithmetic-shift cut16 32)
                 r32)))

(def (ascent-provenance-epoch (prov60 : :integer)) => :fixnum
  (bitwise-and (arithmetic-shift prov60 -48) #xFFF))

(def (ascent-provenance-cut-pos (prov60 : :integer)) => :fixnum
  (bitwise-and (arithmetic-shift prov60 -32) #xFFFF))

(def (ascent-provenance-risk-milli (prov60 : :integer)) => :integer
  (bitwise-and prov60 #xFFFFFFFF))

;;; Tropical Semiring Operations: `oplus = min`, `otimes = saturating 32-bit +`
;;; Strictly enforces non-negative bounded domain `[0, +ascent-risk-top32+]`.
(def (ascent-risk-oplus (r1 : :integer) (r2 : :integer)) => :integer
  (let ((a (min +ascent-risk-top32+ (max 0 r1)))
        (b (min +ascent-risk-top32+ (max 0 r2))))
    (if (<= a b) a b)))

(def (ascent-risk-otimes (r1 : :integer) (r2 : :integer)) => :integer
  (let ((a (max 0 r1))
        (b (max 0 r2)))
    (if (or (>= a +ascent-risk-top32+) (>= b +ascent-risk-top32+))
      +ascent-risk-top32+
      (let ((s (+ a b)))
        (if (>= s +ascent-risk-top32+) +ascent-risk-top32+ s)))))

;;; Axiom III+ Conformal Lower-Confidence-Bound (`LCB`) + Mahalanobis OOD Fail-Closed Risk:
;;;   Returns `+ascent-risk-top32+` whenever `p-hat`/`eps-ece` is non-finite (NaN/Inf),
;;;   `mahal-x100 < 0`, `mahal-x100 > mahal-ood-max-x100`, or `p-lcb <= 0.0`.
(def (ascent-conformal-lcb-risk-milli (p-hat : :real)
                                      (eps-ece : :real)
                                      (mahal-x100 : :fixnum)
                                      (mahal-ood-max-x100 : :fixnum := +ascent-mahal-ood-max-x100+))
  => :integer
  (let ((pf (exact->inexact p-hat))
        (ef (exact->inexact eps-ece)))
    (if (or (not (flfinite? pf))
            (not (flfinite? ef))
            (< mahal-x100 0)
            (> mahal-x100 mahal-ood-max-x100))
      +ascent-risk-top32+
      (let ((p-lcb (- pf (if (< ef 0.0) 0.0 ef))))
        (if (or (not (flfinite? p-lcb)) (<= p-lcb 0.0))
          +ascent-risk-top32+
          (if (>= p-lcb 1.0)
            0
            (let ((r (inexact->exact (ceiling (* -1000.0 (log p-lcb))))))
              (if (>= r +ascent-risk-top32+) +ascent-risk-top32+ (max 0 r)))))))))

;;; Axiom III+ Open-World Stratified Negation Polarity Law (`bts3b`):
;;;   Assigns `0` risk to `not(conflict)` / `!P(x)` IFF `frontier-closed? && !opaque-frame? && completeness-witness?`.
(def (ascent-open-world-negation-risk-milli (has-negated-guard? : :boolean)
                                            (frontier-closed? : :boolean)
                                            (opaque-frame? : :boolean)
                                            (completeness-witness? : :boolean)
                                            (calibrated-omit-risk-milli : :integer := 280))
  => :integer
  (cond
   ((not has-negated-guard?) 0)
   ((or (not frontier-closed?) opaque-frame?) +ascent-risk-top32+)
   (completeness-witness? 0)
   (else (max 1 calibrated-omit-risk-milli))))

(def (%fact-key s p o) (list s p o))

;; Each derived node tracks `(cons total-tree-risk (cons max-leaf-risk culprit-cut-pos))`
(def (%node-risk entry)     (car entry))
(def (%node-max-leaf entry) (cadr entry))
(def (%node-cut-pos entry)  (cddr entry))

;;; Exact Tropical Semiring Fixpoint & Maximal-Risk Culprit Finder over:
;;;   - `known-facts` / `clause-facts`: `(s p o)` (`Tier-0`, `r=0`) or `(s p o prov60)` (`Tier-1`)
;;;   - `implications`: `(p1 p2)`
;;;   - `contradictions`: `(p1 p2)`
;;;   - `goals`: `(s p o)`
(def (ascent-evaluate-conformal-semiring
       (known-facts : :list)
       (clause-facts : :list)
       (implications : :list)
       (contradictions : :list)
       (goals : :list)
       lineage-epoch:        (lineage-epoch : :fixnum := 1)
       tau-cert-milli:       (tau-cert-milli : :integer := +ascent-tau-cert-default-milli+)
       frontier-closed?:     (frontier-closed? : :boolean := #t)
       opaque-frame?:        (opaque-frame? : :boolean := #f)
       completeness-witness?: (completeness-witness? : :boolean := #t)
       omit-risk-milli:      (omit-risk-milli : :integer := 280))
  => ascent-conformal-report
  (let ((best-tbl (make-hash-table))
        (stale-dropped 0))
    ;; 1. Ingest epoch-fenced base facts (`Defect M6`: drop `ep != lineage-epoch`)
    (for-each
      (lambda (f)
        (when (and (pair? f) (pair? (cdr f)) (pair? (cddr f)))
          (let* ((s (car f)) (p (cadr f)) (o (caddr f))
                 (has-prov? (pair? (cdddr f)))
                 (prov (if has-prov?
                         (cadddr f)
                         (ascent-pack-provenance-60 lineage-epoch 0 0)))
                 (ep   (ascent-provenance-epoch prov))
                 (cut  (ascent-provenance-cut-pos prov))
                 (r    (ascent-provenance-risk-milli prov)))
            (if (not (= ep (bitwise-and (max 0 lineage-epoch) #xFFF)))
              (set! stale-dropped (+ stale-dropped 1))
              (let* ((k (%fact-key s p o))
                     (cur (hash-get best-tbl k))
                     (cand (cons r (cons r cut))))
                (when (or (not cur) (< r (%node-risk cur)))
                  (hash-put! best-tbl k cand)))))))
      (append known-facts clause-facts))

    ;; 2. Monotone Tropical Bellman-Ford Implication Closure (`p1 -> p2` adds 0 rule risk)
    (let loop ()
      (let ((changed? #f))
        (for-each
          (lambda (kv)
            (let* ((k (car kv))
                   (ent (cdr kv))
                   (s (car k)) (p1 (cadr k)) (o (caddr k)))
              (for-each
                (lambda (imp)
                  (when (and (pair? imp) (pair? (cdr imp)) (equal? p1 (car imp)))
                    (let* ((k2 (%fact-key s (cadr imp) o))
                           (cur2 (hash-get best-tbl k2)))
                      (when (or (not cur2) (< (%node-risk ent) (%node-risk cur2)))
                        (hash-put! best-tbl k2 ent)
                        (set! changed? #t)))))
                implications)))
          (hash->list best-tbl))
        (when changed? (loop))))

    ;; 3. Detect Contradictions (`conflict_fact`) & Select Maximal-Risk Culprit Hypothesis (`bt3c`)
    (let ((conflicts '())
          (culprit-r 0)
          (culprit-cut 0)
          (entries (hash->list best-tbl)))
      (for-each
        (lambda (cp)
          (when (and (pair? cp) (pair? (cdr cp)))
            (let ((cp1 (car cp)) (cp2 (cadr cp)))
              (for-each
                (lambda (e1)
                  (let* ((k1 (car e1)) (ent1 (cdr e1))
                         (s1 (car k1)) (p1 (cadr k1)))
                    (when (equal? p1 cp1)
                      (for-each
                        (lambda (e2)
                          (let* ((k2 (car e2)) (ent2 (cdr e2))
                                 (s2 (car k2)) (p2 (cadr k2)))
                            (when (and (equal? s1 s2) (equal? p2 cp2))
                              (let ((c-tup (list s1 cp1 cp2)))
                                (unless (member c-tup conflicts)
                                  (set! conflicts (cons c-tup conflicts))))
                              (when (> (%node-max-leaf ent1) culprit-r)
                                (set! culprit-r (%node-max-leaf ent1))
                                (set! culprit-cut (%node-cut-pos ent1)))
                              (when (> (%node-max-leaf ent2) culprit-r)
                                (set! culprit-r (%node-max-leaf ent2))
                                (set! culprit-cut (%node-cut-pos ent2))))))
                        entries))))
                entries))))
        contradictions)

      ;; 4. Accumulate Union Proof Risk Across All Target Subgoals + Open-World Negation Risk
      (let* ((solved '())
             (goal-risk
               (let lp ((gs goals) (acc 0))
                 (if (null? gs)
                   acc
                   (let* ((g (car gs))
                          (ent (and (pair? g) (pair? (cdr g)) (pair? (cddr g))
                                    (hash-get best-tbl (%fact-key (car g) (cadr g) (caddr g))))))
                     (if ent
                       (begin
                         (set! solved (cons (list (car g) (cadr g) (caddr g)) solved))
                         (lp (cdr gs) (ascent-risk-otimes acc (%node-risk ent))))
                       (lp (cdr gs) +ascent-risk-top32+))))))
             (neg-risk (ascent-open-world-negation-risk-milli
                         (pair? contradictions) frontier-closed? opaque-frame?
                         completeness-witness? omit-risk-milli))
             (tot-risk (ascent-risk-otimes goal-risk neg-risk))
             (all-solved? (and (pair? goals) (= (length solved) (length goals))))
             (unsat? (pair? conflicts))
             (admit? (and all-solved? (not unsat?) (<= tot-risk tau-cert-milli))))
        (make-ascent-conformal-report
          admit? unsat? tot-risk culprit-cut culprit-r stale-dropped
          (reverse solved) (reverse conflicts))))))
