;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Types: `server/wire/features/token-codec/types.ss`
;;;
;;; Canonical Yuanxu Feature `(wire +token-codec)`: isolates runtime tokenizer
;;; bridging (`encode-to-vector`, `decode-token-list`, `gen-ids-hit-stop-tail?`)
;;; outside pure HTTP/JSON transport `server/wire/http-json.ss`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export TokenCodecScopeType)

(def TokenCodecScopeType
  (make-feature-scope-contract
    'wire/token-codec-feature
    'token-codec
    'token-codec
    'runtime-tokenizer-wire-bridge
    required-export-slot: 'encode-to-vector))
