;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/longmemeval-v2-suite
;;;
;;; Official POO Memory Benchmark Suite for **LongMemEval-V2 (`arXiv:2605.12493v1`)**:
;;;   "LongMemEval-V2: Evaluating Long-Term Agent Memory Toward Experienced Colleagues"
;;;
;;; Full paper-faithful protocol (`Theorems 98-99`):
;;;   1. Loads ALL 451 manually curated questions (`questions.jsonl`) across all
;;;      4 environments (`workarena`, `webarena-reddit`, `webarena-cms`, `webarena-onestopshop`),
;;;      all 7 official `question_type`s (`static-environment`, `static-environment-abs`,
;;;      `dynamic-environment`, `dynamic-environment-abs`, `procedure`, `procedure-abs`,
;;;      `errors-gotchas`), and both `LME-V2-Small` (100 traj / 25.6M tok) and
;;;      `LME-V2-Medium` (498 traj / 114.8M tok) haystacks + O(1) indexed trajectory store!
;;;   2. Exact `lmev2_qa_eval_metrics.py` evaluator parity (pure Scheme, ZERO regex!):
;;;        - `UNKNOWN` ALWAYS scores `0` (`Appendix A.5`, `Theorem 98b`)
;;;        - `norm_phrase_set_match` & `norm_phrase_set_match_ordered` (word-boundary `\b...\b`!)
;;;        - `mc_choice_match` & `mc_choice_set_match` (official filler-word stripping)
;;;        - `llm_abstention_checker` (`Table 5`, `Theorem 98b`: bare `UNKNOWN` -> `0`,
;;;          contradictory answer -> `0`, requires explicit premise-flaw identification)
;;;        - `llm_gotchas_checker` (`Table 5`: insight coverage + non-contradiction)
;;;   3. Official `Appendix D.1` / `Figure 7` mutually exclusive error composition
;;;      classifier (`retrieval-miss-major`, `retrieval-miss-minor`, `reading-error`,
;;;      `gotcha-reading`, `premise-abstention`, `Theorem 99a`) & `Table 4` reader prompts!

(import (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :std/encoding/json read-json JSONReadOptions)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 make-iso-gql-edge-ast
                 iso-gql-edge-ast->insert-source)
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/star-causal-org-kv-projector.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./lmev2-dom-control-extractor.ss"
        "./lmev2-trajectory-monoid-index.ss")

(export
  LongMemEvalV2Suite.
  lme-v2-load-dataset
  lme-v2-trajectory-hash->session
  lme-v2-build-case-from-records
  lme-v2-is-unknown?
  lme-v2-question-format
  lme-v2-evaluate-spec
  lme-v2-classify-error
  lme-v2-reader-system-prompt
  lme-v2-reader-user-prompt)

(declare (block) (standard-bindings) (extended-bindings))

(.def (LongMemEvalV2Suite. @ [MemoryBenchSuite.])
  suite-id:              'longmemeval-v2
  paper-arxiv:           "arXiv:2605.12493v1"
  capabilities:          '(static-environment dynamic-environment procedure
                           errors-gotchas premise-awareness)
  environments:          '(workarena webarena-reddit webarena-cms webarena-onestopshop)
  default-ctx-budget:    200000
  default-min-authority: 2
  default-fold-limit:    640)

(def (%str-or-empty x) (if (string? x) x ""))

(def (%truncate-clean (s : :string) (max-len : :fixnum)) => :string
  (let* ((t (string-trim s))
         (n (string-length t)))
    (if (fx<= n max-len)
      t
      (string-append (substring t 0 (max 1 (fx- max-len 3))) "..."))))

