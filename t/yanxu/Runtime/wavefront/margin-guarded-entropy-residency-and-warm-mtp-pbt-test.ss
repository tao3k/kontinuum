;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT: Margin-Guarded Orthogonal Live Entropy Residency & Budget-Exact
;;; Tier-2 Staging Ring (`Phase 3` — `MarginGuardedEntropyResidencyAndWarmMtpLaw.lean`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/rate-distortion
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate)

(export margin-guarded-entropy-residency-and-warm-mtp-pbt-test)

(def margin-guarded-entropy-residency-and-warm-mtp-pbt-test
  (test-suite "margin-guarded-entropy-residency-and-warm-mtp-pbt"
    (test-case "P3-1a/1b: RateDistortionContractMixin. margin-guarded fail-closed entropy projection"
      (check (rate-distortion-contract-valid? RateDistortionContractMixin.) => #t)
      (check (.@ RateDistortionContractMixin. min-calm-margin-milli) => 250)
      ;; Fresh + unambiguous margin (>= 250) passes h-mbits through
      (check (.call RateDistortionContractMixin. effective-live-entropy-mbits #t 400 250) => 400)
      (check (.call RateDistortionContractMixin. effective-live-entropy-mbits #t 1200 1800) => 1200)
      ;; Stale, negative entropy, OR narrow ambiguous margin (< 250) snaps 0-wave to -1 ('active)
      (check (.call RateDistortionContractMixin. effective-live-entropy-mbits #f 400 2000) => -1)
      (check (.call RateDistortionContractMixin. effective-live-entropy-mbits #t -10 2000) => -1)
      (check (.call RateDistortionContractMixin. effective-live-entropy-mbits #t 400 249) => -1)
      (check (.call RateDistortionContractMixin. effective-live-entropy-mbits #t 0 0) => -1)
      ;; Verify SlabConvergencePolicy. inherits margin-guarded stratum behavior
      (let* ((h-calm (.call SlabConvergencePolicy. effective-live-entropy-mbits #t 400 1200))
             (h-amb  (.call SlabConvergencePolicy. effective-live-entropy-mbits #t 400 100)))
        (check (.call SlabConvergencePolicy. admit-root-floor-q16 39322 (fx>= h-calm 0) h-calm) => 32768)
        (check (.call SlabConvergencePolicy. admit-root-k-min 8 39322 (fx>= h-calm 0) h-calm) => 2)
        (check (.call SlabConvergencePolicy. admit-root-floor-q16 39322 (fx>= h-amb 0) h-amb) => 39322)
        (check (.call SlabConvergencePolicy. admit-root-k-min 8 39322 (fx>= h-amb 0) h-amb) => 3)
        ;; ZeroUlpExact and ArgmaxInvariant remain 100% immune
        (check (.call SlabConvergencePolicy. admit-root-floor-q16 65536 (fx>= h-calm 0) h-calm) => 65536)
        (check (.call SlabConvergencePolicy. admit-root-k-min 8 65536 (fx>= h-calm 0) h-calm) => 8)
        (check (.call SlabConvergencePolicy. admit-root-floor-q16 52429 (fx>= h-calm 0) h-calm) => 52429)))

    (test-case "P3-1c: Orthogonal EntropyCertificateBridge. updates Over-RAM entropy sink WITHOUT morphing cert"
      (let* ((drv (pre-wired-expert-slab-driver-create #f #f ""))
             (_set (pre-wired-expert-slab-driver-set-certificate! drv BoundedKlCert.))
             (cb  (create-entropy-certificate-bridge
                    caller-floor: BoundedKlCert.
                    slab-drv-opt: #f
                    entropy-slab-drv-opt: drv)))
        (entropy-certificate-bridge-reset! cb BoundedKlCert.)
        (check (pre-wired-expert-slab-driver-live-entropy-mbits drv) => -1)
        (check (pre-wired-expert-slab-driver-cert-kind drv) => 'bounded-kl)
        (check (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) => 45430)
        ;; 1. Calm unambiguous wave: updates live-entropy-mbits to 450, cert stays BoundedKl!
        (entropy-certificate-bridge-observe-wave! cb #t 450 1200)
        (check (pre-wired-expert-slab-driver-live-entropy-mbits drv) => 450)
        (check (pre-wired-expert-slab-driver-cert-kind drv) => 'bounded-kl)
        (check (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) => 45430)
        ;; 2. Narrow-margin wave (`margin = 100 < 250`): snaps live-entropy-mbits to -1 ('active), cert STILL BoundedKl!
        (entropy-certificate-bridge-observe-wave! cb #t 450 100)
        (check (pre-wired-expert-slab-driver-live-entropy-mbits drv) => -1)
        (check (pre-wired-expert-slab-driver-cert-kind drv) => 'bounded-kl)
        (check (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) => 45430)
        ;; 3. High-surprisal spike (`H = 4200`, bridge morphs to ZeroUlpExact internally):
        ;;    Over-RAM drv cert stays decoupled (`BoundedKl`) while live-entropy = 4200 -> `'active`!
        (entropy-certificate-bridge-observe-wave! cb #t 4200 800)
        (check (pre-wired-expert-slab-driver-live-entropy-mbits drv) => 4200)
        (check (pre-wired-expert-slab-driver-cert-kind drv) => 'bounded-kl)
        (check (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) => 45430)
        ;; 4. Stats report `entropy-sink-coupled? = #t`
        (let ((st (entropy-certificate-bridge-stats cb)))
          (check (cdr (assq 'entropy-sink-coupled? st)) => #t))))

    (test-case "P3-2: Budget-exact 128 MiB Tier-2 staging ring expansion (48 -> 64 on <= 2 MiB slices)"
      ;; Qwen4-35B-A3B geometry (~1.85 MiB = 1940000 B slices, 40 layers, 100 hot slots, 11000 MiB budget)
      (let ((sc-qwen (pre-wired-select-adaptive-stage-cap 3200 11000 40 100 1940000 min-sc: 48)))
        (check sc-qwen => 64)
        (check (<= (* sc-qwen 1940000) 134217728) => #t))
      ;; Wide 3.5 MiB slices stay strictly <= 128 MiB (floor(128/3.5) = 36)
      (let ((sc-wide (pre-wired-select-adaptive-stage-cap 3200 11000 40 40 3670016 min-sc: 16)))
        (check (and (fx>= sc-wide 16) (fx<= sc-wide 36)) => #t)
        (check (<= (* sc-wide 3670016) 134217728) => #t))
      ;; Tight UMA budget fails closed to min-sc without exceeding budget-mib
      (let ((sc-tight (pre-wired-select-adaptive-stage-cap 3200 10700 40 100 1940000 min-sc: 16)))
        (check (fx<= sc-tight 64) => #t)
        (check (fx>= sc-tight 16) => #t))
      ;; Elastic Over-RAM GPU-resident L2 ring separates mean `t1-slice-bytes` from max `stg-slice-bytes`
      ;; to expand 40-layer heterogeneous Qwen4 to 320 slots (`8` slots/layer, `<= 768 MiB`),
      ;; degrading cleanly on tight UMA / In-RAM.
      (let ((sc-l2 (pre-wired-select-overram-l2-stage-cap 3150 9225 40 84 256 8 1856000 2250000 min-sc: 48)))
        (check sc-l2 => 320)
        (check (<= (* sc-l2 2250000) (* 768 1048576)) => #t))
      (check (pre-wired-select-overram-l2-stage-cap 3500 5200 40 32 256 8 1856000 2250000 min-sc: 48) => 48)
      (check (fx<= (pre-wired-select-overram-l2-stage-cap 3500 28000 40 256 256 8 1856000 2250000 min-sc: 48) 64) => #t))

    (test-case "P3-5: Pressure-gated Near-RAM clean page-cache preservation vs Deep Over-RAM fail-closed"
      ;; Calm Near-RAM (22.15 GiB on 32 GiB Mac = 69.2% < 90%, press=0, swp=0, avail=12 GiB): preserve clean cache!
      (check (slab-cold-mmap-dontneed-required? (* 22686 1048576) 32768 12000 2048 0 0 90) => #f)
      ;; Deep Over-RAM (22.15 GiB on 16 GiB Mac = 138% >= 90%): strictly enforce MADV_DONTNEED!
      (check (slab-cold-mmap-dontneed-required? (* 22686 1048576) 16384 12000 2048 0 0 90) => #t)
      ;; Any kernel memory pressure, swapout activity, or low headroom (< 4096 MiB): strictly enforce MADV_DONTNEED!
      (check (slab-cold-mmap-dontneed-required? (* 22686 1048576) 32768 12000 4096 1 0 90) => #t)
      (check (slab-cold-mmap-dontneed-required? (* 22686 1048576) 32768 12000 4096 0 1 90) => #t)
      (check (slab-cold-mmap-dontneed-required? (* 22686 1048576) 32768 3072  4096 0 0 90) => #t))))
