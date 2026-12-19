;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu `objects` role of `Kernel.TileLang` (`kernel/tile-lang/objects.ss`):
;;; single public aggregate entry for `:tao3k/kontinuum/kernel/tile-lang/objects`.
;;; Private implementation layers (`lowering`, `syntax`, `geometry`, `contract`)
;;; are never imported directly from outside `kernel/tile-lang/`.

(import "lowering.ss"
        "syntax.ss"
        "geometry.ss"
        "contract.ss")

(export (import: "lowering.ss")
        (import: "syntax.ss")
        (import: "geometry.ss")
        (import: "contract.ss"))
