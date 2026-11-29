;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type String Symbol List Record))
(export ConcurrentSpecBatchDescriptorType
        ConcurrentSpecBatchProofScopeType)

(define-type ConcurrentSpecBatchDescriptorType
  (.cc (Record model-id: [Symbol]
               spec-file: [String]
               adversarial-file: [String]
               invariants: [(List Symbol)])
       sealed: #t))

(define-type ConcurrentSpecBatchProofScopeType
  (.cc (Record descriptor: [ConcurrentSpecBatchDescriptorType])
       identity: 'concurrent-spec-batch/scope
       sealed: #t))
