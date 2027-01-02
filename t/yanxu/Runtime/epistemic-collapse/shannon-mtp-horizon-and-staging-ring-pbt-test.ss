;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `SMH-1`:
;;;   Shannon Adaptive MTP Horizon, Split-Ind Over-RAM ROI Policy Selection,
;;;   3-Tensor Disjoint-Slice N:M Actor Fan-out (`cnt >= 1` Async Evict Decoupling),
;;;   and Zero-Extra-RAM Cross-Layer Tier-2 Pre-Wired Staging Ring L2 Victim Cache.
;;;
;;; Grounded 1-to-1 in:
;;;   - `dev/proofs/lean/ShannonEntropyBpat/ShannonMtpHorizonAndStagingRingLaw.lean`
;;;   - `dev/proofs/quint/shannon-entropy-bpat/shannon_mtp_horizon_and_staging_ring_spec.qnt`
;;;   - `dev/proofs/attacks/shannon-mtp-horizon-and-staging-ring-attack.json`

(import :std/test
        :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
                 resolve-idwr-runtime-module-plan
                 idwr-plan-stratum2-regime
                 idwr-plan-overram-quiescent-residency?))

(export shannon-mtp-horizon-and-staging-ring-pbt-test)

(def shannon-mtp-horizon-and-staging-ring-pbt-test
  (test-suite "SMH-1 Shannon Adaptive MTP Horizon & Disjoint-Tensor Tier-2 Staging Ring"

    (test-case "SMH-1a: Right-censored survival bounds and adaptive Renewal-Reward MTP horizon"
      ;; Censored survival invariant across all (dr, n-acc)
      (do ((dr 1 (+ dr 1))) ((> dr 6))
        (do ((n-acc 1 (+ n-acc 1))) ((> n-acc (+ dr 1)))
          (let ((p (mtp-censored-passed dr n-acc))
                (t (mtp-censored-tested dr n-acc)))
            (check (and (>= p 0) (<= p t) (<= t dr) (>= t 1)) => #t))))
      ;; Low-entropy code/JSON expands past mainstream fixed W=1 (B=2) to B=4
      (check (shannon-mtp-adaptive-verify-width 8000 2800 4 3) => 4)
      ;; Medium-entropy code expands to B=3
      (check (shannon-mtp-adaptive-verify-width 6500 2800 4 3) => 3)
      ;; Neutral prior starts conservatively at B=2
      (check (shannon-mtp-adaptive-verify-width 5000 4000 4 3) => 2)
      ;; High-entropy prose contracts strictly to B=1 (refutes blind fixed W=3!)
      (check (shannon-mtp-adaptive-verify-width 2500 4000 4 3) => 1)
      (check (shannon-mtp-adaptive-verify-width 1800 4900 8 3) => 1)
      ;; Zero-entropy forced structural span expands to full min(hw-cap, 1 + max-rollout)
      (check (shannon-mtp-adaptive-verify-width 10000 2800 8 7) => 8)
      (check (shannon-mtp-adaptive-verify-width 10000 2800 4 7) => 4)
      ;; Boundedness across arbitrary parameter grid
      (for-each
        (lambda (p)
          (for-each
            (lambda (d)
              (for-each
                (lambda (hw)
                  (let ((w (shannon-mtp-adaptive-verify-width p d hw 4)))
                    (check (and (>= w 1) (<= w hw) (<= w 5)) => #t)
                    (when (<= p d)
                      (check w => 1))))
                '(1 2 3 4 8)))
            '(500 2000 3500 6000 10000)))
        '(0 1500 3500 6500 8500 10000)))

    (test-case "SMH-1b: Split-Ind Over-RAM selects smoothed OverramMtp policy over 64-wave FastExit"
      (check (overram-mtp-roi-policy-kind #t #t #t #t) => 1)
      (check (overram-mtp-roi-policy-kind #t #t #t #f) => 2)
      (check (overram-mtp-roi-policy-kind #t #t #f #f) => 0)
      (let ((g-split (make-speculative-roi-gate-from-policy (overram-mtp-roi-policy-for #t #t #t #t)))
            (g-nospl (make-speculative-roi-gate-from-policy (overram-mtp-roi-policy-for #t #t #t #f))))
        (check (speculative-roi-gate-min-obs g-split) => 4)
        (check (speculative-roi-gate-min-backoff g-split) => 16)
        (check (speculative-roi-gate-min-obs g-nospl) => 2)
        (check (speculative-roi-gate-min-backoff g-nospl) => 64)
        ;; Two mild misses (`1.15x` base) must NOT lock out Split-Ind Over-RAM MTP!
        (speculative-roi-gate-observe! g-split #t 1 1500.0 113500.0 0.0 100000.0 #f #t 2)
        (speculative-roi-gate-observe! g-split #t 1 1500.0 113500.0 0.0 100000.0 #f #t 2)
        (check (speculative-roi-gate-in-cooldown? g-split) => #f)
        ;; SMH-1e: 3-wave aggregate Renewal-Reward canary survives 1 bimodal miss when aggregate wins!
        (check (speculative-roi-gate-probe-waves g-split) => 3)
        (speculative-roi-gate-arm-canary! g-split)
        (speculative-roi-gate-observe! g-split #t 1 1500.0 118500.0 0.0 100000.0 #f #t 2) ;; wave 1 miss (120ms / 1 tok)
        (speculative-roi-gate-observe! g-split #t 2 1500.0 118500.0 0.0 100000.0 #f #t 2) ;; wave 2 hit  (120ms / 2 tok)
        (speculative-roi-gate-observe! g-split #t 2 1500.0 118500.0 0.0 100000.0 #f #t 2) ;; wave 3 hit  (360ms / 5 tok = 72ms <= 102ms!)
        (check (speculative-roi-gate-in-cooldown? g-split) => #f)
        ;; Yet 1-wave Shannon oracle-impossible canary (`raw-t > 2 * thr`) STILL exits immediately!
        (speculative-roi-gate-arm-canary! g-split)
        (speculative-roi-gate-observe! g-split #t 1 1500.0 260000.0 0.0 100000.0 #f #t 2)
        (check (speculative-roi-gate-in-cooldown? g-split) => #t)))

    (test-case "SMH-1c: Single cold expert (miss-cnt=1) decouples MADV_DONTNEED and fans out 3-way"
      (check (actor-staging-decouple-evict? #t 1 #t) => #t)
      (check (actor-staging-decouple-evict? #t 0 #t) => #f)
      (check (actor-staging-decouple-evict? #t 1 #f) => #f)
      ;; Single cold expert with async evict actor -> 3 disjoint (gate, up, down) Actor tasks
      (check (actor-staging-3tensor-fanout 1 12 1 #f) => 3)
      (check (actor-staging-3tensor-fanout 2 12 1 #f) => 6)
      (check (actor-staging-3tensor-fanout 8 12 1 #f) => 12)
      ;; CE-8 guard: synchronous MADV_DONTNEED strictly serializes to <= 1 worker
      (check (actor-staging-3tensor-fanout 1 12 1 #t) => 1)
      (check (actor-staging-3tensor-fanout 8 12 1 #t) => 1)
      ;; Zero misses -> 0 workers
      (check (actor-staging-3tensor-fanout 0 12 1 #f) => 0)
      ;; Direct F_NOCACHE pread bypasses vm_map mutations on Deep Over-RAM
      (check (actor-staging-direct-nocache-vm-map-free? #t #t) => #t)
      (check (actor-staging-direct-nocache-vm-map-free? #t #f) => #f)
      (check (actor-staging-direct-nocache-vm-map-free? #f #t) => #f))

    (test-case "SMH-1d: Zero-extra-RAM Tier-2 staging ring hit & 3-domain QSBR WAR safety"
      (check (staging-ring-extra-wired-bytes 48 48) => 0)
      (check (staging-ring-hit-admissible? 5 42 5 42) => #t)
      (check (staging-ring-hit-admissible? 5 42 6 42) => #f)
      (check (staging-ring-hit-admissible? -1 -1 -1 -1) => #f)
      ;; WAR safety: unpinned AND slot-gpu-ep <= completed-ep
      (check (staging-ring-write-slot-safe? #f 9 9) => #t)
      (check (staging-ring-write-slot-safe? #f 5 9) => #t)
      ;; Reject in-flight GPU slot or same-wave pinned slot
      (check (staging-ring-write-slot-safe? #f 10 9) => #f)
      (check (staging-ring-write-slot-safe? #t 5 9) => #f))

    (test-case "M=2 initial seed width & strict neural-origin attribution"
      ;; Anchor Wave 1 at B=2 so zero-barrier M=2 fast path is measured before any B=3 probe
      (check (shannon-mtp-initial-seed-width 4 2 #t) => 2)
      (check (shannon-mtp-initial-seed-width 4 3 #t) => 2)
      (check (shannon-mtp-initial-seed-width 4 1 #t) => 2)
      (check (shannon-mtp-initial-seed-width 4 2 #f) => 2)
      (check (shannon-mtp-initial-seed-width 2 2 #t) => 2)
      (check (shannon-mtp-initial-seed-width 1 2 #t) => 1)
      ;; Strict neural-origin attribution: 0 neural drafts NEVER attributed to 'mtp
      (check (mtp-effective-draft-source 2 3) => 'mtp)
      (check (mtp-effective-draft-source 1 2) => 'mtp)
      (check (mtp-effective-draft-source 0 4) => 'other)
      (check (mtp-effective-draft-source 0 1) => 'none)
      ;; Over-RAM linear MTP purity, cap-monotonic warm turn admission, & M=4 active floor
      (check (overram-linear-mtp-aux-graft-admissible? #t #t #t) => #f)
      (check (overram-linear-mtp-aux-graft-admissible? #f #t #t) => #t)
      (check (overram-split-ind-mtp-turn-admissible? #t #t #t #t 41 84 256) => #t)
      (check (overram-split-ind-mtp-turn-admissible? #t #t #t #t 41 128 256) => #t)
      (check (overram-split-ind-mtp-turn-admissible? #t #t #t #t 50 128 256) => #t)
      (check (overram-split-ind-mtp-turn-admissible? #t #t #t #t 16 84 256) => #f)
      (check (overram-split-ind-mtp-turn-admissible? #t #t #f #t 80 84 256) => #f)
      (check (overram-split-ind-mtp-active-rollout-floor #t #t #t #t 2 1) => 2)
      (check (overram-split-ind-mtp-active-rollout-floor #t #t #t #f 2 1) => 1)
      ;; Tight UMA envelope (`cap = 76 / 256 = 29.7%`): rejects cold boot (`16`), wakes once warmed (`52`)!
      (check (overram-split-ind-warm-residency? 16 76 256) => #f)
      (check (overram-split-ind-warm-residency? 52 76 256) => #t)
      (check (overram-midturn-residency-canary-wake? #t #t #t #f 16 52 76 256) => #t)
      (check (overram-midturn-residency-canary-wake? #t #t #t #t 16 52 76 256) => #f))

    (test-case "Affine-Cost Renewal-Reward MTP Horizon rescues B=4 from B=2 entry-cost collapse"
      ;; Counterexample: entryBp=4500, margBp=1800, pBp=6200 -> B=2 dips below B=1 (16200 < 16300),
      ;; naive c_0=0 model (delta=4050) collapses to B=2, while affine model climbs to B=4 (22427 > 19900).
      (check (shannon-mtp-adaptive-verify-width 6200 4050 4 3) => 2)
      (check (shannon-mtp-adaptive-verify-width-affine 6200 4500 1800 4 3) => 4)
      ;; High entropy still contracts cleanly to B=1; zero entropy expands to hw-cap.
      (check (shannon-mtp-adaptive-verify-width-affine 2500 4500 1800 4 3) => 1)
      (check (shannon-mtp-adaptive-verify-width-affine 10000 4500 1800 4 3) => 4)
      ;; Bounded inside [1 .. min(hw-cap, 1 + max-rollout)] across grid.
      (for-each
        (lambda (p)
          (for-each
            (lambda (e)
              (for-each
                (lambda (m)
                  (let ((w (shannon-mtp-adaptive-verify-width-affine p e m 4 3)))
                    (check (and (fx>= w 1) (fx<= w 4)) => #t)))
                '(500 1800 3500 6000)))
            '(0 2500 4500 9000)))
        '(0 2500 5000 6200 8500 10000)))

    (test-case "SMH-8b: Empirical Piecewise Renewal-Reward MTP Horizon unifies convex M=2 and concave M=4 silicon"
      ;; Convex M=2 silicon (`Qwen4-35B-A3B`: c2=13126 bp, c3=18711 bp): B=2 beats B=3 at 44% and 60%,
      ;; expands to B=3 at 92%, contracts to B=1 at 20%.
      (check (shannon-mtp-adaptive-verify-width-piecewise 4400 13126 18711 4 2 #t) => 2)
      (check (shannon-mtp-adaptive-verify-width-piecewise 6000 13126 18711 4 2 #t) => 2)
      (check (shannon-mtp-adaptive-verify-width-piecewise 9200 13126 18711 4 2 #t) => 3)
      (check (shannon-mtp-adaptive-verify-width-piecewise 2000 13126 18711 4 2 #t) => 1)
      (check (shannon-mtp-adaptive-verify-width-piecewise 6000 13126 18711 4 2 #f) => 2)
      ;; Concave M=4 silicon (`c2=14800 >= 14500`, `c3=15000`, `p=6500`): probes and locks onto B=3.
      (check (shannon-mtp-adaptive-verify-width-piecewise 6500 14800 15000 4 2 #f) => 3)
      (check (shannon-mtp-adaptive-verify-width-piecewise 6500 14800 15000 4 2 #t) => 3)
      ;; Bounded across full grid
      (for-each
        (lambda (p)
          (for-each
            (lambda (c2)
              (for-each
                (lambda (obs?)
                  (let ((w (shannon-mtp-adaptive-verify-width-piecewise p c2 18711 4 3 obs?)))
                    (check (and (fx>= w 1) (fx<= w 4)) => #t)))
                '(#f #t)))
            '(12000 13126 14800 18000)))
        '(0 2000 4400 6000 7500 9200 10000)))

    (test-case "Empirical direct-us Renewal-Reward MTP horizon refutes 1-layer step-2 collapse, preserves non-Split-Ind cap, and extends pure-linear spine tips"
      ;; Degraded 1-layer step-2 (e2=1820/71ms vs e3=1860/95ms) -> locks onto B=2!
      (check (shannon-mtp-adaptive-verify-width-direct-us 8000 1820 1860 1900 71000 95000 115000 4 3) => 2)
      ;; Genuine multi-step yield (e2=1820/71ms, e3=2500/85ms, e4=3050/96ms) -> unlocks B=4!
      (check (shannon-mtp-adaptive-verify-width-direct-us 8000 1820 2500 3050 71000 85000 96000 4 3) => 4)
      (check (shannon-mtp-adaptive-verify-width-direct-us 8000 1820 2500 2650 71000 85000 96000 4 3) => 3)
      ;; Moderate prose (p=60%, t3=0) does not waste speculative B=3 probe; high p=80% probes B=3
      (check (shannon-mtp-adaptive-verify-width-direct-us 6000 1600 0 0 71000 0 0 4 3) => 2)
      (check (shannon-mtp-adaptive-verify-width-direct-us 8000 1820 0 0 71000 0 0 4 3) => 3)
      ;; SMH-12 non-convex M=4 quantum witness (t2=69.6ms, t3=82.6ms dip, t4=56.5ms):
      ;; refuses B=4 cold probe at p=78% (< 85%, preventing 1-layer blk.40 step-3 miss blowup!),
      ;; probes B=4 at p >= 85%, and locks onto B=4 whenever observed e4/t4 beats e2/t2 & e3/t3!
      (check (shannon-mtp-adaptive-verify-width-direct-us 7800 1750 1900 0 69558 82628 0 4 3) => 2)
      (check (shannon-mtp-adaptive-verify-width-direct-us 8500 1750 1900 0 69558 82628 0 4 3) => 4)
      (check (shannon-mtp-adaptive-verify-width-direct-us 7800 1750 1900 2200 69558 82628 56471 4 3) => 4)
      ;; Exact scale invariance (2x latencies -> identical decision)
      (check (shannon-mtp-adaptive-verify-width-direct-us 8000 1820 2500 3050 142000 170000 192000 4 3) => 4)
      ;; Split-Ind Over-RAM preserves profile rollout cap on 1-layer MTP sidecars
      (check (overram-split-ind-effective-rollout-cap #t #t #t #t 2) => 2)
      (check (overram-split-ind-effective-rollout-cap #t #t #t #f 2) => 2)
      ;; Pure-linear spine-tip extension rejects tree branches and prefix mismatches
      (check (overram-linear-spine-tip-extend-count 1 6 2 6 #t) => 0)
      (check (overram-linear-spine-tip-extend-count 0 6 2 6 #f) => 0)
      (check (overram-linear-spine-tip-extend-count 0 6 2 6 #t) => 4)
      (check (overram-linear-spine-tip-extend-count 0 8 3 6 #t) => 3))

    (test-case "SMH-2d: Over-RAM quiescent residency admits elastic-overram-vmm-pool and overram-capsule-ring"
      ;; Calm Over-RAM (`32 GiB` host, `14.5 GiB` avail, `22 GiB` routed file, `ΔSwap=0`) ->
      ;; selects `'elastic-overram-vmm-pool` AND admits quiescent premount/post-turn residency!
      (let ((p-elastic (resolve-idwr-runtime-module-plan
                         inram-strided?: #f
                         elastic-vmm-pool?: #t
                         avail-ram-mib: 14500
                         routed-full-mib: 22000
                         spine-mib: 3500
                         n-layers: 40
                         n-experts: 256
                         top-k: 8
                         delta-swapouts: 0
                         pressure-level: 0))
            (p-capsule (resolve-idwr-runtime-module-plan
                         inram-strided?: #f
                         elastic-vmm-pool?: #f
                         avail-ram-mib: 14500
                         routed-full-mib: 22000
                         spine-mib: 3500
                         n-layers: 40
                         n-experts: 256
                         top-k: 8
                         delta-swapouts: 1
                         pressure-level: 1))
            (p-inram   (resolve-idwr-runtime-module-plan
                         inram-strided?: #t
                         avail-ram-mib: 24000
                         routed-full-mib: 14000
                         spine-mib: 2000
                         n-layers: 30
                         n-experts: 128
                         top-k: 8)))
        (check (idwr-plan-stratum2-regime p-elastic) => 'elastic-overram-vmm-pool)
        (check (idwr-plan-overram-quiescent-residency? p-elastic) => #t)
        (check (idwr-plan-stratum2-regime p-capsule) => 'overram-capsule-ring)
        (check (idwr-plan-overram-quiescent-residency? p-capsule) => #t)
        (check (idwr-plan-stratum2-regime p-inram) => 'inram-strided)
        (check (idwr-plan-overram-quiescent-residency? p-inram) => #f)
        (check (idwr-plan-overram-quiescent-residency? #f) => #f)))))
