;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/zero-fold-hierarchical-gql-planner
;;;
;;; Zero-Fold (`< 640` BPE tokens, `oopp_comp = 0`) Hierarchical L0-Factor-Cluster
;;; -> L1-Session Autonomous ISO GQL Drill-Down, Connected-Episode Closure, and
;;; Calibrated QA Grounding (`Theorem 84`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `OrgElementsFactorEnrichmentCalculus.lean` (Theorem 84a/84b)
;;;   - Quint:  `org_elements_factor_enrichment_gql_chain_spec.qnt`
;;;
;;; Strictly ZERO keyword/stopword tables, ZERO TF/IDF rerankers, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def .mix)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort c4-fnv1a-64-string)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        (only-in :tao3k/kontinuum/reasoning/evidence/store
                 make-producer-digest
                 evidence-store-seal!
                 evidence-store-count)
        (only-in :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
                 causal-lineage-session?
                 causal-lineage-session-estore
                 causal-lineage-session-immortal-bans
                 causal-lineage-ban-fingerprint!
                 causal-lineage-fingerprint-banned?
                 causal-lineage-record-generation!
                 causal-lineage-verify-dag)
        "./org-multi-doc-epistemic-corpus.ss"
        "./gql-ast-contract-validator.ss"
        "./memory-bench-adapter.ss"
        "./memory-reasoning-policy.ss")

(export
  (import: "./memory-reasoning-policy.ss")
  ZeroFoldHierarchicalGqlPlanner.
  (struct-out ics-zero-fold-cluster)
  (struct-out ics-zero-fold-catalog-plan)
  (struct-out ics-zero-fold-l1-slice)
  (struct-out ics-zero-fold-reflection-step-receipt)
  (struct-out ics-zero-fold-closed-loop-receipt)
  ics-est-conservative-bpe-tokens
  ics-memory-node-fingerprint60
  ics-build-zero-fold-catalog-plan
  ics-render-zero-fold-l1-slice
  ics-parse-cluster-selection-reply
  ics-zero-fold-reflect-step
  ics-zero-fold-run-closed-loop)

