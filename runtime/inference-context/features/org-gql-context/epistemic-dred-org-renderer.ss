;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-org-renderer
;;;
;;; Modular Stage-3 `orgize` AST Renderer & Dual-Form AGM Tombstone Secret
;;; Redactor for 4-Stratum Ascent DReD (`Theorems 115, 133b, 142`):
;;;   - ZERO raw `display` Org concatenation! Emits ALL sections, `:LOGBOOK:`,
;;;     Agenda timestamps (`SCHEDULED:` / `CLOSED:`), `[#A/#B/#C]` priority
;;;     cookies, and `#+RESULTS: epistemic_babel_eval` drawers strictly through
;;;     `:orgize/languages/org/modules/org-edit/func`.
;;;   - Theorem 142a: Emits `RETRACTED [#A] :@tombstone:noexport:` strictly
;;;     ahead of `UNCERTAIN` and `ACTIVE` sections.
;;;   - Theorem 142b: Scrubs BOTH raw deleted secret values AND their normalized
;;;     entity keys (`ics-dred-collect-deleted-secrets`), guaranteeing zero leaks.

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-seed-template-org)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-normalize-multilingual-key)
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-fact-dred-receipt-cascaded-atoms
                 ics-ascent-fact-dred-receipt-active-atoms
                 ics-ascent-fact-dred-receipt-absent-entities
                 ics-ascent-fact-dred-receipt-tombstoned-entities)
        (only-in "./org-temporal-memory-dsl.ss"
                 epistemic-org-authority->priority
                 epistemic-org-format-timestamp
                 epistemic-org-build-planning-pairs)
        (only-in "./org-babel-gql-eval.ss"
                 ics-org-babel-attach-results-to-org)
        (only-in "./open-ontology-gql-contract.ss"
                 ascent-ontology-spec?
                 make-base-ascent-ontology-spec
                 render-ascent-ontology-spec-babel-block)
        "./memory-reasoning-policy.ss")

(export
  EpistemicDredOrgRenderer.
  ics-blind-dred-redact-text
  ics-dred-collect-deleted-secrets
  ics-dred-render-org-context-from-state)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicDredOrgRenderer.
  feature-name:               'epistemic-dred-org-renderer
  orgize-ast-owned?:          #t
  zero-display-org-concat?:   #t
  tombstone-before-facts?:    #t
  dual-form-secret-scrub?:    #t
  zero-nl-phrase-hardcoding?: #t
  zero-regex?:                #t)

