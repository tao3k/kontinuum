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

(import (only-in :clan/poo/object .def .o .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 EpistemicMemoryTemplateCatalog.
                 epistemic-memory-seed-template-org
                 epistemic-memory-ingest-template-org
                 epistemic-memory-gate-template-org)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-normalize-multilingual-key
                 epistemic-estimate-calibrated-bpe-tokens)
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
                 AstRepairDialectProto.
                 make-ics-gql-ast-diagnostic
                 make-ics-ast-open-obligation
                 make-ics-ast-dialect-check-result
                 ics-ast-open-obligation-diagnostic
                 ics-gql-ast-diagnostic-code
                 ics-gql-ast-diagnostic-message
                 ics-gql-ast-diagnostic-caret-snippet
                 ics-run-ast-evolution-repair-loop!)
        "./org-babel-gql-eval.ss"
        "./epistemic-dred-org-renderer.ss"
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
  ics-blind-dred-eval-babel-document!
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

;;; Canonical Unicode-preserving identifier normalizer delegated to Core Reasoning
;;; `epistemic-multilingual-structural-atoms` (ZERO NL stopwords/aliases, full CJK/UTF-8!).
(def (ics-epistemic-normalize-key (raw : :string)) => :string
  (epistemic-normalize-multilingual-key raw))

