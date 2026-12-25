;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Interface: `server/wire/features/token-codec/interface.ss`
;;;
;;; Canonical Yuanxu Feature `(wire +token-codec)`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Feature
        (import: "types.ss")
        (import: "objects.ss"))

(.def Feature
  identity: '(wire +token-codec)
  parent:   'wire
  requires: '()
  implied-modules: '()
  refine:   EnableTokenCodec
  contract: TokenCodecScopeType
  scope-contract: TokenCodecScopeType
  exports:  TokenCodecExports)
