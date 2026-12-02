;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export smp-concurrent-prep-and-arena-spec-test)

(def smp-concurrent-prep-and-arena-spec-test
  (test-suite "Proofs.Quint smp-concurrent-prep-and-arena-spec descriptor contract"
    (test-case "descriptor exposes ADR-0040 Quint Spec #48 files and 7 invariants"
      (def desc (.get (.get Proofs.Quint smp-concurrent-prep-and-arena-spec) descriptor))
      (check (.get desc model-id) => 'smp-concurrent-prep-and-arena-spec)
      (check (.get desc spec-file)
             => "dev/proofs/quint/smp-concurrent-prep-and-arena-spec/smp_concurrent_prep_and_arena_spec.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/smp-concurrent-prep-and-arena-spec/smp_concurrent_prep_and_arena_spec_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
