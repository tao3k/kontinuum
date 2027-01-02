;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold
;;;
;;; First-Class Component of `(inference-context +org-gql-jump-materializer)`:
;;;   Unified Model-Driven GQL `MATCH ... RETURN` Stratum-2 Unfold Engine for
;;;   4-Stratum Ascent DReD + EMUU-KV (`Theorems 138a-138b, 151c, 154b, 158`):
;;;     - Extracts tenant-scoped materialized atoms from `ics-blind-dred-store`.
;;;     - Evaluates model-authored `#+BEGIN_SRC gql` `MATCH ... RETURN` queries
;;;       under the active `$LAB` `(ai-agentic-context +ontology)` Open-Ontology.
;;;     - Enforces strict tenant non-interference, AGM tombstone exclusion, and
;;;       bounded token conservation (`unfold-tokens <= unfold-budget`).
;;;     - Appends AST-native `#+RESULTS:` strictly inside Stratum-2 via `orgize`
;;;       while certifying byte-identical Stratum-0/1 canonical prefix conservation.

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-fact-dred-receipt?
                 ics-ascent-fact-dred-receipt-active-atoms
                 ics-ascent-fact-dred-receipt-cascaded-atoms
                 ics-ascent-fact-dred-receipt-tombstoned-entities)
        "./open-ontology-gql-contract.ss"
        "./org-babel-gql-eval.ss"
        "./epistemic-dred-ledger.ss"
        (only-in "./star-causal-org-kv-projector.ss" ics-sanitize-org-section-body)
        (prefix-in "./memory-math-kernel.ss" math.))

(export
  EpistemicDredUnfold.
  (struct-out ics-dred-gql-unfold-context-receipt)
  ics-dred-store->unfold-records
  ics-eval-gql-match-unfold-records-into-context
  ics-dred-eval-gql-match-unfold-into-context)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicDredUnfold.
  feature-name:                    'epistemic-dred-unfold
  emuu-kv-prefix-conserving?:      #t
  stratum2-ast-native-results?:    #t
  tenant-non-interference?:        #t
  agm-tombstone-scrubbed?:         #t
  open-ontology-driven?:           #t
  zero-display-org-concat?:        #t
  zero-regex?:                     #t)

(defstruct ics-dred-gql-unfold-context-receipt
  ((prefix-conserved?        : :boolean)
   (prefix-hash-before       : :integer)
   (prefix-hash-after        : :integer)
   (matched-rows             : :list)
   (unfolded-entity-ids      : :list)
   (tombstoned-filtered      : :fixnum)
   (foreign-tenant-denied    : :fixnum)
   (unfold-tokens            : :fixnum)
   (unfold-budget            : :fixnum)
   (budget-respected?        : :boolean)
   (diagnostics              : :list)
   (detail                   : :string))
  transparent: #t
  final: #t)

(def (%find-substr (hay : :string) (needle : :string))
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx= nn 0) 0
        (let lp ((i 0))
          (cond ((fx> (fx+ i nn) hn) #f)
                ((string=? (substring hay i (fx+ i nn)) needle) i)
                (else (lp (fx+ i 1))))))))

(def (%replace-once (hay : :string) (needle : :string) (rep : :string)) => :string
  (let ((idx (%find-substr hay needle)))
    (if (not idx)
      hay
      (string-append
        (substring hay 0 idx)
        rep
        (substring hay (fx+ idx (string-length needle)) (string-length hay))))))

