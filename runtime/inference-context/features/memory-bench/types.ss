;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/types
;;;
;;; Full paper-faithful benchmark data structures, evaluator-only oracle records,
;;; trivial-pass & per-stage failure diagnostic receipts, and aggregate scorecards
;;; for the extensible POO/MOP Memory-Bench Feature:
;;;   - `LongMemEval-V2` (`arXiv:2605.12493v1`: 451 questions, 4 environments,
;;;     7 question types, Small 25.6M / Medium 114.8M tiers, Figure 7 error taxonomy)
;;;   - `MEME` (`arXiv:2605.12477v3`: 100 episodes / 1,168 checkpoints, 2 domains,
;;;     6 tasks across 2x2 axes, trivial-pass filter Table 14, per-stage attribution Table 18)
;;;   - Composable POO Difficulty Escalators (`Theorem 85, 87, 94-99`).
;;;
;;; Reasoning Policies (`TemporalCausality`, `Ascent`, `Evidence`, `Lineage`,
;;; `MultiWindowTenant`, `LosslessOrgFold1000M`) live directly inside Memory
;;; (`features/org-gql-context/memory-reasoning-policy.ss`), NOT duplicated here!

(export
  (struct-out ics-bench-dependency-edge)
  (struct-out ics-bench-case)
  (struct-out ics-bench-eval-result)
  (struct-out ics-bench-dataset-manifest)
  (struct-out ics-meme-question-spec)
  (struct-out ics-meme-blind-episode)
  (struct-out ics-meme-episode-oracle)
  (struct-out ics-meme-trivial-pass-record)
  (struct-out ics-lmev2-question-eval-record)
  (struct-out ics-bench-suite-report))

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ics-bench-dependency-edge
  ((source-entity : :string)
   (target-entity : :string)
   (hop           : :fixnum)
   (pattern       : :string)
   (relation      : :symbol))  ;; 'depends-on | 'supersedes | 'contradicts | 'supports
  transparent: #t
  final: #t)

