;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT suite for Lossless Contiguous Q6_K_GPU Shortlist Arena, Width-Normalized
;;; Survival Confidence, Quiescent Swizzle Refresh, Contiguous-Roofline tau16
;;; Prior, and 100 -> 200+ tok/s Roofline-to-Shannon Velocity Dominance.

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export contiguous-q6k-shortlist-pbt-test)

(def contiguous-q6k-shortlist-pbt-test
  (test-suite "contiguous-q6k-shortlist-pbt"
    (test-case "Q6_K_GPU tile geometry & adaptive headroom arena fail closed on Over-RAM/LUMI/pressure"
      ;; 88,064 rows x 2,816 cols = 2,752 x 44 x 1,792 B = 216,989,696 B (~206.9 MiB, 128B aligned)
      (let ((ab (ewm.q6k-gpu-shortlist-arena-bytes 88064 2816)))
        (check ab => (* 2752 44 1792))
        (check (modulo ab 128) => 0))
      ;; Admitted on In-RAM Q6_K with ample headroom (e.g. 6 GiB avail, 3 GiB floor, 30% = 921 MiB > 207 MiB)
      (check (ewm.q6k-gpu-shortlist-arena-admissible? #t 14 2816 88064 6144 3072 30 0 0) => #t)
      ;; Strictly fail-closed (0 B) on Over-RAM, LUMI, pressure, swapouts, or non-Q6_K
      (check (ewm.q6k-gpu-shortlist-arena-admissible? #f 14 2816 88064 16384 3072 30 0 0) => #f)
      (check (ewm.q6k-gpu-shortlist-arena-admissible? #t 2  2816 88064 16384 3072 30 0 0) => #f)
      (check (ewm.q6k-gpu-shortlist-arena-admissible? #t 14 2816 88064 3072  3072 30 0 0) => #f)
      (check (ewm.q6k-gpu-shortlist-arena-admissible? #t 14 2816 88064 16384 3072 30 1 0) => #f)
      (check (ewm.q6k-gpu-shortlist-arena-admissible? #t 14 2816 88064 16384 3072 30 0 2) => #f))

    (test-case "Dual-N BN=64 Q6_K_GPU LM-Head SRAM <= 12 KiB and OOB/unpacked guards"
      (check (ewm.q6k-gpu-lmhead-sram-bytes 8) => 10304)
      (check (ewm.q6k-gpu-lmhead-sram-bytes 16) => 11392)
      (check (ewm.q6k-gpu-lmhead-dispatch-admissible? #t #t #t 88064 88064 262144 14 2816 8) => #t)
      (check (ewm.q6k-gpu-lmhead-dispatch-admissible? #t #t #t 88064 88064 262144 14 2816 16) => #t)
      (check (ewm.q6k-gpu-lmhead-dispatch-admissible? #t #t #f 88064 88064 262144 14 2816 8) => #f)
      (check (ewm.q6k-gpu-lmhead-dispatch-admissible? #t #t #t 88064 65536 262144 14 2816 8) => #f)
      (check (ewm.q6k-gpu-lmhead-dispatch-admissible? #t #t #t 88064 88064 262144 2  2816 8) => #f)
      (check (ewm.q6k-gpu-lmhead-dispatch-admissible? #t #t #t 88064 88064 262144 14 2816 1) => #f))

    (test-case "width-normalized confidence fixes p^7=0.40 cliff and fails closed on ZeroUlp/Over-RAM/OOV"
      ;; Calm wave with p=0.83 on bd=8 (span=7 -> ts = 271 milli) unlocks 860 (previously trapped at 760!)
      (check (ewm.shannon-width-normalized-confidence-lb 250 271 7) => 860)
      (check (ewm.shannon-width-normalized-confidence-lb 250 160 7) => 760)
      (check (ewm.shannon-width-normalized-confidence-lb 500 100 7) => 710)
      (check (ewm.shannon-width-normalized-confidence-lb 750 999 7) => 0)
      ;; Calm resident BoundedKl lifts stale EWMA (590 -> 860)
      (check (ewm.shannon-width-normalized-effective-confidence-milli #t 0 #t 220 590 271 7 0) => 860)
      ;; Strictly fail-closed on ZeroUlpExact, ArgmaxInvariant, Over-RAM, OOV, low baseline
      (check (ewm.shannon-width-normalized-effective-confidence-milli #t 2 #t 220 590 900 7 0) => 590)
      (check (ewm.shannon-width-normalized-effective-confidence-milli #t 1 #t 220 590 900 7 0) => 590)
      (check (ewm.shannon-width-normalized-effective-confidence-milli #f 0 #t 220 590 900 7 0) => 590)
      (check (ewm.shannon-width-normalized-effective-confidence-milli #t 0 #t 220 590 900 7 1) => 590)
      (check (ewm.shannon-width-normalized-effective-confidence-milli #t 0 #t 220 200 900 7 0) => 200))

    (test-case "quiescent swizzle refresh forbids active turns, pressure, swapouts, and refresh storms"
      (check (ewm.quiescent-swizzle-refresh-admissible? #t #t 0 46080 15360 30720 1 2 0 0) => #t)
      (check (ewm.quiescent-swizzle-refresh-admissible? #t #t 1 46080 15360 30720 1 2 0 0) => #f)
      (check (ewm.quiescent-swizzle-refresh-admissible? #t #t 0 46080 15360 30720 2 2 0 0) => #f)
      (check (ewm.quiescent-swizzle-refresh-admissible? #t #t 0 30000 15360 30720 1 2 0 0) => #f)
      (check (ewm.quiescent-swizzle-refresh-admissible? #t #t 0 46080 15360 30720 1 2 1 0) => #f)
      (check (ewm.quiescent-swizzle-refresh-admissible? #t #t 0 46080 15360 30720 1 2 0 1) => #f)
      (check (ewm.quiescent-swizzle-refresh-admissible? #f #t 0 46080 15360 30720 1 2 0 0) => #f))

    (test-case "contiguous tau16 prior & Roofline-to-Shannon 100 -> 200+ tok/s dominance"
      ;; Breaks stale 2450 deadlock down to min(2450, 1650*1.35 = 2227); identity on Over-RAM
      (check (ewm.shannon-contiguous-lmhead-tau16-prior-milli #t #t #t 1650 2450) => 2227)
      (check (ewm.shannon-contiguous-lmhead-tau16-prior-milli #f #t #t 1650 2450) => 2450)
      (check (ewm.shannon-contiguous-lmhead-tau16-prior-milli #t #t #f 1650 2450) => 2450)
      ;; Roofline -> Shannon progression crosses 100 -> 150 -> 200+ tok/s
      (check (> (ewm.shannon-contiguous-roofline-velocity-toks-x10 4520 388 18)
                (ewm.shannon-contiguous-roofline-velocity-toks-x10 4520 388 79)) => #t)
      (check (>= (ewm.shannon-contiguous-roofline-velocity-toks-x10 4520 388 18) 1100) => #t)
      (check (>= (ewm.shannon-contiguous-roofline-velocity-toks-x10 6170 388 18) 1500) => #t)
      (check (>= (ewm.shannon-contiguous-roofline-velocity-toks-x10 8150 385 18) 2000) => #t))))
