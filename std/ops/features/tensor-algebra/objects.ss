;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        (prefix-in "../../tensor-ops.ss" t.))

(export StdOpCatalog. std-ops-classify-module std-ops-tensor-algebra-feature EnableStdOpsTensorAlgebra)

;; Canonical Tier-1 operator specification catalog (`MultiBackendTopologyAndOpCatalogLaw.lean`).
(.def (StdOpCatalog. self)
  layer: 'std-ops-tier1-pure
  domains: '(tensor-algebra binary-codec concurrency-primitives)
  tensor-algebra-modules: '(fusion-syntax transform-algebra tensor-ops simd-kernels)
  binary-codec-modules:   '(hash-ops noncrypto-hash-ops byte-codec-ops binary-cursor-ops)
  concurrency-modules:    '(clock completion-gate atomic-cell-ops control-ops event-latch-ops runtime-paths)
  canonical-ops:
    (.o dot:             t.DotOp.
        axpy:            t.AxpyOp.
        rms-norm:        t.RmsNormOp.
        swiglu:          t.SwiGluOp.
        softmax:         t.SoftmaxOp.
        matvec:          t.MatVecOp.
        fused-transform: t.FusedTransformOp.))

(def (std-ops-classify-module (mod-sym : :symbol)) => :symbol
  (case mod-sym
    ((fusion-syntax transform-algebra tensor-ops simd-kernels) 'tensor-algebra)
    ((hash-ops noncrypto-hash-ops byte-codec-ops binary-cursor-ops) 'binary-codec)
    ((clock completion-gate atomic-cell-ops control-ops event-latch-ops runtime-paths) 'concurrency-primitives)
    (else 'unknown)))

(.def std-ops-tensor-algebra-feature
  feature: 'std-ops-tensor-algebra
  implementation: 'tier1-pure-tensor-algebra-and-fusion-oracle
  (StdOpCatalog. := StdOpCatalog.)
  (classify-module := std-ops-classify-module)
  (TensorOps. := t.TensorOps.)
  (TensorOpProto. := t.TensorOpProto.)
  (DotOp. := t.DotOp.)
  (AxpyOp. := t.AxpyOp.)
  (RmsNormOp. := t.RmsNormOp.)
  (SwiGluOp. := t.SwiGluOp.)
  (SoftmaxOp. := t.SoftmaxOp.)
  (MatVecOp. := t.MatVecOp.)
  (FusedTransformOp. := t.FusedTransformOp.))

(def (EnableStdOpsTensorAlgebra (inherited :~ object?))
  (.o (:: self inherited)
      (tensor-algebra := std-ops-tensor-algebra-feature)))
