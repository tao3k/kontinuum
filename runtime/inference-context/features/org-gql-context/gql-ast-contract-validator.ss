;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/gql-ast-contract-validator
;;;
;;; ISO/IEC 39075:2024 GQL AST Contract Validator & Read-Time Unfold Dialect.
;;; Built directly atop `epistemic-ast-evolution-repair.ss`:
;;;   - `ics-gql-deterministic-auto-repair` delegates directly to the Parse-First,
;;;     Soundness-Guarded LR(1) Diagnostic Probe (`ics-lr-diagnostic-probe-gql`).
;;;   - `IsoGqlUnfoldDialect.` implements `AstRepairDialectProto.` for Read-Time
;;;     `MATCH` / `INSERT` Org-Contract validation.
;;;   - `ics-gql-validate-or-llm-repair` executes the real `agentic-ai-lab`
;;;     `EpistemicGraphLoop` + `ObligationGraph` + Halting Lattice via
;;;     `ics-run-ast-evolution-repair-loop!`.
;;;
;;; Strictly ZERO `eval`, ZERO regex, ZERO pre-parse keyword tables.

(import (only-in :clan/poo/object .def .o .ref)
        (only-in :std/list/list take)
        (only-in :std/string/misc string-trim string-join)
        (only-in :gerbil-parser/languages/gql/parser
                 parse-gql
                 +gql-standard-reference+
                 +gql-standard-edition+
                 +gql-syntax-contract+)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        "./org-contract.ss"
        "./org-multi-doc-epistemic-corpus.ss"
        "./epistemic-ast-evolution-repair.ss")

(export
  IsoGqlAstContractGate.
  IsoGqlUnfoldDialect.
  (import: "./epistemic-ast-evolution-repair.ss")
  (struct-out ics-gql-org-contract-repair-obligation)
  (struct-out ics-gql-ast-validation-receipt)
  (struct-out ics-gql-self-repair-loop-receipt)
  ics-gql-deterministic-auto-repair
  ics-gql-validate-with-org-contract
  ics-gql-extract-llm-repair-reply
  ics-gql-validate-or-llm-repair)

(declare (block) (standard-bindings) (extended-bindings))

