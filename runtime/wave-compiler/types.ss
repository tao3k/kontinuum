;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Contract for independent `Runtime.wave-compiler` DI Module (`ADR-0097`).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WaveCompilerScopeType)

(define-type (WaveCompilerScopeType @ Type.)
  identity: 'wave-compiler/scope
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'library)
                    (eq? (.ref scope 'library) 'tao3k/kontinuum/runtime/wave-compiler/interface)
                    (.slot? scope 'substrate-has-i8mm?)
                    (procedure? (.ref scope 'substrate-has-i8mm?))
                    (.slot? scope 'substrate-has-q4k-i8mm?)
                    (procedure? (.ref scope 'substrate-has-q4k-i8mm?))
                    (.slot? scope 'substrate-has-q6k-i8mm?)
                    (procedure? (.ref scope 'substrate-has-q6k-i8mm?)))))
