;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
;;;
;;; Constitutional Law 10 — Epistemic Causal-Cut Resolver (`epistemic-causal-cut.ss`).
;;;
;;; Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;; ZERO `:gerbil/runtime/c3` low-level bypasses, `GLOBAL_SCC = 0`, ZERO `eval`,
;;; ZERO hardcoded domain rules).
;;;
;;; Built directly on `:clan/poo/object` (`.o`, `.mix`, `=> (lambda (sup) ...)`)
;;; so precedence linearization, overriding/shadowing, and on-demand slot
;;; materialization come automatically from the object system:
;;;   1. Arbitrary causal Org/GQL DAGs linearize with `Nodup` diamond reconvergence (`LC-1a`),
;;;   2. Reversing the precedence list yields exact premise-before-dependent mount order (`LC-1b`),
;;;   3. `:SUPERSEDES:` / higher-precedence overrides shadow obsolete drafts at `0` GPU
;;;      `EMUU-KV` tokens while keeping them 100% verbatim in `.org` SSOT (`LC-1c`),
;;;   4. Node materialization slots evaluate strictly on demand (`O(|CausalCut|)` GPU KV
;;;      bound, `0` lossy summary, `Theorems LC-2a..2c`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `EpistemicCausalCutAdmissionSafety.lean`
;;;     (Theorems `LC-1a..1c`, `LC-2a..2c`, `[RED-NEG-LC-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsEpistemicCausalCutAdmissionSpec.lean` (7/7 PASS).

(import (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/list/list filter)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss"
        "epistemic-graph-query-engine.ss"
        "epistemic-gql-org-translator.ss"
        "epistemic-gql-org-symbiotic.ss"
        "epistemic-memory-belief-revision.ss"
        "epistemic-micro-graphar.ss"
        "epistemic-worklist-dred.ss")

(export
  (struct-out epistemic-causal-cut-plan)
  CausalCutRoot.
  EpistemicCausalCutResolver.
  resolve-epistemic-causal-cut  resolve-epistemic-causal-cut$clos-generic
  epistemic-resolve-causal-cut
  epistemic-demand-causal-node-slab!
  epistemic-verify-causal-mount-order)

;; Root prototype for causal DAG precedence & shadowing (`Theorem LC-1`).
(.def CausalCutRoot.
  node-id:        "__causal-cut-root__"
  causal-lineage: '()
  shadowed-ids:   '()
  active-facts:   '())

(defstruct epistemic-causal-cut-plan
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (calibration-receipt     : :t)       ;; `symbiotic-query-calibration-receipt`
   (focal-ids               : :list)
   (precedence-list         : :list)    ;; Most-specific -> root (`Nodup`)
   (shadowed-ids            : :list)    ;; Obsolete `:SUPERSEDES:`-dominated IDs (`0` GPU KV!)
   (mount-order-ids         : :list)    ;; `reverse(precedence-list) \ shadowed` (premise -> dependent!)
   (causal-edges-in-cut     : :list)    ;; list of `(premise-id . dependent-id)` verified in mount order
   (logical-total-nodes     : :fixnum)
   (logical-total-bytes     : :fixnum)
   (logical-est-tokens      : :fixnum)
   (active-cut-nodes        : :fixnum)
   (active-cut-bytes        : :fixnum)
   (active-cut-est-tokens   : :fixnum)
   (skipped-logical-pct     : :flonum)
   (summary-loss-tokens     : :fixnum)  ;; ALWAYS `0` (100% verbatim uncompressed cut!)
   (query-proto             : :t)       ;; live prototype (`(.@ query-proto causal-lineage)`)
   (proto-by-id             : :t))      ;; hash-table `section-id -> node prototype`
  transparent: #t
  final: #t)

(.def EpistemicCausalCutResolver.
  feature-name:          'law10-epistemic-causal-cut-resolver
  implementation-name:   'uncompressed-causal-precedence-cut-resolver
  zero-lossy-summary?:   #t
  on-demand-kv-mount?:   #t)

(.defgeneric resolve-epistemic-causal-cut
  (resolver idx ctx raw-query max-hops lateral-rels materialize-fn))

(def (%dedup-keep-first (xs : :list)) => :list
  (let ((seen (make-hash-table))
        (out  '()))
    (for-each
      (lambda (x)
        (unless (hash-key? seen x)
          (hash-put! seen x #t)
          (set! out (cons x out))))
      xs)
    (reverse out)))

(def (%est-tokens-from-bytes (b : :fixnum)) => :fixnum
  (if (fx<= b 0) 0 (fxmax 1 (fxquotient (fx+ b 3) 4))))

(def (%collect-visible-stratum0-anchors
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)) => :list
  (using (ix idx :- epistemic-org-graph-index)
    (let ((ranks (hash-ref ix.by-stratum 0 '()))
          (out   '()))
      (for-each
        (lambda (rk)
          (let ((nd (vector-ref ix.nodes-vec rk)))
            (when (epistemic-mvcc-node-visible? nd ctx)
              (set! out (cons (epistemic-org-node-id nd) out)))))
        ranks)
      (reverse out))))

;; Discover the exact backward causal parents & lateral witnesses for `uid` using
;; `OrgGraphSearchIndex.` CSR adjacency (`O(deg(u))` — NEVER scans the 1M-token corpus!).
;; Returns `(values parent-ids shadowed-target-ids causal-pairs)`:
;;   - `parent-ids`: ordered list of premise IDs that MUST precede `uid` in mount order
;;     (Org tree parent + incoming causal edges `p -> u` + incoming `:CONTRADICTS:`/`:SUPERSEDES:`
;;     witnesses that dominate or modify `uid`!).
;;   - `shadowed-target-ids`: obsolete IDs directly dominated by `uid` via `:SUPERSEDES:`
;;     (or higher-authority `:CONTRADICTS:` when `auth(u) > auth(v)`!).
(def (%node-causal-parents-and-shadows
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (uid : :string)
       (allowed-rels : :list))
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((rk   (hash-ref ix.id->rank uid #f))
           (nd   (and rk (vector-ref ix.nodes-vec rk)))
           (nvec ix.nodes-vec))
      (if (not nd)
        (values '() '() '())
        (using (u nd :- epistemic-org-node)
          (let ((parents '())
                (shadows '())
                (pairs   '())
                (pseen   (make-hash-table)))
            (def (add-parent! pid)
              (when (and (string? pid)
                         (not (string=? pid uid))
                         (not (hash-key? pseen pid)))
                (let ((prk (hash-ref ix.id->rank pid #f)))
                  (when prk
                    (let ((pnd (vector-ref nvec prk)))
                      (when (epistemic-mvcc-node-visible? pnd ctx)
                        (hash-put! pseen pid #t)
                        (set! parents (cons pid parents))
                        (set! pairs (cons (cons pid uid) pairs))))))))
            ;; 1. Incoming causal premises `p --rel--> u` (via O(deg_in) hash-adjacency!)
            (for-each
              (lambda (ed)
                (let* ((rel (epistemic-lateral-edge-rel ed))
                       (pid (epistemic-lateral-edge-src-id ed)))
                  (when (and (memq rel allowed-rels)
                             (epistemic-mvcc-edge-visible? ed ctx))
                    ;; If `p` strictly defeats/contradicts `u`, `p` is an overriding challenger, not a premise of `u`;
                    ;; for causal dependencies (`after`, `depends-on`, `mitigates`, `causes`, `supports`, `babel-*`), `p` precedes `u`!
                    (unless (memq rel +MEMORY-DEFEAT-RELS+)
                      (add-parent! pid)))))
              (hash-ref ix.in-adj uid '()))
            ;; 2. Outgoing Law 10/11 defeat edges emitted by `u`:
            ;;    Delegates strictly to `epistemic-memory-admits-direct-defeat?` (Rule 8 SSOT!
            ;;    Theorems `LC-1c`, `ME-1a..1c`): admitted targets are SHADOWED (`0` GPU KV tokens!).
            (for-each
              (lambda (ed)
                (let* ((rel (epistemic-lateral-edge-rel ed))
                       (vid (epistemic-lateral-edge-dst-id ed)))
                  (when (and (memq rel allowed-rels)
                             (memq rel +MEMORY-DEFEAT-RELS+)
                             (epistemic-mvcc-edge-visible? ed ctx))
                    (let* ((vrk (hash-ref ix.id->rank vid #f))
                           (vnd (and vrk (vector-ref nvec vrk))))
                      (when (and vnd (epistemic-mvcc-node-visible? vnd ctx))
                        (if (epistemic-memory-admits-direct-defeat? u vnd rel)
                          (set! shadows (cons vid shadows))
                          (when (eq? rel 'contradicts)
                            (add-parent! vid))))))))
              (hash-ref ix.out-adj uid '()))
            ;; 3. Org hierarchy parent (stratum-0/1 section lineage) as general fallback base
            (when (string? u.parent-id)
              (add-parent! u.parent-id))
            (values (reverse parents) (%dedup-keep-first shadows) (reverse pairs))))))))

;; Pull any higher-authority visible defeat challengers (`resolves`, `rectifies`,
;; `invalidates`, `supersedes`, `contradicts`) targeting a focal node `fid` — OR
;; targeting an upstream premise/bug of a retired focal workaround — into the query's
;; focal frontier so corrections & upstream fixes are NEVER missed even when querying
;; the older error, bug, or retired workaround ID!
(def (%expand-focal-overrides
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (focal-ids : :list)
       (allowed-rels : :list)
       (rev : memory-revision-receipt)) => :list
  (using (ix idx :- epistemic-org-graph-index)
    (let ((seen   (make-hash-table))
          (out    '())
          (ret-ht (let ((t (make-hash-table)))
                    (for-each (lambda (id) (hash-put! t id #t))
                              (memory-revision-receipt-all-retired-ids rev))
                    t))
          (rsn-ht (memory-revision-receipt-defeat-reasons-ht rev)))
      (def (push! id)
        (when (and (string? id)
                   (not (hash-key? ret-ht id))
                   (not (hash-key? seen id)))
          (hash-put! seen id #t)
          (set! out (cons id out))))
      (def (pull-challengers! tid depth)
        (let ((ent (hash-ref rsn-ht tid #f)))
          (when (and (pair? ent)
                     (string? (cdr ent))
                     (not (or (string=? (cdr ent) "dred-lfp")
                              (string=? (cdr ent) "dred-worklist-lfp")))
                     (hash-key? ix.id->rank (cdr ent)))
            (push! (cdr ent))))
        (for-each
          (lambda (ed)
            (let* ((rel (epistemic-lateral-edge-rel ed))
                   (sid (epistemic-lateral-edge-src-id ed)))
              (when (and (memq rel allowed-rels)
                         (epistemic-mvcc-edge-visible? ed ctx))
                (let* ((srk (hash-ref ix.id->rank sid #f))
                       (snd (and srk (vector-ref ix.nodes-vec srk))))
                  (when (and snd (epistemic-mvcc-node-visible? snd ctx))
                    (cond
                      ((memq rel +MEMORY-DEFEAT-RELS+)
                       (let* ((trk (hash-ref ix.id->rank tid #f))
                              (tnd (and trk (vector-ref ix.nodes-vec trk))))
                         (when (and tnd (epistemic-memory-admits-direct-defeat? snd tnd rel))
                           (push! sid))))
                      ;; If `tid` was transitively retired via `DRed`, walk upstream support
                      ;; (`mitigates`/`depends-on`/`after`) to pull the verified fix that retired it!
                      ((and (fx> depth 0)
                            (hash-key? ret-ht tid)
                            (memq rel '(mitigates depends-on after)))
                       (pull-challengers! sid (fx- depth 1)))))))))
          (hash-ref ix.in-adj tid '())))
      ;; Put overriding challengers / verified fixes FIRST (leftmost in POO `.mix` = highest C4 precedence!)
      (for-each (lambda (fid) (pull-challengers! fid 4)) focal-ids)
      (for-each push! focal-ids)
      (reverse out))))

;; Verify `Theorem LC-1b`: every causal edge `(premise . dependent)` whose endpoints
;; both appear in `mount-order` satisfies `pos(premise) < pos(dependent)`.
(def (epistemic-verify-causal-mount-order (mount-order : :list) (causal-pairs : :list)) => :boolean
  (let ((pos-ht (make-hash-table)))
    (let lp ((xs mount-order) (i 0))
      (when (pair? xs)
        (hash-put! pos-ht (car xs) i)
        (lp (cdr xs) (fx+ i 1))))
    (let chk ((es causal-pairs))
      (if (null? es)
        #t
        (let* ((e  (car es))
               (p0 (hash-ref pos-ht (car e) #f))
               (p1 (hash-ref pos-ht (cdr e) #f)))
          (if (and p0 p1 (not (fx< p0 p1)))
            #f
            (chk (cdr es))))))))

;; Demand and memoize ONE node's uncompressed `EMUU-KV` slab via its on-demand slot.
(def (epistemic-demand-causal-node-slab! (plan : epistemic-causal-cut-plan) (section-id : :string))
  (let ((proto (hash-ref (epistemic-causal-cut-plan-proto-by-id plan) section-id #f)))
    (if proto
      (.@ proto materialized-slab)
      #f)))

(def (%resolve-epistemic-causal-cut-impl
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       raw-query
       (max-hops : :fixnum)
       (lateral-rels : :list)
       materialize-fn
       (external-defeats : :list)
       (graphar-proj #f)) => epistemic-causal-cut-plan
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((crec (symbiotic-machine-calibrate-query raw-query ix ctx))
           (tot-n ix.node-count)
           (tot-b (let ((s 0))
                    (do ((i 0 (fx+ i 1))) ((fx>= i tot-n))
                      (set! s (fx+ s (epistemic-org-node-raw-bytes (vector-ref ix.nodes-vec i)))))
                    s))
           (tot-t (%est-tokens-from-bytes tot-b)))
      (if (not (symbiotic-query-calibration-receipt-admitted? crec))
        (make-epistemic-causal-cut-plan
          #f (symbiotic-query-calibration-receipt-reason crec) crec
          '() '() '() '() '() tot-n tot-b tot-t 0 0 0 100.0 0 #f (make-hash-table))
        (let* ((rev      (if (micro-graphar-projection? graphar-proj)
                           (let-values (((r _tel)
                                         (epistemic-worklist-dred-compute
                                           graphar-proj ix ctx
                                           external-defeats: external-defeats)))
                             r)
                           (epistemic-memory-compute-dred-revision
                             ix ctx external-defeats: external-defeats)))
               (ret-ids  (memory-revision-receipt-all-retired-ids rev))
               (ret-ht   (let ((t (make-hash-table)))
                           (for-each (lambda (id) (hash-put! t id #t)) ret-ids)
                           t))
               (raw-foc  (symbiotic-query-calibration-receipt-matched-ids crec))
               (eff-foc  (%expand-focal-overrides ix ctx raw-foc lateral-rels rev))
               (anc-ids  (filter (lambda (aid) (not (hash-key? ret-ht aid)))
                                 (%collect-visible-stratum0-anchors ix ctx)))
               (proto-ht (make-hash-table))
               (visiting (make-hash-table))
               (all-pairs '())
               (cycle?   #f))
          (def (build-node-proto! uid depth)
            (or (hash-ref proto-ht uid #f)
                (if (hash-key? ret-ht uid)
                  CausalCutRoot.
                  (if (hash-key? visiting uid)
                    (begin (set! cycle? #t) CausalCutRoot.)
                    (let* ((rk (hash-ref ix.id->rank uid #f))
                           (nd (and rk (vector-ref ix.nodes-vec rk))))
                      (if (not nd)
                        CausalCutRoot.
                        (begin
                          (hash-put! visiting uid #t)
                          (let-values (((pids sids epairs)
                                        (if (fx< depth max-hops)
                                          (%node-causal-parents-and-shadows ix ctx uid lateral-rels)
                                          (values '() '() '()))))
                            (let ((live-pids (filter (lambda (p) (not (hash-key? ret-ht p))) pids)))
                              (set! all-pairs (append epairs all-pairs))
                              (let* ((pprotos (if (null? live-pids)
                                                (list CausalCutRoot.)
                                                (map (lambda (pid) (build-node-proto! pid (fx+ depth 1))) live-pids)))
                                     (rb      (epistemic-org-node-raw-bytes nd))
                                     (own     (.o node-id:        uid
                                                  stratum:        (epistemic-org-node-stratum nd)
                                                  authority:      (epistemic-org-node-authority nd)
                                                  raw-bytes:      rb
                                                  est-tokens:     (%est-tokens-from-bytes rb)
                                                  causal-lineage: => (lambda (sup) (cons uid sup))
                                                  shadowed-ids:   => (lambda (sup) (append sids sup))
                                                  materialized-slab:
                                                    (if (procedure? materialize-fn)
                                                      (materialize-fn uid nd)
                                                      (list 'causal-slab uid rb))))
                                     (composed (apply .mix own pprotos)))
                                (hash-remove! visiting uid)
                                (hash-put! proto-ht uid composed)
                                composed))))))))))
          (let* ((dedup-eq
                  (lambda (xs)
                    (let lp ((rest xs) (acc '()))
                      (if (null? rest)
                        (reverse acc)
                        (if (memq (car rest) acc)
                          (lp (cdr rest) acc)
                          (lp (cdr rest) (cons (car rest) acc)))))))
                 (foc-protos (map (lambda (fid) (build-node-proto! fid 0)) eff-foc))
                 (anc-only   (filter (lambda (aid) (not (member aid eff-foc))) anc-ids))
                 (anc-protos (map (lambda (aid) (build-node-proto! aid max-hops)) anc-only))
                 (raw-roots  (filter (lambda (p) (not (eq? p CausalCutRoot.)))
                                     (dedup-eq (append foc-protos anc-protos))))
                 ;; Maximal causal antichain filter: drop any root `X` that is already
                 ;; a strict causal ancestor of another root `Y` in `raw-roots`, since
                 ;; `Y` already carries `X` in its C4 precedence list and placing `X`
                 ;; before `Y` in `.mix` causes an `X < Y < X` local-precedence cycle!
                 (proper-anc-ht
                   (let ((ht (make-hash-table)))
                     (unless cycle?
                       (for-each
                         (lambda (p)
                           (let ((lin (.@ p causal-lineage)))
                             (when (pair? lin)
                               (for-each (lambda (aid) (hash-put! ht aid #t)) (cdr lin)))))
                         raw-roots))
                     ht))
                 (roots      (filter (lambda (p) (not (hash-key? proper-anc-ht (.@ p node-id))))
                                     raw-roots))
                 (q-proto    (cond
                               ((null? roots) CausalCutRoot.)
                               ((null? (cdr roots)) (car roots))
                               (else (apply .mix roots)))))
            (if cycle?
              (make-epistemic-causal-cut-plan
                #f 'causal-cycle-detected-in-cut crec
                raw-foc '() ret-ids '() '() tot-n tot-b tot-t 0 0 0 100.0 0 q-proto proto-ht)
              (let* ((raw-pl   (%dedup-keep-first (.@ q-proto causal-lineage)))
                     (shad-ids (%dedup-keep-first (append (.@ q-proto shadowed-ids) ret-ids)))
                     (shad-ht  (let ((t (make-hash-table)))
                                 (for-each (lambda (id) (hash-put! t id #t)) shad-ids)
                                 t))
                     (mnt-ord  (filter (lambda (id) (not (hash-key? shad-ht id))) (reverse raw-pl)))
                     (ord-ok?  (epistemic-verify-causal-mount-order mnt-ord all-pairs))
                     (cut-b    (let ((s 0))
                                 (for-each
                                   (lambda (id)
                                     (let ((rk (hash-ref ix.id->rank id #f)))
                                       (when rk
                                         (set! s (fx+ s (epistemic-org-node-raw-bytes (vector-ref ix.nodes-vec rk)))))))
                                   mnt-ord)
                                 s))
                     (cut-t    (%est-tokens-from-bytes cut-b))
                     (skip-pct (if (fx> tot-b 0)
                                 (fl* 100.0 (fl/ (exact->inexact (fxmax 0 (fx- tot-b cut-b)))
                                                 (exact->inexact tot-b)))
                                 0.0)))
                (if (not ord-ok?)
                  (make-epistemic-causal-cut-plan
                    #f 'causal-mount-order-violation crec
                    raw-foc raw-pl shad-ids mnt-ord all-pairs
                    tot-n tot-b tot-t (length mnt-ord) cut-b cut-t skip-pct 0 q-proto proto-ht)
                  (make-epistemic-causal-cut-plan
                    #t 'epistemic-causal-cut-admitted crec
                    raw-foc raw-pl shad-ids mnt-ord all-pairs
                    tot-n tot-b tot-t (length mnt-ord) cut-b cut-t skip-pct 0 q-proto proto-ht))))))))))

(without-observation
  (lambda ()
    (.defmethod (resolve-epistemic-causal-cut
                  (resolver (prototype EpistemicCausalCutResolver.))
                  idx ctx raw-query max-hops lateral-rels materialize-fn)
      (%resolve-epistemic-causal-cut-impl idx ctx raw-query max-hops lateral-rels materialize-fn '() #f))))

(def (epistemic-resolve-causal-cut
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       raw-query
       max-hops:         (max-hops : :fixnum := 4)
       lateral-rels:     (lateral-rels : :list := +MEMORY-ALL-LATERAL-RELS+)
       materialize-fn:   (materialize-fn #f)
       external-defeats: (external-defeats : :list := '())
       graphar-proj:     (graphar-proj #f)
       resolver:         (resolver EpistemicCausalCutResolver.)) => epistemic-causal-cut-plan
  (if (and (null? external-defeats) (not (micro-graphar-projection? graphar-proj)))
    (resolve-epistemic-causal-cut resolver idx ctx raw-query max-hops lateral-rels materialize-fn)
    (%resolve-epistemic-causal-cut-impl
      idx ctx raw-query max-hops lateral-rels materialize-fn external-defeats graphar-proj)))
