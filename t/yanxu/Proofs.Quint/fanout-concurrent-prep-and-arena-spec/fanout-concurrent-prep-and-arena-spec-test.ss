;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export fanout-concurrent-prep-and-arena-spec-test)

(def fanout-concurrent-prep-and-arena-spec-test
  (test-suite "Proofs.Quint fanout-concurrent-prep-and-arena-spec descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0040 Quint #48, Lean & CBMC #10 scope"
      (def mod (.get Proofs.Quint fanout-concurrent-prep-and-arena-spec))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'fanout-concurrent-prep-and-arena-spec)
      (check (.get desc spec-file)
             => "dev/proofs/quint/fanout-concurrent-prep-and-arena-spec/fanout_concurrent_prep_and_arena_spec.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/fanout-concurrent-prep-and-arena-spec/fanout_concurrent_prep_and_arena_spec_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'fanout-concurrent-prep-and-arena-spec)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 6)
      (check ((.get ff matches-paths?) '("csrc/core/lineage_pool.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
