;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Tests for ESPA/LUMI Hard-Bounded Low-RSS MoE
;;; Residency (`LBR-1`), Fixed-Slab `F_NOCACHE` In-Place Replacement (`LBR-2`),
;;; Shannon-Weighted Reasoning-Phase Utility (`LBR-3`), and Non-Blocking
;;; Single-Flight `HostOsProbe` Refresh (`LBR-4`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 rate-distortion-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/lease/host-os-probe
                 host-os-probe-cache-action
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 make-lumi-nocache-slab
                 lumi-nocache-slab?
                 lumi-nocache-slab-tier1-arg
                 lumi-nocache-slab-slot-gpu-addrs
                 lumi-nocache-slab-record-evicts!
                 lumi-nocache-slab-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 make-pre-wired-transient-staging
                 pre-wired-transient-begin-wave!
                 pre-wired-transient-staging-cold-dontneed?
                 pre-wired-transient-staging-wave-seq))

(export lumi-bounded-rss-nocache-slab-pbt-test)

(def lumi-bounded-rss-nocache-slab-pbt-test
  (test-suite "LUMI Bounded-RSS F_NOCACHE Slab & Non-Blocking HostOsProbe PBT"

    (test-case "POO Shannon contract inheritance on LumiBoundedResidencyContract."
      (check (rate-distortion-contract-valid? ewm.LumiBoundedResidencyContract.) => #t)
      (check (.@ ewm.LumiBoundedResidencyContract. zero-mmap-expert-invariant?) => #t)
      (check (.@ ewm.LumiBoundedResidencyContract. lean-bounded-batch-cap) => 256)
      (check (.call ewm.LumiBoundedResidencyContract. entropy-stratum 39322 #t 400) => 'ultra-calm)
      (check (.call ewm.LumiBoundedResidencyContract. entropy-stratum 65536 #t 400) => 'zero-ulp-exact))

    (test-case "LBR-1 Gemma-4-26B under 4 GiB coexistent budget & Qwen4-35B auto Over-RAM"
      ;; 14 GiB Gemma-4-26B-A4B under explicit 4096 MiB coexistent RSS cap
      (let ((p26 (ewm.lumi-bounded-rss-plan 32768 14000 4096 1504 550 30 128 8 3267 0 0)))
        (check (ewm.lumi-residency-plan-regime p26) => 1)
        (check (ewm.lumi-residency-plan-allow-inram? p26) => #f)
        (check (ewm.lumi-residency-plan-allow-bg-advise? p26) => #f)
        (check (ewm.lumi-residency-plan-allow-q4-arena? p26) => #f)
        (check (ewm.lumi-residency-plan-use-nocache-t1? p26) => #t)
        (check (ewm.lumi-residency-plan-lean-batch-cap p26) => 256)
        (check (<= (+ 1504 550
                      (ewm.lumi-ceil-mib-from-kib (* (ewm.lumi-residency-plan-tier2-slots p26) 3267))
                      (ewm.lumi-ceil-mib-from-kib (* (ewm.lumi-residency-plan-tier1-cap p26) 30 3267)))
                   (ewm.lumi-residency-plan-eff-budget-mib p26))
               => #t)
        (check (>= (ewm.lumi-residency-plan-tier2-slots p26) 8) => #t))
      ;; 35.6 GiB Qwen4-35B-A3B in auto mode (budgetCap=0) on 32 GiB Mac -> automatic regime=2
      (let ((p35 (ewm.lumi-bounded-rss-plan 32768 15000 0 2276 600 40 256 8 1992 0 0)))
        (check (ewm.lumi-residency-plan-regime p35) => 2)
        (check (ewm.lumi-residency-plan-allow-inram? p35) => #f)
        (check (ewm.lumi-residency-plan-use-nocache-t1? p35) => #t)
        (check (ewm.lumi-residency-plan-lean-batch-cap p35) => 256))
      ;; 35.6 GiB Qwen4-35B-A3B under tight 5120 MiB coexistent budget -> exact conservation
      (let ((p35c (ewm.lumi-bounded-rss-plan 32768 15000 5120 2276 600 40 256 8 1992 0 0)))
        (check (ewm.lumi-residency-plan-regime p35c) => 1)
        (check (<= (+ 2276 600
                      (ewm.lumi-ceil-mib-from-kib (* (ewm.lumi-residency-plan-tier2-slots p35c) 1992))
                      (ewm.lumi-ceil-mib-from-kib (* (ewm.lumi-residency-plan-tier1-cap p35c) 40 1992)))
                   5120)
               => #t)
        (check (>= (ewm.lumi-residency-plan-tier1-cap p35c) 24) => #t)))

    (test-case "LBR-1 randomized conservation across 1,000 geometries"
      (let ((rng 133791))
        (def (next-r! n)
          (set! rng (bitwise-and (+ (* rng 1103515245) 12345) #x7FFFFFFF))
          (fxmodulo rng n))
        (do ((i 0 (fx+ i 1))) ((fx>= i 1000))
          (let* ((tram  (fx+ 4096 (fx* 1024 (next-r! 64))))
                 (av    (next-r! tram))
                 (bcap  (if (fx= (next-r! 4) 0) 0 (fx+ 2048 (next-r! 16384))))
                 (dm    (fx+ 512 (next-r! 2500)))
                 (km    (fx+ 128 (next-r! 768)))
                 (nl    (fx+ 1 (next-r! 64)))
                 (ne    (fx+ 8 (next-r! 256)))
                 (tk    (fx+ 1 (next-r! 8)))
                 (sk    (fx+ 256 (next-r! 4096)))
                 (pr    (next-r! 3))
                 (sw    (next-r! 3))
                 (p     (ewm.lumi-bounded-rss-plan tram av bcap dm km nl ne tk sk pr sw)))
            (when (not (fx= (ewm.lumi-residency-plan-regime p) 0))
              (check (ewm.lumi-residency-plan-allow-inram? p) => #f)
              (check (ewm.lumi-residency-plan-allow-bg-advise? p) => #f)
              (check (ewm.lumi-residency-plan-allow-q4-arena? p) => #f)
              (check (ewm.lumi-residency-plan-use-nocache-t1? p) => #t)
              (check (ewm.lumi-residency-plan-lean-batch-cap p) => 256)
              (let ((min-st (fxmin ne (fxmax 1 tk))))
                (check (>= (ewm.lumi-residency-plan-tier2-slots p) min-st) => #t)
                (when (<= (+ dm km (ewm.lumi-ceil-mib-from-kib (* min-st sk)))
                          (ewm.lumi-residency-plan-eff-budget-mib p))
                  (check (<= (+ dm km
                                (ewm.lumi-ceil-mib-from-kib (* (ewm.lumi-residency-plan-tier2-slots p) sk))
                                (ewm.lumi-ceil-mib-from-kib (* (ewm.lumi-residency-plan-tier1-cap p) nl sk)))
                             (ewm.lumi-residency-plan-eff-budget-mib p))
                         => #t))))))))

    (test-case "LBR-2 & LBR-3 QSBR WAR safety, prefill shielding, and Shannon utility"
      ;; Active GPU slot (slotGpuEpoch > completedEpoch) or pinned -> 0 (deny WAR)
      (check (ewm.lumi-slab-replace-action #t #f #f 10 20 100 90000 10) => 0)
      (check (ewm.lumi-slab-replace-action #f #f #f 42 41 100 90000 10) => 0)
      ;; Prefill shields decode-touched victims -> 1
      (check (ewm.lumi-slab-replace-action #f #t #t 10 20 100 90000 10) => 1)
      ;; Insufficient hysteresis -> 1
      (check (ewm.lumi-slab-replace-action #f #f #t 10 20 500 505 10) => 1)
      ;; Safe quiesced replacement -> 2
      (check (ewm.lumi-slab-replace-action #f #f #t 20 20 500 510 10) => 2)
      ;; Base-Core strictly dominates non-Base-Core; reasoning phase strictly boosts
      (check (< (ewm.lumi-shannon-expert-utility #f #t 65536 100 100)
                (ewm.lumi-shannon-expert-utility #t #f 0 0 5000))
             => #t)
      (check (< (ewm.lumi-shannon-expert-utility #f #f 20000 4 1200)
                (ewm.lumi-shannon-expert-utility #f #t 20000 4 1200))
             => #t)
      ;; Inactive slab stats fail-safe
      (check (cdr (assq 'lumi-nocache-active? (lumi-nocache-slab-stats #f))) => #f))

    (test-case "LBR-4 HostOsProbe non-blocking single-flight policy & live warm latency"
      (check (host-os-probe-cache-action #f #f 0 200 2000) => 3)
      (check (host-os-probe-cache-action #t #f 2001 200 2000) => 3)
      (check (host-os-probe-cache-action #t #t 2001 200 2000) => 3)
      (check (host-os-probe-cache-action #t #f 100 200 2000) => 0)
      (check (host-os-probe-cache-action #t #f 350 200 2000) => 1)
      (check (host-os-probe-cache-action #t #t 350 200 2000) => 2)
      ;; Live warm HostOsProbe call: initial prime + 50 warm calls must stay ultra-fast (< 5 ms total!)
      (let ((t-init (host-os-detailed-memory-telemetry)))
        (check (host-memory-telemetry? t-init) => #t)
        (let ((t0 (host-clock-now-s)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 50))
            (host-os-detailed-memory-telemetry))
          (let ((elapsed-ms (* (- (host-clock-now-s) t0) 1000.0)))
            (check (< elapsed-ms 5.0) => #t)))))

    (test-case "Dynamic parameter resolve-active-lumi-rss-budget-mib"
      (check (parameterize ((ewm.current-lumi-rss-budget-mib 4096))
               (ewm.resolve-active-lumi-rss-budget-mib 32768))
             => 4096)
      (check (parameterize ((ewm.current-lumi-rss-budget-mib 'off))
               (ewm.resolve-active-lumi-rss-budget-mib 32768))
             => 0)
      (check (parameterize ((ewm.current-lumi-rss-budget-mib 'coexistent))
               (ewm.resolve-active-lumi-rss-budget-mib 32768))
             => 6553)
      (check (parameterize ((ewm.current-lumi-rss-budget-mib 'coexistent))
               (ewm.resolve-active-lumi-rss-budget-mib 16384))
             => 3276))

    (test-case "LUMI fixed slab addressing and cold-dontneed? lock across 64 waves"
      (let* ((slab (make-lumi-nocache-slab
                     #f 0 2 #t 4096 1583 96
                     (s32vector 16 16)
                     (s32vector 10 11) (s32vector 20 21) (s32vector 30 31)
                     (vector #x100000000 #x200000000)
                     (vector #x300000000 #x400000000)
                     (vector #x500000000 #x600000000)
                     (vector 65536 65536) (vector 65536 65536) (vector 32768 32768)
                     -1 (make-u32vector 2 0)
                     0 0 0 #f #f #f #f #f #f #f #f #f #f
                     #f #f 0 0 0 #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f #f -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 #f 0 0 0 0 #f 0
                     496 (* 1582 1048576) 0 0 0 0 0 0 0 0 0 #f)))
        (check (lumi-nocache-slab? slab) => #t)
        (check (lumi-nocache-slab-tier1-arg slab 1 3 'gu 2) => (list 2 11 (* 3 65536)))
        (check (lumi-nocache-slab-tier1-arg slab 0 4 'up 5) => (list 5 20 (* 4 65536)))
        (check (lumi-nocache-slab-tier1-arg slab 1 2 'dn 7) => (list 7 31 (* 2 32768)))
        (let-values (((ga ua da) (lumi-nocache-slab-slot-gpu-addrs slab 1 3)))
          (check ga => (+ #x200000000 (* 3 65536)))
          (check ua => (+ #x400000000 (* 3 65536)))
          (check da => (+ #x600000000 (* 3 32768))))
        (lumi-nocache-slab-record-evicts! slab 3)
        (let ((st (lumi-nocache-slab-stats slab)))
          (check (cdr (assq 'lumi-nocache-active? st)) => #t)
          (check (cdr (assq 'lumi-rss-budget-mib st)) => 4096)
          (check (cdr (assq 'lumi-inplace-evicts st)) => 3)
          (check (cdr (assq 'lumi-mmap-expert-binds st)) => 0))
        ;; Regression lock: `pre-wired-transient-begin-wave!` MUST NEVER clear `cold-dontneed?`
        ;; across wave multiples of 16 (`wseq = 16, 32, 48, 64`) while `lumi-slab` is attached.
        (let ((stg (make-pre-wired-transient-staging
                     #f 2 128 30 65536 32768 (vector 65536 65536) (vector 32768 32768)
                     96 0 1 2 2 2 0
                     (make-s32vector 2 0) (vector #f #f) (vector #f #f)
                     (vector #f #f) (vector #f #f)
                     0 0 8 0 #f #f (vector #f #f) (make-s32vector 128 -1)
                     0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                     (make-s32vector 30 -1) (make-s32vector 30 -1) (make-s32vector 30 0)
                     (make-s32vector 30 0) (vector #f #f) (make-u8vector 30 0)
                     (make-vector 4 #f) 0 (make-s32vector 30 -1) 0 (make-u8vector 128 0)
                     #f #f #t #t (* 14000 1048576) #f #f slab (vector '() '()) 0 0)))
          (do ((w 0 (fx+ w 1))) ((fx>= w 64))
            (pre-wired-transient-begin-wave! stg)
            (check (pre-wired-transient-staging-cold-dontneed? stg) => #t))
          (check (pre-wired-transient-staging-wave-seq stg) => 64))))))
