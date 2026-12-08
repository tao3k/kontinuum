;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core exports aggregator for `Std.Ops` (`std/ops/objects.ss`).

(import "fusion-syntax.ss"
        "hash-ops.ss"
        "tensor-ops.ss")

(export
  (import: "fusion-syntax.ss")
  HashOps.
  TensorOps.
  TensorOpProto.
  DotOp.
  AxpyOp.
  RmsNormOp.
  SwiGluOp.
  SoftmaxOp.
  MatVecOp.
  tensor-op-flops tensor-op-flops$clos-generic
  tensor-op-apply tensor-op-apply$clos-generic)