(defstruct ics-bench-case
  ((benchmark           : :symbol)   ;; 'longmemeval-v2 | 'meme | 'locomo | 'longmemeval
   (case-id             : :string)
   (category            : :string)
   (domain              : :string)
   (environment         : :string)
   (question            : :string)
   (gold-answer         : :string)
   (eval-spec           : :string)
   (question-date       : :string)
   (query-valid-ts      : :integer)
   (query-tx-ts         : :integer)
   (tenant              : :string)
   (window-id           : :string)
   (branch-id           : :fixnum)
   (abstention?         : :boolean)
   (sessions            : :list)
   (extra-gql-inserts   : :list)
   (dependency-edges    : :list)
   (tombstoned-entities : :list)
   (changed-entities    : :list)
   (metadata-alist      : :list))
  transparent: #t
  final: #t)

(defstruct ics-bench-eval-result
  ((case-id       : :string)
   (benchmark     : :symbol)
   (category      : :string)
   (passed?       : :boolean)
   (score-bp      : :fixnum)
   (abstained?    : :boolean)
   (detail        : :string))
  transparent: #t
  final: #t)

;; ============================================================================
;; Full Paper-Faithful Dataset Manifest, Blind/Oracle Separation & Diagnostics
;; (`Theorems 97-99`: Strict Blind-Ingest Non-Interference & Stage Conservation)
;; ============================================================================

(defstruct ics-bench-dataset-manifest
  ((benchmark        : :symbol)   ;; 'meme | 'longmemeval-v2
   (paper-arxiv      : :string)   ;; "arXiv:2605.12477v3" | "arXiv:2605.12493v1"
   (variant          : :string)   ;; "nofiller" | "filler32k" | "filler128k" | "lme-v2-small" | "lme-v2-medium"
   (source-path      : :string)
   (episode-count    : :fixnum)
   (question-count   : :fixnum)
   (before-q-count   : :fixnum)
   (category-counts  : :list)     ;; alist `((cat-str . count) ...)`
   (domain-counts    : :list))    ;; alist `((dom-str . count) ...)`
  transparent: #t
  final: #t)

(defstruct ics-meme-question-spec
  ((question-id     : :string)
   (phase           : :symbol)    ;; 'before | 'after
   (task-type       : :string)    ;; "ER" | "Agg" | "Tr" | "Del" | "Cas" | "Abs"
   (entities        : :list)      ;; list of entity names (1 for most, 3 for Agg)
   (entity-values   : :list)      ;; alist `((entity . val-or-history-list) ...)` (evaluator-only!)
   (question        : :string)
   (gold-answer     : :string)    ;; evaluator-only!
   (hop             : :fixnum)    ;; 0 for non-dep, 1 or 2 for Cas/Abs
   (pattern         : :string))
  transparent: #t
  final: #t)

;;; Strictly blind MEME episode presented to `MemorySystemUnderTest.` (`Theorem 98a`).
;;; Contains ONLY chronological raw sessions + checkpoint split index + question prompts.
;;; NEVER carries `entities[e].after`, `dependency_edges_used`, or `gold_answer`!
(defstruct ics-meme-blind-episode
  ((episode-id             : :string)
   (domain                 : :string)
   (total-tokens           : :integer)
   (filler-tokens          : :integer)
   (before-cutoff-index    : :fixnum)  ;; 0-based inclusive session index for `before_questions`
   (before-timestamp       : :string)
   (after-timestamp        : :string)
   (sessions               : :list)    ;; list of `ics-memory-bench-session` (raw turns only!)
   (before-question-prompts : :list)   ;; list of `(cons qid question-text)`
   (after-question-prompts  : :list))  ;; list of `(cons qid question-text)`
  transparent: #t
  final: #t)

;;; Strictly Evaluator-Only MEME ground-truth oracle (`Theorem 97, 98a, 99a`).
;;; Used solely for Trivial-Pass Pairing (`Table 14`), Deletion Non-Disclosure (`Fig 22`),
;;; Cascade Sole-Value (`Fig 23`), Per-Stage Attribution (`Table 18`), and Slice Diagnostics.
(defstruct ics-meme-episode-oracle
  ((episode-id            : :string)
   (domain                : :string)
   (root-entity           : :string)
   (has-2hop?             : :boolean)
   (dependency-edges      : :list)    ;; list of `ics-bench-dependency-edge`
   (deleted-entities      : :list)    ;; list of deleted entity names
   (entity-before-alist   : :list)    ;; alist `((entity . before-str) ...)`
   (entity-after-alist    : :list)    ;; alist `((entity . after-str) ...)`
   (entity-history-alist  : :list)    ;; alist `((entity . (v1 v2 v3)) ...)`
   (evidence-session-ids  : :list)
   (change-session-id     : :string)
   (before-specs          : :list)    ;; list of `ics-meme-question-spec`
   (after-specs           : :list))   ;; list of `ics-meme-question-spec`
  transparent: #t
  final: #t)

(defstruct ics-meme-trivial-pass-record
  ((episode-id        : :string)
   (domain            : :string)
   (root-entity       : :string)
   (question-id       : :string)
   (task-type         : :string)    ;; "ER" | "Agg" | "Tr" | "Del" | "Cas" | "Abs"
   (entity            : :string)
   (hop               : :fixnum)
   (pattern           : :string)
   (before-pass?      : :boolean)
   (after-pass?       : :boolean)
   (pass-type         : :symbol)    ;; 'real | 'trivial | 'knew-but-failed | 'never-knew | 'direct-pass | 'direct-fail
   (effective-pass?   : :boolean)   ;; Trivial-pass filtered credit (`Theorem 97b`)
   (partial-num       : :fixnum)    ;; For Agg/Tr partial credit
   (partial-den       : :fixnum)
   (del-leak-rejected? : :boolean)  ;; True if Figure 22 caught secret disclosure
   (cas-contam-rejected? : :boolean) ;; True if Figure 23 caught old-val/future-tense leak
   (stage-failure     : :symbol)    ;; 'none | 'retrieval-rule-miss | 'retrieval-change-miss | 'answering-failure | 'never-knew
   (answer-text       : :string)
   (detail            : :string))
  transparent: #t
  final: #t)

(defstruct ics-lmev2-question-eval-record
  ((question-id        : :string)
   (domain             : :string)   ;; "web" | "enterprise"
   (environment        : :string)   ;; "workarena" | "webarena-reddit" | "webarena-cms" | "webarena-onestopshop"
   (question-type      : :string)   ;; 7 official types
   (eval-fn            : :string)
   (answer-format      : :symbol)   ;; 'multiple-choice | 'short-answer | 'free-form
   (passed?            : :boolean)
   (is-unknown?        : :boolean)
   (latency-ms         : :integer)
   (context-tokens     : :integer)
   (truncated-tokens   : :integer)
   (error-class        : :symbol)   ;; 'none | 'retrieval-miss-major | 'retrieval-miss-minor | 'reading-error | 'gotcha-reading | 'premise-abstention
   (retrieved-traj-ids : :list)
   (answer-text        : :string)
   (detail             : :string))
  transparent: #t
  final: #t)

(defstruct ics-bench-suite-report
  ((benchmark             : :symbol)   ;; 'meme | 'longmemeval-v2
   (variant               : :string)
   (system-id             : :symbol)
   (episodes-evaluated    : :fixnum)
   (questions-evaluated   : :fixnum)
   (overall-macro-bp      : :fixnum)   ;; Unweighted macro accuracy in basis points [0..10000]
   (overall-micro-bp      : :fixnum)   ;; Micro accuracy in basis points [0..10000]
   (per-task-bp-alist     : :list)     ;; alist `((task-or-type . bp) ...)`
   (per-domain-bp-alist   : :list)     ;; alist `((dom-or-env . bp) ...)`
   (marginal-axes-alist   : :list)     ;; MEME 2x2 axes / LME-V2 format breakdown
   (trivial-pass-summary  : :list)     ;; MEME Table 14 counts & rates
   (partial-credit-alist  : :list)     ;; MEME Agg/Tr partial credit in bp
   (stage-failure-alist   : :list)     ;; MEME Table 18 / LME-V2 Figure 7 breakdown
   (slice-diagnostics     : :list)     ;; MEME hop/root/pattern slices
   (latency-stats-alist   : :list)     ;; `((mean-ms . N) (p50-ms . N) (p95-ms . N))`
   (telemetry-alist       : :list))    ;; token usage, kv hits, oopp_comp_1 count, blind-verified?
  transparent: #t
  final: #t)
