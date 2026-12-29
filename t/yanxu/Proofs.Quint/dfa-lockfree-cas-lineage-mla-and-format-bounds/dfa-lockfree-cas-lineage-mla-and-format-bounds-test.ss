;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export dfa-lockfree-cas-lineage-mla-and-format-bounds-test)

(def dfa-lockfree-cas-lineage-mla-and-format-bounds-test
  (test-suite "Proofs.Quint dfa-lockfree-cas-lineage-mla-and-format-bounds descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & 3 CBMC harnesses"
      (def mod (.get Proofs.Quint dfa-lockfree-cas-lineage-mla-and-format-bounds))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'dfa-lockfree-cas-lineage-mla-and-format-bounds)
      (check (.get desc spec-file)
             => "dev/proofs/quint/dfa-lockfree-cas-lineage-mla-and-format-bounds/dfa_lockfree_cas_lineage_mla_and_format_bounds.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/dfa-lockfree-cas-lineage-mla-and-format-bounds/dfa_lockfree_cas_lineage_mla_and_format_bounds_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'dfa-lockfree-cas-lineage-mla-and-format-bounds)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 6)
      (check ((.get ff matches-paths?) '("csrc/core/dfa.c")) => #t)
      (check ((.get ff matches-paths?) '("csrc/backends/cuda/cuda_lineage_mla.cuh")) => #t)
      (check ((.get ff matches-paths?) '("server/actor-protocol/features/epistemic-control/dfa-tools.ss")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
