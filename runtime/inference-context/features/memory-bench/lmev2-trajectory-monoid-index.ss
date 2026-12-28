;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-trajectory-monoid-index
;;; Zero-Hardcoding Multilingual Shannon-IDF Trajectory Monoid Pyramid & SWA Index (`Theorems 100-126, 141-148`).

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-extract-quoted-anchors
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe
                 epistemic-bpe-budget-allocation-prefix-cap
                 epistemic-bpe-budget-allocation-witness-floor)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-state-action-causal-monoid
                 causal-state-diff-lists)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise
                 closed-world-premise-receipt-verdict
                 closed-world-premise-receipt-missing-witnesses)
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/pyramidal-monoid-directory-router.ss"
        "../org-gql-context/star-causal-org-kv-projector.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./lmev2-dom-control-extractor.ss")

(export
  LmeV2TrajectoryMonoidIndex.
  (struct-out ics-lmev2-state-slice)
  (struct-out ics-lmev2-workflow-summary)
  (struct-out ics-lmev2-monoid-store)
  make-fresh-lmev2-monoid-store
  ics-lmev2-compact-axtree-lines
  ics-lmev2-compute-ui-diff
  ics-lmev2-extract-question-anchors
  ics-lmev2-ingest-session!
  ics-lmev2-monoid-store->unfold-records
  ics-lmev2-query-context)

(declare (block) (standard-bindings) (extended-bindings))