(.def IsoGqlAstContractGate.
  feature-name:        'iso-gql-ast-validation-and-org-contract-llm-repair
  standard-reference:  +gql-standard-reference+
  standard-edition:    +gql-standard-edition+
  syntax-contract:     +gql-syntax-contract+
  org-contract-family: (.ref InferenceContextEmmuKvContractSchema. 'family)
  default-max-rounds:  3
  epistemic-loop?:     #t
  zero-eval?:          #t
  zero-regex?:         #t)

(defstruct ics-gql-org-contract-repair-obligation
  ((contract-family    : :string)
   (syntax-contract    : :string)
   (attempt            : :fixnum)
   (max-rounds         : :fixnum)
   (original-query     : :string)
   (auto-repaired-try  : :string)
   (diagnostics        : :list)
   (semantic-errors    : :list)
   (valid-node-ids     : :list)
   (allowed-relations  : :list)
   (repair-prompt      : :string))
  transparent: #t
  final: #t)

(defstruct ics-gql-ast-validation-receipt
  ((admitted?             : :boolean)
   (outcome               : :symbol)
   (ast-valid-raw?        : :boolean)
   (auto-repaired?        : :boolean)
   (repair-notes          : :list)
   (statement-kind        : :symbol)
   (canonical-gql         : :string)
   (parse-artifact        : :t)
   (diagnostics           : :list)
   (semantic-errors       : :list)
   (repair-obligation-opt : :t))
  transparent: #t
  final: #t)

(defstruct ics-gql-self-repair-loop-receipt
  ((admitted?         : :boolean)
   (rounds-used       : :fixnum)
   (llm-calls         : :fixnum)
   (auto-repaired?    : :boolean)
   (final-gql         : :string)
   (final-validation  : ics-gql-ast-validation-receipt)
   (llm-explanations  : :list)
   (history           : :list))
  transparent: #t
  final: #t)

(def (%alist-ref (al : :list) (k : :symbol) default)
  (let ((p (assq k al))) (if p (cdr p) default)))

;;; Parse-First, Soundness-Guarded LR(1) Diagnostic Probe (`0` LLM calls).
(def (ics-gql-deterministic-auto-repair (raw : :string))
  (let-values (((repaired notes _art) (ics-lr-diagnostic-probe-gql raw)))
    (values repaired notes)))

;;; Org-Contract semantic check against optional `epistemic-org-graph-index`:
;;; catches hallucinated/ghost `id` literals outside the live Org corpus.
(def (%check-org-contract-semantics (gql-src : :string) (stmt-kind : :symbol) (idx-opt : :t)) => :list
  (if (not (epistemic-org-graph-index? idx-opt))
    '()
    (let ((id-ht (epistemic-org-graph-index-id->rank idx-opt))
          (errs  '()))
      (cond
        ((eq? stmt-kind 'insert)
         (let ((parsed (ics-gql-parse-edge-statement gql-src)))
           (if (not parsed)
             (set! errs (cons "Org Contract INSERT requires (src)-[:REL]->(dst) endpoint pattern" errs))
             (let ((src (car parsed)) (dst (caddr parsed)))
               (unless (hash-key? id-ht src)
                 (set! errs (cons (string-append "Unknown Org node ID in INSERT source: " src) errs)))
               (unless (hash-key? id-ht dst)
                 (set! errs (cons (string-append "Unknown Org node ID in INSERT target: " dst) errs)))))))
        ((eq? stmt-kind 'match)
         (let ((sexpr (gql-source->sexpr gql-src)))
           (def (walk e)
             (when (pair? e)
               (case (car e)
                 ((id)
                  (when (and (pair? (cdr e)) (string? (cadr e))
                             (not (hash-key? id-ht (cadr e))))
                    (set! errs (cons (string-append "Unknown Org node ID in MATCH WHERE: " (cadr e)) errs))))
                 ((id-in)
                  (when (and (pair? (cdr e)) (list? (cadr e)))
                    (for-each
                      (lambda (s)
                        (when (and (string? s) (not (hash-key? id-ht s)))
                          (set! errs (cons (string-append "Unknown Org node ID in MATCH IN: " s) errs))))
                      (cadr e))))
                 (else (for-each walk (cdr e))))))
           (if (not (pair? sexpr))
             (set! errs (cons "ISO GQL statement parsed by OpenGQL but unsupported by Org epistemic query subset" errs))
             (walk sexpr)))))
      (reverse errs))))

(def (%sample-valid-ids (idx-opt : :t) (limit : :fixnum)) => :list
  (if (not (epistemic-org-graph-index? idx-opt))
    '()
    (let* ((nds (epistemic-org-graph-nodes (epistemic-org-graph-index-graph idx-opt)))
           (ids (map epistemic-org-node-id nds)))
      (if (fx> (length ids) limit) (take ids limit) ids))))

(def (%build-repair-prompt
       (contract-family : :string)
       (orig : :string)
       (diags : :list)
       (sem-errs : :list)
       (valid-ids : :list)
       (attempt : :fixnum)
       (max-rounds : :fixnum)) => :string
  (let ((os (open-output-string)))
    (display "ORG CONTRACT GQL AST REPAIR OBLIGATION (" os)
    (display contract-family os) (display " / " os) (display +gql-syntax-contract+ os)
    (display ", attempt " os) (display (+ attempt 1) os) (display "/" os) (display max-rounds os)
    (display ")\nOriginal query:\n" os) (display orig os) (newline os)
    (when (pair? diags)
      (display "Parser AST diagnostics:\n" os)
      (for-each
        (lambda (d)
          (using (dg d :- ics-gql-ast-diagnostic)
            (display "- [byte " os) (display dg.byte-offset os)
            (display ", token=" os) (display dg.token-lexeme os)
            (display "] " os) (display dg.message os)
            (when (pair? dg.expected-terminals)
              (display " | expected one of: " os)
              (display (string-join dg.expected-terminals ", ") os))
            (newline os) (display dg.caret-snippet os) (newline os)))
        diags))
    (when (pair? sem-errs)
      (display "Org Contract semantic errors:\n" os)
      (for-each (lambda (e) (display "- " os) (display e os) (newline os)) sem-errs))
    (when (pair? valid-ids)
      (display "Valid Org node IDs in scope: " os)
      (display (string-join valid-ids ", ") os) (newline os))
    (display "Reply with EXACTLY two lines:\nGQL: <single valid ISO/IEC 39075:2024 statement>\nEXPLANATION: <one concise sentence>\n" os)
    (get-output-string os)))

;;; Validates a single ISO GQL statement through Parse-First `parse-gql`,
;;; Soundness-Guarded LR(1) probe, and Org-Contract semantic verification.
(def (ics-gql-validate-with-org-contract
       (raw-query : :string)
       index-opt:        (idx-opt : :t := #f)
       scoped-valid-ids: (scoped-ids : :t := #f)
       attempt:          (attempt : :fixnum := 0)
       max-rounds:       (max-rounds : :fixnum := 3)) => ics-gql-ast-validation-receipt
  (let* ((q0      (string-trim raw-query))
         (art0    (parse-gql q0))
         (st0     (%alist-ref art0 'status 'rejected))
         (diags0  (ics-gql-ast-parse-diagnostics q0 art0))
         (kind0   (ics-gql-ast-statement-kind art0))
         (ast0?   (and (eq? st0 'accepted) (null? diags0)))
         (sem0    (if ast0? (%check-org-contract-semantics q0 kind0 idx-opt) '())))
    (if (and ast0? (null? sem0))
      (make-ics-gql-ast-validation-receipt
        #t 'admitted-direct #t #f '() kind0 q0 art0 '() '() #f)
      (let-values (((q1 rnotes art1) (ics-lr-diagnostic-probe-gql q0)))
        (let* ((st1    (%alist-ref art1 'status 'rejected))
               (diags1 (ics-gql-ast-parse-diagnostics q1 art1))
               (kind1  (ics-gql-ast-statement-kind art1))
               (ast1?  (and (eq? st1 'accepted) (null? diags1)))
               (sem1   (if ast1? (%check-org-contract-semantics q1 kind1 idx-opt) '())))
          (if (and ast1? (null? sem1))
            (make-ics-gql-ast-validation-receipt
              #t 'admitted-auto-repaired ast0? #t rnotes kind1 q1 art1 '() '() #f)
            (let* ((can-esc? (and (fx< attempt max-rounds) (or (pair? diags1) (pair? sem1))))
                   (fam      (.ref InferenceContextEmmuKvContractSchema. 'family))
                   (vids     (if (list? scoped-ids)
                               (take scoped-ids (min (length scoped-ids) 48))
                               (%sample-valid-ids idx-opt 48)))
                   (ob       (and can-esc?
                                  (make-ics-gql-org-contract-repair-obligation
                                    fam +gql-syntax-contract+ attempt max-rounds
                                    q0 q1 diags1 sem1 vids
                                    '("SUPPORTS" "CAUSES" "SUPERSEDES" "CONTRADICTS" "RESOLVES" "RECTIFIES" "DEPENDS_ON" "AFTER")
                                    (%build-repair-prompt fam q0 diags1 sem1 vids attempt max-rounds)))))
              (make-ics-gql-ast-validation-receipt
                #f
                (if can-esc? 'escalate-org-contract-repair 'rejected-fail-closed)
                ast0? #f rnotes (if ast1? kind1 'invalid) q1 art1 diags1 sem1 ob))))))))

;;; Extracts `(values repaired-gql explanation)` from a structured LLM repair response.
(def (ics-gql-extract-llm-repair-reply (reply : :string))
  (let ((gql #f) (expl ""))
    (for-each
      (lambda (raw-ln)
        (let ((ln (string-trim raw-ln)))
          (cond
            ((gql-str-prefix-ci? ln "GQL:")
             (set! gql (string-trim (substring ln 4 (string-length ln)))))
            ((gql-str-prefix-ci? ln "EXPLANATION:")
             (set! expl (string-trim (substring ln 12 (string-length ln)))))
            ((and (not gql)
                  (or (gql-str-prefix-ci? ln "MATCH ")
                      (gql-str-prefix-ci? ln "INSERT ")))
             (set! gql ln)))))
      (string-split (gql-strip-code-fences reply) #\newline))
    (values (or gql (string-trim (gql-strip-code-fences reply))) expl)))

;; ============================================================================
;; Concrete POO Dialect: `IsoGqlUnfoldDialect.` (`AstRepairDialectProto.`)
;; ============================================================================

(defstruct %unfold-payload
  ((query       : :string)
   (orig-query  : :string)
   (index-opt   : :t)
   (scoped-ids  : :t)
   (artifact    : :t)
   (ast-raw-ok? : :boolean)
   (auto-rep?   : :boolean)
   (notes       : :list)
   (diagnostics : :list)
   (sem-errors  : :list)
   (history     : :list))
  transparent: #t)

(.def (IsoGqlUnfoldDialect. @ AstRepairDialectProto.)
  dialect-id: 'iso-gql-unfold
  parse-and-check:
  (lambda (_dialect pl _round)
    (let* ((q     (string-trim (%unfold-payload-query pl)))
           (art   (parse-gql q))
           (st    (%alist-ref art 'status 'rejected))
           (diags (ics-gql-ast-parse-diagnostics q art))
           (kind  (ics-gql-ast-statement-kind art))
           (ast?  (and (eq? st 'accepted) (null? diags)))
           (sems  (if ast? (%check-org-contract-semantics q kind (%unfold-payload-index-opt pl)) '()))
           (obs   (append
                    (map (lambda (d)
                           (make-ics-ast-open-obligation "ob_gql_syntax" (ics-gql-ast-diagnostic-code d) d q #t))
                         diags)
                    (map (lambda (e)
                           (make-ics-ast-open-obligation
                             "ob_gql_semantic" "ORG-CONTRACT-SEMANTIC"
                             (make-ics-gql-ast-diagnostic "ORG-CONTRACT-SEMANTIC" 'semantic-rejected 'semantic-error
                               e 0 'semantic q '() q)
                             q #f))
                         sems)))
           (vr    (make-ics-gql-ast-validation-receipt
                    (null? obs)
                    (cond ((and (null? obs) (%unfold-payload-auto-rep? pl)) 'admitted-auto-repaired)
                          ((null? obs) 'admitted-direct)
                          (else 'escalate-org-contract-repair))
                    (%unfold-payload-ast-raw-ok? pl)
                    (%unfold-payload-auto-rep? pl)
                    (%unfold-payload-notes pl)
                    (if ast? kind 'invalid)
                    q art diags sems #f))
           (pl2   (make-%unfold-payload
                    q (%unfold-payload-orig-query pl)
                    (%unfold-payload-index-opt pl) (%unfold-payload-scoped-ids pl)
                    art ast? (%unfold-payload-auto-rep? pl) (%unfold-payload-notes pl)
                    diags sems (append (%unfold-payload-history pl) (list vr)))))
      (make-ics-ast-dialect-check-result
        pl2
        (if (null? obs) (list q) '())
        obs sems
        (if (null? obs) 0 (max 1 (string-length q)))
        (string-append q "|" (string-join sems ";")))))
  det-probe:
  (lambda (_dialect pl _open-obs)
    (let-values (((q1 notes art1) (ics-lr-diagnostic-probe-gql (%unfold-payload-query pl))))
      (let ((changed? (or (not (string=? q1 (string-trim (%unfold-payload-query pl)))) (pair? notes))))
        (values
          (make-%unfold-payload
            q1 (%unfold-payload-orig-query pl)
            (%unfold-payload-index-opt pl) (%unfold-payload-scoped-ids pl)
            art1 (%unfold-payload-ast-raw-ok? pl)
            (or (%unfold-payload-auto-rep? pl) changed?)
            (append (%unfold-payload-notes pl) notes)
            '() '() (%unfold-payload-history pl))
          changed? notes))))
  format-repair-hole:
  (lambda (_dialect _base-prompt pl _open-obs attempt max-rounds)
    (let* ((fam  (.ref InferenceContextEmmuKvContractSchema. 'family))
           (idx  (%unfold-payload-index-opt pl))
           (sids (%unfold-payload-scoped-ids pl))
           (vids (if (list? sids) (take sids (min (length sids) 48)) (%sample-valid-ids idx 48)))
           (q    (%unfold-payload-query pl))
           (ds   (%unfold-payload-diagnostics pl))
           (sems (%unfold-payload-sem-errors pl)))
      (make-ics-gql-org-contract-repair-obligation
        fam +gql-syntax-contract+ attempt max-rounds
        (%unfold-payload-orig-query pl) q ds sems vids
        '("SUPPORTS" "CAUSES" "SUPERSEDES" "CONTRADICTS" "RESOLVES" "RECTIFIES" "DEPENDS_ON" "AFTER")
        (%build-repair-prompt fam q ds sems vids attempt max-rounds))))
  ingest-llm-reply:
  (lambda (_dialect pl reply _open-obs)
    (let-values (((next-q expl) (ics-gql-extract-llm-repair-reply reply)))
      (values
        (make-%unfold-payload
          next-q (%unfold-payload-orig-query pl)
          (%unfold-payload-index-opt pl) (%unfold-payload-scoped-ids pl)
          (%unfold-payload-artifact pl) (%unfold-payload-ast-raw-ok? pl)
          #f (%unfold-payload-notes pl) '() '() (%unfold-payload-history pl))
        expl))))

;;; Closed-loop AST + Epistemic Graph-Loop joint repair driver for Read-Time GQL.
(def (ics-gql-validate-or-llm-repair
       (initial-query : :string)
       (llm-repair-fn : :t)
       index-opt:        (idx-opt : :t := #f)
       scoped-valid-ids: (scoped-ids : :t := #f)
       max-rounds:       (max-rounds : :fixnum := 3)
       ledger:           (ledger : :t := #f)) => ics-gql-self-repair-loop-receipt
  (let* ((q0   (string-trim initial-query))
         (pl0  (make-%unfold-payload q0 q0 idx-opt scoped-ids '() #f #f '() '() '() '()))
         (erec (ics-run-ast-evolution-repair-loop!
                 IsoGqlUnfoldDialect. pl0
                 llm-fn: llm-repair-fn
                 max-rounds: max-rounds
                 ledger: ledger))
         (fpl  (ics-ast-evolution-repair-receipt-final-payload erec))
         (adm? (ics-ast-evolution-repair-receipt-admitted? erec))
         (lcnt (ics-ast-evolution-repair-receipt-llm-steps erec))
         (auto? (and adm? (fx= lcnt 0) (fx> (ics-ast-evolution-repair-receipt-det-steps erec) 0)))
         (fq   (%unfold-payload-query fpl))
         (art  (%unfold-payload-artifact fpl))
         (kind (ics-gql-ast-statement-kind art))
         (fvr  (make-ics-gql-ast-validation-receipt
                 adm?
                 (cond ((and adm? auto?) 'admitted-auto-repaired)
                       (adm? 'admitted-direct)
                       (else 'rejected-fail-closed))
                 (%unfold-payload-ast-raw-ok? fpl)
                 auto?
                 (ics-ast-evolution-repair-receipt-det-notes erec)
                 (if adm? kind 'invalid)
                 fq art
                 (%unfold-payload-diagnostics fpl)
                 (%unfold-payload-sem-errors fpl)
                 #f)))
    (make-ics-gql-self-repair-loop-receipt
      adm?
      lcnt
      lcnt
      auto?
      fq
      fvr
      (ics-ast-evolution-repair-receipt-llm-explanations erec)
      (%unfold-payload-history fpl))))
