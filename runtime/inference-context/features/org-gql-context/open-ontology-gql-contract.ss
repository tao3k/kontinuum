;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/open-ontology-gql-contract
;;;
;;; Kontinuum Inference-Context Adapter over `agentic-ai-lab` First-Class Feature
;;; `(ai-agentic-context +ontology)` (`Theorems 135-137`):
;;;   - Delegates 100% of Open-Ontology Algebraic-Role resolution & Org Contract
;;;     extension directly to `:tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/`
;;;     (ZERO duplicated ontology logic inside Kontinuum!).
;;;   - Adds Kontinuum-specific Model-Driven ISO/IEC 39075:2024 `MATCH ... RETURN`
;;;     DReD Unfold (`ics-gql-match-unfold-from-dred`, `Theorem 137a`) parsed
;;;     strictly via `:gerbil-parser/languages/gql/parser` `parse-gql` CST/AST.

(import (only-in :clan/poo/object .def .mix)
        (only-in :std/string/misc string-trim)
        (only-in :gerbil-parser/languages/gql/parser parse-gql)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/types
                 context-ontology-contract
                 context-ontology-contract?
                 context-ontology-contract-node-roles
                 context-ontology-contract-edge-roles
                 context-ontology-contract-id-prop-keys
                 context-ontology-contract-val-prop-keys
                 context-ontology-contract-quote-prop-keys
                 context-ontology-contract-cascade-prop-keys
                 context-ontology-contract-custom-label-count)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/func
                 make-default-context-ontology-contract
                 context-ontology-contract-extend
                 parse-org-context-ontology-contract
                 context-ontology-resolve-node-role
                 context-ontology-resolve-edge-role
                 context-ontology-resolve-node-props
                 context-ontology-resolve-cascade-value)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/objects
                 ContextOntologyExports)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-normalize-multilingual-key)
        (only-in "./gql-ast-contract-validator.ss"
                 ics-gql-deterministic-auto-repair
                 ics-gql-ast-parse-diagnostics))

(export
  OpenOntologyGqlContract.
  ics-gql-ontology-contract?
  ics-gql-ontology-contract-custom-label-count
  (struct-out ics-gql-match-unfold-receipt)
  ics-make-default-open-ontology-contract
  ics-gql-ontology-contract-extend
  ics-parse-org-ontology-contract
  ics-ontology-resolve-node-role
  ics-ontology-resolve-edge-role
  ics-ontology-resolve-node-props
  ics-ontology-resolve-cascade-value
  ics-gql-match-unfold-from-dred)

(declare (block) (standard-bindings) (extended-bindings))

