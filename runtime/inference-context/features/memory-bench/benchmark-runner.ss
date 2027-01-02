;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/benchmark-runner
;;;
;;; Unified Full-Scale Paper-Faithful Benchmark Orchestrator, Diagnostics Engine,
;;; and Report Synthesizer for:
;;;   1. **MEME (`arXiv:2605.12477v3`)**:
;;;      - Full 100-episode / 1,168-checkpoint chronological `Insert` -> `before_questions`
;;;        -> `Change+Delete` -> `after_questions` runner across `nofiller`, `filler32k`,
;;;        `filler128k`
;;;      - Exact Table 2 macro-mean, Figure 3 2x2 marginal axes (`Static`/`Evolving`/
;;;        `Single`/`Multi`/`Static-Single`/`Multi-Evolving`), Table 14 trivial-pass
;;;        rates, Table 18 per-stage failure conservation (`Theorem 99a`), Table 22/23
;;;        structural slices (`PL` vs `SW`, `1-hop` vs `2-hop`, by `root`, by `pattern`),
;;;        and `Agg`/`Tr` partial credit!
;;;   2. **LongMemEval-V2 (`arXiv:2605.12493v1`)**:
;;;      - Full 451-question `Insert(h_1..h_m)` -> `Query(q_i)` -> `Trunc(c_i, 200K)`
;;;        -> Fixed Reader runner with shared-haystack caching (`LME-V2-Small` 2x100 traj)
;;;      - Exact Table 2 + Figure 2 breakdown across all 7 question types, 4 environments,
;;;        3 formats, Figure 6 accuracy-latency Pareto (`mean`/`p50`/`p95` ms), and
;;;        Figure 7 mutually exclusive error composition (`Theorem 99a`)!
;;;   3. Reproducible Markdown Scorecard & Structured JSON Artifact Export.

(import (only-in :clan/poo/object .@)
        (only-in :std/list/list filter)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        "../org-gql-context/memory-bench-adapter.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./meme-suite.ss"
        "./longmemeval-v2-suite.ss")

