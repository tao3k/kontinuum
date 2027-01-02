;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-projection
;;;
;;; Constitutional Law 9 (`Theorem LM-4`) — Unification Bridge connecting
;;; `epistemic-mvcc-sexpr-interlock` directly into `reasoning/temporal-causality`:
;;;   - Projects MVCC-visible surgical lateral-bridge facts into `causal-world`
;;;     (`causal-ir-kernel.ss`) strictly obeying Authority Dominance (`0..3`),
;;;   - Materializes `EPHEMERAL_WHATIF` branch deltas as zero-interference
;;;     `belief-branch` objects for `causal-solve-belief-worlds` (`causal-abduction-loop.ss`),
;;;   - Feeds `causal-extract-minimal-unsat-core` / `open-assumptions` / contradictions /
;;;     high-surprisal holes straight into monotone `sexpr-adapt-from-feedback`.
;;;
;;; Pure domain module inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports!).

(import (only-in :std/list/list find)
        "causal-ir-kernel.ss"
        "causal-dag-planner.ss"
        "causal-abduction-loop.ss"
        "epistemic-mvcc-sexpr-interlock.ss")

(export
  (struct-out epistemic-causal-projection-receipt)
  epistemic-authority-rank->symbol
  epistemic-project-bridge-into-causal-world!
  epistemic-bridge->belief-branch
  epistemic-adapt-sexpr-from-causal-feedback)

