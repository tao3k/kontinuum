;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
;;;
;;; Constitutional Law 11 — Pure Mathematical Temporal-Causal Belief Revision &
;;; Well-Founded `DRed` Self-Healing Kernel (`epistemic-memory-belief-revision.ss`).
;;;
;;; Clean Responsibility Boundary (Rule 7 & Rule 8):
;;;   - Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;     ZERO `reasoning/evolution/*` imports, `GLOBAL_SCC = 0`, ZERO Org syntax parsing
;;;     or formatting — Org Agenda / Workflow DSL lives exclusively in
;;;     `Runtime.InferenceContext` `org-temporal-memory-dsl.ss` and dispatches down here
;;;     via thin pure interfaces!).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Lean 4: `TemporalEntropyMemorySelfEvolutionSafety.lean`
;;;     (Theorems `ME-1a..1c`, `ME-2a..2c`, `ME-3a..3b`, `[RED-NEG-MEM-1..6]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsTemporalEntropyMemoryEvolutionSpec.lean` (8/8 PASS).

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/string/misc string-trim)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss")

(export
  +MEMORY-DEFEAT-RELS+
  +MEMORY-SUPPORT-RELS+
  +MEMORY-ALL-LATERAL-RELS+
  (struct-out memory-revision-receipt)
  EpistemicMemoryBeliefReviser.
  memory-admits-direct-defeat?  memory-admits-direct-defeat?$clos-generic
  memory-compute-dred-revision  memory-compute-dred-revision$clos-generic
  memory-compute-dred-revision-with-external
  memory-compute-dred-revision-with-external$clos-generic
  epistemic-memory-node-has-witness?
  epistemic-memory-admits-direct-defeat?
  epistemic-memory-compute-dred-revision
  epistemic-memory-compute-local-dred-revision)

;; ============================================================================
;; 1. Pure Causal Relation Constants & Revision Receipt
;; ============================================================================

(def +MEMORY-DEFEAT-RELS+
  '(resolves rectifies invalidates supersedes contradicts))

(def +MEMORY-SUPPORT-RELS+
  '(mitigates depends-on after causes supports babel-var babel-noweb babel-call))

(def +MEMORY-ALL-LATERAL-RELS+
  '(resolves rectifies invalidates supersedes contradicts
    mitigates depends-on after causes supports
    babel-var babel-noweb babel-call))

;; Machine-certified Well-Founded `DRed` Belief-Revision Receipt.
(defstruct memory-revision-receipt
  ((query-vt                     : :fixnum)
   (query-kt                     : :fixnum)
   (visible-node-count           : :fixnum)
   (direct-defeated-ids          : :list)
   (transitive-stale-ids         : :list)
   (rederived-preserved-ids      : :list)
   (all-retired-ids              : :list)   ;; `direct-defeated ∪ transitive-stale` -> `0` GPU `EMUU-KV`!
   (grounded-visible-ids         : :list)   ;; exact surviving grounded frontier
   (active-challenger-ids        : :list)   ;; active rectifications/fixes that fired
   (rejected-defeats             : :list)   ;; list of `(challenger-id target-id rel reason)`
   (rejected-low-auth-count      : :fixnum)
   (rejected-unwitnessed-fix-cnt : :fixnum)
   (dred-iterations              : :fixnum)
   (defeat-reasons-ht            : :t))     ;; hash-table `id -> (reason . challenger-id)`
  transparent: #t
  final: #t)

(.def EpistemicMemoryBeliefReviser.
  feature-name:              'law11-temporal-entropy-memory-dred-belief-reviser
  implementation-name:       'poo-mop-well-founded-dred-authority-witness-reviser
  enforces-authority-dom?:   #t
  enforces-fix-witness?:     #t
  preserves-alt-support?:    #t
  eliminates-cyclic-zombie?: #t
  non-destructive-ssot?:     #t)

(.defgeneric memory-admits-direct-defeat? (reviser challenger target rel))
(.defgeneric memory-compute-dred-revision (reviser idx ctx))
(.defgeneric memory-compute-dred-revision-with-external (reviser idx ctx external-defeats))

;; ============================================================================
;; 2. Pure Witness & Direct-Defeat Authority Dominance (`Theorems ME-1a..1c`)
;; ============================================================================

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key))
       (cdar xs))
      (else (lp (cdr xs))))))

