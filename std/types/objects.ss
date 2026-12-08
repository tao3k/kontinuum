;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical DType & Tensor/Span POO Registry (`std/types/objects.ss`, ADR-0187).
;;; Single source of truth for quantization block geometry, wire IDs, and tensor
;;; byte-footprint calculations across the entire Kontinuum stack (ZERO FFI).

(import (only-in :clan/poo/object .def)
        "types.ss")

(export dtype-lookup
        dtype-known?
        dtype-block-elems
        dtype-block-bytes
        dtype-bytes-for-elems
        dtype-bits-per-weight
        dtype-all-specs
        DTypeRegistry.
        TensorViewOps.)

(def +dtype-spec-table+
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (sp) (hash-put! ht (dtype-spec-name sp) sp))
      (list
        (make-dtype-spec 'f32      0   1   4 32.0    #f)
        (make-dtype-spec 'f16      1   1   2 16.0    #f)
        (make-dtype-spec 'bf16    30   1   2 16.0    #f)
        (make-dtype-spec 'fp8_e4m3 38  1   1  8.0    #t)
        (make-dtype-spec 'mxfp4   39  32  17  4.25   #t)
        (make-dtype-spec 'q8_0     8  32  34  8.5    #t)
        (make-dtype-spec 'q4_0     2  32  18  4.5    #t)
        (make-dtype-spec 'q4_k    12 256 144  4.5    #t)
        (make-dtype-spec 'q5_k    13 256 176  5.5    #t)
        (make-dtype-spec 'q6_k    14 256 210  6.5625 #t)
        (make-dtype-spec 'iq4_xs  23 256 136  4.25   #t)
        (make-dtype-spec 'ptq1_0  40 128  28  1.75   #t)
        (make-dtype-spec 'i32     26   1   4 32.0    #f)
        (make-dtype-spec 'u32     27   1   4 32.0    #f)
        (make-dtype-spec 'u64     28   1   8 64.0    #f)
        (make-dtype-spec 'u8      29   1   1  8.0    #f)))
    ht))

(def (dtype-lookup (sym : :symbol))
  (hash-get +dtype-spec-table+ sym))

(def (dtype-known? (sym : :symbol)) => :boolean
  (if (hash-get +dtype-spec-table+ sym) #t #f))

(def (dtype-block-elems (sym : :symbol)) => :fixnum
  (let ((sp (hash-get +dtype-spec-table+ sym)))
    (if sp (dtype-spec-block-elems sp)
      (error "unknown dtype symbol" sym))))

(def (dtype-block-bytes (sym : :symbol)) => :fixnum
  (let ((sp (hash-get +dtype-spec-table+ sym)))
    (if sp (dtype-spec-block-bytes sp)
      (error "unknown dtype symbol" sym))))

(def (dtype-bits-per-weight (sym : :symbol)) => :flonum
  (let ((sp (hash-get +dtype-spec-table+ sym)))
    (if sp (dtype-spec-bits-per-weight sp)
      (error "unknown dtype symbol" sym))))

;; Exact byte footprint for `n-elems` packed elements of `dtype` (ceiling-rounded blocks).
(def (dtype-bytes-for-elems (sym : :symbol) (n-elems : :fixnum)) => :fixnum
  (if (fx<= n-elems 0)
    0
    (let ((sp (hash-get +dtype-spec-table+ sym)))
      (unless sp (error "unknown dtype symbol" sym))
      (let* ((be (dtype-spec-block-elems sp))
             (bb (dtype-spec-block-bytes sp))
             (nb (fxquotient (fx+ n-elems (fx- be 1)) be)))
        (fx* nb bb)))))

(def (dtype-all-specs) => :list
  (hash-values +dtype-spec-table+))

;; Aliases prevent POO slot self-shadowing recursion.
(def %dt-lookup dtype-lookup)
(def %dt-known? dtype-known?)
(def %dt-block-elems dtype-block-elems)
(def %dt-block-bytes dtype-block-bytes)
(def %dt-bytes-for-elems dtype-bytes-for-elems)
(def %dt-bits-per-weight dtype-bits-per-weight)
(def %dt-all-specs dtype-all-specs)

(.def DTypeRegistry.
  lookup: %dt-lookup
  known?: %dt-known?
  block-elems: %dt-block-elems
  block-bytes: %dt-block-bytes
  bytes-for-elems: %dt-bytes-for-elems
  bits-per-weight: %dt-bits-per-weight
  all-specs: %dt-all-specs)

(def %tv-make make-tensor-view)
(def %tv-numel tensor-view-numel)
(def %tv-valid? tensor-view-valid?)
(def %bs-make make-valid-byte-span)
(def %bs-valid? byte-span-valid?)
(def %rs-make make-valid-range-slice)
(def %rs-len range-slice-len)
(def %rs-disjoint? range-slices-disjoint?)

(.def TensorViewOps.
  make-view: %tv-make
  numel: %tv-numel
  valid?: %tv-valid?
  make-byte-span: %bs-make
  byte-span-valid?: %bs-valid?
  make-range-slice: %rs-make
  range-slice-len: %rs-len
  range-slices-disjoint?: %rs-disjoint?)
