;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold-bridge
;;;
;;; Unified Model-Driven GQL `MATCH ... RETURN` Fold/Unfold Bridge for
;;; 4-Stratum Ascent DReD + EMUU-KV (`Theorems 138a-138b`):
;;;   - Extracts tenant-scoped materialized atoms from `ics-blind-dred-store`
;;;     (active, cascaded, verbatim quotes, retracted tombstones).
;;;   - Evaluates model-authored `#+BEGIN_SRC gql` `MATCH ... RETURN` queries
;;;     under the active `$LAB` `(ai-agentic-context +ontology)` Open-Ontology.
;;;   - Enforces strict tenant non-interference, AGM tombstone exclusion, and
;;;     bounded token conservation (`unfold-tokens <= unfold-budget`, `Theorem 138b`).
;;;   - Appends AST-native `#+RESULTS:` strictly inside Stratum-2 via `orgize`
;;;     while verifying byte-identical Stratum-0/1 canonical prefix conservation
;;;     (`prefix-conserved? = #t`, `evicted-prefix-slabs = 0`, `Theorem 138a`).

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-fact-dred-receipt?
                 ics-ascent-fact-dred-receipt-active-atoms
                 ics-ascent-fact-dred-receipt-cascaded-atoms
                 ics-ascent-fact-dred-receipt-tombstoned-entities)
        "./open-ontology-gql-contract.ss"
        "./org-babel-gql-eval.ss"
        "./epistemic-dred-ledger.ss")

