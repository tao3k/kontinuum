;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Single-Source-of-Truth Types (`std/types/types.ss`, ADR-0187).
;;;
;;; Zero-FFI pure Gerbil/Gambit Scheme + POO type definitions shared across
;;; `std/contracts`, `std/ops`, `std/algorithms`, `compiler/`, `runtime/`,
;;; `kernel/`, and `server/`:
;;;   - Canonical DType & Quantization format descriptors (`dtype-spec`)
;;;   - Zero-copy strided tensor views (`tensor-view`)
;;;   - Overflow-safe byte spans (`byte-span`) & disjoint index ranges (`range-slice`)
;;;   - Reusable POO type predicates (`DTypeSymbol`, `TensorViewType`, `ByteSpanType`, `RangeSliceType`)
;;; Synchronized with:
;;;   - `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`
;;;   - `docs/50-59-decisions/51.01-pure-scheme-poo-and-tile-ir-foundation-decisions.org`

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :std/iter Iterator? is-Iterator?)
        (only-in :clan/poo/object .cc .def .@ force-object object?)
        (only-in :clan/poo/type define-type Type Type. Record Function. Object Symbol Bool Or OrFalse Pair Exactly)
        (only-in :clan/poo/number Integer Real)
        (only-in "still-slab.ss" StillSlabIface? is-StillSlabIface?))

(export DTypeSymbol
        NumericPrecisionSymbol
        dtype-symbol-known?
        numeric-precision-symbol-known?
        (struct-out dtype-spec)
        (struct-out tensor-view)
        (struct-out byte-span)
        (struct-out range-slice)
        make-valid-byte-span
        byte-span-valid?
        make-valid-range-slice
        range-slice-valid?
        range-slice-contains?
        range-slice-len
        range-slices-disjoint?
        tensor-view-numel
        tensor-view-valid?
        DTypeSpecType
        TensorViewType
        ByteSpanType
        RangeSliceType
        StillSlabIfaceType
        IteratorType
        DTypeBlockGeometryType
        DTypeProtoRecord
        StdTypesScopeType
        StdTypesContract.
        std-types-sealed?)

