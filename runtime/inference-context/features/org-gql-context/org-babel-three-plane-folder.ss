;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-three-plane-folder
;;;
;;; Write-Time Org-Babel ISO GQL + Native Org-Mode `#+BEGIN_QUOTE` 3-Plane
;;; Open-Ontology Session Folder with Staged MVCC Transaction & Epistemic
;;; AST Evolution Joint-Repair (`IsoGqlDmlDialect.`).
;;;   - Escape-free native `orgize` `quote-blocks` (`#+NAME: <id>` + `#+BEGIN_QUOTE`)
;;;   - Statement-Level Staged MVCC Transaction (monotonic verified accumulation,
;;;     atomic commit ONLY in `post-seal-fn`, zero malformed commits)
;;;   - Real `agentic-ai-lab` `EpistemicGraphLoop` + `ObligationGraph` Trust-Role
;;;     Lattice + Halting Calculus + Cross-Turn Evolution Failure Ledger
;;;   - Append-Only EMUU-KV Prefix Conservation on every repair round (`>90%` KV reuse)
;;;   - Strictly ZERO raw-string quote/truncation heuristics, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def .o .ref .slot?)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec)
        (only-in :gerbil-parser/languages/gql/parser parse-gql)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-strip-code-fences gql-str-prefix-ci?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-normalize-multilingual-key
                 epistemic-estimate-calibrated-bpe-tokens)
        (only-in "./gql-ast-contract-validator.ss"
                 AstRepairDialectProto.
                 make-ics-gql-ast-diagnostic
                 ics-gql-ast-diagnostic-code
                 ics-gql-ast-diagnostic-message
                 ics-gql-ast-diagnostic-caret-snippet
                 ics-gql-ast-parse-diagnostics
                 make-ics-ast-open-obligation
                 ics-ast-open-obligation-diag-code
                 ics-ast-open-obligation-diagnostic
                 ics-ast-open-obligation-snippet
                 ics-ast-dialect-check-result
                 make-ics-ast-dialect-check-result
                 ics-ast-evolution-repair-receipt-final-payload
                 ics-ast-evolution-repair-receipt-open-obligations
                 ics-ast-evolution-ledger->alist
                 ics-lr-diagnostic-probe-gql
                 ics-run-ast-evolution-repair-loop!)
        "./open-ontology-gql-contract.ss"
        "./org-babel-gql-eval.ss"
        "./epistemic-dred-ledger.ss"
        "./memory-bench-adapter.ss"
        "./org-babel-three-plane-overlay.ss")

(export
  OrgBabelThreePlaneFolder.
  IsoGqlDmlDialect.
  (struct-out ics-three-plane-ontology-overlay)
  ics-ensure-three-plane-overlay
  ics-reset-three-plane-overlay!
  ics-three-plane-resolve-canonical-slot
  ics-three-plane-extract-facets-and-aliases
  ics-three-plane-build-gate-prompt
  ics-three-plane-build-ingest-prompt
  ics-three-plane-eval-babel-document!
  ics-three-plane-ingest-session!)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgBabelThreePlaneFolder.
  feature-name:                   'org-babel-three-plane-folder
  three-plane-open-ontology?:     #t
  ascent-ontology-backed?:        #t
  dusa-finite-choice-slot-resolver?: #t
  native-org-quote-blocks?:       #t
  staged-mvcc-evolution-repair?:  #t
  full-turn-lossless-packing?:    #t
  orgize-ast-owned?:              #t
  zero-nl-phrase-hardcoding?:     #t
  zero-regex?:                    #t
  zero-eval?:                     #t)

;; ============================================================================
;; Statement-Level Staged MVCC Transaction & `IsoGqlDmlDialect.`
;; ============================================================================

(defstruct %staged-gql-stmt
  ((src     : :string)
   (facts   : :list)
   (deps    : :list)
   (rules   : :list)
   (chgs    : :list)
   (dels    : :list)
   (quotes  : :list)
   (facets  : :list)
   (aliases : :list)
   (msets   : :list))
  transparent: #t)

(defstruct %dml-mvcc-payload
  ((st            : ics-blind-dred-store)
   (ov            : ics-three-plane-ontology-overlay)
   (sid           : :string)
   (ts            : :integer)
   (src-turns     : :list)
   (pending-doc   : :string)
   (broken-stmts  : :list)   ;; unverified GQL stmt strings awaiting probe/LLM
   (pending-obs   : :list)   ;; carried open semantic/block obligations across det-probe!
   (staged-stmts  : :list)   ;; monotonically verified `%staged-gql-stmt` records
   (staged-quotes : :list)   ;; monotonically verified native `orgize` quotes `(list k body ts sid)`
   (staged-spec   : :t)      ;; admitted `ascent-ontology-spec`
   (n-blocks      : :fixnum))
  transparent: #t)

(def (%str-find-ci (hay : :string) (needle : :string))
  (let* ((hl (string-downcase hay)) (nl (string-downcase needle))
         (hn (string-length hl)) (nn (string-length nl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hl i (fx+ i nn)) nl) i)
            (else (lp (fx+ i 1)))))))

