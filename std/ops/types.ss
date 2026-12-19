;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `Record` + `Function.` Algebraic Contracts & Scope Type for
;;; `Std.Ops` (`std/ops/types.ss`, ZERO unsafe `Any`).

(import (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bytes Bool Unit List Pair Or)
        (only-in :clan/poo/number Integer Real)
        :tao3k/kontinuum/std/types/types
        :tao3k/kontinuum/std/contracts/types
        "transform-algebra.ss")

(export F32VectorType
        AlgebraicTransformChainType
        TransformChainContract
        TensorDimSpecType
        TensorOpArgsType
        TensorOpResultType
        TensorOpRecord
        StdOpsScopeType)

(define-type (F32VectorType @ Type.)
  identity: 'std/f32vector
  .element?: f32vector?)

(define-type (AlgebraicTransformChainType @ Type.)
  identity: 'std/algebraic-transform-chain
  .element?: algebraic-transform-chain?)

(define-type TransformChainContract
  (.cc (Record transforms: [AlgebraicTransformChainType]
               transform-flops-per-elem: [NonNegativeInt])
       identity: 'std/transform-chain-contract))

(define-type TensorDimSpecType
  (Or PositiveInt (Pair PositiveInt PositiveInt)))

(define-type TensorOpArgsType
  (List (Or F32VectorType Real Integer)))

(define-type TensorOpResultType
  (Or F32VectorType Real Unit))

;; Composable open Record contract satisfied by every POO tensor operator prototype.
(define-type TensorOpRecord
  (.cc (.mix (Record op-name: [Symbol])
             TransformChainContract
             EngineProtocolContract)
       identity: 'std/tensor-op-record))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Ops`.
(define-type StdOpsScopeType
  (.cc (Record prototypes:
               [(.cc (Record hash-ops: [AlgorithmContract]
                             tensor-ops: [EngineProtocolContract]
                             transform-chain-mixin: [TransformChainContract]
                             tensor-op-proto: [TensorOpRecord]
                             dot-op: [TensorOpRecord]
                             axpy-op: [TensorOpRecord]
                             rmsnorm-op: [TensorOpRecord]
                             swiglu-op: [TensorOpRecord]
                             softmax-op: [TensorOpRecord]
                             matvec-op: [TensorOpRecord]
                             fused-transform-op: [TensorOpRecord]
                             byte-codec-ops: [EngineProtocolContract]
                             utf8-codec-ops: [EngineProtocolContract]
                             hex-codec-ops: [EngineProtocolContract]
                             byte-level-codec-ops: [EngineProtocolContract]
                             still-index-ops: [EngineProtocolContract]
                             binary-min-heap-ops: [EngineProtocolContract]
                             binary-cursor-ops: [EngineProtocolContract]
                             big-endian-cursor-ops: [EngineProtocolContract]
                             gguf-cursor-ops: [EngineProtocolContract]
                             float-parity-ops: [EngineProtocolContract]
                             gpu-tape-ops: [EngineProtocolContract])
                     sealed: #t)]
               generics:
               [(.cc (Record tensor-op-flops: [(.cc Function. inputs: [TensorOpRecord TensorDimSpecType] outputs: [NonNegativeInt])]
                             tensor-op-apply: [(.cc Function. inputs: [TensorOpRecord DTypeProtoRecord TensorOpArgsType] outputs: [TensorOpResultType])]
                             codec-encode: [(.cc Function. inputs: [EngineProtocolContract (Or String Bytes)] outputs: [(Or String Bytes)])]
                             codec-decode: [(.cc Function. inputs: [EngineProtocolContract (Or String Bytes)] outputs: [(Or String Bytes)])]
                             codec-hash: [(.cc Function. inputs: [EngineProtocolContract Bytes NonNegativeInt NonNegativeInt] outputs: [NonNegativeInt])]
                             cursor-read-u16: [(.cc Function. inputs: [EngineProtocolContract Bytes NonNegativeInt] outputs: [Integer])]
                             cursor-read-u32: [(.cc Function. inputs: [EngineProtocolContract Bytes NonNegativeInt] outputs: [Integer])]
                             cursor-read-u64: [(.cc Function. inputs: [EngineProtocolContract Bytes NonNegativeInt] outputs: [Integer])]
                             cursor-read-f32: [(.cc Function. inputs: [EngineProtocolContract Bytes NonNegativeInt] outputs: [Real])]
                             cursor-skip: [(.cc Function. inputs: [EngineProtocolContract Bytes NonNegativeInt NonNegativeInt Integer] outputs: [NonNegativeInt])]
                             parity-equal?: [(.cc Function. inputs: [EngineProtocolContract F32VectorType F32VectorType NonNegativeInt] outputs: [Bool])]
                             tape-pack-dispatch!: [(.cc Function. inputs: [EngineProtocolContract Bytes NonNegativeInt NonNegativeInt NonNegativeInt NonNegativeInt NonNegativeInt NonNegativeInt NonNegativeInt NonNegativeInt NonNegativeInt (List (List Integer)) (List (Pair NonNegativeInt (Or Bytes Integer)))] outputs: [Unit])])
                     sealed: #t)])
       identity: 'std/ops-scope
       sealed: #t))
