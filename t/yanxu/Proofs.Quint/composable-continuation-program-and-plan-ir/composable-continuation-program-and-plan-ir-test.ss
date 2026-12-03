;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export composable-continuation-program-and-plan-ir-test)

(def composable-continuation-program-and-plan-ir-test
  (test-suite "Proofs.Quint composable-continuation-program-and-plan-ir architecture contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint & Lean 4 charter proofs"
      (def mod (.get Proofs.Quint composable-continuation-program-and-plan-ir))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'composable-continuation-program-and-plan-ir)
      (check (.get desc spec-file)
             => "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/composable-continuation-program-and-plan-ir/composable_continuation_program_and_plan_ir_adversarial.qnt")
      (check (length (.get desc invariants)) => 5)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'composable-continuation-program-and-plan-ir)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 3)
      (check ((.get ff matches-paths?) '("dev/architecture/runtime/composable-continuation-program-and-plan-ir.org")) => #t)
      (check ((.get ff matches-paths?) '("project.sysml")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
