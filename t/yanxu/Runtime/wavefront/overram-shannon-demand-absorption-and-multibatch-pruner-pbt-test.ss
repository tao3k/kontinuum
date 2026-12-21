;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `OverRamShannonDemandAbsorptionAndMultiBatchPrunerLaw` (`OS-1..OS-3`):
;;;   - `OS-1`: Shannon Demand-Only Over-RAM Prefill Compaction (zero cold staging on
;;;     sufficient bulk rows, 100% exact spine row, `nw = 1` bound `admitted <= ccap`).
;;;   - `OS-2`: Zero-Waste Prefill Sunk-Read Tier-1 Absorption (CBF zero-eviction cap
;;;     `live_n + fills <= cap - reserve`, artificial throttle refutation, full-slot fail-closed).
;;;   - `OS-3`: Bounded `1 <= B <= 4` Multi-Batch 1-CB Fused `ExactBitplaneLmHeadPruner`
;;;     (`m1`/`m4` admitted under `Q6_K ∧ BoundedKl`, `m8` `B >= 5` & `ZeroUlpExact` rejected).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        :tao3k/kontinuum/runtime/wavefront/epistemic-collapse-moe-fastpath
        :tao3k/kontinuum/runtime/wavefront/pre-wired-overram-and-fastpath)

(export overram-shannon-demand-absorption-and-multibatch-pruner-pbt-test)

(def (make-mock-overram-ctx)
  (make-pre-wired-fastpath-overram-ctx
    #t 'certified #t #t #t '() #t 22686 32768 32 0 0 #f))

(def overram-shannon-demand-absorption-and-multibatch-pruner-pbt-test
  (test-suite "Over-RAM Shannon Demand-Only Prefill, Sunk-Read Tier-1 Absorption, & B=1..4 Fused Pruner (OS-1..OS-3)"

    (test-case "OS-1 / OS-ATK-1..2: Shannon demand-only prefill stages zero bulk cold experts when Tier-1 already covers bulk rows"
      ;; Predicate parity with Lean `overramPrefillBulkRowDeficit`
      (check (overram-prefill-bulk-row-has-deficit? 5 3 0.75 1.0 45430) => #f)
      (check (overram-prefill-bulk-row-has-deficit? 2 3 0.75 1.0 45430) => #t)
      (check (overram-prefill-bulk-row-has-deficit? 5 3 0.50 1.0 45430) => #t)

      ;; End-to-end `pre-wired-overram-prefill-compact!` with B=8, K=4, E=16:
      ;; Experts 0..7 resident in Tier-1 (`e2s >= 0`), experts 8..15 cold (`e2s = -1`).
      ;; Bulk rows 0..6 have 3 hot experts (mass 0.85 >= 0.693) + 1 cold expert (mass 0.15).
      ;; Spine row 7 has 2 hot + 2 cold experts (experts 14, 15).
      (let* ((ctx (make-mock-overram-ctx))
             (B 8) (K 4) (E 16)
             (e2s (make-s32vector E -1))
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.0)))
        (do ((e 0 (+ e 1))) ((>= e 8)) (s32vector-set! e2s e e))
        ;; Bulk rows 0..6: 3 hot (0,1,2 w=0.30,0.30,0.25 = 0.85 >= 0.693) + 1 cold (8+b w=0.15)
        (do ((b 0 (+ b 1))) ((>= b 7))
          (let ((base (* b K)))
            (u32vector-set! ids (+ base 0) 0) (f32vector-set! ws (+ base 0) 0.30)
            (u32vector-set! ids (+ base 1) 1) (f32vector-set! ws (+ base 1) 0.30)
            (u32vector-set! ids (+ base 2) 2) (f32vector-set! ws (+ base 2) 0.25)
            (u32vector-set! ids (+ base 3) (+ 8 b)) (f32vector-set! ws (+ base 3) 0.15)))
        ;; Spine row 7: hot (0, 1) + cold (14, 15) -> MUST remain 100% exact!
        (let ((sbase (* 7 K)))
          (u32vector-set! ids (+ sbase 0) 0)  (f32vector-set! ws (+ sbase 0) 0.35)
          (u32vector-set! ids (+ sbase 1) 1)  (f32vector-set! ws (+ sbase 1) 0.25)
          (u32vector-set! ids (+ sbase 2) 14) (f32vector-set! ws (+ sbase 2) 0.25)
          (u32vector-set! ids (+ sbase 3) 15) (f32vector-set! ws (+ sbase 3) 0.15))
        (let-values (((zw cd rp re ren? pfp)
                      (pre-wired-overram-prefill-compact!
                        ctx B K E ids ws e2s 8 48 45430 7 #t)))
          ;; Bulk rows 0..5 dropped all 6 non-spine cold experts (`8..13`), while bulk row 6
          ;; got a Zero-DRAM Free-Ride on spine-admitted cold expert `14` (`cd = 6, rp = 6`)!
          (check cd => 6)
          (check rp => 6)
          (check ren? => #t)
          ;; Spine row 7 kept BOTH cold experts 14 and 15 untouched (`100%` exact!)
          (check (u32vector-ref ids (+ (* 7 K) 2)) => 14)
          (check (u32vector-ref ids (+ (* 7 K) 3)) => 15)
          ;; Bulk row 6 free-rode on spine expert 14, while bulk row 0 dropped cold expert 8
          (check (u32vector-ref ids (+ (* 6 K) 3)) => 14)
          (check (u32vector-ref ids 3) => E)
          (check (f32vector-ref ws 3) => 0.0))))

    (test-case "OS-2 / OS-ATK-3..4: Anti-swap Over-RAM prefill bind-burst guard preserves CBF and caps sync MTLBuffer binds"
      ;; Over-RAM prefill caps per-wave free fills at base_cap=16 (1,920 vs 5,760 sync binds)
      (check (ect-moe-prefill-active-free-fill-ok? #t 3 0 111 15 #t) => #t)
      (check (ect-moe-prefill-active-free-fill-ok? #t 3 0 111 16 #t) => #f)
      ;; Full Tier-1 (live >= cap - reserve = 107) strictly returns #f (zero evictions!)
      (check (ect-moe-prefill-active-free-fill-ok? #t 3 107 111 0 #t) => #f)
      (check (slab-prefill-active-free-fill-admissible? #t 1 0 111 4 0 16) => #f))

    (test-case "OS-3 / OS-ATK-5..6: Multi-batch 1-CB fused ExactBitplaneLmHeadPruner strictly admits B=1..4 BKL and rejects B>=5 or ZeroUlpExact"
      ;; B=1..4 under Q6_K + BoundedKl + ROI-ok admitted
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 1) => #t)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 2) => #t)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 3) => #t)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 4) => #t)
      ;; B=0 and B>=5 (m8/m16 spill/overflow) unconditionally rejected
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 0) => #f)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 5) => #f)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 6) => #f)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #t 8) => #f)
      ;; ZeroUlpExact (`is-bounded-kl? = #f`) rejected for B=2..4
      (check (lmhead-pruner-fused-batch-admissible? #t #f #t #f #f #t 2) => #f)
      (check (lmhead-pruner-fused-batch-admissible? #t #f #t #f #f #t 4) => #f)
      ;; Hard escape, shortlist active, non-Q6_K, or ROI not ok rejected
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #t #f #t 3) => #f)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #t #t 3) => #f)
      (check (lmhead-pruner-fused-batch-admissible? #f #t #t #f #f #t 3) => #f)
      (check (lmhead-pruner-fused-batch-admissible? #t #t #t #f #f #f 3) => #f))))
