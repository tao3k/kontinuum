;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/types
;;;
;;; Thin, pure benchmark case & evaluation records for the extensible POO/MOP
;;; Memory-Bench Feature (`LongMemEval-V2` `arXiv:2605.12493`, `MEME` `arXiv:2605.12477`,
;;; `LoCoMo`, `LongMemEval-V1`, and composable POO Difficulty Escalators).
;;; Reasoning Policies (`TemporalCausality`, `Ascent`, `Evidence`, `Lineage`,
;;; `MultiWindowTenant`, `LosslessOrgFold1000M`) live directly inside Memory
;;; (`features/org-gql-context/memory-reasoning-policy.ss`), NOT duplicated here!

(export
  (struct-out ics-bench-dependency-edge)
  (struct-out ics-bench-case)
  (struct-out ics-bench-eval-result))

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
