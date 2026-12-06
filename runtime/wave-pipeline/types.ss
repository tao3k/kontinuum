;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Contract for `Runtime.wave-pipeline` DI Module (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WavePipelineScopeType)

(define-type (WavePipelineScopeType @ Type.)
  identity: 'wave-pipeline/scope
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'library)
                    (eq? (.ref scope 'library) 'tao3k/kontinuum/runtime/wave-pipeline/interface)
                    (.slot? scope 'create-worker-slab-pool)
                    (procedure? (.ref scope 'create-worker-slab-pool))
                    (.slot? scope 'dynamic-wave-execute-smp!)
                    (procedure? (.ref scope 'dynamic-wave-execute-smp!))
                    (.slot? scope 'dynamic-wave-execute-async!)
                    (procedure? (.ref scope 'dynamic-wave-execute-async!))
                    (.slot? scope 'dynamic-wave-await!)
                    (procedure? (.ref scope 'dynamic-wave-await!)))))
