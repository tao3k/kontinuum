;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type String Symbol List Record))
(export AsyncMetalDescriptorType
        AsyncMetalProofScopeType)

(define-type AsyncMetalDescriptorType
  (.cc (Record model-id: [Symbol]
               spec-file: [String]
               adversarial-file: [String]
               invariants: [(List Symbol)])
       sealed: #t))

(define-type AsyncMetalProofScopeType
  (.cc (Record descriptor: [AsyncMetalDescriptorType])
       identity: 'async-metal-pipeline/scope
       sealed: #t))
