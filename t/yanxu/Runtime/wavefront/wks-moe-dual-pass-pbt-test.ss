;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Law-Verification Suite: Warp-Autonomous K-Split (`WKS`) `Q4_0` Hot-MoE /
;;; `BM=16` Dense Roofline Saturation & Scale-Invariant Dual-Pass `bd=8 -> B=16`
;;; Shannon Super-Wave Policy (`t/yanxu/Runtime/wavefront/wks-moe-dual-pass-pbt-test.ss`).

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export wks-moe-dual-pass-pbt-test)

(def wks-moe-dual-pass-pbt-test
  (test-suite "WKS Q4_0 Hot-MoE / Dense M16 & Scale-Invariant Dual-Pass 8->16 Super-Wave"
    (test-case "Exact WKS SRAM footprints stay within hardware 8 KiB / 16 KiB occupancy tiers"
      (check (ewm.wks-hot-moe-sram-bytes #f 8)  => 5888)
      (check (ewm.wks-hot-moe-sram-bytes #f 16) => 7168)
      (check (ewm.wks-hot-moe-sram-bytes #t 8)  => 11776)
      (check (ewm.wks-hot-moe-sram-bytes #t 16) => 14336)
      (check (ewm.wks-dense-m16-sram-bytes #f)  => 7168)
      (check (ewm.wks-dense-m16-sram-bytes #t)  => 14336))

    (test-case "WKS Hot-MoE and WKS-M16 Dense fail closed on wrong dtype, cert, batch, or SRAM"
      (check (ewm.wks-hot-moe-admissible? #t 2 16 2816 704 16384) => #t)
      (check (ewm.wks-hot-moe-admissible? #f 2 8  2816 704 8192)  => #t)
      (check (ewm.wks-hot-moe-admissible? #t 12 16 2816 704 16384) => #f)
      (check (ewm.wks-hot-moe-admissible? #t 2 16 2816 704 8192)  => #f)
      (check (ewm.wks-hot-moe-admissible? #t 2 4  2816 704 16384) => #f)
      (check (ewm.wks-dense-m16-admissible? #f 0 16 2816 2816 16384) => #t)
      (check (ewm.wks-dense-m16-admissible? #t 0 16 2816 2112 16384) => #t)
      (check (ewm.wks-dense-m16-admissible? #f 2 16 2816 2816 16384) => #f)
      (check (ewm.wks-dense-m16-admissible? #f 0 8  2816 2816 16384) => #f)
      (check (ewm.wks-dense-m16-admissible? #t 0 16 2816 2112 8192)  => #f))

    (test-case "Dual-Pass Mode 1 (Fork), Mode 2 (Cascade), 3% hysteresis, Over-RAM fail-closed, & scale invariance"
      (check (ewm.shannon-dual-pass-fork-gain-milli 1 1000 380 750 8) => 1315)
      (check (ewm.shannon-dual-pass-cascade-gain-milli 450 850 8) => 2178)
      (check (ewm.shannon-dual-pass-superwave-mode
               #t 8 8 16 1 1000 550 380 150 750 750 260 300 0 42 48) => 1)
      (check (ewm.shannon-dual-pass-superwave-mode
               #t 8 8 16 0 900 900 50 450 850 850 260 300 0 42 48) => 2)
      ;; Hysteresis deadband (< 3% net gain -> hold B=8)
      (check (ewm.shannon-dual-pass-superwave-mode
               #t 8 8 16 0 900 900 50 450 850 850 260 324 0 42 48) => 0)
      ;; Over-RAM fail-closed (`0` and verify cap `<= 4`)
      (check (ewm.shannon-dual-pass-superwave-mode
               #f 8 8 16 0 900 900 50 450 850 850 260 300 0 42 48) => 0)
      (check (ewm.shannon-dual-pass-verify-cap #f 2 8 16) => 4)
      ;; Zero-slack `q-ceil(8) = 8` trap eliminated
      (check (ewm.shannon-dual-pass-verify-cap #t 1 8 16) => 16)
      (check (ewm.shannon-dual-pass-verify-cap #t 2 8 16) => 16)
      ;; Roofline -> Shannon > 200 tok/s witness (`203.4 tok/s`)
      (check (ewm.shannon-dual-pass-effective-velocity-toks-x10 4841 2178 345) => 2034)
      ;; Exact degree-0 multiplicative scale invariance across 1x..10x latency scaling
      (for-each
        (lambda (sc)
          (check (ewm.shannon-dual-pass-superwave-mode
                   #t 8 8 16 0 900 900 50 450 850 850
                   (* sc 260) (* sc 300) 0 (* sc 42) (* sc 48))
                 => 2)
          (check (ewm.shannon-dual-pass-superwave-mode
                   #t 8 8 16 1 1000 550 380 150 750 750
                   (* sc 260) (* sc 300) 0 (* sc 42) (* sc 48))
                 => 1))
        '(1 2 3 5 10)))))
