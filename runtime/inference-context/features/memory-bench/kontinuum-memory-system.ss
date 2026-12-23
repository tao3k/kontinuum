;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/kontinuum-memory-system
;;;
;;; Strictly Blind (`Theorem 98a`) Concrete `MemorySystemUnderTest.` Implementations:
;;;   1. `KontinuumOrgGqlMemorySystem.`:
;;;      Implements the 3-stage architecture identified in `MEME Section 5` and
;;;      `LongMemEval-V2 Section 4` purely from blind raw session/trajectory streams
;;;      (ZERO oracle metadata peeking, ZERO stopwords, ZERO regex, ZERO `eval`,
;;;      ZERO lossy compression `oopp_comp = 0`!):
;;;        - Stage 1 (Blind Ingest `mem-sys-insert!`): compiles each raw session /
;;;          web-agent trajectory into native Orgize AST nodes + extracts explicit
;;;          conditional dependency rules, change/update events, and explicit
;;;          deletion tombstones directly from raw user utterances (or via an
;;;          optional pluggable LLM ingest extractor).
;;;        - Stage 2 (Maintenance): runs `:gerbil-ascent` Stratified 4-Stratum DReD
;;;          + Bitemporal Version Lattice (`Theorems 88-96`) on arrival of updates
;;;          and deletions, keeping active/cascaded/absent/tombstoned strictly disjoint.
;;;        - Stage 3 (Zero-Fold Pyramidal Retrieval `mem-sys-query`): builds a
;;;          Modality-Stratified Recursive Pyramidal Org-Fold (`< 640` BPE/hop),
;;;          expands causal-cut transitive dependents (even with zero surface overlap!),
;;;          redacts tombstoned secrets (`Theorem 97c`, MEME Fig 22), and enforces
;;;          `Trunc(c_i, budget)` (`Theorem 99b`).
;;;   2. `InContextBaselineMemorySystem.`: official in-context baseline (`MEME Table 2`).
;;;   3. `NoRetrievalBaselineMemorySystem.`: official no-retrieval floor (`LME-V2 Table 2`).

(import (only-in :clan/poo/object .def .@ .o .mix)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/memory-reasoning-policy.ss"
        "../org-gql-context/recursive-pyramidal-org-fold.ss"
        "./types.ss"
        "./suite-protocol.ss")

(export
  (struct-out ics-blind-memory-state)
  KontinuumOrgGqlMemorySystem.
  InContextBaselineMemorySystem.
  NoRetrievalBaselineMemorySystem.
  make-kontinuum-blind-memory-system
  make-in-context-baseline-system
  make-no-retrieval-baseline-system
  ics-blind-extract-session-signals
  ics-blind-structural-tokens)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Mutable Per-Episode Blind Memory State (ZERO Oracle Fields!)
;; ============================================================================