(def (%apply-org-section-appends (base-org : :string) (specs : :list)) => :string
  (if (null? specs)
    base-org
    (let* ((ops (map org-edit-append-section specs))
           (upd (org-apply-edits base-org ops
                                 todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                 done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE"))))
      (if (string? upd) upd (.ref upd 'output)))))

(def (ics-blind-dred-redact-text (txt : :string) (secrets : :list)) => :string
  (if (or (null? secrets) (fx= (string-length txt) 0))
    txt
    (let lp ((cur txt) (ss secrets))
      (if (null? ss)
        cur
        (let* ((sec (car ss))
               (sn  (if (string? sec) (string-length sec) 0)))
          (if (fx< sn 2)
            (lp cur (cdr ss))
            (let* ((low-c (string-downcase cur))
                   (low-s (string-downcase sec))
                   (cn    (string-length cur))
                   (os    (open-output-string)))
              (let scan ((i 0))
                (cond
                  ((fx>= i cn) (lp (get-output-string os) (cdr ss)))
                  ((and (fx<= (fx+ i sn) cn)
                        (string=? (substring low-c i (fx+ i sn)) low-s))
                   (display "[REDACTED:TOMBSTONED_DELETED]" os)
                   (scan (fx+ i sn)))
                  (else
                   (write-char (string-ref cur i) os)
                   (scan (fx+ i 1))))))))))))

;;; Collects BOTH raw deleted secret values AND normalized deleted keys whose
;;; normalized entity key equals their secret value (`Theorems 133b, 142b`).
(def (ics-dred-collect-deleted-secrets (tombstones : :list) (base-facts : :list)) => :list
  (let ((tomb-ents (make-hash-table)) (sec-ht (make-hash-table)) (out '()))
    (for-each
      (lambda (d)
        (let ((e (car d)) (dv (cadr d)))
          (hash-put! tomb-ents e #t)
          (when (and (string? dv) (fx>= (string-length dv) 2) (not (hash-key? sec-ht dv)))
            (hash-put! sec-ht dv #t) (set! out (cons dv out)))))
      tombstones)
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)))
          (when (and (hash-key? tomb-ents e) (string? v) (fx>= (string-length v) 2))
            (unless (hash-key? sec-ht v)
              (hash-put! sec-ht v #t) (set! out (cons v out)))
            (when (and (string-ci=? e (epistemic-normalize-multilingual-key v))
                       (not (hash-key? sec-ht e)))
              (hash-put! sec-ht e #t) (set! out (cons e out))))))
      base-facts)
    (reverse out)))

(def (%sanitize-gql-str (s : :string)) => :string
  (let ((n (string-length s)) (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (if (or (char=? c #\') (char=? c #\\))
          (begin (write-char #\\ os) (write-char c os))
          (write-char c os))))
    (get-output-string os)))

;;; Renders the evaluated ISO GQL causal graph (`Theorem 150c`, Strict Latent
;;; Causal Rule Isolation): emits `CASCADES_TO {new_value: '...'}` ONLY when
;;; upstream `src` is ALREADY in `active-chg-ht` (i.e. the cascade has actually
;;; fired!). Unactivated latent rules emit ONLY passive structural `DEPENDS_ON`
;;; edges so future replacement values NEVER leak into `BEFORE` active state!
(def (%render-gql-relations-block (deps : :list) (rules : :list) (active-chg-ht : :t)) => :string
  (let ((lines (list "#+NAME: epistemic_babel_eval"
                     "#+BEGIN_SRC gql :slot relations :dialect iso-39075 :eval yes :results drawer"
                     "-- Evaluated ISO GQL causal graph & state evolution (4-Stratum Ascent DReD):"))
        (emitted-dep (make-hash-table)))
    (for-each
      (lambda (d)
        (let ((dk (string-append (cdr d) "\t" (car d))))
          (unless (hash-key? emitted-dep dk)
            (hash-put! emitted-dep dk #t)
            (set! lines
              (append lines
                      (list (string-append
                              "INSERT (:Entity {id: '" (%sanitize-gql-str (cdr d))
                              "'})-[:DEPENDS_ON]->(:Entity {id: '" (%sanitize-gql-str (car d)) "'});")))))))
      deps)
    (for-each
      (lambda (r)
        (let ((src (car r)) (dst (cadr r)) (nv (caddr r)))
          (if (and (hash-table? active-chg-ht) (hash-key? active-chg-ht src))
            (set! lines
              (append lines
                      (list (string-append
                              "INSERT (:Entity {id: '" (%sanitize-gql-str src)
                              "'})-[:CASCADES_TO {new_value: '" (%sanitize-gql-str nv)
                              "'}]->(:Entity {id: '" (%sanitize-gql-str dst) "'});"))))
            (let ((dk (string-append dst "\t" src)))
              (unless (hash-key? emitted-dep dk)
                (hash-put! emitted-dep dk #t)
                (set! lines
                  (append lines
                          (list (string-append
                                  "INSERT (:Entity {id: '" (%sanitize-gql-str dst)
                                  "'})-[:DEPENDS_ON]->(:Entity {id: '" (%sanitize-gql-str src) "'});")))))))))
      rules)
    (string-join (append lines (list "#+END_SRC")) "\n")))

;;; Pure Stage-3 Org AST Materializer (`Theorems 115, 127-128, 142`):
;;; Emits AGM Tombstones first, then Uncertain, Cascaded, Updated, Active,
;;; `:LOGBOOK:` version history, Org-Babel GQL `#+RESULTS:`, and Verbatim quotes.
(def (ics-dred-render-org-context-from-state
       dred ver
       (tombstones : :list)
       (base-facts : :list)
       (changed-entities : :list)
       (dep-edges : :list)
       (cond-rules : :list)
       (verbatim-quotes : :list)
       (max-vt : :integer)
       active-changes:      (act-chgs : :list := '())
       ontology-spec:       (ont-spec : :t := #f)
       memory-template-org: (tmpl-org : :t := #f)
       section-level:       (lvl : :fixnum := 2)) => :string
  (let* ((secrets  (ics-dred-collect-deleted-secrets tombstones base-facts))
         (cas      (c4-stable-sort (ics-ascent-fact-dred-receipt-cascaded-atoms dred)
                                   (lambda (a b) (string<? (car a) (car b)))))
         (act      (ics-ascent-fact-dred-receipt-active-atoms dred))
         (absn     (c4-stable-sort (ics-ascent-fact-dred-receipt-absent-entities dred) string<?))
         (tomb     (c4-stable-sort (ics-ascent-fact-dred-receipt-tombstoned-entities dred) string<?))
         (deps     (reverse dep-edges))
         (rules    (reverse cond-rules))
         (ts-act   (if (> max-vt 100000000) (epistemic-org-format-timestamp max-vt active?: #t) #f))
         (ts-inact (if (> max-vt 100000000) (epistemic-org-format-timestamp max-vt active?: #f) #f))
         (lat-ht   (let ((h (make-hash-table)))
                     (for-each (lambda (t) (hash-put! h (car t) (cadr t)))
                               (ics-ascent-bitemporal-version-receipt-latest-versions ver)) h))
         ;; Theorems 149b & 150a (Root-Update Conservation): promote BOTH surviving
         ;; `SET` changes AND cross-timestamp `INSERT` `active-changes` via `lat-ht`
         ;; so no non-tombstoned changed root entity ever vanishes from `UPDATED`!
         (chg-ht   (let ((h (make-hash-table)))
                     (for-each (lambda (c)
                                 (let ((lv (hash-ref lat-ht (car c) #f)))
                                   (when (and (string? lv) (string-ci=? lv (cadr c)))
                                     (hash-put! h (car c) (cadr c)))))
                               (reverse changed-entities))
                     (for-each (lambda (e)
                                 (let ((lv (hash-ref lat-ht e #f)))
                                   (when (and (string? lv) (not (hash-key? h e)))
                                     (hash-put! h e lv))))
                               act-chgs)
                     h))
         (cas-ht   (let ((h (make-hash-table))) (for-each (lambda (p) (hash-put! h (car p) (cdr p))) cas) h))
         (tomb-ht  (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) tomb) h))
         (abs-ht   (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) absn) h))
         (specs    '())
         (push-sec!
          (lambda (todo-kw auth tags sid title planning-pairs body-lines)
            (when (pair? body-lines)
              (set! specs
                (cons (make-org-section-spec
                        lvl title
                        todo:       todo-kw
                        priority:   (epistemic-org-authority->priority auth)
                        tags:       tags
                        planning:   planning-pairs
                        properties: (list (cons "ID" sid))
                        body:       (string-join body-lines "\n"))
                      specs))))))
    ;; Theorem 142a: First-Class AGM Tombstones emitted strictly FIRST
    (push-sec! "RETRACTED" 3 '("@tombstone" "noexport")
               "dred_retracted_tombstones"
               "EXPLICITLY DELETED FROM MEMORY (AGM TOMBSTONES)"
               (epistemic-org-build-planning-pairs #f #f ts-inact)
               (map (lambda (e)
                      (string-append "- " e " = [REMOVED FROM MEMORY — deleted by user; do NOT substitute any other active fact]"))
                    tomb))
    (push-sec! "UNCERTAIN" 2 '("causal")
               "dred_uncertain_entities"
               "INVALIDATED / UNCERTAIN ENTITIES"
               (epistemic-org-build-planning-pairs #f #f ts-inact)
               (map (lambda (e)
                      (string-append "- " e " = UNCERTAIN (invalidated by upstream change)"))
                    absn))
    (push-sec! "ACTIVE" 3 '("@sediment" "causal")
               "dred_cascaded_values"
               "CASCADED CURRENT VALUES"
               (epistemic-org-build-planning-pairs ts-act #f #f)
               (let lp ((xs cas) (acc '()))
                 (if (null? xs) (reverse acc)
                     (let ((p (car xs)))
                       (if (hash-key? tomb-ht (car p))
                         (lp (cdr xs) acc)
                         (lp (cdr xs) (cons (string-append "- " (car p) " = " (cdr p)) acc)))))))
    (let ((chg-keys (c4-stable-sort (hash-keys chg-ht) string<?)))
      (push-sec! "ACTIVE" 3 '("@sediment")
                 "dred_updated_roots"
                 "UPDATED ROOT ENTITY VALUES"
                 (epistemic-org-build-planning-pairs ts-act #f #f)
                 (let lp ((xs chg-keys) (acc '()))
                   (if (null? xs) (reverse acc)
                       (let ((e (car xs)))
                         (if (hash-key? tomb-ht e)
                           (lp (cdr xs) acc)
                           (lp (cdr xs) (cons (string-append "- " e " = " (hash-ref chg-ht e "")) acc))))))))
    (let ((active-lines '()))
      (for-each
        (lambda (p)
          (let ((e (car p)))
            (unless (or (hash-key? cas-ht e) (hash-key? chg-ht e)
                        (hash-key? tomb-ht e) (hash-key? abs-ht e))
              (set! active-lines (cons (cons e (hash-ref lat-ht e (cdr p))) active-lines)))))
        act)
      (push-sec! "ACTIVE" 3 '("@sediment")
                 "dred_active_facts"
                 "ACTIVE CURRENT FACTS"
                 (epistemic-org-build-planning-pairs ts-act #f #f)
                 (map (lambda (p) (string-append "- " (car p) " = " (cdr p)))
                      (c4-stable-sort active-lines (lambda (a b) (string<? (car a) (car b)))))))
    ;; Native Org `:LOGBOOK:` Bitemporal Version Lineage
    (let ((groups (make-hash-table)) (order '()))
      (for-each
        (lambda (t)
          (let ((e (car t)) (v (cadr t)))
            (unless (or (hash-key? tomb-ht e) (hash-key? cas-ht e) (hash-key? abs-ht e))
              (unless (hash-key? groups e)
                (set! order (cons e order)) (hash-put! groups e '()))
              (let ((cur (hash-ref groups e '())))
                (unless (and (pair? cur) (string-ci=? (car cur) v))
                  (hash-put! groups e (cons v cur)))))))
        (ics-ascent-bitemporal-version-receipt-visible-versions ver))
      (let ((multi (c4-stable-sort
                     (filter (lambda (e) (fx>= (length (hash-ref groups e '())) 2)) (reverse order))
                     string<?)))
        (when (pair? multi)
          (push-sec! "ACTIVE" 2 '("@sediment")
                     "dred_version_history"
                     "CHRONOLOGICAL VERSION HISTORY (earliest -> latest)"
                     '()
                     (append
                       (list ":LOGBOOK:")
                       (map (lambda (e)
                              (string-append "- " e ": " (string-join (reverse (hash-ref groups e '())) " -> ")))
                            multi)
                       (list ":END:"))))))
    ;; First-Class Org-Babel EVAL Block + Materialized `#+RESULTS: epistemic_babel_eval` Drawer
    (let* ((eval-rows
            (append
              (map (lambda (e) (list "RETRACTED" e "[REMOVED FROM MEMORY]" "agm-tombstone")) tomb)
              (map (lambda (e) (list "UNCERTAIN" e "UNCERTAIN" "dred-invalidated")) absn)
              (filter (lambda (x) x)
                      (map (lambda (p) (if (hash-key? tomb-ht (car p)) #f
                                           (list "CASCADED" (car p) (cdr p) "ascent-dred"))) cas))
              (filter (lambda (x) x)
                      (map (lambda (e) (if (hash-key? tomb-ht e) #f
                                           (list "UPDATED" e (hash-ref chg-ht e "") "root-update")))
                           (c4-stable-sort (hash-keys chg-ht) string<?)))
              (filter (lambda (x) x)
                      (map (lambda (p)
                             (let ((e (car p)))
                               (if (or (hash-key? cas-ht e) (hash-key? chg-ht e)
                                       (hash-key? tomb-ht e) (hash-key? abs-ht e))
                                 #f
                                 (list "ACTIVE" e (hash-ref lat-ht e (cdr p)) "sediment"))))
                           (c4-stable-sort act (lambda (a b) (string<? (car a) (car b)))))))))
      ;; Homoiconic `:gerbil-ascent` + Dusa Finite-Choice Ontology Org-Babel section
      (let ((eff-ont (if (ascent-ontology-spec? ont-spec) ont-spec (make-base-ascent-ontology-spec))))
        (push-sec! "ACTIVE" 2 '("causal")
                   "dred_ascent_dusa_ontology"
                   "ASCENT & DUSA FINITE-CHOICE ONTOLOGY"
                   '()
                   (list (render-ascent-ontology-spec-babel-block
                           eff-ont block-name: "epistemic_ascent_dusa_ontology" compact?: #t))))
      (when (or (pair? deps) (pair? rules) (pair? eval-rows))
        (let ((act-chg-ht (let ((h (make-hash-table)))
                            (for-each (lambda (e) (hash-put! h e #t)) act-chgs)
                            (hash-for-each (lambda (k _v) (hash-put! h k #t)) chg-ht)
                            h)))
          (push-sec! "ACTIVE" 2 '("causal")
                     "dred_gql_relations"
                     "ORG-BABEL ISO GQL EVALUATION & RESULTS"
                     '()
                     (list (%render-gql-relations-block deps rules act-chg-ht)))))
      (let ((qs (reverse verbatim-quotes)))
        (push-sec! "ACTIVE" 3 '("@sediment" "verbatim")
                   "dred_verbatim_quotes"
                   "VERBATIM EXACT-RECALL QUOTES"
                   '()
                   (map (lambda (q) (string-append "- \"" (cadr q) "\"")) qs)))
      (let* ((base-doc (if (and (string? tmpl-org) (fx> (string-length (string-trim tmpl-org)) 0))
                         tmpl-org
                         (if (fx= lvl 1) (epistemic-memory-seed-template-org) "")))
             (rendered0 (%apply-org-section-appends base-doc (reverse specs)))
             (rendered  (if (or (pair? deps) (pair? rules) (pair? eval-rows))
                          (ics-org-babel-attach-results-to-org rendered0 "epistemic_babel_eval" eval-rows)
                          rendered0)))
        (ics-blind-dred-redact-text rendered secrets)))))
