;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/ops/noncrypto-hash-ops.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/ops/noncrypto-hash-ops)

(include "conformance-funflow-runner.ss")

(def (%ref-fnv64-bytes bv start end seed)
  (let lp ((i start) (h (bitwise-and seed +u64-mask+)))
    (if (fx>= i end)
      h
      (lp (fx+ i 1) (fnv64-mix-u8 h (u8vector-ref bv i))))))

(def (%ref-fnv64-str s seed)
  (let ((n (string-length s)))
    (let lp ((i 0) (h (bitwise-and seed +u64-mask+)))
      (if (fx>= i n)
        h
        (lp (fx+ i 1) (fnv64-mix-u8 h (char->integer (string-ref s i))))))))

(.def (StdOpsNoncryptoHashSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-ops-noncrypto-hash-safety"
  source-path:          "std/ops/noncrypto-hash-ops.ss"
  boundary-probe-id:    "std-ops-noncrypto-hash-safety:bounds"
  concurrency-probe-id: "std-ops-noncrypto-hash-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Fail-closed slice range predicate
    (cf-assert-true!  "rng-ok"       (fnv64-slice-range-valid? 0 4 8))
    (cf-assert-true!  "rng-empty"    (fnv64-slice-range-valid? 4 4 8))
    (cf-assert-false! "rng-neg"      (fnv64-slice-range-valid? -1 4 8))
    (cf-assert-false! "rng-inverted" (fnv64-slice-range-valid? 5 4 8))
    (cf-assert-false! "rng-oob"      (fnv64-slice-range-valid? 0 9 8))

    ;; 2. SplitMix64 & Murmur3 fmix64
    (let-values (((r next) (splitmix64-step 0))
                 ((u next2) (splitmix64-uniform-open01 0)))
      (cf-assert-eq!   "sm64-next"   next +sm64-gamma+)
      (cf-assert-eq!   "sm64-mix"    r (splitmix64-mix +sm64-gamma+))
      (cf-assert-eq!   "sm64-next2"  next2 +sm64-gamma+)
      (cf-assert-true! "sm64-open01" (and (fl> u 0.0) (fl< u 1.0)))
      (cf-assert-true! "fmix64-nz"   (> (fmix64 12345) 0)))

    ;; 3. Split-limb LE byte mixing parity + fail-closed nbytes bounds
    (let* ((val #x0102030405060708)
           (ref4 (fnv64-mix-u8 (fnv64-mix-u8 (fnv64-mix-u8 (fnv64-mix-u8 +fnv64-offset+ #x08) #x07) #x06) #x05)))
      (cf-assert-eq!   "le-0"       (fnv64-mix-le-bytes +fnv64-offset+ val 0) +fnv64-offset+)
      (cf-assert-eq!   "le-4-exact" (fnv64-mix-le-bytes +fnv64-offset+ val 4) ref4)
      (cf-assert-eq!   "le-8-int"   (fnv64-mix-int-le +fnv64-offset+ val)
                                    (fnv64-mix-le-bytes +fnv64-offset+ val 8))
      (cf-assert-true! "le-neg-err" (cf-rejects-error? (lambda () (fnv64-mix-le-bytes +fnv64-offset+ val -1))))
      (cf-assert-true! "le-9-err"   (cf-rejects-error? (lambda () (fnv64-mix-le-bytes +fnv64-offset+ val 9)))))

    ;; 4. Split-limb u8vector, string, u32vector, f32vector, int-vector & prefix-blocks parity
    (let ((bv (string->bytes "123456789abcdef0"))
          (fv (f32vector 1.0 -2.5 +nan.0))
          (uv (u32vector 1 2 3))
          (iv (vector 10 20 30))
          (tv (s32vector 1 2 3 4 5 6))
          (oh (make-u64vector 4 0)))
      (cf-assert-eq! "fnv-u8-full"  (fnv64-u8vector bv) (%ref-fnv64-bytes bv 0 16 +fnv64-offset+))
      (cf-assert-eq! "fnv-u8-sub"   (fnv64-u8vector-range bv 2 11 99) (%ref-fnv64-bytes bv 2 11 99))
      (cf-assert-eq! "fnv-u8-empty" (fnv64-u8vector-range bv 5 5 99) 99)
      (cf-assert-true! "fnv-u8-neg" (cf-rejects-error? (lambda () (fnv64-u8vector-range bv -1 4))))
      (cf-assert-true! "fnv-u8-inv" (cf-rejects-error? (lambda () (fnv64-u8vector-range bv 6 4))))
      (cf-assert-true! "fnv-u8-oob" (cf-rejects-error? (lambda () (fnv64-u8vector-range bv 0 99))))
      (cf-assert-eq! "fnv-str-emp"  (fnv64-string "" 77) 77)
      (cf-assert-eq! "fnv-str-par"  (fnv64-string "kontinuum-wave50") (%ref-fnv64-str "kontinuum-wave50" +fnv64-offset+))
      (cf-assert-eq! "fnv-mix-str"  (fnv64-mix-string 123 "abc") (%ref-fnv64-str "abc" 123))
      (cf-assert-eq! "fnv-f32-emp"  (fnv64-f32vector-seeded (f32vector) 55) 55)
      (cf-assert-true! "fnv-f32-nz" (> (fnv64-f32vector-seeded fv) 0))
      (cf-assert-true! "fnv-u32-nz" (> (fnv64-u32vector uv) 0))
      (cf-assert-true! "fnv-iv-nz"  (> (fnv64-int-vector iv) 0))
      (cf-assert-true! "fnv-ivs-nz" (> (fnv64-int-vector-salted "salt" iv) 0))
      (let-values (((la lb) (fnv64-dual-lane-128 "hello" 42 3 5)))
        (cf-assert-true! "dual-diff" (not (= la lb))))
      (cf-assert-eq! "pfx-bad-tpb"  (fnv64-prefix-blocks-s32! tv 0 6 0 7 oh 0 4) 0)
      (cf-assert-eq! "pfx-2-blks"   (fnv64-prefix-blocks-s32! tv 0 6 3 7 oh 0 4) 2)
      (cf-assert-true! "pfx-h0-nz"  (> (u64vector-ref oh 0) 0))
      (cf-assert-true! "pfx-h1-neq" (not (= (u64vector-ref oh 0) (u64vector-ref oh 1)))))

    ;; 5. Unboxed fixnum Castagnoli CRC32C exact RFC/iSCSI check value & 4-lane digest64
    (let ((bv9 (string->bytes "123456789"))
          (bv40 (make-u8vector 40 7)))
      (cf-assert-eq!   "crc32c-123456789" (crc32c-u8vector bv9) #xE3069283)
      (cf-assert-eq!   "crc32c-empty"     (crc32c-subu8vector bv9 3 3) 0)
      (cf-assert-true! "crc32c-neg-err"   (cf-rejects-error? (lambda () (crc32c-subu8vector bv9 -1 4))))
      (cf-assert-true! "crc32c-inv-err"   (cf-rejects-error? (lambda () (crc32c-subu8vector bv9 5 2))))
      (cf-assert-true! "crc32c-oob-err"   (cf-rejects-error? (lambda () (crc32c-subu8vector bv9 0 99))))
      (let ((bv9b (string->bytes "123456780"))
            (d0 (crc32c-4lane-digest64 bv9 0))
            (d9 (crc32c-4lane-digest64 bv9))
            (d9b (crc32c-4lane-digest64 (string->bytes "123456780")))
            (d40 (crc32c-4lane-digest64 bv40)))
        (cf-assert-true! "d4-distinct" (and (not (= d0 d9)) (not (= d9 d40))))
        (cf-assert-true! "d4-tail-byte" (not (= d9 d9b)))
        (cf-assert-eq!   "d4-det"      d40 (crc32c-4lane-digest64 bv40 40))
        (cf-assert-true! "d4-9b-det"   (= d9b (crc32c-4lane-digest64 bv9b))))))

  state-check!:
  (lambda (st _idx)
    (let* ((len (cf-jint  (cf-jref st "bufLen")))
           (beg (cf-jint  (cf-jref st "sliceStart")))
           (end (cf-jint  (cf-jref st "sliceEnd")))
           (nb  (cf-jint  (cf-jref st "leBytes")))
           (par (cf-jbool (cf-jref st "parityOk")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (bv  (make-u8vector len 19)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-par"       par)
      (cf-assert-true!  "st-rng-ok"    (fnv64-slice-range-valid? beg end len))
      (cf-assert-eq!    "st-fnv-par"   (fnv64-u8vector-range bv beg end +fnv64-offset+)
                                       (%ref-fnv64-bytes bv beg end +fnv64-offset+))
      (cf-assert-true!  "st-le-ok"     (>= (fnv64-mix-le-bytes +fnv64-offset+ #x11223344 nb) 0))
      (cf-assert-true!  "st-crc-ok"    (fx>= (crc32c-subu8vector bv beg end) 0))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((bv (string->bytes "123456789"))
           (s  (string-append "worker-" (number->string wid) "-" (number->string it))))
      (cf-assert-eq! "w-crc" (crc32c-u8vector bv) #xE3069283)
      (cf-assert-eq! "w-fnv" (fnv64-string s) (%ref-fnv64-str s +fnv64-offset+))
      (cf-assert-false! "w-inv" (fnv64-slice-range-valid? 7 3 9))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((len (cf-jint (cf-jref final-st "bufLen")))
           (beg (cf-jint (cf-jref final-st "sliceStart")))
           (end (cf-jint (cf-jref final-st "sliceEnd")))
           (nb  (cf-jint (cf-jref final-st "leBytes")))
           (bv  (make-u8vector len 1)))
      (cf-assert-false! "atk-rng-rej"    (fnv64-slice-range-valid? beg end len))
      (cf-assert-true!  "atk-fnv-throws" (cf-rejects-error? (lambda () (fnv64-u8vector-range bv beg end))))
      (cf-assert-true!  "atk-crc-throws" (cf-rejects-error? (lambda () (crc32c-subu8vector bv beg end))))
      (cf-assert-true!  "atk-le-throws"  (cf-rejects-error? (lambda () (fnv64-mix-le-bytes +fnv64-offset+ 1 nb)))))))

(def (main . args)
  (conformance-funflow-main! StdOpsNoncryptoHashSafetySpec. args))
