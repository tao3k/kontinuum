;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based Test Suite for Immortal `still` `u8vector` Ring-Slot Slab
;;; (`std/algorithms/still-ring-slab.ss`):
;;;   1. Power-of-two capacity, 128B cache-line stride alignment & LE header codecs,
;;;   2. Wait-free SPSC slice enqueue/dequeue FIFO conservation, wrap-around & OOB fail-closed,
;;;   3. Zero-copy port read/write bounds & `StillByteRingSlab.` prototype surface.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/still-ring-slab)

(export still-ring-slab-pure-pbt-test)

(def still-ring-slab-pure-pbt-test
  (test-suite "Std.Algorithms StillByteRingSlab — Pure Alignment, FIFO Conservation & Fail-Closed Bounds PBT"

    (test-case "1. Pow2 capacity rounding, 128B cache-line stride alignment, header pad & LE codecs"
      (let* ((r-min  (still-byte-ring-create 1 4 8))
             (r-odd  (still-byte-ring-create 3 24 8))
             (r-aln  (still-byte-ring-create 4 120 0)))
        (check (still-byte-ring-slot-count r-min) => 2)
        (check (still-byte-ring-index-mask r-min) => 1)
        (check (still-byte-ring-max-payload r-min) => 8)
        (check (still-byte-ring-slot-count r-odd) => 4)
        (check (still-byte-ring-index-mask r-odd) => 3)
        (check (still-byte-ring-max-payload r-odd) => 24)
        ;; Every stride is an exact multiple of 128B and >= header + max-payload
        (check (fxmodulo (still-byte-ring-slot-stride r-odd) +ring-cacheline-bytes+) => 0)
        (check (fx>= (still-byte-ring-slot-stride r-odd) (fx+ +ring-frame-hdr-bytes+ 24)) => #t)
        ;; Exact cacheline match (120 + 8 = 128) does NOT over-pad to 256!
        (check (still-byte-ring-slot-stride r-aln) => 128)
        ;; Header offset compensation: (8 + pad) % 128 == 0, (0 + pad) == 0
        (check (fxmodulo (fx+ 8 (still-byte-ring-pad-bytes r-odd)) +ring-cacheline-bytes+) => 0)
        (check (still-byte-ring-pad-bytes r-aln) => 0)
        ;; Compile-time offset & u8/u32le/u64le slab macro round-trips
        (let ((buf (still-byte-ring-slab-bytes r-odd))
              (off (ring-slot-byte-offset (still-byte-ring-pad-bytes r-odd)
                                          (still-byte-ring-slot-stride r-odd) 1)))
          (ring-slab-u8-set! buf off 0 #xAB)
          (check (ring-slab-u8-ref buf off 0) => #xAB)
          (ring-slab-put-u32-le! buf off 4 #x12345678)
          (check (ring-slab-get-u32-le buf off 4) => #x12345678)
          (ring-slab-put-u64-le! buf off 8 #x0102030405060708)
          (check (ring-slab-get-u64-le buf off 8) => #x0102030405060708))))

    (test-case "2. Wait-free SPSC slice enqueue/dequeue FIFO conservation, wrap-around & bounds"
      (let* ((r   (still-byte-ring-create 2 16 8))
             (s1  (u8vector 10 20 30 40))
             (s2  (u8vector 50 60 70))
             (big (make-u8vector 20 9))
             (dst (make-u8vector 16 0)))
        (check (still-byte-ring-depth r) => 0)
        (check (still-byte-ring-free-slots r) => 2)
        ;; Empty dequeue fails closed
        (let-values (((ok len fl) (still-byte-ring-try-dequeue-slice! r dst 0)))
          (check ok => #f)
          (check len => 0)
          (check fl => 0))
        ;; Invalid slice lengths/offsets fail closed without mutating depth
        (check (still-byte-ring-try-enqueue-slice! r s1 0 -1 0) => #f)
        (check (still-byte-ring-try-enqueue-slice! r big 0 17 0) => #f)
        (check (still-byte-ring-try-enqueue-slice! r s1 -1 2 0) => #f)
        (check (still-byte-ring-try-enqueue-slice! r s1 2 3 0) => #f)
        (check (still-byte-ring-depth r) => 0)
        ;; Enqueue to capacity (2), third enqueue rejected fail-closed!
        (check (still-byte-ring-try-enqueue-slice! r s1 0 4 77) => #t)
        (check (still-byte-ring-try-enqueue-slice! r s2 0 3 88) => #t)
        (check (still-byte-ring-depth r) => 2)
        (check (still-byte-ring-free-slots r) => 0)
        (check (still-byte-ring-try-enqueue-slice! r s1 0 2 99) => #f)
        ;; OOB / negative dst-start dequeue fails closed without consuming slot!
        (let-values (((ok1 _l1 _f1) (still-byte-ring-try-dequeue-slice! r dst -1))
                     ((ok2 _l2 _f2) (still-byte-ring-try-dequeue-slice! r (make-u8vector 2 0) 0)))
          (check ok1 => #f)
          (check ok2 => #f)
          (check (still-byte-ring-depth r) => 2))
        ;; Valid FIFO dequeue restores slots and preserves exact bytes & flags
        (let-values (((ok len fl) (still-byte-ring-try-dequeue-slice! r dst 2)))
          (check ok => #t)
          (check len => 4)
          (check fl => 77)
          (check (list (u8vector-ref dst 2) (u8vector-ref dst 3)
                       (u8vector-ref dst 4) (u8vector-ref dst 5)) => '(10 20 30 40)))
        (check (still-byte-ring-depth r) => 1)
        (check (still-byte-ring-free-slots r) => 1)
        ;; Wrap-around enqueue (0-length frame) + drain in strict FIFO order
        (check (still-byte-ring-try-enqueue-slice! r s1 0 0 123) => #t)
        (let-values (((ok2 len2 fl2) (still-byte-ring-try-dequeue-slice! r dst 0)))
          (check ok2 => #t)
          (check len2 => 3)
          (check fl2 => 88)
          (check (list (u8vector-ref dst 0) (u8vector-ref dst 1) (u8vector-ref dst 2)) => '(50 60 70)))
        (let-values (((ok3 len3 fl3) (still-byte-ring-try-dequeue-slice! r dst 0)))
          (check ok3 => #t)
          (check len3 => 0)
          (check fl3 => 123))
        (check (still-byte-ring-depth r) => 0)
        (check (still-byte-ring-free-slots r) => 2)))

    (test-case "3. Direct port zero-copy bounds & StillByteRingSlab POO prototype surface"
      (let* ((r   (still-byte-ring-create 2 8 8))
             (inp (open-input-u8vector (u8vector 1 2 3 4)))
             (out (open-output-u8vector)))
        ;; Invalid want-len <= 0 or > max-payload rejected with -1
        (check (still-byte-ring-try-read-from-port! r inp 0 1) => -1)
        (check (still-byte-ring-try-read-from-port! r inp 9 1) => -1)
        ;; Empty ring write-to-port fails closed
        (let-values (((ok n fl) (still-byte-ring-try-write-to-port! r out)))
          (check ok => #f)
          (check n => 0)
          (check fl => 0))
        ;; Valid port read -> ring -> port write round-trip + EOF returns 0
        (check (still-byte-ring-try-read-from-port! r inp 4 55) => 4)
        (check (still-byte-ring-try-read-from-port! r inp 4 55) => 0)
        (let-values (((ok n fl) (still-byte-ring-try-write-to-port! r out)))
          (check ok => #t)
          (check n => 4)
          (check fl => 55)
          (check (get-output-u8vector out) => (u8vector 1 2 3 4)))
        ;; Full ring rejects port read with -1
        (check (still-byte-ring-try-enqueue-slice! r (u8vector 7) 0 1 1) => #t)
        (check (still-byte-ring-try-enqueue-slice! r (u8vector 8) 0 1 2) => #t)
        (check (still-byte-ring-try-read-from-port! r inp 1 3) => -1)
        ;; POO prototype surface parity
        (check (.@ StillByteRingSlab. feature-name) => 'still-ring-slab)
        (check (.@ StillByteRingSlab. zero-ulp-exact?) => #t)))))
