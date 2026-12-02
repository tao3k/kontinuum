;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export spec-batch-coexec-packing-test)

(def spec-batch-coexec-packing-test
  (test-suite "Proofs.Quint spec-batch-coexec-packing descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0046 Quint, Lean & CBMC #20 scope"
      (def mod (.get Proofs.Quint spec-batch-coexec-packing))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'spec-batch-coexec-packing)
      (check (.get desc spec-file)
             => "dev/proofs/quint/spec-batch-coexec-packing/spec_batch_coexec_packing.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/spec-batch-coexec-packing/spec_batch_coexec_packing_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'spec-batch-coexec-packing)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/core/spec_batch.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