(defstruct epistemic-causal-projection-receipt
  ((facts-admitted           : :fixnum)
   (facts-rejected-authority : :fixnum)
   (retracted-excised        : :fixnum)
   (contradiction-pairs      : :list)
   (supersession-pairs       : :list)
   (open-assumptions         : :list)
   (next-refined-sexpr       : :t))
  transparent: #t
  final: #t)

(def (epistemic-authority-rank->symbol (rank : :fixnum)) => :symbol
  (cond
    ((fx>= rank +AUTHORITY-SYSTEM-TELEMETRY+) 'system-telemetry)
    ((fx= rank +AUTHORITY-SIGNED-POLICY+)     'signed-policy)
    ((fx= rank +AUTHORITY-DISTILLED-RULE+)    'distilled-rule)
    (else                                     'nl-lifter-hypothesis)))

(def (%dedup-strs (xs : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (s)
        (when (and (string? s) (fx> (string-length s) 0) (not (hash-key? seen s)))
          (hash-put! seen s #t)
          (set! acc (cons s acc))))
      xs)
    (reverse acc)))

(def (%str-ci-contains? (hay : :string) (needle : :string)) => :boolean
  (if (not (and (string? hay) (string? needle)))
    #f
    (let* ((h (string-downcase hay)) (n (string-downcase needle))
           (hl (string-length h)) (nl (string-length n)))
      (cond
        ((fx= nl 0) #t)
        ((fx> nl hl) #f)
        (else
         (let lp ((i 0))
           (cond
             ((fx> (fx+ i nl) hl) #f)
             ((let eq? ((j 0))
                (cond ((fx>= j nl) #t)
                      ((char=? (string-ref h (fx+ i j)) (string-ref n j)) (eq? (fx+ j 1)))
                      (else #f)))
              #t)
             (else (lp (fx+ i 1))))))))))

;; Project ALL MVCC-visible surgical bridge facts into Kontinuum's real `causal-world`,
;; strictly enforcing Authority Dominance (`Theorem LM-4`: rank-0 NL/what-if hypotheses
;; NEVER override rank-2/3 committed policy/telemetry facts!).
(def (epistemic-project-bridge-into-causal-world!
       (world : causal-world)
       (graph : epistemic-org-graph)
       (plan : epistemic-surgical-bridge-plan)
       (ctx : epistemic-mvcc-query-ctx)
       prev-sexpr: (prev-sexpr '(any))
       retract-excised?: (retract-excised? #f)
       searcher: (searcher OrgElementsSexprSearcher.)) => epistemic-causal-projection-receipt
  (let* ((nht        (epistemic-org-graph-nodes-by-id graph))
         (active-ids (epistemic-surgical-bridge-plan-super32-anchor-ids plan))
         (active-ht  (let ((ht (make-hash-table)))
                       (for-each (lambda (id) (hash-put! ht id #t)) active-ids) ht))
         (qvt        (epistemic-mvcc-query-ctx-query-vt ctx))
         (admitted   0)
         (rej-auth   0)
         (retracted  0)
         (contras    '())
         (supers     '())
         (c-seeds    '()))
    ;; 1. Retract ONLY `retracted-superseded` excised nodes FIRST (never retract hidden
    ;;    `ephemeral-whatif` or foreign-tenant nodes from committed `causal-world`!),
    ;;    so active superseding `L2`/`L3` facts asserted next cleanly supersede them!
    (when retract-excised?
      (for-each
        (lambda (eid)
          (let ((nd (hash-ref nht eid #f)))
            (when (and nd (eq? (epistemic-org-node-epistemic-mode nd)
                               +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+))
              (using (n nd :- epistemic-org-node)
                (let ((ret-auth (epistemic-authority-rank->symbol n.authority)))
                  (for-each
                    (lambda (fb)
                      (when (and (list? fb) (fx>= (length fb) 2))
                        (causal-world-retract-interval!
                          world (car fb) (cadr fb) n.valid-start n.valid-end
                          ret-auth n.id)
                        (set! retracted (fx+ retracted 1))))
                    n.fact-bindings))))))
        (epistemic-surgical-bridge-plan-excised-mvcc-ids plan)))
    ;; 2. Assert ALL currently visible `L2`/`L3` facts obeying Authority Dominance (`Theorem LM-4`)!
    (for-each
      (lambda (nid)
        (let ((nd (hash-ref nht nid #f)))
          (when (and nd (epistemic-mvcc-node-visible? nd ctx))
            (using (n nd :- epistemic-org-node)
              (let ((auth-sym (epistemic-authority-rank->symbol n.authority)))
                (for-each
                  (lambda (fb)
                    (when (and (list? fb) (fx>= (length fb) 3))
                      (let ((subj (car fb)) (pred (cadr fb)) (val (caddr fb)))
                        (let-values (((cur-val cur-auth)
                                      (causal-world-query-fact-with-authority world subj pred qvt)))
                          (if (and (fx>= cur-auth 0)
                                   (not (eq? cur-val 'false))
                                   (not (epistemic-mvcc-authority-admits-override? cur-auth n.authority)))
                            (set! rej-auth (fx+ rej-auth 1))
                            (begin
                              (causal-world-assert-fact!
                                world subj pred val n.valid-start n.valid-end auth-sym n.id)
                              (set! admitted (fx+ admitted 1))))))))
                  n.fact-bindings))))))
      active-ids)
    (for-each
      (lambda (e)
        (using (ed e :- epistemic-lateral-edge)
          (when (and (epistemic-mvcc-edge-visible? ed ctx)
                     (or (hash-key? active-ht ed.src-id) (hash-key? active-ht ed.dst-id)))
            (cond
              ((eq? ed.rel 'contradicts)
               (set! contras (cons (cons ed.src-id ed.dst-id) contras))
               (set! c-seeds (cons ed.src-id (cons ed.dst-id c-seeds))))
              ((eq? ed.rel 'supersedes)
               (set! supers (cons (cons ed.src-id ed.dst-id) supers))
               (set! c-seeds (cons ed.src-id (cons ed.dst-id c-seeds))))))))
      (epistemic-org-graph-edges graph))
    (let* ((open-as (causal-world-open-assumptions-list world))
           (refined (if (or (pair? c-seeds) (pair? open-as))
                      (sexpr-adapt-from-feedback
                        searcher prev-sexpr
                        (list (cons 'contradiction-seed-ids (%dedup-strs c-seeds)))
                        graph ctx)
                      #f)))
      (make-epistemic-causal-projection-receipt
        admitted rej-auth retracted
        (reverse contras) (reverse supers) open-as refined))))

;; Convert an `EPHEMERAL_WHATIF` branch's surgical bridge deltas into a real
;; `belief-branch` for `causal-solve-belief-worlds` (`causal-abduction-loop.ss`).
(def (epistemic-bridge->belief-branch
       (branch-sym : :symbol)
       (prob : :real)
       (graph : epistemic-org-graph)
       (plan : epistemic-surgical-bridge-plan)
       (ctx : epistemic-mvcc-query-ctx)
       resources: (resources : :list := '())) => belief-branch
  (let ((nht (epistemic-org-graph-nodes-by-id graph))
        (facts '()))
    (for-each
      (lambda (nid)
        (let ((nd (hash-ref nht nid #f)))
          (when (and nd (epistemic-mvcc-node-visible? nd ctx))
            (using (n nd :- epistemic-org-node)
              (when (eq? n.epistemic-mode +EPISTEMIC-MODE-EPHEMERAL-WHATIF+)
                (for-each
                  (lambda (fb)
                    (when (and (list? fb) (fx>= (length fb) 3))
                      (set! facts
                        (cons (list (car fb) (cadr fb) (caddr fb) n.valid-start n.valid-end)
                              facts))))
                  n.fact-bindings))))))
      (epistemic-surgical-bridge-plan-super32-anchor-ids plan))
    (make-belief-branch branch-sym prob (reverse facts) resources)))

;; Feed `causal-dag-plan` UNSAT core + contradiction/high-surprisal feedback into
;; monotone `sexpr-adapt-from-feedback`.
(def (epistemic-adapt-sexpr-from-causal-feedback
       (prev-expr : :t)
       (graph : epistemic-org-graph)
       (ctx : epistemic-mvcc-query-ctx)
       dag-plan-opt: (dag-plan-opt #f)
       high-surprisal-ids: (high-surprisal-ids : :list := '())
       contradiction-ids: (contradiction-ids : :list := '())
       extra-hops: (extra-hops : :fixnum := 2)
       searcher: (searcher OrgElementsSexprSearcher.))
  (let* ((unsat-reasons (if (causal-dag-plan? dag-plan-opt)
                          (causal-extract-minimal-unsat-core dag-plan-opt)
                          '()))
         (unsat-matched
          (if (null? unsat-reasons)
            '()
            (let ((hits '()))
              (for-each
                (lambda (n)
                  (let ((nid (epistemic-org-node-id n)))
                    (when (and (epistemic-mvcc-node-visible? n ctx)
                               (find (lambda (r) (%str-ci-contains? r nid)) unsat-reasons))
                      (set! hits (cons nid hits)))))
                (epistemic-org-graph-nodes graph))
              (reverse hits)))))
    (sexpr-adapt-from-feedback
      searcher prev-expr
      (list (cons 'contradiction-seed-ids contradiction-ids)
            (cons 'missing-premise-ids unsat-matched)
            (cons 'high-surprisal-ids high-surprisal-ids)
            (cons 'extra-hops extra-hops))
      graph ctx)))
