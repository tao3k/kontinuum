;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 36 (`BE-1a..1e` & `RED-NEG-BE-1..8`):
;;; Belady-Safe UMA Working-Set Envelope, Zero-Eviction Two-Tier Hot-Core ×
;;; Shared Pre-Wired Transient Staging Ring & Prefill/Decode Envelope Co-Routing
;;; (`t/yanxu/Std/belady-moe-envelope-residency-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-residency-corouting
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency)

(export belady-moe-envelope-residency-pbt-test)

(def (%mk-seeded-pool (cap : :fixnum) (res-eids : :list))
  (let ((p (create-pre-wired-pool-state 30 128 8 slice-bytes: 3345408 dense-and-kv-mib: 2005
                                        um2a-wired-budget-mib: 7500 cap-per-layer: cap)))
    (pre-wired-pool-activate-pools! p)
    (when (pair? res-eids)
      (pre-wired-pool-plan-wave! p 0 res-eids 1 #f)
      (pre-wired-pool-mark-wave-submitted! p 0 res-eids 1)
      (pre-wired-pool-complete-epoch! p 1))
    p))

(def belady-moe-envelope-residency-pbt-test
  (test-suite "Constitutional Law 36: Belady-Safe UMA Working-Set Envelope & Two-Tier Staging (BE-1a..1e)"

    (test-case "BE-1a: Live M2 Pro headroom yields C_env=37..48 inside anti-swap budget & clamps under pressure"
      (let* ((bud (belady-safe-budget-mib 9126 1638 21300 4901 0 0))
             (cap (belady-safe-envelope-cap 30 128 8 3345408 1954 51 9126 1638 21300 4901 0 0))
             (cap-hi (belady-safe-envelope-cap 30 128 8 3345408 1954 51 12000 1638 21300 4901 0 0))
             (tot (belady-total-envelope-mib 30 cap 3345408 1954 51)))
        (check cap => 37)
        (check cap-hi => 48)
        (check (<= bud (- 9126 1638)) => #t)
        (check (<= tot bud) => #t)
        (check (<= cap 128) => #t))
      ;; RED-NEG-BE-2: critical pressure or active swapout fails closed to <= topK (8)
      (let ((cap-swp (belady-safe-envelope-cap 30 128 8 3345408 1954 51 9126 1638 21300 4901 0 12))
            (cap-crt (belady-safe-envelope-cap 30 128 8 3345408 1954 51 9126 1638 21300 4901 2 0)))
        (check cap-swp => 8)
        (check cap-crt => 8)))

    (test-case "BE-1b: Single-use cold miss takes transient bypass (0 Hot-Core evictions) & WAR safety"
      (check (belady-classify-cold-miss 4 1 3 2 10 10 #f) => 'fill-free-hot-core)
      ;; RED-NEG-BE-3: single-use cold miss NEVER evicts Hot-Core!
      (check (belady-classify-cold-miss 0 1 3 2 10 10 #f) => 'stage-transient-bypass)
      (check (belady-classify-cold-miss 0 4 3 2 10 10 #f) => 'stage-transient-bypass)
      ;; Hysteresis met + quiesced + unpinned -> promote
      (check (belady-classify-cold-miss 0 5 3 2 10 10 #f) => 'promote-hot-core)
      ;; Unquiesced GPU epoch (11 > 10) or pinned -> bypass!
      (check (belady-classify-cold-miss 0 10 3 2 11 10 #f) => 'stage-transient-bypass)
      (check (belady-classify-cold-miss 0 10 3 2 10 10 #t) => 'stage-transient-bypass)
      ;; Staging WAR safety & nw=1 single micro-wave fast-path
      (check (belady-staging-write-safe? 12 16 10 10) => #t)
      ;; RED-NEG-BE-4: overwrite before GPU completion rejected!
      (check (belady-staging-write-safe? 12 16 11 10) => #f)
      (check (belady-staging-write-safe? 17 16 10 10) => #f)
      (check (belady-two-tier-microwave-count 0 16) => 1)
      (check (belady-two-tier-microwave-count 16 16) => 1)
      (check (belady-two-tier-microwave-count 17 16) => 2))

    (test-case "BE-1c & BE-1d: ZeroUlpExact exact, cold-fill exact, warm prefill Top-1 & L1 conserved"
      ;; RED-NEG-BE-5: ZeroUlpExact (alpha=0) exact across BOTH prefill and decode
      (check (belady-effective-row-floor-q16 0 41 5 1 53 53 #t) => +hr-q16-one+)
      (check (belady-effective-row-floor-q16 0 8  3 1 53 53 #f) => +hr-q16-one+)
      ;; Cold-fill prefill (< 75% Hot-Core) exact
      (check (belady-effective-row-floor-q16 34499 41 5 1 20 53 #t) => +hr-q16-one+)
      ;; Warm prefill (>= 75% Hot-Core) bounded in [49152, 64225]
      (let ((wfl (belady-effective-row-floor-q16 34499 41 5 1 53 53 #t)))
        (check (and (>= wfl +be-prefill-min-floor-q16+) (<= wfl +hr-floor-max-q16+)) => #t))
      ;; Speculative spine row b=0 ALWAYS exact (RED-NEG-BE-7)
      (check (belady-effective-row-floor-q16 34499 8 0 1 53 53 #f) => +hr-q16-one+)
      (check (< (belady-effective-row-floor-q16 34499 8 1 1 53 53 #f) +hr-q16-one+) => #t)

      ;; Warm prefill batch pruning: Top-1 is COLD (eid 99, w=0.35), 4 resident (1..4, w=0.14 each),
      ;; 3 cold tail (100,101,102, w=0.03 each). Top-1 MUST be preserved + 4 resident preserved = 0.91 >= 0.80 -> 3 cold tail pruned + L1 conserved!
      (let* ((p   (%mk-seeded-pool 53 '(1 2 3 4)))
             (ids (u32vector 99 1 2 3 4 100 101 102))
             (ws  (f32vector 0.35 0.14 0.14 0.14 0.14 0.03 0.03 0.03)))
        (let-values (((zw cd rp re ren? pfp)
                      (belady-prune-envelope-batch! p 0 1 8 128 ids ws 34499 53 53 4 #t 1)))
          (check zw => 0)
          (check cd => 3)
          (check rp => 1)
          (check pfp => 3)
          (check ren? => #t)
          ;; Top-1 cold needle expert 99 MUST survive!
          (check (u32vector-ref ids 0) => 99)
          ;; All 4 resident Hot-Core experts MUST survive!
          (check (u32vector-ref ids 1) => 1)
          (check (u32vector-ref ids 4) => 4)
          ;; Cold tail pruned to sentinel 128
          (check (u32vector-ref ids 5) => 128)
          ;; Exact L1 mass conservation (orig sum = 1.00)
          (let ((s (let lp ((k 0) (acc 0.0))
                     (if (= k 8) acc (lp (+ k 1) (fl+ acc (f32vector-ref ws k)))))))
            (check (< (flabs (fl- s 1.0)) 1e-5) => #t))))

      ;; ZeroUlpExactCert prefill NEVER drops any cold expert
      (let* ((p   (%mk-seeded-pool 53 '(1 2 3 4)))
             (ids (u32vector 99 1 2 3 4 100 101 102))
             (ws  (f32vector 0.35 0.14 0.14 0.14 0.14 0.03 0.03 0.03)))
        (let-values (((zw cd rp re ren? pfp)
                      (belady-prune-envelope-batch! p 0 1 8 128 ids ws 0 53 53 4 #t 1)))
          (check cd => 0)
          (check pfp => 0)
          (check re => 1)
          (check ren? => #f))))

    (test-case "BE-1e & RED-NEG-BE-1..8: Compliance oracle & master system certificate"
      (let ((row-ok (belady-row-compliant? 34499 41 5 1 37 37 #t 4 8 3 5 3 0 0 0 1000 820 #t))
            (pf-ok  (belady-corouter-prefetch-safe? 4 4 4 0 0)))
        (check row-ok => #t)
        (check pf-ok => #t)
        (check (belady-envelope-system-certified?
                 30 128 8 3345408 1954 51 37 16 9126 1638 21300 4901 0 0 0 0 12 10 10 row-ok pf-ok)
               => #t)
        ;; RED-NEG-BE-1: envCap=80 exceeds budget
        (check (belady-envelope-system-certified?
                 30 128 8 3345408 1954 51 80 16 9126 1638 21300 4901 0 0 0 0 12 10 10 row-ok pf-ok)
               => #f)
        ;; RED-NEG-BE-3: single cold evicts hot core
        (check (belady-envelope-system-certified?
                 30 128 8 3345408 1954 51 37 16 9126 1638 21300 4901 0 0 1 0 12 10 10 row-ok pf-ok)
               => #f)
        ;; RED-NEG-BE-5: ZeroUlpExact drops cold expert
        (check (belady-row-compliant? 0 41 5 1 53 53 #t 4 8 3 7 1 0 0 0 1000 950 #t) => #f)
        ;; RED-NEG-BE-6: Top-1 dominant expert dropped
        (check (belady-row-compliant? 34499 41 5 1 53 53 #t 4 8 3 5 3 0 1 0 1000 820 #t) => #f)
        ;; RED-NEG-BE-7: Speculative spine row b=0 pruned
        (check (belady-row-compliant? 34499 8 0 1 53 53 #f 4 8 3 7 1 0 0 0 1000 920 #t) => #f)
        ;; RED-NEG-BE-8: Unbounded or evicting prefetch rejected
        (check (belady-corouter-prefetch-safe? 6 6 4 0 0) => #f)
        (check (belady-corouter-prefetch-safe? 4 4 4 1 0) => #f)))))
