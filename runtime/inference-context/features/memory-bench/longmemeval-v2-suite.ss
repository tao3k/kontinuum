;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/longmemeval-v2-suite
;;;
;;; Official POO Memory Benchmark Suite for **LongMemEval-V2 (`arXiv:2605.12493`)**:
;;;   "LongMemEval-V2: Evaluating Long-Term Agent Memory Toward Experienced Colleagues"
;;;   Covers all 5 core agent-memory capabilities (7 official `question_type`s):
;;;     1. `static-environment` (+ `static-environment-abs` Premise Awareness)
;;;     2. `dynamic-environment` (+ `dynamic-environment-abs` Premise Awareness)
;;;     3. `procedure` (+ `procedure-abs` Premise Awareness)
;;;     4. `errors-gotchas` (Environment Gotchas from `outcome = "failure"` traces!)
;;;   Implements official `LongMemEval-V2` deterministic evaluators (`norm_phrase_set_match`,
;;;   `norm_phrase_set_match_ordered`, `mc_choice_match`, `mc_choice_set_match`,
;;;   `llm_abstention_checker`, `llm_gotchas_checker`) + Orgize AST trajectory compilation
;;;   with ISO GQL AST edges (ZERO hand-concatenated Org/GQL, ZERO regex).

(import (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 make-iso-gql-edge-ast
                 iso-gql-edge-ast->insert-source)
        "../org-gql-context/memory-bench-adapter.ss"
        "./types.ss"
        "./suite-protocol.ss")

(export
  LongMemEvalV2Suite.
  lme-v2-trajectory-hash->session
  lme-v2-build-case-from-records
  lme-v2-evaluate-spec)

(declare (block) (standard-bindings) (extended-bindings))

(.def (LongMemEvalV2Suite. @ [MemoryBenchSuite.])
  suite-id:              'longmemeval-v2
  paper-arxiv:           "2605.12493"
  capabilities:          '(static-environment dynamic-environment procedure
                           errors-gotchas premise-awareness)
  default-min-authority: 2
  default-fold-limit:    640)

(def (%str-or-empty x) (if (string? x) x ""))

(def (%truncate-clean (s : :string) (max-len : :fixnum)) => :string
  (let* ((t (string-trim s))
         (n (string-length t)))
    (if (fx<= n max-len)
      t
      (string-append (substring t 0 (max 1 (fx- max-len 3))) "..."))))