(.def LmeV2TrajectoryMonoidIndex.
  feature-name:               'lmev2-trajectory-monoid-index
  lossless-ui-controls?:      #t
  ordered-control-groups?:    #t
  observed-ui-inventory?:     #t
  exact-state-diff?:          #t
  monoid-zero-false-neg?:     #t
  multilingual-script-safe?:  #t
  bpe-calibrated-budget?:     #t
  zero-hardcoding?:           #t
  zero-stopwords?:            #t
  zero-regex?:                #t)

;; ============================================================================
;; 1. Typed Structs for 3-Stratum Lossless Trajectory Memory
;; ============================================================================

(defstruct ics-lmev2-state-slice
  ((traj-id       : :string)
   (state-index   : :fixnum)
   (total-states  : :fixnum)
   (environment   : :string)
   (outcome       : :string)
   (goal          : :string)
   (url           : :string)
   (action        : :string)
   (thought       : :string)
   (ui-lines      : :list)
   (appeared      : :list)
   (disappeared   : :list))
  transparent: #t
  final: #t)

(defstruct ics-lmev2-workflow-summary
  ((traj-id       : :string)
   (environment   : :string)
   (outcome       : :string)
   (goal          : :string)
   (state-count   : :fixnum)
   (actions-brief : :string)
   (failure-notes : :list))
  transparent: #t
  final: #t)

(defstruct ics-lmev2-monoid-store
  ((leaves             : :list)
   (slice-by-key       : :t)
   (workflow-by-tid    : :t)
   (pyramid-cache      : :t)
   (domain-atlas-cache : :t)
   (df-table           : :t))
  transparent: #t)

(def (make-fresh-lmev2-monoid-store) => ics-lmev2-monoid-store
  (make-ics-lmev2-monoid-store
    '() (make-hash-table) (make-hash-table) #f (make-hash-table) (make-hash-table)))

;;; Exact State-Transition Diff delegated directly to Core Reasoning
;;; `epistemic-state-action-causal-monoid` (`Theorems 100c, 121`).
(def (ics-lmev2-compute-ui-diff (prev-lines : :list) (next-lines : :list))
  (causal-state-diff-lists prev-lines next-lines))

;;; Multilingual structural anchor extraction delegated directly to Core Reasoning
;;; `epistemic-extract-quoted-anchors` (`Theorem 124`, zero English-only rules!).
(def (ics-lmev2-extract-question-anchors (question : :string)) => :list
  (let-values (((_phrases atoms) (epistemic-extract-quoted-anchors question)))
    atoms))

;; ============================================================================
;; 2. Lossless Trajectory Session Ingestion into 3-Stratum Monoid Store
;; ============================================================================

(def (%parse-field (txt : :string) (prefix : :string) (delim : :string)) => :string
  (let* ((tl (string-length txt))
         (pl (string-length prefix))
         (dl (string-length delim))
         (p  (str-find-sub txt prefix)))
    (if (not (and (fixnum? p) (fx>= p 0)))
      ""
      (let ((start (fx+ p pl)))
        (if (fx= dl 0)
          (string-trim (substring txt start tl))
          (let ((e (str-find-sub txt delim start)))
            (if (and (fixnum? e) (fx>= e start))
              (string-trim (substring txt start e))
              (string-trim (substring txt start tl)))))))))

(def (%slice-key (tid : :string) (idx : :fixnum)) => :string
  (string-append tid "#" (number->string idx)))

(def (ics-lmev2-ingest-session!
       (st : ics-lmev2-monoid-store)
       (sess : ics-memory-bench-session))
  (let* ((tid    (ics-memory-bench-session-session-id sess))
         (turns  (ics-memory-bench-session-turns sess))
         (meta-p (and (pair? turns) (string-ci=? (car (car turns)) "trajectory_meta") (cdr (car turns))))
         (env    (if meta-p (%parse-field meta-p "environment=" " | ") "workspace"))
         (outc   (if meta-p (%parse-field meta-p "outcome=" " | ") "success"))
         (goal   (if meta-p (%parse-field meta-p "goal=" " | ") (ics-memory-bench-session-l1-abstract sess)))
         (steps  (filter (lambda (t)
                           (and (fx>= (string-length (car t)) 5)
                                (string-ci=? (substring (car t) 0 5) "step_")))
                         turns))
         (n-st   (length steps))
         (sht    (ics-lmev2-monoid-store-slice-by-key st))
         (wht    (ics-lmev2-monoid-store-workflow-by-tid st))
         (dfht   (ics-lmev2-monoid-store-df-table st))
         (acts   '())
         (fnotes '())
         (prev-ui '()))
    (let lp ((ss steps) (idx 0))
      (unless (null? ss)
        (let* ((raw     (cdr (car ss)))
               (url     (%parse-field raw "URL=" " | "))
               (act     (%parse-field raw "ACTION=" " | "))
               (th      (%parse-field raw "THOUGHT=" " | "))
               (ax-raw  (%parse-field raw "AXTREE=" ""))
               (ui-ls   (filter (lambda (ln) (fx>= (string-length ln) 3))
                                (string-split ax-raw #\newline))))
          (let-values (((app dis) (ics-lmev2-compute-ui-diff prev-ui ui-ls)))
            (let* ((sl      (make-ics-lmev2-state-slice
                              tid idx n-st env outc goal url act th ui-ls app dis))
                   (tok-src (string-append goal "\n" url "\n" act "\n" th "\n"
                                           (string-join ui-ls "\n")))
                   (raw-toks (epistemic-extract-multilingual-atoms tok-src min-len: 3))
                   ;; Deduplicate per-slice tokens & maintain corpus-intrinsic DF (`Theorem 147`)
                   (toks    (let ((uht (make-hash-table)) (acc '()))
                              (for-each
                                (lambda (w)
                                  (unless (hash-key? uht w)
                                    (hash-put! uht w #t)
                                    (hash-put! dfht w (fx+ 1 (hash-ref dfht w 0)))
                                    (set! acc (cons w acc))))
                                raw-toks)
                              (reverse acc)))
                   (bs      (ics-monoid-bitset-from-tokens toks))
                   (lf      (make-ics-monoid-leaf
                              (%slice-key tid idx) tid idx
                              (string-append "[" env "/" outc "] s" (number->string idx) ": " act)
                              toks bs sl)))
              (hash-put! sht (%slice-key tid idx) sl)
              (ics-lmev2-monoid-store-leaves-set!
                st (cons lf (ics-lmev2-monoid-store-leaves st)))
              (when (and (fx> (string-length act) 0)
                         (not (string-ci=? act "None"))
                         (not (bench-ci-contains? act "noop("))
                         (fx< (length acts) 24))
                (set! acts (cons (string-append "s" (number->string idx) ":" act) acts)))
              ;; Structural outcome-driven failure capture (ZERO NL keyword scanning!):
              ;; Retain thoughts near the end of failed trajectories cleanly.
              (when (and (string-ci=? outc "failure")
                         (fx> (string-length th) 12)
                         (fx>= idx (max 0 (fx- n-st 4)))
                         (fx< (length fnotes) 4))
                (set! fnotes (cons (string-append "s" (number->string idx) ": " th) fnotes)))
              (set! prev-ui ui-ls))))
        (lp (cdr ss) (fx+ idx 1))))
    (hash-put! wht tid
      (make-ics-lmev2-workflow-summary
        tid env outc goal n-st (string-join (reverse acts) " -> ") (reverse fnotes)))
    (ics-lmev2-monoid-store-pyramid-cache-set! st #f)
    (ics-lmev2-monoid-store-domain-atlas-cache-set! st (make-hash-table))
    (void)))

;; ============================================================================
;; 3. Multilingual Structural State Scoring & BPE-Calibrated Prefix Atlas
;; ============================================================================

(def (%get-or-build-monoid-pyramid (st : ics-lmev2-monoid-store)) => ics-monoid-pyramid
  (or (ics-lmev2-monoid-store-pyramid-cache st)
      (let ((pyr (ics-monoid-pyramid-build
                   (reverse (ics-lmev2-monoid-store-leaves st))
                   branching-factor: 6
                   fold-limit-bpe: 640)))
        (ics-lmev2-monoid-store-pyramid-cache-set! st pyr)
        pyr)))

;;; Corpus-intrinsic integer Shannon Self-Information weight (`Theorem 147`,
;;; `floor(16 * log2((N + 1) / (df + 1)))`): ZERO stopwords, 100% bijective
;;; renaming equivariant across all languages & symbols!
(def (%shannon-idf-weight (n-docs : :fixnum) (df : :fixnum)) => :fixnum
  (let* ((num (exact->inexact (fx+ n-docs 1)))
         (den (exact->inexact (fx+ (max 0 df) 1)))
         (bits (/ (log (/ num den)) (log 2.0))))
    (max 1 (inexact->exact (floor (* 16.0 bits))))))

;;; Theorem 151a: Build query Shannon-IDF table and select top-12 IN-CORPUS
;;; (`df > 0`) highest-information routing probes (eliminating `df == 0` noise!).
(def (%build-query-idf-table (st : ics-lmev2-monoid-store) (q-toks : :list) (ancs : :list))
  (let* ((n-docs (max 1 (length (ics-lmev2-monoid-store-leaves st))))
         (dfht   (ics-lmev2-monoid-store-df-table st))
         (idf-ht (make-hash-table))
         (in-corpus-pairs '()))
    (for-each
      (lambda (t)
        (unless (hash-key? idf-ht t)
          (let* ((df (hash-ref dfht t 0))
                 (w  (%shannon-idf-weight n-docs df)))
            (hash-put! idf-ht t w)
            (when (fx> df 0)
              (set! in-corpus-pairs (cons (cons t w) in-corpus-pairs))))))
      (append ancs q-toks))
    (let* ((sorted (c4-stable-sort in-corpus-pairs (lambda (a b) (fx> (cdr a) (cdr b)))))
           (probes (let lp ((xs sorted) (k 0) (acc '()))
                     (if (or (null? xs) (fx>= k 12)) (reverse acc)
                         (lp (cdr xs) (fx+ k 1) (cons (caar xs) acc))))))
      (values idf-ht probes))))

;;; Pure information-theoretic Shannon IDF slice scorer (`Theorem 147`):
;;; Ranks candidate slices by exact quoted-phrase Shannon IDF hits + distinct
;;; `APPEARED` diff Shannon IDF (ZERO repeated-line boilerplate gaming!).
(def (%slice-structural-score
       (sl : ics-lmev2-state-slice)
       (q-ht : :t)
       (anc-ht : :t)
       (idf-ht : :t)
       (phrases : :list)) => :fixnum
  (let* ((ui-ls  (ics-lmev2-state-slice-ui-lines sl))
         (app-ls (ics-lmev2-state-slice-appeared sl))
         (blob-meta (string-append (ics-lmev2-state-slice-goal sl) "\n"
                                   (ics-lmev2-state-slice-url sl) "\n"
                                   (ics-lmev2-state-slice-action sl) "\n"
                                   (ics-lmev2-state-slice-thought sl)))
         (ph-hits
          (let lp ((ps phrases) (k 0))
            (if (null? ps) k
                (let* ((ph (car ps))
                       (ph-w (let sum-p ((ts (epistemic-extract-multilingual-atoms ph min-len: 3)) (s 0))
                               (if (null? ts) (max 64 s)
                                   (sum-p (cdr ts) (fx+ s (hash-ref idf-ht (car ts) 32))))))
                       (in-meta? (bench-ci-contains? blob-meta ph))
                       (in-ui?   (let scan ((ls ui-ls))
                                   (and (pair? ls)
                                        (or (bench-ci-contains? (car ls) ph) (scan (cdr ls)))))))
                  (lp (cdr ps)
                      (fx+ k (cond ((and in-ui? in-meta?) (fx* ph-w 3))
                                   (in-ui? (fxquotient (fx* ph-w 5) 2))
                                   (in-meta? (fx* ph-w 2))
                                   (else 0))))))))
         ;; Distinct-atom Shannon IDF bonus on newly APPEARED controls (state transition signal!)
         (app-seen (make-hash-table))
         (app-hits
          (let lp ((ls app-ls) (s 0))
            (if (null? ls) s
                (let ((toks (epistemic-extract-multilingual-atoms (car ls) min-len: 3)))
                  (for-each
                    (lambda (w)
                      (when (and (not (hash-key? app-seen w))
                                 (or (hash-key? anc-ht w) (hash-key? q-ht w)))
                        (hash-put! app-seen w #t)
                        (set! s (fx+ s (fxquotient (hash-ref idf-ht w 16) 2)))))
                    toks)
                  (lp (cdr ls) s))))))
    (fx+ ph-hits app-hits)))

(def (%route-ranked-slices
       (st : ics-lmev2-monoid-store)
       (pyr : ics-monoid-pyramid)
       (q-toks : :list)
       (ancs : :list)
       (phrases : :list))
  (let* ((q-ht   (let ((h (make-hash-table))) (for-each (lambda (t) (hash-put! h t #t)) q-toks) h))
         (anc-ht (let ((h (make-hash-table))) (for-each (lambda (t) (hash-put! h t #t)) ancs) h)))
    (let-values (((idf-ht probes) (%build-query-idf-table st q-toks ancs)))
      (let* ((rec    (ics-monoid-pyramid-route-leaves
                       pyr q-toks anchor-tokens: ancs probe-tokens: probes
                       idf-table: idf-ht top-k: 36 beam-width: 64))
             (ranked
              (c4-stable-sort
                (map (lambda (pr)
                       (let* ((lf (car pr))
                              (sl (ics-monoid-leaf-payload lf))
                              (u-sc (%slice-structural-score sl q-ht anc-ht idf-ht phrases)))
                         (cons lf (fx+ (cdr pr) u-sc))))
                     (ics-monoid-route-receipt-matched-leaves rec))
                (lambda (a b) (fx> (cdr a) (cdr b))))))
        (values rec ranked q-ht anc-ht idf-ht)))))

(def (%clip-str-budget (s : :string) (cap : :fixnum)) => :string
  (if (fx<= (string-length s) cap) s
      (string-append (substring s 0 (max 0 (fx- cap 4))) "...")))

;;; Builds canonical prefix atlas sections bounded strictly in **calibrated BPE
;;; tokens** (`Theorem 125`) INCLUDING per-section Org `:PROPERTIES:` drawer
;;; overhead (`~85` BPE/section), NEVER naive char counts!
(def (%build-atlas-sections-bpe (wfs : :list) (prefix-tag : :string) (max-bpe : :fixnum) (skip-ht : :t))
  (let ((cov-ht (make-hash-table)) (chunk-bpe 540) (hdr-bpe 85) (secs '())
        (cur-lines '()) (cur-bpe 0) (tot-bpe 0) (blk-idx 1))
    (def (flush-blk!)
      (when (pair? cur-lines)
        (let ((txt (string-join (reverse cur-lines) "\n")))
          (set! secs (cons (make-ics-star-causal-section-input
                             (string-append "atlas_" prefix-tag "_blk" (number->string blk-idx))
                             (string-append "CANONICAL WORKFLOW ATLAS " prefix-tag " PART " (number->string blk-idx))
                             txt blk-idx '())
                           secs))
          (set! tot-bpe (fx+ tot-bpe hdr-bpe))
          (set! blk-idx (fx+ blk-idx 1))
          (set! cur-lines '())
          (set! cur-bpe 0))))
    (for-each
      (lambda (wf)
        (let ((tid (ics-lmev2-workflow-summary-traj-id wf)))
          (when (and (fx< (fx+ tot-bpe hdr-bpe) max-bpe)
                     (not (and (hash-table? skip-ht) (hash-key? skip-ht tid))))
            (let* ((fns  (ics-lmev2-workflow-summary-failure-notes wf))
                   (acts (%clip-str-budget (ics-lmev2-workflow-summary-actions-brief wf) 140))
                   (line (string-append "- [" tid "/" (ics-lmev2-workflow-summary-environment wf) "/"
                                        (ics-lmev2-workflow-summary-outcome wf) "] "
                                        (%clip-str-budget (ics-lmev2-workflow-summary-goal wf) 88)
                                        (if (fx> (string-length acts) 0) (string-append " => " acts) "")
                                        (if (pair? fns) (string-append " | OUTCOME_NOTE: " (%clip-str-budget (car fns) 96)) "")))
                   (lbpe (epistemic-estimate-calibrated-bpe-tokens line)))
              (when (and (fx> cur-bpe 0) (fx> (fx+ cur-bpe lbpe) chunk-bpe)) (flush-blk!))
              (when (fx<= (fx+ tot-bpe hdr-bpe lbpe) max-bpe)
                (set! cur-lines (cons line cur-lines))
                (set! cur-bpe (fx+ cur-bpe lbpe))
                (set! tot-bpe (fx+ tot-bpe lbpe))
                (hash-put! cov-ht tid #t))))))
      wfs)
    (flush-blk!)
    (values (reverse secs) cov-ht tot-bpe)))

;;; Arbitrary-Depth Hierarchical Canonical Prefix Atlas (`Theorems 118-119, 125`).
(def (%get-or-build-domain-canonical-atlas
       (st : ics-lmev2-monoid-store)
       (env0 : :string)
       (prefix-cap-bpe : :fixnum))
  (let* ((ckey (string-append env0 "|" (number->string prefix-cap-bpe)))
         (cht  (ics-lmev2-monoid-store-domain-atlas-cache st))
         (cached (and (hash-table? cht) (hash-ref cht ckey #f))))
    (if (pair? cached)
      (values (car cached) (cadr cached) (caddr cached) (cadddr cached))
      (let ((wht (ics-lmev2-monoid-store-workflow-by-tid st)) (all-wfs '()) (env-set (make-hash-table)))
        (hash-for-each (lambda (_t wf)
                         (when (ics-lmev2-workflow-summary? wf)
                           (set! all-wfs (cons wf all-wfs))
                           (hash-put! env-set (ics-lmev2-workflow-summary-environment wf) #t)))
                       wht)
        (let* ((sorted-all (c4-stable-sort all-wfs (lambda (a b) (string<? (ics-lmev2-workflow-summary-traj-id a)
                                                                           (ics-lmev2-workflow-summary-traj-id b)))))
               (multi-env? (fx> (hash-length env-set) 1))
               (corpus-tag (if multi-env? (string-append "corpus_" (number->string (hash-length env-set)) "envs") env0))
               ;; Reserve ~120 BPE overhead for Stratum-0 Anchor (per-section drawers are
               ;; already accounted for inside `%build-atlas-sections-bpe`!).
               (usable-bpe (max 400 (fx- prefix-cap-bpe 120)))
               (lvl1-bpe   (if multi-env? (fxquotient (fx* usable-bpe 82) 100) usable-bpe))
               (lvl2-bpe   (max 0 (fx- usable-bpe lvl1-bpe))))
          (let-values (((lvl1-secs cov1 bpe1) (%build-atlas-sections-bpe sorted-all corpus-tag lvl1-bpe #f)))
            (if (or (not multi-env?) (fx< lvl2-bpe 120))
              (let ((lvls (if (pair? lvl1-secs) (list (cons 1 lvl1-secs)) '())))
                (when (hash-table? cht) (hash-put! cht ckey (list corpus-tag lvls cov1 bpe1)))
                (values corpus-tag lvls cov1 bpe1))
              (let-values (((lvl2-secs cov2 bpe2)
                            (%build-atlas-sections-bpe
                              (filter (lambda (wf) (string-ci=? (ics-lmev2-workflow-summary-environment wf) env0)) sorted-all)
                              env0 lvl2-bpe cov1)))
                (let ((cov-all (make-hash-table))
                      (lvls (append (if (pair? lvl1-secs) (list (cons 1 lvl1-secs)) '())
                                    (if (pair? lvl2-secs) (list (cons 2 lvl2-secs)) '()))))
                  (hash-for-each (lambda (k v) (hash-put! cov-all k v)) cov1)
                  (hash-for-each (lambda (k v) (hash-put! cov-all k v)) cov2)
                  (when (hash-table? cht) (hash-put! cht ckey (list corpus-tag lvls cov-all (fx+ bpe1 bpe2))))
                  (values corpus-tag lvls cov-all (fx+ bpe1 bpe2)))))))))))

;; ============================================================================
;; 4. Unified BPE-Calibrated Multilingual Query Projector (`Theorems 124-126`)
;; ============================================================================

(def (%slice-root-page-title (sl : ics-lmev2-state-slice)) => :string
  (let lp ((ls (ics-lmev2-state-slice-ui-lines sl)))
    (cond
      ((null? ls)
       (let ((u (ics-lmev2-state-slice-url sl)))
         (if (fx> (string-length u) 0) (%clip-str-budget u 64) "")))
      ((and (fx>= (string-length (car ls)) 11)
            (string-ci=? (substring (car ls) 0 11) "RootWebArea"))
       (%clip-str-budget (car ls) 72))
      (else (lp (cdr ls))))))

(def (%build-causal-transition-window (sht : :t) (tid : :string) (idx : :fixnum)) => :string
  (let ((lines '()))
    (let lp ((j (max 0 (fx- idx 1))))
      (when (fx<= j (fx+ idx 2))
        (let ((s (hash-ref sht (%slice-key tid j) #f)))
          (when (ics-lmev2-state-slice? s)
            (let* ((pg0   (%slice-root-page-title s))
                   (act   (ics-lmev2-state-slice-action s))
                   (nxt   (hash-ref sht (%slice-key tid (fx+ j 1)) #f))
                   (pg1   (if (ics-lmev2-state-slice? nxt) (%slice-root-page-title nxt) ""))
                   (napp  (if (ics-lmev2-state-slice? nxt) (length (ics-lmev2-state-slice-appeared nxt)) 0))
                   (ndis  (if (ics-lmev2-state-slice? nxt) (length (ics-lmev2-state-slice-disappeared nxt)) 0))
                   (th    (ics-lmev2-state-slice-thought s))
                   (mark  (if (fx= j idx) "*" " "))
                   (line  (string-append
                            mark " s" (number->string j)
                            (if (fx> (string-length pg0) 0) (string-append " [" pg0 "]") "")
                            (if (fx> (string-length act) 0) (string-append " ACT=" (%clip-str-budget act 64)) "")
                            (if (and (ics-lmev2-state-slice? nxt) (fx> (string-length pg1) 0))
                              (string-append " -> [" pg1 "] (+" (number->string napp) "/-" (number->string ndis) ")")
                              "")
                            (if (and (fx>= j idx) (fx<= j (fx+ idx 1)) (fx> (string-length th) 0))
                              (string-append " | THOUGHT: " (%clip-str-budget th 96))
                              ""))))
              (set! lines (cons line lines)))))
        (lp (fx+ j 1))))
    (if (null? lines)
      ""
      (string-append "CAUSAL_TRANSITION_CHAIN:\n" (string-join (reverse lines) "\n")))))

;;; Projects a folded Trajectory Monoid Store into unfold records + causal edges (`Theorem 141a`).
(def (ics-lmev2-monoid-store->unfold-records
       (st : ics-lmev2-monoid-store)
       tenant:        (tenant : :string := "tenant_primary")
       extra-records: (extras : :list := '()))
  (let* ((wht   (ics-lmev2-monoid-store-workflow-by-tid st))
         (sht   (ics-lmev2-monoid-store-slice-by-key st))
         (rows  '())
         (edges '()))
    (let ((tids (c4-stable-sort (hash-keys wht) string<?)))
      (for-each
        (lambda (tid)
          (let ((wf (hash-ref wht tid #f)))
            (when (ics-lmev2-workflow-summary? wf)
              (let* ((env  (ics-lmev2-workflow-summary-environment wf))
                     (outc (ics-lmev2-workflow-summary-outcome wf))
                     (val  (string-append
                             "env=" env " outcome=" outc " goal="
                             (%clip-str-budget (ics-lmev2-workflow-summary-goal wf) 110)
                             (if (fx> (string-length (ics-lmev2-workflow-summary-actions-brief wf)) 0)
                               (string-append " actions=" (%clip-str-budget (ics-lmev2-workflow-summary-actions-brief wf) 120))
                               ""))))
                (set! rows (cons (list "WORKFLOW" tid val (string-append env "/" outc) tenant tid) rows))))))
        tids))
    (let ((skeys (c4-stable-sort (hash-keys sht) string<?)))
      (for-each
        (lambda (sk)
          (let ((sl (hash-ref sht sk #f)))
            (when (ics-lmev2-state-slice? sl)
              (let* ((tid  (ics-lmev2-state-slice-traj-id sl))
                     (idx  (ics-lmev2-state-slice-state-index sl))
                     (env  (ics-lmev2-state-slice-environment sl))
                     (outc (ics-lmev2-state-slice-outcome sl))
                     (app  (let* ((post-app
                                    (apply append
                                           (map (lambda (d)
                                                  (let ((ns (hash-ref sht (%slice-key tid (fx+ idx d)) #f)))
                                                    (if (ics-lmev2-state-slice? ns)
                                                      (filter (lambda (ln)
                                                                (memq (ics-lmev2-line-control-role ln)
                                                                      '(status-banner checkbox-radio dropdown-option heading)))
                                                              (ics-lmev2-state-slice-appeared ns))
                                                      '())))
                                                '(1 2 3))))
                                  (comb (append (ics-lmev2-state-slice-appeared sl) post-app)))
                             (let lp ((xs comb) (k 0) (acc '()))
                               (if (or (null? xs) (fx>= k 10)) (reverse acc)
                                   (lp (cdr xs) (fx+ k 1) (cons (ics-lmev2-compact-aria-line (car xs) max-len: 76) acc))))))
                     (raw-ui (ics-lmev2-state-slice-ui-lines sl))
                     (pri-ui (append
                               (filter (lambda (ln) (memq (ics-lmev2-line-control-role ln) '(status-banner checkbox-radio dropdown-option toolbar-button form-field heading))) raw-ui)
                               (filter (lambda (ln) (not (eq? (ics-lmev2-line-control-role ln) 'other))) raw-ui)))
                     (uis  (let lp ((xs pri-ui) (k 0) (acc '()))
                             (if (or (null? xs) (fx>= k 18)) (reverse acc)
                                 (lp (cdr xs) (fx+ k 1) (cons (ics-lmev2-compact-aria-line (car xs) max-len: 72) acc)))))
                     (th   (%clip-str-budget (ics-lmev2-state-slice-thought sl) 96))
                     (val  (string-append
                             "url=" (%clip-str-budget (ics-lmev2-state-slice-url sl) 72)
                             " act=" (%clip-str-budget (ics-lmev2-state-slice-action sl) 72)
                             (if (fx> (string-length th) 0) (string-append " thought=" th) "")
                             (if (pair? app)
                               (string-append " appeared=[" (string-join app "; ") "]")
                               "")
                             (if (pair? uis)
                               (string-append " ui=[" (string-join uis "; ") "]")
                               ""))))
                (set! rows (cons (list "SLICE" sk val (string-append env "/" outc) tenant tid) rows))
                (set! edges (cons (cons sk tid) edges))
                (when (fx> idx 0)
                  (set! edges (cons (cons sk (%slice-key tid (fx- idx 1))) edges)))))))
        skeys))
    (values (append (reverse rows) extras) '() (reverse edges))))

(def (ics-lmev2-query-context
       (st : ics-lmev2-monoid-store)
       (question : :string)
       ctx-budget:     (budget : :integer := 3600)
       top-slices:     (top-k : :fixnum := 3)
       swa-ring-slack: (swa-slack : :t := #f))
  (let* ((pyr        (%get-or-build-monoid-pyramid st))
         (q-toks     (epistemic-extract-multilingual-atoms question min-len: 3))
         (eff-budget (min (:- budget :fixnum) 4000))
         (bpe-plan   (ics-project-bpe-calibrated-budget-plan eff-budget swa-win: 1024))
         (prefix-cap (if (and (fixnum? swa-slack) (fx> swa-slack 128))
                       (min 1600 (max 1100 (fx- eff-budget swa-slack)))
                       (min (epistemic-bpe-budget-allocation-prefix-cap bpe-plan) 1400)))
         (wit-floor  (epistemic-bpe-budget-allocation-witness-floor bpe-plan)))
    (let-values (((phrases ancs) (epistemic-extract-quoted-anchors question)))
      (let-values (((rec reranked q-ht anc-ht idf-ht)
                    (%route-ranked-slices st pyr q-toks ancs phrases)))
        (let* ((sht      (ics-lmev2-monoid-store-slice-by-key st))
               (wht      (ics-lmev2-monoid-store-workflow-by-tid st))
               (per-tid  (make-hash-table))
               (seen-key (make-hash-table))
               (chosen   '())
               (ret-tids '())
               (seen-tid (make-hash-table)))
          (def (add-choice! pr max-per-t)
            (let* ((lf  (car pr))
                   (key (ics-monoid-leaf-leaf-id lf))
                   (tid (ics-monoid-leaf-owner-id lf))
                   (cnt (hash-ref per-tid tid 0)))
              (when (and (fx< (length chosen) top-k)
                         (not (hash-key? seen-key key))
                         (fx< cnt max-per-t))
                (hash-put! seen-key key #t)
                (hash-put! per-tid tid (fx+ cnt 1))
                (set! chosen (cons pr chosen))
                (unless (hash-key? seen-tid tid)
                  (hash-put! seen-tid tid #t)
                  (set! ret-tids (cons tid ret-tids))))))
          ;; Pure structural outcome contrast (`Theorems 121, 147`): ALWAYS preserve
          ;; the highest Shannon-IDF slice in Slot #1; pair a complementary outcome
          ;; (`failure` vs `success`) within top-8 ONLY if its score is >= 50% of top-1!
          (when (pair? reranked)
            (let* ((top1    (car reranked))
                   (top1-sc (cdr top1))
                   (top1-o  (ics-lmev2-state-slice-outcome (ics-monoid-leaf-payload (car top1))))
                   (want-o  (if (string-ci=? top1-o "failure") "success" "failure"))
                   (top8    (let lp ((xs (cdr reranked)) (k 0) (acc '()))
                              (if (or (null? xs) (fx>= k 7)) (reverse acc)
                                  (lp (cdr xs) (fx+ k 1) (cons (car xs) acc)))))
                   (comp-pr (let lp ((xs top8))
                              (and (pair? xs)
                                   (let ((p (car xs)))
                                     (if (and (string-ci=? (ics-lmev2-state-slice-outcome (ics-monoid-leaf-payload (car p))) want-o)
                                              (fx>= (fx* (cdr p) 2) top1-sc))
                                       p (lp (cdr xs))))))))
              (add-choice! top1 1)
              (when comp-pr (add-choice! comp-pr 1))))
          ;; Fill remaining slots with diverse trajectories first (1 per trajectory), then top-2
          (for-each (lambda (pr) (add-choice! pr 1)) reranked)
          (for-each (lambda (pr) (add-choice! pr 2)) reranked)
          (set! chosen (reverse chosen))
          (set! ret-tids (reverse ret-tids))
          (let* ((env0 (if (pair? chosen)
                         (ics-lmev2-state-slice-environment (ics-monoid-leaf-payload (caar chosen)))
                         "memory")))
            (let-values (((corpus-tag atlas-lvls atlas-cov atlas-bpe)
                          (%get-or-build-domain-canonical-atlas st env0 prefix-cap)))
              (let* ((atlas-secs (apply append (map cdr atlas-lvls)))
                     (anc-id     (string-append "anchor_monoid_pyramid_" corpus-tag))
                     ;; Stratum-0 Anchor is 100% query-invariant (`Theorems 118-119`)
                     (anc-body   (string-append
                                   "PYRAMID: depth=" (number->string (ics-monoid-pyramid-depth pyr))
                                   " state_leaves=" (number->string (ics-monoid-pyramid-total-leaves pyr)) "\n"
                                   "Multilingual Trajectory Pyramid Anchor (" corpus-tag "). "
                                   "Each Stratum-1 section is an independent, content-addressed Org-Fold "
                                   "workflow or state-transition diff slab eligible for O(1) EMKV2 mounting."))
                     ;; Consolidate non-atlas workflow summaries into ONE compact Org section
                     ;; (avoiding 4 redundant ~85-BPE `:PROPERTIES:` drawers!).
                     (wf-secs
                      (let ((lines '()))
                        (for-each
                          (lambda (tid)
                            (unless (hash-key? atlas-cov tid)
                              (let ((wf (hash-ref wht tid #f)))
                                (when (ics-lmev2-workflow-summary? wf)
                                  (let ((fns  (ics-lmev2-workflow-summary-failure-notes wf))
                                        (acts (%clip-str-budget (ics-lmev2-workflow-summary-actions-brief wf) 110)))
                                    (set! lines
                                      (cons (string-append
                                              "- [" tid "/" (ics-lmev2-workflow-summary-outcome wf) "] "
                                              (%clip-str-budget (ics-lmev2-workflow-summary-goal wf) 90)
                                              (if (fx> (string-length acts) 0) (string-append " => " acts) "")
                                              (if (pair? fns) (string-append " | NOTE: " (%clip-str-budget (car fns) 90)) ""))
                                            lines)))))))
                          ret-tids)
                        (if (null? lines)
                          '()
                          (let-values (((wf-txt _rb _fb)
                                        (epistemic-truncate-to-calibrated-bpe
                                          (string-join (reverse lines) "\n")
                                          (if (fixnum? swa-slack) 72 140))))
                            (list (make-ics-star-causal-section-input
                                    "wf_summaries_compact"
                                    "RETRIEVED WORKFLOW SUMMARIES"
                                    wf-txt 50 '()))))))
                     ;; Theorem 122 + 151b: Corpus-wide closed-world check (`df == 0`)
                     (dfht    (ics-lmev2-monoid-store-df-table st))
                     (cw-reqs (filter (lambda (a)
                                        (and (fx>= (string-length a) 3)
                                             (not (let has-b? ((i 0))
                                                    (and (fx< i (string-length a))
                                                         (or (char=? (string-ref a i) #\{) (char=? (string-ref a i) #\}) (has-b? (fx+ i 1))))))))
                                      ancs))
                     (cw-obs  (filter (lambda (a) (fx> (hash-ref dfht a 0) 0)) cw-reqs))
                     (cw-rec  (epistemic-verify-closed-world-premise (list corpus-tag) cw-reqs (if (fx> (hash-length dfht) 0) (list corpus-tag) '()) cw-obs))
                     (cw-secs (if (and (eq? (closed-world-premise-receipt-verdict cw-rec) 'premise-refuted)
                                       (pair? (closed-world-premise-receipt-missing-witnesses cw-rec)))
                                (list (make-ics-star-causal-section-input
                                        "closed_world_premise_audit" "CLOSED-WORLD PREMISE VERIFICATION"
                                        (string-append "VERDICT: premise-refuted\nABSENT_QUERY_ATOMS_IN_ENTIRE_CORPUS: "
                                                       (string-join (closed-world-premise-receipt-missing-witnesses cw-rec) ", "))
                                        900 '()))
                                '()))
                     ;; Exact Theorem 125 + 148 BPE Conservation with accurate drawer overhead
                     ;; (`~38` BPE/slice) so Stratum-2 slices get ~230-260 BPE each inside SWA!
                     (sec-hdr-bpe 38)
                     (n-chosen    (max 1 (length chosen)))
                     (wf-tot-bpe  (if (pair? wf-secs)
                                    (fx+ sec-hdr-bpe (epistemic-estimate-calibrated-bpe-tokens
                                                       (ics-star-causal-section-input-body (car wf-secs))))
                                    0))
                     (cw-tot-bpe  (if (pair? cw-secs)
                                    (fx+ sec-hdr-bpe (epistemic-estimate-calibrated-bpe-tokens
                                                       (ics-star-causal-section-input-body (car cw-secs))))
                                    0))
                     (anc-tot-bpe (fx+ 90 (epistemic-estimate-calibrated-bpe-tokens anc-body)))
                     (fixed-bpe   (fx+ anc-tot-bpe atlas-bpe wf-tot-bpe cw-tot-bpe (fx* n-chosen sec-hdr-bpe) 30))
                     ;; Theorem 141b + 148b: SWA Ring-Slack Witness Conservation.
                     (raw-rem-bpe (max (fx* n-chosen 180) (fx- eff-budget fixed-bpe)))
                     (swa-rem-cap (if (and (fixnum? swa-slack) (fx> swa-slack 240))
                                    (max 360 (fx- swa-slack (fx+ wf-tot-bpe cw-tot-bpe (fx* n-chosen sec-hdr-bpe) 52)))
                                    raw-rem-bpe))
                     (rem-bpe     (min raw-rem-bpe swa-rem-cap))
                     (pri-terms   (append phrases ancs))
                     (sl-weights  (cond ((fx= n-chosen 1) '(100))
                                        ((fx= n-chosen 2) '(58 42))
                                        ((fx= n-chosen 3) '(45 32 23))
                                        (else '(35 27 21 17))))
                     (sl-secs
                      (let ((acc '()) (rk 100) (sl-idx 0))
                        (for-each
                          (lambda (pr)
                            (let* ((lf     (car pr))
                                   (sl     (ics-monoid-leaf-payload lf))
                                   (tid    (ics-lmev2-state-slice-traj-id sl))
                                   (idx    (ics-lmev2-state-slice-state-index sl))
                                   (wt     (if (fx< sl-idx (length sl-weights)) (list-ref sl-weights sl-idx) 20))
                                   (per-sl-bpe (max 120 (fxquotient (fx* rem-bpe wt) 100)))
                                   ;; Bounded Causal Post-Action Diff Horizon `[idx+1 .. idx+4]`
                                   (horizon-appeared
                                    (let lp-h ((step 1) (ha '()))
                                      (if (fx> step 4)
                                        (reverse ha)
                                        (let ((ns (hash-ref sht (%slice-key tid (fx+ idx step)) #f)))
                                          (if (ics-lmev2-state-slice? ns)
                                            (let ((a (ics-lmev2-state-slice-appeared ns)))
                                              (lp-h (fx+ step 1) (if (pair? a) (append (reverse a) ha) ha)))
                                            (lp-h (fx+ step 1) ha))))))
                                   (all-ui (ics-lmev2-state-slice-ui-lines sl))
                                   (inv    (ics-lmev2-extract-observed-inventory
                                             all-ui '() max-per-role: 14 priority-terms: pri-terms))
                                   (ui     (ics-lmev2-select-control-group-lines all-ui q-ht anc-ht '() 28 idf-ht: idf-ht))
                                   ;; Theorem 148a: 16/54/22/8% partition (unused D/I/C slack spills to U)
                                   (c-cap  (max 34 (fxquotient (fx* per-sl-bpe 16) 100)))
                                   (u-base (max 82 (fxquotient (fx* per-sl-bpe 54) 100)))
                                   (d-cap  (max 36 (fxquotient (fx* per-sl-bpe 22) 100)))
                                   (i-cap  (max 18 (fxquotient (fx* per-sl-bpe 8) 100)))
                                   (c-raw  (string-append
                                             "GQL_HANDLE: id='" tid "#" (number->string idx) "' traj_id='" tid "'\n"
                                             "GOAL: " (%clip-str-budget (ics-lmev2-state-slice-goal sl) 96) "\n"
                                             (%build-causal-transition-window sht tid idx)))
                                   (u-raw  (let ((emitted (make-hash-table))
                                                 (uparts  '()))
                                             (when (pair? ui)
                                               (for-each (lambda (x) (hash-put! emitted x #t)) ui)
                                               (set! uparts
                                                 (cons (string-append
                                                         "UI_CONTROLS_SNAPSHOT (DOM ORDER):\n"
                                                         (string-join (map (lambda (x) (string-append "| " (ics-lmev2-compact-aria-line x max-len: 88))) ui) "\n"))
                                                       uparts)))
                                             (let* ((app-sel (ics-lmev2-select-control-group-lines
                                                               (ics-lmev2-state-slice-appeared sl) q-ht anc-ht '() 8 idf-ht: idf-ht))
                                                    (app-new (filter (lambda (x) (not (hash-key? emitted x))) app-sel)))
                                               (when (pair? app-new)
                                                 (set! uparts
                                                   (cons (string-append
                                                           "APPEARED_CONTROLS (s" (number->string idx) "):\n"
                                                           (string-join (map (lambda (x) (string-append "+ " (ics-lmev2-compact-aria-line x max-len: 88))) app-new) "\n"))
                                                         uparts))))
                                             (string-join (reverse uparts) "\n")))
                                   (d-raw  (if (pair? horizon-appeared)
                                             (let ((napp (ics-lmev2-select-control-group-lines
                                                           horizon-appeared q-ht anc-ht '() 8 idf-ht: idf-ht)))
                                               (if (pair? napp)
                                                 (string-append
                                                   "POST_ACTION_DIFF (s" (number->string (fx+ idx 1)) "..s" (number->string (fx+ idx 3)) ") APPEARED:\n"
                                                   (string-join (map (lambda (x) (string-append "+ " (ics-lmev2-compact-aria-line x max-len: 88))) napp) "\n"))
                                                 ""))
                                             ""))
                                   (i-raw  (if (pair? inv) (string-trim (ics-lmev2-render-observed-inventory inv)) ""))
                                   (parts  '()))
                              (let-values (((c-txt _r1 c-used) (epistemic-truncate-to-calibrated-bpe c-raw c-cap))
                                           ((d-txt _r3 d-used) (epistemic-truncate-to-calibrated-bpe d-raw d-cap))
                                           ((i-txt _r4 i-used) (epistemic-truncate-to-calibrated-bpe i-raw i-cap)))
                                (let* ((slack (fx+ (max 0 (fx- c-cap c-used))
                                                   (fx+ (max 0 (fx- d-cap d-used))
                                                        (max 0 (fx- i-cap i-used)))))
                                       (u-cap (fx+ u-base slack)))
                                  (let-values (((u-txt _r2 _u-used) (epistemic-truncate-to-calibrated-bpe u-raw u-cap)))
                                    (when (fx> (string-length c-txt) 0) (set! parts (cons c-txt parts)))
                                    (when (fx> (string-length u-txt) 0) (set! parts (cons u-txt parts)))
                                    (when (fx> (string-length d-txt) 0) (set! parts (cons d-txt parts)))
                                    (when (fx> (string-length i-txt) 0) (set! parts (cons i-txt parts))))))
                              (let-values (((clipped _rb _fb)
                                            (epistemic-truncate-to-calibrated-bpe
                                              (string-join (reverse parts) "\n") per-sl-bpe)))
                                (set! acc (cons (make-ics-star-causal-section-input
                                                  (string-append "slice_" tid "_s" (number->string idx))
                                                  (string-append "TRAJECTORY " tid " ("
                                                                 (ics-lmev2-state-slice-environment sl) "/"
                                                                 (ics-lmev2-state-slice-outcome sl)
                                                                 ", state " (number->string idx) "/"
                                                                 (number->string (ics-lmev2-state-slice-total-states sl)) ")")
                                                  clipped rk '())
                                                acc)))
                              (set! rk (fx+ rk 10))
                              (set! sl-idx (fx+ sl-idx 1))))
                          chosen)
                        (reverse acc)))
                     (org-doc   (ics-project-star-causal-org-context
                                  anc-id
                                  "KONTINUUM 240-BIT MONOID PYRAMID STATE-SLICE ANCHOR"
                                  anc-body
                                  (append sl-secs wf-secs cw-secs)
                                  canonical-prefix-levels: atlas-lvls
                                  tenant-domain: (string-append "lmev2-" corpus-tag)
                                  verify-track: "measure-conserving-splice")))
                (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget org-doc eff-budget)))
                  (values trunc
                          ret-tids
                          (list (cons 'context-tokens raw-t)
                                (cons 'truncated-tokens fin-t)
                                (cons 'canonical-prefix-sections (length atlas-secs))
                                (cons 'canonical-prefix-bpe atlas-bpe)
                                (cons 'pyramid-depth (ics-monoid-pyramid-depth pyr))
                                (cons 'max-internal-bpe (ics-monoid-route-receipt-max-hop-bpe rec))
                                (cons 'all-levels-zero-fold? (ics-monoid-route-receipt-all-hops-zero-fold? rec))
                                (cons 'oopp-comp-1-count (ics-monoid-route-receipt-oopp-comp-1-count rec)))))))))))))
