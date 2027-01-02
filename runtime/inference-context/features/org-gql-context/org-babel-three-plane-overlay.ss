;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-three-plane-overlay
;;;
;;; Pure Ontology Overlay Registry, Dusa Finite-Choice Canonical Slot Resolver,
;;; Org-Babel Facet/Alias Extractor, & Turn Prompt Builders for
;;; `OrgBabelThreePlaneFolder.`.
;;;
;;; Extracted from `org-babel-three-plane-folder.ss` per Vyzo `26.02` modularization.
;;; Strictly ZERO regex, ZERO `eval`, ZERO hardcoded NL phrase rules.

(import (only-in :clan/poo/object .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec org-edit-append-section org-apply-edits)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-ingest-template-org epistemic-memory-gate-template-org)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-strip-code-fences)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-normalize-multilingual-key)
        (only-in "./gql-ast-contract-validator.ss"
                 ics-make-ast-evolution-ledger
                 ics-lr-diagnostic-probe-gql)
        "./open-ontology-gql-contract.ss"
        "./org-babel-gql-eval.ss"
        "./epistemic-dred-ledger.ss"
        "./memory-bench-adapter.ss")

(export
  (struct-out ics-three-plane-ontology-overlay)
  ics-ensure-three-plane-overlay
  ics-reset-three-plane-overlay!
  %norm-k
  %unquote-lit
  %specific-structured-value?
  %atom-subset?
  %atom-jaccard-dominant?
  %strip-outer-backticks
  %quote-wrapped-in-outer-dquotes?
  %clean-turn
  %org-append
  %extract-stmt-facets-aliases-msets
  ics-three-plane-resolve-canonical-slot
  ics-three-plane-extract-facets-and-aliases
  ics-three-plane-build-gate-prompt
  ics-three-plane-build-ingest-prompt)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ics-three-plane-ontology-overlay
  ((entity->facet    : :t)
   (alias->canonical : :t)
   (edge-ts          : :t)
   (gate-hits        : :fixnum)
   (gate-skips       : :fixnum)
   (ontology-spec    : :t)
   (multiset-slots   : :t)
   (evolution-ledger : :t))
  transparent: #t)

(def *three-plane-overlay-registry* (make-hash-table-eq))

(def (ics-ensure-three-plane-overlay (st : ics-blind-dred-store)) => ics-three-plane-ontology-overlay
  (or (hash-get *three-plane-overlay-registry* st)
      (let ((ov (make-ics-three-plane-ontology-overlay
                  (make-hash-table) (make-hash-table) (make-hash-table) 0 0
                  (make-base-ascent-ontology-spec) (make-hash-table)
                  (ics-make-ast-evolution-ledger))))
        (hash-put! *three-plane-overlay-registry* st ov)
        ov)))

(def (ics-reset-three-plane-overlay! (st : :t))
  (when (ics-blind-dred-store? st) (hash-remove! *three-plane-overlay-registry* st))
  (void))

(def (%norm-k (s : :string)) => :string
  (epistemic-normalize-multilingual-key s))

