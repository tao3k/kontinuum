;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for Zero-Eviction Open-Addressed Flat Fingerprint N-Gram
;;; Engram Prior (`std/algorithms/ngram-engram.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/ngram-engram)

(export ngram-engram-pure-pbt-test)

(def ngram-engram-pure-pbt-test
  (test-suite "Std.Algorithms: Pure Open-Addressed N-Gram Engram Prior PBT"

    (test-case "Power-of-two sizing, 14B/slot footprint, and 56-bit non-zero context hashing"
      (check (engram-next-pow2 1) => 16)
      (check (engram-next-pow2 16) => 16)
      (check (engram-next-pow2 17) => 32)
      (check (engram-next-pow2 65) => 128)
      (check (engram-capacity-footprint-bytes 0) => 14)
      (check (engram-capacity-footprint-bytes 1024) => 14336)
      (check (engram-capacity-footprint-mb 1024) => 1)
      (check (engram-capacity-footprint-mb 100000) => 2)
      (let* ((ctx (s32vector 10 20 30 40))
             (h0  (engram-hash-context ctx 0 3 0))
             (h1  (engram-hash-context ctx 0 3 1))
             (h2  (engram-hash-context ctx 1 3 0)))
        (check (fx> h0 0) => #t)
        (check (not (fx= h0 h1)) => #t)
        (check (not (fx= h0 h2)) => #t))
      (let ((t-sm (make-engram-table-raw 4 0 0 'adm))
            (t-lg (make-engram-table-raw 40 4 3 #f)))
        (check (engram-table-capacity t-sm) => 16)
        (check (engram-table-mask t-sm) => 15)
        (check (engram-table-max-order t-sm) => 1)
        (check (engram-table-max-fanout t-sm) => 1)
        (check (engram-table-capacity t-lg) => 64)
        (check (.@ OpenAddressedEngramPrior. zero-ulp-exact?) => #t)))

    (test-case "Score clamping, higher-score override, probe-window eviction, and reset"
      (let* ((tbl (make-engram-table-raw 16 4 3))
             (ctx (s32vector 10 20 30)))
        ;; Score clamps to [0, 1000]; same key accepts >= score and rejects lower score
        (check (engram-insert! tbl ctx 0 3 101 1500 0) => #t)
        (let ((q1 (engram-query-list tbl ctx 4)))
          (check q1 => '((101 . 1000))))
        (check (engram-insert! tbl ctx 0 3 202 800 0) => #f)
        (check (engram-insert! tbl ctx 0 3 101 500 0) => #t)
        (check (engram-query-list tbl ctx 4) => '((101 . 1000)))
        ;; Insert negative-clamped score 0, then override with higher score 700
        (let ((c2 (s32vector 7 8 9)))
          (check (engram-insert! tbl c2 0 3 301 -50 0) => #t)
          (check (engram-query-list tbl c2 4) => '((301 . 0)))
          (check (engram-insert! tbl c2 0 3 302 700 0) => #t)
          (check (engram-query-list tbl c2 4) => '((302 . 700))))
        ;; Saturate all 16 slots with scores 100..250, then probe-window replaces weakest with 999
        ;; and rejects score 50 below weakest
        (engram-reset! tbl)
        (check (atomic-fxbox-ref (engram-table-count-box tbl) (memory-order acquire)) => 0)
        (let lp ((i 0))
          (when (fx< i 32)
            (let ((cv (s32vector (fx+ 1000 i) (fx+ 2000 i))))
              (engram-insert! tbl cv 0 2 (fx+ 500 i) (fx+ 200 (fx* (fxmodulo i 8) 10)) 0))
            (lp (fx+ i 1))))
        (let ((high-ctx (s32vector 9901 9902))
              (low-ctx  (s32vector 9903 9904)))
          (check (engram-insert! tbl high-ctx 0 2 777 999 0) => #t)
          (check (engram-query-list tbl high-ctx 2) => '((777 . 999)))
          (check (engram-insert! tbl low-ctx 0 2 888 10 0) => #f))
        (engram-reset! tbl)
        (check (engram-query-list tbl (s32vector 9901 9902) 2) => '())))

    (test-case "Longest-order priority, multi-fanout seeding, deduplication, and zero-alloc query-into!"
      (let* ((tbl  (make-engram-table-raw 128 3 3))
             (seqA (s32vector 10 20 30 101))
             (seqB (s32vector 99 20 30 202))
             (seqC (s32vector 10 20 30 101))
             (qctx (s32vector 10 20 30))
             (ot   (make-u32vector 4 0))
             (os   (make-u16vector 4 0))
             (ot1  (make-u32vector 1 0))
             (os1  (make-u16vector 1 0)))
        (check (fx> (engram-insert-sequence! tbl seqA 750) 0) => #t)
        (check (fx> (engram-insert-sequence! tbl seqB 800) 0) => #t)
        ;; Re-seeding identical sequence hits `'same` rank branch cleanly
        (check (fx> (engram-insert-sequence! tbl seqC 760) 0) => #t)
        ;; Order-3 match (10,20,30 -> 101) MUST come BEFORE order-2 match (20,30 -> 202),
        ;; and token 101 must NOT be duplicated across orders 3, 2, 1!
        (let ((k (engram-query-into! tbl qctx 3 ot os 4)))
          (check k => 2)
          (check (u32vector-ref ot 0) => 101)
          (check (u32vector-ref ot 1) => 202)
          (check (fx<= (u16vector-ref os 0) 1000) => #t))
        ;; Output buffer length clamp caps at min(max-out, len(ot1), len(os1)) = 1
        (check (engram-query-into! tbl qctx 3 ot1 os1 4) => 1)
        (check (u32vector-ref ot1 0) => 101)
        ;; Empty context length 0 writes 0 proposals
        (check (engram-query-into! tbl qctx 0 ot os 4) => 0)))))
