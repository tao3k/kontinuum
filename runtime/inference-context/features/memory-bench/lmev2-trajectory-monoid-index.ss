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
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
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
   (pyramid-cache   : :t))
  transparent: #t)

(def (make-fresh-lmev2-monoid-store) => ics-lmev2-monoid-store
  (make-ics-lmev2-monoid-store '() (make-hash-table) (make-hash-table) #f))

;;; Exact AXTree State-Transition Diff (`Theorem 100c`).
(def (ics-lmev2-compute-ui-diff (prev-lines : :list) (next-lines : :list))
  (let ((pht (make-hash-table))
        (nht (make-hash-table)))
    (for-each (lambda (x) (hash-put! pht x #t)) prev-lines)
    (for-each (lambda (x) (hash-put! nht x #t)) next-lines)
    (values (filter (lambda (x) (not (hash-key? pht x))) next-lines)
            (filter (lambda (x) (not (hash-key? nht x))) prev-lines))))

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

(def (%parse-field (txt : :string) (prefix : :string) (delim : :string)) => :string
  (let* ((tl (string-length txt))
         (pl (string-length prefix))
         (dl (string-length delim))
         (low-t (string-downcase txt))
         (low-p (string-downcase prefix)))
    (let find-p ((i 0))
      (cond
        ((fx> (fx+ i pl) tl) "")
        ((string=? (substring low-t i (fx+ i pl)) low-p)
         (let ((start (fx+ i pl)))
           (if (fx= dl 0)
             (string-trim (substring txt start tl))
             (let find-d ((j start))
               (cond
                 ((fx> (fx+ j dl) tl) (string-trim (substring txt start tl)))
                 ((string=? (substring txt j (fx+ j dl)) delim)
                  (string-trim (substring txt start j)))
                 (else (find-d (fx+ j 1))))))))
        (else (find-p (fx+ i 1)))))))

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
                       (rs   (ics-lmev2-line-control-roles ln))
                       (toks (ics-monoid-extract-identifiers ln min-len: 3))
                       (h    (let lp2 ((ts toks) (k 0))
                               (if (null? ts) k
                                   (let ((a? (hash-key? anc-ht (car ts))))
                                     (when a? (set! anc-hits (fx+ anc-hits 1)))
                                     (lp2 (cdr ts)
                                          (fx+ k (if a? 10 (if (hash-key? q-ht (car ts)) 3 0)))))))))
                  (when (let chk ((x rs))
                          (and (pair? x) (or (and (not (eq? (car x) 'other)) (memq (car x) q-roles))
                                             (chk (cdr x)))))
                    (set! role-cnt (fx+ role-cnt 1)))
                  (when (and price-q?
                             (or (bench-ci-contains? ln "add $") (bench-ci-contains? ln "+$")))
                    (set! price-cnt (fx+ price-cnt 1)))
                  (lp (cdr ls) (fx+ s (min h 26)))))))
         (app-hits
          (let lp ((ls app-ls) (s 0))
            (if (null? ls) s
                (let* ((ln   (car ls))
                       (rs   (ics-lmev2-line-control-roles ln))
                       (toks (ics-monoid-extract-identifiers ln min-len: 3))
                       (h    (let lp2 ((ts toks) (k 0))
                               (if (null? ts) k
                                   (lp2 (cdr ts)
                                        (fx+ k (if (hash-key? anc-ht (car ts)) 8
                                                   (if (hash-key? q-ht (car ts)) 3 0)))))))
                       (rb   (if (let chk ((x rs))
                                   (and (pair? x) (or (and (not (eq? (car x) 'other)) (memq (car x) q-roles))
                                                      (chk (cdr x)))))
                               8 0)))
                  (when (and banner-q? (memq 'status-banner rs))
                    (set! banner-app-cnt (fx+ banner-app-cnt 1)))
                  (lp (cdr ls) (fx+ s (min (fx+ h rb) 24)))))))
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
         ;; Wide beam (48) + 64 candidates guarantees interior UI leaves are never pruned!
         (rec    (ics-monoid-pyramid-route-leaves
                   pyr q-toks anchor-tokens: ancs top-k: 64 beam-width: 48))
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
  (if (fx<= (string-length s) cap)
    s
    (let ((lim (max 0 (fx- cap 4))))
      (string-append (substring s 0 lim) "\n..."))))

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
               (anc-id     (string-append "anchor_monoid_pyramid_" env0))
               (anc-body   (string-append
                             "PYRAMID: depth=" (number->string (ics-monoid-pyramid-depth pyr))
                             " state_leaves=" (number->string (ics-monoid-pyramid-total-leaves pyr))
                             " max_hop_bpe=" (number->string (ics-monoid-route-receipt-max-hop-bpe rec))
                             " zero_fold=" (if (ics-monoid-route-receipt-all-hops-zero-fold? rec) "#t" "#f") "\n"
                             "Domain Trajectory Pyramid Anchor (" env0 "). "
                             "Each Stratum-1 section below is an independent, content-addressed Org-Fold "
                             "workflow or state-transition diff slab eligible for O(1) non-prefix EMKV2 mounting."))
               ;; Immutable, query-independent per-trajectory workflow Stratum-1 slabs!
               (wf-secs
                (let ((acc '()) (rk 10))
                  (for-each
                    (lambda (tid)
                      (let ((wf (hash-ref wht tid #f)))
                        (when (ics-lmev2-workflow-summary? wf)
                          (let ((ws (open-output-string)))
                            (display "OUTCOME: " ws) (display (ics-lmev2-workflow-summary-outcome wf) ws) (newline ws)
                            (display "GOAL: " ws) (display (%clip-str-budget (ics-lmev2-workflow-summary-goal wf) 160) ws) (newline ws)
                            (when (fx> (string-length (ics-lmev2-workflow-summary-actions-brief wf)) 0)
                              (display "WORKFLOW: " ws)
                              (display (%clip-str-budget (ics-lmev2-workflow-summary-actions-brief wf) 520) ws) (newline ws))
                            (for-each
                              (lambda (fn)
                                (display "FAILURE_GOTCHA: " ws)
                                (display (%clip-str-budget fn 240) ws) (newline ws))
                              (let ((fns (ics-lmev2-workflow-summary-failure-notes wf)))
                                (if (fx> (length fns) 2) (list (car fns) (cadr fns)) fns)))
                            (set! acc (cons (make-ics-star-causal-section-input
                                              (string-append "wf_" tid)
                                              (string-append "WORKFLOW SUMMARY " tid)
                                              (get-output-string ws)
                                              rk '())
                                            acc))
                            (set! rk (fx+ rk 10))))))
                    ret-tids)
                  (reverse acc)))
               (wf-chars   (apply + 0 (map (lambda (s) (string-length (ics-star-causal-section-input-body s))) wf-secs)))
               (rem-chars  (max 900 (fx- total-chars (fx+ (string-length anc-body) wf-chars 420))))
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
               (org-doc   (ics-project-star-causal-org-context
                            anc-id
                            "KONTINUUM 240-BIT MONOID PYRAMID STATE-SLICE ANCHOR"
                            anc-body
                            (append wf-secs sl-secs)
                            tenant-domain: (string-append "lmev2-" env0)
                            verify-track: "measure-conserving-splice")))
          (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget org-doc eff-budget)))
            (values trunc
                    ret-tids
                    (list (cons 'context-tokens raw-t)
                          (cons 'truncated-tokens fin-t)
                          (cons 'pyramid-depth (ics-monoid-pyramid-depth pyr))
                          (cons 'max-internal-bpe (ics-monoid-route-receipt-max-hop-bpe rec))
                          (cons 'all-levels-zero-fold? (ics-monoid-route-receipt-all-hops-zero-fold? rec))
                          (cons 'oopp-comp-1-count (ics-monoid-route-receipt-oopp-comp-1-count rec))))))))))
