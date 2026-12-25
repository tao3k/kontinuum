;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export format-mmap-parser-safety-test)

(def format-mmap-parser-safety-test
  (test-suite "Proofs.Quint format-mmap-parser-safety descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0048 Quint, Lean & CBMC #24 scope"
      (def mod (.get Proofs.Quint format-mmap-parser-safety))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'format-mmap-parser-safety)
      (check (.get desc spec-file)
             => "dev/proofs/quint/format-mmap-parser-safety/format_mmap_parser_safety.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/format-mmap-parser-safety/format_mmap_parser_safety_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'format-mmap-parser-safety)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/formats/gguf.c")) => #t)
      (check ((.get ff matches-paths?) '("csrc/formats/safetensors.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
