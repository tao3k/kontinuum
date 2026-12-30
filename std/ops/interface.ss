;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Ops`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Ops
        (import: "types.ss")
        (import: "objects.ss"))

(.def Ops
  identity: 'ops
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.hash-ops
          kontinuum.cap.tensor-ops
          kontinuum.cap.unboxed-fusion-macros
          kontinuum.cap.algebraic-transform-oracle
          kontinuum.cap.clos-multidispatch-ops
          kontinuum.cap.srfi-control-escape
          kontinuum.cap.byte-codec-ops
          kontinuum.cap.binary-cursor-ops)
  core:
  (.o admissions: (.o)
      scope-contract: StdOpsScopeType
      exports:
      (.o prototypes: (.o op-catalog: impl.StdOpCatalog.
                          hash-ops: impl.HashOps.
                          tensor-ops: impl.TensorOps.
                          transform-chain-mixin: impl.TransformChainMixin.
                          tensor-op-proto: impl.TensorOpProto.
                          dot-op: impl.DotOp.
                          axpy-op: impl.AxpyOp.
                          rmsnorm-op: impl.RmsNormOp.
                          swiglu-op: impl.SwiGluOp.
                          softmax-op: impl.SoftmaxOp.
                          matvec-op: impl.MatVecOp.
                          fused-transform-op: impl.FusedTransformOp.
                          byte-codec-ops: impl.ByteCodecOps.
                          utf8-codec-ops: impl.Utf8CodecOps.
                          hex-codec-ops: impl.HexCodecOps.
                          byte-level-codec-ops: impl.ByteLevelCodecOps.
                          still-index-ops: impl.StillIndexOps.
                          binary-min-heap-ops: impl.BinaryMinHeapOps.
                          binary-cursor-ops: impl.BinaryCursorOps.
                          big-endian-cursor-ops: impl.BigEndianCursorOps.
                          gguf-cursor-ops: impl.GgufCursorOps.
                          float-parity-ops: impl.FloatParityOps.
                          gpu-tape-ops: impl.GpuTapeOps.)
          generics: (.o tensor-op-flops: impl.tensor-op-flops
                        tensor-op-apply: impl.tensor-op-apply
                        codec-encode: impl.codec-encode
                        codec-decode: impl.codec-decode
                        codec-hash: impl.codec-hash
                        cursor-read-u16: impl.cursor-read-u16
                        cursor-read-u32: impl.cursor-read-u32
                        cursor-read-u64: impl.cursor-read-u64
                        cursor-read-f32: impl.cursor-read-f32
                        cursor-skip: impl.cursor-skip
                        parity-equal?: impl.parity-equal?
                        tape-pack-dispatch!: impl.tape-pack-dispatch!)))
  features: '(tensor-algebra
              binary-codec
              concurrency-primitives))
