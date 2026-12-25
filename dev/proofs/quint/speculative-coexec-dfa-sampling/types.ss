;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export SpeculativeCoexecDfaSamplingDescriptorType
        SpeculativeCoexecDfaSamplingProofScopeType)

(define-type (SpeculativeCoexecDfaSamplingDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'speculative-coexec-dfa-sampling)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type SpeculativeCoexecDfaSamplingProofScopeType
  (.cc (Record descriptor: [SpeculativeCoexecDfaSamplingDescriptorType])
       identity: 'speculative-coexec-dfa-sampling/scope
       sealed: #t))
