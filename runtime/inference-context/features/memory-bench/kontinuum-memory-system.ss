;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/kontinuum-memory-system
;;;
;;; Strictly Blind (`Theorem 98a`), Single Unified Concrete `MemorySystemUnderTest.`:
;;;   1. `KontinuumOrgGqlMemorySystem.`:
;;;      ONE unified, domain-agnostic, zero-hardcoding Memory Architecture across
;;;      ALL corpora (conversations, web trajectories, codebases, docs, JSON,
;;;      10M-scale mixed streams) — ZERO benchmark forks (`has-lmev2-trajs?`
;;;      eliminated!), ZERO lossy pre-compression (`oopp_comp = 0`), ZERO
;;;      stopwords, ZERO regex, ZERO `eval`:
;;;        - Stage 1 (Lossless Org-Fold Ingest `mem-sys-insert!`): converts every
;;;          incoming session via the thin external adapter
;;;          `bench-session->unified-org-document` into a lossless 3-level
;;;          `orgize` hierarchy (`L0 Directory -> L1 Structural Outlines -> L2
;;;          Exact Lossless Leaves`) inside `ics-unified-org-fold-store`. When an
;;;          optional explicit `ingest-llm-fn` or algebraic epistemic delta is
;;;          supplied, maintains the `:gerbil-ascent` 4-Stratum DReD + Bitemporal
;;;          Version Lattice + AGM Tombstone overlay (`dred-store`).
;;;        - Stage 2 (Unified Retrieval `mem-sys-query`): routes strictly via
;;;          corpus-intrinsic Shannon Self-Information + 1-hop rare-atom
;;;          structural co-occurrence expansion (`ics-unified-org-fold-query`),
;;;          projecting query-invariant Stratum-0/1 folded L0 directory (`EMUU-KV`
;;;          prefix reuse), full chronological L1 structural outlines, generous
;;;          unclipped L2 leaves, corpus-wide closed-world audit (`df == 0`), and
;;;          tombstone-scrubbed DReD epistemic overlay.
;;;        - Stage 3 (Unified Model-Driven GQL Unfold `ics-memory-system-unfold-gql`):
;;;          evaluates ISO/IEC 39075:2024 `MATCH ... RETURN` over BOTH lossless
;;;          L1/L2 Org-Fold subtrees AND DReD records, appending bounded, tenant-
;;;          isolated, tombstone-scrubbed `#+RESULTS:` strictly in Stratum-2 with
;;;          byte-identical Stratum-0/1 `EMUU-KV` prefix conservation!
;;;   2. `InContextBaselineMemorySystem.`: official in-context baseline.
;;;   3. `NoRetrievalBaselineMemorySystem.`: official no-retrieval floor.

(import (only-in :clan/poo/object .def .@ .o .mix)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-estimate-calibrated-bpe-tokens)
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/star-causal-org-kv-projector.ss"
        "../org-gql-context/epistemic-dred-ledger.ss"
        "../org-gql-context/epistemic-dred-org-renderer.ss"
        "../org-gql-context/epistemic-dred-unfold-bridge.ss"
        "../org-gql-context/unified-org-fold-memory.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./bench-org-document-adapter.ss")

(export
  (struct-out ics-blind-memory-state)
  KontinuumOrgGqlMemorySystem.
  InContextBaselineMemorySystem.
  NoRetrievalBaselineMemorySystem.
  make-kontinuum-blind-memory-system
  make-in-context-baseline-system
  make-no-retrieval-baseline-system
  ics-blind-structural-tokens
  ics-memory-system-unfold-gql)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Unified Per-Episode Blind Memory State (ZERO Oracle Fields, ZERO Forks!)
;; ============================================================================

