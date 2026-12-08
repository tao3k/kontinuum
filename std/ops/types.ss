;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `Record` + `Function.` Contracts & Scope Type for `Std.Ops`
;;; (`std/ops/types.ss`).

(import (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type define-type Record Function. Object Symbol Any)
        (only-in :clan/poo/number Integer)
        "../contracts/types.ss")

(export TensorOpRecord
        StdOpsScopeType)

;; Open Record contract satisfied by every POO tensor operator prototype.
(define-type TensorOpRecord
  (.cc (.mix (Record op-name: [Symbol])
             EngineProtocolContract)
       identity: 'std/tensor-op-record))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Ops`.
(define-type StdOpsScopeType
  (.cc (Record prototypes:
               [(.cc (Record hash-ops: [AlgorithmContract]
                             tensor-ops: [EngineProtocolContract]
                             tensor-op-proto: [TensorOpRecord]
                             dot-op: [TensorOpRecord]
                             axpy-op: [TensorOpRecord]
                             rmsnorm-op: [TensorOpRecord]
                             swiglu-op: [TensorOpRecord]
                             softmax-op: [TensorOpRecord]
                             matvec-op: [TensorOpRecord])
                     sealed: #t)]
               generics:
               [(.cc (Record tensor-op-flops: [(.cc Function. inputs: [TensorOpRecord Any] outputs: [Integer])]
                             tensor-op-apply: [(.cc Function. inputs: [TensorOpRecord Object Any] outputs: [Any])])
                     sealed: #t)])
       identity: 'std/ops-scope
       sealed: #t))
