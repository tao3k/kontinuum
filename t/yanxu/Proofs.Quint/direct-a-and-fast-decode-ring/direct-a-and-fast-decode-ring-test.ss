;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export direct-a-and-fast-decode-ring-test)

(def direct-a-and-fast-decode-ring-test
  (test-suite "Proofs.Quint direct-a-and-fast-decode-ring descriptor contract"
    (test-case "descriptor exposes ADR-0038 Quint Spec #46 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint direct-a-and-fast-decode-ring) descriptor))
      (check (.get desc model-id) => 'direct-a-and-fast-decode-ring)
      (check (.get desc spec-file)
             => "dev/proofs/quint/direct-a-and-fast-decode-ring/direct_a_and_fast_decode_ring.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/direct-a-and-fast-decode-ring/direct_a_and_fast_decode_ring_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
