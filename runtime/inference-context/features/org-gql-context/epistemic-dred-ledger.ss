;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
;;;
;;; Core Layer-Pure 0-Hardcoding, 0-`display`-Org-Concatenation 4-Stratum Ascent
;;; DReD & AGM First-Class Tombstone Epistemic Belief-Revision Ledger
;;; (`Theorems 101a-101b, 104, 115, 117`):
;;;   - ZERO natural-language phrase hardcoding, ZERO domain-noun tables,
;;;     ZERO dataset topic groups, ZERO raw `display` Org concatenation!
;;;   - Anchored on declarative, model-extensible Org Templates & Org Contracts
;;;     from `agentic-ai-lab` (`epistemic-memory-templates.ss`), edited strictly
;;;     through `:orgize/languages/org/modules/org-edit/func`
;;;     (`make-org-section-spec`, `org-edit-append-section`, `org-apply-edits`).
;;;   - Stage 1 (Open-Domain Ingest):
;;;       (a) Model-Native Star-Causal EMUU-KV Extraction (`ingest-llm-fn` ->
;;;           structured JSON deltas in ANY human language or domain), OR
;;;       (b) Direct Typed Algebraic Delta API (`ics-epistemic-ledger-apply-delta!`).
;;;   - Stage 2 (Formal Maintenance):
;;;       `:gerbil-ascent` 4-Stratum DReD & Bitemporal Version Lattice
;;;       (`causal-mvcc-ascent.ss` + `memory-reasoning-policy.ss`).
;;;   - Stage 3 (Org AST Projection):
;;;       Materializes `RETRACTED` AGM Tombstones ahead of `UNCERTAIN` and `ACTIVE`
;;;       sections with native `:DEPENDS_ON:` causal edges (`Theorem 115`) and
;;;       complete secret scrubbing (`secretLeaks = 0`).

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 EpistemicMemoryTemplateCatalog.
                 epistemic-memory-seed-template-org
                 epistemic-memory-ingest-template-org)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-fact-dred-receipt?
                 ics-ascent-fact-dred-receipt-cascaded-atoms
                 ics-ascent-fact-dred-receipt-active-atoms
                 ics-ascent-fact-dred-receipt-retracted-atoms
                 ics-ascent-fact-dred-receipt-absent-entities
                 ics-ascent-fact-dred-receipt-tombstoned-entities)
        (only-in "./org-temporal-memory-dsl.ss"
                 epistemic-org-authority->priority
                 epistemic-org-format-timestamp
                 epistemic-org-build-planning-pairs)
        (only-in "./gql-ast-contract-validator.ss"
                 ics-gql-ast-diagnostic-message
                 ics-gql-ast-diagnostic-caret-snippet)
        "./org-gql-delta-ast-parser.ss"
        "./memory-bench-adapter.ss"
        "./memory-reasoning-policy.ss")

(export
  EpistemicDredLedger.
  BlindEpistemicDredIngestor.
  (struct-out ics-blind-dred-store)
  make-fresh-blind-dred-store
  ics-epistemic-normalize-key
  ics-epistemic-ledger-apply-delta!
  ics-epistemic-ledger-apply-json!
  ics-epistemic-ledger-apply-org-gql!
  ics-blind-dred-ingest-session!
  ics-blind-dred-materialize!
  ics-blind-dred-redact-text
  ics-blind-dred-render-context
  ics-blind-dred-build-gate-prompt
  ics-blind-dred-build-ingest-prompt)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicDredLedger.
  feature-name:                   'epistemic-dred-ledger
  template-catalog:               EpistemicMemoryTemplateCatalog.
  strictly-blind?:                #t
  zero-nl-phrase-hardcoding?:     #t
  zero-domain-dictionaries?:      #t
  zero-hardcoded-topic-groups?:   #t
  zero-display-org-concat?:       #t
  orgize-ast-owned?:              #t
  model-extensible-templates?:    #t
  model-native-emmu-kv-ingest?:   #t
  ascent-4-stratum-dred?:         #t
  bitemporal-version-lattice?:    #t
  agm-first-class-tombstones?:    #t
  tombstone-before-facts?:        #t
  tombstone-secret-scrub?:        #t
  verbatim-er-preservation?:      #t
  zero-regex?:                    #t)

