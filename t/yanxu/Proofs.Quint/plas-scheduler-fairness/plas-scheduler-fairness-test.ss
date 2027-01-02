;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export plas-scheduler-fairness-test)

(def plas-scheduler-fairness-test
  (test-suite "Proofs.Quint plas-scheduler-fairness descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0049 Quint, Lean & CBMC #29 scope"
      (def mod (.get Proofs.Quint plas-scheduler-fairness))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'plas-scheduler-fairness)
      (check (.get desc spec-file)
             => "dev/proofs/quint/plas-scheduler-fairness/plas_scheduler_fairness.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/plas-scheduler-fairness/plas_scheduler_fairness_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'plas-scheduler-fairness)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/core/scheduler.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
