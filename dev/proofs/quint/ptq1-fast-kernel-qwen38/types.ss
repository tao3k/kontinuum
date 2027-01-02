;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export Ptq1FastKernelQwen38DescriptorType
        Ptq1FastKernelQwen38ProofScopeType)

(define-type (Ptq1FastKernelQwen38DescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'ptq1-fast-kernel-qwen38)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type Ptq1FastKernelQwen38ProofScopeType
  (.cc (Record descriptor: [Ptq1FastKernelQwen38DescriptorType])
       identity: 'ptq1-fast-kernel-qwen38/scope
       sealed: #t))