;;; Compiles one official `LongMemEval-V2` `trajectories.jsonl` record into an
;;; `ics-memory-bench-session` whose turns faithfully preserve ordered states
;;; (`state_index`, `url`, `action`, `thought`, `accessibility_tree`) and whose
;;; `outcome` (`"success"` | `"failure"`) tags environment gotchas cleanly.
(def (lme-v2-trajectory-hash->session
       traj-ht
       ordinal:   (ord : :fixnum := 0)
       tenant:    (tenant : :string := "tenant_primary")
       window-id: (win-id : :string := "win_main")) => ics-memory-bench-session
  (let* ((tid     (%str-or-empty (hash-ref traj-ht "id" "traj_unknown")))
         (dom     (%str-or-empty (hash-ref traj-ht "domain" "enterprise")))
         (env     (%str-or-empty (hash-ref traj-ht "environment" "workarena")))
         (goal    (%str-or-empty (hash-ref traj-ht "goal" "")))
         (outcome (%str-or-empty (hash-ref traj-ht "outcome" "success")))
         (surl    (%str-or-empty (hash-ref traj-ht "start_url" "")))
         (states  (let ((st (hash-ref traj-ht "states" '())))
                    (if (list? st) st '())))
         (failed? (string-ci=? outcome "failure"))
         ;; Deterministic chronological bitemporal timestamp preserving haystack order
         ;; (`2025-01-01 00:00` + `ord` hours) formatted for native Org `SCHEDULED`.
         (day     (fx+ 1 (fxquotient ord 24)))
         (hour    (fxmodulo ord 24))
         (d2      (lambda (n) (if (fx< n 10) (string-append "0" (number->string n)) (number->string n))))
         (date-s  (string-append "2025/01/" (d2 (fxmin 28 day)) " (Wed) " (d2 hour) ":00"))
         (ts      (+ 202501000000 (* (fxmin 28 day) 10000) (* hour 100)))
         (tags    (append (list (ics-window-tag win-id) dom env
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
            (map (lambda (st)
                   (let* ((idx  (hash-ref st "state_index" 0))
                          (url  (%str-or-empty (hash-ref st "url" "")))
                          (act  (%str-or-empty (hash-ref st "action" "")))
                          (th   (%str-or-empty (hash-ref st "thought" "")))
                          (ax   (%str-or-empty (hash-ref st "accessibility_tree" ""))))
                     (cons (string-append "step_" (number->string (if (fixnum? idx) idx 0)))
                           (string-append
                             (if (fx> (string-length url) 0) (string-append "URL=" url " | ") "")
                             (if (fx> (string-length act) 0) (string-append "ACTION=" (%truncate-clean act 240) " | ") "")
                             (if (fx> (string-length th) 0)  (string-append "THOUGHT=" (%truncate-clean th 240) " | ") "")
                             (if (fx> (string-length ax) 0)  (string-append "AXTREE=" (%truncate-clean ax 420)) "")))))
                 states))))
    (make-ics-memory-bench-session
      tid date-s ts 3 tenant tags l1-abs turns #f 'none)))

(def (%lme-v2-abstention-type? (qtype : :string)) => :boolean
  (let ((n (string-length qtype)))
    (and (fx>= n 4)
         (string-ci=? (substring qtype (fx- n 4) n) "-abs"))))

;;; Builds one `ics-bench-case` from a `LongMemEval-V2` `questions.jsonl` hash
;;; and its list of `trajectories.jsonl` hashes, emitting calibrated ISO GQL AST
;;; `:SUPPORTS:` / `:CONTRADICTS:` edges connecting sibling environment trajectories
;;; (failure trajectories linked to same-environment success trajectories as gotchas!).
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
         ;; Build calibrated ISO GQL AST edges (`:SUPPORTS:` between same-env successes,
         ;; `:CONTRADICTS:` when a failure trajectory documents an environment gotcha
         ;; against a naive procedure!)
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
      (list (cons 'paper "arXiv:2605.12493")
            (cons 'eval-function evf)))))

(.defmethod (bench-suite-load-case (suite (prototype LongMemEvalV2Suite.)) raw-record)
  ;; Accepts `(cons q-ht traj-hts)` or a hash with `"question_record"` & `"trajectories"`.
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
;; Official LongMemEval-V2 Deterministic Evaluators (ZERO Regex!)
;; ============================================================================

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

(def (%phrase-list-set-equal? (a : :list) (b : :list)) => :boolean
  (and (let lp ((xs a))
         (or (null? xs) (and (member (car xs) b) (lp (cdr xs)))))
       (let lp ((ys b))
         (or (null? ys) (and (member (car ys) a) (lp (cdr ys)))))))

;;; Evaluates an answer string against official `LongMemEval-V2` `eval_function`.
(def (lme-v2-evaluate-spec (eval-spec : :string)
                           (gold : :string)
                           (pred : :string)
                           (abstained? : :boolean)) => :boolean
  (let* ((parts  (string-split eval-spec #\|))
         (fn     (if (pair? parts) (car parts) "norm_phrase_set_match"))
         (seps   (%eval-spec-param (if (pair? parts) (cdr parts) '()) "separators" ",;"))
         (ext    (bench-extract-boxed-or-trim pred)))
    (cond
      ((string-ci=? fn "llm_abstention_checker")
       (or abstained? (bench-looks-like-abstention? ext)))
      ((string-ci=? fn "norm_phrase_set_match")
       (let ((gs (map bench-normalize-phrase (%split-by-any-sep gold seps)))
             (ps (map bench-normalize-phrase (%split-by-any-sep ext seps))))
         (and (not abstained?) (pair? ps) (%phrase-list-set-equal? gs ps))))
      ((string-ci=? fn "norm_phrase_set_match_ordered")
       (let ((gs (map bench-normalize-phrase (%split-by-any-sep gold seps)))
             (ps (map bench-normalize-phrase (%split-by-any-sep ext seps))))
         (and (not abstained?) (equal? gs ps))))
      ((string-ci=? fn "mc_choice_match")
       (and (not abstained?)
            (string=? (bench-normalize-phrase gold) (bench-normalize-phrase ext))))
      ((string-ci=? fn "mc_choice_set_match")
       (let ((gs (map bench-normalize-phrase (%split-by-any-sep gold seps)))
             (ps (map bench-normalize-phrase (%split-by-any-sep ext seps))))
         (and (not abstained?) (%phrase-list-set-equal? gs ps))))
      ((string-ci=? fn "llm_gotchas_checker")
       ;; Deterministic token overlap fallback when no external judge LLM is attached:
       ;; checks non-abstention and presence of core normalized phrases from gold gotcha.
       (let* ((g-norm (bench-normalize-phrase gold))
              (p-norm (bench-normalize-phrase ext))
              (gtoks  (filter (lambda (w) (fx>= (string-length w) 5)) (string-split g-norm #\space)))
              (hits   (length (filter (lambda (w) (bench-ci-contains? p-norm w)) gtoks))))
         (and (not abstained?)
              (or (bench-ci-contains? p-norm g-norm)
                  (and (pair? gtoks) (fx>= (fx* hits 100) (fx* (length gtoks) 45)))))))
      (else
       (and (not abstained?)
            (bench-ci-contains? (bench-normalize-phrase ext)
                                (bench-normalize-phrase gold)))))))

(.defmethod (bench-suite-evaluate-answer (suite (prototype LongMemEvalV2Suite.)) bcase answer-text abstained?)
  (using (bc bcase :- ics-bench-case)
    (let ((ok? (lme-v2-evaluate-spec bc.eval-spec bc.gold-answer answer-text abstained?)))
      (make-ics-bench-eval-result
        bc.case-id bc.benchmark bc.category ok?
        (if ok? 10000 0) abstained?
        (string-append "lme-v2:" bc.eval-spec)))))