(def (%unquote-lit (raw : :string)) => :string
  (let* ((s (string-trim raw)) (n (string-length s)))
    (if (and (fx>= n 2)
             (or (and (char=? (string-ref s 0) #\') (char=? (string-ref s (fx- n 1)) #\'))
                 (and (char=? (string-ref s 0) #\") (char=? (string-ref s (fx- n 1)) #\"))))
      (let ((q (string-ref s 0)) (os (open-output-string)))
        (let lp ((i 1))
          (cond ((fx>= i (fx- n 1)) (get-output-string os))
                ((and (char=? (string-ref s i) q) (fx< (fx+ i 1) (fx- n 1))
                      (char=? (string-ref s (fx+ i 1)) q))
                 (write-char q os) (lp (fx+ i 2)))
                ((and (char=? (string-ref s i) #\\) (fx< (fx+ i 1) (fx- n 1)))
                 (write-char (string-ref s (fx+ i 1)) os) (lp (fx+ i 2)))
                (else (write-char (string-ref s i) os) (lp (fx+ i 1))))))
      s)))

(def (%specific-structured-value? (raw : :string)) => :boolean
  (let* ((t (string-trim raw)) (n (string-length t)))
    (and (fx>= n 6)
         (let lp ((i 0) (sep? #f) (up? #f) (dig? #f))
           (if (fx>= i n)
             (or sep? (and up? (fx>= n 7)) dig? (fx>= n 12))
             (let ((c (string-ref t i)))
               (lp (fx+ i 1)
                   (or sep? (memv c '(#\space #\/ #\- #\. #\:)))
                   (or up? (and (fx> i 0) (char-upper-case? c)))
                   (or dig? (char-numeric? c)))))))))

(def (%atom-subset? (as : :list) (bs : :list)) => :boolean
  (and (pair? as) (pair? bs)
       (let lp ((xs as)) (or (null? xs) (and (member (car xs) bs) (lp (cdr xs)))))))

(def (%atom-jaccard-dominant? (as : :list) (bs : :list)) => :boolean
  (let* ((cap (length (filter (lambda (x) (member x bs)) as)))
         (uni (fx- (fx+ (length as) (length bs)) cap)))
    (and (fx> cap 0) (fx> uni 0) (fx>= (fx* 2 cap) uni))))

(def (%strip-outer-backticks (raw : :string)) => :string
  (let* ((t (string-trim raw)) (n (string-length t)))
    (if (and (fx>= n 3)
             (char=? (string-ref t 0) #\`)
             (char=? (string-ref t (fx- n 1)) #\`)
             (let no-mid ((i 1))
               (or (fx>= i (fx- n 1))
                   (and (not (char=? (string-ref t i) #\`)) (no-mid (fx+ i 1))))))
      (string-trim (substring t 1 (fx- n 1)))
      t)))

(def (%quote-wrapped-in-outer-dquotes? (raw : :string)) => :boolean
  (let* ((t (string-trim raw)) (n (string-length t)))
    (and (fx>= n 6)
         (char=? (string-ref t 0) #\")
         (or (char=? (string-ref t (fx- n 1)) #\")
             (and (char=? (string-ref t (fx- n 1)) #\.)
                  (char=? (string-ref t (fx- n 2)) #\"))))))

;;; Pure Ontology + Information-Theoretic + Dusa Finite-Choice Slot Resolver
;;; Optionally incorporates an intra-session batch overlay (`extra-known-ht`,
;;; `extra-val->name-ht`) so multi-hop edges emitted in the same batch unify cleanly.
(def (ics-three-plane-resolve-canonical-slot
       (st : ics-blind-dred-store) (ov : ics-three-plane-ontology-overlay) (raw : :string)
       extra-known-ht:     (ekht : :t := #f)
       extra-val->name-ht: (evht : :t := #f)) => :string
  (let* ((aht (ics-three-plane-ontology-overlay-alias->canonical ov))
         (kht (ics-blind-dred-store-known-entities st))
         (vht (ics-blind-dred-store-entity-value->name st))
         (known? (lambda (k) (or (hash-key? kht k) (and (hash-table? ekht) (hash-key? ekht k)))))
         (all-k  (if (and (hash-table? ekht) (fx> (hash-length ekht) 0))
                   (let ((seen (make-hash-table)) (out '()))
                     (for-each (lambda (k) (unless (hash-key? seen k) (hash-put! seen k #t) (set! out (cons k out))))
                               (append (hash-keys kht) (hash-keys ekht)))
                     out)
                   (hash-keys kht)))
         (k0  (%norm-k raw))
         (chase (lambda (k)
                  (let lp ((cur k) (d 0))
                    (let ((nxt (hash-ref aht cur #f)))
                      (if (and (string? nxt) (not (string=? nxt cur)) (fx< d 6))
                        (lp nxt (fx+ d 1)) cur)))))
         (k1  (chase k0)))
    (if (known? k1)
      k1
      (let* ((r-lc (string-downcase (string-trim raw)))
             (fv   (or (hash-ref vht r-lc #f)
                       (and (hash-table? evht) (hash-ref evht r-lc #f))
                       (and (hash-table? evht) (hash-ref evht k0 #f)))))
        (if (string? fv)
          (chase fv)
          (let ((qa (epistemic-extract-multilingual-atoms k1)))
            (if (null? qa)
              k1
              (let ((tht (let ((h (make-hash-table)))
                           (for-each (lambda (d) (hash-put! h (car d) #t))
                                     (ics-blind-dred-store-tombstones st)) h))
                    (sub-hits '()) (ovl-hits '()))
                (for-each
                  (lambda (kk)
                    (unless (hash-key? tht kk)
                      (let ((ka (epistemic-extract-multilingual-atoms kk)))
                        (when (or (%atom-subset? qa ka) (%atom-subset? ka qa))
                          (set! sub-hits (cons kk sub-hits)))
                        (when (or (%atom-jaccard-dominant? qa ka)
                                  (and (fx= (length qa) 2) (fx= (length ka) 2)
                                       (fx= (length (filter (lambda (x) (member x ka)) qa)) 1)))
                          (set! ovl-hits (cons kk ovl-hits))))))
                  all-k)
                (cond
                  ((and (pair? sub-hits) (null? (cdr sub-hits))) (chase (car sub-hits)))
                  ((and (null? sub-hits) (pair? ovl-hits) (null? (cdr ovl-hits))) (chase (car ovl-hits)))
                  ((and (pair? sub-hits) (pair? ovl-hits))
                   (let* ((spec (ics-three-plane-ontology-overlay-ontology-spec ov))
                          (crec (solve-ascent-ontology-finite-choice spec
                                  source-facts: `((sub_offer 1 ,(map list sub-hits)) (ovl_offer 1 ,(map list ovl-hits)))
                                  extra-choice-rules:
                                  (list (make-dusa-choice-rule 'closed 'resolved_slot (list k1) sub-hits '((sub_offer ?_)) clause-idx: 1)
                                        (make-dusa-choice-rule 'closed 'resolved_slot (list k1) ovl-hits '((ovl_offer ?_)) clause-idx: 2))
                                  state-budget: 16))
                          (fd (ascent-ontology-choice-receipt-forced-deductions crec)))
                     (if (and (pair? fd) (null? (cdr fd))) (chase (caddr (car fd))) k1)))
                  (else k1))))))))))

(def (%clean-turn (txt : :string) (max-c : :fixnum)) => :string
  (let* ((n (string-length txt)) (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref txt i))) (unless (char=? c #\return) (write-char c os))))
    (let ((s (get-output-string os)))
      (if (fx<= (string-length s) max-c) s (string-append (substring s 0 max-c) "...")))))

(def (%org-append (base-org : :string) (specs : :list)) => :string
  (if (null? specs)
    base-org
    (let ((upd (with-catch
                 (lambda (_e)
                   (org-apply-edits base-org
                     (map (lambda (sp)
                            (org-edit-append-section
                              (make-org-section-spec
                                (.ref sp 'level) (.ref sp 'title)
                                properties: (or (.ref sp 'properties) '())
                                body: (string-append "#+BEGIN_EXAMPLE\n" (or (.ref sp 'body) "") "\n#+END_EXAMPLE"))))
                          specs)
                     todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                     done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE")))
                 (lambda ()
                   (org-apply-edits base-org (map org-edit-append-section specs)
                     todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                     done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE"))))))
      (if (string? upd) upd (.ref upd 'output)))))

(def (%extract-stmt-facets-aliases-msets (art : :list) (ont : :t) (spec : :t))
  (let ((evts (if (eq? (let ((p (assq 'status art))) (and p (cdr p))) 'accepted)
                (let ((p (assq 'events art))) (if p (cdr p) '())) '()))
        (facets '()) (aliases '()) (msets '())
        (ctx #f) (cur-lbl #f) (cur-props '()) (cur-pkey #f)
        (in-lbl? #f) (in-prop? #f) (in-val? #f) (edir 'right) (items '()))
    (def (flush!)
      (let ((xs (reverse items)))
        (for-each
          (lambda (it)
            (when (eq? (car it) 'node)
              (let ((nlbl (or (cadr it) "Entity")) (ps (caddr it)))
                (let-values (((eid _v _q) (ics-ontology-resolve-node-props ont ps)))
                  (when (and (string? eid)
                             (eq? (ascent-ontology-resolve-cardinality spec nlbl) 'multi-set))
                    (set! msets (cons (%norm-k eid) msets)))
                  (let ((fc (let lp ((ks '("facet" "category" "group" "domain" "aspect")))
                              (and (pair? ks)
                                   (let ((p (let sc ((al ps))
                                              (cond ((null? al) #f)
                                                    ((string-ci=? (caar al) (car ks)) (cdar al))
                                                    (else (sc (cdr al)))))))
                                     (if (and (string? p) (fx> (string-length (string-trim p)) 0))
                                       (string-trim p) (lp (cdr ks))))))))
                    (when (and (string? eid) (string? fc))
                      (set! facets (cons (cons (%norm-k eid) (%norm-k fc)) facets))))))))
          xs)
        (let lp ((ys xs))
          (when (and (pair? ys) (pair? (cdr ys)) (pair? (cddr ys)))
            (let ((a (car ys)) (e (cadr ys)) (b (caddr ys)))
              (when (and (eq? (car a) 'node) (eq? (car e) 'edge) (eq? (car b) 'node))
                (let* ((dir (cadr e)) (elbl (caddr e))
                       (sn (if (eq? dir 'left) b a)) (dn (if (eq? dir 'left) a b)))
                  (let-values (((erole edir2) (ics-ontology-resolve-edge-role ont elbl))
                               ((seid _sv _sq) (ics-ontology-resolve-node-props ont (caddr sn)))
                               ((deid _dv _dq) (ics-ontology-resolve-node-props ont (caddr dn))))
                    (when (and (string? seid) (string? deid))
                      (cond
                        ((eq? erole 'subsumes)
                         (set! facets (cons (cons (%norm-k (if (eq? edir2 'reverse) seid deid))
                                                  (%norm-k (if (eq? edir2 'reverse) deid seid))) facets)))
                        ((eq? erole 'aliases)
                         (set! aliases (cons (cons (%norm-k (if (eq? edir2 'reverse) deid seid))
                                                   (%norm-k (if (eq? edir2 'reverse) seid deid))) aliases))))))))
              (lp (cddr ys))))))
      (set! items '()))
    (for-each
      (lambda (ev)
        (when (and (vector? ev) (fx>= (vector-length ev) 3))
          (case (vector-ref ev 0)
            ((start-node)
             (case (vector-ref ev 2)
               ((InsertPathPattern) (set! items '()))
               ((InsertNodePattern NodePattern) (set! ctx 'node) (set! cur-lbl #f) (set! cur-props '()))
               ((InsertEdgePattern) (set! ctx 'edge) (set! edir 'right) (set! cur-lbl #f) (set! cur-props '()))
               ((InsertEdgePointingLeft) (when (eq? ctx 'edge) (set! edir 'left)))
               ((InsertEdgePointingRight) (when (eq? ctx 'edge) (set! edir 'right)))
               ((LabelName) (when ctx (set! in-lbl? #t)))
               ((PropertyName) (when ctx (set! in-prop? #t) (set! cur-pkey #f)))
               ((ValueExpression) (when ctx (set! in-val? #t)))))
            ((finish-node)
             (case (vector-ref ev 2)
               ((InsertPathPattern) (flush!))
               ((InsertNodePattern NodePattern)
                (when (eq? ctx 'node) (set! items (cons (list 'node cur-lbl (reverse cur-props)) items)) (set! ctx #f)))
               ((InsertEdgePattern)
                (when (eq? ctx 'edge) (set! items (cons (list 'edge edir cur-lbl) items)) (set! ctx #f)))
               ((LabelName) (set! in-lbl? #f))
               ((PropertyName) (set! in-prop? #f))
               ((ValueExpression) (set! in-val? #f))))
            ((token)
             (when (and ctx (fx>= (vector-length ev) 4))
               (let ((tk (vector-ref ev 2)) (lx (vector-ref ev 3)))
                 (cond
                   ((and in-lbl? (not cur-lbl) (memq tk '(identifier delimited-identifier))) (set! cur-lbl lx))
                   ((and in-prop? (memq tk '(identifier delimited-identifier))) (set! cur-pkey lx))
                   ((and in-val? cur-pkey (memq tk '(string identifier number)))
                    (set! cur-props (cons (cons cur-pkey (%unquote-lit lx)) cur-props))
                    (set! cur-pkey #f)))))))))
      evts)
    (values (reverse facets) (reverse aliases) (reverse msets))))

(def (ics-three-plane-extract-facets-and-aliases
       (org-doc : :string) ontology-contract: (ont-opt : :t := #f) ontology-spec: (spec-opt : :t := #f))
  (let* ((stripped (string-trim (gql-strip-code-fences org-doc)))
         (spec (if (ascent-ontology-spec? spec-opt) spec-opt (make-base-ascent-ontology-spec)))
         (ont  (if (ics-gql-ontology-contract? ont-opt) ont-opt (ascent-ontology-spec-role-contract spec)))
         (wrapped (if (and (fx> (string-length stripped) 0) (char=? (string-ref stripped 0) #\*))
                    stripped
                    (%org-append "" (list (make-org-section-spec 1 "Babel Eval Frame"
                                            properties: '(("ID" . "babel_eval_frame")) body: stripped)))))
         (doc (with-catch (lambda (_e) #f)
                (lambda () (org-scan-projection-document wrapped '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))
         (facets '()) (aliases '()) (msets '()))
    (when doc
      (for-each
        (lambda (sb)
          (when (string-ci=? (or (.ref sb 'language) "") "gql")
            (for-each
              (lambda (stmt)
                (let-values (((_rep _n art) (ics-lr-diagnostic-probe-gql stmt)))
                  (let-values (((fs as ms) (%extract-stmt-facets-aliases-msets art ont spec)))
                    (when (pair? fs) (set! facets (append facets fs)))
                    (when (pair? as) (set! aliases (append aliases as)))
                    (when (pair? ms) (set! msets (append msets ms))))))
              (ics-org-babel-split-gql-statements (or (.ref sb 'raw-body) "")))))
        (or (.ref doc 'src-blocks) '())))
    (values facets aliases msets)))

(def (ics-three-plane-build-gate-prompt (sess : ics-memory-bench-session)) => :string
  (let ((ulns (let lp ((ts (ics-memory-bench-session-turns sess)) (k 0) (acc '()))
                (if (or (null? ts) (fx>= k 16))
                  (reverse acc)
                  (let ((t (car ts)))
                    (if (string-ci=? (car t) "user")
                      (lp (cdr ts) (fx+ k 1)
                          (cons (string-append "Turn " (number->string (fx+ k 1)) ": " (%clean-turn (cdr t) 280)) acc))
                      (lp (cdr ts) k acc)))))))
    (%org-append (epistemic-memory-gate-template-org)
      (list (make-org-section-spec 1 "USER TURNS"
              properties: '(("ID" . "epistemic_gate_turns") ("EMUU_STRATUM" . "2"))
              body: (string-join ulns "\n"))))))

(def (ics-three-plane-build-ingest-prompt
       (st : ics-blind-dred-store) (sess : ics-memory-bench-session) (turns : :list)) => :string
  (let* ((ov (ics-ensure-three-plane-overlay st))
         (fht (ics-three-plane-ontology-overlay-entity->facet ov))
         (known (c4-stable-sort (hash-keys (ics-blind-dred-store-known-entities st)) string<?))
         (tomb-ht (let ((h (make-hash-table)))
                    (for-each (lambda (d) (hash-put! h (car d) #t)) (ics-blind-dred-store-tombstones st)) h))
         (val-ht  (let ((h (make-hash-table)))
                    (for-each (lambda (f) (unless (hash-key? tomb-ht (car f)) (hash-put! h (car f) (cadr f))))
                              (reverse (ics-blind-dred-store-base-facts st))) h))
         (k-lines (filter (lambda (x) x)
                    (map (lambda (k)
                           (and (not (hash-key? tomb-ht k))
                                (let ((v (hash-ref val-ht k #f)) (fc (hash-ref fht k #f)))
                                  (string-append "- " k
                                    (if (and (string? v) (fx> (string-length v) 0))
                                      (string-append " = " (%clean-turn v 96)) "")
                                    (if (string? fc) (string-append " [facet: " fc "]") "")))))
                         known)))
         (t-lines (let lp ((xs turns) (i 1) (acc '()))
                    (if (null? xs)
                      (reverse acc)
                      (lp (cdr xs) (fx+ i 1)
                          (cons (string-append "Turn " (number->string i) ": " (%clean-turn (car xs) 1800)) acc))))))
    (%org-append (epistemic-memory-ingest-template-org)
      (append
        (if (pair? k-lines)
          (list (make-org-section-spec 1 "KNOWN ENTITIES"
                  properties: '(("ID" . "epistemic_known_entities") ("EMUU_STRATUM" . "1") ("EMUU_PREFIX_LEVEL" . "1"))
                  body: (string-join k-lines "\n")))
          '())
        (list (make-org-section-spec 1 "USER TURNS"
                properties: '(("ID" . "epistemic_ingest_turns") ("EMUU_STRATUM" . "2"))
                body: (string-join (append t-lines '("ORG_GQL:")) "\n")))))))
