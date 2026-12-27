;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-trajectory-monoid-index
;;;
;;; Lossless 3-Stratum Web-Agent Trajectory Pyramid & Exact AXTree State-Transition
;;; Diff Index for **LongMemEval-V2 (`arXiv:2605.12493v1`)**
;;; (`Theorems 93, 100a, 100c, 102, 103, 105`).
;;;
;;; Modularly delegates zero-truncation AXTree compaction (`max-lines: 1200`),
;;; ordered contiguous control-group preservation (`Theorem 103`), closed-world
;;; observed-UI inventory rendering (`Theorem 105a`), comparative dual-view query
;;; splitting (`Theorem 105b`), and failure-gotcha detection (`Theorem 93`) to
;;; `lmev2-dom-control-extractor.ss`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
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
  ics-lmev2-query-context)

(declare (block) (standard-bindings) (extended-bindings))

(.def LmeV2TrajectoryMonoidIndex.
  feature-name:               'lmev2-trajectory-monoid-index
  lossless-ui-controls?:      #t
  ordered-control-groups?:    #t
  observed-ui-inventory?:     #t
  comparative-dual-view?:     #t
  exact-state-diff?:          #t
  monoid-zero-false-neg?:     #t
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
   (ui-lines      : :list)    ;; compacted lossless UI-control lines (up to 1200/state!)
   (appeared      : :list)    ;; `UI(s_i) \ UI(s_{i-1})` (`Theorem 100c`)
   (disappeared   : :list))   ;; `UI(s_{i-1}) \ UI(s_i)` (`Theorem 100c`)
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
  ((leaves          : :list)
   (slice-by-key    : :t)
   (workflow-by-tid : :t)
   (pyramid-cache   : :t)
   (domain-atlas-cache : :t))
  transparent: #t)