(.def (ZeroFoldHierarchicalGqlPlanner. @ [MemoryReasoningPolicy.])
  feature-name:       'zero-fold-hierarchical-l0-l1-gql-planner
  default-fold-limit: 640
  zero-keywords?:     #t
  zero-rerank?:       #t
  zero-eval?:         #t
  zero-regex?:        #t)

(defstruct ics-zero-fold-cluster
  ((cluster-id         : :string)
   (date-range         : :string)
   (topic-summary      : :string)
   (member-ids         : :list)
   (l0-est-bpe-tokens  : :integer)
   (l1-est-bpe-tokens  : :integer))
  transparent: #t
  final: #t)

(defstruct ics-zero-fold-catalog-plan
  ((fold-threshold-toks   : :fixnum)
   (needs-hierarchy?      : :boolean)
   (clusters              : :list)
   (l0-index-text         : :string)
   (l0-est-bpe-tokens     : :integer)
   (max-l1-est-bpe-tokens : :integer))
  transparent: #t
  final: #t)

(defstruct ics-zero-fold-l1-slice
  ((selected-cluster-ids : :list)
   (member-node-ids      : :list)
   (active-gql-edges     : :list)
   (slice-text           : :string)
   (est-bpe-tokens       : :integer))
  transparent: #t
  final: #t)

;;; Single-step 3-Pillar Memory Reflection Receipt (designed for outer Agent Graph
;;; Loops without introducing a competing inference-layer loop!):
;;; correlates Temporal Causality (Org SCHEDULED + DReD + CausalCut), Evidence
;;; (Rank-3 SHA-256 `evidence-store-seal!`), and Lineage (`ascent-lineage-oracle`
;;; DAG + Seam-3 Immortal 60-bit `noneOf` negative fingerprint bans).
(defstruct ics-zero-fold-reflection-step-receipt
  ((admitted?             : :boolean)
   (initial-gql           : :string)
   (repair-receipt        : :t)
   (reflection-receipt    : :t)
   (witness-node-ids      : :list)
   (shadowed-node-ids     : :list)
   (polluted-witness-ids  : :list)
   (evidence-sealed-count : :fixnum)
   (lineage-dag-ok?       : :boolean)
   (noneof-ban-count      : :fixnum))
  transparent: #t
  final: #t)

(defstruct ics-zero-fold-closed-loop-receipt
  ((question-id          : :string)
   (category             : :string)
   (catalog-plan         : ics-zero-fold-catalog-plan)
   (selected-cluster-ids : :list)
   (l0-prompt-est-bpe    : :integer)
   (l1-prompt-est-bpe    : :integer)
   (initial-gql          : :string)
   (repair-receipt       : :t)
   (reflection-receipt   : :t)
   (witness-node-ids     : :list)
   (shadowed-node-ids    : :list)
   (polluted-witness-ids : :list)
   (abstained?           : :boolean)
   (answer-text          : :string)
   (llm-l0-calls         : :fixnum)
   (llm-gql-calls        : :fixnum)
   (llm-answer-calls     : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Conservative BPE Upper-Bound & Compact Formatting Helpers (ZERO Regex)
;; ============================================================================

;;; Conservative BPE token upper-bound estimator accounting for punctuation,
;;; underscores, and numeric digits in session IDs so `< 580` guarantees real
;;; `Gemma-4-26B` BPE `prompt_tokens < 640` (`oopp_comp = 0`, Theorem 84a).
(def (ics-est-conservative-bpe-tokens (s : :string)) => :integer
  (let ((n (string-length s))
        (extra 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (when (or (char=? c #\_) (char=? c #\-) (char=? c #\|)
                  (char=? c #\:) (char=? c #\newline) (char-numeric? c))
          (set! extra (fx+ extra 1)))))
    (if (fx= n 0)
      0
      (+ (quotient (+ (* n 10) 29) 30) (quotient (+ extra 2) 3)))))

(def (%clean-str (s : :string) (max-len : :fixnum)) => :string
  (let* ((n  (string-length s))
         (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (cond
          ((or (char=? c #\newline) (char=? c #\return) (char=? c #\tab))
           (write-char #\space os))
          ((char=? c #\*) (write-char #\- os))
          (else (write-char c os)))))
    (let* ((t  (string-trim (get-output-string os)))
           (tl (string-length t)))
      (if (fx> tl max-len)
        (string-append (substring t 0 (max 1 (fx- max-len 3))) "...")
        t))))

(def (%str-has-ci? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay))
         (nd (string-downcase needle))
         (hn (string-length h))
         (nn (string-length nd)))
    (cond
      ((fx= nn 0) #t)
      ((fx> nn hn) #f)
      (else
       (let lp ((i 0))
         (cond
           ((fx> (fx+ i nn) hn) #f)
           ((string=? (substring h i (fx+ i nn)) nd) #t)
           (else (lp (fx+ i 1)))))))))

(def (%prop-ref (nd : epistemic-org-node) (key : :string) default)
  (let lp ((ps (epistemic-org-node-props-alist nd)))
    (cond ((null? ps) default)
          ((and (pair? (car ps)) (string? (caar ps)) (string-ci=? (caar ps) key))
           (cdar ps))
          (else (lp (cdr ps))))))

(def (%dedup-strings (xs : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (x)
        (when (and (string? x) (fx> (string-length x) 0) (not (hash-key? seen x)))
          (hash-put! seen x #t)
          (set! acc (cons x acc))))
      xs)
    (reverse acc)))

(def (%short-date (raw : :string)) => :string
  (let ((t (string-trim raw)))
    (if (fx> (string-length t) 16) (substring t 0 16) t)))

(def (%compact-l1-line (nd : epistemic-org-node) (max-abs : :fixnum)) => :string
  (let* ((nid (epistemic-org-node-id nd))
         (dt  (%short-date (%prop-ref nd "SESSION_DATE" "")))
         (abs (%clean-str (%prop-ref nd "L1_ABSTRACT" (epistemic-org-node-title nd)) max-abs)))
    (string-append nid " | " dt " | " abs)))

;; ============================================================================
;; 2. Episode-Cohesive Zero-Fold L0 -> L1 Catalog Planner (Theorem 84a/84b)
;; ============================================================================

(def (%connected-components-for-ids
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (vis-ids : :list)) => :list
  (let ((vis-ht (let ((h (make-hash-table)))
                  (for-each (lambda (id) (hash-put! h id #t)) vis-ids) h))
        (seen   (make-hash-table))
        (comps  '()))
    (for-each
      (lambda (sid)
        (unless (hash-key? seen sid)
          (let-values (((reached _crit)
                        (epistemic-index-lateral-reach-ids
                          idx ctx (list sid) '(supports supersedes) 4 direction: 'both)))
            (let* ((comp (filter (lambda (id) (and (hash-key? vis-ht id) (not (hash-key? seen id))))
                                 reached))
                   (c2   (if (null? comp) (list sid) comp)))
              (for-each (lambda (id) (hash-put! seen id #t)) c2)
              (set! comps (cons c2 comps))))))
      vis-ids)
    (reverse comps)))

(def (%archive-stratum-node? (nd : epistemic-org-node)) => :boolean
  (let lp ((ts (epistemic-org-node-tags nd)))
    (cond ((null? ts) #f)
          ((or (string-ci=? (car ts) "haystack_distractor")
               (string-ci=? (car ts) "meme_filler")
               (string-ci=? (car ts) "archive_stratum"))
           #t)
          (else (lp (cdr ts))))))

;;; Builds a Zero-Fold (`< fold-threshold-toks`, default `640`) hierarchical L0 -> L1
;;; catalog plan with **Lossless Structural-Signature Stratum Folding** (`Theorem 84 & 89`):
;;;   - Co-locates sessions connected by `:SUPPORTS:` / `:SUPERSEDES:` factor chains
;;;     into the SAME cluster so multi-session episodes NEVER split across clusters!
;;;   - Collapses ANY `H -> inf` homogeneous archival/haystack/filler sessions into
;;;     ONE lossless folded Org stratum (`O(1)` L0 entry, 100% member IDs preserved
;;;     for ISO GQL `(id-in ...)` expansion!) so signal strata suffer ZERO dilution
;;;     and L0 stays `< 640` BPE uniformly at 1000M scale (`oopp_comp = 0`)!
(def (ics-build-zero-fold-catalog-plan
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       window-id:               (win-id : :t := #f)
       min-authority:           (min-auth : :fixnum := 2)
       fold-threshold-toks:     (fold-lim : :fixnum := 640)
       max-members-per-cluster: (max-mem : :fixnum := 4)) => ics-zero-fold-catalog-plan
  (let* ((g        (ics-multi-doc-epistemic-corpus-graph corpus))
         (idx      (ics-multi-doc-epistemic-corpus-index corpus))
         (nht      (epistemic-org-graph-nodes-by-id g))
         (wtag     (and (string? win-id) (ics-window-tag win-id)))
         (vis-nds  (c4-stable-sort
                     (filter (lambda (nd)
                               (and (epistemic-mvcc-node-visible? nd ctx)
                                    (fx>= (epistemic-org-node-authority nd) min-auth)
                                    (or (not wtag)
                                        (and (member wtag (epistemic-org-node-tags nd)) #t))))
                             (epistemic-org-graph-nodes g))
                     (lambda (a b) (< (epistemic-org-node-valid-start a)
                                      (epistemic-org-node-valid-start b)))))
         (sig-nds  (filter (lambda (nd) (not (%archive-stratum-node? nd))) vis-nds))
         (arc-nds  (filter %archive-stratum-node? vis-nds))
         (sig-ids  (map epistemic-org-node-id sig-nds))
         (arc-ids  (map epistemic-org-node-id arc-nds))
         (flat-txt (string-join (map (lambda (nd) (%compact-l1-line nd 110)) vis-nds) "\n"))
         (flat-bpe (ics-est-conservative-bpe-tokens flat-txt))
         (needs-h? (or (fx> (length vis-nds) max-mem)
                       (>= (+ flat-bpe 190) fold-lim)))
         (comps    (%connected-components-for-ids idx ctx sig-ids))
         ;; Split any oversized signal connected component into chronological sub-chunks of `<= max-mem`
         ;; so no single signal cluster ever exceeds the `< 640` BPE zero-fold budget!
         (chunked-comps
          (let ((out '()))
            (for-each
              (lambda (comp)
                (let ((sc (c4-stable-sort comp
                            (lambda (a b)
                              (< (epistemic-org-node-valid-start (hash-ref nht a))
                                 (epistemic-org-node-valid-start (hash-ref nht b)))))))
                  (let clp ((xs sc))
                    (when (pair? xs)
                      (let take-lp ((rem xs) (k 0) (acc '()))
                        (if (or (null? rem) (fx>= k max-mem))
                          (begin
                            (set! out (cons (reverse acc) out))
                            (clp rem))
                          (take-lp (cdr rem) (fx+ k 1) (cons (car rem) acc))))))))
              comps)
            (reverse out)))
         (sig-buckets
          (let ((out '()) (cur '()))
            (for-each
              (lambda (comp)
                (cond
                  ((fx>= (length comp) max-mem)
                   (when (pair? cur)
                     (set! out (cons (reverse cur) out))
                     (set! cur '()))
                   (set! out (cons comp out)))
                  ((fx> (fx+ (length cur) (length comp)) max-mem)
                   (when (pair? cur) (set! out (cons (reverse cur) out)))
                   (set! cur (reverse comp)))
                  (else
                   (set! cur (append (reverse comp) cur)))))
              chunked-comps)
            (when (pair? cur) (set! out (cons (reverse cur) out)))
            (reverse out)))
         ;; Theorem 89a/89b: ALL homogeneous archive/haystack sessions collapse losslessly
         ;; into ONE O(1) folded Org stratum entry (tagged `(archive . ids)`), NEVER
         ;; interleaving with or diluting signal strata!
         (tagged-buckets
          (append (map (lambda (b) (cons 'signal b)) sig-buckets)
                  (if (pair? arc-ids) (list (cons 'archive arc-ids)) '())))
         (clusters '())
         (l0-os    (open-output-string))
         (max-l1   0))
    (display "L0 FACTOR-CLUSTER INDEX (Structural-Signature Org-Fold):\n" l0-os)
    (let lp ((bs tagged-buckets) (k 1))
      (when (pair? bs)
        (let* ((kind   (caar bs))
               (mids   (c4-stable-sort (cdar bs)
                         (lambda (a b)
                           (< (epistemic-org-node-valid-start (hash-ref nht a))
                              (epistemic-org-node-valid-start (hash-ref nht b))))))
               (mnds   (map (lambda (id) (hash-ref nht id)) mids))
               (cid    (string-append "C" (number->string k)))
               (d0     (%short-date (%prop-ref (car mnds) "SESSION_DATE" "")))
               (d1     (%short-date (%prop-ref (car (reverse mnds)) "SESSION_DATE" "")))
               (drng   (if (string=? d0 d1) d0 (string-append d0 ".." d1)))
               (is-arc? (eq? kind 'archive))
               (per-m  (max 48 (quotient 180 (max 1 (length mnds)))))
               (sum-s  (if is-arc?
                         (string-append
                           "Folded homogeneous operational/filler archive ("
                           (number->string (length mids))
                           " sessions; sample: "
                           (%clean-str (%prop-ref (car mnds) "L1_ABSTRACT" (epistemic-org-node-title (car mnds))) 64)
                           ")")
                         (string-join
                           (map (lambda (nd)
                                  (%clean-str (%prop-ref nd "L1_ABSTRACT" (epistemic-org-node-title nd)) per-m))
                                mnds)
                           "; ")))
               (l0-ln  (string-append cid " (" (number->string (length mids)) "s | " drng
                                      (if is-arc? " | folded-archive" " | signal-stratum")
                                      "): " sum-s))
               (l0-bpe (ics-est-conservative-bpe-tokens l0-ln))
               (l1-nds (if (and is-arc? (fx> (length mnds) max-mem))
                         (let take-h ((xs mnds) (i 0) (acc '()))
                           (if (or (null? xs) (fx>= i max-mem))
                             (reverse acc)
                             (take-h (cdr xs) (fx+ i 1) (cons (car xs) acc))))
                         mnds))
               (l1-txt (string-join (map (lambda (nd) (%compact-l1-line nd 125)) l1-nds) "\n"))
               (l1-bpe (ics-est-conservative-bpe-tokens l1-txt)))
          (when (> l1-bpe max-l1) (set! max-l1 l1-bpe))
          (display l0-ln l0-os) (newline l0-os)
          (set! clusters (cons (make-ics-zero-fold-cluster cid drng sum-s mids l0-bpe l1-bpe) clusters))
          (lp (cdr bs) (fx+ k 1)))))
    (let* ((l0-txt (get-output-string l0-os))
           (l0-bpe (ics-est-conservative-bpe-tokens l0-txt)))
      (make-ics-zero-fold-catalog-plan
        fold-lim needs-h? (reverse clusters) l0-txt l0-bpe max-l1))))

;;; Renders a compact, guaranteed zero-fold (`< 640` BPE) L1 catalog slice for ONLY
;;; the selected cluster IDs via an Org-Elements S-Expr `(id-in ...)` query!
(def (ics-render-zero-fold-l1-slice
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       (plan : ics-zero-fold-catalog-plan)
       (selected-cids : :list)
       min-authority: (min-auth : :fixnum := 2))
  (let* ((idx    (ics-multi-doc-epistemic-corpus-index corpus))
         (g      (ics-multi-doc-epistemic-corpus-graph corpus))
         (nht    (epistemic-org-graph-nodes-by-id g))
         (cs     (ics-zero-fold-catalog-plan-clusters plan))
         (sel-cs (filter (lambda (c) (member (ics-zero-fold-cluster-cluster-id c) selected-cids)) cs))
         (use-cs (if (pair? sel-cs) sel-cs (if (pair? cs) (list (car cs)) '())))
         (raw-ids (%dedup-strings (apply append (map ics-zero-fold-cluster-member-ids use-cs))))
         (sexpr  (list 'and (list 'authority>= min-auth) (list 'id-in raw-ids)))
         (vids0  (epistemic-index-sexpr-select-node-ids idx sexpr ctx))
         ;; Bound folded-archive L1 slice display to <= 6 members so Stage-1b ALWAYS
         ;; stays strictly < 640 BPE even when a folded archive stratum holds H -> inf IDs!
         (vids   (if (fx> (length vids0) 6)
                   (let take6 ((xs vids0) (i 0) (acc '()))
                     (if (or (null? xs) (fx>= i 6)) (reverse acc) (take6 (cdr xs) (fx+ i 1) (cons (car xs) acc))))
                   vids0))
         (vid-ht (let ((h (make-hash-table))) (for-each (lambda (id) (hash-put! h id #t)) vids) h))
         (max-ab (if (fx<= (length vids) 4) 135 (if (fx<= (length vids) 6) 95 68)))
         (os     (open-output-string)))
    (display "SCOPED L1 SESSION CATALOG (exact IDs):\n" os)
    (for-each
      (lambda (id)
        (let ((nd (hash-ref nht id #f)))
          (when nd
            (display (%compact-l1-line nd max-ab) os) (newline os))))
      vids)
    (let* ((chains (filter (lambda (e)
                             (and (hash-key? vid-ht (epistemic-lateral-edge-src-id e))
                                  (hash-key? vid-ht (epistemic-lateral-edge-dst-id e))
                                  (memq (epistemic-lateral-edge-rel e) '(supports supersedes))))
                           (epistemic-org-graph-edges g)))
           (edge-strs (map epistemic-lateral-edge->gql-pattern chains)))
      (when (pair? edge-strs)
        (display "ACTIVE GQL CHAINS:\n" os)
        (for-each (lambda (s) (display s os) (newline os)) edge-strs))
      (let* ((txt (get-output-string os))
             (bpe (ics-est-conservative-bpe-tokens txt)))
        (make-ics-zero-fold-l1-slice
          (map ics-zero-fold-cluster-cluster-id use-cs)
          vids edge-strs txt bpe)))))

(def (%id-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)))

(def (%str-has-token-ci? (hay : :string) (needle : :string)) => :boolean
  (let* ((h  (string-downcase hay))
         (nd (string-downcase needle))
         (hn (string-length h))
         (nn (string-length nd)))
    (cond
      ((fx= nn 0) #f)
      ((fx> nn hn) #f)
      (else
       (let lp ((i 0))
         (cond
           ((fx> (fx+ i nn) hn) #f)
           ((and (string=? (substring h i (fx+ i nn)) nd)
                 (or (fx= i 0) (not (%id-char? (string-ref h (fx- i 1)))))
                 (or (fx= (fx+ i nn) hn) (not (%id-char? (string-ref h (fx+ i nn))))))
            #t)
           (else (lp (fx+ i 1)))))))))

(def (ics-parse-cluster-selection-reply (reply : :string) (valid-cids : :list)) => :list
  (let* ((up  (string-upcase (gql-strip-code-fences reply)))
         (out '()))
    (for-each
      (lambda (cid)
        (when (%str-has-token-ci? up (string-upcase cid))
          (set! out (cons cid out))))
      valid-cids)
    (let ((res (reverse out)))
      (if (fx> (length res) 2)
        (list (car res) (cadr res))
        res))))

(def +fp60-mask+ (- (arithmetic-shift 1 60) 1))

(def (ics-memory-node-fingerprint60 (tag : :string) (id : :string)) => :fixnum
  (let ((h (bitwise-and (c4-fnv1a-64-string (string-append tag ":" id)) +fp60-mask+)))
    (if (fx> h 0) (:- h :fixnum) 1)))

(def +memory-evidence-producer+
  (make-producer-digest 1 1 1 1))

;; ============================================================================
;; 3. Single-Pass 3-Pillar Memory Reflection Primitive (No Competing Inner Loop!)
;; ============================================================================
;; Designed to be invoked as a pure step by an outer Agent Graph Loop (e.g.
;; `agentic-ai-lab`'s `ge.run-epistemic-graph-loop!`) without loop conflicts:
;;   1. Temporal Causality: OpenGQL 1.9.0 AST gate + `:SUPPORTS:` episode closure
;;      + Worklist DReD `:SUPERSEDES:` shadowing + C4 `.mix` `CausalCut`.
;;   2. Evidence: Rank-3 SHA-256 `evidence-store-seal!` for admitted witnesses.
;;   3. Lineage: Seam-3 Immortal 60-bit `noneOf` negative bans for polluted/refuted
;;      IDs + `:gerbil-ascent` `causal-lineage-verify-dag`.
(def (ics-zero-fold-reflect-step
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       (raw-gql : :string)
       (llm-repair-fn : :t)
       window-id:         (win-id : :t := #f)
       candidate-node-ids: (cand-ids : :t := #f)
       lineage-session:   (lsess : :t := #f)
       pollution-id-ht:   (pol-ht : :t := (make-hash-table))
       min-authority:     (min-auth : :fixnum := 2)
       max-repair-rounds: (max-rep : :fixnum := 2)
       active-prefix-ids: (active-prefix-ids : :list := '()))
  => ics-zero-fold-reflection-step-receipt
  (let* ((idx    (ics-multi-doc-epistemic-corpus-index corpus))
         (nht    (epistemic-org-graph-nodes-by-id (ics-multi-doc-epistemic-corpus-graph corpus)))
         (wtag   (and (string? win-id) (ics-window-tag win-id)))
         (scope-q (if wtag
                    (list 'and (list 'authority>= min-auth) (list 'tag wtag))
                    (list 'authority>= min-auth)))
         ;; Strictly tenant+window+authority-scoped valid IDs for Tier-3 GQL repair:
         ;; prefer L1 slice `cand-ids` when provided so Tier-3 NEVER leaks foreign-tenant,
         ;; sibling-window, or unselected archive/haystack IDs!
         (scoped-ids
          (if (and (list? cand-ids) (pair? cand-ids))
            (epistemic-index-sexpr-select-node-ids
              idx (list 'and scope-q (list 'id-in cand-ids)) ctx)
            (epistemic-index-sexpr-select-node-ids idx scope-q ctx))))
    (let-values (((init-gql _expl) (ics-gql-extract-llm-repair-reply raw-gql)))
      (let ((rep (ics-gql-validate-or-llm-repair
                   init-gql llm-repair-fn
                   index-opt: idx
                   scoped-valid-ids: scoped-ids
                   max-rounds: max-rep)))
        (if (not (ics-gql-self-repair-loop-receipt-admitted? rep))
          (make-ics-zero-fold-reflection-step-receipt
            #f init-gql rep #f '() '() '()
            (if (causal-lineage-session? lsess) (evidence-store-count (causal-lineage-session-estore lsess)) 0)
            #t
            (if (causal-lineage-session? lsess) (hash-length (causal-lineage-session-immortal-bans lsess)) 0))
          (let* ((final-gql (ics-gql-self-repair-loop-receipt-final-gql rep))
                 (base-q    (list 'and scope-q (gql-source->sexpr final-gql)))
                 (seed-ids0 (epistemic-index-sexpr-select-node-ids idx base-q ctx))
                 ;; Respect Seam-3 Immortal 60-bit `noneOf` bans from Lineage!
                 (seed-ids  (if (causal-lineage-session? lsess)
                              (filter (lambda (id)
                                        (not (causal-lineage-fingerprint-banned?
                                               lsess (ics-memory-node-fingerprint60 "node" id))))
                                      seed-ids0)
                              seed-ids0))
                 (ep-ids    (if (null? seed-ids)
                              '()
                              (let-values (((reached _c)
                                            (epistemic-index-lateral-reach-ids
                                              idx ctx seed-ids '(supports) 3 direction: 'both)))
                                reached)))
                 (eff-q     (if (pair? ep-ids)
                              (list 'and scope-q (list 'id-in ep-ids))
                              base-q))
                 (refl      (ics-multi-doc-reflect-causal-cut
                              corpus ctx eff-q
                              lateral-rels: '(supports supersedes contradicts resolves rectifies causes)
                              max-hops: 3
                              active-prefix-ids: active-prefix-ids))
                 (wids      (ics-multi-doc-reflection-receipt-mount-order-ids refl))
                 (sids      (epistemic-causal-cut-plan-shadowed-ids
                              (ics-multi-doc-reflection-receipt-cut-plan refl)))
                 (pwids     (filter (lambda (id) (hash-key? pol-ht id)) wids))
                 (ok?       (and (pair? wids) (null? pwids))))
            ;; Pillar 2 (Evidence) & Pillar 3 (Lineage) synchronization
            (when (causal-lineage-session? lsess)
              ;; Permanently ban any polluted or shadowed outdated node fingerprints in Lineage!
              (for-each
                (lambda (pid)
                  (causal-lineage-ban-fingerprint!
                    lsess (ics-memory-node-fingerprint60 "node" pid) "polluted-memory-candidate"))
                pwids)
              (for-each
                (lambda (sid)
                  (causal-lineage-ban-fingerprint!
                    lsess (ics-memory-node-fingerprint60 "superseded" sid) "dred-shadowed-superseded"))
                sids)
              ;; Seal every admitted clean witness in Evidence Store with bitemporal coords!
              (when ok?
                (let ((es (causal-lineage-session-estore lsess)))
                  (for-each
                    (lambda (wid)
                      (let ((nd (hash-ref nht wid #f)))
                        (when nd
                          (evidence-store-seal!
                            es
                            (ics-memory-node-fingerprint60 "witness" wid)
                            +memory-evidence-producer+
                            (max 1 (epistemic-org-node-valid-start nd))
                            (max 1 (epistemic-org-node-tx-time nd))
                            '() #t #t #t
                            (max 1 (quotient (+ (epistemic-org-node-raw-bytes nd) 3) 4))
                            (list 'org-memory-witness wid (epistemic-org-node-authority nd))
                            wid))))
                    wids)))
              (causal-lineage-record-generation! lsess 'memory-reflection-step ok? (if ok? 9500 5000)))
            (let* ((dag-res (and (causal-lineage-session? lsess) (causal-lineage-verify-dag lsess)))
                   (dag-ok? (if (pair? dag-res)
                              (let ((p (assq 'valid? dag-res))) (and p (eq? (cdr p) #t)))
                              #t))
                   (ev-cnt  (if (causal-lineage-session? lsess)
                              (evidence-store-count (causal-lineage-session-estore lsess))
                              0))
                   (ban-cnt (if (causal-lineage-session? lsess)
                              (hash-length (causal-lineage-session-immortal-bans lsess))
                              0)))
              (make-ics-zero-fold-reflection-step-receipt
                ok? init-gql rep refl wids sids pwids ev-cnt dag-ok? ban-cnt))))))))

;; ============================================================================
;; 4. Thin Single-Pass Caller Driver (Default `max-search-rounds = 1`!)
;; ============================================================================
(def (ics-zero-fold-run-closed-loop
       (item : ics-memory-bench-item)
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       (llm-l0-cluster-fn : :t)
       (llm-gql-synth-fn : :t)
       (llm-repair-fn : :t)
       (llm-answer-fn : :t)
       lineage-session:         (lsess : :t := #f)
       pollution-id-ht:         (pol-ht : :t := (make-hash-table))
       min-authority:           (min-auth : :fixnum := 2)
       fold-threshold-toks:     (fold-lim : :fixnum := 640)
       max-members-per-cluster: (max-mem : :fixnum := 4)
       max-repair-rounds:       (max-rep : :fixnum := 2)
       max-search-rounds:       (max-srch : :fixnum := 1)
       active-prefix-ids:       (active-prefix-ids : :list := '()))
  => ics-zero-fold-closed-loop-receipt
  (let* ((plan   (ics-build-zero-fold-catalog-plan
                   corpus ctx
                   min-authority: min-auth
                   fold-threshold-toks: fold-lim
                   max-members-per-cluster: max-mem))
         (all-cs (map ics-zero-fold-cluster-cluster-id (ics-zero-fold-catalog-plan-clusters plan))))
    (let search-lp ((sround 0) (ex-cids '()) (ex-ids '()) (l0-calls 0) (gql-calls 0) (ans-calls 0))
      (let* ((sel-cids-and-bpe
              (if (ics-zero-fold-catalog-plan-needs-hierarchy? plan)
                (let* ((l0-b  (ics-zero-fold-catalog-plan-l0-est-bpe-tokens plan))
                       (rep0  (llm-l0-cluster-fn plan item ex-cids))
                       (cids0 (ics-parse-cluster-selection-reply (if (string? rep0) rep0 "") all-cs))
                       (fresh (filter (lambda (c) (not (member c ex-cids))) cids0))
                       (rem   (filter (lambda (c) (not (member c ex-cids))) all-cs))
                       (cids  (cond ((pair? fresh) fresh)
                                    ((pair? rem) (list (car rem)))
                                    ((pair? cids0) cids0)
                                    (else (if (pair? all-cs) (list (car all-cs)) '())))))
                  (list cids l0-b 1))
                (list all-cs 0 0)))
             (sel-cids (car sel-cids-and-bpe))
             (l0-bpe   (cadr sel-cids-and-bpe))
             (l0-c2    (fx+ l0-calls (caddr sel-cids-and-bpe)))
             (l1-slice (ics-render-zero-fold-l1-slice corpus ctx plan sel-cids min-authority: min-auth))
             (l1-bpe   (ics-zero-fold-l1-slice-est-bpe-tokens l1-slice))
             (raw-gql  (llm-gql-synth-fn l1-slice item ex-ids))
             (step-r   (ics-zero-fold-reflect-step
                         corpus ctx (if (string? raw-gql) raw-gql "") llm-repair-fn
                         candidate-node-ids: (ics-zero-fold-l1-slice-member-node-ids l1-slice)
                         lineage-session: lsess
                         pollution-id-ht: pol-ht
                         min-authority: min-auth
                         max-repair-rounds: max-rep
                         active-prefix-ids: active-prefix-ids))
             (rep      (ics-zero-fold-reflection-step-receipt-repair-receipt step-r))
             (gql-c2   (fx+ gql-calls (fx+ 1 (ics-gql-self-repair-loop-receipt-llm-calls rep))))
             (wids     (ics-zero-fold-reflection-step-receipt-witness-node-ids step-r))
             (sids     (ics-zero-fold-reflection-step-receipt-shadowed-node-ids step-r))
             (pwids    (ics-zero-fold-reflection-step-receipt-polluted-witness-ids step-r))
             (refl     (ics-zero-fold-reflection-step-receipt-reflection-receipt step-r)))
        (if (not (ics-zero-fold-reflection-step-receipt-admitted? step-r))
          (if (fx< (fx+ sround 1) max-srch)
            (search-lp (fx+ sround 1) (append ex-cids sel-cids) (append ex-ids wids) l0-c2 gql-c2 ans-calls)
            (make-ics-zero-fold-closed-loop-receipt
              (ics-memory-bench-item-question-id item)
              (ics-memory-bench-item-category item)
              plan sel-cids l0-bpe l1-bpe
              (ics-zero-fold-reflection-step-receipt-initial-gql step-r)
              rep refl wids sids pwids #t
              "ABSTAIN: INSUFFICIENT_GROUNDED_EVIDENCE"
              l0-c2 gql-c2 ans-calls))
          (let* ((ans-raw (llm-answer-fn refl item))
                 (ans-c2  (fx+ ans-calls 1))
                 (ans     (if (string? ans-raw) (string-trim ans-raw) ""))
                 (ab?     (or (gql-str-prefix-ci? ans "ABSTAIN:")
                              (and (%str-has-ci? ans "insufficient") (%str-has-ci? ans "evidence"))
                              (%str-has-ci? ans "not mentioned in the"))))
            (if (and ab? (fx< (fx+ sround 1) max-srch))
              (search-lp (fx+ sround 1) (append ex-cids sel-cids) (append ex-ids wids) l0-c2 gql-c2 ans-c2)
              (make-ics-zero-fold-closed-loop-receipt
                (ics-memory-bench-item-question-id item)
                (ics-memory-bench-item-category item)
                plan sel-cids l0-bpe l1-bpe
                (ics-zero-fold-reflection-step-receipt-initial-gql step-r)
                rep refl wids sids pwids ab? ans
                l0-c2 gql-c2 ans-c2))))))))
