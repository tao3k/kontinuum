;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu `objects` role of `Kernel.TileLang` (`kernel/tile-lang/objects.ss`):
;;; aggregates the three private language layers. Code never imports this role
;;; directly; it loads the public entry `:tao3k/kontinuum/kernel/tile-lang`.

(import "lowering.ss"
        "syntax.ss"
        "geometry.ss"
        "contract.ss")

(export (import: "lowering.ss")
        (import: "syntax.ss")
        (import: "geometry.ss")
        (import: "contract.ss"))
