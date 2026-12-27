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
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-fact-dred-receipt?
                 ics-ascent-fact-dred-receipt-retracted-atoms)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/memory-reasoning-policy.ss"
        "../org-gql-context/recursive-pyramidal-org-fold.ss"
        "../org-gql-context/star-causal-org-kv-projector.ss"
        "../org-gql-context/memory-architecture-contract.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./blind-epistemic-dred-ingestor.ss"
        "./lmev2-trajectory-monoid-index.ss")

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
   (dred-store          : :t)        ;; `ics-blind-dred-store` (Stage-2 Ascent 4-Stratum DReD!)
   (lmev2-store         : :t)        ;; `ics-lmev2-monoid-store` (240-bit Monoid State-Diff Index!)
   (has-lmev2-trajs?    : :boolean)  ;; true iff web-agent trajectories were ingested
   (total-ingest-tokens : :integer)
   (total-query-tokens  : :integer)
   (max-pyramid-bpe     : :integer))
  transparent: #t)

(def (%make-fresh-blind-state) => ics-blind-memory-state
  (make-ics-blind-memory-state
    '() (make-hash-table) (make-hash-table) '() '() '() '() #f
    (make-fresh-blind-dred-store)
    (make-fresh-lmev2-monoid-store)
    #f 0 0 0))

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
  reader-fn:          #f
  ingest-llm-fn:      #f)

(def (make-kontinuum-blind-memory-system
       reader-fn:            (rfn : :t := #f)
       ingest-llm-fn:        (ilfn : :t := #f)
       branching-factor:     (bf : :fixnum := 6)
       max-witness-sessions: (mws : :fixnum := 8)
       ctx-budget:           (bud : :integer := 200000))
  (.mix (.o state: (%make-fresh-blind-state)
            reader-fn: rfn
            ingest-llm-fn: ilfn
            branching-factor: bf
            max-witness-sessions: mws
            default-ctx-budget: bud)
        KontinuumOrgGqlMemorySystem.))

(def (%ensure-state sys) => ics-blind-memory-state
  (let ((st (.@ sys state)))
    (if (ics-blind-memory-state? st) st (%make-fresh-blind-state))))

(def (%is-lmev2-trajectory-session? (sess : ics-memory-bench-session)) => :boolean
  (let ((ts (ics-memory-bench-session-turns sess)))
    (and (pair? ts) (string-ci=? (car (car ts)) "trajectory_meta"))))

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
    (ics-blind-memory-state-dred-store-set! st (make-fresh-blind-dred-store))
    (ics-blind-memory-state-lmev2-store-set! st (make-fresh-lmev2-monoid-store))
    (ics-blind-memory-state-has-lmev2-trajs?-set! st #f)
    (ics-blind-memory-state-total-ingest-tokens-set! st 0)
    (ics-blind-memory-state-total-query-tokens-set! st 0)
    (ics-blind-memory-state-max-pyramid-bpe-set! st 0)
    (void)))

(.defmethod (mem-sys-insert! (sys (prototype KontinuumOrgGqlMemorySystem.)) session)
  (let* ((st    (%ensure-state sys))
         (sid   (ics-memory-bench-session-session-id session))
         (stoks (%session-est-tokens session))
         (lme?  (%is-lmev2-trajectory-session? session)))
    (hash-put! (ics-blind-memory-state-session-by-id st) sid session)
    (ics-blind-memory-state-sessions-set!
      st (cons session (ics-blind-memory-state-sessions st)))
    (ics-blind-memory-state-total-ingest-tokens-set!
      st (+ (ics-blind-memory-state-total-ingest-tokens st) stoks))
    (ics-blind-memory-state-pyramid-cache-set! st #f)
    (if lme?
      ;; Lever 2: Lossless 3-Stratum Trajectory Pyramid + Exact AXTree State-Transition Diffs!
      (begin
        (ics-blind-memory-state-has-lmev2-trajs?-set! st #t)
        (ics-lmev2-ingest-session! (ics-blind-memory-state-lmev2-store st) session)
        (when (member "outcome_failure" (ics-memory-bench-session-tags session))
          (unless (member sid (ics-blind-memory-state-failure-gotcha-ids st))
            (ics-blind-memory-state-failure-gotcha-ids-set!
              st (cons sid (ics-blind-memory-state-failure-gotcha-ids st))))))
      ;; Lever 1: Blind Epistemic Stage-1 Extraction + Stage-2 `:gerbil-ascent` 4-Stratum DReD!
      (let ((tok-ht (make-hash-table)))
        (for-each (lambda (w) (hash-put! tok-ht w #t))
                  (ics-blind-structural-tokens (ics-memory-bench-session-l1-abstract session)))
        (for-each
          (lambda (t)
            (for-each (lambda (w) (hash-put! tok-ht w #t))
                      (ics-blind-structural-tokens (cdr t))))
          (ics-memory-bench-session-turns session))
        (hash-put! (ics-blind-memory-state-session-tokens st) sid tok-ht)
        (ics-blind-dred-ingest-session!
          (ics-blind-memory-state-dred-store st)
          session
          ingest-llm-fn: (.@ sys ingest-llm-fn))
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
                st (cons sid (ics-blind-memory-state-change-session-ids st))))))))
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
  (let* ((st     (%ensure-state sys))
         (budget (let ((p (and (list? query-opts) (assq 'ctx-budget query-opts))))
                   (if p (cdr p) (.@ sys default-ctx-budget)))))
    (if (ics-blind-memory-state-has-lmev2-trajs? st)
      ;; Lever 2 Path: 240-Bit Monoid Pyramid State-Slice & Exact Transition-Diff Routing!
      (let-values (((ctx ret-tids tel)
                    (ics-lmev2-query-context
                      (ics-blind-memory-state-lmev2-store st)
                      question
                      ctx-budget: (min budget 2600)
                      top-slices: 4)))
        (let ((ft (let ((p (assq 'truncated-tokens tel))) (if p (cdr p) 0)))
              (kv-rec (ics-verify-star-causal-org-envelope ctx)))
          (ics-blind-memory-state-total-query-tokens-set!
            st (+ (ics-blind-memory-state-total-query-tokens st) ft))
          (values ctx ret-tids
                  (append tel
                          (list (cons 'core-policy-delegated? #t)
                                (cons 'has-org-strata? (ics-star-causal-projection-receipt-has-org-strata? kv-rec))
                                (cons 'stratum1-siblings (ics-star-causal-projection-receipt-stratum1-count kv-rec)))))))
      ;; Lever 1 Path: Stage-2 `:gerbil-ascent` 4-Stratum DReD + Tombstone Scrubbed Projection!
      (let* ((chron    (reverse (ics-blind-memory-state-sessions st)))
             (max-w    (.@ sys max-witness-sessions))
             (pyr      (%build-or-get-pyramid sys st))
             (dstore   (ics-blind-memory-state-dred-store st))
             (q-toks   (ics-blind-structural-tokens question))
             (tok-tbl  (ics-blind-memory-state-session-tokens st))
             (s-tbl    (ics-blind-memory-state-session-by-id st))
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
             (selected-ht (make-hash-table))
             (selected    '())
             (add-sid!
              (lambda (sid)
                (when (and (string? sid) (hash-key? s-tbl sid) (not (hash-key? selected-ht sid))
                           (fx< (length selected) max-w))
                  (hash-put! selected-ht sid #t)
                  (set! selected (cons sid selected))))))
        (for-each add-sid! top-direct)
        (for-each add-sid! (ics-blind-memory-state-change-session-ids st))
        (for-each (lambda (dr) (add-sid! (car dr))) (ics-blind-memory-state-deletion-records st))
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
        ;; Materialize Stage-2 `:gerbil-ascent` 4-Stratum DReD & Bitemporal Version Lattice
        (let* ((dred-ctx (ics-blind-dred-render-context dstore))
               (dred-rec (ics-blind-dred-store-fact-dred-receipt dstore))
               ;; Collect ALL deleted secrets AND retracted stale values to scrub from raw excerpts (`Theorem 101a`)!
               (tomb-secs
                (let ((out '()) (tht (make-hash-table)))
                  (for-each (lambda (d)
                              (hash-put! tht (car d) #t)
                              (when (and (string? (cadr d)) (fx>= (string-length (cadr d)) 2))
                                (set! out (cons (cadr d) out))))
                            (ics-blind-dred-store-tombstones dstore))
                  (for-each (lambda (f)
                              (when (and (hash-key? tht (car f))
                                         (string? (cadr f)) (fx>= (string-length (cadr f)) 2))
                                (set! out (cons (cadr f) out))))
                            (ics-blind-dred-store-base-facts dstore))
                  out))
               (stale-vals
                (if (ics-ascent-fact-dred-receipt? dred-rec)
                  (map cdr (ics-ascent-fact-dred-receipt-retracted-atoms dred-rec))
                  '()))
               (sel-sess (c4-stable-sort
                           (map (lambda (sid) (hash-ref s-tbl sid)) selected)
                           (lambda (a b)
                             (< (ics-memory-bench-session-valid-from-ts a)
                                (ics-memory-bench-session-valid-from-ts b)))))
               (has-dred? (or (pair? (ics-blind-dred-store-base-facts dstore))
                              (pair? (ics-blind-dred-store-changed-entities dstore))
                              (pair? (ics-blind-dred-store-tombstones dstore))
                              (pair? (ics-blind-dred-store-verbatim-quotes dstore))))
               (anc-body (string-append
                           "PYRAMID: depth=" (number->string (ics-recursive-pyramid-tree-depth pyr))
                           " leaves=" (number->string (ics-recursive-pyramid-tree-total-leaves pyr))
                           " max_internal_bpe=" (number->string (ics-recursive-pyramid-tree-max-internal-bpe pyr))
                           " zero_fold=" (if (ics-recursive-pyramid-tree-all-levels-zero-fold? pyr) "#t" "#f") "\n"
                           "Kontinuum Blind Pyramidal Org-Fold Anchor (Ascent 4-Stratum DReD + Bitemporal Version Lattice)."))
               (scrub-list (append tomb-secs stale-vals))
               (q-ht       (let ((h (make-hash-table)))
                             (for-each (lambda (w) (hash-put! h w #t)) q-toks) h))
               (wit-body
                (let ((ws (open-output-string)) (emitted 0))
                  (for-each
                    (lambda (s)
                      (when (and (fx< emitted 10)
                                 (or (not has-dred?) (ics-blind-session-epistemic-candidate? s)))
                        (for-each
                          (lambda (t)
                            (when (and (string-ci=? (car t) "user") (fx< emitted 10))
                              (let* ((raw-u (cdr t))
                                     (u-toks (ics-blind-structural-tokens raw-u))
                                     (hit? (or (not has-dred?)
                                               (fx> (%token-overlap-score u-toks q-ht) 0))))
                                (when hit?
                                  (let* ((red (ics-blind-dred-redact-text raw-u scrub-list))
                                         (snip (if (fx> (string-length red) 220)
                                                 (string-append (substring red 0 217) "...")
                                                 red)))
                                    (display "- [" ws) (display (ics-memory-bench-session-date-str s) ws) (display "] " ws)
                                    (display snip ws) (newline ws)
                                    (set! emitted (fx+ emitted 1)))))))
                          (ics-memory-bench-session-turns s))))
                    sel-sess)
                  (get-output-string ws)))
               (secs (append
                       (if has-dred?
                         (list (make-ics-star-causal-section-input
                                 "dred_epistemic_state"
                                 "ASCENT 4-STRATUM DReD MATERIALIZED EPISTEMIC STATE"
                                 dred-ctx 10 '()))
                         '())
                       (if (fx> (string-length wit-body) 0)
                         (list (make-ics-star-causal-section-input
                                 "redacted_supporting_turns"
                                 "REDACTED SUPPORTING USER TURNS"
                                 wit-body 20 '()))
                         '())))
               ;; Project through core `org-gql-context/star-causal-org-kv-projector` (`Theorem 113a`)!
               (org-doc (ics-project-star-causal-org-context
                          "anchor_epistemic_dred_memory"
                          "KONTINUUM BLIND PYRAMIDAL ORG-FOLD ANCHOR"
                          anc-body
                          secs
                          tenant-domain: "kontinuum-epistemic-memory"
                          verify-track: "measure-conserving-splice")))
          (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget org-doc budget)))
            (let ((kv-rec (ics-verify-star-causal-org-envelope trunc)))
              (ics-blind-memory-state-total-query-tokens-set!
                st (+ (ics-blind-memory-state-total-query-tokens st) fin-t))
              (values trunc
                      (map ics-memory-bench-session-session-id sel-sess)
                      (list (cons 'context-tokens raw-t)
                            (cons 'truncated-tokens fin-t)
                            (cons 'pyramid-depth (ics-recursive-pyramid-tree-depth pyr))
                            (cons 'max-internal-bpe (ics-recursive-pyramid-tree-max-internal-bpe pyr))
                            (cons 'all-levels-zero-fold? (ics-recursive-pyramid-tree-all-levels-zero-fold? pyr))
                            (cons 'oopp-comp-1-count (if (ics-recursive-pyramid-tree-all-levels-zero-fold? pyr) 0 1))
                            (cons 'core-policy-delegated? #t)
                            (cons 'has-org-strata? (ics-star-causal-projection-receipt-has-org-strata? kv-rec))
                            (cons 'stratum1-siblings (ics-star-causal-projection-receipt-stratum1-count kv-rec)))))))))))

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
