;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 37: Native GGUF / HF BPE Tokenizer Bridge (`Server.idwr-mesh`, `REQ-IDWR-34`).
;;;   Loads real embedded GGUF BPE vocabularies (`Gemma-4-26B` 262K, `Qwen4-35B` 248K,
;;;   `OpenJev-4B` HF tokenizer.json) directly through `libkontinuum_substrate.dylib`
;;;   (`kont_tok_load`, `kont_tok_encode`, `kont_tok_decode_piece`).

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh)

(export
  GgufBpeTokenizer.
  open-gguf-bpe-tokenizer
  gguf-tok-vocab-size
  gguf-tok-eos-id
  gguf-tok-encode
  gguf-tok-decode-piece
  gguf-tok-close!)

(.def (GgufBpeTokenizer. self [EpistemicEngine.])
  engine-id:   'gguf-bpe-tokenizer
  role:        'native-bpe-tokenizer
  source-path: ""
  tok-box:     #f
  vocab-size:  0
  eos-id:      -1)

(def (open-gguf-bpe-tokenizer p-path)
  (let ((ptr (c-kont-idwr-tok-load p-path)))
    (unless ptr (error "kont_tok_load failed for GGUF/HF tokenizer" p-path))
    (.o (:: @ GgufBpeTokenizer.)
      source-path: p-path
      tok-box:     (box ptr)
      vocab-size:  (c-kont-idwr-tok-vocab-size ptr)
      eos-id:      (c-kont-idwr-tok-eos-id ptr))))

(def (gguf-tok-vocab-size tok) (.@ tok vocab-size))
(def (gguf-tok-eos-id tok) (.@ tok eos-id))

(def (gguf-tok-encode tok text (max-ids 512))
  (let* ((ptr (unbox (.@ tok tok-box)))
         (_ (unless ptr (error "gguf-tok-encode: tokenizer closed")))
         (buf (make-s32vector max-ids 0))
         (n (c-kont-idwr-tok-encode ptr text buf max-ids)))
    (when (< n 0) (error "kont_tok_encode failed" text))
    (let lp ((i 0) (acc '()))
      (if (>= i n)
        (reverse acc)
        (lp (+ i 1) (cons (s32vector-ref buf i) acc))))))

(def (gguf-tok-decode-piece tok tid)
  (let ((ptr (unbox (.@ tok tok-box))))
    (unless ptr (error "gguf-tok-decode-piece: tokenizer closed"))
    (let* ((vs (.@ tok vocab-size))
           (safe-id (if (> vs 0) (modulo (max 0 tid) vs) 0)))
      (c-kont-idwr-tok-decode-piece ptr safe-id))))

(def (gguf-tok-close! tok)
  (let ((ptr (unbox (.@ tok tok-box))))
    (when ptr
      (set-box! (.@ tok tok-box) #f)
      (c-kont-idwr-tok-destroy ptr))))
