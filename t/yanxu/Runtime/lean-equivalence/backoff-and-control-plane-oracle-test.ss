;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Q3 Atomic Swap, Entropy Backoff
;;; Control & Smooth Control-Plane Laws (18 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/backoff-and-control-plane-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export backoff-and-control-plane-oracle-test
        step-backoff-and-control-plane-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-backoff-and-control-plane-oracle! rng chk!)
  (let* ((cl? (fx= (oracle-next! rng 8) 0)) (pf? (fx= (oracle-next! rng 8) 0))
         (q2s? (not (fx= (oracle-next! rng 8) 0))) (cfrk (oracle-next! rng 4))
         (prs (if (fx= (oracle-next! rng 6) 0) 1 0)) (swp (if (fx= (oracle-next! rng 6) 0) 1 0))
         (ov? (not (fx= (oracle-next! rng 8) 0))) (iq4? (fx= (oracle-next! rng 5) 0))
         (iq2? (fx= (oracle-next! rng 5) 0))
         (q2c (oracle-pick! rng '#(0 16 64 119 128)))
         (q2l (if (fx> q2c 0) (oracle-next! rng (fx+ q2c 1)) 0))
         (inq? (oracle-bool! rng)) (islt (oracle-next! rng 140)) (hf? (oracle-bool! rng)))
    (chk! "kont_eq_pcs_t1_q3_atomic_swap"
          (ewm.pcs-t1-q3-atomic-swap-action cl? pf? q2s? cfrk prs swp ov? iq4? iq2? q2c q2l inq? islt hf?)
          cl? pf? q2s? cfrk prs swp ov? iq4? iq2? q2c q2l inq? islt hf?))
  (let ((f16? (oracle-bool! rng)) (t8 (fx+ 800 (oracle-next! rng 5600)))
        (t16  (fx+ 800 (oracle-next! rng 5600))) (obs (fx+ 500 (oracle-next! rng 6200))))
    (chk! "kont_eq_pcs_unbiased_tau16_milli" (ewm.pcs-unbiased-tau16-observe-milli f16? t8 t16 obs) f16? t8 t16 obs))
  (let ((oov? (oracle-bool! rng)) (kt (oracle-next! rng 131072))
        (vs   (oracle-pick! rng '#(128 1024 32768 100000 131072 151936 262144)))
        (bcap (oracle-pick! rng '#(0 8192 16384 32768 49152 65536 98304))))
    (chk! "kont_eq_pcs_compact_draft_frspec_k" (ewm.pcs-compact-draft-frspec-k oov? kt vs bcap) oov? kt vs bcap))
  (let ((st (oracle-next! rng 32))
        (op (if (fx= (oracle-next! rng 4) 0) 0 (fx+ 1 (oracle-next! rng 256))))
        (np (oracle-next! rng 128)))
    (chk! "kont_eq_pcs_topic_shift_cal_reset" (ewm.pcs-topic-shift-cal-reset-required? st op np) st op np))
  (let ((pr (oracle-next! rng 16)) (bc (oracle-next! rng 16)) (lv? (oracle-bool! rng))
        (lh (oracle-next! rng 3000)) (bh (oracle-next! rng 3000)))
    (chk! "kont_eq_ebc_calm_backoff_wakeup" (ewm.ebc-calm-backoff-wakeup-admissible? pr bc lv? lh bh) pr bc lv? lh bh))
  (let ((hs? (oracle-bool! rng)) (hp? (oracle-bool! rng)) (pn (oracle-next! rng 100)) (lpn (oracle-next! rng 100)))
    (chk! "kont_eq_ebc_dual_sensor_poll_source" (ewm.ebc-dual-sensor-poll-source hs? hp? pn lpn) hs? hp? pn lpn))
  (let ((rlm? (oracle-bool! rng)) (bs (oracle-next! rng 64)) (ft? (oracle-bool! rng)))
    (chk! "kont_eq_ebc_tap_prefill_pending" (ewm.ebc-tap-prefill-pending-admissible? rlm? bs ft?) rlm? bs ft?))
  (let ((ovf? (fx= (oracle-next! rng 4) 0))
        (vsz  (oracle-pick! rng '#(0 1024 32768 65536 131072 151936 262144)))
        (surv (if (fx= (oracle-next! rng 3) 0) (oracle-next! rng 2048) (oracle-next! rng 65536))))
    (chk! "kont_eq_ebc_pruner_roofline_survivor" (ewm.ebc-pruner-roofline-survivor-admissible? ovf? surv vsz) ovf? surv vsz))
  (let ((rzm? (oracle-bool! rng)) (sunk? (oracle-bool! rng)) (aw (oracle-next! rng 18))
        (p1 (oracle-next! rng 1100)) (cal (fx+ 20000 (oracle-next! rng 80000)))
        (t2 (fx+ 900 (oracle-next! rng 900))) (co (oracle-next! rng 2500)))
    (chk! "kont_eq_ebc_calibrated_sunk_cost_b2"
          (ewm.ebc-calibrated-sunk-cost-b2-admissible? rzm? sunk? aw p1 cal t2 co) rzm? sunk? aw p1 cal t2 co))
  (let ((ie? (oracle-bool! rng)) (cc (oracle-next! rng 8)) (cp (oracle-next! rng 16)))
    (chk! "kont_eq_ebc_resident_backoff_pause" (ewm.ebc-resident-backoff-emit-pause ie? cc cp) ie? cc cp))
  (let* ((q3s? (not (fx= (oracle-next! rng 4) 0))) (q2s? (not (fx= (oracle-next! rng 5) 0)))
         (tram (oracle-pick! rng '#(0 16384 24576 32768 49152 65536)))
         (av   (if (fx= tram 0) 0 (oracle-next! rng (fx+ tram 1))))
         (bfl  (oracle-next! rng 10000)) (bsg (oracle-next! rng 8000)) (bc (oracle-next! rng 32))
         (nl   (oracle-pick! rng '#(0 24 30 40 48))) (ne (oracle-pick! rng '#(16 64 128 256)))
         (q2k  (oracle-pick! rng '#(0 1360 1986 2048))) (q4k (fx+ q2k (oracle-next! rng 1600)))
         (prs  (if (fx= (oracle-next! rng 6) 0) 1 0)) (swp (if (fx= (oracle-next! rng 6) 0) 1 0)))
    (chk! "kont_eq_cps_smooth_pyramid_budget_mib"
          (ewm.smooth-pyramid-tier-budget-mib q3s? q2s? tram av bfl bsg bc nl ne q4k q2k prs swp)
          q3s? q2s? tram av bfl bsg bc nl ne q4k q2k prs swp))
  (let* ((q3s? (not (fx= (oracle-next! rng 5) 0))) (q2s? (not (fx= (oracle-next! rng 5) 0)))
         (sm   (oracle-next! rng 16000)) (bc (oracle-next! rng 32))
         (nl   (oracle-pick! rng '#(0 24 30 40))) (ne (oracle-pick! rng '#(16 64 128 256)))
         (q2k  (oracle-pick! rng '#(0 1360 1986))) (q3k (fx+ q2k (oracle-next! rng 1200))))
    (chk! "kont_eq_cps_smooth_pyramid_full_cov"
          (ewm.smooth-pyramid-tier-full-coverage? q3s? q2s? sm bc nl ne q3k q2k) q3s? q2s? sm bc nl ne q3k q2k))
  (let* ((q3s? (not (fx= (oracle-next! rng 5) 0))) (q2s? (not (fx= (oracle-next! rng 5) 0)))
         (sm   (oracle-next! rng 16000)) (bc (oracle-next! rng 32))
         (nl   (oracle-pick! rng '#(0 24 30 40))) (ne (oracle-pick! rng '#(16 64 128 256)))
         (tk   (oracle-pick! rng '#(2 4 8))) (q2k (oracle-pick! rng '#(0 1360 1986)))
         (q3k  (fx+ q2k (oracle-next! rng 900))) (q4k (fx+ q3k (oracle-next! rng 900)))
         (ws   (oracle-next! rng 260)))
    (chk! "kont_eq_cps_smooth_pyramid_part_packed"
          (ewm.smooth-pyramid-tier-partition-packed q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)
          q3s? q2s? sm bc nl ne tk q4k q3k q2k ws))
  (let ((hc? (oracle-bool! rng)) (ex? (oracle-bool! rng)) (hd? (oracle-bool! rng))
        (df? (oracle-bool! rng)) (tp? (oracle-bool! rng)) (rk (oracle-next! rng 4)))
    (chk! "kont_eq_cps_runner_asym_bkl_admit"
          (ewm.runner-asym-bkl-attach-admissible? hc? ex? hd? df? tp? rk) hc? ex? hd? df? tp? rk))
  (let ((hv? (oracle-bool! rng)) (hc? (oracle-bool! rng)) (zm? (oracle-bool! rng))
        (op? (oracle-bool! rng)) (rp? (oracle-bool! rng)) (va (oracle-next! rng 4)) (ca (oracle-next! rng 4)))
    (chk! "kont_eq_cps_cooldown_skip_inc_admit"
          (ewm.dflash-cooldown-skip-increment-admissible? hv? hc? zm? op? rp? va ca) hv? hc? zm? op? rp? va ca))
  (let ((hp? (oracle-bool! rng)) (prev (oracle-next! rng 130)) (dst (oracle-next! rng 130))
        (cap (oracle-next! rng 130)) (rok? (oracle-bool! rng)) (iq4? (oracle-bool! rng)))
    (chk! "kont_eq_cps_q2_slab_mutation_guard"
          (ewm.q2-slab-mutation-guard-packed hp? prev dst cap rok? iq4?) hp? prev dst cap rok? iq4?))
  (let ((lane (oracle-next! rng 4)) (slv? (oracle-bool! rng))
        (vsz  (oracle-pick! rng '#(0 32000 65536 131072 151936 262144)))
        (kfr  (oracle-pick! rng '#(0 8192 16384 32768 65536 88064 262144))))
    (chk! "kont_eq_cps_shortlist_tau_prior_active"
          (ewm.dflash-shortlist-tau-prior-active? lane slv? kfr vsz) lane slv? kfr vsz))
  (let* ((ckc (oracle-next! rng 5))
         (cks (vector-ref '#(bounded-kl argmax-invariant zero-ulp-exact custom-q16 unknown-cert) ckc))
         (flq (oracle-pick! rng '#(0 39322 45430 52428 52429 58982 65535 65536 70000))))
    (chk! "kont_eq_cps_slab_cert_kind_floor_rank" (ewm.slab-cert-kind-and-floor->rank cks flq) ckc flq)))

(register-lean-equivalence-suite! 'backoff-and-control-plane 18 step-backoff-and-control-plane-oracle!)

(def backoff-and-control-plane-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Entropy Backoff & Smooth Control Plane"
    (test-case "18 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'backoff-and-control-plane 18 step-backoff-and-control-plane-oracle! 10000)))))
