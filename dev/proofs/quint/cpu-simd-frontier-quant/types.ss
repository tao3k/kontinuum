;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export CpuSimdFrontierQuantDescriptorType
        CpuSimdFrontierQuantProofScopeType)

(define-type (CpuSimdFrontierQuantDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'cpu-simd-frontier-quant)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type CpuSimdFrontierQuantProofScopeType
  (.cc (Record descriptor: [CpuSimdFrontierQuantDescriptorType])
       identity: 'cpu-simd-frontier-quant/scope
       sealed: #t))