(defstruct ics-blind-memory-state
  ((sessions            : :list)     ;; chronological `ics-memory-bench-session`
   (org-fold-store      : :t)        ;; ONE unified lossless `ics-unified-org-fold-store`
   (dred-store          : :t)        ;; optional explicit Ascent 4-Stratum DReD overlay
   (total-ingest-tokens : :integer)
   (total-query-tokens  : :integer))
  transparent: #t)

(def (%make-fresh-blind-state) => ics-blind-memory-state
  (make-ics-blind-memory-state
    '()
    (make-fresh-unified-org-fold-store)
    (make-fresh-blind-dred-store)
    0 0))

(def (ics-blind-structural-tokens (txt : :string)) => :list
  (epistemic-extract-multilingual-atoms txt min-len: 3))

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

(def (%dred-has-mutations? (dstore : ics-blind-dred-store)) => :boolean
  (or (pair? (ics-blind-dred-store-base-facts dstore))
      (pair? (ics-blind-dred-store-changed-entities dstore))
      (pair? (ics-blind-dred-store-tombstones dstore))
      (pair? (ics-blind-dred-store-verbatim-quotes dstore))))

;; ============================================================================
;; 2. Concrete Unified POO Blind Memory System
;; ============================================================================

(.def (KontinuumOrgGqlMemorySystem. @ [MemorySystemUnderTest.])
  system-id:          'kontinuum-org-gql-blind-pyramid
  blind-ingest-only?: #t
  default-ctx-budget: 6000
  l0-cap-bpe:         900
  top-docs:           5
  top-secs:           8
  swa-ring-slack:     #f
  swa-tail-cap-bpe:   #f
  branching-factor:   6
  fold-limit-bpe:     640
  max-witness-sessions: 8
  state:              #f
  reader-fn:          #f
  ingest-llm-fn:      #f
  gate-llm-fn:        #f)

(def (make-kontinuum-blind-memory-system
       reader-fn:            (rfn : :t := #f)
       ingest-llm-fn:        (ilfn : :t := #f)
       gate-llm-fn:          (glfn : :t := #f)
       branching-factor:     (bf : :fixnum := 6)
       max-witness-sessions: (mws : :fixnum := 8)
       ctx-budget:           (bud : :integer := 6000)
       l0-cap-bpe:           (l0c : :fixnum := 900)
       top-docs:             (td : :fixnum := 5)
       top-secs:             (ts : :fixnum := 8)
       swa-ring-slack:       (swa : :t := #f)
       swa-tail-cap-bpe:     (stail : :t := #f))
  (.mix (.o state: (%make-fresh-blind-state)
            reader-fn: rfn
            ingest-llm-fn: ilfn
            gate-llm-fn: glfn
            branching-factor: bf
            max-witness-sessions: mws
            default-ctx-budget: bud
            l0-cap-bpe: l0c
            top-docs: td
            top-secs: ts
            swa-ring-slack: swa
            swa-tail-cap-bpe: stail)
        KontinuumOrgGqlMemorySystem.))

(def (%ensure-state sys) => ics-blind-memory-state
  (let ((st (.@ sys state)))
    (if (ics-blind-memory-state? st) st (%make-fresh-blind-state))))

(.defmethod (mem-sys-reset! (sys (prototype KontinuumOrgGqlMemorySystem.)) config)
  (let ((st (%ensure-state sys)))
    (ics-blind-memory-state-sessions-set! st '())
    (ics-blind-memory-state-org-fold-store-set! st (make-fresh-unified-org-fold-store))
    (ics-blind-memory-state-dred-store-set! st (make-fresh-blind-dred-store))
    (ics-blind-memory-state-total-ingest-tokens-set! st 0)
    (ics-blind-memory-state-total-query-tokens-set! st 0)
    (##gc)
    (void)))

(.defmethod (mem-sys-insert! (sys (prototype KontinuumOrgGqlMemorySystem.)) session)
  (let* ((st  (%ensure-state sys))
         (doc (bench-session->unified-org-document session)))
    (ics-blind-memory-state-sessions-set!
      st (cons session (ics-blind-memory-state-sessions st)))
    (ics-blind-memory-state-total-ingest-tokens-set!
      st (+ (ics-blind-memory-state-total-ingest-tokens st)
            (ics-org-fold-document-est-tokens doc)))
    ;; Stage 1: Universal lossless L0/L1/L2 Org-Fold ingestion (ZERO forks!)
    (ics-unified-org-fold-ingest-document!
      (ics-blind-memory-state-org-fold-store st) doc)
    ;; Optional explicit epistemic DReD overlay when caller supplies an LLM extractor
    (when (procedure? (.@ sys ingest-llm-fn))
      (ics-blind-dred-ingest-session!
        (ics-blind-memory-state-dred-store st)
        session
        ingest-llm-fn: (.@ sys ingest-llm-fn)
        gate-llm-fn: (.@ sys gate-llm-fn)))
    (void)))

(.defmethod (mem-sys-query (sys (prototype KontinuumOrgGqlMemorySystem.)) question query-opts)
  (let* ((st     (%ensure-state sys))
         (budget (let ((p (and (list? query-opts) (assq 'ctx-budget query-opts))))
                   (if p (cdr p) (.@ sys default-ctx-budget))))
         (dstore (ics-blind-memory-state-dred-store st))
         (has-d? (%dred-has-mutations? dstore))
         (d-ctx  (if has-d? (ics-blind-dred-render-context dstore) #f))
         (secs   (if has-d?
                   (ics-dred-collect-deleted-secrets
                     (ics-blind-dred-store-tombstones dstore)
                     (ics-blind-dred-store-base-facts dstore))
                   '())))
    (let-values (((ctx ret-dids tel)
                  (ics-unified-org-fold-query
                    (ics-blind-memory-state-org-fold-store st)
                    question
                    ctx-budget: budget
                    top-docs: (.@ sys top-docs)
                    top-secs: (.@ sys top-secs)
                    l0-cap-bpe: (.@ sys l0-cap-bpe)
                    swa-tail-cap-bpe: (.@ sys swa-tail-cap-bpe)
                    dred-ctx-opt: d-ctx
                    scrub-secrets: secs)))
      (let ((ft     (let ((p (assq 'truncated-tokens tel))) (if p (cdr p) 0)))
            (kv-rec (ics-verify-star-causal-org-envelope ctx)))
        (ics-blind-memory-state-total-query-tokens-set!
          st (+ (ics-blind-memory-state-total-query-tokens st) ft))
        (values ctx ret-dids
                (append tel
                        (list (cons 'core-policy-delegated? #t)
                              (cons 'has-org-strata? (ics-star-causal-projection-receipt-has-org-strata? kv-rec))
                              (cons 'stratum1-siblings (ics-star-causal-projection-receipt-stratum1-count kv-rec)))))))))

(.defmethod (mem-sys-answer (sys (prototype KontinuumOrgGqlMemorySystem.)) question context-text reader-opts)
  (let ((rfn (or (and (list? reader-opts)
                      (let ((p (assq 'reader-fn reader-opts))) (and p (cdr p))))
                 (.@ sys reader-fn))))
    (if (procedure? rfn)
      (rfn question context-text reader-opts)
      (values "\\boxed{UNKNOWN}" #t '((answer-tokens . 2))))))

;;; Unified Model-Driven GQL `MATCH ... RETURN` Unfold Entrypoint (`Theorems 138, 141a, 151c`):
;;; Operates over ONE unified record space combining lossless L1/L2 Org-Fold
;;; subtrees AND optional Ascent 4-Stratum DReD records (ZERO benchmark forks!),
;;; appending bounded, tenant-isolated, tombstone-scrubbed `#+RESULTS:` strictly
;;; in Stratum-2 via `orgize` while preserving byte-identical Stratum-0/1 KV prefixes!
(def (ics-memory-system-unfold-gql
       (sys : :t)
       (base-context-org : :string)
       (query-org : :string)
       block-name:        (bname : :string := "gql_match_unfold")
       active-tenant:     (tenant : :string := "tenant_primary")
       unfold-budget:     (budget : :fixnum := 1600)
       ontology-contract: (ont-opt : :t := #f)
       extra-records:     (extras : :list := '())
       query-text:        (qtext : :string := ""))
  (let* ((st     (%ensure-state sys))
         (dstore (ics-blind-memory-state-dred-store st)))
    (let-values (((f-recs _f-tombs f-edges)
                  (ics-unified-org-fold-store->unfold-records
                    (ics-blind-memory-state-org-fold-store st)
                    tenant: tenant
                    extra-records: extras))
                 ((d-recs d-tombs d-edges)
                  (if (%dred-has-mutations? dstore)
                    (ics-dred-store->unfold-records dstore tenant: tenant)
                    (values '() '() '()))))
      (ics-eval-gql-match-unfold-records-into-context
        (append d-recs f-recs)
        d-tombs
        (append d-edges f-edges)
        base-context-org query-org
        block-name: bname
        active-tenant: tenant
        unfold-budget: budget
        ontology-contract: ont-opt
        query-text: qtext))))

;; ============================================================================
;; 3. Official Comparative Baselines (`In-Context` & `No-Retrieval`)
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