(export
  EpistemicDredUnfoldBridge.
  (struct-out ics-dred-gql-unfold-context-receipt)
  ics-dred-store->unfold-records
  ics-eval-gql-match-unfold-records-into-context
  ics-dred-eval-gql-match-unfold-into-context)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicDredUnfoldBridge.
  feature-name:                    'epistemic-dred-unfold-bridge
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
       (base-org : :string)
       (lvl : :fixnum)
       (ttl : :string)
       (props : :list)
       (body : :string)) => :string
  (let* ((spec (make-org-section-spec lvl ttl properties: props body: body))
         (render-spec-safe
          (lambda ()
            ;; Render heading & :PROPERTIES: strictly via `orgize` using an ASCII
            ;; placeholder body, then substitute verbatim UTF-8 body cleanly.
            (let* ((marker "__ORGIZE_UTF8_BODY_SLOT__")
                   (shell  (make-org-section-spec lvl ttl properties: props body: marker))
                   (s      (org-apply-edits "" (list (org-edit-append-section shell))
                                            todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                            done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE")))
                   (txt    (if (string? s) s (.ref s 'output))))
              (%replace-once txt marker body)))))
    (with-catch
      (lambda (_e)
        (let* ((sec-txt (render-spec-safe))
               (n       (string-length base-org))
               (sep     (if (and (fx> n 0) (char=? (string-ref base-org (fx- n 1)) #\newline))
                          ""
                          "\n")))
          (string-append base-org sep sec-txt)))
      (lambda ()
        (let ((upd (org-apply-edits base-org (list (org-edit-append-section spec))
                                    todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                    done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE"))))
          (if (string? upd) upd (.ref upd 'output)))))))

;;; Converts the materialized 4-Stratum Ascent DReD store into canonical
;;; 5-tuple unfold records `(list status key value origin tenant)` + tombstone list.
;;; Optional `extra-records` allows callers/tests to supply multi-tenant rows
;;; (e.g. foreign-tenant rows) to verify strict isolation (`Theorem 138b`).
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

;;; Non-Vacuous Budget-Conserving Row Packer (`Theorem 151c`):
;;; Never silently drops an oversized matched row to `()`; whenever `remaining >= 48`,
;;; truncates the row's payload (`caddr r`) cleanly to fit strictly within `budget`.
(def (%pack-rows-within-budget (rows : :list) (budget : :fixnum))
  (let lp ((xs rows) (used 0) (acc '()))
    (if (null? xs)
      (values (reverse acc) used)
      (let* ((r    (car xs))
             (line (string-join (map (lambda (x) (if (string? x) x "")) r) " | "))
             (cost (max 1 (epistemic-estimate-calibrated-bpe-tokens line)))
             (rem  (fx- budget used)))
        (cond
          ((fx<= (fx+ used cost) budget)
           (lp (cdr xs) (fx+ used cost) (cons r acc)))
          ((and (fx>= rem 48) (fx>= (length r) 4) (string? (caddr r)))
           (let* ((meta-cost (max 8 (epistemic-estimate-calibrated-bpe-tokens
                                      (string-append (car r) " | " (cadr r) " | " (cadddr r)))))
                  (val-cap   (max 24 (fx- rem meta-cost))))
             (let-values (((clipped _rb _fb)
                           (epistemic-truncate-to-calibrated-bpe (caddr r) val-cap)))
               (let* ((nr    (list (car r) (cadr r) clipped (cadddr r)))
                      (nline (string-join nr " | "))
                      (ncost (min rem (max 1 (epistemic-estimate-calibrated-bpe-tokens nline)))))
                 (lp (cdr xs) (fx+ used ncost) (cons nr acc))))))
          (else
           (lp (cdr xs) used acc)))))))

;;; Generic prefix-conserving Stratum-2 GQL `MATCH ... RETURN` unfold engine
;;; over ANY canonical 5-tuple record stream (DReD stores, LME-V2 trajectory
;;; monoid stores, or custom open-ontology corpora, `Theorems 138a-b, 141a`).
(def (ics-eval-gql-match-unfold-records-into-context
       (records : :list)
       (tombs : :list)
       (dep-edges : :list)
       (base-context-org : :string)
       (query-org : :string)
       block-name:        (bname : :string := "gql_match_unfold")
       active-tenant:     (tenant : :string := "tenant_primary")
       unfold-budget:     (budget : :fixnum := 1200)
       ontology-contract: (ont-opt : :t := #f))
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
                      budget)))
        (let* ((bounded-doc (ics-org-babel-attach-results-to-org query-org bname bounded-rows))
               (closure-hdr (string-append
                              "UNFOLD_COMPLETE (FINAL TURN — DO NOT EMIT ANOTHER GQL BLOCK):\n"
                              "Use the unfolded L1/L2 evidence below together with the context above to output ONLY your final grounded answer now.\n\n"))
               (sec-ttl     (string-append "GQL MATCH Unfold Results (" bname ")"))
               (sec-props   `(("ID" . ,(string-append "stratum2_unfold_" bname))
                              ("EMUU_STRATUM" . "2")
                              ("TENANT_DOMAIN" . ,tenant)
                              ("UNFOLD_TOKENS" . ,(number->string used-toks))))
               (sec-body    (string-append closure-hdr (string-trim bounded-doc)))
               (updated-org (%apply-org-section-append base-context-org 1 sec-ttl sec-props sec-body))
               (pfx-after   (if (fx>= (string-length updated-org) pfx-len)
                              (substring updated-org 0 pfx-len)
                              ""))
               (pfx-hash1   (c4-fnv1a-64-string pfx-after))
               (conserved?  (and (= pfx-hash0 pfx-hash1)
                                 (string=? pfx-after base-context-org)))
               (bud-ok?     (fx<= used-toks budget))
               (u-ids       (map cadr bounded-rows)))
          (values updated-org
                  (make-ics-dred-gql-unfold-context-receipt
                    conserved? pfx-hash0 pfx-hash1
                    bounded-rows u-ids
                    (ics-gql-match-unfold-receipt-tombstoned-filtered mrec)
                    (ics-gql-match-unfold-receipt-foreign-tenant-denied mrec)
                    used-toks budget bud-ok?
                    (ics-gql-match-unfold-receipt-diagnostics mrec)
                    (if (and conserved? bud-ok?)
                      "theorem-138-emuu-kv-prefix-conserving-gql-unfold-verified"
                      "gql-unfold-prefix-or-budget-violation"))))))))

;;; Evaluates a model-authored Org-Babel `MATCH ... RETURN` query (`query-org`)
;;; against `st` under `active-tenant` & optional `ontology-contract`, packs
;;; matched rows within `unfold-budget`, and appends the AST-native Stratum-2
;;; unfold section (with `#+RESULTS:`) onto `base-context-org` via `orgize`
;;; WITHOUT touching `base-context-org`'s Stratum-0/1 prefix (`Theorem 138a-b`).
;;; Returns `(values updated-context-org receipt)`.
(def (ics-dred-eval-gql-match-unfold-into-context
       (st : ics-blind-dred-store)
       (base-context-org : :string)
       (query-org : :string)
       block-name:        (bname : :string := "gql_match_unfold")
       active-tenant:     (tenant : :string := "tenant_primary")
       unfold-budget:     (budget : :fixnum := 1200)
       ontology-contract: (ont-opt : :t := #f)
       extra-records:     (extras : :list := '()))
  (let-values (((records tombs dep-edges)
                (ics-dred-store->unfold-records st tenant: tenant extra-records: extras)))
    (ics-eval-gql-match-unfold-records-into-context
      records tombs dep-edges base-context-org query-org
      block-name: bname
      active-tenant: tenant
      unfold-budget: budget
      ontology-contract: ont-opt)))
