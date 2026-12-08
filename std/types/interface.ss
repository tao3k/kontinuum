;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Types` (ADR-0187).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Types)

(.def Types
  identity: 'types
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.dtype-registry
          kontinuum.cap.tensor-views)
  core:
  (.o admissions: (.o)
      scope-contract: StdTypesScopeType
      exports:
      (.o prototypes: (.o dtype-registry: impl.DTypeRegistry.
                          tensor-view-ops: impl.TensorViewOps.)
          types: (.o dtype-symbol: DTypeSymbol
                     numeric-precision-symbol: NumericPrecisionSymbol
                     tensor-view: TensorViewType
                     byte-span: ByteSpanType
                     range-slice: RangeSliceType)
          dtype-lookup: impl.dtype-lookup
          dtype-known?: impl.dtype-known?
          dtype-block-elems: impl.dtype-block-elems
          dtype-block-bytes: impl.dtype-block-bytes
          dtype-bytes-for-elems: impl.dtype-bytes-for-elems
          dtype-bits-per-weight: impl.dtype-bits-per-weight))
  features: (.o))
