;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/types/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/types/types)

(include "conformance-funflow-runner.ss")

(def %all-dtypes
  '(f32 f16 bf16 fp8_e4m3 mxfp4 q8_0 q4_0 q4_k q5_k q6_k iq4_xs ptq1_0 i32 u32 u64 u8))

(def %all-precisions
  '(fp32-zero-ulp fp64-exact fp16-high-throughput))

(.def (StdTypesCoreGeometrySafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-types-core-geometry-safety"
  source-path:          "std/types/types.ss"
  boundary-probe-id:    "std-types-core-geometry-safety:bounds"
  concurrency-probe-id: "std-types-core-geometry-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & contract slots
    (cf-assert-true! "sealed"  (std-types-sealed?))
    (cf-assert-true! "facade"  (object? StdTypesContract.))
    (cf-assert-eq!   "dt-cnt"  (.@ StdTypesContract. dtype-symbol-count) 16)
    (cf-assert-eq!   "pr-cnt"  (.@ StdTypesContract. numeric-precision-count) 3)
    (cf-assert-true! "ovf-ok"  (.@ StdTypesContract. overflow-safe-spans?))
    (cf-assert-true! "zffi"    (.@ StdTypesContract. zero-ffi?))

    ;; 2. O(1) DTypeSymbol & NumericPrecisionSymbol LUTs match POO `element?`
    (for-each
      (lambda (s)
        (cf-assert-true! (string-append "dt-lut:" (symbol->string s)) (dtype-symbol-known? s))
        (cf-assert-true! (string-append "dt-poo:" (symbol->string s)) (element? DTypeSymbol s)))
      %all-dtypes)
    (cf-assert-false! "dt-unk" (dtype-symbol-known? 'fp99))
    (cf-assert-false! "dt-str" (dtype-symbol-known? "f32"))
    (cf-assert-false! "dt-pu"  (element? DTypeSymbol 'fp99))
    (for-each
      (lambda (p)
        (cf-assert-true! (string-append "pr-lut:" (symbol->string p)) (numeric-precision-symbol-known? p))
        (cf-assert-true! (string-append "pr-poo:" (symbol->string p)) (element? NumericPrecisionSymbol p)))
      %all-precisions)
    (cf-assert-false! "pr-unk" (numeric-precision-symbol-known? 'fast-math-bogus))
    (cf-assert-false! "pr-non" (numeric-precision-symbol-known? 0))

    ;; 3. Overflow-safe byte-span boundary & fail-closed checks
    (let ((sp0 (make-valid-byte-span 0 0 0))
          (sp1 (make-valid-byte-span 4 4 8)))
      (cf-assert-true!  "sp0-ok"   (and (byte-span? sp0) (byte-span-valid? sp0 0)))
      (cf-assert-true!  "sp1-ok"   (and (byte-span? sp1) (byte-span-valid? sp1 8)))
      (cf-assert-true!  "sp-poo"   (element? ByteSpanType sp1))
      (cf-assert-false! "sp-oob"   (make-valid-byte-span 5 4 8))
      (cf-assert-false! "sp-neg-o" (make-valid-byte-span -1 2 8))
      (cf-assert-false! "sp-neg-l" (make-valid-byte-span 0 -1 8))
      (cf-assert-false! "sp-neg-b" (make-valid-byte-span 0 0 -1))
      (cf-assert-false! "sp-vnegb" (byte-span-valid? sp0 -1))
      (cf-assert-false! "sp-voob"  (byte-span-valid? (make-byte-span 6 3) 8)))

    ;; 4. Disjoint half-open range-slice boundary, length & containment checks
    (let ((r1 (make-valid-range-slice 0 4))
          (r2 (make-valid-range-slice 4 8))
          (r3 (make-valid-range-slice 3 6))
          (r-bad (make-range-slice 5 2)))
      (cf-assert-true!  "rs-ok1"   (and (range-slice? r1) (range-slice-valid? r1)))
      (cf-assert-true!  "rs-poo"   (element? RangeSliceType r1))
      (cf-assert-eq!    "rs-len1"  (range-slice-len r1) 4)
      (cf-assert-eq!    "rs-lenb"  (range-slice-len r-bad) 0)
      (cf-assert-false! "rs-bad"   (range-slice-valid? r-bad))
      (cf-assert-false! "rs-mkneg" (make-valid-range-slice -1 4))
      (cf-assert-false! "rs-mkrev" (make-valid-range-slice 5 4))
      (cf-assert-true!  "rs-in0"   (range-slice-contains? r1 0))
      (cf-assert-true!  "rs-in3"   (range-slice-contains? r1 3))
      (cf-assert-false! "rs-in4"   (range-slice-contains? r1 4))
      (cf-assert-false! "rs-in-1"  (range-slice-contains? r1 -1))
      (cf-assert-true!  "rs-disj1" (range-slices-disjoint? r1 r2))
      (cf-assert-true!  "rs-disj2" (range-slices-disjoint? r2 r1))
      (cf-assert-false! "rs-ovlp1" (range-slices-disjoint? r1 r3))
      (cf-assert-false! "rs-ovlp2" (range-slices-disjoint? r3 r1)))

    ;; 5. Strided tensor-view geometry & dtype-spec POO checks
    (let ((tv-ok  (make-tensor-view (make-f32vector 22 0.0) 'f32 2 3 4 8))
          (tv-z   (make-tensor-view (make-f32vector 4 0.0)  'f32 4 0 4 4))
          (tv-str (make-tensor-view (make-f32vector 32 0.0) 'f32 0 2 4 3))
          (tv-neg (make-tensor-view (make-f32vector 8 0.0)  'f32 -1 2 2 2))
          (ds     (make-dtype-spec 'f32 0 1 4 32.0 #f)))
      (cf-assert-eq!    "tv-nel"   (tensor-view-numel tv-ok) 12)
      (cf-assert-true!  "tv-v22"   (tensor-view-valid? tv-ok 22))
      (cf-assert-false! "tv-v21"   (tensor-view-valid? tv-ok 21))
      (cf-assert-true!  "tv-z4"    (tensor-view-valid? tv-z 4))
      (cf-assert-false! "tv-z3"    (tensor-view-valid? tv-z 3))
      (cf-assert-false! "tv-str"   (tensor-view-valid? tv-str 32))
      (cf-assert-false! "tv-neg"   (tensor-view-valid? tv-neg 8))
      (cf-assert-false! "tv-negb"  (tensor-view-valid? tv-ok -1))
      (cf-assert-true!  "tv-poo"   (element? TensorViewType tv-ok))
      (cf-assert-true!  "ds-poo"   (element? DTypeSpecType ds))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true!  "p8-sealed" (std-types-sealed?))
    (cf-assert-true!  "p8-dt"     (dtype-symbol-known? (if (fx= (fxand (fx+ wid iter) 1) 0) 'f32 'q4_k)))
    (cf-assert-true!  "p8-pr"     (numeric-precision-symbol-known? 'fp32-zero-ulp))
    (let ((r1 (make-valid-range-slice 0 8))
          (r2 (make-valid-range-slice 8 16)))
      (cf-assert-true! "p8-disj" (range-slices-disjoint? r1 r2))))

  check-state!:
  (lambda (st tag)
    (let ((dt    (cf-state-int  st "dtypeCount"))
          (pr    (cf-state-int  st "precisionCount"))
          (okc   (cf-state-int  st "validChecks"))
          (rejc  (cf-state-int  st "rejectedChecks"))
          (ovf?  (cf-state-bool st "overflowOrOverlapObserved"))
          (seal? (cf-state-bool st "typesSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":dt") dt 16)
      (cf-assert-eq!    (string-append tag ":pr") pr 3)
      (cf-assert-true!  (string-append tag ":nonneg") (and (fx>= okc 0) (fx>= rejc 0)))
      (cf-assert-false! (string-append tag ":no-ovf") ovf?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (std-types-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdTypesCoreGeometrySafetySpec. args))
