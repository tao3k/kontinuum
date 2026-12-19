;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export ptq1-q2t-b1-tglut-custody-test)

(def ptq1-q2t-b1-tglut-custody-test
  (test-suite "Proofs.Quint ptq1-q2t-b1-tglut-custody descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & CBMC"
      (def mod (.get Proofs.Quint ptq1-q2t-b1-tglut-custody))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'ptq1-q2t-b1-tglut-custody)
      (check (.get desc spec-file)
             => "dev/proofs/quint/ptq1-q2t-b1-tglut-custody/ptq1_q2t_b1_tglut_custody.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/ptq1-q2t-b1-tglut-custody/ptq1_q2t_b1_tglut_custody_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'ptq1-q2t-b1-tglut-custody)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("kernel/tile-pipeline/features/unary-quant-ast/unary-quant-single-batch-fast-ast.ss")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
