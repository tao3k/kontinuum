;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +gguf-tokenizer)`.

(import (only-in :clan/poo/object .o object?)
        "./tokenizer.ss")

(export DecodeGgufTokenizerExports
        EnableDecodeGgufTokenizer)

(def DecodeGgufTokenizerExports
  (.o (feature := 'decode-gguf-tokenizer)
      (implementation := 'decode-pure-scheme-still-vector-gguf-bpe-tokenizer)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/interface)
      (gguf-tokenizer-iface := (make-gguf-tokenizer-iface))
      (GgufBpeTokenizer. := GgufBpeTokenizer.)
      (open-tokenizer := open-gguf-bpe-tokenizer)
      (vocab-size := gguf-tok-vocab-size)
      (eos-id := gguf-tok-eos-id)
      (encode := gguf-tok-encode)
      (encode-into! := gguf-tok-encode-into!)
      (decode-piece := gguf-tok-decode-piece)
      (close! := gguf-tok-close!)
      (cache-stats := gguf-tok-cache-stats)))

(def (EnableDecodeGgufTokenizer (inherited :~ object?))
  (.o (:: self inherited)
      (gguf-tokenizer := DecodeGgufTokenizerExports)))
