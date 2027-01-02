;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Types`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Types
        (import: "types.ss")
        (import: "objects.ss"))

(.def Types
  identity: 'types
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.dtype-registry
          kontinuum.cap.clos-open-dtype-hierarchy
          kontinuum.cap.still-slab-memory-layout
          kontinuum.cap.tensor-views)
  core:
  (.o admissions: (.o)
      scope-contract: StdTypesScopeType
      exports:
      (.o prototypes: (.o dtype-registry: impl.DTypeRegistry.
                          dtype-proto: impl.DTypeProto.
                          float-dtype-proto: impl.FloatDTypeProto.
                          quant-dtype-proto: impl.QuantDTypeProto.
                          integer-dtype-proto: impl.IntegerDTypeProto.
                          tensor-view-ops: impl.TensorViewOps.)
          types: (.o dtype-symbol: DTypeSymbol
                     numeric-precision-symbol: NumericPrecisionSymbol
                     tensor-view: TensorViewType
                     byte-span: ByteSpanType
                     range-slice: RangeSliceType)
          generics: (.o dtype-proto-block-geometry: impl.dtype-proto-block-geometry
                        dtype-proto-bytes-for-elems: impl.dtype-proto-bytes-for-elems
                        dtype-proto-quantized?: impl.dtype-proto-quantized?
                        dtype-proto-zero-ulp-compatible?: impl.dtype-proto-zero-ulp-compatible?)
          slab-geometry: (.o pad-words-for-cacheline: impl.slab-pad-words-for-cacheline
                             stride-words-for-fields: impl.slab-stride-words-for-fields
                             unboxed-mask: impl.slab-unboxed-mask
                             seqlock-next-even: impl.slab-seqlock-next-even
                             cell-aligned-byte-addr: impl.slab-cell-aligned-byte-addr
                             in-still-slab-slots: impl.in-still-slab-slots)
          register-dtype-proto!: impl.register-dtype-proto!
          dtype-symbol->proto: impl.dtype-symbol->proto
          dtype-lookup: impl.dtype-lookup
          dtype-known?: impl.dtype-known?
          dtype-block-elems: impl.dtype-block-elems
          dtype-block-bytes: impl.dtype-block-bytes
          dtype-bytes-for-elems: impl.dtype-bytes-for-elems
          dtype-bits-per-weight: impl.dtype-bits-per-weight))
  features: (.o))