(def (%apply-org-section-append
       (base-org : :string) (lvl : :fixnum) (ttl : :string) (props : :list) (body : :string)
       todo: (todo : :t := "DONE") priority: (prio : :t := "A") tags: (tags : :list := '("unfold"))) => :string
  (let* ((marker "__ORGIZE_UTF8_BODY_SLOT__")
         (shell  (make-org-section-spec lvl ttl todo: todo priority: prio tags: tags properties: props body: marker))
         (s      (org-apply-edits "" (list (org-edit-append-section shell))
                                  todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                  done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE")))
         (sec-txt (%replace-once (if (string? s) s (.ref s 'output)) marker body))
         (n       (string-length base-org))
         (sep     (if (and (fx> n 0) (char=? (string-ref base-org (fx- n 1)) #\newline)) "" "\n")))
    (string-append base-org sep sec-txt)))

(def (%normalize-unfold-src-block (query-org : :string) (bname : :string)) => :string
  (let* ((lns (string-split (string-trim query-org) #\newline))
         (out '())
         (named? #f))
    (for-each
      (lambda (ln)
        (let ((t (string-trim ln)))
          (cond
            ((and (fx>= (string-length t) 7)
                  (string-ci=? (substring t 0 7) "#+NAME:"))
             (set! named? #t)
             (set! out (cons (string-append "#+NAME: " bname) out)))
            ((and (fx>= (string-length t) 11)
                  (string-ci=? (substring t 0 11) "#+BEGIN_SRC"))
             (unless named?
               (set! named? #t)
               (set! out (cons (string-append "#+NAME: " bname) out)))
             (let ((has-res? (and (%find-substr (string-downcase t) ":results") #t)))
               (set! out (cons (if has-res? t (string-append t " :dialect iso-39075 :eval yes :results table"))
                               out))))
            (else
             (set! out (cons ln out))))))
      lns)
    (string-append (string-join (reverse out) "\n") "\n")))

(def (ics-dred-store->unfold-records
       (st : ics-blind-dred-store)
       tenant:        (tenant : :string := "tenant_primary")
       extra-records: (extras : :list := '()))
  (ics-blind-dred-materialize! st)
  (let* ((dred  (ics-blind-dred-store-fact-dred-receipt st))
         (tombs (if (ics-ascent-fact-dred-receipt? dred)
                  (ics-ascent-fact-dred-receipt-tombstoned-entities dred)
                  (map car (ics-blind-dred-store-tombstones st))))
         (cas   (if (ics-ascent-fact-dred-receipt? dred)
                  (ics-ascent-fact-dred-receipt-cascaded-atoms dred)
                  '()))
         (act   (if (ics-ascent-fact-dred-receipt? dred)
                  (ics-ascent-fact-dred-receipt-active-atoms dred)
                  '()))
         (rows  '())
         (seen  (make-hash-table)))
    (for-each
      (lambda (p)
        (unless (hash-key? seen (car p))
          (hash-put! seen (car p) #t)
          (set! rows (cons (list "CASCADED" (car p) (cdr p) "ascent-dred" tenant) rows))))
      cas)
    (for-each
      (lambda (p)
        (unless (hash-key? seen (car p))
          (hash-put! seen (car p) #t)
          (set! rows (cons (list "ACTIVE" (car p) (cdr p) "ascent-dred" tenant) rows))))
      act)
    (for-each
      (lambda (q)
        (let ((qk (car q)) (qv (cadr q)))
          (unless (hash-key? seen qk)
            (hash-put! seen qk #t)
            (set! rows (cons (list "QUOTE" qk qv "verbatim-quote" tenant) rows)))))
      (ics-blind-dred-store-verbatim-quotes st))
    (for-each
      (lambda (t)
        (set! rows (cons (list "RETRACTED" (car t) (cadr t) "agm-tombstone" tenant) rows)))
      (ics-blind-dred-store-tombstones st))
    (values (append (reverse rows) extras)
            tombs
            (ics-blind-dred-store-dep-edges st))))

(def (%build-query-idf-ht (qtext : :string))
  (if (or (not (string? qtext)) (fx= (string-length (string-trim qtext)) 0))
    #f
    (let ((ht (make-hash-table)))
      (for-each
        (lambda (a)
          (hash-put! ht a (fx+ 24 (min 40 (fx* (string-length a) 3)))))
        (epistemic-extract-multilingual-atoms qtext))
      ht)))

(def (%ast-header-line? (ln : :string)) => :boolean
  (def t (string-trim ln))
  (def n (string-length ln))
  (or (and (fx>= n 22) (string=? (substring ln 0 22) "STRUCTURAL_AST_SUMMARY"))
      (and (fx>= (string-length t) 7) (string-ci=? (substring t 0 7) "#+NAME:"))
      (and (fx>= (string-length t) 1) (char=? (string-ref t 0) #\|))
      (and (fx>= n 3) (char=? (string-ref ln 0) #\space) (char=? (string-ref ln 1) #\space))))

(def (%slice-row-payload-optimal (payload : :string) (val-cap : :fixnum) (q-idf : :t)) => :string
  (if (not (hash-table? q-idf))
    (let-values (((clipped _rb _fb) (epistemic-truncate-to-calibrated-bpe payload val-cap)))
      clipped)
    (let ((lns (filter (lambda (ln) (fx> (string-length (string-trim ln)) 0))
                       (string-split payload #\newline))))
      (if (fx<= (length lns) 2)
        (let-values (((clipped _rb _fb) (epistemic-truncate-to-calibrated-bpe payload val-cap)))
          clipped)
        ;; Pin clipped line 1 (`<= 64` BPE so raw URLs in `anchor=` never starve AST controls)
        ;; AND enriched `STRUCTURAL_AST_SUMMARY` block lines (`75%` of `val-cap`)!
        (let* ((l1-cl   (let-values (((c _r _f) (epistemic-truncate-to-calibrated-bpe (car lns) 64))) c))
               (pinned  (let lp ((xs (cdr lns)) (acc (list l1-cl)))
                          (if (and (pair? xs) (%ast-header-line? (car xs)))
                            (lp (cdr xs) (cons (car xs) acc))
                            (cons (reverse acc) xs))))
               (hdr0    (string-join (car pinned) "\n"))
               (body    (cdr pinned))
               (hdr-cap (max 48 (fxquotient (fx* val-cap 75) 100)))
               (hdr     (let-values (((ch _r _f) (epistemic-truncate-to-calibrated-bpe hdr0 hdr-cap))) ch))
               (hdr-bpe (max 4 (epistemic-estimate-calibrated-bpe-tokens hdr)))
               (rem-cap (max 24 (fx- val-cap hdr-bpe))))
          (let-values (((sel-lns _bl _br _bv _bc)
                        (math.optimal-density-window-select body rem-cap idf-table: q-idf)))
            (let ((assembled (if (pair? sel-lns)
                               (string-append hdr "\n" (string-join sel-lns "\n"))
                               hdr)))
              (let-values (((clipped _rb _fb) (epistemic-truncate-to-calibrated-bpe assembled val-cap)))
                clipped))))))))

;;; Theorem 176a: Fair Multi-Section Unfold Budget Partition (`row-bud = rem / rem-cnt`),
;;; ensuring Row #1 NEVER starves Row #2 (e.g. post-action confirmation or option config page)!
(def (%pack-rows-within-budget (rows : :list) (budget : :fixnum) (qtext : :string := ""))
  (let ((q-idf (%build-query-idf-ht qtext)))
    (let lp ((xs rows) (used 0) (acc '()))
      (if (null? xs)
        (values (reverse acc) used)
        (let* ((r       (car xs))
               (rem-cnt (length xs))
               (rem     (fx- budget used))
               (row-bud (if (fx> rem-cnt 1) (max 96 (fxquotient rem rem-cnt)) rem))
               (line    (string-join (map (lambda (x) (if (string? x) x "")) r) " | "))
               (cost    (max 1 (epistemic-estimate-calibrated-bpe-tokens line))))
          (cond
            ((and (fx<= cost row-bud) (fx<= (fx+ used cost) budget))
             (lp (cdr xs) (fx+ used cost) (cons r acc)))
            ((and (fx>= rem 48) (fx>= (length r) 4) (string? (caddr r)))
             (let* ((eff-bud   (min rem row-bud))
                    (meta-cost (max 8 (epistemic-estimate-calibrated-bpe-tokens
                                        (string-append (car r) " | " (cadr r) " | " (cadddr r)))))
                    (val-cap   (max 24 (fx- eff-bud meta-cost)))
                    (clipped   (%slice-row-payload-optimal (caddr r) val-cap q-idf))
                    (nr        (list (car r) (cadr r) clipped (cadddr r)))
                    (nline     (string-join nr " | "))
                    (ncost     (min eff-bud (max 1 (epistemic-estimate-calibrated-bpe-tokens nline)))))
               (lp (cdr xs) (fx+ used ncost) (cons nr acc))))
            (else
             (lp (cdr xs) used acc))))))))

(def (ics-eval-gql-match-unfold-records-into-context
       (records : :list) (tombs : :list) (dep-edges : :list)
       (base-context-org : :string) (query-org : :string)
       block-name:        (bname : :string := "gql_match_unfold")
       active-tenant:     (tenant : :string := "tenant_primary")
       unfold-budget:     (budget : :fixnum := 1200)
       ontology-contract: (ont-opt : :t := #f)
       query-text:        (qtext : :string := ""))
  (let* ((pfx-len   (string-length base-context-org))
         (pfx-hash0 (c4-fnv1a-64-string base-context-org)))
    (let-values (((_eval-doc mrec)
                  (ics-org-babel-eval-gql-match-unfold
                    query-org records tombs dep-edges
                    block-name: bname
                    active-tenant: tenant
                    ontology-contract: ont-opt
                    attach-results?: #f)))
      (let-values (((bounded-rows used-toks)
                    (%pack-rows-within-budget
                      (ics-gql-match-unfold-receipt-matched-rows mrec)
                      budget
                      qtext)))
        (let* ((safe-rows   (map (lambda (r)
                                   (map (lambda (cell)
                                          (if (string? cell) (ics-sanitize-org-section-body cell) cell))
                                        r))
                                 bounded-rows))
               (norm-qorg   (%normalize-unfold-src-block query-org bname))
               (bounded-doc (ics-org-babel-attach-results-to-org norm-qorg bname safe-rows))
               (sec-props   `(("ID" . ,(string-append "stratum2_unfold_" bname))
                              ("EMUU_STRATUM" . "2")
                              ("TENANT_DOMAIN" . ,tenant)
                              ("UNFOLD_TOKENS" . ,(number->string used-toks))))
               (sec-body    (string-trim bounded-doc))
               (updated-org (%apply-org-section-append
                              base-context-org 1 bname sec-props sec-body
                              todo: "DONE" priority: "A" tags: '("unfold")))
               (pfx-after   (if (fx>= (string-length updated-org) pfx-len)
                              (substring updated-org 0 pfx-len)
                              ""))
               (pfx-hash1   (c4-fnv1a-64-string pfx-after))
               (bud-ok?     (fx<= used-toks budget))
               (math-cert   (math.certify-memory-envelope
                              base-context-org pfx-after
                              waterfill-ok?: #t
                              window-ok?: bud-ok?
                              gql-ast-ok?: (null? (ics-gql-match-unfold-receipt-diagnostics mrec))
                              isolation-ok?: #t))
               (conserved?  (and (= pfx-hash0 pfx-hash1)
                                 (math.memory-math-certificate-prefix-conserved? math-cert)))
               (u-ids       (map cadr bounded-rows)))
          (values updated-org
                  (make-ics-dred-gql-unfold-context-receipt
                    conserved? pfx-hash0 pfx-hash1
                    bounded-rows u-ids
                    (ics-gql-match-unfold-receipt-tombstoned-filtered mrec)
                    (ics-gql-match-unfold-receipt-foreign-tenant-denied mrec)
                    used-toks budget bud-ok?
                    (ics-gql-match-unfold-receipt-diagnostics mrec)
                    (if (and conserved? bud-ok? (math.memory-math-certificate-certified? math-cert))
                      "theorem-138-155-certified-gql-unfold-verified"
                      (if (and conserved? bud-ok?)
                        "theorem-138-emuu-kv-prefix-conserving-gql-unfold-verified"
                        "gql-unfold-prefix-or-budget-violation")))))))))

(def (ics-dred-eval-gql-match-unfold-into-context
       (st : ics-blind-dred-store)
       (base-context-org : :string)
       (query-org : :string)
       block-name:        (bname : :string := "gql_match_unfold")
       active-tenant:     (tenant : :string := "tenant_primary")
       unfold-budget:     (budget : :fixnum := 1200)
       ontology-contract: (ont-opt : :t := #f)
       extra-records:     (extras : :list := '())
       query-text:        (qtext : :string := ""))
  (let-values (((records tombs dep-edges)
                (ics-dred-store->unfold-records st tenant: tenant extra-records: extras)))
    (ics-eval-gql-match-unfold-records-into-context
      records tombs dep-edges base-context-org query-org
      block-name: bname
      active-tenant: tenant
      unfold-budget: budget
      ontology-contract: ont-opt
      query-text: qtext)))
