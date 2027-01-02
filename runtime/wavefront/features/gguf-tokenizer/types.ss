;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +gguf-tokenizer)`
;;; (`runtime/wavefront/features/gguf-tokenizer/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out GgufTokenizerIface)
  DecodeGgufTokenizerFeatureContract)

(interface GgufTokenizerIface
  (open-tokenizer path)
  (vocab-size tok)
  (eos-id tok)
  (encode-into! tok text out-s32 max-ids)
  (encode tok text max-ids)
  (decode-piece tok tid)
  (close! tok)
  (cache-stats))

(def DecodeGgufTokenizerFeatureContract
  (make-feature-scope-contract
    'decode/gguf-tokenizer-feature
    'gguf-tokenizer
    'decode-gguf-tokenizer
    'decode-pure-scheme-still-vector-gguf-bpe-tokenizer
    required-export-slot: 'gguf-tokenizer-iface))
