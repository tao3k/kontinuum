;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Scope Contract for `Std.Algorithms`.

(import (only-in :clan/poo/object object?)
        (only-in :clan/poo/type define-type Type.))

(export StdAlgorithmsScopeType)

(define-type (StdAlgorithmsScopeType @ Type.)
  identity: 'std/algorithms-scope
  .element?: (lambda (x) (object? x)))
