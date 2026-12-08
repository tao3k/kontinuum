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

(import (only-in :clan/poo/object object?)
        (only-in :clan/poo/type define-type Type. Or Exactly))

(export DTypeSymbol
        NumericPrecisionSymbol
        (struct-out dtype-spec)
        (struct-out tensor-view)
        (struct-out byte-span)
        (struct-out range-slice)
        make-valid-byte-span
        byte-span-valid?
        make-valid-range-slice
        range-slice-len
        range-slices-disjoint?
        tensor-view-numel
        tensor-view-valid?
        TensorViewType
        ByteSpanType
        RangeSliceType
        StdTypesScopeType)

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

;; Contiguous half-open work slice `[lo, hi)` for True-SMP parallel partitioning.
(defstruct range-slice
  ((lo :- :fixnum)
   (hi :- :fixnum))
  final: #t)

(def (byte-span-valid? (sp : byte-span) (buf-len : :fixnum)) => :boolean
  (using (s sp :- byte-span)
    (and (fx>= s.offset 0)
         (fx>= s.len 0)
         (fx<= s.offset buf-len)
         (fx<= s.len (fx- buf-len s.offset)))))

(def (make-valid-byte-span (offset : :fixnum) (len : :fixnum) (buf-len : :fixnum))
  (let ((sp (make-byte-span offset len)))
    (if (byte-span-valid? sp buf-len) sp #f)))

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
    (and (fx>= v.offset 0)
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

(define-type (StdTypesScopeType @ Type.)
  identity: 'std/types-scope
  .element?: (lambda (x) (object? x)))