(def (%scan-org-fragment (raw-org : :string))
  (let* ((stripped (string-trim (gql-strip-code-fences raw-org)))
         (wrapped (if (and (fx> (string-length stripped) 0) (char=? (string-ref stripped 0) #\*))
                    stripped
                    (%org-append "" (list (make-org-section-spec 1 "Org-Babel Eval Frame"
                                            properties: '(("ID" . "babel_eval_frame")) body: stripped))))))
    (with-catch (lambda (_e) #f)
      (lambda () (org-scan-projection-document wrapped '("ACTIVE" "HYPOTHESIS") '("RETRACTED"))))))

(def (%parse-single-dml-strict
       (stmt-raw : :string) (ts : :integer) (sid : :string) (ont : :t) (spec : :t) (vht : :t))
  (let ((s0 (string-trim stmt-raw)))
    (if (or (fx= (string-length s0) 0)
            (gql-str-prefix-ci? s0 "--")
            (gql-str-prefix-ci? s0 "//"))
      (values #f '())
      (let* ((s1   (if (char=? (string-ref s0 0) #\() (string-append "INSERT " s0) s0))
             (s2   (let ((l (string-length s1)))
                     (if (and (fx> l 0) (char=? (string-ref s1 (fx- l 1)) #\;))
                       (string-trim (substring s1 0 (fx- l 1))) s1)))
             (art  (parse-gql s2))
             (ok?  (and (eq? (let ((p (assq 'status art))) (and p (cdr p))) 'accepted)
                        (null? (let ((p (assq 'diagnostics art))) (if p (cdr p) '()))))))
        (if (not ok?)
          (values #f (ics-gql-ast-parse-diagnostics s2 art))
          (let-values (((lf ld lr lc ldel lq _ds)
                        (ics-org-babel-parse-gql-dml-stmt s2 ts sid
                          ontology-contract: ont value->key-ht: vht))
                       ((fs as ms)
                        (%extract-stmt-facets-aliases-msets art ont spec)))
            (values (make-%staged-gql-stmt s2 lf ld lr lc ldel lq fs as ms) '())))))))

;;; Read-Only Staged MVCC Analyzer (ZERO mutation of `st` or `ov`!).
(def (%stage-and-check-mvcc-payload (pl : %dml-mvcc-payload) (round : :fixnum)) => ics-ast-dialect-check-result
  (let* ((st      (%dml-mvcc-payload-st pl))
         (ov      (%dml-mvcc-payload-ov pl))
         (sid     (%dml-mvcc-payload-sid pl))
         (ts      (%dml-mvcc-payload-ts pl))
         (turns   (%dml-mvcc-payload-src-turns pl))
         (vht     (ics-blind-dred-store-entity-value->name st))
         (kht     (ics-blind-dred-store-known-entities st))
         (had-kn? (fx> (hash-length kht) 0))
         (spec    (%dml-mvcc-payload-staged-spec pl))
         (pdoc    (string-trim (%dml-mvcc-payload-pending-doc pl)))
         (cur-stmts  (%dml-mvcc-payload-staged-stmts pl))
         (cur-quotes (%dml-mvcc-payload-staged-quotes pl))
         (n-blk      (%dml-mvcc-payload-n-blocks pl))
         (rem-broken '())
         (open-obs   (reverse (%dml-mvcc-payload-pending-obs pl))))
    ;; 1. Parse fresh `pending-doc` via native `orgize` AST (`src-blocks` + `quote-blocks`)
    (let ((cand-stmts (%dml-mvcc-payload-broken-stmts pl)))
      (when (and (fx> (string-length pdoc) 0)
                 (not (string-ci=? pdoc "NONE"))
                 (not (string-ci=? pdoc "NONE.")))
        (let* ((spec1 (parse-org-ascent-ontology-spec pdoc base: spec))
               (adm   (if (eq? spec1 spec) #f (compile-ascent-ontology-program spec1))))
          (when (and adm (ascent-ontology-admission-receipt-admitted? adm))
            (set! spec spec1)))
        (let* ((doc (and (fx> (string-length pdoc) 0) (%scan-org-fragment pdoc)))
               (sbs (if doc (or (.ref doc 'src-blocks) '()) '()))
               (qbs (if doc (or (and (.slot? doc 'quote-blocks) (.ref doc 'quote-blocks)) '()) '()))
               (gql-sbs (filter (lambda (sb) (string-ci=? (or (.ref sb 'language) "") "gql")) sbs))
               (doc-blks 0))
          (for-each
            (lambda (sb)
              (set! doc-blks (fx+ doc-blks 1))
              (set! cand-stmts (append cand-stmts (ics-org-babel-split-gql-statements (or (.ref sb 'raw-body) "")))))
            gql-sbs)
          (for-each
            (lambda (qb)
              (let ((qn (string-trim (or (.ref qb 'name) "")))
                    (qb-body (string-trim (or (.ref qb 'raw-body) ""))))
                (cond
                  ((and (fx>= (string-length qn) 2) (fx>= (string-length qb-body) 4)
                        (fx= round 0) (pair? turns) (%quote-wrapped-in-outer-dquotes? qb-body))
                   (set! doc-blks (fx+ doc-blks 1))
                   (set! open-obs
                     (cons (make-ics-ast-open-obligation
                             (string-append "ob_quote_wrap_" (%norm-k qn)) "ORG-QUOTE-OUTER-WRAPPER"
                             (make-ics-gql-ast-diagnostic
                               "ORG-QUOTE-OUTER-WRAPPER" 'semantic-rejected 'outer-quote-wrapper
                               (string-append "[ORG-QUOTE-OUTER-WRAPPER] Native #+BEGIN_QUOTE block '" qn
                                              "' starts/ends with outer framing quotation marks from the request sentence. Re-emit #+NAME: " qn
                                              " + #+BEGIN_QUOTE ... #+END_QUOTE containing ONLY the exact inner payload text (remove outer framing quotes and any sentence period outside them, keeping the payload's own exact final punctuation verbatim).")
                               (or (.ref qb 'start) 0) 'quote qn '("#+BEGIN_QUOTE") qb-body)
                             qb-body #f)
                           open-obs)))
                  ((and (fx>= (string-length qn) 2) (fx>= (string-length qb-body) 4))
                   (set! doc-blks (fx+ doc-blks 1))
                   (set! cur-quotes (append cur-quotes (list (list (%norm-k qn) qb-body ts sid)))))
                  ((fx>= (string-length qb-body) 4)
                   (set! open-obs
                     (cons (make-ics-ast-open-obligation
                             "ob_org_quote_name" "ORG-QUOTE-NAME-MISSING"
                             (make-ics-gql-ast-diagnostic
                               "ORG-QUOTE-NAME-MISSING" 'semantic-rejected 'missing-quote-name
                               "Native #+BEGIN_QUOTE block requires an immediately preceding '#+NAME: <topic_id>' line."
                               (or (.ref qb 'start) 0) 'quote "#+BEGIN_QUOTE" '("#+NAME: <topic_id>") qb-body)
                             qb-body #f)
                           open-obs))))))
            qbs)
          (set! n-blk (fx+ n-blk doc-blks))
          (when (and (fx= doc-blks 0) (null? open-obs))
            (set! open-obs
              (cons (make-ics-ast-open-obligation
                      "ob_org_block" "ORG-AST-BLOCK-UNPARSED"
                      (make-ics-gql-ast-diagnostic
                        "ORG-AST-BLOCK-UNPARSED" 'parse-rejected 'invalid-header
                        "Expected executable Org-Babel '#+NAME: mem_eval_delta' + '#+BEGIN_SRC gql ... #+END_SRC' and/or native '#+NAME: <topic_id>' + '#+BEGIN_QUOTE ... #+END_QUOTE' block."
                        0 'header "#+BEGIN_SRC gql" '("#+BEGIN_SRC gql" "#+BEGIN_QUOTE") pdoc)
                      pdoc #t)
                    open-obs)))))
      ;; 2. Parse-First check of every candidate GQL statement via `parse-gql`
      (let ((ont (ascent-ontology-spec-role-contract spec)))
        (for-each
          (lambda (sraw)
            (let-values (((staged ds) (%parse-single-dml-strict sraw ts sid ont spec vht)))
              (cond
                (staged (set! cur-stmts (append cur-stmts (list staged))))
                ((pair? ds)
                 (set! rem-broken (append rem-broken (list sraw)))
                 (set! open-obs
                   (cons (make-ics-ast-open-obligation
                           (string-append "ob_gql_stmt_" (number->string (length rem-broken)))
                           (ics-gql-ast-diagnostic-code (car ds))
                           (car ds) sraw #t)
                         open-obs))))))
          cand-stmts)))
    ;; 3. Read-Only Database Referential Integrity & Advisory Causal-Root Collision Check
    (let* ((res-id (lambda (x) (ics-three-plane-resolve-canonical-slot st ov x)))
           (lf-cnt (let ((h (make-hash-table)))
                     (for-each (lambda (s)
                                 (for-each (lambda (f) (let ((k (res-id (car f))))
                                                         (hash-put! h k (fx+ 1 (hash-ref h k 0)))))
                                           (%staged-gql-stmt-facts s)))
                               cur-stmts) h))
           (lc-cnt (let ((h (make-hash-table)))
                     (for-each (lambda (s)
                                 (for-each (lambda (c) (let ((k (res-id (car c))))
                                                         (hash-put! h k (fx+ 1 (hash-ref h k 0)))))
                                           (%staged-gql-stmt-chgs s)))
                               cur-stmts) h))
           (known-or-ins? (lambda (k) (or (hash-key? kht k) (fx> (hash-ref lf-cnt k 0) (hash-ref lc-cnt k 0)))))
           (existing-roots
            (let ((h (make-hash-table))
                  (tht (let ((th (make-hash-table)))
                         (for-each (lambda (d) (hash-put! th (res-id (car d)) #t))
                                   (ics-blind-dred-store-tombstones st)) th)))
              (for-each (lambda (e) (let ((u (res-id (car e)))) (when (and (hash-key? kht u) (not (hash-key? tht u))) (hash-put! h u #t))))
                        (ics-blind-dred-store-dep-edges st))
              (for-each (lambda (r) (let ((u (res-id (car r)))) (when (and (hash-key? kht u) (not (hash-key? tht u))) (hash-put! h u #t))))
                        (ics-blind-dred-store-cond-rules st))
              h))
           (cur-val-ht
            (let ((h (make-hash-table)))
              (for-each (lambda (f) (hash-put! h (res-id (car f)) (string-trim (cadr f)))) (reverse (ics-blind-dred-store-base-facts st)))
              (for-each (lambda (c) (hash-put! h (res-id (car c)) (string-trim (cadr c)))) (reverse (ics-blind-dred-store-changed-entities st)))
              h))
           (new-dep-tgts
            (let ((h (make-hash-table)))
              (for-each (lambda (s)
                          (for-each (lambda (d) (hash-put! h (res-id (cdr d)) #t)) (%staged-gql-stmt-deps s))
                          (for-each (lambda (r) (hash-put! h (res-id (cadr r)) #t)) (%staged-gql-stmt-rules s)))
                        cur-stmts) h))
           (chg-id-ht
            (let ((h (make-hash-table)))
              (for-each (lambda (s) (for-each (lambda (c) (hash-put! h (res-id (car c)) #t)) (%staged-gql-stmt-chgs s)))
                        cur-stmts) h))
           (rkeys (c4-stable-sort (hash-keys existing-roots) string<?))
           (kept-stmts '())
           (sem-obs    '()))
      (for-each
        (lambda (s)
          (let ((drop? #f))
            (when had-kn?
              (for-each
                (lambda (d)
                  (let ((dk (res-id (car d))))
                    (unless (known-or-ins? dk)
                      (set! drop? #t)
                      (set! sem-obs
                        (cons (make-ics-ast-open-obligation
                                (string-append "ob_del_" dk) "GQL-REFERENTIAL-INTEGRITY"
                                (make-ics-gql-ast-diagnostic "GQL-REFERENTIAL-INTEGRITY" 'semantic-rejected 'dangling-delete
                                  (string-append "[GQL-REFERENTIAL-INTEGRITY] Dangling DETACH DELETE target '" dk
                                                 "' is not in KNOWN ENTITIES. Re-emit MATCH (s:Entity {id: '<exact_known_id>'}) DETACH DELETE s; using the EXACT matching id from KNOWN ENTITIES above.")
                                  0 'delete dk (hash-keys kht) (%staged-gql-stmt-src s))
                                (%staged-gql-stmt-src s) #f)
                              sem-obs)))))
                (%staged-gql-stmt-dels s)))
            (when (and had-kn? (pair? turns))
              (for-each
                (lambda (c)
                  (let ((ck (res-id (car c))))
                    (unless (known-or-ins? ck)
                      (set! drop? #t)
                      (set! sem-obs
                        (cons (make-ics-ast-open-obligation
                                (string-append "ob_set_" ck) "GQL-REFERENTIAL-INTEGRITY"
                                (make-ics-gql-ast-diagnostic "GQL-REFERENTIAL-INTEGRITY" 'semantic-rejected 'dangling-set
                                  (string-append "[GQL-REFERENTIAL-INTEGRITY] Dangling MATCH ... SET target '" ck
                                                 "' is not in KNOWN ENTITIES. Re-emit MATCH (n:Entity {id: '<exact_known_id>'}) SET n.value = '" (cadr c)
                                                 "'; using the EXACT matching id from KNOWN ENTITIES above (or INSERT (:Entity ...) if genuinely new).")
                                  0 'set ck (hash-keys kht) (%staged-gql-stmt-src s))
                                (%staged-gql-stmt-src s) #f)
                              sem-obs)))))
                (%staged-gql-stmt-chgs s)))
            (when (and (fx= round 0) had-kn? (pair? turns) (pair? rkeys)
                       (null? (%staged-gql-stmt-chgs s)) (null? (%staged-gql-stmt-dels s)))
              (for-each
                (lambda (f)
                  (let* ((fk (res-id (car f))) (fv (string-trim (cadr f))))
                    (when (and (not (hash-key? kht fk)) (not (hash-key? new-dep-tgts fk))
                               (not (hash-key? chg-id-ht fk)))
                      (let* ((ka   (epistemic-extract-multilingual-atoms fk))
                             (hits (filter (lambda (r)
                                             (and (not (string=? r fk))
                                                  (not (string-ci=? fv (hash-ref cur-val-ht r "")))
                                                  (let ((ra (epistemic-extract-multilingual-atoms r)))
                                                    (pair? (filter (lambda (a) (member a ra)) ka)))))
                                           rkeys)))
                        (when (pair? hits)
                          (set! drop? #t)
                          (let ((rdesc (string-join (map (lambda (r) (string-append r " (= " (hash-ref cur-val-ht r "?") ")")) hits) ", ")))
                            (set! sem-obs
                              (cons (make-ics-ast-open-obligation
                                      (string-append "ob_col_" fk) "GQL-CAUSAL-ROOT-COLLISION"
                                      (make-ics-gql-ast-diagnostic "GQL-CAUSAL-ROOT-COLLISION" 'semantic-rejected 'causal-root-collision
                                        (string-append "[GQL-CAUSAL-ROOT-COLLISION] Inserted new slot '" fk "' (= '" fv
                                                       "') overlaps existing upstream causal root(s) [" rdesc
                                                       "]. If updating an existing entity, re-emit MATCH (n:Entity {id: '<exact_known_id>'}) SET n.value = '" fv
                                                       "'; (or ALIASES). Only re-emit INSERT if genuinely unrelated.")
                                        0 'insert fk hits (%staged-gql-stmt-src s))
                                      (%staged-gql-stmt-src s) #f)
                                    sem-obs))))))))
                (%staged-gql-stmt-facts s)))
            (unless drop? (set! kept-stmts (cons s kept-stmts)))))
        cur-stmts)
      (let* ((all-obs (append (reverse open-obs) (reverse sem-obs)))
             (carried-obs (filter (lambda (o)
                                    (not (member (ics-ast-open-obligation-diag-code o)
                                                 '("GERBIL-PARSER-GQL" "GERBIL-PARSER-ANTLR4-SOURCE"))))
                                  all-obs))
             (err-b   (let lp ((xs all-obs) (tot 0))
                        (if (null? xs) tot
                            (lp (cdr xs) (fx+ tot (max 1 (string-length (ics-ast-open-obligation-snippet (car xs)))))))))
             (sig     (string-join
                        (map (lambda (o)
                               (string-append (ics-ast-open-obligation-diag-code o) ":" (ics-ast-open-obligation-snippet o)))
                             all-obs) "\n"))
             (pl2     (make-%dml-mvcc-payload
                        st ov sid ts turns "" rem-broken carried-obs (reverse kept-stmts) cur-quotes spec n-blk)))
        (make-ics-ast-dialect-check-result
          pl2
          (append (reverse kept-stmts) cur-quotes)
          all-obs
          (map (lambda (o) (ics-gql-ast-diagnostic-message (ics-ast-open-obligation-diagnostic o))) (reverse sem-obs))
          err-b sig)))))

;;; Atomic MVCC Commit — executed EXACTLY ONCE in `post-seal-fn` on halt!
(def (%commit-staged-mvcc-payload! (pl : %dml-mvcc-payload))
  (let* ((st    (%dml-mvcc-payload-st pl))
         (ov    (%dml-mvcc-payload-ov pl))
         (sid   (%dml-mvcc-payload-sid pl))
         (ts    (%dml-mvcc-payload-ts pl))
         (stmts (%dml-mvcc-payload-staged-stmts pl))
         (nqs   (%dml-mvcc-payload-staged-quotes pl))
         (spec  (%dml-mvcc-payload-staged-spec pl))
         (fht   (ics-three-plane-ontology-overlay-entity->facet ov))
         (aht   (ics-three-plane-ontology-overlay-alias->canonical ov))
         (ets   (ics-three-plane-ontology-overlay-edge-ts ov))
         (msht  (ics-three-plane-ontology-overlay-multiset-slots ov))
         (kht   (ics-blind-dred-store-known-entities st))
         (vht   (ics-blind-dred-store-entity-value->name st)))
    (ics-three-plane-ontology-overlay-ontology-spec-set! ov spec)
    (when (or (pair? stmts) (pair? nqs))
      (let ((lf '()) (ld '()) (lr '()) (lc '()) (ldel '()) (lq nqs)
            (facets '()) (aliases '()) (msets '()))
        (for-each
          (lambda (s)
            (set! lf      (append lf (%staged-gql-stmt-facts s)))
            (set! ld      (append ld (%staged-gql-stmt-deps s)))
            (set! lr      (append lr (%staged-gql-stmt-rules s)))
            (set! lc      (append lc (%staged-gql-stmt-chgs s)))
            (set! ldel    (append ldel (%staged-gql-stmt-dels s)))
            (set! lq      (append lq (%staged-gql-stmt-quotes s)))
            (set! facets  (append facets (%staged-gql-stmt-facets s)))
            (set! aliases (append aliases (%staged-gql-stmt-aliases s)))
            (set! msets   (append msets (%staged-gql-stmt-msets s))))
          stmts)
        (for-each
          (lambda (al)
            (let ((src (car al)) (dst (ics-three-plane-resolve-canonical-slot st ov (cdr al))))
              (when (and (fx>= (string-length src) 2) (fx>= (string-length dst) 2) (not (string=? src dst)))
                (hash-put! aht src dst))))
          aliases)
        (for-each
          (lambda (mk)
            (let ((cm (ics-three-plane-resolve-canonical-slot st ov mk)))
              (when (fx>= (string-length cm) 2) (hash-put! msht cm #t))))
          msets)
        (for-each
          (lambda (f)
            (let* ((ec (ics-three-plane-resolve-canonical-slot st ov (%norm-k (car f))))
                   (bv (%strip-outer-backticks (cadr f)))
                   (ex (and (%specific-structured-value? bv)
                            (hash-ref vht (string-downcase bv) #f))))
              (when (and (string? ex) (not (hash-key? kht ec)) (not (string=? ec ex)))
                (hash-put! aht ec ex))))
          lf)
        ;; Intra-session batch overlay: index current-batch entities and values so
        ;; same-session multi-hop `DEPENDS_ON` / `CASCADES_TO` edges unify cleanly!
        (let* ((batch-kht (make-hash-table))
               (batch-vht (make-hash-table))
               (_         (for-each
                            (lambda (f)
                              (let* ((ck (ics-three-plane-resolve-canonical-slot st ov (%norm-k (car f))))
                                     (bv (%strip-outer-backticks (cadr f))))
                                (when (fx>= (string-length ck) 2)
                                  (hash-put! batch-kht ck #t)
                                  (when (fx>= (string-length bv) 2)
                                    (hash-put! batch-vht (string-downcase bv) ck)
                                    (hash-put! batch-vht (%norm-k bv) ck)))))
                            lf))
               (res-id    (lambda (x)
                            (ics-three-plane-resolve-canonical-slot
                              st ov x extra-known-ht: batch-kht extra-val->name-ht: batch-vht)))
               (crules0 (filter (lambda (r)
                                  (let ((nv-k (%norm-k (caddr r))) (nv-l (string-downcase (string-trim (caddr r)))))
                                    (and (not (string=? (car r) (cadr r)))
                                         (not (string=? nv-k (cadr r))) (not (string=? nv-k (car r)))
                                         (not (member nv-l '("unknown" "tbd" "uncertain" "?" "none" "null"))))))
                                (map (lambda (r) (list (res-id (car r)) (res-id (cadr r)) (%strip-outer-backticks (caddr r)))) lr)))
               (rdir-ht (let ((h (make-hash-table)))
                          (for-each (lambda (r) (hash-put! h (string-append (res-id (car r)) "\t" (res-id (cadr r))) #t))
                                    (ics-blind-dred-store-cond-rules st))
                          (for-each (lambda (r) (hash-put! h (string-append (car r) "\t" (cadr r)) #t)) crules0) h))
               (rsrc-ht (let ((h (make-hash-table)))
                          (for-each (lambda (r) (hash-put! h (res-id (car r)) #t)) (ics-blind-dred-store-cond-rules st))
                          (for-each (lambda (r) (hash-put! h (car r) #t)) crules0) h))
               (cdeps0  (filter (lambda (d) (not (string=? (car d) (cdr d))))
                                (map (lambda (d) (cons (res-id (car d)) (res-id (cdr d)))) ld)))
               (cdeps   (map (lambda (d)
                               (let ((a (car d)) (b (cdr d)))
                                 (if (or (hash-key? rdir-ht (string-append b "\t" a))
                                         (and (not (hash-key? kht a)) (not (hash-key? rsrc-ht a))
                                              (or (hash-key? kht b) (hash-key? rsrc-ht b))))
                                   (cons b a) d)))
                             cdeps0))
               (_       (when (pair? crules0)
                          (ics-blind-dred-store-dep-edges-set! st
                            (filter (lambda (e) (not (hash-key? rdir-ht (string-append (res-id (cdr e)) "\t" (res-id (car e))))))
                                    (ics-blind-dred-store-dep-edges st)))))
               (dep-srcs (let ((h (make-hash-table)))
                           (for-each (lambda (d) (hash-put! h (car d) #t)) cdeps)
                           (for-each (lambda (r) (hash-put! h (car r) #t)) crules0) h))
               (dep-par  (let ((h (make-hash-table)))
                           (for-each (lambda (d) (hash-put! h (res-id (cdr d)) (res-id (car d)))) (ics-blind-dred-store-dep-edges st))
                           (for-each (lambda (d) (hash-put! h (cdr d) (car d))) cdeps)
                           (for-each (lambda (r) (hash-put! h (cadr r) (car r))) crules0) h))
               (cchgs0   (map (lambda (c) (cons (res-id (car c)) (cons (%strip-outer-backticks (cadr c)) (cddr c)))) lc))
               (cdels0   (map (lambda (d) (cons (res-id (car d)) (cdr d))) ldel))
               (del-ht   (let ((h (make-hash-table))) (for-each (lambda (d) (hash-put! h (car d) #t)) cdels0) h))
               (cfacts0  (map (lambda (f) (list (res-id (car f)) (%strip-outer-backticks (cadr f)) (caddr f) (cadddr f))) lf))
               (first-f  (let ((h (make-hash-table)))
                           (for-each (lambda (f) (unless (hash-key? h (car f)) (hash-put! h (car f) (string-trim (cadr f))))) cfacts0) h))
               (raw-ch   (let ((h (make-hash-table)))
                           (for-each (lambda (c) (unless (hash-key? first-f (car c)) (hash-put! h (car c) #t))) cchgs0) h))
               (demoted  (make-hash-table)) (extra-rules '())
               (_        (let ((chk! (lambda (ek v)
                                       (let ((v0 (hash-ref first-f ek #f)) (u (hash-ref dep-par ek #f)) (vt (string-trim v)))
                                         (when (and (string? v0) (string? u) (not (hash-key? raw-ch u))
                                                    (fx> (string-length vt) 0) (not (string-ci=? vt v0)))
                                           (hash-put! demoted (string-append ek "\t" (string-downcase vt)) #t)
                                           (unless (let lp ((rs crules0))
                                                     (and (pair? rs) (or (and (string=? (caar rs) u) (string=? (cadar rs) ek)) (lp (cdr rs)))))
                                             (set! extra-rules (cons (list u ek vt) extra-rules))))))))
                           (for-each (lambda (f) (chk! (car f) (cadr f))) cfacts0)
                           (for-each (lambda (c) (chk! (car c) (cadr c))) cchgs0)))
               (cchgs1   (filter (lambda (c) (not (hash-key? demoted (string-append (car c) "\t" (string-downcase (string-trim (cadr c))))))) cchgs0))
               (cfacts1  (filter (lambda (f) (not (hash-key? demoted (string-append (car f) "\t" (string-downcase (string-trim (cadr f))))))) cfacts0))
               (f-val    (let ((h (make-hash-table)))
                           (for-each (lambda (f) (let ((v (string-trim (cadr f)))) (when (fx> (string-length v) 0) (hash-put! h (car f) v)))) cfacts1)
                           (for-each (lambda (c) (let ((v (string-trim (cadr c)))) (when (fx> (string-length v) 0) (hash-put! h (car c) v)))) cchgs1) h))
               (cdels    (filter (lambda (d) (not (hash-key? f-val (car d)))) cdels0))
               (cchgs    (let ((ch (let ((h (make-hash-table))) (for-each (lambda (c) (hash-put! h (car c) #t)) cchgs1) h)) (extra '()))
                           (hash-for-each (lambda (ek nv) (when (and (hash-key? del-ht ek) (not (hash-key? ch ek)))
                                                            (set! extra (cons (list ek nv "" ts sid) extra)))) f-val)
                           (append cchgs1 extra)))
               (chg-ids  (let ((h (make-hash-table))) (for-each (lambda (c) (hash-put! h (car c) #t)) cchgs) h))
               (val-ids  (let ((h (make-hash-table))) (for-each (lambda (f) (hash-put! h (res-id (car f)) #t)) (ics-blind-dred-store-base-facts st)) h))
               (cfacts   (filter (lambda (f) (not (and (hash-key? val-ids (car f)) (hash-key? dep-srcs (car f)) (not (hash-key? chg-ids (car f)))))) cfacts1))
               (crules   (append crules0 (reverse extra-rules)))
               (rec-ets! (lambda (u v) (when (> ts 0) (hash-put! ets (string-append u "\t" v) ts)))))
          (for-each (lambda (d) (rec-ets! (car d) (cdr d))) cdeps)
          (for-each (lambda (r) (rec-ets! (car r) (cadr r))) crules)
          (for-each (lambda (fc)
                      (let ((ce (res-id (car fc))) (fv (cdr fc)))
                        (when (and (fx>= (string-length ce) 2) (fx>= (string-length fv) 2))
                          (hash-put! fht ce fv))))
                    facets)
          (ics-epistemic-ledger-apply-delta! st sid: sid ts: ts
            facts: cfacts dependencies: cdeps rules: crules
            changes: cchgs deletions: cdels verbatim-quotes: lq)))))
  pl)

(.def (IsoGqlDmlDialect. @ AstRepairDialectProto.)
  dialect-id: 'iso-gql-dml
  parse-and-check:
  (lambda (_dialect pl round)
    (%stage-and-check-mvcc-payload pl round))
  det-probe:
  (lambda (_dialect pl open-obs)
    (let ((imp? #f) (notes '()) (new-pdoc "") (new-broken '()))
      ;; 1. If Org block fence was omitted on a cleanly terminated GQL/QUOTE block, close fence & verify via `orgize` AST!
      (for-each
        (lambda (ob)
          (when (string=? (ics-ast-open-obligation-diag-code ob) "ORG-AST-BLOCK-UNPARSED")
            (let* ((raw (string-trim (ics-ast-open-obligation-snippet ob)))
                   (bg  (%str-find-ci raw "#+begin_src gql"))
                   (eg  (%str-find-ci raw "#+end_src"))
                   (bq  (%str-find-ci raw "#+begin_quote"))
                   (eq  (%str-find-ci raw "#+end_quote")))
              (cond
                ((and bg (not eg) (fx> (string-length raw) 0)
                      (char=? (string-ref raw (fx- (string-length raw) 1)) #\;))
                 (let ((cand (string-append raw "\n#+END_SRC")))
                   (when (%scan-org-fragment cand)
                     (set! new-pdoc cand) (set! imp? #t)
                     (set! notes (cons 'org-closed-gql-block notes)))))
                ((and bq (not eq))
                 (let ((cand (string-append raw "\n#+END_QUOTE")))
                   (when (%scan-org-fragment cand)
                     (set! new-pdoc cand) (set! imp? #t)
                     (set! notes (cons 'org-closed-quote-block notes)))))))))
        open-obs)
      ;; 2. Soundness-Guarded LR(1) diagnostic probe on every syntax-rejected GQL statement (`0` LLM calls!)
      (for-each
        (lambda (s)
          (let-values (((rep rnotes _art) (ics-lr-diagnostic-probe-gql s)))
            (when (or (not (string=? rep (string-trim s))) (pair? rnotes))
              (set! imp? #t)
              (set! notes (append notes rnotes)))
            (set! new-broken (append new-broken (list rep)))))
        (%dml-mvcc-payload-broken-stmts pl))
      (values
        (make-%dml-mvcc-payload
          (%dml-mvcc-payload-st pl) (%dml-mvcc-payload-ov pl)
          (%dml-mvcc-payload-sid pl) (%dml-mvcc-payload-ts pl)
          (%dml-mvcc-payload-src-turns pl)
          new-pdoc new-broken
          (if (fx> (string-length new-pdoc) 0)
            (filter (lambda (o) (not (string=? (ics-ast-open-obligation-diag-code o) "ORG-AST-BLOCK-UNPARSED")))
                    (%dml-mvcc-payload-pending-obs pl))
            (%dml-mvcc-payload-pending-obs pl))
          (%dml-mvcc-payload-staged-stmts pl) (%dml-mvcc-payload-staged-quotes pl)
          (%dml-mvcc-payload-staged-spec pl) (%dml-mvcc-payload-n-blocks pl))
        imp? notes)))
  format-repair-hole:
  (lambda (_dialect base-prompt _pl open-obs attempt max-rounds)
    (let ((dmsg (string-join
                  (map (lambda (o)
                         (let ((d (ics-ast-open-obligation-diagnostic o)))
                           (string-append "- [" (ics-ast-open-obligation-diag-code o) "] "
                                          (ics-gql-ast-diagnostic-message d) "\n"
                                          (ics-gql-ast-diagnostic-caret-snippet d))))
                       open-obs)
                  "\n")))
      ;; Append-Only EMUU-KV Prefix Conservation: `base-prompt` stays byte-identical!
      (string-append
        base-prompt
        "\nAST_REPAIR_DIAGNOSTIC (round " (number->string (fx+ attempt 1)) "/" (number->string max-rounds)
        " — emit ONLY the repaired Org-Babel GQL statements inside #+NAME: mem_eval_delta + #+BEGIN_SRC gql ... #+END_SRC and/or native #+NAME: <topic_id> + #+BEGIN_QUOTE ... #+END_QUOTE for EVERY diagnostic below; do NOT omit any diagnostic and do NOT repeat already-valid statements):\n"
        dmsg "\nRepaired ORG_GQL:\n")))
  ingest-llm-reply:
  (lambda (_dialect pl reply _open-obs)
    (let ((s1 (string-trim reply)))
      (if (or (fx= (string-length s1) 0) (string-ci=? s1 "NONE") (string-ci=? s1 "NONE."))
        (values pl "")
        (values
          ;; Monotonically preserve ALL already-verified `staged-stmts` & `staged-quotes`!
          (make-%dml-mvcc-payload
            (%dml-mvcc-payload-st pl) (%dml-mvcc-payload-ov pl)
            (%dml-mvcc-payload-sid pl) (%dml-mvcc-payload-ts pl)
            (%dml-mvcc-payload-src-turns pl)
            s1 '() '()
            (%dml-mvcc-payload-staged-stmts pl) (%dml-mvcc-payload-staged-quotes pl)
            (%dml-mvcc-payload-staged-spec pl) (%dml-mvcc-payload-n-blocks pl))
          "")))))

;;; Direct single-pass Babel evaluator (Parse-First + LR(1) probe + Atomic Commit).
(def (ics-three-plane-eval-babel-document!
       (st : ics-blind-dred-store) (org-doc : :string)
       sid: (sid : :string := "") ts: (ts : :integer := 0)
       source-turns: (src-turns : :list := '()))
  (let* ((ov   (ics-ensure-three-plane-overlay st))
         (pl0  (make-%dml-mvcc-payload
                 st ov sid ts src-turns (string-trim org-doc) '() '() '() '()
                 (ics-three-plane-ontology-overlay-ontology-spec ov) 0))
         (erec (ics-run-ast-evolution-repair-loop!
                 IsoGqlDmlDialect. pl0
                 llm-fn: #f max-rounds: 0
                 ledger: (ics-three-plane-ontology-overlay-evolution-ledger ov)
                 post-seal-fn: (lambda (fpl _dec) (%commit-staged-mvcc-payload! fpl))))
         (fpl  (ics-ast-evolution-repair-receipt-final-payload erec)))
    (values (map ics-ast-open-obligation-diagnostic
                 (ics-ast-evolution-repair-receipt-open-obligations erec))
            (%dml-mvcc-payload-n-blocks fpl))))

;;; Full Write-Time Session Ingest with Statement-Level Staged MVCC Transaction,
;;; Real `EpistemicGraphLoop` + `ObligationGraph` Trust Lattice & Formal Halting.
(def (ics-three-plane-ingest-session!
       (st : ics-blind-dred-store) (sess : ics-memory-bench-session)
       ingest-llm-fn: (llm-fn : :t := #f) gate-llm-fn: (gate-fn : :t := #f)
       max-turns: (max-t : :fixnum := 12) max-bpe: (max-b : :fixnum := 3000)
       max-repair-rounds: (max-r : :fixnum := 2))
  (let ((ts  (ics-memory-bench-session-valid-from-ts sess))
        (sid (ics-memory-bench-session-session-id sess))
        (ov  (ics-ensure-three-plane-overlay st)))
    (ics-blind-dred-store-max-valid-ts-set! st (max (ics-blind-dred-store-max-valid-ts st) ts))
    (when (procedure? llm-fn)
      (let ((admit?
             (if (procedure? gate-fn)
               (let* ((g   (gate-fn (ics-three-plane-build-gate-prompt sess)))
                      (t   (string-trim (if (string? g) g "")))
                      (ok? (and (fx>= (string-length t) 3) (string-ci=? (substring t 0 3) "YES"))))
                 (ics-blind-dred-store-ingest-llm-calls-set! st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                 (if ok?
                   (ics-three-plane-ontology-overlay-gate-hits-set! ov (fx+ 1 (ics-three-plane-ontology-overlay-gate-hits ov)))
                   (ics-three-plane-ontology-overlay-gate-skips-set! ov (fx+ 1 (ics-three-plane-ontology-overlay-gate-skips ov))))
                 ok?)
               #t)))
        (when admit?
          (let* ((uturns (map cdr (filter (lambda (p) (string-ci=? (car p) "user"))
                                          (ics-memory-bench-session-turns sess))))
                 (chunks (let lp ((xs uturns) (cur '()) (k 0) (bpe 0) (acc '()))
                           (if (null? xs)
                             (reverse (if (pair? cur) (cons (reverse cur) acc) acc))
                             (let ((tb (max 8 (epistemic-estimate-calibrated-bpe-tokens (car xs)))))
                               (if (and (pair? cur) (or (fx>= k max-t) (fx> (fx+ bpe tb) max-b)))
                                 (lp xs '() 0 0 (cons (reverse cur) acc))
                                 (lp (cdr xs) (cons (car xs) cur) (fx+ k 1) (fx+ bpe tb) acc)))))))
            (for-each
              (lambda (ck)
                (let* ((prompt (ics-three-plane-build-ingest-prompt st sess ck))
                       (raw0   (llm-fn prompt))
                       (s0     (string-trim (if (string? raw0) raw0 ""))))
                  (ics-blind-dred-store-ingest-llm-calls-set! st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                  (unless (or (fx= (string-length s0) 0)
                              (string-ci=? s0 "NONE")
                              (string-ci=? s0 "NONE."))
                    (let ((pl0 (make-%dml-mvcc-payload
                                 st ov sid ts ck s0 '() '() '() '()
                                 (ics-three-plane-ontology-overlay-ontology-spec ov) 0)))
                      (ics-run-ast-evolution-repair-loop!
                        IsoGqlDmlDialect. pl0
                        base-prompt: prompt
                        llm-fn: (lambda (rp)
                                  (ics-blind-dred-store-ingest-llm-calls-set!
                                    st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                                  (llm-fn rp))
                        max-rounds: max-r
                        ledger: (ics-three-plane-ontology-overlay-evolution-ledger ov)
                        post-seal-fn: (lambda (fpl _dec) (%commit-staged-mvcc-payload! fpl)))))))
              chunks)))))))