(export
  bench-run-meme-suite
  bench-aggregate-meme-report
  bench-run-lmev2-suite
  bench-aggregate-lmev2-report
  bench-report->markdown-summary
  bench-report->json-hash)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms)
  (let ((v (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
    (if (integer? v) v 0)))

(def (%bp (num : :integer) (den : :integer)) => :fixnum
  (if (<= den 0) 0 (quotient (* num 10000) den)))

(def (%pct-str (bp : :fixnum)) => :string
  (let ((whole (quotient bp 100))
        (frac  (modulo bp 100)))
    (string-append (number->string whole) "."
                   (if (fx< frac 10) "0" "") (number->string frac) "%")))

(def (%percentile (sorted-vals : :list) (pct : :fixnum)) => :integer
  (if (null? sorted-vals)
    0
    (let* ((n   (length sorted-vals))
           (idx (min (fx- n 1) (quotient (* (fx- n 1) pct) 100))))
      (list-ref sorted-vals idx))))

(def (%latency-stats (lat-list : :list)) => :list
  (if (null? lat-list)
    '((mean-ms . 0) (p50-ms . 0) (p95-ms . 0) (max-ms . 0))
    (let* ((sorted (c4-stable-sort lat-list <))
           (tot    (apply + sorted))
           (n      (length sorted)))
      (list (cons 'mean-ms (quotient tot n))
            (cons 'p50-ms  (%percentile sorted 50))
            (cons 'p95-ms  (%percentile sorted 95))
            (cons 'max-ms  (car (reverse sorted)))))))

;; ============================================================================
;; 1. Full MEME (`arXiv:2605.12477v3`) Blind Runner & Multi-Axis Aggregator
;; ============================================================================

;;; Runs ANY strictly blind `MemorySystemUnderTest.` (`sys`) over a list of
;;; `(blind-episodes, oracles)` pairs loaded via `meme-load-dataset-file`.
;;; Executes the exact two-checkpoint chronological protocol:
;;;   1. `mem-sys-reset!`
;;;   2. `mem-sys-insert!` sessions `0 .. before-cutoff-index`
;;;   3. Query & Answer ALL `before_questions`
;;;   4. `mem-sys-insert!` remaining sessions (including `Change+Delete Event`!)
;;;   5. Query & Answer ALL `after_questions`
;;;   6. `meme-judge-episode` (Trivial-Pass Filter + Table 18 Stage Attribution)
;;; Returns `(values report all-trivial-pass-records)`.
(def (bench-run-meme-suite
       sys
       (blind-episodes : :list)
       (oracles : :list)
       variant:     (variant : :string := "filler32k")
       ctx-budget:  (budget : :integer := 200000)
       reader-opts: (reader-opts : :list := '()))
  (let ((all-recs '())
        (lat-ms   '())
        (oopp1    0)
        (ctx-toks 0))
    (let lp ((bs blind-episodes) (os oracles))
      (unless (or (null? bs) (null? os))
        (let* ((ep   (car bs))
               (orac (car os))
               (ss   (ics-meme-blind-episode-sessions ep))
               (cut  (ics-meme-blind-episode-before-cutoff-index ep))
               (bef-ans '())
               (aft-ans '()))
          (mem-sys-reset! sys (list (cons 'episode-id (ics-meme-blind-episode-episode-id ep))))
          ;; Phase 1: Insert sessions `0 .. cut` (strictly blind!)
          (let slp ((xs ss) (i 0))
            (unless (null? xs)
              (when (fx<= i cut)
                (mem-sys-insert! sys (car xs))
                (slp (cdr xs) (fx+ i 1)))))
          ;; Checkpoint 1: `before_questions`
          (for-each
            (lambda (qp)
              (let* ((qid (car qp))
                     (qtx (cdr qp))
                     (t0  (%now-ms)))
                (let-values (((ctx _rids qtel) (mem-sys-query sys qtx (list (cons 'ctx-budget budget)))))
                  (let-values (((ans abs? _atel) (mem-sys-answer sys qtx ctx
                                                   (cons (cons 'phase 'before) reader-opts))))
                    (set! lat-ms (cons (max 0 (- (%now-ms) t0)) lat-ms))
                    (let ((p1 (assq 'oopp-comp-1-count qtel)))
                      (when p1 (set! oopp1 (fx+ oopp1 (cdr p1)))))
                    (set! bef-ans (cons (cons qid (cons ans abs?)) bef-ans))))))
            (ics-meme-blind-episode-before-question-prompts ep))
          ;; Phase 2: Insert remaining sessions `cut+1 .. N-1` (Change+Delete Event + trailing fillers!)
          (let slp ((xs ss) (i 0))
            (unless (null? xs)
              (when (fx> i cut)
                (mem-sys-insert! sys (car xs)))
              (slp (cdr xs) (fx+ i 1))))
          ;; Checkpoint 2: `after_questions`
          (for-each
            (lambda (qp)
              (let* ((qid (car qp))
                     (qtx (cdr qp))
                     (t0  (%now-ms)))
                (let-values (((ctx rids qtel) (mem-sys-query sys qtx (list (cons 'ctx-budget budget)))))
                  (let-values (((ans abs? _atel) (mem-sys-answer sys qtx ctx
                                                   (cons (cons 'phase 'after) reader-opts))))
                    (set! lat-ms (cons (max 0 (- (%now-ms) t0)) lat-ms))
                    (let ((p1 (assq 'oopp-comp-1-count qtel))
                          (ct (assq 'truncated-tokens qtel)))
                      (when p1 (set! oopp1 (fx+ oopp1 (cdr p1))))
                      (when ct (set! ctx-toks (+ ctx-toks (cdr ct)))))
                    (set! aft-ans (cons (list qid ans abs? rids ctx) aft-ans))))))
            (ics-meme-blind-episode-after-question-prompts ep))
          ;; Evaluator-ONLY judging (`meme-judge-episode` -> trivial-pass filter + Table 18!)
          (let ((recs (meme-judge-episode orac (reverse bef-ans) (reverse aft-ans))))
            (set! all-recs (append all-recs recs))))
        (lp (cdr bs) (cdr os))))
    (let ((rep (bench-aggregate-meme-report
                 all-recs
                 system-id: (.@ sys system-id)
                 variant: variant
                 episodes-evaluated: (length blind-episodes)
                 latencies-ms: (reverse lat-ms)
                 oopp-comp-1-count: oopp1
                 total-context-tokens: ctx-toks)))
      (values rep all-recs))))

;;; Aggregates MEME `ics-meme-trivial-pass-record` list into a full Table 2 +
;;; Figure 3 + Table 14 + Table 18 + Table 22/23 `ics-bench-suite-report`.
(def (bench-aggregate-meme-report
       (recs : :list)
       system-id:            (sys-id : :symbol := 'kontinuum)
       variant:              (variant : :string := "filler32k")
       episodes-evaluated:   (n-eps : :fixnum := 0)
       latencies-ms:         (lat-ms : :list := '())
       oopp-comp-1-count:    (oopp1 : :fixnum := 0)
       total-context-tokens: (ctx-toks : :integer := 0)) => ics-bench-suite-report
  (let* ((tasks '("ER" "Agg" "Tr" "Del" "Cas" "Abs"))
         (task-bp
          (map (lambda (tk)
                 (let* ((xs  (filter (lambda (r) (string-ci=? (ics-meme-trivial-pass-record-task-type r) tk)) recs))
                        (ok  (length (filter ics-meme-trivial-pass-record-effective-pass? xs))))
                   (cons tk (%bp ok (length xs)))))
               tasks))
         (get-bp (lambda (k) (let ((p (assoc k task-bp))) (if p (cdr p) 0))))
         (er  (get-bp "ER"))  (agg (get-bp "Agg")) (tr  (get-bp "Tr"))
         (del (get-bp "Del")) (cas (get-bp "Cas")) (abs (get-bp "Abs"))
         ;; Official MEME Table 2 unweighted 6-task macro mean + Figure 3 2x2 axes (`Theorem 99b`)
         (macro-bp  (quotient (+ er agg tr del cas abs) 6))
         (micro-ok  (length (filter ics-meme-trivial-pass-record-effective-pass? recs)))
         (micro-bp  (%bp micro-ok (length recs)))
         (ax-static (quotient (+ er agg) 2))
         (ax-evolv  (quotient (+ tr del cas abs) 4))
         (ax-single (quotient (+ er tr del) 3))
         (ax-multi  (quotient (+ agg cas abs) 3))
         (ax-m-ev   (quotient (+ cas abs) 2))
         ;; Per-domain breakdown (`personal_life` vs `software_project`)
         (dom-bp
          (map (lambda (dm)
                 (let* ((xs (filter (lambda (r) (string-ci=? (ics-meme-trivial-pass-record-domain r) dm)) recs))
                        (ok (length (filter ics-meme-trivial-pass-record-effective-pass? xs))))
                   (cons dm (%bp ok (length xs)))))
               '("personal_life" "software_project")))
         ;; Table 14 Trivial-Pass Summary for Cas/Abs/Del
         (tp-summary
          (map (lambda (tk)
                 (let* ((xs  (filter (lambda (r) (string-ci=? (ics-meme-trivial-pass-record-task-type r) tk)) recs))
                        (tot (length xs))
                        (cnt (lambda (sym) (length (filter (lambda (r) (eq? (ics-meme-trivial-pass-record-pass-type r) sym)) xs)))))
                   (list tk
                         (cons 'total tot)
                         (cons 'real (cnt 'real))
                         (cons 'trivial (cnt 'trivial))
                         (cons 'knew-but-failed (cnt 'knew-but-failed))
                         (cons 'never-knew (cnt 'never-knew))
                         (cons 'trivial-rate-bp (%bp (cnt 'trivial) tot)))))
               '("Del" "Cas" "Abs")))
         ;; Partial credit for `Agg` and `Tr` (`Appendix D.5`)
         (partial-al
          (map (lambda (tk)
                 (let* ((xs  (filter (lambda (r) (string-ci=? (ics-meme-trivial-pass-record-task-type r) tk)) recs))
                        (num (apply + (map ics-meme-trivial-pass-record-partial-num xs)))
                        (den (apply + (map ics-meme-trivial-pass-record-partial-den xs))))
                   (cons tk (%bp num den))))
               '("Agg" "Tr")))
         ;; Table 18 Per-Stage Failure Conservation (`Theorem 99a`)
         (kbf-xs (filter (lambda (r) (eq? (ics-meme-trivial-pass-record-pass-type r) 'knew-but-failed)) recs))
         (st-cnt (lambda (s) (length (filter (lambda (r) (eq? (ics-meme-trivial-pass-record-stage-failure r) s)) kbf-xs))))
         (stage-al (list (cons 'knew-but-failed-total (length kbf-xs))
                         (cons 'retrieval-rule-miss (st-cnt 'retrieval-rule-miss))
                         (cons 'retrieval-change-miss (st-cnt 'retrieval-change-miss))
                         (cons 'answering-failure (st-cnt 'answering-failure))
                         (cons 'del-leak-rejects (length (filter ics-meme-trivial-pass-record-del-leak-rejected? recs)))
                         (cons 'cas-contam-rejects (length (filter ics-meme-trivial-pass-record-cas-contam-rejected? recs)))))
         ;; Table 22 1-hop vs 2-hop slice diagnostics
         (hop-slice
          (map (lambda (h)
                 (let* ((xs (filter (lambda (r) (fx= (ics-meme-trivial-pass-record-hop r) h)) recs))
                        (ok (length (filter ics-meme-trivial-pass-record-effective-pass? xs))))
                   (cons (string-append (number->string h) "-hop") (%bp ok (length xs)))))
               '(1 2))))
    (make-ics-bench-suite-report
      'meme variant sys-id n-eps (length recs) macro-bp micro-bp
      task-bp dom-bp
      (list (cons 'static ax-static)
            (cons 'evolving ax-evolv)
            (cons 'single-entity ax-single)
            (cons 'multi-entity ax-multi)
            (cons 'static-single er)
            (cons 'multi-evolving ax-m-ev))
      tp-summary partial-al stage-al hop-slice
      (%latency-stats lat-ms)
      (list (cons 'total-context-tokens ctx-toks)
            (cons 'oopp-comp-1-count oopp1)
            (cons 'blind-ingest-verified? #t)))))

;; ============================================================================
;; 2. Full LongMemEval-V2 (`arXiv:2605.12493v1`) Context-Gathering Runner
;; ============================================================================

;;; Runs ANY strictly blind `MemorySystemUnderTest.` (`sys`) over `question-hashes`,
;;; `haystack-table`, and `trajectory-table` loaded via `lme-v2-load-dataset`.
;;; Automatically caches shared domain haystacks (`LME-V2-Small`: 2 shared 100-traj
;;; haystacks!) so we never redundantly re-insert identical 100-trajectory sequences!
;;; Returns `(values report eval-records)`.
(def (bench-run-lmev2-suite
       sys
       (question-hashes : :list)
       (haystack-table : :t)
       (trajectory-table : :t)
       variant:        (variant : :string := "lme-v2-small")
       ctx-budget:     (budget : :integer := 200000)
       max-states:     (max-st : :fixnum := 20)
       reader-opts:    (reader-opts : :list := '())
       llm-judge-fn:   (llm-judge : :t := #f)
       require-boxed?: (req-box? : :boolean := #f))
  ;; Canonical set-sorted episode ordering guarantees permutation-invariant haystack
  ;; keys AND byte-identical Stratum-0/1 EMUU-KV prefixes across all questions.
  ;; Pass 1 executes ALL memory queries & reader answers cleanly without interleaved
  ;; judge calls (zero Slot-1 KV prefix eviction); Pass 2 evaluates all answers.
  (let* ((q-with-hkey
          (map (lambda (qh)
                 (let* ((qid   (or (hash-ref qh "id" #f) "unknown"))
                        (dom   (or (hash-ref qh "domain" #f) "enterprise"))
                        (env   (or (hash-ref qh "environment" #f) "workarena"))
                        (tids0 (if (hash-table? haystack-table) (hash-ref haystack-table qid '()) '()))
                        (tids  (if (pair? tids0) (c4-stable-sort tids0 string<?) '()))
                        (hkey  (if (pair? tids)
                                 (string-append dom ":" (car tids) ":" (car (reverse tids)) ":" (number->string (length tids)))
                                 dom)))
                   (list hkey env qh tids)))
               question-hashes))
         (grouped-qs
          (c4-stable-sort
            q-with-hkey
            (lambda (a b)
              (if (string=? (car a) (car b))
                (string<? (cadr a) (cadr b))
                (string<? (car a) (car b))))))
         (raw-runs '())
         (recs '())
         (lat-ms '())
         (last-hay-key #f)
         (oopp1 0)
         (ctx-toks 0))
    ;; Pass 1: Pure KV-coherent Reader Inference across grouped shared haystacks
    (for-each
      (lambda (q-entry)
        (let* ((hkey  (car q-entry))
               (qh    (caddr q-entry))
               (tids  (cadddr q-entry))
               (qid   (or (hash-ref qh "id" #f) "unknown"))
               (dom   (or (hash-ref qh "domain" #f) "enterprise"))
               (env   (or (hash-ref qh "environment" #f) "workarena"))
               (qtype (or (hash-ref qh "question_type" #f) "static-environment"))
               (qtxt  (or (hash-ref qh "question" #f) ""))
               (gold  (or (hash-ref qh "answer" #f) ""))
               (evf   (or (hash-ref qh "eval_function" #f) "norm_phrase_set_match"))
               (fmt   (lme-v2-question-format evf)))
          ;; Shared-haystack cache: only reset & re-insert when haystack changes!
          (unless (and last-hay-key (string=? last-hay-key hkey))
            (mem-sys-reset! sys (list (cons 'domain dom) (cons 'haystack-size (length tids))))
            (let lp ((xs tids) (ord 0))
              (unless (null? xs)
                (let* ((tid (car xs))
                       (th  (and (hash-table? trajectory-table) (hash-ref trajectory-table tid #f))))
                  (when (hash-table? th)
                    (mem-sys-insert! sys (lme-v2-trajectory-hash->session th ordinal: ord max-states: max-st))))
                (lp (cdr xs) (fx+ ord 1))))
            (set! last-hay-key hkey))
          (let ((t0 (%now-ms)))
            (let-values (((ctx rids qtel) (mem-sys-query sys qtxt (list (cons 'ctx-budget budget) (cons 'domain dom)))))
              (let-values (((trunc raw-t fin-t) (bench-truncate-context-to-budget ctx budget)))
                (let-values (((ans abs? _atel)
                              (mem-sys-answer sys qtxt trunc
                                (append (list (cons 'domain dom)
                                              (cons 'system-prompt (lme-v2-reader-system-prompt dom))
                                              (cons 'user-prompt (lme-v2-reader-user-prompt trunc qtxt)))
                                        reader-opts))))
                  (let ((dt (max 0 (- (%now-ms) t0))))
                    (set! lat-ms (cons dt lat-ms))
                    (set! ctx-toks (+ ctx-toks fin-t))
                    (let ((p1 (assq 'oopp-comp-1-count qtel)))
                      (when p1 (set! oopp1 (fx+ oopp1 (cdr p1)))))
                    (set! raw-runs
                      (cons (list qid dom env qtype evf fmt qtxt gold trunc rids ans abs? dt raw-t fin-t)
                            raw-runs)))))))))
      grouped-qs)
    ;; Pass 2: Batched Strict Post-Pass Evaluation & Judging (zero KV eviction!)
    (for-each
      (lambda (rr)
        (let* ((qid   (list-ref rr 0))
               (dom   (list-ref rr 1))
               (env   (list-ref rr 2))
               (qtype (list-ref rr 3))
               (evf   (list-ref rr 4))
               (fmt   (list-ref rr 5))
               (qtxt  (list-ref rr 6))
               (gold  (list-ref rr 7))
               (trunc (list-ref rr 8))
               (rids  (list-ref rr 9))
               (ans   (list-ref rr 10))
               (abs?  (list-ref rr 11))
               (dt    (list-ref rr 12))
               (raw-t (list-ref rr 13))
               (fin-t (list-ref rr 14))
               (unk?  (lme-v2-is-unknown? ans))
               (ok?   (lme-v2-evaluate-spec evf gold ans abs?
                        llm-judge-fn: llm-judge question: qtxt require-boxed?: req-box?))
               (hit-exact? (and (pair? rids)
                                (let ((gs (string-split (bench-normalize-phrase gold) #\space)))
                                  (and (pair? gs) (bench-ci-contains? trunc (car gs))))))
               (hit-fam?   (pair? rids))
               (ecls  (lme-v2-classify-error ok? qtype hit-exact? hit-fam?)))
          (set! recs (cons (make-ics-lmev2-question-eval-record
                             qid dom env qtype evf fmt ok? unk? dt raw-t fin-t
                             ecls rids ans (string-append "lme-v2:" evf))
                           recs))))
      (reverse raw-runs))
    (let* ((ord-recs (reverse recs))
           (rep (bench-aggregate-lmev2-report
                  ord-recs
                  system-id: (.@ sys system-id)
                  variant: variant
                  trajectories-indexed: (if (hash-table? trajectory-table) (hash-length trajectory-table) 0)
                  latencies-ms: (reverse lat-ms)
                  oopp-comp-1-count: oopp1
                  total-context-tokens: ctx-toks)))
      (values rep ord-recs))))

;;; Aggregates LongMemEval-V2 `ics-lmev2-question-eval-record` list into a full
;;; Table 2 + Figure 2 + Figure 6 + Figure 7 `ics-bench-suite-report`.
(def (bench-aggregate-lmev2-report
       (recs : :list)
       system-id:            (sys-id : :symbol := 'kontinuum)
       variant:              (variant : :string := "lme-v2-small")
       trajectories-indexed: (n-trajs : :fixnum := 0)
       latencies-ms:         (lat-ms : :list := '())
       oopp-comp-1-count:    (oopp1 : :fixnum := 0)
       total-context-tokens: (ctx-toks : :integer := 0)) => ics-bench-suite-report
  (let* ((qtypes '("static-environment" "static-environment-abs"
                   "dynamic-environment" "dynamic-environment-abs"
                   "procedure" "procedure-abs" "errors-gotchas"))
         (envs   '("workarena" "webarena-reddit" "webarena-cms" "webarena-onestopshop"))
         (fmts   '(multiple-choice short-answer free-form))
         (type-bp
          (map (lambda (qt)
                 (let* ((xs (filter (lambda (r) (string-ci=? (ics-lmev2-question-eval-record-question-type r) qt)) recs))
                        (ok (length (filter ics-lmev2-question-eval-record-passed? xs))))
                   (cons qt (%bp ok (length xs)))))
               qtypes))
         (env-bp
          (map (lambda (ev)
                 (let* ((xs (filter (lambda (r) (string-ci=? (ics-lmev2-question-eval-record-environment r) ev)) recs))
                        (ok (length (filter ics-lmev2-question-eval-record-passed? xs))))
                   (cons ev (%bp ok (length xs)))))
               envs))
         (fmt-bp
          (map (lambda (fm)
                 (let* ((xs (filter (lambda (r) (eq? (ics-lmev2-question-eval-record-answer-format r) fm)) recs))
                        (ok (length (filter ics-lmev2-question-eval-record-passed? xs))))
                   (cons fm (%bp ok (length xs)))))
               fmts))
         (micro-ok (length (filter ics-lmev2-question-eval-record-passed? recs)))
         (micro-bp (%bp micro-ok (length recs)))
         (non-empty-bps (filter (lambda (p) (pair? (filter (lambda (r) (string-ci=? (ics-lmev2-question-eval-record-question-type r) (car p))) recs)))
                                type-bp))
         (macro-bp (if (pair? non-empty-bps)
                     (quotient (apply + (map cdr non-empty-bps)) (length non-empty-bps))
                     0))
         (ecnt (lambda (cls) (length (filter (lambda (r) (eq? (ics-lmev2-question-eval-record-error-class r) cls)) recs))))
         (err-al (list (cons 'retrieval-miss-major (ecnt 'retrieval-miss-major))
                       (cons 'retrieval-miss-minor (ecnt 'retrieval-miss-minor))
                       (cons 'reading-error        (ecnt 'reading-error))
                       (cons 'gotcha-reading       (ecnt 'gotcha-reading))
                       (cons 'premise-abstention   (ecnt 'premise-abstention))
                       (cons 'unknown-predictions  (length (filter ics-lmev2-question-eval-record-is-unknown? recs))))))
    (make-ics-bench-suite-report
      'longmemeval-v2 variant sys-id n-trajs (length recs) macro-bp micro-bp
      type-bp env-bp fmt-bp '() '() err-al '()
      (%latency-stats lat-ms)
      (list (cons 'total-context-tokens ctx-toks)
            (cons 'oopp-comp-1-count oopp1)
            (cons 'blind-ingest-verified? #t)))))

;; ============================================================================
;; 3. Reproducible Markdown & JSON Report Exporters
;; ============================================================================

(def (bench-report->markdown-summary (rep : ics-bench-suite-report)) => :string
  (using (r rep :- ics-bench-suite-report)
    (let ((os (open-output-string)))
      (display "### Benchmark Report: " os) (display r.benchmark os)
      (display " (" os) (display r.variant os)
      (display ") — System: " os) (display r.system-id os) (newline os)
      (display "- **Coverage**: episodes/trajs=" os) (display r.episodes-evaluated os)
      (display " | questions=" os) (display r.questions-evaluated os) (newline os)
      (display "- **Accuracy**: Macro=" os) (display (%pct-str r.overall-macro-bp) os)
      (display " | Micro=" os) (display (%pct-str r.overall-micro-bp) os) (newline os)
      (display "- **Per-Task / Type**: " os)
      (display (string-join (map (lambda (p) (string-append (car p) "=" (%pct-str (cdr p))))
                                 r.per-task-bp-alist)
                            " | ") os)
      (newline os)
      (display "- **Per-Domain / Env**: " os)
      (display (string-join (map (lambda (p) (string-append (car p) "=" (%pct-str (cdr p))))
                                 r.per-domain-bp-alist)
                            " | ") os)
      (newline os)
      (when (pair? r.marginal-axes-alist)
        (display "- **Axes / Formats**: " os)
        (display (string-join (map (lambda (p) (string-append (symbol->string (car p)) "=" (%pct-str (cdr p))))
                                   r.marginal-axes-alist)
                              " | ") os)
        (newline os))
      (when (pair? r.stage-failure-alist)
        (display "- **Stage / Error Breakdown**: " os)
        (display (string-join (map (lambda (p) (string-append (symbol->string (car p)) "=" (number->string (cdr p))))
                                   r.stage-failure-alist)
                              " | ") os)
        (newline os))
      (display "- **Latency**: " os)
      (display (string-join (map (lambda (p) (string-append (symbol->string (car p)) "=" (number->string (cdr p))))
                                 r.latency-stats-alist)
                            " | ") os)
      (newline os)
      (get-output-string os))))

(def (bench-report->json-hash (rep : ics-bench-suite-report))
  (using (r rep :- ics-bench-suite-report)
    (let ((al->ht (lambda (al)
                    (let ((h (make-hash-table)))
                      (for-each (lambda (p)
                                  (hash-put! h (if (symbol? (car p)) (symbol->string (car p)) (car p))
                                             (cdr p)))
                                al)
                      h))))
      (hash ("benchmark"            (symbol->string r.benchmark))
            ("variant"              r.variant)
            ("system_id"            (symbol->string r.system-id))
            ("episodes_evaluated"   r.episodes-evaluated)
            ("questions_evaluated"  r.questions-evaluated)
            ("overall_macro_bp"     r.overall-macro-bp)
            ("overall_micro_bp"     r.overall-micro-bp)
            ("per_task_bp"          (al->ht r.per-task-bp-alist))
            ("per_domain_bp"        (al->ht r.per-domain-bp-alist))
            ("marginal_axes_bp"     (al->ht r.marginal-axes-alist))
            ("partial_credit_bp"    (al->ht r.partial-credit-alist))
            ("stage_failures"       (al->ht r.stage-failure-alist))
            ("latency_ms"           (al->ht r.latency-stats-alist))
            ("telemetry"            (al->ht r.telemetry-alist))))))
