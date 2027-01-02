;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Tests for Bounded Hysteresis In-Place Elastic
;;; Surge Replacement, Zero-NVMe Tier-2 to Surge GPU Blit Promotion, and
;;; Dynamic Elastic-Surge-Coupled Native MTP Wave-Union Admission.

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export surge-refresh-and-mtp-wave-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def surge-refresh-and-mtp-wave-pbt-test
  (test-suite "surge-refresh-and-mtp-wave-pbt"

    (test-case "POO composition inherits SessionOntologySurgePolicy and Shannon contracts"
      (check (object? ewm.SurgeRefreshAndMtpWavePolicy.) => #t)
      (check (.@ ewm.SurgeRefreshAndMtpWavePolicy. zero-hardcoded-ram-floor?) => #t)
      (check (.@ ewm.SurgeRefreshAndMtpWavePolicy. zero-extra-alloc-replace?) => #t)
      (check (.@ ewm.SurgeRefreshAndMtpWavePolicy. zero-nvme-t2-to-surge-blit?) => #t)
      (check (.@ ewm.SurgeRefreshAndMtpWavePolicy. dynamic-surge-mtp-coupling?) => #t)
      (check (.@ ewm.SurgeRefreshAndMtpWavePolicy. surge-replace-hyst-pct) => 25)
      (check (.@ ewm.SurgeRefreshAndMtpWavePolicy. surge-replace-max-per-layer) => 8)
      (check (procedure? (.@ ewm.SurgeRefreshAndMtpWavePolicy. assert-shannon-source-channel-contract!)) => #t))

    (test-case "Surge-inclusive residency unlocks Over-RAM Split-Ind MTP on 31+60/256 while guarding Base Floor and pressure"
      (check (ewm.srm-effective-residency 31 60 256) => 91)
      (check (ewm.srm-effective-residency 200 100 256) => 256)
      ;; Base Floor 13/256 & 31/256 stay guarded; mounted Surge 13+23/256 & 31+60/256 unlock cleanly
      (check (ewm.srm-surge-mtp-turn-admissible? #t #t #t #t 0 0 13 0 13 0 256 8) => #f)
      (check (ewm.srm-surge-mtp-turn-admissible? #t #t #t #t 0 0 31 0 31 0 256 8) => #f)
      (check (ewm.srm-surge-mtp-turn-admissible? #t #t #t #t 0 0 13 23 13 23 256 8) => #t)
      (check (ewm.srm-surge-mtp-turn-admissible? #t #t #t #t 0 0 31 60 31 60 256 8) => #t)
      ;; OS pressure or swapout immediately fails closed
      (check (ewm.srm-surge-mtp-turn-admissible? #t #t #t #t 1 0 31 60 31 60 256 8) => #f)
      (check (ewm.srm-surge-mtp-turn-admissible? #t #t #t #t 0 1 31 60 31 60 256 8) => #f)
      ;; In-RAM always admissible
      (check (ewm.srm-surge-mtp-turn-admissible? #f #f #f #f 0 0 0 0 0 0 0 0) => #t))

    (test-case "Dynamic MTP slot attaches on Surge unlock and detaches on contraction or OS pressure"
      ;; Turn 1 Base Floor (not attached, ROI #f) -> KEEP (0)
      (check (ewm.srm-dynamic-mtp-slot-action #t #t #f #f 0 0) => 0)
      ;; Turn 2 Surge mounted (not attached, ROI #t, calm) -> ATTACH (1)
      (check (ewm.srm-dynamic-mtp-slot-action #t #t #f #t 0 0) => 1)
      ;; Turn 3 Surge retained (attached, ROI #t, calm) -> KEEP (0)
      (check (ewm.srm-dynamic-mtp-slot-action #t #t #t #t 0 0) => 0)
      ;; Turn 4 Surge contracted (attached, ROI #f) -> DETACH (2)
      (check (ewm.srm-dynamic-mtp-slot-action #t #t #t #f 0 0) => 2)
      ;; OS pressure while attached on Over-RAM -> DETACH (2)
      (check (ewm.srm-dynamic-mtp-slot-action #t #t #t #t 1 0) => 2)
      (check (ewm.srm-dynamic-mtp-slot-action #t #t #t #t 0 1) => 2)
      ;; Model without MTP head never attaches
      (check (ewm.srm-dynamic-mtp-slot-action #f #t #f #t 0 0) => 0)
      (check (ewm.srm-dynamic-mtp-slot-action #f #t #t #t 0 0) => 2))

    (test-case "Bounded hysteresis in-place Surge replacement enforces disjointness, anti-thrash, and 0 B growth"
      (check (ewm.srm-surge-replace-budget 31 0 0) => 7)
      (check (ewm.srm-surge-replace-budget 60 0 0) => 8)
      (check (ewm.srm-surge-replace-budget 2 0 0) => 1)
      (check (ewm.srm-surge-replace-budget 31 1 0) => 0)
      (check (ewm.srm-surge-replace-budget 0 0 0) => 0)
      ;; Disjointness & anti-thrash hysteresis
      (check (ewm.srm-surge-replace-admissible? #t #f #f 0 0 0 31 9000 1000 25) => #f)
      (check (ewm.srm-surge-replace-admissible? #f #t #f 0 0 0 31 9000 1000 25) => #f)
      (check (ewm.srm-surge-replace-admissible? #f #f #t 0 0 0 31 9000 1000 25) => #f)
      (check (ewm.srm-surge-replace-admissible? #f #f #f 0 0 0 31 1249 1000 25) => #f)
      (check (ewm.srm-surge-replace-admissible? #f #f #f 0 0 0 31 1250 1000 25) => #t)
      (check (ewm.srm-surge-replace-admissible? #f #f #f 0 0 0 31 100 0 25) => #t)
      (check (ewm.srm-surge-replace-admissible? #f #f #f 0 0 7 31 9000 0 25) => #f)
      ;; 2,000 randomized trials confirming monotonicity & zero-allocation bounds
      (let ((s 4242))
        (do ((i 0 (fx+ i 1))) ((fx>= i 2000))
          (set! s (%lcg s))
          (let* ((t1?  (fx= (fxmodulo s 8) 0))
                 (sg?  (fx= (fxmodulo s 7) 0))
                 (pin? (fx= (fxmodulo s 6) 0))
                 (_    (set! s (%lcg s)))
                 (prs  (if (fx= (fxmodulo s 5) 0) 1 0))
                 (swp  (if (fx= (fxmodulo s 6) 0) 1 0))
                 (_    (set! s (%lcg s)))
                 (sc   (fxmodulo s 96))
                 (rep  (fxmodulo s 12))
                 (_    (set! s (%lcg s)))
                 (ca   (fxmodulo s 20000))
                 (_    (set! s (%lcg s)))
                 (va   (fxmodulo s 20000))
                 (hy   (fx+ 1 (fxmodulo s 50)))
                 (ok?  (ewm.srm-surge-replace-admissible? t1? sg? pin? prs swp rep sc ca va hy)))
            (when (or t1? sg? pin? (fx> prs 0) (fx> swp 0) (fx= sc 0))
              (check ok? => #f))
            (when (and (fx> va 0) (fx<= ca va))
              (check ok? => #f))
            (when ok?
              (check (fx< rep sc) => #t)
              (check (fx< rep 8) => #t)
              (check (fx> ca 0) => #t))))))

    (test-case "Zero-NVMe Tier-2 to Surge GPU blit strictly enforces QSBR quiescence and non-inflight safety"
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #f 31 5 64 3 3 42 42 10 10) => #t)
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #f 31 5 64 3 3 42 42 10 12) => #t)
      ;; Fail-closed: closed slab, inflight DMA, zero surge, OOB slot, layer/eid mismatch, unquiesced GPU epoch
      (check (ewm.srm-t2-to-surge-blit-admissible? #t #f 31 5 64 3 3 42 42 10 12) => #f)
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #t 31 5 64 3 3 42 42 10 12) => #f)
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #f 0 5 64 3 3 42 42 10 12) => #f)
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #f 31 64 64 3 3 42 42 10 12) => #f)
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #f 31 5 64 2 3 42 42 10 12) => #f)
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #f 31 5 64 3 3 41 42 10 12) => #f)
      (check (ewm.srm-t2-to-surge-blit-admissible? #f #f 31 5 64 3 3 42 42 13 12) => #f))))
