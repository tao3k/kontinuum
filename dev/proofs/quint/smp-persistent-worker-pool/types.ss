;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export SmpPersistentWorkerPoolDescriptorType
        SmpPersistentWorkerPoolProofScopeType)

(define-type (SmpPersistentWorkerPoolDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'smp-persistent-worker-pool)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type SmpPersistentWorkerPoolProofScopeType
  (.cc (Record descriptor: [SmpPersistentWorkerPoolDescriptorType])
       identity: 'smp-persistent-worker-pool/scope
       sealed: #t))