(def (%non-empty-str? v) => :boolean
  (and (string? v) (fx> (string-length (string-trim v)) 0)))

(def (%dedup-keep-first (xs : :list)) => :list
  (let ((seen (make-hash-table)) (out '()))
    (for-each
      (lambda (x)
        (unless (hash-key? seen x)
          (hash-put! seen x #t)
          (set! out (cons x out))))
      xs)
    (reverse out)))

(def (epistemic-memory-node-has-witness? (node : epistemic-org-node)) => :boolean
  (let ((props (epistemic-org-node-props-alist node)))
    (or (%non-empty-str? (%prop-ci props "WITNESS_DIGEST"))
        (%non-empty-str? (%prop-ci props "EVIDENCE_ID")))))

;; Exact direct-defeat admission predicate matching Lean 4 `admitsDirectDefeat`
;; (`Theorems ME-1a, ME-1b, ME-1c`, `[RED-NEG-MEM-1..2]`).
(def (%eval-direct-defeat
       (challenger : epistemic-org-node)
       (target : epistemic-org-node)
       (rel : :symbol))
  (let ((c-auth (epistemic-org-node-authority challenger))
        (t-auth (epistemic-org-node-authority target))
        (has-w? (epistemic-memory-node-has-witness? challenger)))
    (case rel
      ((resolves)
       (cond
         ((fx< c-auth t-auth)
          (values #f 'low-authority-defeat-blocked))
         ((not (or has-w? (fx>= c-auth 2)))
          (values #f 'unwitnessed-upstream-fix-blocked))
         (else
          (values #t 'upstream-fix-resolved))))
      ((rectifies)
       (if (fx< c-auth t-auth)
         (values #f 'low-authority-defeat-blocked)
         (values #t 'rectified-by-evidence-or-user)))
      ((invalidates)
       (if (fx< c-auth t-auth)
         (values #f 'low-authority-defeat-blocked)
         (values #t 'invalidated-by-counter-evidence)))
      ((supersedes)
       (if (fx< c-auth t-auth)
         (values #f 'low-authority-defeat-blocked)
         (values #t 'superseded-by-newer-memory)))
      ((contradicts)
       (if (fx> c-auth t-auth)
         (values #t 'overridden-by-higher-authority-contradiction)
         (values #f 'equal-or-lower-authority-contradiction-kept-for-tension)))
      (else
       (values #f 'non-defeat-relation)))))

;; ============================================================================
;; 3. Well-Founded Bottom-Up `DRed` Least Fixed Point (`Theorems ME-2a..3b`)
;; ============================================================================

(def (%build-visible-support-tables
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       vis-ht)
  (using (ix idx :- epistemic-org-graph-index)
    (let ((mitigates-ht   (make-hash-table))
          (depends-ht     (make-hash-table))
          (fwd-support-ht (make-hash-table)))
      (def (push-ht! ht k v)
        (let ((prev (hash-ref ht k '())))
          (unless (member v prev)
            (hash-put! ht k (cons v prev)))))
      (for-each
        (lambda (uid)
          (for-each
            (lambda (ed)
              (when (epistemic-mvcc-edge-visible? ed ctx)
                (let ((rel (epistemic-lateral-edge-rel ed))
                      (src (epistemic-lateral-edge-src-id ed)))
                  ;; Include EVERY referenced graph node `src` (even if `src` expired or
                  ;; closed and left `vis-ht`) so `DRed` LFP detects collapsed support!
                  (when (and (not (string=? src uid)) (hash-key? ix.id->rank src))
                    (cond
                      ((eq? rel 'mitigates)
                       (push-ht! mitigates-ht uid src)
                       (push-ht! fwd-support-ht src uid))
                      ((or (eq? rel 'depends-on) (eq? rel 'after))
                       (push-ht! depends-ht uid src)
                       (push-ht! fwd-support-ht src uid)))))))
            (hash-ref ix.in-adj uid '())))
        (hash-keys vis-ht))
      (values mitigates-ht depends-ht fwd-support-ht))))

(def (%compute-overdelete-cone (seeds : :list) fwd-support-ht)
  (let ((over-ht (make-hash-table))
        (q       '()))
    (for-each
      (lambda (s)
        (for-each
          (lambda (dep)
            (unless (hash-key? over-ht dep)
              (hash-put! over-ht dep #t)
              (set! q (cons dep q))))
          (hash-ref fwd-support-ht s '())))
      seeds)
    (let lp ((queue (reverse q)))
      (when (pair? queue)
        (let ((u (car queue)) (rest (cdr queue)) (next '()))
          (for-each
            (lambda (dep)
              (unless (hash-key? over-ht dep)
                (hash-put! over-ht dep #t)
                (set! next (cons dep next))))
            (hash-ref fwd-support-ht u '()))
          (lp (append rest (reverse next))))))
    over-ht))

(def (%all-in-ht? (xs : :list) ht) => :boolean
  (let lp ((r xs))
    (or (null? r)
        (and (hash-key? ht (car r))
             (lp (cdr r))))))

(def (%any-in-ht? (xs : :list) ht) => :boolean
  (let lp ((r xs))
    (and (pair? r)
         (or (hash-key? ht (car r))
             (lp (cdr r))))))

;; Exact well-founded bottom-up Least Fixed Point matching Lean 4 `dredGrounded`:
;;   Grounded_0 = ∅
;;   Grounded_{k+1} = { u ∈ Vis \ DirectDefeated |
;;                      (∀ p ∈ dependsOn(u), p ∈ Grounded_k) ∧
;;                      (mitigates(u) = ∅ ∨ ∃ b ∈ mitigates(u), b ∈ Grounded_k) }
(def (%well-founded-dred-lfp
       (vis-ids : :list)
       direct-def-ht
       mitigates-ht
       depends-ht)
  (let ((grounded (make-hash-table))
        (iters    0))
    (let lp ()
      (let ((added '()))
        (for-each
          (lambda (uid)
            (when (and (not (hash-key? grounded uid))
                       (not (hash-key? direct-def-ht uid)))
              (let ((deps (hash-ref depends-ht uid '()))
                    (mits (hash-ref mitigates-ht uid '())))
                (when (and (%all-in-ht? deps grounded)
                           (or (null? mits) (%any-in-ht? mits grounded)))
                  (set! added (cons uid added))))))
          vis-ids)
        (set! iters (fx+ iters 1))
        (when (pair? added)
          (for-each (lambda (id) (hash-put! grounded id #t)) added)
          (lp))))
    (values grounded iters)))

;; ============================================================================
;; 4. CLOS-MOP Protocol Methods & Thin Public Interface
;; ============================================================================

;; Shared Kleene LFP core over ANY visible node table `(vis-ht, vis-ids)`.
;; Used identically by both full-graph `DRed` and `O(|Closure^-(F)|)` local-cone `DRed`
;; (`EmmuKv1000mFollowUpAndCausalCutSafety.lean` Theorem `EF-4a`).
(def (%compute-dred-over-vis-set
       (ix : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       vis-ht
       (vis-ids : :list)
       external-defeats) => memory-revision-receipt
  (using (c ctx :- epistemic-mvcc-query-ctx)
    (let ((def-ht     (make-hash-table))
          (reason-ht  (make-hash-table))
          (def-ids-r  '())
          (chal-ids-r '())
          (rej-r      '())
          (rej-low    0)
          (rej-unwit  0))
      (for-each
        (lambda (cid)
          (let ((cnd (hash-ref vis-ht cid)))
            (for-each
              (lambda (ed)
                (let ((rel (epistemic-lateral-edge-rel ed))
                      (tid (epistemic-lateral-edge-dst-id ed)))
                  (when (and (memq rel +MEMORY-DEFEAT-RELS+)
                             (not (string=? cid tid))
                             (epistemic-mvcc-edge-visible? ed ctx)
                             (hash-key? vis-ht tid))
                    (let ((tnd (hash-ref vis-ht tid)))
                      (let-values (((ok? reason) (%eval-direct-defeat cnd tnd rel)))
                        (if ok?
                          (begin
                            (unless (hash-key? def-ht tid)
                              (hash-put! def-ht tid #t)
                              (hash-put! reason-ht tid (cons reason cid))
                              (set! def-ids-r (cons tid def-ids-r)))
                            (set! chal-ids-r (cons cid chal-ids-r)))
                          (when (or (eq? reason 'low-authority-defeat-blocked)
                                    (eq? reason 'unwitnessed-upstream-fix-blocked))
                            (set! rej-r (cons (list cid tid rel reason) rej-r))
                            (if (eq? reason 'low-authority-defeat-blocked)
                              (set! rej-low (fx+ rej-low 1))
                              (set! rej-unwit (fx+ rej-unwit 1))))))))))
              (hash-ref (epistemic-org-graph-index-out-adj ix) cid '()))))
        vis-ids)
      (for-each
        (lambda (edef)
          (when (and (list? edef) (fx>= (length edef) 4))
            (let ((tid   (car edef))
                  (rauth (cadr edef))
                  (rsn   (caddr edef))
                  (rid   (cadddr edef)))
              (when (and (string? tid) (fixnum? rauth) (hash-key? vis-ht tid))
                (let* ((tnd   (hash-ref vis-ht tid))
                       (tauth (epistemic-org-node-authority tnd)))
                  (if (fx>= rauth tauth)
                    (begin
                      (unless (hash-key? def-ht tid)
                        (hash-put! def-ht tid #t)
                        (hash-put! reason-ht tid
                                   (cons (if (symbol? rsn) rsn 'proto-ascent-derived-defeat)
                                         (if (string? rid) rid "proto-ascent-rule")))
                        (set! def-ids-r (cons tid def-ids-r)))
                      (when (string? rid)
                        (set! chal-ids-r (cons rid chal-ids-r))))
                    (begin
                      (set! rej-r (cons (list (if (string? rid) rid "proto-ascent-rule")
                                              tid 'derived-open-defeater
                                              'low-authority-rule-defeat-blocked)
                                        rej-r))
                      (set! rej-low (fx+ rej-low 1)))))))))
        (if (list? external-defeats) external-defeats '()))
      (let ((direct-def-ids (reverse def-ids-r)))
        (let-values (((mitigates-ht depends-ht fwd-support-ht)
                      (%build-visible-support-tables ix ctx vis-ht)))
          (let ((over-ht (%compute-overdelete-cone direct-def-ids fwd-support-ht)))
            (let-values (((grounded-ht iters)
                          (%well-founded-dred-lfp vis-ids def-ht mitigates-ht depends-ht)))
              (let ((stale-r     '())
                    (rederived-r '())
                    (grounded-r  '()))
                (for-each
                  (lambda (uid)
                    (cond
                      ((hash-key? grounded-ht uid)
                       (set! grounded-r (cons uid grounded-r))
                       (when (and (hash-key? over-ht uid)
                                  (not (hash-key? def-ht uid)))
                         (set! rederived-r (cons uid rederived-r))))
                      ((not (hash-key? def-ht uid))
                       (set! stale-r (cons uid stale-r))
                       (hash-put! reason-ht uid (cons 'dred-support-collapsed "dred-lfp")))))
                  vis-ids)
                (let* ((stale-ids     (reverse stale-r))
                       (rederived-ids (reverse rederived-r))
                       (grounded-ids  (reverse grounded-r))
                       (all-retired   (%dedup-keep-first (append direct-def-ids stale-ids))))
                  (make-memory-revision-receipt
                    c.query-vt c.query-kt (length vis-ids)
                    direct-def-ids stale-ids rederived-ids all-retired grounded-ids
                    (%dedup-keep-first (reverse chal-ids-r)) (reverse rej-r)
                    rej-low rej-unwit iters reason-ht))))))))))

;; Scale-free `O(|Closure^-(seeds)|)` Local Backward-Cone `DRed` (`Theorem EF-4a`).
;; Builds the exact backward-closed local cone over incoming support, incoming defeat
;; challengers, and Org hierarchy parents so 1000M-scale unrelated nodes are NEVER touched!
(def (epistemic-memory-compute-local-dred-revision
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (seed-ids : :list)
       external-defeats: (external-defeats : :list := '())) => memory-revision-receipt
  (using (ix idx :- epistemic-org-graph-index)
    (let ((vis-ht    (make-hash-table))
          (vis-ids-r '())
          (queue     '()))
      (def (enqueue! uid)
        (when (and (string? uid) (not (hash-key? vis-ht uid)))
          (let ((rk (hash-ref ix.id->rank uid #f)))
            (when rk
              (let ((nd (vector-ref ix.nodes-vec rk)))
                (when (epistemic-mvcc-node-visible? nd ctx)
                  (hash-put! vis-ht uid nd)
                  (set! vis-ids-r (cons uid vis-ids-r))
                  (set! queue (cons uid queue))))))))
      (for-each enqueue! seed-ids)
      (let lp ()
        (when (pair? queue)
          (let* ((u  (car queue))
                 (nd (:- (hash-ref vis-ht u) epistemic-org-node)))
            (set! queue (cdr queue))
            ;; Pull Org parent + ALL visible incoming support & defeat challengers (`EF-4a`)
            (when (string? (epistemic-org-node-parent-id nd))
              (enqueue! (epistemic-org-node-parent-id nd)))
            (for-each
              (lambda (ed)
                (when (epistemic-mvcc-edge-visible? ed ctx)
                  (let ((rel (epistemic-lateral-edge-rel ed))
                        (src (epistemic-lateral-edge-src-id ed)))
                    (when (or (memq rel +MEMORY-DEFEAT-RELS+)
                              (memq rel +MEMORY-SUPPORT-RELS+))
                      (enqueue! src)))))
              (hash-ref ix.in-adj u '()))
            (lp))))
      (%compute-dred-over-vis-set ix ctx vis-ht (reverse vis-ids-r) external-defeats))))

(without-observation
  (lambda ()
    (.defmethod (memory-admits-direct-defeat?
                  (reviser (prototype EpistemicMemoryBeliefReviser.))
                  challenger target rel)
      (let-values (((ok? _reason) (%eval-direct-defeat challenger target rel)))
        ok?))

    (.defmethod (memory-compute-dred-revision
                  (reviser (prototype EpistemicMemoryBeliefReviser.))
                  idx ctx)
      (memory-compute-dred-revision-with-external reviser idx ctx '()))

    (.defmethod (memory-compute-dred-revision-with-external
                  (reviser (prototype EpistemicMemoryBeliefReviser.))
                  idx ctx external-defeats)
      (using (ix idx :- epistemic-org-graph-index)
        (let ((nvec      ix.nodes-vec)
              (n         ix.node-count)
              (vis-ht    (make-hash-table))
              (vis-ids-r '()))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (let ((nd (vector-ref nvec i)))
              (when (epistemic-mvcc-node-visible? nd ctx)
                (let ((uid (epistemic-org-node-id nd)))
                  (hash-put! vis-ht uid nd)
                  (set! vis-ids-r (cons uid vis-ids-r))))))
          (%compute-dred-over-vis-set ix ctx vis-ht (reverse vis-ids-r) external-defeats))))))

(def (epistemic-memory-admits-direct-defeat?
       (challenger : epistemic-org-node)
       (target : epistemic-org-node)
       (rel : :symbol)
       reviser: (reviser EpistemicMemoryBeliefReviser.)) => :boolean
  (memory-admits-direct-defeat? reviser challenger target rel))

(def (epistemic-memory-compute-dred-revision
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       external-defeats: (external-defeats : :list := '())
       reviser: (reviser EpistemicMemoryBeliefReviser.)) => memory-revision-receipt
  (if (null? external-defeats)
    (memory-compute-dred-revision reviser idx ctx)
    (memory-compute-dred-revision-with-external reviser idx ctx external-defeats)))
