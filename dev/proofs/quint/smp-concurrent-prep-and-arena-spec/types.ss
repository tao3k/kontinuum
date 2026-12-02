;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export SmpConcurrentPrepArenaSpecDescriptorType
        SmpConcurrentPrepArenaSpecProofScopeType)

(define-type (SmpConcurrentPrepArenaSpecDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'smp-concurrent-prep-and-arena-spec)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type SmpConcurrentPrepArenaSpecProofScopeType
  (make-formal-proof-scope-type
    'smp-concurrent-prep-and-arena-spec/scope
    SmpConcurrentPrepArenaSpecDescriptorType))
