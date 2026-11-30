;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export KvTieringClosedLoopItlDescriptorType
        KvTieringClosedLoopItlProofScopeType)

(define-type (KvTieringClosedLoopItlDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'kv-tiering-closed-loop-itl)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type KvTieringClosedLoopItlProofScopeType
  (.cc (Record descriptor: [KvTieringClosedLoopItlDescriptorType])
       identity: 'kv-tiering-closed-loop-itl/scope
       sealed: #t))
