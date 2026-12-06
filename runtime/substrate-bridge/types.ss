;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Contract for `Runtime.substrate-bridge` DI Module (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export SubstrateBridgeScopeType)

(define-type (SubstrateBridgeScopeType @ Type.)
  identity: 'substrate-bridge/scope
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'library)
                    (eq? (.ref scope 'library) 'tao3k/kontinuum/runtime/substrate-bridge/interface)
                    (.slot? scope 'active-substrate-caps)
                    (procedure? (.ref scope 'active-substrate-caps))
                    (.slot? scope 'substrate-framework-boundary-admissible?)
                    (procedure? (.ref scope 'substrate-framework-boundary-admissible?)))))