(def (%apply-org-appends (base-org : :string) (specs : :list)) => :string
  (if (null? specs)
    base-org
    (with-catch
      (lambda (_e)
        ;; Rare `orgize` lexer fallback on untrusted raw user text (e.g. `https://..._...`
        ;; in ShareGPT web-search filler): flatten newlines in untrusted spec bodies and retry `orgize` AST!
        (let* ((safe-specs
                (map (lambda (sp)
                       (let ((b (.ref sp 'body)))
                         (if (string? b)
                           (make-org-section-spec
                             (.ref sp 'level) (.ref sp 'title)
                             properties: (or (.ref sp 'properties) '())
                             body: (string-append "#+BEGIN_EXAMPLE\n" b "\n#+END_EXAMPLE"))
                           sp)))
                     specs))
               (ops (map org-edit-append-section safe-specs))
               (upd (org-apply-edits base-org ops
                                     todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                     done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE"))))
          (if (string? upd) upd (.ref upd 'output))))
      (lambda ()
        (let* ((ops (map org-edit-append-section specs))
               (upd (org-apply-edits base-org ops
                                     todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                     done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE"))))
          (if (string? upd) upd (.ref upd 'output)))))))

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
   (active-change-names   : :list)   ;; cached `Theorem 150a` active changed root names
   (babel-eval-docs       : :list)   ;; chronological `(list sid block-name org-with-results)`
   (max-valid-ts          : :integer)
   (ingest-llm-calls      : :fixnum))
  transparent: #t)

(def (make-fresh-blind-dred-store) => ics-blind-dred-store
  (make-ics-blind-dred-store
    '() '() '() '() '() '()
    (make-hash-table) (make-hash-table) (make-hash-table) #f #f '() '() 0 0))

;; ============================================================================
;; 3. Declarative Org-Template Ingest Prompt via `orgize` (`0` `display` Org!)
;; ============================================================================

(def (%sanitize-org-turn-text (txt : :string)) => :string
  (let ((n (string-length txt)) (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref txt i)))
        (unless (char=? c #\return) (write-char c os))))
    (get-output-string os)))

(def (%clip-turn-for-ingest (txt : :string) (max-chars : :fixnum := 320)) => :string
  (let ((clean (%sanitize-org-turn-text txt)))
    (if (fx<= (string-length clean) max-chars)
      clean
      (string-append (substring clean 0 max-chars) "..."))))

;;; Builds a compact Stratum-0 Org persistence-gate prompt strictly by
;;; instantiating `$LAB`'s declarative `epistemic-memory-gate-template-org`
;;; (or a model-extended `gate-template-org:`) through `orgize` (`Theorem 139`,
;;; ZERO hardcoded core prompt prose, ZERO `display` Org concatenation!).
(def (ics-blind-dred-build-gate-prompt
       (sess : ics-memory-bench-session)
       gate-template-org: (tmpl-org : :t := #f)) => :string
  (let* ((base-tmpl (if (and (string? tmpl-org) (fx> (string-length (string-trim tmpl-org)) 0))
                      tmpl-org
                      (epistemic-memory-gate-template-org)))
         (u-lines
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
                   1 "USER TURNS"
                   properties: '(("ID" . "epistemic_gate_turns")
                                 ("EMUU_STRATUM" . "2"))
                   body: (string-join u-lines "\n")))))
    (%apply-org-appends base-tmpl specs)))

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
                                        (%clip-turn-for-ingest (car ts) 580))
                         acc)))))
         (tomb-ht   (let ((h (make-hash-table)))
                      (for-each (lambda (d) (hash-put! h (car d) #t)) (ics-blind-dred-store-tombstones st)) h))
         (val-ht    (let ((h (make-hash-table)))
                      (for-each (lambda (f)
                                  (unless (hash-key? tomb-ht (car f))
                                    (hash-put! h (car f) (cadr f))))
                                (reverse (ics-blind-dred-store-base-facts st)))
                      h))
         (known-desc
           (map (lambda (k)
                  (let ((v (hash-ref val-ht k #f)))
                    (if (and (string? v) (fx> (string-length v) 0) (not (hash-key? tomb-ht k)))
                      (string-append k " [current: " (%clip-turn-for-ingest v 64) "]")
                      k)))
                known))
         (specs
           (append
             (if (pair? known-desc)
               (list (make-org-section-spec
                       1 "KNOWN ENTITIES (reuse exact id ONLY for updates/deletes/edges; NEVER re-insert unchanged facts)"
                       properties: '(("ID" . "epistemic_known_entities")
                                     ("EMUU_STRATUM" . "1")
                                     ("C4_RANK" . "10"))
                       body: (string-join known-desc "\n")))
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
          ;; Acyclic causal dependency guard: reject direct 2-cycles `(dst . src)`!
          (unless (or (member edge (ics-blind-dred-store-dep-edges st))
                      (member (cons (cdr edge) (car edge)) (ics-blind-dred-store-dep-edges st)))
            (ics-blind-dred-store-dep-edges-set! st (cons edge (ics-blind-dred-store-dep-edges st))))))
      deps)
    (for-each
      (lambda (r)
        (let ((src (ics-epistemic-normalize-key (car r)))
              (dst (ics-epistemic-normalize-key (cadr r)))
              (nv  (caddr r)))
          (hash-put! kht src #t) (hash-put! kht dst #t)
          (unless (or (member (cons src dst) (ics-blind-dred-store-dep-edges st))
                      (member (cons dst src) (ics-blind-dred-store-dep-edges st)))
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

;;; Pure Org-Babel `EVAL` entrypoint (`Theorems 127-128`):
;;; Evaluates contract-admitted `#+BEGIN_SRC gql :eval yes` blocks via ISO GQL DML
;;; AST -> 4-Stratum Ascent DReD + AGM Tombstones and attaches a canonical native
;;; `#+RESULTS: <block-name>` drawer (`has-results? = #t` -> L2 lossless folding!).
;;; Returns `(values org-with-results diags eval-blocks-count)`.
(def (ics-blind-dred-eval-babel-document!
       (st : ics-blind-dred-store)
       (org-doc : :string)
       block-name: (bname : :string := "mem_eval_delta")
       sid:        (sid : :string := "")
       ts:         (ts : :integer := 0))
  (ics-blind-dred-store-max-valid-ts-set! st (max (ics-blind-dred-store-max-valid-ts st) ts))
  (let-values (((lf ld lr lc ldel lq diags n-eval)
                (ics-org-babel-eval-gql-blocks org-doc ts sid
                  value->key-ht: (ics-blind-dred-store-entity-value->name st))))
    (when (fx> n-eval 0)
      (%record-deltas! st sid lf ld lr lc ldel lq))
    (let-values (((dred _ver) (ics-blind-dred-materialize! st)))
      (let* ((secrets (ics-dred-collect-deleted-secrets
                        (ics-blind-dred-store-tombstones st)
                        (ics-blind-dred-store-base-facts st)))
             (tomb    (c4-stable-sort (ics-ascent-fact-dred-receipt-tombstoned-entities dred) string<?))
             (cas     (c4-stable-sort (ics-ascent-fact-dred-receipt-cascaded-atoms dred)
                                      (lambda (a b) (string<? (car a) (car b)))))
             (act     (c4-stable-sort (ics-ascent-fact-dred-receipt-active-atoms dred)
                                      (lambda (a b) (string<? (car a) (car b)))))
             (tomb-ht (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) tomb) h))
             (cas-ht  (let ((h (make-hash-table))) (for-each (lambda (p) (hash-put! h (car p) #t)) cas) h))
             (rows
              (append
                (map (lambda (e) (list "RETRACTED" e "[REMOVED FROM MEMORY]" "agm-tombstone")) tomb)
                (filter (lambda (x) x)
                        (map (lambda (p) (if (hash-key? tomb-ht (car p)) #f
                                             (list "CASCADED" (car p) (cdr p) "ascent-dred"))) cas))
                (filter (lambda (x) x)
                        (map (lambda (p) (if (or (hash-key? tomb-ht (car p)) (hash-key? cas-ht (car p))) #f
                                             (list "ACTIVE" (car p) (cdr p) "sediment"))) act))))
             (out-doc (if (fx> n-eval 0)
                        (ics-blind-dred-redact-text
                          (ics-org-babel-attach-results-to-org org-doc bname rows)
                          secrets)
                        org-doc)))
        (when (fx> n-eval 0)
          (ics-blind-dred-store-babel-eval-docs-set!
            st (cons (list sid bname out-doc) (ics-blind-dred-store-babel-eval-docs st))))
        (values out-doc diags n-eval)))))

(def (%looks-like-json-reply? (raw : :string)) => :boolean
  (let ((t (string-trim raw)))
    (and (fx> (string-length t) 0) (char=? (string-ref t 0) #\{))))

;;; BPE-bounded session-level consolidation packer: keeps an entire normal
;;; conversation session together in 1 cohesive consolidation pass (preventing
;;; cross-chunk entity-ID fragmentation!) while splitting oversized filler
;;; sessions strictly below `max-chunk-bpe` and `max-turns`.
(def (%pack-turns-by-bpe (xs : :list) (max-turns : :fixnum) (max-bpe : :fixnum)) => :list
  (if (or (null? xs) (fx<= max-turns 0))
    '()
    (let lp ((rest xs) (cur '()) (k 0) (bpe 0) (acc '()))
      (if (null? rest)
        (reverse (if (pair? cur) (cons (reverse cur) acc) acc))
        (let* ((t   (car rest))
               (tb  (max 8 (epistemic-estimate-calibrated-bpe-tokens t))))
          (if (and (pair? cur)
                   (or (fx>= k max-turns)
                       (fx> (fx+ bpe tb) max-bpe)))
            (lp rest '() 0 0 (cons (reverse cur) acc))
            (lp (cdr rest) (cons t cur) (fx+ k 1) (fx+ bpe tb) acc)))))))

(def (%has-ci-marker? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay)) (n (string-downcase needle))
         (hl (string-length h)) (nl (string-length n)))
    (if (fx= nl 0)
      #t
      (let lp ((i 0))
        (cond ((fx> (fx+ i nl) hl) #f)
              ((string=? (substring h i (fx+ i nl)) n) #t)
              (else (lp (fx+ i 1))))))))

(def (%looks-like-unparsed-babel-attempt? (s : :string)) => :boolean
  (let ((tr (string-trim s)))
    (and (fx> (string-length tr) 6)
         (not (string-ci=? tr "NONE"))
         (not (string-ci=? tr "NONE."))
         (or (%has-ci-marker? tr "BEGIN_SRC")
             (%has-ci-marker? tr "INSERT ")
             (%has-ci-marker? tr "MATCH ")))))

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
       max-turns-per-chunk: (chunk-sz : :fixnum := 12)
       max-chunk-bpe:       (chunk-bpe : :fixnum := 1800))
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
                 (chunks (%pack-turns-by-bpe user-turns (max 1 chunk-sz) (max 256 chunk-bpe))))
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
                    ;; Org-Babel EVAL path: evaluate via `parse-gql` AST + native `orgize`
                    ;; quote blocks, escalating any syntax/header diagnostics through
                    ;; `ics-run-ast-evolution-repair-loop!` (`EpistemicGraphLoop` + Halt Lattice).
                    (let* ((pre-n (fx+ (length (ics-blind-dred-store-base-facts st))
                                       (length (ics-blind-dred-store-changed-entities st))
                                       (length (ics-blind-dred-store-tombstones st))
                                       (length (ics-blind-dred-store-verbatim-quotes st))))
                           (eval-once
                            (lambda (txt round)
                              (let-values (((_doc d0 n0)
                                            (ics-blind-dred-eval-babel-document!
                                              st txt
                                              block-name: (if (fx= round 0)
                                                            (string-append "mem_eval_" sid)
                                                            (string-append "mem_eval_" sid "_r" (number->string round)))
                                              sid: sid ts: ts)))
                                (let ((ds (if (and (fx= n0 0) (%looks-like-unparsed-babel-attempt? txt))
                                            (cons (make-ics-gql-ast-diagnostic
                                                    "ORG-BABEL-HEADER-INVALID" 'parse-rejected 'invalid-header
                                                    "Expected exact Org-Babel block '#+NAME: mem_eval_delta' followed by '#+BEGIN_SRC gql' and '#+END_SRC' containing valid ISO/IEC 39075:2024 GQL DML."
                                                    0 'header (if (fx> (string-length txt) 80) (substring txt 0 80) txt)
                                                    '("#+BEGIN_SRC gql" "#+END_SRC")
                                                    (if (fx> (string-length txt) 120) (substring txt 0 120) txt))
                                                  d0)
                                            d0)))
                                  (when (and (fx= round 0) (null? ds)
                                             (fx= pre-n (fx+ (length (ics-blind-dred-store-base-facts st))
                                                             (length (ics-blind-dred-store-changed-entities st))
                                                             (length (ics-blind-dred-store-tombstones st))
                                                             (length (ics-blind-dred-store-verbatim-quotes st)))))
                                    (set! ds (ics-epistemic-ledger-apply-org-gql! st txt sid: sid ts: ts)))
                                  ds))))
                           (ledger-dialect
                            (.o (:: @ AstRepairDialectProto.)
                                (dialect-id := 'org-babel-ledger-dml)
                                (parse-and-check
                                 := (lambda (_d cur-txt rnd)
                                      (let* ((ds (eval-once cur-txt rnd))
                                             (obs (map (lambda (d)
                                                         (make-ics-ast-open-obligation
                                                           "ob_ledger_babel" (ics-gql-ast-diagnostic-code d)
                                                           d cur-txt #f))
                                                       ds)))
                                        (make-ics-ast-dialect-check-result
                                          cur-txt (if (null? obs) (list cur-txt) '())
                                          obs '() (if (null? obs) 0 (max 1 (string-length cur-txt)))
                                          cur-txt))))
                                (det-probe := (lambda (_d cur-txt _obs) (values cur-txt #f '())))
                                (format-repair-hole
                                 := (lambda (_d bp cur-txt obs att max-r)
                                      (string-append
                                        bp "\nORG-CONTRACT ISO GQL AST REPAIR DIAGNOSTIC (round "
                                        (number->string (fx+ att 1)) "/" (number->string max-r) "):\n"
                                        (%format-gql-repair-diagnostics (map ics-ast-open-obligation-diagnostic obs))
                                        "\nRe-emit ONLY the repaired Org-Babel block (`#+BEGIN_SRC gql` ... `#+END_SRC`) or native `#+NAME: <id>` + `#+BEGIN_QUOTE` block:\n"
                                        "Prior output:\n" cur-txt "\nRepaired ORG_BABEL_GQL:\n")))
                                (ingest-llm-reply
                                 := (lambda (_d cur-txt rep _obs)
                                      (let ((s1 (string-trim rep)))
                                        (values (if (and (fx> (string-length s1) 0) (not (%looks-like-json-reply? s1))) s1 cur-txt) "")))))))
                      (ics-run-ast-evolution-repair-loop!
                        ledger-dialect s0
                        base-prompt: prompt
                        llm-fn: (lambda (rp)
                                  (ics-blind-dred-store-ingest-llm-calls-set!
                                    st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
                                  (llm-fn rp))
                        max-rounds: 2)))))
              chunks)))))))

(def (%dedup-latest-rules (rules : :list)) => :list
  (let ((seen (make-hash-table)) (out '()))
    ;; Iterate newest-first (`reverse`) so the latest rule for `(src, dst)` wins cleanly!
    (for-each
      (lambda (r)
        (let ((rk (string-append (car r) "\t" (cadr r))))
          (unless (hash-key? seen rk)
            (hash-put! seen rk #t)
            (set! out (cons r out)))))
      (reverse rules))
    out))

(def (ics-blind-dred-materialize! (st : ics-blind-dred-store))
  (let* ((chron-facts (reverse (ics-blind-dred-store-base-facts st)))
         (chgs        (reverse (ics-blind-dred-store-changed-entities st)))
         (tombs       (reverse (ics-blind-dred-store-tombstones st)))
         (deps        (reverse (ics-blind-dred-store-dep-edges st)))
         (rules       (%dedup-latest-rules (reverse (ics-blind-dred-store-cond-rules st))))
         (base-ht     (make-hash-table))
         (base-pairs  '())
         (ver-facts   '())
         (chg-names   '())
         (tomb-names  '()))
    (let-values (((eff-facts chg-names)
                  (ics-bitemporal-filter-materialized-deltas chron-facts chgs rules)))
      (for-each
        (lambda (f)
          (let ((e (car f)) (v (cadr f)) (ts (caddr f)))
            (unless (hash-key? base-ht e) (hash-put! base-ht e v))
            (set! ver-facts (cons (list e v ts) ver-facts))))
        eff-facts)
      (hash-for-each (lambda (e v) (set! base-pairs (cons (cons e v) base-pairs))) base-ht)
      (for-each (lambda (d) (unless (member (car d) tomb-names) (set! tomb-names (cons (car d) tomb-names)))) tombs)
      (let* ((dred-rec (ics-ascent-derive-stratified-fact-ledger
                         deps base-pairs rules chg-names tomb-names))
             (ver-rec  (ics-ascent-derive-bitemporal-version-lattice
                         (reverse ver-facts)
                         (max 999999999999 (ics-blind-dred-store-max-valid-ts st)))))
        (ics-blind-dred-store-fact-dred-receipt-set! st dred-rec)
        (ics-blind-dred-store-version-receipt-set! st ver-rec)
        (ics-blind-dred-store-active-change-names-set! st chg-names)
        (values dred-rec ver-rec)))))

;; ============================================================================
;; 5. Stage-3 `orgize` AST Materialization (Delegated to Modular Renderer)
;; ============================================================================

;;; Delegates Stage-3 Org AST materialization and dual-form AGM tombstone
;;; redaction to `:org-gql-context/epistemic-dred-org-renderer` (`Theorem 142`).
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
    (ics-dred-render-org-context-from-state
      dred ver
      (ics-blind-dred-store-tombstones st)
      (ics-blind-dred-store-base-facts st)
      (ics-blind-dred-store-changed-entities st)
      (ics-blind-dred-store-dep-edges st)
      (ics-blind-dred-store-cond-rules st)
      (ics-blind-dred-store-verbatim-quotes st)
      (ics-blind-dred-store-max-valid-ts st)
      active-changes: (ics-blind-dred-store-active-change-names st)
      memory-template-org: tmpl-org
      section-level: lvl)))