(.def OpenOntologyGqlContract.
  feature-name:                 'open-ontology-gql-contract
  delegates-to-ai-context?:     #t
  ai-context-ontology-exports:  ContextOntologyExports
  open-world-node-labels?:      #t
  contract-bound-edge-roles?:   #t
  model-extensible-at-runtime?: #t
  parametric-equivariant?:      #t
  supports-gql-match-unfold?:   #t
  zero-nl-phrase-hardcoding?:   #t
  zero-regex?:                  #t
  zero-eval?:                   #t)

(def ics-gql-ontology-contract? context-ontology-contract?)
(def ics-gql-ontology-contract-custom-label-count context-ontology-contract-custom-label-count)
(def ics-make-default-open-ontology-contract make-default-context-ontology-contract)
(def ics-gql-ontology-contract-extend context-ontology-contract-extend)
(def ics-parse-org-ontology-contract parse-org-context-ontology-contract)
(def ics-ontology-resolve-node-role context-ontology-resolve-node-role)
(def ics-ontology-resolve-edge-role context-ontology-resolve-edge-role)
(def ics-ontology-resolve-node-props context-ontology-resolve-node-props)
(def ics-ontology-resolve-cascade-value context-ontology-resolve-cascade-value)

(defstruct ics-gql-match-unfold-receipt
  ((matched-rows          : :list)
   (unfolded-entity-ids   : :list)
   (tombstoned-filtered   : :fixnum)
   (foreign-tenant-denied : :fixnum)
   (diagnostics           : :list))
  transparent: #t
  final: #t)

(def (%unquote-lit-simple (raw : :string)) => :string
  (let* ((s (string-trim raw)) (n (string-length s)))
    (if (and (fx>= n 2)
             (or (and (char=? (string-ref s 0) #\') (char=? (string-ref s (fx- n 1)) #\'))
                 (and (char=? (string-ref s 0) #\") (char=? (string-ref s (fx- n 1)) #\"))))
      (substring s 1 (fx- n 1))
      s)))

;;; Parses a single ISO/IEC 39075:2024 `MATCH ... RETURN` query strictly through
;;; `:gerbil-parser` `parse-gql` CST/AST events and unfolds ONLY matching,
;;; non-tombstoned, active-tenant facts & causal neighbors (`Theorem 137a`).
(def (ics-gql-match-unfold-from-dred
       (stmt-raw : :string)
       (dred-records : :list)
       (tombstone-keys : :list)
       (dep-edges : :list)
       active-tenant: (tenant : :string := "tenant_primary")
       ontology-contract: (ont : :t := (ics-make-default-open-ontology-contract))) => ics-gql-match-unfold-receipt
  (let-values (((repaired _notes) (ics-gql-deterministic-auto-repair (string-trim stmt-raw))))
    (let* ((art   (parse-gql repaired))
           (st    (let ((p (assq 'status art))) (and p (cdr p))))
           (diags (ics-gql-ast-parse-diagnostics repaired art)))
      (if (not (and (eq? st 'accepted) (null? diags)))
        (make-ics-gql-match-unfold-receipt '() '() 0 0 diags)
        (let* ((evts (let ((p (assq 'events art))) (if p (cdr p) '())))
               (in-node? #f) (in-prop? #f) (in-val? #f)
               (has-edge? #f) (cur-pkey #f) (cur-props '())
               (filter-ids '())
               (filter-scopes '()))
          (for-each
            (lambda (ev)
              (when (and (vector? ev) (fx>= (vector-length ev) 3))
                (let ((op (vector-ref ev 0)))
                  (cond
                    ((eq? op 'start-node)
                     (case (vector-ref ev 2)
                       ((NodePattern)     (set! in-node? #t) (set! cur-props '()))
                       ((EdgePattern FullEdgePattern AbbreviatedEdgePattern) (set! has-edge? #t))
                       ((PropertyName)    (when in-node? (set! in-prop? #t) (set! cur-pkey #f)))
                       ((ValueExpression) (when in-node? (set! in-val? #t)))))
                    ((eq? op 'finish-node)
                     (case (vector-ref ev 2)
                       ((NodePattern)
                        (when in-node?
                          (let ((rprops (reverse cur-props)))
                            (let-values (((eid _v _q) (ics-ontology-resolve-node-props ont rprops)))
                              (when (and (string? eid) (fx> (string-length (string-trim eid)) 0))
                                (set! filter-ids (cons (epistemic-normalize-multilingual-key eid) filter-ids))))
                            ;; Theorem 146: Algebraic scope-property filter (`traj_id` / `scope_id`)
                            (for-each
                              (lambda (kv)
                                (when (or (string-ci=? (car kv) "traj_id")
                                          (string-ci=? (car kv) "scope_id"))
                                  (let ((sv (string-trim (cdr kv))))
                                    (when (fx> (string-length sv) 0)
                                      (set! filter-scopes
                                        (cons (epistemic-normalize-multilingual-key sv) filter-scopes))))))
                              rprops))
                          (set! in-node? #f)))
                       ((PropertyName)    (set! in-prop? #f))
                       ((ValueExpression) (set! in-val? #f))))
                    ((eq? op 'token)
                     (when (and in-node? (fx>= (vector-length ev) 4))
                       (let ((tk (vector-ref ev 2)) (lex (vector-ref ev 3)))
                         (cond
                           ((and in-prop? (memq tk '(identifier delimited-identifier)))
                            (set! cur-pkey lex))
                           ((and in-val? cur-pkey (memq tk '(string identifier number)))
                            (set! cur-props (cons (cons cur-pkey (%unquote-lit-simple lex)) cur-props))
                            (set! cur-pkey #f))))))))))
            evts)
          (let* ((tomb-ht (let ((h (make-hash-table)))
                            (for-each (lambda (k) (hash-put! h (epistemic-normalize-multilingual-key k) #t)) tombstone-keys)
                            h))
                 (want-ht (let ((h (make-hash-table)))
                            (for-each (lambda (fid) (hash-put! h fid #t)) filter-ids)
                            (when (and has-edge? (pair? filter-ids))
                              (for-each
                                (lambda (e)
                                  (let ((s (epistemic-normalize-multilingual-key (car e)))
                                        (d (epistemic-normalize-multilingual-key (cdr e))))
                                    (when (hash-key? h s) (hash-put! h d #t))
                                    (when (hash-key? h d) (hash-put! h s #t))))
                                dep-edges))
                            h))
                 (scope-ht (let ((h (make-hash-table)))
                             (for-each (lambda (sid) (hash-put! h sid #t)) filter-scopes)
                             h))
                 (unfiltered? (and (null? filter-ids) (null? filter-scopes)))
                 (rows '()) (u-ids '()) (seen-id (make-hash-table))
                 (tomb-blocked 0) (foreign-blocked 0))
            (for-each
              (lambda (rec)
                (let* ((r-stat  (car rec))
                       (r-ent   (epistemic-normalize-multilingual-key (cadr rec)))
                       (r-val   (caddr rec))
                       (r-lin   (cadddr rec))
                       (rest4   (cddddr rec))
                       (r-ten   (if (and (pair? rest4) (string? (car rest4)))
                                  (car rest4)
                                  tenant))
                       (r-scope (if (and (pair? rest4) (pair? (cdr rest4)) (string? (cadr rest4)))
                                  (epistemic-normalize-multilingual-key (cadr rest4))
                                  r-ent))
                       (match?  (or unfiltered?
                                    (hash-key? want-ht r-ent)
                                    (hash-key? scope-ht r-scope)
                                    (hash-key? scope-ht r-ent))))
                  (when match?
                    (cond
                      ((not (string=? r-ten tenant))
                       (set! foreign-blocked (fx+ foreign-blocked 1)))
                      ((or (hash-key? tomb-ht r-ent) (string-ci=? r-stat "RETRACTED"))
                       (set! tomb-blocked (fx+ tomb-blocked 1)))
                      (else
                       (set! rows (cons (list r-stat r-ent r-val r-lin) rows))
                       (unless (hash-key? seen-id r-ent)
                         (hash-put! seen-id r-ent #t)
                         (set! u-ids (cons r-ent u-ids))))))))
              dred-records)
            (make-ics-gql-match-unfold-receipt
              (reverse rows) (reverse u-ids) tomb-blocked foreign-blocked '())))))))
