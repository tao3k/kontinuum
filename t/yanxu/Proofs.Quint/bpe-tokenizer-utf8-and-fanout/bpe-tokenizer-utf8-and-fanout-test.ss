;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export bpe-tokenizer-utf8-and-fanout-test)

(def bpe-tokenizer-utf8-and-fanout-test
  (test-suite "Proofs.Quint bpe-tokenizer-utf8-and-fanout descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose ADR-0047 Quint, Lean & CBMC #23 scope"
      (def mod (.get Proofs.Quint bpe-tokenizer-utf8-and-fanout))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'bpe-tokenizer-utf8-and-fanout)
      (check (.get desc spec-file)
             => "dev/proofs/quint/bpe-tokenizer-utf8-and-fanout/bpe_tokenizer_utf8_and_fanout.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/bpe-tokenizer-utf8-and-fanout/bpe_tokenizer_utf8_and_fanout_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'bpe-tokenizer-utf8-and-fanout)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/tokenizers/hf_bpe_encode.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
