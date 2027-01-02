;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export radix-ttl-lru-eviction-test)

(def radix-ttl-lru-eviction-test
  (test-suite "Proofs.Quint radix-ttl-lru-eviction descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0045 Quint #51, Lean & CBMC #14 scope"
      (def mod (.get Proofs.Quint radix-ttl-lru-eviction))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'radix-ttl-lru-eviction)
      (check (.get desc spec-file)
             => "dev/proofs/quint/radix-ttl-lru-eviction/radix_ttl_lru_eviction.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/radix-ttl-lru-eviction/radix_ttl_lru_eviction_adversarial.qnt")
      (check (length (.get desc invariants)) => 4)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'radix-ttl-lru-eviction)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/core/scheduler.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