(def +dtype-symbol-lut+
  (hash-eq (f32      #t) (f16      #t) (bf16     #t) (fp8_e4m3 #t)
           (mxfp4    #t) (q8_0     #t) (q4_0     #t) (q4_k     #t)
           (q5_k     #t) (q6_k     #t) (iq4_xs   #t) (ptq1_0   #t)
           (i32      #t) (u32      #t) (u64      #t) (u8       #t)))

(def +numeric-precision-lut+
  (hash-eq (fp32-zero-ulp       #t)
           (fp64-exact          #t)
           (fp16-high-throughput #t)))

(def (dtype-symbol-known? sym) => :boolean
  (and (symbol? sym) (hash-key? +dtype-symbol-lut+ sym)))

(def (numeric-precision-symbol-known? sym) => :boolean
  (and (symbol? sym) (hash-key? +numeric-precision-lut+ sym)))

(define-type DTypeSymbol
  (Or (Exactly 'f32)
      (Exactly 'f16)
      (Exactly 'bf16)
      (Exactly 'fp8_e4m3)
      (Exactly 'mxfp4)
      (Exactly 'q8_0)
      (Exactly 'q4_0)
      (Exactly 'q4_k)
      (Exactly 'q5_k)
      (Exactly 'q6_k)
      (Exactly 'iq4_xs)
      (Exactly 'ptq1_0)
      (Exactly 'i32)
      (Exactly 'u32)
      (Exactly 'u64)
      (Exactly 'u8)))

(define-type NumericPrecisionSymbol
  (Or (Exactly 'fp32-zero-ulp)
      (Exactly 'fp64-exact)
      (Exactly 'fp16-high-throughput)))

;; Canonical quantization / numeric format physical layout descriptor.
(defstruct dtype-spec
  ((name            :- :symbol)
   (ggml-wire-id    :- :fixnum)
   (block-elems     :- :fixnum)
   (block-bytes     :- :fixnum)
   (bits-per-weight :- :flonum)
   (quantized?      :- :boolean))
  final: #t)

;; Zero-copy strided view over a backing typed vector (`f32vector`, `u8vector`, etc.).
(defstruct tensor-view
  ((data    :- :t)
   (dtype   :- :symbol)
   (offset  :- :fixnum)
   (rows    :- :fixnum)
   (cols    :- :fixnum)
   (stride  :- :fixnum))
  final: #t)

;; Overflow-safe byte slice `(offset, len)` within a backing `u8vector`.
(defstruct byte-span
  ((offset :- :fixnum)
   (len    :- :fixnum))
  final: #t)

;; Contiguous half-open work slice `[lo, hi)` for Actor-Fanout parallel partitioning.
(defstruct range-slice
  ((lo :- :fixnum)
   (hi :- :fixnum))
  final: #t)

(def (byte-span-valid? (sp : byte-span) (buf-len : :fixnum)) => :boolean
  (using (s sp :- byte-span)
    (and (fx>= buf-len 0)
         (fx>= s.offset 0)
         (fx>= s.len 0)
         (fx<= s.offset buf-len)
         (fx<= s.len (fx- buf-len s.offset)))))

(def (make-valid-byte-span (offset : :fixnum) (len : :fixnum) (buf-len : :fixnum))
  (if (and (fx>= buf-len 0) (fx>= offset 0) (fx>= len 0)
           (fx<= offset buf-len) (fx<= len (fx- buf-len offset)))
    (make-byte-span offset len)
    #f))

(def (range-slice-valid? (rs : range-slice)) => :boolean
  (using (r rs :- range-slice)
    (and (fx>= r.lo 0) (fx<= r.lo r.hi))))

(def (range-slice-contains? (rs : range-slice) (idx : :fixnum)) => :boolean
  (using (r rs :- range-slice)
    (and (fx>= idx r.lo) (fx< idx r.hi))))

(def (range-slice-len (rs : range-slice)) => :fixnum
  (using (r rs :- range-slice)
    (if (fx> r.hi r.lo) (fx- r.hi r.lo) 0)))

(def (make-valid-range-slice (lo : :fixnum) (hi : :fixnum))
  (if (and (fx>= lo 0) (fx<= lo hi))
    (make-range-slice lo hi)
    #f))

(def (range-slices-disjoint? (a : range-slice) (b : range-slice)) => :boolean
  (using ((ra a :- range-slice)
          (rb b :- range-slice))
    (or (fx<= ra.hi rb.lo) (fx<= rb.hi ra.lo))))

(def (tensor-view-numel (tv : tensor-view)) => :fixnum
  (using (v tv :- tensor-view)
    (fx* (fxmax 0 v.rows) (fxmax 0 v.cols))))

(def (tensor-view-valid? (tv : tensor-view) (backing-len : :fixnum)) => :boolean
  (using (v tv :- tensor-view)
    (and (fx>= backing-len 0)
         (fx>= v.offset 0)
         (fx>= v.rows 0)
         (fx>= v.cols 0)
         (fx>= v.stride v.cols)
         (if (fx= v.rows 0)
           (fx<= v.offset backing-len)
           (<= (+ v.offset (* (- v.rows 1) v.stride) v.cols) backing-len)))))

(define-type (TensorViewType @ Type.)
  identity: 'std/tensor-view
  .element?: tensor-view?)

(define-type (ByteSpanType @ Type.)
  identity: 'std/byte-span
  .element?: byte-span?)

(define-type (RangeSliceType @ Type.)
  identity: 'std/range-slice
  .element?: range-slice?)

(define-type (DTypeSpecType @ Type.)
  identity: 'std/dtype-spec
  .element?: dtype-spec?)

(define-type (StillSlabIfaceType @ Type.)
  identity: 'std/still-slab-iface
  .element?: (lambda (x) (or (StillSlabIface? x) (is-StillSlabIface? x))))

(define-type (IteratorType @ Type.)
  identity: 'std/iterator
  .element?: (lambda (x) (or (Iterator? x) (is-Iterator? x))))

(define-type DTypeBlockGeometryType
  (Pair Integer Integer))

;; Open structural `Record` contract satisfied by every `DTypeProto.` prototype.
(define-type DTypeProtoRecord
  (.cc (Record dtype-name: [Symbol]
               ggml-wire-id: [Integer]
               block-elems: [Integer]
               block-bytes: [Integer]
               bits-per-weight: [Real]
               quantized?: [Bool])
       identity: 'std/dtype-proto-record))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Types`.
(define-type StdTypesScopeType
  (.cc (Record prototypes:
               [(.cc (Record dtype-registry: [Object]
                             dtype-proto: [DTypeProtoRecord]
                             float-dtype-proto: [DTypeProtoRecord]
                             quant-dtype-proto: [DTypeProtoRecord]
                             integer-dtype-proto: [DTypeProtoRecord]
                             tensor-view-ops: [Object])
                     sealed: #t)]
               types:
               [(.cc (Record dtype-symbol: [Type]
                             numeric-precision-symbol: [Type]
                             tensor-view: [Type]
                             byte-span: [Type]
                             range-slice: [Type])
                     sealed: #t)]
               generics:
               [(.cc (Record dtype-proto-block-geometry: [(.cc Function. inputs: [DTypeProtoRecord] outputs: [DTypeBlockGeometryType])]
                             dtype-proto-bytes-for-elems: [(.cc Function. inputs: [DTypeProtoRecord Integer] outputs: [Integer])]
                             dtype-proto-quantized?: [(.cc Function. inputs: [DTypeProtoRecord] outputs: [Bool])]
                             dtype-proto-zero-ulp-compatible?: [(.cc Function. inputs: [DTypeProtoRecord DTypeProtoRecord] outputs: [Bool])])
                     sealed: #t)]
               slab-geometry:
               [(.cc (Record pad-words-for-cacheline: [(.cc Function. inputs: [Integer] optional: [Integer] outputs: [Integer])]
                             stride-words-for-fields: [(.cc Function. inputs: [Integer] optional: [Integer] outputs: [Integer])]
                             unboxed-mask: [(.cc Function. inputs: [Integer] outputs: [Integer])]
                             seqlock-next-even: [(.cc Function. inputs: [Integer] outputs: [Integer])]
                             cell-aligned-byte-addr: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [Integer])]
                             in-still-slab-slots: [(.cc Function. inputs: [StillSlabIfaceType] outputs: [IteratorType])])
                     sealed: #t)]
               register-dtype-proto!: [(.cc Function. inputs: [DTypeProtoRecord] outputs: [DTypeProtoRecord])]
               dtype-symbol->proto: [(.cc Function. inputs: [Symbol] outputs: [(OrFalse DTypeProtoRecord)])]
               dtype-lookup: [(.cc Function. inputs: [Symbol] outputs: [(OrFalse DTypeSpecType)])]
               dtype-known?: [(.cc Function. inputs: [Symbol] outputs: [Bool])]
               dtype-block-elems: [(.cc Function. inputs: [Symbol] outputs: [Integer])]
               dtype-block-bytes: [(.cc Function. inputs: [Symbol] outputs: [Integer])]
               dtype-bytes-for-elems: [(.cc Function. inputs: [Symbol Integer] outputs: [Integer])]
               dtype-bits-per-weight: [(.cc Function. inputs: [Symbol] outputs: [Real])])
       identity: 'std/types-scope
       sealed: #t))

;; Eagerly sealed POO contract facade (`p8` multicore safe, zero lazy init race).
(.def (StdTypesContract. self)
  contract-version:        'std-types-contract
  dtype-symbol-count:      16
  numeric-precision-count: 3
  overflow-safe-spans?:    #t
  zero-ffi?:               #t)

(for-each force-object
          (list DTypeSymbol NumericPrecisionSymbol
                TensorViewType ByteSpanType RangeSliceType DTypeSpecType
                StillSlabIfaceType IteratorType DTypeBlockGeometryType
                DTypeProtoRecord StdTypesScopeType StdTypesContract.))

(def (std-types-sealed?) => :boolean
  (and (eq? (.@ StdTypesContract. contract-version) 'std-types-contract)
       (fx= (.@ StdTypesContract. dtype-symbol-count) (hash-length +dtype-symbol-lut+))
       (fx= (.@ StdTypesContract. numeric-precision-count) (hash-length +numeric-precision-lut+))
       (eq? (.@ StdTypesContract. overflow-safe-spans?) #t)
       (eq? (.@ StdTypesContract. zero-ffi?) #t)))
