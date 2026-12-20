;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compatibility re-export shim for `:tao3k/kontinuum/std/testing/syntax`.
;;; All canonical Scheme testing syntax lives in `std/testing/syntax.ss`.

(import "syntax.ss")
(export (import: "syntax.ss"))
