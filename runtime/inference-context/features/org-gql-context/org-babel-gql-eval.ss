;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-eval
;;; General-Purpose Org-Babel ISO GQL `EVAL` Runtime (`Theorems 127-129, 135-137, 149-150`).
;;; Paragraph-mutation separated, OpenGQL 1.9.0 CST/AST backed, `#+RESULTS:` native.

(import (only-in :clan/poo/object .def .ref .slot?)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 format-org-babel-results make-org-section-spec org-edit-append-section
                 org-edit-upsert-babel-results org-apply-edit)
        (only-in :gerbil-parser/languages/gql/parser parse-gql)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-strip-code-fences gql-str-prefix-ci?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-normalize-multilingual-key)
        (only-in "./gql-ast-contract-validator.ss"
                 make-ics-gql-ast-diagnostic)
        (only-in "./org-contract.ss" ics-extract-org-element-sections-from-scanned)
        "./org-babel-graph.ss"
        "./open-ontology-gql-contract.ss"
        "./org-babel-gql-dml.ss")

(export
  (import: "./open-ontology-gql-contract.ss")
  OrgBabelGqlEvaluator.
  ics-org-babel-block-eval-admitted?
  ics-org-babel-split-gql-statements
  ics-org-babel-parse-gql-dml-stmt
  ics-org-babel-eval-gql-blocks
  ics-org-babel-eval-gql-match-unfold
  ics-org-babel-extract-graph-for-org
  ics-org-babel-render-results-drawer
  ics-org-babel-attach-results-to-org
  ics-bitemporal-filter-materialized-deltas)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgBabelGqlEvaluator.
  feature-name:                    'org-babel-gql-eval
  general-purpose-capability?:     #t
  open-ontology-contract-driven?:  #t
  supports-gql-match-unfold?:      #t
  paragraph-mutation-separated?:   #t
  uses-gerbil-parser-gql-iso?:     #t
  uses-org-babel-dag-scc0?:        #t
  supports-insert-set-delete-dml?: #t
  materializes-org-babel-results?: #t
  enables-l2-lossless-folding?:    #t
  zero-nl-phrase-hardcoding?:      #t
  zero-regex?:                     #t
  zero-eval?:                      #t)

;; Sections 1 & 2 (lexical splitter & Open-Ontology ISO GQL DML CST/AST walker)
;; live in `org-babel-gql-dml.ss` and are re-exported above for 100% interface parity.

;; ============================================================================
;; 3. Contract-Admitted Org-Babel Document Evaluator (`Theorems 127-128, 135-137`)
;; ============================================================================