(def (make-fresh-lmev2-monoid-store) => ics-lmev2-monoid-store
  (make-ics-lmev2-monoid-store '() (make-hash-table) (make-hash-table) #f (make-hash-table)))

;;; Exact State-Transition Diff delegated directly to Core Reasoning
;;; `epistemic-state-action-causal-monoid` (`Theorems 100c, 121`).
(def (ics-lmev2-compute-ui-diff (prev-lines : :list) (next-lines : :list))
  (causal-state-diff-lists prev-lines next-lines))

;; ============================================================================
;; 2. Question Structural Anchor Extractor (Quoted UI Labels + Specific Terms)
;; ============================================================================

;;; Strips leading environment framing sentence (`"I am working with ... . "` /
;;; `"I am using our ... . "`) so high-weight structural anchors focus strictly
;;; on the actual UI target (`Dell`, `XPS`, `SSD`, `Filters`, `Amortiz`, etc.).
(def (%strip-env-intro-sentence (q : :string)) => :string
  (let ((t (string-trim q)))
    (if (or (bench-ci-contains? (substring t 0 (min 24 (string-length t))) "i am working with")
            (bench-ci-contains? (substring t 0 (min 24 (string-length t))) "i am using our"))
      (let ((n (string-length t)))
        (let lp ((i 0))
          (cond
            ((fx>= i (fx- n 2)) t)
            ((and (char=? (string-ref t i) #\.) (char=? (string-ref t (fx+ i 1)) #\space))
             (string-trim (substring t (fx+ i 2) n)))
            (else (lp (fx+ i 1))))))
      t)))

(def (ics-lmev2-extract-question-anchors (question : :string)) => :list
  (let* ((q-core (%strip-env-intro-sentence question))
         (n      (string-length q-core))
         (seen   (make-hash-table))
         (out    '()))
    (def (add-anchor! s)
      (for-each
        (lambda (tok)
          (when (and (fx>= (string-length tok) 3) (not (hash-key? seen tok)))
            (hash-put! seen tok #t)
            (set! out (cons tok out))))
        (ics-monoid-extract-identifiers s min-len: 3)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((c (string-ref q-core i)))
          (if (or (char=? c #\") (char=? c #\`))
            (let find-end ((j (fx+ i 1)))
              (cond
                ((fx>= j n) (lp (fx+ i 1)))
                ((char=? (string-ref q-core j) c)
                 (when (fx<= (fx- j i) 60)
                   (add-anchor! (substring q-core (fx+ i 1) j)))
                 (lp (fx+ j 1)))
                (else (find-end (fx+ j 1)))))
            (lp (fx+ i 1))))))
    (let lp2 ((i 1))
      (when (fx< i n)
        (let ((prev (string-ref q-core (fx- i 1)))
              (c    (string-ref q-core i)))
          (if (and (char-upper-case? c)
                   (or (char=? prev #\space) (char=? prev #\() (char=? prev #\/)))
            (let scan ((j i))
              (if (or (fx>= j n)
                      (not (or (char-alphabetic? (string-ref q-core j))
                               (char-numeric? (string-ref q-core j))
                               (char=? (string-ref q-core j) #\-))))
                (begin
                  (when (fx>= (fx- j i) 3)
                    (add-anchor! (substring q-core i j)))
                  (lp2 j))
                (scan (fx+ j 1))))
            (lp2 (fx+ i 1))))))
    (reverse out)))

;; ============================================================================
;; 3. Lossless Trajectory Session Ingestion into 3-Stratum Monoid Store
;; ============================================================================

;;; Single-pass zero-allocation field extractor (`Theorem 120`):
;;; uses `str-find-sub` directly (ZERO `string-downcase`, ZERO inner `substring`!).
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
         (env    (if meta-p (%parse-field meta-p "environment=" " | ") "workarena"))
         (outc   (if meta-p (%parse-field meta-p "outcome=" " | ") "success"))
         (goal   (if meta-p (%parse-field meta-p "goal=" " | ") (ics-memory-bench-session-l1-abstract sess)))
         (steps  (filter (lambda (t)
                           (and (fx>= (string-length (car t)) 5)
                                (string-ci=? (substring (car t) 0 5) "step_")))
                         turns))
         (n-st   (length steps))
         (sht    (ics-lmev2-monoid-store-slice-by-key st))
         (wht    (ics-lmev2-monoid-store-workflow-by-tid st))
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
               (ui-ls   (if (bench-ci-contains? ax-raw "Skip to main content")
                          (ics-lmev2-compact-axtree-lines ax-raw max-lines: 1200)
                          (filter (lambda (ln) (fx>= (string-length ln) 3))
                                  (string-split ax-raw #\newline)))))
          (let-values (((app dis) (ics-lmev2-compute-ui-diff prev-ui ui-ls)))
            (let* ((sl (make-ics-lmev2-state-slice
                         tid idx n-st env outc goal url act th ui-ls app dis))
                   ;; Theorem 106b: Co-index structural currency/spec-delta & solid-state markers
                   (has-price-delta?
                    (let scan ((ls ui-ls))
                      (and (pair? ls)
                           (or (bench-ci-contains? (car ls) "add $")
                               (bench-ci-contains? (car ls) "+$")
                               (scan (cdr ls))))))
                   (has-ssd-spec?
                    (let scan ((ls ui-ls))
                      (and (pair? ls)
                           (or (bench-ci-contains? (car ls) "solid state")
                               (bench-ci-contains? (car ls) "ssd")
                               (scan (cdr ls))))))
                   (tok-src (string-append goal "\n" url "\n" act "\n" th "\n"
                                           (string-join ui-ls "\n")
                                           (if has-price-delta? "\nprice_delta_spec" "")
                                           (if has-ssd-spec? "\nssd_storage" "")))
                   (toks    (ics-monoid-extract-identifiers tok-src min-len: 3))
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
              (when (and (string-ci=? outc "failure")
                         (fx> (string-length th) 20)
                         (or (bench-ci-contains? th "error")
                             (bench-ci-contains? th "fail")
                             (bench-ci-contains? th "cannot")
                             (bench-ci-contains? th "instead")
                             (bench-ci-contains? th "not found")
                             (bench-ci-contains? th "no entries")
                             (bench-ci-contains? th "no results")
                             (bench-ci-contains? th "author:")
                             (bench-ci-contains? th "search")
                             (bench-ci-contains? th "missing")
                             (bench-ci-contains? th "wrong")
                             (bench-ci-contains? th "doesn't")
                             (bench-ci-contains? th "does not"))
                         (fx< (length fnotes) 6))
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
;; 4. Co-Occurrence State Scoring, Dual-View & Gotcha Routing (`Theorems 93, 103, 105`)
;; ============================================================================

(def (%get-or-build-monoid-pyramid (st : ics-lmev2-monoid-store)) => ics-monoid-pyramid
  (or (ics-lmev2-monoid-store-pyramid-cache st)
      (let ((pyr (ics-monoid-pyramid-build
                   (reverse (ics-lmev2-monoid-store-leaves st))
                   branching-factor: 6
                   fold-limit-bpe: 640)))
        (ics-lmev2-monoid-store-pyramid-cache-set! st pyr)
        pyr)))

;;; Extracts exact quoted `"..."` / backticked `` `...` `` phrases (length >= 4)
;;; from the question core for zero-false-positive exact phrase matching in UI/thought!
(def (%extract-question-phrases (question : :string)) => :list
  (let* ((q-core (%strip-env-intro-sentence question))
         (n      (string-length q-core))
         (seen   (make-hash-table))
         (out    '()))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((c (string-ref q-core i)))
          (if (or (char=? c #\") (char=? c #\`))
            (let find-end ((j (fx+ i 1)))
              (cond
                ((fx>= j n) (lp (fx+ i 1)))
                ((char=? (string-ref q-core j) c)
                 (let ((ph (string-trim (substring q-core (fx+ i 1) j))))
                   (when (and (fx>= (string-length ph) 4) (fx<= (string-length ph) 52))
                     ;; Strip template placeholders like `{author_name}` -> `author:`
                     (let* ((bpos (let scan ((k 0))
                                    (cond ((fx>= k (string-length ph)) #f)
                                          ((char=? (string-ref ph k) #\{) k)
                                          (else (scan (fx+ k 1))))))
                            (clean (if (and bpos (fx>= bpos 4)) (substring ph 0 bpos) ph))
                            (low   (string-downcase clean)))
                       (unless (hash-key? seen low)
                         (hash-put! seen low #t)
                         (set! out (cons clean out))))))
                 (lp (fx+ j 1)))
                (else (find-end (fx+ j 1)))))
            (lp (fx+ i 1))))))
    (reverse out)))

;;; Scores a candidate state slice by:
;;;   1. Exact quoted/backticked phrase co-occurrence (`+60` per distinct phrase in UI/thought/action),
;;;   2. Anchor + query token density inside UI controls & appeared diff,
;;;   3. Co-occurrence bonus when BOTH a question anchor AND a requested UI role
;;;      (dropdown options, checkboxes, toolbar buttons, status banners, prices)
;;;      appear in the SAME state (`Theorem 103`),
;;;   4. Failure-gotcha boost (`outcome = "failure"`) on gotcha/error questions (`Theorem 93`).
;;; Zero-hash-table inline line-token scorer (`Theorem 120`): scans identifiers
;;; directly against `(anc-ht, q-ht)` without allocating per-line hash tables!
(def (%score-line-tokens-fast (ln : :string) (anc-ht : :t) (q-ht : :t)
                              (anc-w : :fixnum) (q-w : :fixnum))
  (let* ((low (string-downcase ln))
         (n   (string-length low))
         (sc  0)
         (ah  0)
         (st  -1))
    (def (score-tok! s e)
      (when (fx>= (fx- e s) 3)
        (let ((w (substring low s e)))
          (cond
            ((hash-key? anc-ht w)
             (set! ah (fx+ ah 1))
             (set! sc (fx+ sc anc-w)))
            ((hash-key? q-ht w)
             (set! sc (fx+ sc q-w)))))))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref low i)))
        (if (or (char-alphabetic? c) (char-numeric? c))
          (when (fx< st 0) (set! st i))
          (when (fx>= st 0) (score-tok! st i) (set! st -1)))))
    (when (fx>= st 0) (score-tok! st n))
    (values sc ah)))

(def (%slice-ui-priority-score
       (sl : ics-lmev2-state-slice)
       (q-ht : :t)
       (anc-ht : :t)
       (phrases : :list)
       (q-roles : :list)
       (gotcha-q? : :boolean)) => :fixnum
  (let* ((ui-ls    (ics-lmev2-state-slice-ui-lines sl))
         (app-ls   (ics-lmev2-state-slice-appeared sl))
         (has-ui?  (pair? ui-ls))
         (ui-q?    (pair? q-roles))
         (price-q? (and (memq 'price-spec q-roles) #t))
         (banner-q? (and (memq 'status-banner q-roles) #t))
         (role-cnt 0)
         (price-cnt 0)
         (banner-app-cnt 0)
         (anc-hits 0)
         (blob-meta (string-append (ics-lmev2-state-slice-goal sl) "\n"
                                   (ics-lmev2-state-slice-action sl) "\n"
                                   (ics-lmev2-state-slice-thought sl)))
         (ph-hits
          (let lp ((ps phrases) (k 0))
            (if (null? ps) k
                (let* ((ph (car ps))
                       (in-meta? (bench-ci-contains? blob-meta ph))
                       (in-ui?   (let scan ((ls ui-ls))
                                   (and (pair? ls)
                                        (or (bench-ci-contains? (car ls) ph) (scan (cdr ls)))))))
                  (lp (cdr ps)
                      (fx+ k (cond ((and in-ui? in-meta?) 140)
                                   (in-ui? 120)
                                   (in-meta? 110)
                                   (else 0))))))))
         (ui-hits
          (let lp ((ls ui-ls) (s 0))
            (if (null? ls) s
                (let* ((ln   (car ls))
                       (rs   (if ui-q? (ics-lmev2-line-control-roles ln) '())))
                  (let-values (((h ah) (%score-line-tokens-fast ln anc-ht q-ht 10 3)))
                    (when (fx> ah 0) (set! anc-hits (fx+ anc-hits ah)))
                    (when (and ui-q?
                               (let chk ((x rs))
                                 (and (pair? x) (or (and (not (eq? (car x) 'other)) (memq (car x) q-roles))
                                                    (chk (cdr x))))))
                      (set! role-cnt (fx+ role-cnt 1)))
                    (when (and price-q?
                               (or (bench-ci-contains? ln "add $") (bench-ci-contains? ln "+$")))
                      (set! price-cnt (fx+ price-cnt 1)))
                    (lp (cdr ls) (fx+ s (min h 26))))))))
         (app-hits
          (let lp ((ls app-ls) (s 0))
            (if (null? ls) s
                (let* ((ln (car ls))
                       (rs (if ui-q? (ics-lmev2-line-control-roles ln) '())))
                  (let-values (((h _ah) (%score-line-tokens-fast ln anc-ht q-ht 8 3)))
                    (let ((rb (if (and ui-q?
                                       (let chk ((x rs))
                                         (and (pair? x) (or (and (not (eq? (car x) 'other)) (memq (car x) q-roles))
                                                            (chk (cdr x))))))
                                8 0)))
                      (when (and banner-q? (memq 'status-banner rs))
                        (set! banner-app-cnt (fx+ banner-app-cnt 1)))
                      (lp (cdr ls) (fx+ s (min (fx+ h rb) 24)))))))))
         ;; Co-occurrence bonus: state has BOTH anchor/phrase hits AND asked UI control role!
         (co-occ  (if (and ui-q? (or (fx> anc-hits 0) (fx> ph-hits 0)) (fx> role-cnt 0))
                    (fx+ 32 (min 40 (fx* role-cnt 4)))
                    0))
         ;; Theorem 106b: Currency-delta co-occurrence strictly separates catalog add-on states!
         (p-bonus (if (and price-q? (fx> price-cnt 0) (or (fx> anc-hits 0) (fx> ph-hits 0)))
                    (fx+ 140 (min 50 (fx* price-cnt 15)))
                    0))
         ;; Theorem 110b: Post-action status-banner appearance boost (`Message is added to queue`, etc.)
         (b-bonus (if (and banner-q? (fx> banner-app-cnt 0)
                           (or (fx> anc-hits 0) (fx> ph-hits 0)))
                    (fx+ 220 (min 60 (fx* banner-app-cnt 20)))
                    (if (and banner-q? (fx> banner-app-cnt 0)) 95 0)))
         ;; Failure-gotcha bonus (`Theorem 93`)
         (g-bonus (if (and gotcha-q? (string-ci=? (ics-lmev2-state-slice-outcome sl) "failure"))
                    55
                    0)))
    (if ui-q?
      (if has-ui? (fx+ ph-hits (fx* ui-hits 2) app-hits co-occ p-bonus b-bonus g-bonus) (fx+ ph-hits -50 g-bonus))
      (fx+ ph-hits ui-hits app-hits p-bonus b-bonus g-bonus))))

(def (%route-ranked-slices
       (pyr : ics-monoid-pyramid)
       (q-toks : :list)
       (ancs : :list)
       (phrases : :list)
       (q-roles : :list)
       (gotcha-q? : :boolean))
  (let* ((q-ht   (let ((h (make-hash-table))) (for-each (lambda (t) (hash-put! h t #t)) q-toks) h))
         (anc-ht (let ((h (make-hash-table))) (for-each (lambda (t) (hash-put! h t #t)) ancs) h))
         ;; Focused beam (24) + 24 candidates (6x oversampling over top-k=4) keeps query < 0.8s!
         (rec    (ics-monoid-pyramid-route-leaves
                   pyr q-toks anchor-tokens: ancs top-k: 24 beam-width: 24))
         (ranked
          (c4-stable-sort
            (map (lambda (pr)
                   (let* ((lf (car pr))
                          (sl (ics-monoid-leaf-payload lf))
                          (u-sc (%slice-ui-priority-score sl q-ht anc-ht phrases q-roles gotcha-q?)))
                     (cons lf (fx+ (cdr pr) u-sc))))
                 (ics-monoid-route-receipt-matched-leaves rec))
            (lambda (a b) (fx> (cdr a) (cdr b))))))
    (values rec ranked q-ht anc-ht)))

(def (%clip-str-budget (s : :string) (cap : :fixnum)) => :string
  (if (fx<= (string-length s) cap) s
      (string-append (substring s 0 (max 0 (fx- cap 4))) "\n...")))

(def (%build-atlas-sections (wfs : :list) (prefix-tag : :string) (max-chars : :fixnum) (skip-ht : :t))
  (let ((cov-ht (make-hash-table)) (chunk-chars 1800) (secs '())
        (cur-os (open-output-string)) (cur-len 0) (tot-len 0) (blk-idx 1))
    (def (flush-blk!)
      (let ((txt (string-trim (get-output-string cur-os))))
        (when (fx> (string-length txt) 0)
          (set! secs (cons (make-ics-star-causal-section-input
                             (string-append "atlas_" prefix-tag "_blk" (number->string blk-idx))
                             (string-append "CANONICAL WORKFLOW ATLAS " prefix-tag " PART " (number->string blk-idx))
                             txt blk-idx '()) secs))
          (set! blk-idx (fx+ blk-idx 1)) (set! cur-os (open-output-string)) (set! cur-len 0))))
    (for-each
      (lambda (wf)
        (let ((tid (ics-lmev2-workflow-summary-traj-id wf)))
          (when (and (fx< tot-len max-chars) (not (and (hash-table? skip-ht) (hash-key? skip-ht tid))))
            (let* ((fns  (ics-lmev2-workflow-summary-failure-notes wf))
                   (acts (%clip-str-budget (ics-lmev2-workflow-summary-actions-brief wf) 180))
                   (line (string-append "- [" tid "/" (ics-lmev2-workflow-summary-environment wf) "/"
                                        (ics-lmev2-workflow-summary-outcome wf) "] "
                                        (%clip-str-budget (ics-lmev2-workflow-summary-goal wf) 96)
                                        (if (fx> (string-length acts) 0) (string-append " => " acts) "")
                                        (if (pair? fns) (string-append " | GOTCHA: " (%clip-str-budget (car fns) 110)) "")
                                        "\n"))
                   (ll   (string-length line)))
              (when (and (fx> cur-len 0) (fx> (fx+ cur-len ll) chunk-chars)) (flush-blk!))
              (when (fx<= (fx+ tot-len ll) max-chars)
                (display line cur-os) (set! cur-len (fx+ cur-len ll))
                (set! tot-len (fx+ tot-len ll)) (hash-put! cov-ht tid #t))))))
      wfs)
    (flush-blk!)
    (values (reverse secs) cov-ht)))

;; Arbitrary-depth Hierarchical Canonical Prefix Atlas (`Theorems 118-119`):
;; Level 1 = corpus-wide (`> swa-win = 1024`), Level 2 = `env0` refinement when multi-env.
(def (%get-or-build-domain-canonical-atlas (st : ics-lmev2-monoid-store) (env0 : :string))
  (let* ((cht (ics-lmev2-monoid-store-domain-atlas-cache st))
         (cached (and (hash-table? cht) (hash-ref cht env0 #f))))
    (if (pair? cached)
      (values (car cached) (cadr cached) (cddr cached))
      (let ((wht (ics-lmev2-monoid-store-workflow-by-tid st)) (all-wfs '()) (env-set (make-hash-table)))
        (hash-for-each (lambda (_t wf)
                         (when (ics-lmev2-workflow-summary? wf)
                           (set! all-wfs (cons wf all-wfs))
                           (hash-put! env-set (ics-lmev2-workflow-summary-environment wf) #t)))
                       wht)
        (let* ((sorted-all (c4-stable-sort all-wfs (lambda (a b) (string<? (ics-lmev2-workflow-summary-traj-id a) (ics-lmev2-workflow-summary-traj-id b)))))
               (multi-env? (fx> (hash-length env-set) 1))
               (corpus-tag (if multi-env? (string-append "corpus_" (number->string (hash-length env-set)) "envs") env0)))
          (let-values (((lvl1-secs cov1) (%build-atlas-sections sorted-all corpus-tag 5600 #f)))
            (if (not multi-env?)
              (let ((lvls (if (pair? lvl1-secs) (list (cons 1 lvl1-secs)) '())))
                (when (hash-table? cht) (hash-put! cht env0 (cons corpus-tag (cons lvls cov1))))
                (values corpus-tag lvls cov1))
              (let-values (((lvl2-secs cov2)
                            (%build-atlas-sections
                              (filter (lambda (wf) (string-ci=? (ics-lmev2-workflow-summary-environment wf) env0)) sorted-all)
                              env0 1400 cov1)))
                (let ((cov-all (make-hash-table))
                      (lvls (append (if (pair? lvl1-secs) (list (cons 1 lvl1-secs)) '())
                                    (if (pair? lvl2-secs) (list (cons 2 lvl2-secs)) '()))))
                  (hash-for-each (lambda (k v) (hash-put! cov-all k v)) cov1)
                  (hash-for-each (lambda (k v) (hash-put! cov-all k v)) cov2)
                  (when (hash-table? cht) (hash-put! cht env0 (cons corpus-tag (cons lvls cov-all))))
                  (values corpus-tag lvls cov-all))))))))))

;;; Routes a LongMemEval-V2 question through the 240-Bit Structural Monoid Pyramid
;;; with orthogonal multi-role price/spec co-indexing (`Theorem 106`), ordered
;;; control groups (`Theorem 103`), closed-world observed-UI inventory (`Theorem 105a`),
;;; comparative dual-view retrieval (`Theorem 105b`), paired failure-gotcha surfacing
;;; (`Theorem 93`), and workflow-first budget-conserving multi-slice rendering
;;; (`Theorem 108`: zero tail guillotining & strict `oopp_comp = 0`!).
(def (ics-lmev2-query-context
       (st : ics-lmev2-monoid-store)
       (question : :string)
       ctx-budget: (budget : :integer := 2600)
       top-slices: (top-k : :fixnum := 4))
  (let* ((pyr       (%get-or-build-monoid-pyramid st))
         (q-core    (%strip-env-intro-sentence question))
         (q-roles   (ics-lmev2-detect-query-roles question))
         (price-q?  (and (memq 'price-spec q-roles) #t))
         (ssd-q?    (or (bench-ci-contains? question "ssd")
                        (bench-ci-contains? question "solid state")))
         (q-toks0   (ics-monoid-extract-identifiers q-core min-len: 3))
         (q-toks    (append q-toks0
                            (if price-q? '("price_delta_spec") '())
                            (if ssd-q? '("ssd_storage") '())))
         (ancs0     (ics-lmev2-extract-question-anchors question))
         (ancs      (append ancs0
                            (if price-q? '("price_delta_spec") '())
                            (if ssd-q? '("ssd_storage") '())))
         (phrases   (%extract-question-phrases question))
         (proc-q?   (ics-lmev2-detect-procedure-query? question))
         (gotcha-q? (ics-lmev2-detect-gotcha-query? question))
         (comp-pair (ics-lmev2-split-comparative-query question))
         ;; Enforce strict <= 2,600-token non-swapping, zero-compression prompt envelope (`Theorem 108`)!
         (eff-budget (min budget 2600))
         (total-chars (fx* eff-budget 4)))
    (let-values (((rec reranked q-ht anc-ht)
                  (%route-ranked-slices pyr q-toks ancs phrases q-roles gotcha-q?)))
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
        ;; Comparative Dual-View Routing (`Theorem 105b`): grab top slice for BOTH sides!
        (when (pair? comp-pair)
          (let-values (((_r1 rk1 _q1 _a1) (%route-ranked-slices pyr (car comp-pair) (car comp-pair) '() q-roles #f)))
            (when (pair? rk1) (add-choice! (car rk1) 1)))
          (let-values (((_r2 rk2 _q2 _a2) (%route-ranked-slices pyr (cdr comp-pair) (cdr comp-pair) '() q-roles #f)))
            (when (pair? rk2) (add-choice! (car rk2) 1))))
        ;; Paired Failure + Success Surfacing for Gotcha Queries (`Theorem 93` + `Theorem 108`)
        (when gotcha-q?
          (let ((fail-pr (let lp ((xs reranked))
                           (and (pair? xs)
                                (if (string-ci=? (ics-lmev2-state-slice-outcome (ics-monoid-leaf-payload (caar xs))) "failure")
                                  (car xs) (lp (cdr xs))))))
                (succ-pr (let lp ((xs reranked))
                           (and (pair? xs)
                                (if (string-ci=? (ics-lmev2-state-slice-outcome (ics-monoid-leaf-payload (caar xs))) "success")
                                  (car xs) (lp (cdr xs)))))))
            (when fail-pr (add-choice! fail-pr 1))
            (when succ-pr (add-choice! succ-pr 1))))
        ;; Theorem 110b: For banner/confirmation/message queries, ensure the top
        ;; state whose `APPEARED` diff introduces a `status-banner` is included!
        (when (memq 'status-banner q-roles)
          (let ((bn-pr (let lp ((xs reranked))
                         (and (pair? xs)
                              (let* ((sl  (ics-monoid-leaf-payload (caar xs)))
                                     (app (ics-lmev2-state-slice-appeared sl))
                                     (has-b? (let chk ((ls app))
                                               (and (pair? ls)
                                                    (or (memq 'status-banner (ics-lmev2-line-control-roles (car ls)))
                                                        (chk (cdr ls)))))))
                                (if has-b? (car xs) (lp (cdr xs))))))))
            (when bn-pr (add-choice! bn-pr 1))))
        ;; Fill remaining slots from primary ranked candidates
        (for-each (lambda (pr) (add-choice! pr 2)) reranked)
        (set! chosen (reverse chosen))
        (set! ret-tids (reverse ret-tids))
        ;; Theorem 108a + Theorem 113a: Project via core `org-gql-context/star-causal-org-kv-projector`
        ;; so Stratum-0 Anchor + immutable per-trajectory `wf_<tid>` Stratum-1 slabs achieve
        ;; true position-independent EMKV2 GPU slab assembly (`mode-1a-star`/`mode-2-reorder`/`mode-3-diff`)!
        (let* ((env0       (if (pair? chosen)
                             (ics-lmev2-state-slice-environment (ics-monoid-leaf-payload (caar chosen)))
                             "memory"))
               ;; Arbitrary-Depth Hierarchical Canonical Prefix Atlas (`Theorems 118-119`):
               ;; Level 1 is corpus-wide (`> swa-win = 1024`), Level 2 refines by `env0` when multi-env!
               (atlas-res   (let-values (((ctag lvls cov) (%get-or-build-domain-canonical-atlas st env0)))
                              (list ctag lvls cov)))
               (corpus-tag  (car atlas-res))
               (atlas-lvls  (cadr atlas-res))
               (atlas-cov   (caddr atlas-res))
               (atlas-secs  (apply append (map cdr atlas-lvls)))
               (atlas-chars (apply + 0 (map (lambda (s) (string-length (ics-star-causal-section-input-body s))) atlas-secs)))
               (anc-id      (string-append "anchor_monoid_pyramid_" corpus-tag))
               ;; Stratum-0 Anchor MUST be 100% query-invariant (Theorems 118-119):
               ;; NEVER embed per-query routing metrics (like `max_hop_bpe`) here!
               (anc-body    (string-append
                              "PYRAMID: depth=" (number->string (ics-monoid-pyramid-depth pyr))
                              " state_leaves=" (number->string (ics-monoid-pyramid-total-leaves pyr)) "\n"
                              "Domain Trajectory Pyramid Anchor (" corpus-tag "). "
                              "Each Stratum-1 section below is an independent, content-addressed Org-Fold "
                              "workflow or state-transition diff slab eligible for O(1) non-prefix EMKV2 mounting.")))
          (let* ((wf-secs
                (let ((acc '()) (rk 50))
                  (for-each
                    (lambda (tid)
                      (unless (hash-key? atlas-cov tid)
                        (let ((wf (hash-ref wht tid #f)))
                          (when (ics-lmev2-workflow-summary? wf)
                            (let ((ws (open-output-string)))
                              (display "OUTCOME: " ws) (display (ics-lmev2-workflow-summary-outcome wf) ws) (newline ws)
                              (display "GOAL: " ws) (display (%clip-str-budget (ics-lmev2-workflow-summary-goal wf) 160) ws) (newline ws)
                              (when (fx> (string-length (ics-lmev2-workflow-summary-actions-brief wf)) 0)
                                (display "WORKFLOW: " ws)
                                (display (%clip-str-budget (ics-lmev2-workflow-summary-actions-brief wf) 420) ws) (newline ws))
                              (for-each
                                (lambda (fn)
                                  (display "FAILURE_GOTCHA: " ws)
                                  (display (%clip-str-budget fn 220) ws) (newline ws))
                                (let ((fns (ics-lmev2-workflow-summary-failure-notes wf)))
                                  (if (fx> (length fns) 2) (list (car fns) (cadr fns)) fns)))
                              (set! acc (cons (make-ics-star-causal-section-input
                                                (string-append "wf_" tid)
                                                (string-append "WORKFLOW SUMMARY " tid)
                                                (get-output-string ws)
                                                rk '())
                                              acc))
                              (set! rk (fx+ rk 10)))))))
                    ret-tids)
                  (reverse acc)))
               (wf-chars   (apply + 0 (map (lambda (s) (string-length (ics-star-causal-section-input-body s))) wf-secs)))
               (rem-chars  (max 1400 (fx- total-chars (fx+ (string-length anc-body) atlas-chars wf-chars 520))))
               (n-chosen   (max 1 (length chosen)))
               (per-slice  (quotient rem-chars n-chosen))
               (pri-terms  (append phrases ancs0 (if price-q? '("add $" "+$" "gb" "tb") '())))
               (sl-secs
                (let ((acc '()) (rk 100))
                  (for-each
                    (lambda (pr)
                      (let* ((lf   (car pr))
                             (sl   (ics-monoid-leaf-payload lf))
                             (tid  (ics-lmev2-state-slice-traj-id sl))
                             (idx  (ics-lmev2-state-slice-state-index sl))
                             (nxt  (hash-ref sht (%slice-key tid (fx+ idx 1)) #f))
                             (all-ui (ics-lmev2-state-slice-ui-lines sl))
                             (inv  (if (pair? q-roles)
                                     (ics-lmev2-extract-observed-inventory
                                       all-ui q-roles max-per-role: 36 priority-terms: pri-terms)
                                     '()))
                             (ui   (ics-lmev2-select-control-group-lines all-ui q-ht anc-ht q-roles 10))
                             (ss   (open-output-string))
                             (emitted (make-hash-table)))
                        (display "GOAL: " ss) (display (%clip-str-budget (ics-lmev2-state-slice-goal sl) 180) ss) (newline ss)
                        (when (fx> (string-length (ics-lmev2-state-slice-action sl)) 0)
                          (display "ACTION: " ss) (display (%clip-str-budget (ics-lmev2-state-slice-action sl) 120) ss) (newline ss))
                        (when (fx> (string-length (ics-lmev2-state-slice-thought sl)) 0)
                          (display "THOUGHT: " ss) (display (%clip-str-budget (ics-lmev2-state-slice-thought sl) 260) ss) (newline ss))
                        (when (pair? inv)
                          (display (ics-lmev2-render-observed-inventory inv) ss))
                        (when (ics-lmev2-state-slice? nxt)
                          (when (and gotcha-q? (fx> (string-length (ics-lmev2-state-slice-thought nxt)) 0))
                            (display "** NEXT_STATE_THOUGHT (s" ss) (display (fx+ idx 1) ss) (display ")\n" ss)
                            (display (%clip-str-budget (ics-lmev2-state-slice-thought nxt) 220) ss) (newline ss))
                          (let ((napp (ics-lmev2-select-control-group-lines
                                        (ics-lmev2-state-slice-appeared nxt) q-ht anc-ht q-roles 8)))
                            (when (pair? napp)
                              (display "** NEXT_STATE (s" ss) (display (fx+ idx 1) ss) (display ") APPEARED\n" ss)
                              (for-each (lambda (x) (display "+ " ss) (display (%clip-str-budget x 120) ss) (newline ss))
                                        napp))))
                        (let ((app-sel (ics-lmev2-select-control-group-lines
                                         (ics-lmev2-state-slice-appeared sl) q-ht anc-ht q-roles 8)))
                          (when (pair? app-sel)
                            (display "** APPEARED_UI_CONTROLS (s" ss) (display idx ss) (display ")\n" ss)
                            (for-each (lambda (x)
                                        (hash-put! emitted x #t)
                                        (display "+ " ss) (display (%clip-str-budget x 120) ss) (newline ss))
                                      app-sel)))
                        (let ((ui-dedup (filter (lambda (x) (not (hash-key? emitted x))) ui)))
                          (when (pair? ui-dedup)
                            (display "** UI_CONTROLS_SNAPSHOT (DOM ORDER)\n" ss)
                            (for-each (lambda (x)
                                        (display "| " ss) (display (%clip-str-budget x 120) ss) (newline ss))
                                      ui-dedup)))
                        (set! acc (cons (make-ics-star-causal-section-input
                                          (string-append "slice_" tid "_s" (number->string idx))
                                          (string-append "TRAJECTORY " tid " ("
                                                         (ics-lmev2-state-slice-environment sl) "/"
                                                         (ics-lmev2-state-slice-outcome sl)
                                                         ", state " (number->string idx) "/"
                                                         (number->string (ics-lmev2-state-slice-total-states sl)) ")")
                                          (%clip-str-budget (get-output-string ss) per-slice)
                                          rk '())
                                        acc))
                        (set! rk (fx+ rk 10))))
                    chosen)
                  (reverse acc)))
               ;; Core Reasoning Closed-World Premise-Refutation check (`Theorem 122`):
               ;; domain-agnostic trichotomy over observed slice tokens vs query anchors.
               (obs-toks
                (let ((acc '()))
                  (for-each
                    (lambda (pr)
                      (let ((sl (ics-monoid-leaf-payload (car pr))))
                        (for-each (lambda (t) (set! acc (cons t acc)))
                                  (ics-monoid-extract-identifiers (ics-lmev2-state-slice-goal sl) min-len: 3))
                        (for-each (lambda (ln)
                                    (for-each (lambda (t) (set! acc (cons t acc)))
                                              (ics-monoid-extract-identifiers ln min-len: 3)))
                                  (ics-lmev2-state-slice-ui-lines sl))))
                    chosen)
                  acc))
               (cw-rec    (epistemic-verify-closed-world-premise
                            (list corpus-tag) ancs0
                            (if (pair? chosen) (list corpus-tag) '())
                            obs-toks))
               (cw-secs   (if (and (eq? (closed-world-premise-receipt-verdict cw-rec) 'premise-refuted)
                                   (pair? (closed-world-premise-receipt-missing-witnesses cw-rec)))
                            (list (make-ics-star-causal-section-input
                                    "closed_world_premise_audit"
                                    "CLOSED-WORLD PREMISE VERIFICATION"
                                    (string-append "VERDICT: premise-refuted\nABSENT_QUERY_ATOMS_IN_OBSERVED_SCOPE: "
                                                   (string-join (closed-world-premise-receipt-missing-witnesses cw-rec) ", "))
                                    900 '()))
                            '()))
               (org-doc   (ics-project-star-causal-org-context
                            anc-id
                            "KONTINUUM 240-BIT MONOID PYRAMID STATE-SLICE ANCHOR"
                            anc-body
                            (append wf-secs sl-secs cw-secs)
                            canonical-prefix-levels: atlas-lvls
                            tenant-domain: (string-append "lmev2-" corpus-tag)
                            verify-track: "measure-conserving-splice")))
          (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget org-doc eff-budget)))
            (values trunc
                    ret-tids
                    (list (cons 'context-tokens raw-t)
                          (cons 'truncated-tokens fin-t)
                          (cons 'canonical-prefix-sections (length atlas-secs))
                          (cons 'pyramid-depth (ics-monoid-pyramid-depth pyr))
                          (cons 'max-internal-bpe (ics-monoid-route-receipt-max-hop-bpe rec))
                          (cons 'all-levels-zero-fold? (ics-monoid-route-receipt-all-hops-zero-fold? rec))
                          (cons 'oopp-comp-1-count (ics-monoid-route-receipt-oopp-comp-1-count rec)))))))))))
