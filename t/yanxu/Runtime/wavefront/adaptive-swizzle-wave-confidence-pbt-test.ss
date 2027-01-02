;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT suite for Adaptive Hot-Expert Swizzle Arena, Instantaneous Wave
;;; Confidence Blending, Dyadic B=16 Fill, WKS-M8 Dense & DFlash Linear
;;; Admissibility, and Roofline-to-Shannon Velocity Coupling.

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export adaptive-swizzle-wave-confidence-pbt-test)

(def adaptive-swizzle-wave-confidence-pbt-test
  (test-suite "adaptive-swizzle-wave-confidence-pbt"
    (test-case "adaptive swizzle budget fails closed on over-ram, pressure, swapouts, tight headroom"
      (let ((per-exp (* 2904 1152)))
        ;; Over-RAM / LUMI -> 0 B
        (check (ewm.adaptive-hot-expert-swizzle-slots-per-layer #f 20000 4096 30 per-exp 30 128 0 0) => 0)
        ;; Pressure > 0 -> 0 B
        (check (ewm.adaptive-hot-expert-swizzle-slots-per-layer #t 20000 4096 30 per-exp 30 128 1 0) => 0)
        ;; Swapouts > 0 -> 0 B
        (check (ewm.adaptive-hot-expert-swizzle-slots-per-layer #t 20000 4096 30 per-exp 30 128 0 4) => 0)
        ;; Headroom <= floor -> 0 B
        (check (ewm.adaptive-hot-expert-swizzle-slots-per-layer #t 4096 4096 30 per-exp 30 128 0 0) => 0)
        ;; Nominal 16 GiB avail on 32 GiB UMA -> bounded Top-K <= E and strictly inside headroom share
        (let* ((k (ewm.adaptive-hot-expert-swizzle-slots-per-layer #t 16384 4096 30 per-exp 30 128 0 0))
               (b (* k 30 per-exp))
               (budget-b (quotient (* (* (- 16384 4096) 1048576) 30) 100)))
          (check (> k 0) => #t)
          (check (<= k 128) => #t)
          (check (<= b budget-b) => #t))))

    (test-case "swizzle WKS hot-MoE SRAM envelope and dtype guards"
      (check (ewm.swizzle-wks-hot-moe-sram-bytes #t) => 14336)
      (check (ewm.swizzle-wks-hot-moe-sram-bytes #f) => 7168)
      (check (ewm.swizzle-wks-hot-moe-admissible? #t 2 8 2816 704 16384) => #t)
      (check (ewm.swizzle-wks-hot-moe-admissible? #f 2 16 2816 704 8192) => #t)
      ;; Non-Q4_0 fails closed
      (check (ewm.swizzle-wks-hot-moe-admissible? #t 12 8 2816 704 16384) => #f)
      ;; Tight SRAM fails closed
      (check (ewm.swizzle-wks-hot-moe-admissible? #t 2 8 2816 704 12288) => #f)
      (check (ewm.swizzle-wks-hot-moe-admissible? #f 2 8 2816 704 6144) => #f)
      ;; B=1 or B=17 fails closed
      (check (ewm.swizzle-wks-hot-moe-admissible? #t 2 1 2816 704 16384) => #f)
      (check (ewm.swizzle-wks-hot-moe-admissible? #t 2 17 2816 704 16384) => #f))

    (test-case "instantaneous wave-confidence blend unlocks calm waves and fails closed on chaos/ZUE/OverRAM/OOV"
      (check (ewm.shannon-wave-instantaneous-confidence-lb 200 450) => 860)
      (check (ewm.shannon-wave-instantaneous-confidence-lb 300 250) => 760)
      (check (ewm.shannon-wave-instantaneous-confidence-lb 550 150) => 710)
      (check (ewm.shannon-wave-instantaneous-confidence-lb 900 900) => 0)
      ;; Calm wave (`h=180 mbits`, `emp=329`, `tip=450`, `vn=8`, `oov=0`) lifts to 860 (breaking stale EWMA lag!)
      (check (ewm.shannon-wave-effective-confidence-milli #t 0 #t 180 329 450 8 0) => 860)
      ;; High entropy (`h=1200 mbits`) fails closed to EWMA (`329`)
      (check (ewm.shannon-wave-effective-confidence-milli #t 0 #t 1200 329 900 8 0) => 329)
      ;; ZeroUlpExact (`cert=2`) fails closed to EWMA
      (check (ewm.shannon-wave-effective-confidence-milli #t 2 #t 100 329 900 8 0) => 329)
      ;; Over-RAM fails closed to EWMA
      (check (ewm.shannon-wave-effective-confidence-milli #f 0 #t 100 329 900 8 0) => 329)
      ;; Recent OOV fails closed to EWMA
      (check (ewm.shannon-wave-effective-confidence-milli #t 0 #t 100 329 900 8 1) => 329)
      ;; Low baseline (< 250) fails closed to EWMA
      (check (ewm.shannon-wave-effective-confidence-milli #t 0 #t 100 200 900 8 0) => 200))

    (test-case "dyadic B=16 superwave fill preserves power-of-two discipline and fails closed on Over-RAM"
      (check (ewm.shannon-dyadic-superwave-fill-target #t 11 16) => 16)
      (check (ewm.shannon-dyadic-superwave-fill-target #t 15 16) => 16)
      (check (ewm.shannon-dyadic-superwave-fill-target #t 16 16) => 16)
      ;; Below 9 stays unchanged (`<= 8`)
      (check (ewm.shannon-dyadic-superwave-fill-target #t 7 16) => 7)
      (check (ewm.shannon-dyadic-superwave-fill-target #t 8 16) => 8)
      ;; Over-RAM strictly capped `<= 4`
      (check (ewm.shannon-dyadic-superwave-fill-target #f 11 16) => 4)
      (check (ewm.shannon-dyadic-superwave-fill-target #f 3 16) => 3))

    (test-case "WKS-M8 dense linear, DFlash WKS dispatch, and Roofline-to-Shannon velocity"
      (check (ewm.wks-dense-m8-f16-admissible? 0 8 2816 2816 8192) => #t)
      ;; ZeroUlpExact (`cert=2`) & ArgmaxInvariant (`cert=1`) reject WKS-M8 FP16
      (check (ewm.wks-dense-m8-f16-admissible? 2 8 2816 2816 8192) => #f)
      (check (ewm.wks-dense-m8-f16-admissible? 1 8 2816 2816 8192) => #f)
      ;; B=4 or B=9 outside [5..8]
      (check (ewm.wks-dense-m8-f16-admissible? 0 4 2816 2816 8192) => #f)
      (check (ewm.wks-dense-m8-f16-admissible? 0 9 2816 2816 8192) => #f)
      ;; DFlash WKS dispatch
      (check (ewm.dflash-wks-dispatch-admissible? #t 8 2816 2816 8192) => #t)
      (check (ewm.dflash-wks-dispatch-admissible? #t 16 2816 2816 8192) => #t)
      (check (ewm.dflash-wks-dispatch-admissible? #t 16 2816 2816 6144) => #f)
      (check (ewm.dflash-wks-dispatch-admissible? #f 8 2816 2816 8192) => #f)
      ;; Roofline-to-Shannon effective velocity strictly increases as wave latency drops
      (let ((v-raw  (ewm.shannon-swizzled-roofline-velocity-toks-x10 5500 500))
            (v-swiz (ewm.shannon-swizzled-roofline-velocity-toks-x10 5500 320)))
        (check (> v-swiz v-raw) => #t)))))