(def (ics-org-babel-eval-gql-blocks
       (org-text : :string)
       (ts : :integer)
       (sid : :string)
       source-path:       (src-path : :string := "babel-eval.org")
       ontology-contract: (ont-opt : :t := #f)
       value->key-ht:     (vht : :t := #f))
  (let* ((stripped (string-trim (gql-strip-code-fences org-text)))
         (base-ont (if (ics-gql-ontology-contract? ont-opt)
                     ont-opt
                     (ics-make-default-open-ontology-contract)))
         (eff-ont  (ics-parse-org-ontology-contract stripped base: base-ont)))
    (if (or (fx= (string-length stripped) 0)
            (string-ci=? stripped "NONE")
            (string-ci=? stripped "NONE."))
      (values '() '() '() '() '() '() '() 0)
      (let* ((wrapped (if (let ((ls (string-split stripped #\newline)))
                            (and (pair? ls) (fx> (string-length (string-trim (car ls))) 0)
                                 (char=? (string-ref (string-trim (car ls)) 0) #\*)))
                        stripped
                        (org-apply-edit ""
                          (org-edit-append-section
                            (make-org-section-spec 1 "Org-Babel Eval Frame"
                              properties: '(("ID" . "babel_eval_frame"))
                              body: stripped)))))
             (doc     (with-catch (lambda (_e) #f)
                        (lambda () (org-scan-projection-document wrapped '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))
             (secs    (if doc (ics-extract-org-element-sections-from-scanned doc src-path) '()))
             (bgraph  (and doc
                           (with-catch (lambda (_e) #f)
                             (lambda () (ics-extract-org-babel-graph (list (cons src-path doc)) secs)))))
             (blk-hargs (let ((h (make-hash-table)))
                          (when (and bgraph (ics-org-babel-graph-admitted? bgraph))
                            (for-each (lambda (b)
                                        (hash-put! h (ics-org-babel-block-name b)
                                                   (ics-org-babel-block-header-args b)))
                                      (ics-org-babel-graph-blocks bgraph)))
                          h)))
        (if (or (not doc) (and bgraph (not (ics-org-babel-graph-admitted? bgraph))))
          (values '() '() '() '() '() '() '() 0)
          (let ((facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '()) (diags '()) (n-eval 0)
                (sblocks (or (.ref doc 'src-blocks) '()))
                (bblocks (if (and bgraph (ics-org-babel-graph-admitted? bgraph))
                           (ics-org-babel-graph-blocks bgraph)
                           '())))
            (let lp ((sbs sblocks) (idx 0))
              (when (pair? sbs)
                (let* ((sb    (car sbs))
                       (lang  (or (.ref sb 'language) ""))
                       (body  (or (.ref sb 'raw-body) ""))
                       (bblk  (and (fx< idx (length bblocks)) (list-ref bblocks idx)))
                       (hargs (if bblk
                                (ics-org-babel-block-header-args bblk)
                                (let ((raws (or (.ref sb 'argument-raws) '())))
                                  (map (lambda (r)
                                         (let* ((t (string-trim r))
                                                (sp (let scan ((k 0))
                                                      (cond ((fx>= k (string-length t)) #f)
                                                            ((char=? (string-ref t k) #\space) k)
                                                            (else (scan (fx+ k 1)))))))
                                           (if sp
                                             (cons (let ((k (substring t 0 sp)))
                                                     (if (and (fx> (string-length k) 0) (char=? (string-ref k 0) #\:))
                                                       (substring k 1 (string-length k)) k))
                                                   (string-trim (substring t (fx+ sp 1) (string-length t))))
                                             (cons t ""))))
                                       raws)))))
                  (when (and (string-ci=? lang "gql")
                             (ics-org-babel-block-eval-admitted? hargs))
                    (set! n-eval (fx+ n-eval 1))
                    (for-each
                      (lambda (stmt)
                        (let-values (((lf ld lr lc ldel lq ds)
                                      (ics-org-babel-parse-gql-dml-stmt stmt ts sid
                                        ontology-contract: eff-ont value->key-ht: vht)))
                          (when (pair? lf)   (set! facts  (append facts lf)))
                          (when (pair? ld)   (set! deps   (append deps ld)))
                          (when (pair? lr)   (set! rules  (append rules lr)))
                          (when (pair? lc)   (set! chgs   (append chgs lc)))
                          (when (pair? ldel) (set! dels   (append dels ldel)))
                          (when (pair? lq)   (set! quotes (append quotes lq)))
                          (when (pair? ds)   (set! diags  (append diags ds)))))
                      (ics-org-babel-split-gql-statements body))))
                (lp (cdr sbs) (fx+ idx 1))))
            ;; Native escape-free `orgize` OrgQuoteBlock AST extraction (`#+NAME: <id>` + `#+BEGIN_QUOTE ... #+END_QUOTE`)
            (for-each
              (lambda (qb)
                (let* ((qname (or (.ref qb 'name) ""))
                       (qbody (string-trim (or (.ref qb 'raw-body) ""))))
                  (cond
                    ((and (fx>= (string-length (string-trim qname)) 2)
                          (fx>= (string-length qbody) 4))
                     (set! n-eval (fx+ n-eval 1))
                     (set! quotes (append quotes (list (list (%norm-id qname) qbody ts sid)))))
                    ((fx>= (string-length qbody) 4)
                     (set! diags
                       (append diags
                         (list (make-ics-gql-ast-diagnostic
                                 "ORG-QUOTE-NAME-MISSING" 'semantic-rejected 'missing-quote-name
                                 "Native #+BEGIN_QUOTE block requires an immediately preceding '#+NAME: <topic_id>' line."
                                 (or (.ref qb 'start) 0) 'quote "#+BEGIN_QUOTE"
                                 '("#+NAME: <topic_id>") qbody))))))))
              (or (and (.slot? doc 'quote-blocks) (.ref doc 'quote-blocks)) '()))
            (values facts deps rules chgs dels quotes diags n-eval)))))))

;; ============================================================================
;; 4. Native Org-Babel `#+RESULTS:` Drawer Materializer (`Theorem 128`)
;; ============================================================================

(def (%sanitize-table-cell (s : :string)) => :string
  (let* ((n (string-length s)) (os (open-output-string)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (cond ((char=? ch #\return) (void))
                ((char=? ch #\newline) (display " ; " os))
                ((char=? ch #\|) (display "/" os))
                (else (write-char ch os))))
        (lp (fx+ i 1))))
    (get-output-string os)))

(def (%format-results-table-body (rows : :list)) => :string
  (string-join
    (append
      (list "| status | entity | value | lineage |"
            "|--------+--------+-------+---------|")
      (if (null? rows)
        (list "| OK | - | no-delta | - |")
        (map (lambda (r)
               (string-join
                 (list ""
                       (%sanitize-table-cell (car r))
                       (%sanitize-table-cell (cadr r))
                       (%sanitize-table-cell (caddr r))
                       (%sanitize-table-cell (cadddr r))
                       "")
                 " | "))
             rows)))
    "\n"))

;;; Formats deterministic 4-Stratum DReD + AGM Tombstone outputs strictly via
;;; `:orgize/languages/org/modules/org-edit/func` (`format-org-babel-results`)
;;; (`has-results? = #t` in `org-babel-graph.ss` -> L2 foldable!).
(def (ics-org-babel-render-results-drawer
       (block-name : :string)
       (rows : :list)) => :string
  (string-trim (format-org-babel-results block-name (%format-results-table-body rows))))

(def (%header-arg-ref (header-args : :list) (key : :string))
  (let lp ((hs header-args))
    (cond ((null? hs) #f)
          ((and (pair? (car hs)) (string-ci=? (caar hs) key)) (cdar hs))
          (else (lp (cdr hs))))))

(def (%results-handling-silent? (header-args : :list)) => :boolean
  (let ((rv (%header-arg-ref header-args "results")))
    (and (string? rv)
         (let lp ((ws (string-split (string-downcase rv) #\space)))
           (and (pair? ws)
                (or (member (string-trim (car ws)) '("silent" "none" "discard"))
                    (lp (cdr ws))))))))

(def (%results-handling-table? (header-args : :list)) => :boolean
  (let ((rv (%header-arg-ref header-args "results")))
    (and (string? rv)
         (let lp ((ws (string-split (string-downcase rv) #\space)))
           (and (pair? ws)
                (or (string=? (string-trim (car ws)) "table")
                    (lp (cdr ws))))))))

;;; Convenience wrapper returning `(values scanned section-specs babel-graph)`
;;; for any Org document string via native `org-scan-projection-document` +
;;; `ics-extract-org-element-sections-from-scanned` + `ics-extract-org-babel-graph`.
(def (ics-org-babel-extract-graph-for-org
       (org-doc : :string)
       source-path: (src-path : :string := "babel-eval.org"))
  (let* ((doc  (org-scan-projection-document org-doc '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))
         (secs (ics-extract-org-element-sections-from-scanned doc src-path))
         (bg   (ics-extract-org-babel-graph (list (cons src-path doc)) secs)))
    (values doc secs bg)))

;;; Applies a parser-verified `orgize` AST edit (`org-edit-upsert-babel-results`
;;; via `org-apply-edit`) with `BabelEvalResultPatch` (`Insert` | `Replace` | `Noop`)
;;; semantics — ZERO raw byte-slice or Org-syntax `string-append` splicing!
(def (ics-org-babel-attach-results-to-org
       (org-doc : :string)
       (block-name : :string)
       (rows : :list)) => :string
  (let* ((body-txt (%format-results-table-body rows))
         (doc      (with-catch (lambda (_e) #f)
                     (lambda () (org-scan-projection-document org-doc '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))
         (secs     (if doc (ics-extract-org-element-sections-from-scanned doc "babel-patch.org") '()))
         (bg       (and doc (with-catch (lambda (_e) #f)
                              (lambda () (ics-extract-org-babel-graph (list (cons "babel-patch.org" doc)) secs)))))
         (blk      (and bg (let lp ((bs (ics-org-babel-graph-blocks bg)))
                             (cond ((null? bs) #f)
                                   ((string=? (ics-org-babel-block-name (car bs)) block-name) (car bs))
                                   (else (lp (cdr bs))))))))
    (cond
      ((and blk (%results-handling-silent? (ics-org-babel-block-header-args blk)))
       ;; `BabelEvalResultPatchKind::Noop`
       org-doc)
      ((and blk (%results-handling-table? (ics-org-babel-block-header-args blk)))
       ;; Native drawerless `:results table` `OrgTable` via `upsert-org-babel-table-results`!
       (upsert-org-babel-table-results
         org-doc block-name '("status" "entity" "value" "lineage") rows))
      (blk
       ;; `BabelEvalResultPatchKind::Insert` / `Replace` via parser-verified `orgize` AST edit!
       (with-catch
         (lambda (_e)
           (upsert-org-babel-table-results
             org-doc block-name '("status" "entity" "value" "lineage") rows))
         (lambda ()
           (org-apply-edit org-doc (org-edit-upsert-babel-results block-name body-txt)))))
      (else
       (upsert-org-babel-table-results
         org-doc block-name '("status" "entity" "value" "lineage") rows)))))

;;; Model-Driven Org-Babel `MATCH ... RETURN` Unfold Evaluator (`Theorem 137a`).
;;; Optional `attach-results?: #f` skips premature unbounded table formatting
;;; when the caller (`epistemic-dred-unfold`) packs rows to budget first!
(def (ics-org-babel-eval-gql-match-unfold
       (org-doc : :string)
       (dred-records : :list)
       (tombstone-keys : :list)
       (dep-edges : :list)
       block-name:        (bname : :string := "gql_match_unfold")
       active-tenant:     (tenant : :string := "tenant_primary")
       ontology-contract: (ont-opt : :t := #f)
       attach-results?:   (attach? : :boolean := #t))
  (let* ((base-ont (if (ics-gql-ontology-contract? ont-opt) ont-opt (ics-make-default-open-ontology-contract)))
         (eff-ont  (ics-parse-org-ontology-contract org-doc base: base-ont))
         (doc      (with-catch (lambda (_e) #f)
                     (lambda () (org-scan-projection-document org-doc '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))
         (rows '()) (u-ids '()) (seen-id (make-hash-table))
         (tomb-b 0) (for-b 0) (diags '()))
    (when doc
      (for-each
        (lambda (sb)
          (when (string-ci=? (or (.ref sb 'language) "") "gql")
            (for-each
              (lambda (stmt)
                (let ((tr (string-trim stmt)))
                  (when (fx> (string-length tr) 0)
                    (let ((rec (ics-gql-match-unfold-from-dred
                                 tr dred-records tombstone-keys dep-edges
                                 active-tenant: tenant ontology-contract: eff-ont)))
                      (set! rows   (append rows (ics-gql-match-unfold-receipt-matched-rows rec)))
                      (set! tomb-b (fx+ tomb-b (ics-gql-match-unfold-receipt-tombstoned-filtered rec)))
                      (set! for-b  (fx+ for-b  (ics-gql-match-unfold-receipt-foreign-tenant-denied rec)))
                      (set! diags  (append diags (ics-gql-match-unfold-receipt-diagnostics rec)))
                      (for-each (lambda (id)
                                  (unless (hash-key? seen-id id)
                                    (hash-put! seen-id id #t)
                                    (set! u-ids (cons id u-ids))))
                                (ics-gql-match-unfold-receipt-unfolded-entity-ids rec))))))
              (ics-org-babel-split-gql-statements (or (.ref sb 'raw-body) "")))))
        (or (.ref doc 'src-blocks) '())))
    (let* ((rec     (make-ics-gql-match-unfold-receipt rows (reverse u-ids) tomb-b for-b diags))
           (out-doc (if attach?
                      (ics-org-babel-attach-results-to-org org-doc bname rows)
                      org-doc)))
      (values out-doc rec))))

;;; Bitemporal Causal Change & Premature-Rule Filter (`Theorems 133a, 149b`):
;;; Returns `(values effective-facts active-chg-names)`.
(def (ics-bitemporal-filter-materialized-deltas
       (chron-facts : :list)
       (chgs : :list)
       (rules : :list))
  (let ((distinct-vals-ht (make-hash-table))
        (active-chg-ht    (make-hash-table))
        (active-chgs      '()))
    (for-each
      (lambda (f)
        (let* ((e   (car f))
               (v   (cadr f))
               (cur (hash-ref distinct-vals-ht e '())))
          (unless (let lp ((xs cur))
                    (and (pair? xs)
                         (or (string-ci=? (car xs) v) (lp (cdr xs)))))
            (hash-put! distinct-vals-ht e (cons v cur)))))
      chron-facts)
    ;; Theorem 149b: Identify premature rule-target values `(dst, nv)` so a
    ;; premature `SET dst = nv` emitted before upstream `src` actually changes
    ;; can NEVER activate `changed(dst)` or pollute BEFORE active values!
    (let ((rule-target-vals (make-hash-table)))
      (for-each
        (lambda (r)
          (let ((src (car r)) (dst (cadr r)) (nv (caddr r)))
            (hash-put! rule-target-vals dst
              (cons (cons src nv) (hash-ref rule-target-vals dst '())))))
        rules)
      ;; Law 133a-1 + 149b: `SET` activates `changed(e)` iff `e` has a distinct
      ;; prior value (`length(distinct_vals(e)) >= 2`) OR explicit `old != new`
      ;; witness, AND is NOT merely a premature conditional consequence `(src, nv)`
      ;; whose upstream `src` has not changed!
      (for-each
        (lambda (c)
          (let* ((e     (car c))
                 (nv    (cadr c))
                 (oldv  (if (and (pair? (cddr c)) (string? (caddr c))) (string-trim (caddr c)) ""))
                 (vals  (hash-ref distinct-vals-ht e '()))
                 (has-old-witness?
                  (and (fx> (string-length oldv) 0)
                       (not (string-ci=? oldv nv))))
                 (premature-target?
                  (let lp ((rs (hash-ref rule-target-vals e '())))
                    (and (pair? rs)
                         (or (and (string-ci=? (cdar rs) nv)
                                  (not (hash-key? active-chg-ht (caar rs))))
                             (lp (cdr rs)))))))
            (when (and (or (fx>= (length vals) 2) has-old-witness?)
                       (not premature-target?)
                       (not (hash-key? active-chg-ht e)))
              (hash-put! active-chg-ht e #t)
              (set! active-chgs (cons e active-chgs)))))
        chgs)
      ;; Cross-timestamp bitemporal change activation (`Theorem 149b`):
      (let ((first-by-e (make-hash-table)))
        (for-each
          (lambda (f)
            (let* ((e (car f)) (v (cadr f))
                   (ts (if (and (pair? (cddr f)) (integer? (caddr f))) (caddr f) 0))
                   (prev (hash-ref first-by-e e #f)))
              (if (not prev)
                (hash-put! first-by-e e (cons v ts))
                (let ((premature?
                       (let lp ((rs (hash-ref rule-target-vals e '())))
                         (and (pair? rs) (or (and (string-ci=? (cdar rs) v) (not (hash-key? active-chg-ht (caar rs)))) (lp (cdr rs)))))))
                  (when (and (> ts (cdr prev)) (not (string-ci=? v (car prev))) (not premature?) (not (hash-key? active-chg-ht e)))
                    (hash-put! active-chg-ht e #t)
                    (set! active-chgs (cons e active-chgs)))))))
          chron-facts)))
    ;; Law 133a-2: Block premature conditional consequence `(dst, nv)` while upstream `src` is unchanged.
    (let ((blocked-rule-vals (make-hash-table)))
      (for-each
        (lambda (r)
          (let ((src (car r)) (dst (cadr r)) (nv (caddr r)))
            (unless (hash-key? active-chg-ht src)
              (when (let has-other? ((xs (hash-ref distinct-vals-ht dst '())))
                      (and (pair? xs) (or (not (string-ci=? (car xs) nv)) (has-other? (cdr xs)))))
                (hash-put! blocked-rule-vals dst (cons nv (hash-ref blocked-rule-vals dst '())))))))
        rules)
      (let ((eff-facts
             (filter (lambda (f)
                       (not (let lp ((xs (hash-ref blocked-rule-vals (car f) '())))
                              (and (pair? xs) (or (string-ci=? (car xs) (cadr f)) (lp (cdr xs)))))))
                     chron-facts)))
        (values eff-facts (reverse active-chgs))))))
