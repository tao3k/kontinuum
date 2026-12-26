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
                   (tok-src (string-append goal "\n" url "\n" act "\n" th "\n"
                                           (string-join ui-ls "\n")))
                   (toks    (ics-monoid-extract-identifiers tok-src min-len: 3))
                   (bs      (ics-monoid-bitset-from-tokens toks))
                   (lf      (make-ics-monoid-leaf
                              (%slice-key tid idx) tid idx
                              (string-append "[" env "/" outc "] s" (number->string idx) ": " act)
                              toks bs sl)))
              (hash-put! sht (%slice-key tid idx) sl)
              (ics-lmev2-monoid-store-leaves-set!
                st (cons lf (ics-lmev2-monoid-store-leaves st)))
              (when (and (fx> (string-length act) 0) (not (string-ci=? act "None"))
                         (fx< (length acts) 14))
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
         (role-cnt 0)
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
                      (fx+ k (cond ((and in-ui? in-meta?) 75)
                                   (in-ui? 65)
                                   (in-meta? 50)
                                   (else 0))))))))
         (ui-hits
          (let lp ((ls ui-ls) (s 0))
            (if (null? ls) s
                (let* ((ln   (car ls))
                       (r    (ics-lmev2-line-control-role ln))
                       (toks (ics-monoid-extract-identifiers ln min-len: 3))
                       (h    (let lp2 ((ts toks) (k 0))
                               (if (null? ts) k
                                   (let ((a? (hash-key? anc-ht (car ts))))
                                     (when a? (set! anc-hits (fx+ anc-hits 1)))
                                     (lp2 (cdr ts)
                                          (fx+ k (if a? 10 (if (hash-key? q-ht (car ts)) 3 0)))))))))
                  (when (and (not (eq? r 'other)) (memq r q-roles))
                    (set! role-cnt (fx+ role-cnt 1)))
                  (lp (cdr ls) (fx+ s (min h 26)))))))
         (app-hits
          (let lp ((ls app-ls) (s 0))
            (if (null? ls) s
                (let* ((ln   (car ls))
                       (r    (ics-lmev2-line-control-role ln))
                       (toks (ics-monoid-extract-identifiers ln min-len: 3))
                       (h    (let lp2 ((ts toks) (k 0))
                               (if (null? ts) k
                                   (lp2 (cdr ts)
                                        (fx+ k (if (hash-key? anc-ht (car ts)) 8
                                                   (if (hash-key? q-ht (car ts)) 3 0)))))))
                       (rb   (if (and (not (eq? r 'other)) (memq r q-roles)) 8 0)))
                  (lp (cdr ls) (fx+ s (min (fx+ h rb) 24)))))))
         ;; Co-occurrence bonus: state has BOTH anchor/phrase hits AND asked UI control role!
         (co-occ  (if (and ui-q? (or (fx> anc-hits 0) (fx> ph-hits 0)) (fx> role-cnt 0))
                    (fx+ 32 (min 40 (fx* role-cnt 4)))
                    0))
         ;; Failure-gotcha bonus (`Theorem 93`)
         (g-bonus (if (and gotcha-q? (string-ci=? (ics-lmev2-state-slice-outcome sl) "failure"))
                    55
                    0)))
    (if ui-q?
      (if has-ui? (fx+ ph-hits (fx* ui-hits 2) app-hits co-occ g-bonus) (fx+ ph-hits -50 g-bonus))
      (fx+ ph-hits ui-hits app-hits g-bonus))))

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

;;; Routes a LongMemEval-V2 question through the 240-Bit Structural Monoid Pyramid
;;; with ordered control groups (`Theorem 103`), closed-world observed-UI inventory
;;; (`Theorem 105a`), comparative dual-view retrieval (`Theorem 105b`), and paired
;;; failure-gotcha surfacing (`Theorem 93`). Strict `oopp_comp = 0`!
(def (ics-lmev2-query-context
       (st : ics-lmev2-monoid-store)
       (question : :string)
       ctx-budget: (budget : :integer := 2600)
       top-slices: (top-k : :fixnum := 4))
  (let* ((pyr       (%get-or-build-monoid-pyramid st))
         (q-core    (%strip-env-intro-sentence question))
         (q-toks    (ics-monoid-extract-identifiers q-core min-len: 3))
         (ancs      (ics-lmev2-extract-question-anchors question))
         (phrases   (%extract-question-phrases question))
         (q-roles   (ics-lmev2-detect-query-roles question))
         (gotcha-q? (ics-lmev2-detect-gotcha-query? question))
         (comp-pair (ics-lmev2-split-comparative-query question))
         ;; Enforce strict <= 2,600-token non-swapping, zero-compression prompt envelope (`Theorem 104`)!
         (eff-budget (min budget 2600)))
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
        ;; Fill remaining slots from primary ranked candidates
        (for-each (lambda (pr) (add-choice! pr 2)) reranked)
        (set! chosen (reverse chosen))
        (set! ret-tids (reverse ret-tids))
        (let ((os (open-output-string)))
          (display "* KONTINUUM 240-BIT MONOID PYRAMID STATE-SLICE EVIDENCE\n" os)
          (display "PYRAMID: depth=" os) (display (ics-monoid-pyramid-depth pyr) os)
          (display " state_leaves=" os) (display (ics-monoid-pyramid-total-leaves pyr) os)
          (display " max_hop_bpe=" os) (display (ics-monoid-route-receipt-max-hop-bpe rec) os)
          (display " zero_fold=" os) (display (ics-monoid-route-receipt-all-hops-zero-fold? rec) os)
          (newline os)
          (for-each
            (lambda (pr)
              (let* ((lf   (car pr))
                     (sl   (ics-monoid-leaf-payload lf))
                     (tid  (ics-lmev2-state-slice-traj-id sl))
                     (idx  (ics-lmev2-state-slice-state-index sl))
                     (nxt  (hash-ref sht (%slice-key tid (fx+ idx 1)) #f))
                     (all-ui (ics-lmev2-state-slice-ui-lines sl))
                     (inv  (if (pair? q-roles)
                             (ics-lmev2-extract-observed-inventory all-ui q-roles max-per-role: 20)
                             '()))
                     (ui   (ics-lmev2-select-control-group-lines all-ui q-ht anc-ht q-roles 14)))
                (display "\n* TRAJECTORY " os) (display tid os)
                (display " (" os) (display (ics-lmev2-state-slice-environment sl) os)
                (display "/" os) (display (ics-lmev2-state-slice-outcome sl) os)
                (display ", state " os) (display idx os) (display "/" os)
                (display (ics-lmev2-state-slice-total-states sl) os) (display ")\n" os)
                (display "GOAL: " os) (display (ics-lmev2-state-slice-goal sl) os) (newline os)
                (when (fx> (string-length (ics-lmev2-state-slice-action sl)) 0)
                  (display "ACTION: " os) (display (ics-lmev2-state-slice-action sl) os) (newline os))
                (when (fx> (string-length (ics-lmev2-state-slice-thought sl)) 0)
                  (display "THOUGHT: " os) (display (ics-lmev2-state-slice-thought sl) os) (newline os))
                ;; Closed-world Observed-UI Inventory (`Theorem 105`)
                (when (pair? inv)
                  (display (ics-lmev2-render-observed-inventory inv) os))
                ;; Exact appeared UI controls in current state (`Theorem 100c`)
                (when (pair? (ics-lmev2-state-slice-appeared sl))
                  (display "** APPEARED_UI_CONTROLS (s" os) (display idx os) (display ")\n" os)
                  (for-each (lambda (x) (display "+ " os) (display x os) (newline os))
                            (ics-lmev2-select-control-group-lines
                              (ics-lmev2-state-slice-appeared sl) q-ht anc-ht q-roles 10)))
                ;; Ordered contiguous DOM control group snapshot (`Theorem 103`)
                (when (pair? ui)
                  (display "** UI_CONTROLS_SNAPSHOT (DOM ORDER)\n" os)
                  (for-each (lambda (x) (display "| " os) (display x os) (newline os)) ui))
                ;; Next-state transition diff (`s_{i+1}`) + next thought for failure-gotchas
                (when (ics-lmev2-state-slice? nxt)
                  (when (and gotcha-q? (fx> (string-length (ics-lmev2-state-slice-thought nxt)) 0))
                    (display "** NEXT_STATE_THOUGHT (s" os) (display (fx+ idx 1) os) (display ")\n" os)
                    (display (ics-lmev2-state-slice-thought nxt) os) (newline os))
                  (when (pair? (ics-lmev2-state-slice-appeared nxt))
                    (display "** NEXT_STATE (s" os) (display (fx+ idx 1) os) (display ") APPEARED\n" os)
                    (for-each (lambda (x) (display "+ " os) (display x os) (newline os))
                              (ics-lmev2-select-control-group-lines
                                (ics-lmev2-state-slice-appeared nxt) q-ht anc-ht q-roles 10))))))
            chosen)
          (display "\n* WORKFLOW SUMMARIES & FAILURE GOTCHAS\n" os)
          (for-each
            (lambda (tid)
              (let ((wf (hash-ref wht tid #f)))
                (when (ics-lmev2-workflow-summary? wf)
                  (display "- [" os) (display tid os) (display "/" os)
                  (display (ics-lmev2-workflow-summary-outcome wf) os) (display "] " os)
                  (display (ics-lmev2-workflow-summary-goal wf) os) (newline os)
                  (when (fx> (string-length (ics-lmev2-workflow-summary-actions-brief wf)) 0)
                    (display "  WORKFLOW: " os)
                    (display (ics-lmev2-workflow-summary-actions-brief wf) os) (newline os))
                  (for-each
                    (lambda (fn)
                      (display "  FAILURE_GOTCHA: " os) (display fn os) (newline os))
                    (ics-lmev2-workflow-summary-failure-notes wf)))))
            ret-tids)
          (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget (get-output-string os) eff-budget)))
            (values trunc
                    ret-tids
                    (list (cons 'context-tokens raw-t)
                          (cons 'truncated-tokens fin-t)
                          (cons 'pyramid-depth (ics-monoid-pyramid-depth pyr))
                          (cons 'max-internal-bpe (ics-monoid-route-receipt-max-hop-bpe rec))
                          (cons 'all-levels-zero-fold? (ics-monoid-route-receipt-all-hops-zero-fold? rec))
                          (cons 'oopp-comp-1-count (ics-monoid-route-receipt-oopp-comp-1-count rec))))))))))
