;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu scope contract for `Std.Ops` (`std/ops/types.ss`, ADR-0187).

(import (only-in :clan/poo/object object?)
        (only-in :clan/poo/type define-type Type.))

(export StdOpsScopeType)

(define-type (StdOpsScopeType @ Type.)
  identity: 'std/ops-scope
  .element?: (lambda (x) (object? x)))