(def BlindEpistemicDredIngestor. EpistemicDredLedger.)

;; ============================================================================
;; 1. Pure-Scheme Key Trimming & `orgize` AST Helper (ZERO `display` Org Concat!)
;; ============================================================================

(def (%str-or-empty x) (if (string? x) x ""))

(def (%trim-punct (s : :string)) => :string
  (let* ((t (string-trim s)) (n (string-length t)))
    (let lp ((a 0) (b n))
      (cond ((fx>= a b) "")
            ((memv (string-ref t a) '(#\" #\' #\. #\, #\; #\: #\- #\space)) (lp (fx+ a 1) b))
            ((memv (string-ref t (fx- b 1)) '(#\" #\' #\. #\, #\; #\: #\! #\? #\space)) (lp a (fx- b 1)))
            (else (substring t a b))))))

;;; Canonical ASCII identifier normalizer: lowercase, trim punctuation,
;;; normalize `_`/`-` separators to single spaces (ZERO NL stopwords/aliases).
(def (ics-epistemic-normalize-key (raw : :string)) => :string
  (let* ((t  (string-downcase (%trim-punct raw)))
         (n  (string-length t))
         (os (open-output-string)))
    (let lp ((i 0) (prev-sp? #t))
      (if (fx>= i n)
        (string-trim (get-output-string os))
        (let ((c (string-ref t i)))
          (if (or (char-whitespace? c) (char=? c #\_) (char=? c #\-))
            (begin
              (unless prev-sp? (write-char #\space os))
              (lp (fx+ i 1) #t))
            (begin
              (write-char c os)
              (lp (fx+ i 1) #f))))))))

(def (%apply-org-appends (base-org : :string) (specs : :list)) => :string
  (if (null? specs)
    base-org
    (let* ((ops (map org-edit-append-section specs))
           (upd (org-apply-edits base-org ops
                                 todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                 done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE"))))
      (if (string? upd) upd (.ref upd 'output)))))

;; ============================================================================
;; 2. Mutable Blind Epistemic Store (Strictly Populated Via Model or Typed API)
;; ============================================================================

(defstruct ics-blind-dred-store
  ((base-facts            : :list)   ;; chronological `(list entity value ts sid)`
   (dep-edges             : :list)   ;; `(cons src-entity dst-entity)`
   (cond-rules            : :list)   ;; `(list src-entity dst-entity new-value)`
   (changed-entities      : :list)   ;; `(list entity new-value old-value ts sid)`
   (tombstones            : :list)   ;; `(list entity deleted-value ts sid)`
   (verbatim-quotes       : :list)   ;; `(list topic quote ts sid)`
   (entity-value->name    : :t)      ;; hash-table: downcased value -> canonical entity key
   (known-entities        : :t)      ;; hash-table: canonical entity key -> #t
   (epistemic-session-ids : :t)      ;; hash-table: sid -> #t (sessions producing >= 1 delta)
   (fact-dred-receipt     : :t)      ;; cached `ics-ascent-fact-dred-receipt`
   (version-receipt       : :t)      ;; cached `ics-ascent-bitemporal-version-receipt`
   (max-valid-ts          : :integer)
   (ingest-llm-calls      : :fixnum))
  transparent: #t)

(def (make-fresh-blind-dred-store) => ics-blind-dred-store
  (make-ics-blind-dred-store
    '() '() '() '() '() '()
    (make-hash-table) (make-hash-table) (make-hash-table) #f #f 0 0))

;; ============================================================================
;; 3. Declarative Org-Template Ingest Prompt via `orgize` (`0` `display` Org!)
;; ============================================================================

(def (%clip-turn-for-ingest (txt : :string) (max-chars : :fixnum := 320)) => :string
  (if (fx<= (string-length txt) max-chars)
    txt
    (string-append (substring txt 0 max-chars) "...")))

;;; Builds a compact Stratum-0 Org persistence-gate prompt strictly via `orgize`
;;; (`0 display` Org!) so a 1-token `YES`/`NO` gate can skip pure non-persistent
;;; Q&A/code/essay filler sessions without hardcoding any domain/site rules.
(def (ics-blind-dred-build-gate-prompt (sess : ics-memory-bench-session)) => :string
  (let* ((u-lines
           (let lp ((ts (ics-memory-bench-session-turns sess)) (k 0) (acc '()))
             (if (or (null? ts) (fx>= k 10))
               (reverse acc)
               (let ((t (car ts)))
                 (if (string-ci=? (car t) "user")
                   (lp (cdr ts) (fx+ k 1)
                       (cons (string-append "Turn " (number->string (fx+ k 1)) ": "
                                            (%clip-turn-for-ingest (cdr t) 180))
                             acc))
                   (lp (cdr ts) k acc))))))
         (specs
           (list (make-org-section-spec
                   1 "Persistent State Gate"
                   properties: '(("ID" . "epistemic_gate_anchor")
                                 ("EMUU_STRATUM" . "0"))
                   body: "Does ANY user turn below state a concrete personal/project fact, name, habit, schedule, preference, update, dependency, quote to remember, or deletion request about the user or their team/project? (Reply NO only for generic Q&A, coding exercises, translations, essays, or general knowledge with no persistent user/project state.) Reply ONLY YES or NO.")
                 (make-org-section-spec
                   1 "USER TURNS"
                   properties: '(("ID" . "epistemic_gate_turns")
                                 ("EMUU_STRATUM" . "2"))
                   body: (string-join u-lines "\n")))))
    (%apply-org-appends "" specs)))

;;; Instantiates the declarative `memory-ingest-template.org` (or a model-extended
;;; child ingest template passed via `ingest-template-org:`) strictly through
;;; `orgize` (`make-org-section-spec` + `org-edit-append-section` + `org-apply-edits`).
(def (ics-blind-dred-build-ingest-prompt
       (st : ics-blind-dred-store)
       (sess : ics-memory-bench-session)
       ingest-template-org: (tmpl-org : :t := #f)
       user-turns:          (turns-opt : :t := #f)) => :string
  (let* ((base-tmpl (if (and (string? tmpl-org) (fx> (string-length (string-trim tmpl-org)) 0))
                      tmpl-org
                      (epistemic-memory-ingest-template-org)))
         (known     (c4-stable-sort (hash-keys (ics-blind-dred-store-known-entities st)) string<?))
         (raw-turns (if (list? turns-opt)
                      turns-opt
                      (let lp ((ts (ics-memory-bench-session-turns sess)) (emitted 0) (acc '()))
                        (if (or (null? ts) (fx>= emitted 12))
                          (reverse acc)
                          (let ((t (car ts)))
                            (if (string-ci=? (car t) "user")
                              (lp (cdr ts) (fx+ emitted 1) (cons (cdr t) acc))
                              (lp (cdr ts) emitted acc)))))))
         (turn-lines
           (let lp ((ts raw-turns) (idx 1) (acc '()))
             (if (null? ts)
               (reverse acc)
               (lp (cdr ts) (fx+ idx 1)
                   (cons (string-append "Turn " (number->string idx) ": "
                                        (%clip-turn-for-ingest (car ts) 380))
                         acc)))))
         (specs
           (append
             (if (pair? known)
               (list (make-org-section-spec
                       1 "KNOWN ENTITIES"
                       properties: '(("ID" . "epistemic_known_entities")
                                     ("EMUU_STRATUM" . "1")
                                     ("C4_RANK" . "10"))
                       body: (string-join known ", ")))
               '())
             (list (make-org-section-spec
                     1 "USER TURNS"
                     properties: '(("ID" . "epistemic_ingest_turns")
                                   ("EMUU_STRATUM" . "2"))
                     body: (string-join
                             (append turn-lines
                                     (list "--- END OF MEMORY SECTIONS ---"
                                           "ORG_GQL:"))
                             "\n"))))))
    (%apply-org-appends base-tmpl specs)))

;; ============================================================================
;; 4. Pure Algebraic Delta Application & Stage-2 `:gerbil-ascent` 4-Stratum DReD
;; ============================================================================

(def (%record-deltas! (st : ics-blind-dred-store) (sid : :string) facts deps rules chgs dels quotes)
  (let ((vht (ics-blind-dred-store-entity-value->name st))
        (kht (ics-blind-dred-store-known-entities st))
        (sht (ics-blind-dred-store-epistemic-session-ids st))
        (any? (or (pair? facts) (pair? deps) (pair? rules)
                  (pair? chgs) (pair? dels) (pair? quotes))))
    (when (and any? (fx> (string-length sid) 0))
      (hash-put! sht sid #t))
    (for-each
      (lambda (f)
        (let ((e (ics-epistemic-normalize-key (car f))) (v (cadr f)))
          (hash-put! kht e #t)
          (when (and (string? v) (fx>= (string-length v) 3))
            (hash-put! vht (string-downcase v) e))
          (ics-blind-dred-store-base-facts-set!
            st (cons (list e v (caddr f) (cadddr f)) (ics-blind-dred-store-base-facts st)))))
      facts)
    (for-each
      (lambda (d)
        (let ((edge (cons (ics-epistemic-normalize-key (car d))
                          (ics-epistemic-normalize-key (cdr d)))))
          (hash-put! kht (car edge) #t) (hash-put! kht (cdr edge) #t)
          (unless (member edge (ics-blind-dred-store-dep-edges st))
            (ics-blind-dred-store-dep-edges-set! st (cons edge (ics-blind-dred-store-dep-edges st))))))
      deps)
    (for-each
      (lambda (r)
        (let ((src (ics-epistemic-normalize-key (car r)))
              (dst (ics-epistemic-normalize-key (cadr r)))
              (nv  (caddr r)))
          (hash-put! kht src #t) (hash-put! kht dst #t)
          (unless (member (cons src dst) (ics-blind-dred-store-dep-edges st))
            (ics-blind-dred-store-dep-edges-set! st (cons (cons src dst) (ics-blind-dred-store-dep-edges st))))
          (ics-blind-dred-store-cond-rules-set! st (cons (list src dst nv) (ics-blind-dred-store-cond-rules st)))))
      rules)
    (for-each
      (lambda (c)
        (let ((e (ics-epistemic-normalize-key (car c))))
          (hash-put! kht e #t)
          (ics-blind-dred-store-changed-entities-set!
            st (cons (cons e (cdr c)) (ics-blind-dred-store-changed-entities st)))))
      chgs)
    (for-each
      (lambda (d)
        (let ((e (ics-epistemic-normalize-key (car d))))
          (hash-put! kht e #t)
          (ics-blind-dred-store-tombstones-set!
            st (cons (cons e (cdr d)) (ics-blind-dred-store-tombstones st)))))
      dels)
    (for-each
      (lambda (q)
        (ics-blind-dred-store-verbatim-quotes-set!
          st (cons q (ics-blind-dred-store-verbatim-quotes st))))
      quotes)
    (when any?
      (ics-blind-dred-store-fact-dred-receipt-set! st #f)
      (ics-blind-dred-store-version-receipt-set! st #f))))

(def (ics-epistemic-ledger-apply-delta!
       (st : ics-blind-dred-store)
       sid:             (sid : :string := "")
       ts:              (ts : :integer := 0)
       facts:           (facts : :list := '())
       dependencies:    (deps : :list := '())
       rules:           (rules : :list := '())
       changes:         (chgs : :list := '())
       deletions:       (dels : :list := '())
       verbatim-quotes: (quotes : :list := '()))
  (ics-blind-dred-store-max-valid-ts-set! st (max (ics-blind-dred-store-max-valid-ts st) ts))
  (let ((norm-facts (map (lambda (f) (if (fx>= (length f) 4) f (list (car f) (cadr f) ts sid))) facts))
        (norm-chgs  (map (lambda (c) (if (fx>= (length c) 5) c (list (car c) (cadr c) "" ts sid))) chgs))
        (norm-dels  (map (lambda (d) (if (fx>= (length d) 4) d (list (car d) (cadr d) ts sid))) dels))
        (norm-qs    (map (lambda (q) (if (fx>= (length q) 4) q (list (car q) (cadr q) ts sid))) quotes)))
    (let ((extra-chg-facts (map (lambda (c) (list (car c) (cadr c) (cadddr c) (car (cddddr c)))) norm-chgs)))
      (%record-deltas! st sid (append norm-facts extra-chg-facts) deps rules norm-chgs norm-dels norm-qs))))

(def (ics-epistemic-ledger-apply-json!
       (st : ics-blind-dred-store)
       (raw-json : :string)
       sid: (sid : :string := "")
       ts:  (ts : :integer := 0))
  (ics-blind-dred-store-max-valid-ts-set! st (max (ics-blind-dred-store-max-valid-ts st) ts))
  (let-values (((lf ld lr lc ldel lq)
                (ics-org-gql-parse-legacy-json raw-json (ics-blind-dred-store-entity-value->name st) ts sid)))
    (%record-deltas! st sid lf ld lr lc ldel lq)))

;;; Native Org-Agenda + ISO/IEC 39075:2024 GQL AST ingestion entrypoint:
;;; parses model-emitted Org headlines (`ACTIVE`, `UPDATED`, `RETRACTED`, `:verbatim:`)
;;; and `#+BEGIN_SRC gql` `INSERT` statements strictly via `ast-auto-repair` +
;;; `org-scan-projection-document` + `:gerbil-parser` `parse-gql` AST.
;;; Returns the list of any unresolved `ics-gql-ast-diagnostic` items (`'()` when clean).
(def (ics-epistemic-ledger-apply-org-gql!
       (st : ics-blind-dred-store)
       (raw-org-gql : :string)
       sid: (sid : :string := "")
       ts:  (ts : :integer := 0)) => :list
  (ics-blind-dred-store-max-valid-ts-set! st (max (ics-blind-dred-store-max-valid-ts st) ts))
  (let-values (((lf ld lr lc ldel lq diags)
                (ics-org-gql-parse-delta-document
                  raw-org-gql (ics-blind-dred-store-entity-value->name st) ts sid)))
    (%record-deltas! st sid lf ld lr lc ldel lq)
    diags))

(def (%looks-like-json-reply? (raw : :string)) => :boolean
  (let ((t (string-trim raw)))
    (and (fx> (string-length t) 0) (char=? (string-ref t 0) #\{))))

(def (%chunk-list (xs : :list) (chunk-size : :fixnum)) => :list
  (if (or (null? xs) (fx<= chunk-size 0))
    '()
    (let lp ((rest xs) (cur '()) (k 0) (acc '()))
      (cond
        ((null? rest)
         (reverse (if (pair? cur) (cons (reverse cur) acc) acc)))
        ((fx>= k chunk-size)
         (lp rest '() 0 (cons (reverse cur) acc)))
        (else
         (lp (cdr rest) (cons (car rest) cur) (fx+ k 1) acc))))))

(def (%format-gql-repair-diagnostics (diags : :list)) => :string
  (string-join
    (map (lambda (d)
           (string-append "- " (ics-gql-ast-diagnostic-message d)
                          "\n" (ics-gql-ast-diagnostic-caret-snippet d)))
         diags)
    "\n"))

(def (%gate-replied-yes? (raw : :string)) => :boolean
  (let ((t (string-trim raw)))
    (and (fx>= (string-length t) 3)
         (string-ci=? (substring t 0 3) "YES"))))

(def (ics-blind-dred-ingest-session!
       (st : ics-blind-dred-store)
       (sess : ics-memory-bench-session)
       ingest-llm-fn:       (llm-fn : :t := #f)
       gate-llm-fn:         (gate-fn : :t := #f)
       ingest-template-org: (tmpl-org : :t := #f)
       max-turns-per-chunk: (chunk-sz : :fixnum := 2))
  (let ((ts  (ics-memory-bench-session-valid-from-ts sess))
        (sid (ics-memory-bench-session-session-id sess)))
    (ics-blind-dred-store-max-valid-ts-set!
      st (max (ics-blind-dred-store-max-valid-ts st) ts))
    (when (procedure? llm-fn)
      (let* ((admitted?
               (if (procedure? gate-fn)
                 (let ((graw (gate-fn (ics-blind-dred-build-gate-prompt sess))))
                   (ics-blind-dred-store-ingest-llm-calls-set!
                     st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                   (%gate-replied-yes? (if (string? graw) graw "")))
                 #t)))
        (when admitted?
          (let* ((user-turns
                   (let lp ((ts (ics-memory-bench-session-turns sess)) (acc '()))
                     (if (null? ts)
                       (reverse acc)
                       (let ((t (car ts)))
                         (lp (cdr ts) (if (string-ci=? (car t) "user") (cons (cdr t) acc) acc))))))
                 (chunks (%chunk-list user-turns (max 1 chunk-sz))))
            (for-each
              (lambda (chunk-turns)
                (let* ((prompt (ics-blind-dred-build-ingest-prompt
                                 st sess ingest-template-org: tmpl-org user-turns: chunk-turns))
                       (raw0   (llm-fn prompt))
                       (s0     (if (string? raw0) raw0 "")))
                  (ics-blind-dred-store-ingest-llm-calls-set!
                    st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                  (if (%looks-like-json-reply? s0)
                    ;; Backwards-compatible JSON path with 1-step schema self-repair
                    (let ((final
                            (if (ics-org-gql-json-violates-schema? s0)
                              (let* ((diag (string-append
                                             prompt
                                             "\nCONTRACT REPAIR DIAGNOSTIC: Re-emit strictly using ONLY top-level keys: facts, dependencies, rules, changes, deletions, verbatim_quotes.\nPrior output:\n"
                                             s0 "\nRepaired JSON:\n"))
                                     (raw1 (llm-fn diag)))
                                (ics-blind-dred-store-ingest-llm-calls-set!
                                  st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                                (if (string? raw1) raw1 s0))
                              s0)))
                      (ics-epistemic-ledger-apply-json! st final sid: sid ts: ts))
                    ;; Native Org-Agenda + ISO GQL AST path with bounded 1-step Tier-3 GQL repair (`Theorem 76`)
                    (let ((gql-diags (ics-epistemic-ledger-apply-org-gql! st s0 sid: sid ts: ts)))
                      (when (pair? gql-diags)
                        (let* ((diag-prompt
                                 (string-append
                                   prompt
                                   "\nORG-CONTRACT ISO GQL AST REPAIR DIAGNOSTIC:\n"
                                   (%format-gql-repair-diagnostics gql-diags)
                                   "\nRe-emit ONLY the repaired `#+BEGIN_SRC gql` block using valid ISO/IEC 39075:2024 syntax:\n"
                                   "INSERT (:Entity {id: '<dep>'})-[:DEPENDS_ON]->(:Entity {id: '<up>'});\n"
                                   "INSERT (:Entity {id: '<dep>'})-[:DEPENDS_ON {on_change: '<val>'}]->(:Entity {id: '<up>'});\n"
                                   "Prior output:\n" s0 "\nRepaired ORG_GQL:\n"))
                               (raw1 (llm-fn diag-prompt)))
                          (ics-blind-dred-store-ingest-llm-calls-set!
                            st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                          (when (and (string? raw1) (not (%looks-like-json-reply? raw1)))
                            (ics-epistemic-ledger-apply-org-gql! st raw1 sid: sid ts: ts))))))))
              chunks)))))))

(def (ics-blind-dred-materialize! (st : ics-blind-dred-store))
  (let* ((chron-facts (reverse (ics-blind-dred-store-base-facts st)))
         (chgs        (reverse (ics-blind-dred-store-changed-entities st)))
         (tombs       (reverse (ics-blind-dred-store-tombstones st)))
         (deps        (reverse (ics-blind-dred-store-dep-edges st)))
         (rules       (reverse (ics-blind-dred-store-cond-rules st)))
         (base-ht     (make-hash-table))
         (base-pairs  '())
         (ver-facts   '())
         (chg-names   '())
         (tomb-names  '()))
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)) (ts (caddr f)))
          (unless (hash-key? base-ht e) (hash-put! base-ht e v))
          (set! ver-facts (cons (list e v ts) ver-facts))))
      chron-facts)
    (hash-for-each (lambda (e v) (set! base-pairs (cons (cons e v) base-pairs))) base-ht)
    (for-each (lambda (c) (unless (member (car c) chg-names) (set! chg-names (cons (car c) chg-names)))) chgs)
    (for-each (lambda (d) (unless (member (car d) tomb-names) (set! tomb-names (cons (car d) tomb-names)))) tombs)
    (let* ((dred-rec (ics-ascent-derive-stratified-fact-ledger
                       deps base-pairs rules chg-names tomb-names))
           (ver-rec  (ics-ascent-derive-bitemporal-version-lattice
                       (reverse ver-facts)
                       (max 999999999999 (ics-blind-dred-store-max-valid-ts st)))))
      (ics-blind-dred-store-fact-dred-receipt-set! st dred-rec)
      (ics-blind-dred-store-version-receipt-set! st ver-rec)
      (values dred-rec ver-rec))))

;; ============================================================================
;; 5. Stage-3 `orgize` AST Materialization over Extensible Org Template
;; ============================================================================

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

(def (%collect-all-deleted-secrets (st : ics-blind-dred-store)) => :list
  (let ((tomb-ents (make-hash-table)) (sec-ht (make-hash-table)) (out '()))
    (for-each
      (lambda (d)
        (let ((e (car d)) (dv (cadr d)))
          (hash-put! tomb-ents e #t)
          (when (and (string? dv) (fx>= (string-length dv) 2) (not (hash-key? sec-ht dv)))
            (hash-put! sec-ht dv #t) (set! out (cons dv out)))))
      (ics-blind-dred-store-tombstones st))
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)))
          (when (and (hash-key? tomb-ents e) (string? v) (fx>= (string-length v) 2)
                     (not (hash-key? sec-ht v)))
            (hash-put! sec-ht v #t) (set! out (cons v out)))))
      (ics-blind-dred-store-base-facts st))
    (reverse out)))

(def (%sanitize-gql-str (s : :string)) => :string
  (let ((n (string-length s)) (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (if (or (char=? c #\') (char=? c #\\))
          (begin (write-char #\\ os) (write-char c os))
          (write-char c os))))
    (get-output-string os)))

(def (%render-gql-relations-block (deps : :list) (rules : :list)) => :string
  (let ((lines (list "#+NAME: epistemic-relations-gql"
                     "#+BEGIN_SRC gql :slot relations :dialect iso-39075"
                     "-- Causal graph & conditional future rules (apply ONLY after upstream changes; active values are above):")))
    (for-each
      (lambda (d)
        (set! lines
          (append lines
                  (list (string-append
                          "INSERT (:Entity {id: '" (%sanitize-gql-str (cdr d))
                          "'})-[:DEPENDS_ON]->(:Entity {id: '" (%sanitize-gql-str (car d)) "'});")))))
      deps)
    (for-each
      (lambda (r)
        (set! lines
          (append lines
                  (list (string-append
                          "INSERT (:Entity {id: '" (%sanitize-gql-str (car r))
                          "'})-[:CASCADES_TO {new_value: '" (%sanitize-gql-str (caddr r))
                          "'}]->(:Entity {id: '" (%sanitize-gql-str (cadr r)) "'});")))))
      rules)
    (string-join (append lines (list "#+END_SRC")) "\n")))

;;; Materializes the 4-Stratum Ascent DReD state directly into Org-mode native
;;; Agenda planning (`SCHEDULED:` / `CLOSED:`), `[#A/#B/#C]` authority cookies,
;;; hierarchical `:tags:`, `:LOGBOOK:` version evolution, and a first-class
;;; `#+BEGIN_SRC gql` ISO GQL relational slot strictly via `orgize` AST editing
;;; (`ZERO` `display` Org concatenation, `ZERO` ad-hoc `:PROPERTIES:` relations!):
(def (ics-blind-dred-render-context
       (st : ics-blind-dred-store)
       memory-template-org: (tmpl-org : :t := #f)
       section-level:       (lvl : :fixnum := 2)) => :string
  (let-values (((dred ver)
                (if (and (ics-ascent-fact-dred-receipt? (ics-blind-dred-store-fact-dred-receipt st))
                         (ics-ascent-bitemporal-version-receipt? (ics-blind-dred-store-version-receipt st)))
                  (values (ics-blind-dred-store-fact-dred-receipt st)
                          (ics-blind-dred-store-version-receipt st))
                  (ics-blind-dred-materialize! st))))
    (let* ((secrets  (%collect-all-deleted-secrets st))
           (cas      (c4-stable-sort (ics-ascent-fact-dred-receipt-cascaded-atoms dred)
                                     (lambda (a b) (string<? (car a) (car b)))))
           (act      (ics-ascent-fact-dred-receipt-active-atoms dred))
           (absn     (c4-stable-sort (ics-ascent-fact-dred-receipt-absent-entities dred) string<?))
           (tomb     (c4-stable-sort (ics-ascent-fact-dred-receipt-tombstoned-entities dred) string<?))
           (deps     (reverse (ics-blind-dred-store-dep-edges st)))
           (rules    (reverse (ics-blind-dred-store-cond-rules st)))
           (max-vt   (ics-blind-dred-store-max-valid-ts st))
           (ts-act   (if (> max-vt 100000000) (epistemic-org-format-timestamp max-vt active?: #t) #f))
           (ts-inact (if (> max-vt 100000000) (epistemic-org-format-timestamp max-vt active?: #f) #f))
           (chg-ht   (let ((h (make-hash-table)))
                       (for-each (lambda (c) (hash-put! h (car c) (cadr c)))
                                 (reverse (ics-blind-dred-store-changed-entities st))) h))
           (cas-ht   (let ((h (make-hash-table))) (for-each (lambda (p) (hash-put! h (car p) (cdr p))) cas) h))
           (tomb-ht  (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) tomb) h))
           (abs-ht   (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) absn) h))
           (lat-ht   (let ((h (make-hash-table)))
                       (for-each (lambda (t) (hash-put! h (car t) (cadr t)))
                                 (ics-ascent-bitemporal-version-receipt-latest-versions ver)) h))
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
      ;; Theorem 115: First-Class AGM Tombstones emitted FIRST with native Org
      ;; `RETRACTED [#A] :@tombstone:noexport:` + `CLOSED: [ts]` planning!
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
      ;; First-Class ISO GQL Relational & Causal Graph Slot (`#+BEGIN_SRC gql`)!
      (when (or (pair? deps) (pair? rules))
        (push-sec! "ACTIVE" 2 '("causal")
                   "dred_gql_relations"
                   "RELATIONAL & CAUSAL GRAPH (ISO GQL)"
                   '()
                   (list (%render-gql-relations-block deps rules))))
      (let ((qs (reverse (ics-blind-dred-store-verbatim-quotes st))))
        (push-sec! "ACTIVE" 3 '("@sediment" "verbatim")
                   "dred_verbatim_quotes"
                   "VERBATIM EXACT-RECALL QUOTES"
                   '()
                   (map (lambda (q) (string-append "- \"" (cadr q) "\"")) qs)))
      (let* ((base-doc (if (and (string? tmpl-org) (fx> (string-length (string-trim tmpl-org)) 0))
                         tmpl-org
                         (if (fx= lvl 1)
                           (epistemic-memory-seed-template-org)
                           "")))
             (rendered (%apply-org-appends base-doc (reverse specs))))
        (ics-blind-dred-redact-text rendered secrets)))))