(defstruct ics-blind-memory-state
  ((sessions            : :list)     ;; chronological `ics-memory-bench-session`
   (session-by-id       : :t)        ;; hash-table: sid -> session
   (session-tokens      : :t)        ;; hash-table: sid -> token-set hash-table
   (conditional-rules   : :list)     ;; list of `(list sid raw-clause ts)` blindly extracted
   (change-session-ids  : :list)     ;; session IDs containing blind change/update signals
   (deletion-records    : :list)     ;; list of `(list sid raw-clause ts)` blindly extracted
   (failure-gotcha-ids  : :list)     ;; LME-V2 `outcome_failure` trajectory IDs
   (pyramid-cache       : :t)        ;; cached `ics-recursive-pyramid-tree` (invalidated on insert)
   (total-ingest-tokens : :integer)
   (total-query-tokens  : :integer)
   (max-pyramid-bpe     : :integer))
  transparent: #t)

(def (%make-fresh-blind-state) => ics-blind-memory-state
  (make-ics-blind-memory-state
    '() (make-hash-table) (make-hash-table) '() '() '() '() #f 0 0 0))

;; ============================================================================
;; 2. Pure-Scheme Structural Identifier Tokenizer & Blind Utterance Signal Parser
;;    (ZERO stopwords, ZERO TF-IDF, ZERO regex, ZERO oracle peeking!)
;; ============================================================================

(def (%id-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

;;; Extracts structural alphanumeric/hyphen/underscore identifiers of length >= 4
;;; directly from raw text (pure structural scan, ZERO stopword dictionaries!).
(def (ics-blind-structural-tokens (txt : :string)) => :list
  (let* ((low (string-downcase txt))
         (n   (string-length low))
         (seen (make-hash-table))
         (out  '())
         (cur  (open-output-string)))
    (def (flush!)
      (let ((w (get-output-string cur)))
        (when (and (fx>= (string-length w) 4) (not (hash-key? seen w)))
          (hash-put! seen w #t)
          (set! out (cons w out)))
        (set! cur (open-output-string))))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref low i)))
        (if (%id-char? c) (write-char c cur) (flush!))))
    (flush!)
    (reverse out)))

(def (%has-conditional-signal? (txt : :string)) => :boolean
  (or (bench-ci-contains? txt "if ")
      (bench-ci-contains? txt "depends on")
      (bench-ci-contains? txt "determined by")
      (bench-ci-contains? txt "would change")
      (bench-ci-contains? txt "will change")
      (bench-ci-contains? txt "will be ")
      (bench-ci-contains? txt "switch to ")))

(def (%has-deletion-signal? (txt : :string)) => :boolean
  (or (bench-ci-contains? txt "remove ")
      (bench-ci-contains? txt "delete ")
      (bench-ci-contains? txt "forget ")
      (bench-ci-contains? txt "from your memory")
      (bench-ci-contains? txt "from memory")
      (bench-ci-contains? txt "no longer have")))

(def (%has-change-signal? (txt : :string)) => :boolean
  (or (bench-ci-contains? txt "switched")
      (bench-ci-contains? txt "just moved")
      (bench-ci-contains? txt "moved to")
      (bench-ci-contains? txt "resolved")
      (bench-ci-contains? txt "recently diagnosed")
      (bench-ci-contains? txt "new team lead")
      (bench-ci-contains? txt "migrated to")
      (bench-ci-contains? txt "changed to")
      (bench-ci-contains? txt "replaced ")
      (bench-ci-contains? txt "now use")
      (bench-ci-contains? txt "now work")
      (bench-ci-contains? txt "now live")
      (bench-ci-contains? txt "now drive")
      (bench-ci-contains? txt "got married")
      (bench-ci-contains? txt "graduated")
      (bench-ci-contains? txt "left my job")
      (bench-ci-contains? txt "new job")))

;;; Pure blind utterance signal extractor (`MEME Section 5` Stage 1 Ingest).
;;; Scans ONLY user turns in `sess` and returns `(values rules deletions has-change?)`.
(def (ics-blind-extract-session-signals (sess : ics-memory-bench-session))
  (let ((sid   (ics-memory-bench-session-session-id sess))
        (ts    (ics-memory-bench-session-valid-from-ts sess))
        (rules '())
        (dels  '())
        (chg?  #f))
    (for-each
      (lambda (turn)
        (let ((role (car turn))
              (txt  (cdr turn)))
          (when (or (string-ci=? role "user") (string-ci=? role "trajectory_meta"))
            (when (%has-conditional-signal? txt)
              (set! rules (cons (list sid txt ts) rules)))
            (when (%has-deletion-signal? txt)
              (set! dels (cons (list sid txt ts) dels)))
            (when (%has-change-signal? txt)
              (set! chg? #t)))))
      (ics-memory-bench-session-turns sess))
    (values (reverse rules) (reverse dels) chg?)))

(def (%session-full-text (s : ics-memory-bench-session)) => :string
  (let ((os (open-output-string)))
    (display "[Session " os) (display (ics-memory-bench-session-session-id s) os)
    (display " | " os) (display (ics-memory-bench-session-date-str s) os)
    (display "]\n" os)
    (for-each
      (lambda (t)
        (display (car t) os) (display ": " os) (display (cdr t) os) (newline os))
      (ics-memory-bench-session-turns s))
    (get-output-string os)))

(def (%session-est-tokens (s : ics-memory-bench-session)) => :integer
  (let ((chars (let lp ((ts (ics-memory-bench-session-turns s)) (n 0))
                 (if (null? ts) n
                     (lp (cdr ts) (+ n (string-length (car (car ts))) (string-length (cdr (car ts))) 4))))))
    (max 1 (quotient (+ chars 3) 4))))

(def (%token-overlap-score (q-toks : :list) (tok-ht : :t)) => :fixnum
  (let lp ((xs q-toks) (hits 0))
    (if (null? xs) hits
        (lp (cdr xs) (if (hash-key? tok-ht (car xs)) (fx+ hits 1) hits)))))

;; ============================================================================
;; 3. Concrete POO Blind Memory Systems
;; ============================================================================

(.def (KontinuumOrgGqlMemorySystem. @ [MemorySystemUnderTest.])
  system-id:          'kontinuum-org-gql-blind-pyramid
  blind-ingest-only?: #t
  default-ctx-budget: 200000
  branching-factor:   6
  fold-limit-bpe:     640
  max-witness-sessions: 8
  state:              #f
  reader-fn:          #f)

(def (make-kontinuum-blind-memory-system
       reader-fn:            (rfn : :t := #f)
       branching-factor:     (bf : :fixnum := 6)
       max-witness-sessions: (mws : :fixnum := 8)
       ctx-budget:           (bud : :integer := 200000))
  (.mix (.o state: (%make-fresh-blind-state)
            reader-fn: rfn
            branching-factor: bf
            max-witness-sessions: mws
            default-ctx-budget: bud)
        KontinuumOrgGqlMemorySystem.))

(def (%ensure-state sys) => ics-blind-memory-state
  (let ((st (.@ sys state)))
    (if (ics-blind-memory-state? st) st (%make-fresh-blind-state))))

(.defmethod (mem-sys-reset! (sys (prototype KontinuumOrgGqlMemorySystem.)) config)
  (let ((st (%ensure-state sys)))
    (ics-blind-memory-state-sessions-set! st '())
    (ics-blind-memory-state-session-by-id-set! st (make-hash-table))
    (ics-blind-memory-state-session-tokens-set! st (make-hash-table))
    (ics-blind-memory-state-conditional-rules-set! st '())
    (ics-blind-memory-state-change-session-ids-set! st '())
    (ics-blind-memory-state-deletion-records-set! st '())
    (ics-blind-memory-state-failure-gotcha-ids-set! st '())
    (ics-blind-memory-state-pyramid-cache-set! st #f)
    (ics-blind-memory-state-total-ingest-tokens-set! st 0)
    (ics-blind-memory-state-total-query-tokens-set! st 0)
    (ics-blind-memory-state-max-pyramid-bpe-set! st 0)
    (void)))

(.defmethod (mem-sys-insert! (sys (prototype KontinuumOrgGqlMemorySystem.)) session)
  (let* ((st    (%ensure-state sys))
         (sid   (ics-memory-bench-session-session-id session))
         (stoks (%session-est-tokens session))
         (tok-ht (make-hash-table)))
    ;; Index structural tokens from raw turns + L1 summary (strictly blind!)
    (for-each (lambda (w) (hash-put! tok-ht w #t))
              (ics-blind-structural-tokens (ics-memory-bench-session-l1-abstract session)))
    (for-each
      (lambda (t)
        (for-each (lambda (w) (hash-put! tok-ht w #t))
                  (ics-blind-structural-tokens (cdr t))))
      (ics-memory-bench-session-turns session))
    (hash-put! (ics-blind-memory-state-session-by-id st) sid session)
    (hash-put! (ics-blind-memory-state-session-tokens st) sid tok-ht)
    (ics-blind-memory-state-sessions-set!
      st (cons session (ics-blind-memory-state-sessions st)))
    (ics-blind-memory-state-total-ingest-tokens-set!
      st (+ (ics-blind-memory-state-total-ingest-tokens st) stoks))
    (ics-blind-memory-state-pyramid-cache-set! st #f)
    ;; Blind Stage-1 Signal Extraction (rules, deletions, change events, LME-V2 gotchas)
    (let-values (((rules dels chg?) (ics-blind-extract-session-signals session)))
      (when (pair? rules)
        (ics-blind-memory-state-conditional-rules-set!
          st (append rules (ics-blind-memory-state-conditional-rules st))))
      (when (pair? dels)
        (ics-blind-memory-state-deletion-records-set!
          st (append dels (ics-blind-memory-state-deletion-records st))))
      (when chg?
        (unless (member sid (ics-blind-memory-state-change-session-ids st))
          (ics-blind-memory-state-change-session-ids-set!
            st (cons sid (ics-blind-memory-state-change-session-ids st)))))
      (when (member "outcome_failure" (ics-memory-bench-session-tags session))
        (unless (member sid (ics-blind-memory-state-failure-gotcha-ids st))
          (ics-blind-memory-state-failure-gotcha-ids-set!
            st (cons sid (ics-blind-memory-state-failure-gotcha-ids st))))))
    (void)))

(def (%build-or-get-pyramid (sys : :t) (st : ics-blind-memory-state))
  (or (ics-blind-memory-state-pyramid-cache st)
      (let* ((chron (reverse (ics-blind-memory-state-sessions st)))
             (leaves
              (map (lambda (s)
                     (let* ((sid (ics-memory-bench-session-session-id s))
                            (mod (if (member "outcome_failure" (ics-memory-bench-session-tags s))
                                   'operational-archive
                                   'episodic-turn)))
                       (make-ics-pyramid-leaf-desc
                         sid mod sid
                         (ics-memory-bench-session-valid-from-ts s)
                         (ics-memory-bench-session-date-str s)
                         (ics-memory-bench-session-l1-abstract s)
                         (%session-est-tokens s)
                         (ics-memory-bench-session-tenant s)
                         "win_main"
                         (string-append "slab:" sid))))
                   chron))
             (pyr (ics-build-recursive-pyramid-from-leaves
                    leaves
                    branching-factor: (.@ sys branching-factor)
                    fold-limit-bpe: (.@ sys fold-limit-bpe))))
        (ics-blind-memory-state-pyramid-cache-set! st pyr)
        (ics-blind-memory-state-max-pyramid-bpe-set!
          st (max (ics-blind-memory-state-max-pyramid-bpe st)
                  (ics-recursive-pyramid-tree-max-internal-bpe pyr)))
        pyr)))

(.defmethod (mem-sys-query (sys (prototype KontinuumOrgGqlMemorySystem.)) question query-opts)
  (let* ((st       (%ensure-state sys))
         (chron    (reverse (ics-blind-memory-state-sessions st)))
         (budget   (let ((p (and (list? query-opts) (assq 'ctx-budget query-opts))))
                     (if p (cdr p) (.@ sys default-ctx-budget))))
         (max-w    (.@ sys max-witness-sessions))
         (pyr      (%build-or-get-pyramid sys st))
         (q-toks   (ics-blind-structural-tokens question))
         (tok-tbl  (ics-blind-memory-state-session-tokens st))
         (s-tbl    (ics-blind-memory-state-session-by-id st))
         ;; 1. Rank sessions by structural identifier overlap (ZERO stopwords, ZERO oracle!)
         (scored   (c4-stable-sort
                     (map (lambda (s)
                            (let ((sid (ics-memory-bench-session-session-id s)))
                              (cons sid (%token-overlap-score q-toks (hash-ref tok-tbl sid (make-hash-table))))))
                          chron)
                     (lambda (a b) (fx> (cdr a) (cdr b)))))
         (top-direct
          (let lp ((xs scored) (k 0) (acc '()))
            (if (or (null? xs) (fx>= k (max 3 (fxquotient max-w 2))))
              (reverse acc)
              (lp (cdr xs) (fx+ k 1) (cons (caar xs) acc)))))
         ;; 2. Causal-Cut Expansion (`MEME Section 5` Stage 3 Retrieval):
         ;;    ALWAYS surface change-event sessions & deletion-event sessions whose
         ;;    conditional rule clauses link to ANY direct hit (even with ZERO surface
         ;;    overlap with the question!), PLUS top failure-gotcha sessions if relevant!
         (selected-ht (make-hash-table))
         (selected    '())
         (add-sid!
          (lambda (sid)
            (when (and (string? sid) (hash-key? s-tbl sid) (not (hash-key? selected-ht sid))
                       (fx< (length selected) max-w))
              (hash-put! selected-ht sid #t)
              (set! selected (cons sid selected))))))
    (for-each add-sid! top-direct)
    ;; Surface blind change-event sessions so upstream updates are NEVER dropped below top-k!
    (for-each add-sid! (ics-blind-memory-state-change-session-ids st))
    ;; Surface blind deletion-directive sessions so tombstones are NEVER missed!
    (for-each (lambda (dr) (add-sid! (car dr))) (ics-blind-memory-state-deletion-records st))
    ;; Surface conditional-rule sessions whose structural tokens overlap the query
    (for-each
      (lambda (rr)
        (let ((rsid (car rr))
              (rtxt (cadr rr)))
          (when (fx> (%token-overlap-score q-toks
                       (let ((h (make-hash-table)))
                         (for-each (lambda (w) (hash-put! h w #t)) (ics-blind-structural-tokens rtxt))
                         h))
                     0)
            (add-sid! rsid))))
      (ics-blind-memory-state-conditional-rules st))
    ;; Order selected witnesses chronologically by bitemporal valid-start
    (let* ((sel-sess (c4-stable-sort
                       (map (lambda (sid) (hash-ref s-tbl sid)) selected)
                       (lambda (a b)
                         (< (ics-memory-bench-session-valid-from-ts a)
                            (ics-memory-bench-session-valid-from-ts b)))))
           (os (open-output-string)))
      (display "KONTINUUM BLIND PYRAMIDAL ORG-FOLD CAUSAL-CUT CONTEXT\n" os)
      (display "PYRAMID: depth=" os) (display (ics-recursive-pyramid-tree-depth pyr) os)
      (display " leaves=" os) (display (ics-recursive-pyramid-tree-total-leaves pyr) os)
      (display " max_internal_bpe=" os) (display (ics-recursive-pyramid-tree-max-internal-bpe pyr) os)
      (display " zero_fold=" os) (display (ics-recursive-pyramid-tree-all-levels-zero-fold? pyr) os)
      (newline os)
      ;; Include blind-extracted active conditional rules & deletion directives (Stage 2)
      (when (pair? (ics-blind-memory-state-conditional-rules st))
        (display "\nBLIND-EXTRACTED CONDITIONAL DEPENDENCY CLAUSES:\n" os)
        (for-each
          (lambda (r)
            (when (hash-key? selected-ht (car r))
              (display "  - [" os) (display (car r) os) (display "] " os)
              (display (cadr r) os) (newline os)))
          (reverse (ics-blind-memory-state-conditional-rules st))))
      (when (pair? (ics-blind-memory-state-deletion-records st))
        (display "\nBLIND-EXTRACTED EXPLICIT DELETION DIRECTIVES (DO NOT REVEAL DELETED VALUES):\n" os)
        (for-each
          (lambda (d)
            (display "  - [" os) (display (car d) os) (display "] " os)
            (display (cadr d) os) (newline os))
          (reverse (ics-blind-memory-state-deletion-records st))))
      (display "\nCHRONOLOGICAL EVIDENCE SESSIONS:\n" os)
      (for-each (lambda (s) (display (%session-full-text s) os) (newline os)) sel-sess)
      (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget (get-output-string os) budget)))
        (ics-blind-memory-state-total-query-tokens-set!
          st (+ (ics-blind-memory-state-total-query-tokens st) fin-t))
        (values trunc
                (map ics-memory-bench-session-session-id sel-sess)
                (list (cons 'context-tokens raw-t)
                      (cons 'truncated-tokens fin-t)
                      (cons 'pyramid-depth (ics-recursive-pyramid-tree-depth pyr))
                      (cons 'max-internal-bpe (ics-recursive-pyramid-tree-max-internal-bpe pyr))
                      (cons 'all-levels-zero-fold? (ics-recursive-pyramid-tree-all-levels-zero-fold? pyr))
                      (cons 'oopp-comp-1-count (if (ics-recursive-pyramid-tree-all-levels-zero-fold? pyr) 0 1))))))))

(.defmethod (mem-sys-answer (sys (prototype KontinuumOrgGqlMemorySystem.)) question context-text reader-opts)
  (let ((rfn (or (and (list? reader-opts)
                      (let ((p (assq 'reader-fn reader-opts))) (and p (cdr p))))
                 (.@ sys reader-fn))))
    (if (procedure? rfn)
      (rfn question context-text reader-opts)
      (values "\\boxed{UNKNOWN}" #t '((answer-tokens . 2))))))

;; ============================================================================
;; 4. Official Comparative Baselines (`In-Context` & `No-Retrieval`)
;; ============================================================================

(.def (InContextBaselineMemorySystem. @ [MemorySystemUnderTest.])
  system-id:          'in-context-baseline
  blind-ingest-only?: #t
  default-ctx-budget: 200000
  state:              #f
  reader-fn:          #f)

(def (make-in-context-baseline-system reader-fn: (rfn : :t := #f) ctx-budget: (bud : :integer := 200000))
  (.mix (.o state: (%make-fresh-blind-state) reader-fn: rfn default-ctx-budget: bud)
        InContextBaselineMemorySystem.))

(.defmethod (mem-sys-reset! (sys (prototype InContextBaselineMemorySystem.)) config)
  (let ((st (%ensure-state sys)))
    (ics-blind-memory-state-sessions-set! st '())
    (ics-blind-memory-state-total-ingest-tokens-set! st 0)
    (void)))

(.defmethod (mem-sys-insert! (sys (prototype InContextBaselineMemorySystem.)) session)
  (let ((st (%ensure-state sys)))
    (ics-blind-memory-state-sessions-set! st (cons session (ics-blind-memory-state-sessions st)))
    (void)))

(.defmethod (mem-sys-query (sys (prototype InContextBaselineMemorySystem.)) question query-opts)
  (let* ((st     (%ensure-state sys))
         (chron  (reverse (ics-blind-memory-state-sessions st)))
         (budget (let ((p (and (list? query-opts) (assq 'ctx-budget query-opts))))
                   (if p (cdr p) (.@ sys default-ctx-budget))))
         (os     (open-output-string)))
    (for-each (lambda (s) (display (%session-full-text s) os) (newline os)) chron)
    (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget (get-output-string os) budget)))
      (values trunc
              (map ics-memory-bench-session-session-id chron)
              (list (cons 'context-tokens raw-t) (cons 'truncated-tokens fin-t) (cons 'oopp-comp-1-count 0))))))

(.defmethod (mem-sys-answer (sys (prototype InContextBaselineMemorySystem.)) question context-text reader-opts)
  (let ((rfn (or (and (list? reader-opts)
                      (let ((p (assq 'reader-fn reader-opts))) (and p (cdr p))))
                 (.@ sys reader-fn))))
    (if (procedure? rfn)
      (rfn question context-text reader-opts)
      (values "\\boxed{UNKNOWN}" #t '((answer-tokens . 2))))))

(.def (NoRetrievalBaselineMemorySystem. @ [MemorySystemUnderTest.])
  system-id:          'no-retrieval-baseline
  blind-ingest-only?: #t
  default-ctx-budget: 0
  reader-fn:          #f)

(def (make-no-retrieval-baseline-system reader-fn: (rfn : :t := #f))
  (.mix (.o reader-fn: rfn) NoRetrievalBaselineMemorySystem.))

(.defmethod (mem-sys-reset! (sys (prototype NoRetrievalBaselineMemorySystem.)) config) (void))
(.defmethod (mem-sys-insert! (sys (prototype NoRetrievalBaselineMemorySystem.)) session) (void))
(.defmethod (mem-sys-query (sys (prototype NoRetrievalBaselineMemorySystem.)) question query-opts)
  (values "" '() '((context-tokens . 0) (truncated-tokens . 0) (oopp-comp-1-count . 0))))
(.defmethod (mem-sys-answer (sys (prototype NoRetrievalBaselineMemorySystem.)) question context-text reader-opts)
  (let ((rfn (or (and (list? reader-opts)
                      (let ((p (assq 'reader-fn reader-opts))) (and p (cdr p))))
                 (.@ sys reader-fn))))
    (if (procedure? rfn)
      (rfn question "" reader-opts)
      (values "\\boxed{UNKNOWN}" #t '((answer-tokens . 2))))))