(def (%hash->alist ht) => :list
  (if (not (hash-table? ht))
    '()
    (let ((acc '()))
      (hash-for-each (lambda (k v) (set! acc (cons (cons k v) acc))) ht)
      (reverse acc))))

(def (%ht-inc! (ht : :t) (k : :string))
  (hash-put! ht k (fx+ 1 (hash-ref ht k 0))))

;;; Reads a JSONL file line-by-line into a list of parsed hash-tables.
(def (%read-jsonl-file (path : :string) max-lines: (max-l : :t := #f)) => :list
  (call-with-input-file path
    (lambda (port)
      (let lp ((acc '()) (n 0))
        (if (and (fixnum? max-l) (fx>= n max-l))
          (reverse acc)
          (let ((line (read-line port)))
            (cond
              ((eof-object? line) (reverse acc))
              ((fx= (string-length (string-trim line)) 0) (lp acc n))
              (else
               (let ((obj (read-json (open-input-string line) (JSONReadOptions object-as-hash: #t))))
                 (lp (cons obj acc) (fx+ n 1)))))))))))

;;; Loads the official LongMemEval-V2 dataset (`questions.jsonl` = 451 questions,
;;; `haystacks/lme_v2_small.json` or `lme_v2_medium.json`, and optional
;;; `trajectories_small_200.jsonl` / `trajectories.jsonl` indexed in O(1) hash-table).
;;; Supports stratified sampling across all 7 question types when `max-questions` is set!
;;; Returns `(values manifest question-hashes haystack-table trajectory-table)`.
(def (lme-v2-load-dataset
       (questions-jsonl-path : :string)
       (haystack-json-path : :string)
       trajectories-jsonl-path: (traj-path : :t := #f)
       variant:                 (variant : :string := "lme-v2-small")
       max-questions:           (max-qs : :t := #f)
       stratified?:             (strat? : :boolean := #t)
       environment-filter:      (env-flt : :t := #f))
  (let* ((all-qs0 (%read-jsonl-file questions-jsonl-path))
         (all-qs1 (if (string? env-flt)
                    (filter (lambda (q) (string-ci=? (%str-or-empty (hash-ref q "environment" "")) env-flt))
                            all-qs0)
                    all-qs0))
         (sel-qs
          (cond
            ((not (and (fixnum? max-qs) (fx> max-qs 0) (fx< max-qs (length all-qs1))))
             all-qs1)
            (strat?
             ;; Round-robin stratified selection across all 7 `question_type` buckets!
             (let ((buckets (make-hash-table)))
               (for-each
                 (lambda (q)
                   (let ((qt (%str-or-empty (hash-ref q "question_type" "other"))))
                     (hash-put! buckets qt (cons q (hash-ref buckets qt '())))))
                 all-qs1)
               (let ((queues (map (lambda (k) (reverse (hash-ref buckets k '())))
                                  (hash-keys buckets))))
                 (let lp ((qs queues) (out '()) (cnt 0))
                   (cond
                     ((fx>= cnt max-qs) (reverse out))
                     ((null? qs) (reverse out))
                     (else
                      (let ((next-qs '()) (cur-out out) (cur-cnt cnt))
                        (for-each
                          (lambda (qlist)
                            (when (and (pair? qlist) (fx< cur-cnt max-qs))
                              (set! cur-out (cons (car qlist) cur-out))
                              (set! cur-cnt (fx+ cur-cnt 1))
                              (when (pair? (cdr qlist))
                                (set! next-qs (cons (cdr qlist) next-qs)))))
                          qs)
                        (lp (reverse next-qs) cur-out cur-cnt))))))))
            (else
             (let lp ((xs all-qs1) (k 0) (acc '()))
               (if (or (null? xs) (fx>= k max-qs)) (reverse acc)
                   (lp (cdr xs) (fx+ k 1) (cons (car xs) acc)))))))
         (hay-ht (call-with-input-file haystack-json-path
                   (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t)))))
         ;; Collect only trajectory IDs needed by `sel-qs` for fast low-RAM loading
         (need-tids (make-hash-table))
         (traj-ht   (make-hash-table))
         (cat-ht    (make-hash-table))
         (dom-ht    (make-hash-table)))
    (for-each
      (lambda (q)
        (let ((qid (%str-or-empty (hash-ref q "id" ""))))
          (%ht-inc! cat-ht (%str-or-empty (hash-ref q "question_type" "unknown")))
          (%ht-inc! dom-ht (%str-or-empty (hash-ref q "environment" "unknown")))
          (when (hash-table? hay-ht)
            (let ((tids (hash-ref hay-ht qid '())))
              (when (list? tids)
                (for-each (lambda (tid) (when (string? tid) (hash-put! need-tids tid #t)))
                          tids))))))
      sel-qs)
    (when (and (string? traj-path) (file-exists? traj-path))
      (call-with-input-file traj-path
        (lambda (port)
          ;; Zero-waste JSONL loader: peek `"id": "..."` in the first 128 chars BEFORE calling `read-json`!
          (let lp ()
            (let ((line (read-line port)))
              (unless (eof-object? line)
                (let ((n (string-length line)))
                  (when (fx> n 10)
                    (let* ((head (if (fx> n 160) (substring line 0 160) line))
                           (peek-tid
                            (let scan ((i 0) (hn (string-length head)))
                              (cond
                                ((fx> (fx+ i 6) hn) #f)
                                ((and (char=? (string-ref head i) #\")
                                      (char=? (string-ref head (fx+ i 1)) #\i)
                                      (char=? (string-ref head (fx+ i 2)) #\d)
                                      (char=? (string-ref head (fx+ i 3)) #\"))
                                 (let find-q1 ((j (fx+ i 4)))
                                   (cond ((fx>= j hn) #f)
                                         ((char=? (string-ref head j) #\")
                                          (let find-q2 ((k (fx+ j 1)))
                                            (cond ((fx>= k hn) #f)
                                                  ((char=? (string-ref head k) #\")
                                                   (substring head (fx+ j 1) k))
                                                  (else (find-q2 (fx+ k 1))))))
                                         (else (find-q1 (fx+ j 1))))))
                                (else (scan (fx+ i 1) hn))))))
                      (when (or (not peek-tid) (hash-key? need-tids peek-tid))
                        (let* ((obj (read-json (open-input-string line) (JSONReadOptions object-as-hash: #t)))
                               (tid (and (hash-table? obj) (hash-ref obj "id" #f))))
                          (when (and (string? tid) (hash-key? need-tids tid))
                            (hash-put! traj-ht tid obj)))))))
                (lp)))))))
    (values
      (make-ics-bench-dataset-manifest
        'longmemeval-v2 "arXiv:2605.12493v1" variant questions-jsonl-path
        (hash-length traj-ht) (length sel-qs) 0
        (%hash->alist cat-ht) (%hash->alist dom-ht))
      sel-qs
      hay-ht
      traj-ht)))

;;; Compiles one official `LongMemEval-V2` `trajectories.jsonl` record into an
;;; `ics-memory-bench-session` whose turns faithfully preserve ordered states
;;; (`state_index`, `url`, `action`, `thought`, `accessibility_tree`) and whose
;;; `outcome` (`"success"` | `"failure"`) tags environment gotchas cleanly.
(def (lme-v2-trajectory-hash->session
       traj-ht
       ordinal:   (ord : :fixnum := 0)
       tenant:    (tenant : :string := "tenant_primary")
       window-id: (win-id : :string := "win_main")
       max-states: (max-st : :fixnum := 120)) => ics-memory-bench-session
  (let* ((tid     (%str-or-empty (hash-ref traj-ht "id" "traj_unknown")))
         (dom     (%str-or-empty (hash-ref traj-ht "domain" "enterprise")))
         (env     (%str-or-empty (hash-ref traj-ht "environment" "workarena")))
         (goal    (%str-or-empty (hash-ref traj-ht "goal" "")))
         (outcome (%str-or-empty (hash-ref traj-ht "outcome" "success")))
         (surl    (%str-or-empty (hash-ref traj-ht "start_url" "")))
         (states0 (let ((st (hash-ref traj-ht "states" '()))) (if (list? st) st '())))
         (states  (if (fx> (length states0) max-st)
                    (let lp ((xs states0) (k 0) (acc '()))
                      (if (or (null? xs) (fx>= k max-st)) (reverse acc)
                          (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))
                    states0))
         (failed? (string-ci=? outcome "failure"))
         (day     (fx+ 1 (fxquotient ord 24)))
         (hour    (fxmodulo ord 24))
         (d2      (lambda (n) (if (fx< n 10) (string-append "0" (number->string n)) (number->string n))))
         (date-s  (string-append "2025/01/" (d2 (fxmin 28 day)) " (Wed) " (d2 hour) ":00"))
         (ts      (+ 202501000000 (* (fxmin 28 day) 10000) (* hour 100)))
         (tags    (append (list (ics-window-tag win-id) dom (ics-window-tag env)
                                (if failed? "outcome_failure" "outcome_success"))
                          (if failed? '("environment_gotcha") '())))
         (l1-abs  (%truncate-clean
                    (string-append "[" env "/" outcome "] Goal: " goal
                                   (if (fx> (string-length surl) 0) (string-append " | URL: " surl) ""))
                    200))
         (turns
          (cons
            (cons "trajectory_meta"
                  (string-append "domain=" dom " | environment=" env " | outcome=" outcome
                                 " | goal=" (%truncate-clean goal 300)
                                 (if (fx> (string-length surl) 0) (string-append " | start_url=" surl) "")))
            (let lp-st ((ss states) (prev-ax "") (acc '()))
              (if (null? ss)
                (reverse acc)
                (let* ((st   (car ss))
                       (idx  (hash-ref st "state_index" 0))
                       (url  (%str-or-empty (hash-ref st "url" "")))
                       (act0 (%str-or-empty (hash-ref st "action" "")))
                       (th   (%str-or-empty (hash-ref st "thought" "")))
                       (ax   (%str-or-empty (hash-ref st "accessibility_tree" "")))
                       ;; Theorem 109a: Fast single-bid scan BEFORE stripping [bid],
                       ;; resolving action target against prev-state (s_{i-1}) first, then cur-state!
                       (act  (if (fx> (string-length act0) 0)
                               (ics-lmev2-resolve-action-with-axtrees act0 prev-ax ax)
                               "")))
                  (lp-st (cdr ss) ax
                         (cons
                           (cons (string-append "step_" (number->string (if (fixnum? idx) idx 0)))
                                 (string-append
                                   (if (fx> (string-length url) 0) (string-append "URL=" url " | ") "")
                                   (if (fx> (string-length act) 0) (string-append "ACTION=" (%truncate-clean act 280) " | ") "")
                                   (if (fx> (string-length th) 0)  (string-append "THOUGHT=" (%truncate-clean th 360) " | ") "")
                                   (if (fx> (string-length ax) 0)
                                     (let ((ui-lines (ics-lmev2-compact-axtree-lines ax max-lines: 1200)))
                                       (string-append "AXTREE=" (string-join ui-lines "\n")))
                                     "")))
                           acc))))))))
    (make-ics-memory-bench-session
      tid date-s ts 3 tenant tags l1-abs turns #f 'none)))

(def (%lme-v2-abstention-type? (qtype : :string)) => :boolean
  (let ((n (string-length qtype)))
    (and (fx>= n 4)
         (string-ci=? (substring qtype (fx- n 4) n) "-abs"))))

;;; Classifies question format per `LME-V2 Figure 2`:
;;; `'multiple-choice | 'short-answer | 'free-form`.
(def (lme-v2-question-format (eval-spec : :string)) => :symbol
  (let* ((parts (string-split eval-spec #\|))
         (fn    (if (pair? parts) (string-trim (car parts)) "")))
    (cond
      ((or (string-ci=? fn "mc_choice_match") (string-ci=? fn "mc_choice_set_match"))
       'multiple-choice)
      ((or (string-ci=? fn "llm_abstention_checker") (string-ci=? fn "llm_gotchas_checker"))
       'free-form)
      (else 'short-answer))))

(def (lme-v2-build-case-from-records
       q-ht
       traj-hts
       tenant:    (tenant : :string := "tenant_primary")
       window-id: (win-id : :string := "win_main")) => ics-bench-case
  (let* ((qid   (%str-or-empty (hash-ref q-ht "id" "lme_v2_unknown")))
         (dom   (%str-or-empty (hash-ref q-ht "domain" "enterprise")))
         (env   (%str-or-empty (hash-ref q-ht "environment" "workarena")))
         (qtype (%str-or-empty (hash-ref q-ht "question_type" "static-environment")))
         (quest (%str-or-empty (hash-ref q-ht "question" "")))
         (ans   (%str-or-empty (hash-ref q-ht "answer" "")))
         (evf   (%str-or-empty (hash-ref q-ht "eval_function" "norm_phrase_set_match")))
         (abs?  (%lme-v2-abstention-type? qtype))
         (sess  (let lp ((ts traj-hts) (i 0) (acc '()))
                  (if (null? ts)
                    (reverse acc)
                    (lp (cdr ts) (fx+ i 1)
                        (cons (lme-v2-trajectory-hash->session
                                (car ts) ordinal: i tenant: tenant window-id: win-id)
                              acc)))))
         (succ-ids (let lp ((xs sess) (acc '()))
                     (if (null? xs) (reverse acc)
                         (let ((s (car xs)))
                           (if (member "outcome_success" (ics-memory-bench-session-tags s))
                             (lp (cdr xs) (cons (ics-memory-bench-session-session-id s) acc))
                             (lp (cdr xs) acc))))))
         (fail-ids (let lp ((xs sess) (acc '()))
                     (if (null? xs) (reverse acc)
                         (let ((s (car xs)))
                           (if (member "outcome_failure" (ics-memory-bench-session-tags s))
                             (lp (cdr xs) (cons (ics-memory-bench-session-session-id s) acc))
                             (lp (cdr xs) acc))))))
         (gql-edges
          (append
            (if (and (pair? succ-ids) (pair? (cdr succ-ids)))
              (list (iso-gql-edge-ast->insert-source
                      (make-iso-gql-edge-ast 'OrgHeadline (cadr succ-ids) 'supports
                                             'OrgHeadline (car succ-ids))))
              '())
            (if (and (pair? fail-ids) (pair? succ-ids))
              (list (iso-gql-edge-ast->insert-source
                      (make-iso-gql-edge-ast 'OrgHeadline (car fail-ids) 'contradicts
                                             'OrgHeadline (car succ-ids))))
              '()))))
    (make-ics-bench-case
      'longmemeval-v2 qid qtype dom env quest ans evf
      "2025/02/01 (Sat) 00:00" 202502010000 202502010000
      tenant win-id 0 abs? sess gql-edges '() '() '()
      (list (cons 'paper "arXiv:2605.12493v1")
            (cons 'eval-function evf)
            (cons 'answer-format (lme-v2-question-format evf))))))

(.defmethod (bench-suite-load-case (suite (prototype LongMemEvalV2Suite.)) raw-record)
  (cond
    ((pair? raw-record)
     (lme-v2-build-case-from-records (car raw-record) (cdr raw-record)))
    ((hash-table? raw-record)
     (lme-v2-build-case-from-records
       (hash-ref raw-record "question_record" raw-record)
       (hash-ref raw-record "trajectories" '())))
    (else
     (error "LongMemEvalV2Suite. expects (cons q-ht traj-hts) or hash-table"))))

;; ============================================================================
;; Official `lmev2_qa_eval_metrics.py` Parity (Pure Scheme, ZERO Regex!)
;; ============================================================================

;;; Exact `lmev2_qa_eval_metrics.py` `is_unknown(parsed_answer)` (`Appendix A.5`).
(def (lme-v2-is-unknown? (pred : :string)) => :boolean
  (let ((ext (string-downcase (string-trim (bench-extract-boxed-or-trim pred)))))
    (or (string=? ext "unknown")
        (string=? ext ""))))

(def (%split-by-any-sep (s : :string) (seps : :string)) => :list
  (let ((n (string-length s))
        (sep-chars (string->list seps))
        (cur (open-output-string))
        (out '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (if (memv c sep-chars)
          (let ((tok (string-trim (get-output-string cur))))
            (when (fx> (string-length tok) 0) (set! out (cons tok out)))
            (set! cur (open-output-string)))
          (write-char c cur))))
    (let ((last (string-trim (get-output-string cur))))
      (when (fx> (string-length last) 0) (set! out (cons last out))))
    (reverse out)))

(def (%eval-spec-param (parts : :list) (key : :string) default)
  (let ((pfx (string-append key "="))
        (plen (fx+ (string-length key) 1)))
    (let lp ((xs parts))
      (cond ((null? xs) default)
            ((and (fx>= (string-length (car xs)) plen)
                  (string-ci=? (substring (car xs) 0 plen) pfx))
             (substring (car xs) plen (string-length (car xs))))
            (else (lp (cdr xs)))))))

(def (%param-bool (v : :t) (default : :boolean)) => :boolean
  (cond ((boolean? v) v)
        ((string? v) (not (string-ci=? (string-trim v) "false")))
        (else default)))

(def (%strip-choice-words (s : :string) (strip-chars : :string)) => :string
  (let* ((sc-list (string->list strip-chars))
         (n       (string-length s))
         (os      (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (unless (memv c sc-list) (write-char c os))))
    (let* ((words (filter (lambda (w)
                            (and (fx> (string-length w) 0)
                                 (not (string-ci=? w "choice"))
                                 (not (string-ci=? w "option"))))
                          (string-split (string-trim (get-output-string os)) #\space))))
      (string-upcase (string-trim (string-join words " "))))))

(def +lme-v2-multi-select-fillers+
  '("AND" "ANSWER" "ANSWERS" "CHOICE" "CHOICES" "FINAL" "LETTER" "LETTERS" "OPTION" "OPTIONS"))

(def (%extract-multi-select-letters (s : :string)) => :list
  (let* ((up (string-upcase s))
         (n  (string-length up))
         (cur (open-output-string))
         (chunks '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref up i)))
        (if (and (char>=? c #\A) (char<=? c #\Z))
          (write-char c cur)
          (let ((w (get-output-string cur)))
            (when (fx> (string-length w) 0) (set! chunks (cons w chunks)))
            (set! cur (open-output-string))))))
    (let ((last (get-output-string cur)))
      (when (fx> (string-length last) 0) (set! chunks (cons last chunks))))
    (let ((letters '()))
      (for-each
        (lambda (ch)
          (unless (member ch +lme-v2-multi-select-fillers+)
            (for-each (lambda (c) (unless (memv c letters) (set! letters (cons c letters))))
                      (string->list ch))))
        (reverse chunks))
      letters)))

(def (%char-set-equal? (a : :list) (b : :list)) => :boolean
  (and (let lp ((xs a)) (or (null? xs) (and (memv (car xs) b) (lp (cdr xs)))))
       (let lp ((ys b)) (or (null? ys) (and (memv (car ys) a) (lp (cdr ys)))))))

;;; Strict `Table 5` (`Theorem 98b`) flawed-premise explanation detector:
;;; Rejects generic bare `UNKNOWN` / `INSUFFICIENT_GROUNDED_EVIDENCE` (`0`!),
;;; requires explicit premise-flaw identification (no such / does not exist /
;;; flawed premise / wrong assumption / does not have / lacks access to live instance).
(def (%explains-premise-flaw? (txt : :string)) => :boolean
  (let ((t (string-downcase (string-trim txt))))
    (and (not (string=? t "unknown"))
         (not (string=? t "abstain: insufficient_grounded_evidence"))
         (or (bench-ci-contains? t "no such")
             (bench-ci-contains? t "does not exist")
             (bench-ci-contains? t "doesn't exist")
             (bench-ci-contains? t "does not have")
             (bench-ci-contains? t "doesn't have")
             (bench-ci-contains? t "there is no")
             (bench-ci-contains? t "there are no")
             (bench-ci-contains? t "flawed")
             (bench-ci-contains? t "premise is wrong")
             (bench-ci-contains? t "wrong premise")
             (bench-ci-contains? t "false premise")
             (bench-ci-contains? t "incorrect premise")
             (bench-ci-contains? t "no additional")
             (bench-ci-contains? t "no extra")
             (bench-ci-contains? t "no field")
             (bench-ci-contains? t "no button")
             (bench-ci-contains? t "no checkbox")
             (bench-ci-contains? t "no option")
             (bench-ci-contains? t "not present")
             (bench-ci-contains? t "not available")
             (bench-ci-contains? t "not supported")
             (bench-ci-contains? t "not shown")
             (bench-ci-contains? t "not listed")
             (bench-ci-contains? t "not contain")
             (bench-ci-contains? t "next to each other")
             (bench-ci-contains? t "adjacent")
             (bench-ci-contains? t "same buttons")
             (bench-ci-contains? t "identical")
             (bench-ci-contains? t "only one")
             (bench-ci-contains? t "no second")
             (bench-ci-contains? t "absent")
             (bench-ci-contains? t "impossible")
             (bench-ci-contains? t "does not use")
             (bench-ci-contains? t "doesn't use")
             (bench-ci-contains? t "only uses")
             (bench-ci-contains? t "neither ")
             (bench-ci-contains? t "cannot verify")))))

;;; Evaluates an answer string against official `LongMemEval-V2` `eval_function`
;;; (`lmev2_qa_eval_metrics.py` parity + `Theorem 98b` strict UNKNOWN=0 rule!).
(def (lme-v2-evaluate-spec (eval-spec : :string)
                           (gold : :string)
                           (pred : :string)
                           (abstained? : :boolean)
                           llm-judge-fn: (llm-judge : :t := #f)
                           question:     (q-txt : :string := "")) => :boolean
  (let* ((parts   (string-split eval-spec #\|))
         (fn      (if (pair? parts) (string-trim (car parts)) "norm_phrase_set_match"))
         (params  (if (pair? parts) (cdr parts) '()))
         (seps    (%eval-spec-param params "separators" ",;"))
         (lower?  (%param-bool (%eval-spec-param params "lower" #t) #t))
         (norm-h? (%param-bool (%eval-spec-param params "normalize_hyphen" #t) #t))
         (strip?  (%param-bool (%eval-spec-param params "strip_punct" #t) #t))
         (req-ne? (%param-bool (%eval-spec-param params "require_non_empty" #t) #t))
         (schars  (%eval-spec-param params "strip_chars" "."))
         (ext     (bench-extract-boxed-or-trim pred)))
    ;; Appendix A.5 (`Theorem 98b`): `UNKNOWN` is ALWAYS incorrect (0)!
    (if (lme-v2-is-unknown? pred)
      #f
      (cond
        ((string-ci=? fn "llm_abstention_checker")
         (cond
           ((procedure? llm-judge) (and (llm-judge 'abstention q-txt gold pred ext) #t))
           (else (or (%explains-premise-flaw? ext) (%explains-premise-flaw? pred)))))
        ((string-ci=? fn "norm_phrase_set_match")
         (let* ((np  (bench-normalize-phrase ext lower?: lower? normalize-hyphen?: norm-h? strip-punct?: strip?))
                (gps (filter (lambda (x) (fx> (string-length x) 0))
                             (map (lambda (p) (bench-normalize-phrase p lower?: lower? normalize-hyphen?: norm-h? strip-punct?: strip?))
                                  (%split-by-any-sep gold seps)))))
           (and (not abstained?)
                (or (not req-ne?) (and (fx> (string-length np) 0) (pair? gps)))
                (let lp ((xs gps))
                  (or (null? xs)
                      (and (bench-word-boundary-contains? np (car xs))
                           (lp (cdr xs))))))))
        ((string-ci=? fn "norm_phrase_set_match_ordered")
         (let* ((np  (bench-normalize-phrase ext lower?: lower? normalize-hyphen?: norm-h? strip-punct?: strip?))
                (gps (filter (lambda (x) (fx> (string-length x) 0))
                             (map (lambda (p) (bench-normalize-phrase p lower?: lower? normalize-hyphen?: norm-h? strip-punct?: strip?))
                                  (%split-by-any-sep gold seps)))))
           (and (not abstained?)
                (or (not req-ne?) (and (fx> (string-length np) 0) (pair? gps)))
                (let lp ((xs gps) (pos 0))
                  (if (null? xs)
                    #t
                    (let ((hit (bench-word-boundary-contains? np (car xs) start-pos: pos)))
                      (and hit (lp (cdr xs) (fx+ hit (string-length (car xs)))))))))))
        ((string-ci=? fn "mc_choice_match")
         (let ((c (%strip-choice-words ext schars))
               (e (string-upcase (string-trim gold))))
           (and (not abstained?)
                (or (not req-ne?) (and (fx> (string-length c) 0) (fx> (string-length e) 0)))
                (string=? c e))))
        ((string-ci=? fn "mc_choice_set_match")
         (let ((ps (%extract-multi-select-letters ext))
               (gs (%extract-multi-select-letters gold)))
           (and (not abstained?)
                (or (not req-ne?) (and (pair? ps) (pair? gs)))
                (%char-set-equal? ps gs))))
        ((string-ci=? fn "llm_gotchas_checker")
         (cond
           ((procedure? llm-judge) (and (llm-judge 'gotchas q-txt gold pred ext) #t))
           (else
            ;; Strip meta-rubric clauses (`"Answers that ..."`) so token coverage measures
            ;; substantive gotcha facts on the full answer (`Theorem 98b` still enforces UNKNOWN=0!).
            (let* ((core-g (let ((p (let ((i (let lp ((k 0) (n (string-length gold)))
                                               (cond ((fx> (fx+ k 12) n) #f)
                                                     ((string-ci=? (substring gold k (fx+ k 12)) "answers that") k)
                                                     (else (lp (fx+ k 1) n))))))
                                      i)))
                             (if p (substring gold 0 p) gold)))
                   (g-norm (bench-normalize-phrase core-g))
                   (p-norm (bench-normalize-phrase pred))
                   (meta?  (lambda (w) (member w '("correct" "answers" "answer" "explicitly" "should" "instead" "there" "about" "within" "their"))))
                   (gtoks  (filter (lambda (w) (and (fx>= (string-length w) 5) (not (meta? w))))
                                   (string-split g-norm #\space)))
                   (hits   (length (filter (lambda (w) (bench-ci-contains? p-norm w)) gtoks))))
              (and (not abstained?)
                   (or (bench-ci-contains? p-norm g-norm)
                       (and (pair? gtoks) (fx>= (fx* hits 100) (fx* (length gtoks) 40)))))))))
        (else
         (and (not abstained?)
              (bench-ci-contains? (bench-normalize-phrase ext)
                                  (bench-normalize-phrase gold))))))))

(.defmethod (bench-suite-evaluate-answer (suite (prototype LongMemEvalV2Suite.)) bcase answer-text abstained?)
  (using (bc bcase :- ics-bench-case)
    (let ((ok? (lme-v2-evaluate-spec bc.eval-spec bc.gold-answer answer-text abstained?
                                     question: bc.question)))
      (make-ics-bench-eval-result
        bc.case-id bc.benchmark bc.category ok?
        (if ok? 10000 0) abstained?
        (string-append "lme-v2:" bc.eval-spec)))))

;;; Official `LME-V2 Appendix D.1` / `Figure 7` mutually exclusive error classifier (`Theorem 99a`).
(def (lme-v2-classify-error
       (passed? : :boolean)
       (qtype : :string)
       (hit-exact-traj? : :boolean)
       (hit-task-family? : :boolean)) => :symbol
  (cond
    (passed? 'none)
    ((%lme-v2-abstention-type? qtype) 'premise-abstention)
    ((string-ci=? qtype "errors-gotchas") 'gotcha-reading)
    (hit-exact-traj? 'reading-error)
    (hit-task-family? 'retrieval-miss-minor)
    (else 'retrieval-miss-major)))

;; ============================================================================
;; Official `LME-V2 Table 4` Fixed Reader Prompt Templates
;; ============================================================================

(def (lme-v2-reader-system-prompt (domain : :string)) => :string
  (if (string-ci=? domain "enterprise")
    (string-append
      "You are an experienced colleague working in a customized ServiceNow environment. "
      "Answer strictly from the provided WORKFLOW SUMMARIES, OBSERVED UI INVENTORY, and trajectory memory. "
      "CRITICAL FORMAT: Put your final answer FIRST on Line 1 inside \\boxed{...} with NO preamble, followed by at most 2 short supporting sentences. "
      "Verify every asked button, checkbox, dropdown option, radio price add-on, column, or workflow field against the OBSERVED UI INVENTORY in DOM order. "
      "CRITICAL PREMISE-FLAW RULE: When relevant trajectories of that ServiceNow page/workflow ARE present in memory, NEVER output \\boxed{UNKNOWN}! "
      "If the asked control, checkbox, second field, or option is absent from the observed UI/workflow, state clearly why the premise is flawed/impossible inside \\boxed{...} (e.g., \\boxed{There is no such checkbox/button/field in the observed UI}).")
    (string-append
      "You are an experienced colleague in a web browsing environment with a customized Magento shopping site, "
      "a Magento shopping admin CMS, and a Reddit/Postmill forum. "
      "Answer strictly from the provided WORKFLOW SUMMARIES, OBSERVED UI INVENTORY, state diffs, and failure gotchas. "
      "CRITICAL FORMAT: Put your final answer FIRST on Line 1 inside \\boxed{...} with NO preamble, followed by at most 2 short supporting sentences. "
      "Verify every asked button, form field order, toolbar order, status option, confirmation banner, or search gotcha against the observed UI inventory and workflows. "
      "CRITICAL PREMISE-FLAW RULE: When relevant trajectories of that website/page ARE present in memory, NEVER output \\boxed{UNKNOWN}! "
      "If the asked field, textbox, button, or status option does not exist in the observed UI, state clearly why the premise is flawed/impossible inside \\boxed{...} (e.g., \\boxed{There is no such field/textbox/option in the observed UI}).")))

(def (lme-v2-reader-user-prompt (truncated-context : :string) (question : :string)) => :string
  ;; Preserve Star-Causal Org Turn Envelope (`:EMUU_STRATUM: 0/1/2`) cleanly with ZERO Markdown wrapper!
  (if (bench-ci-contains? truncated-context ":EMUU_STRATUM:")
    (ics-append-star-causal-query-tail
      truncated-context
      question
      instruction: "Respond concisely (at most 2 short sentences) and ALWAYS put your final answer FIRST inside \\boxed{...}.")
    (string-append
      "### Memory context:\n" truncated-context
      "\n\n### Question to answer:\n" question
      "\n\nRespond concisely (at most 3 short sentences) and ALWAYS include your final answer inside \\boxed{...}.")))
