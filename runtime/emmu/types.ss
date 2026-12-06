;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Contract for independent `Runtime.emmu` DI Module (`ADR-0097`).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuScopeType)

(define-type (EmmuScopeType @ Type.)
  identity: 'emmu/scope
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'library)
                    (eq? (.ref scope 'library) 'tao3k/kontinuum/runtime/emmu/interface)
                    (.slot? scope 'substrate-has-emmu-super32-attn?)
                    (procedure? (.ref scope 'substrate-has-emmu-super32-attn?))
                    (.slot? scope 'substrate-has-emmu-strat-gdn-wy?)
                    (procedure? (.ref scope 'substrate-has-emmu-strat-gdn-wy?))
                    (.slot? scope 'substrate-has-emmu-batched-super32?)
                    (procedure? (.ref scope 'substrate-has-emmu-batched-super32?))
                    (.slot? scope 'substrate-has-emmu-fused-pipeline?)
                    (procedure? (.ref scope 'substrate-has-emmu-fused-pipeline?)))))
