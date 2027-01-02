;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core exports aggregator for `Std.Ops` (`std/ops/objects.ss`).

(import "fusion-syntax.ss"
        "transform-algebra.ss"
        "clock.ss"
        "completion-gate.ss"
        "hash-ops.ss"
        "tensor-ops.ss"
        "byte-codec-ops.ss"
        "binary-cursor-ops.ss"
        (only-in "features/tensor-algebra/objects.ss" StdOpCatalog. std-ops-classify-module))

(export
  StdOpCatalog.
  std-ops-classify-module
  (import: "fusion-syntax.ss")
  (import: "transform-algebra.ss")
  (import: "clock.ss")
  (import: "completion-gate.ss")
  HashOps.
  TensorOps.
  TensorOpProto.
  DotOp.
  AxpyOp.
  RmsNormOp.
  SwiGluOp.
  SoftmaxOp.
  MatVecOp.
  FusedTransformOp.
  fused-matvec-rows-f32!
  fused-matvec-f32!
  tensor-op-flops tensor-op-flops$clos-generic
  tensor-op-apply tensor-op-apply$clos-generic
  ByteCodecOps.
  Utf8CodecOps.
  HexCodecOps.
  ByteLevelCodecOps.
  StillIndexOps.
  BinaryMinHeapOps.
  BinaryCursorOps.
  BigEndianCursorOps.
  GgufCursorOps.
  FloatParityOps.
  GpuTapeOps.
  codec-encode codec-decode codec-hash
  cursor-read-u16 cursor-read-u32 cursor-read-u64 cursor-read-f32
  cursor-skip parity-equal? tape-pack-dispatch!)
