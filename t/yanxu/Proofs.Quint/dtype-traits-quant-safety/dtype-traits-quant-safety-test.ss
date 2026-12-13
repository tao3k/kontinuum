;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export dtype-traits-quant-safety-test)

(def dtype-traits-quant-safety-test
  (test-suite "Proofs.Quint dtype-traits-quant-safety descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0050 Quint, Lean & CBMC #32 scope"
      (def mod (.get Proofs.Quint dtype-traits-quant-safety))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'dtype-traits-quant-safety)
      (check (.get desc spec-file)
             => "dev/proofs/quint/dtype-traits-quant-safety/dtype_traits_quant_safety.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/dtype-traits-quant-safety/dtype_traits_quant_safety_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'dtype-traits-quant-safety)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/core/dtype_traits.c")) => #t)
      (check ((.get ff matches-paths?) '("runtime/residency/features/quant-dispatch/dispatch.ss")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
