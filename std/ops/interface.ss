;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Ops`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Ops)

(.def Ops
  identity: 'ops
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.hash-ops
          kontinuum.cap.tensor-ops
          kontinuum.cap.unboxed-fusion-macros
          kontinuum.cap.clos-multidispatch-ops
          kontinuum.cap.srfi-control-escape)
  core:
  (.o admissions: (.o)
      scope-contract: StdOpsScopeType
      exports:
      (.o prototypes: (.o hash-ops: impl.HashOps.
                          tensor-ops: impl.TensorOps.
                          tensor-op-proto: impl.TensorOpProto.
                          dot-op: impl.DotOp.
                          axpy-op: impl.AxpyOp.
                          rmsnorm-op: impl.RmsNormOp.
                          swiglu-op: impl.SwiGluOp.
                          softmax-op: impl.SoftmaxOp.
                          matvec-op: impl.MatVecOp.)
          generics: (.o tensor-op-flops: impl.tensor-op-flops
                        tensor-op-apply: impl.tensor-op-apply)))
  features: (.o))
