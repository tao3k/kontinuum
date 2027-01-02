;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Tri-Tier Pyramid, Zero-Pingpong
;;; Resident DFlash & Adaptive Coalesced Speculative Partition Laws (18 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/tri-tier-and-zero-pingpong-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export tri-tier-and-zero-pingpong-oracle-test
        step-tri-tier-and-zero-pingpong-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-tri-tier-and-zero-pingpong-oracle! rng chk!)
  (let* ((q3s? (oracle-bool! rng)) (q2s? (oracle-bool! rng))
         (tram (fx* 1024 (fx+ 8 (oracle-next! rng 64))))
         (av   (fxmin tram (fx* 512 (oracle-next! rng 96))))
         (bfl  (fx* 256 (fx+ 4 (oracle-next! rng 24))))
         (bsg  (fx* 128 (oracle-next! rng 32))) (bc (oracle-next! rng 48))
         (nl   (fx+ 1 (oracle-next! rng 48))) (ne (fx+ bc (oracle-next! rng 160)))
         (q2k  (fx+ 64 (oracle-next! rng 2560))) (q4k (fx+ q2k (oracle-next! rng 3072)))
         (prs  (if (fx= (oracle-next! rng 6) 0) 1 0))
         (swp  (if (fx= (oracle-next! rng 6) 0) 1 0)))
    (chk! "kont_eq_ttp_pyramid_budget_mib"
          (ewm.ttp-pyramid-surge-budget-mib q3s? q2s? tram av bfl bsg bc nl ne q4k q2k prs swp)
          q3s? q2s? tram av bfl bsg bc nl ne q4k q2k prs swp))
  (let* ((q3s? (oracle-bool! rng)) (q2s? (oracle-bool! rng))
         (sm   (fx* 256 (oracle-next! rng 48))) (bc (oracle-next! rng 32))
         (nl   (fx+ 1 (oracle-next! rng 40))) (ne (fx+ bc (fx+ 1 (oracle-next! rng 140))))
         (tk   (fx+ 1 (oracle-next! rng 16))) (q2k (fx+ 64 (oracle-next! rng 2048)))
         (q3k  (fx+ q2k (fx+ 1 (oracle-next! rng 1024))))
         (q4k  (fx+ q3k (fx+ 1 (oracle-next! rng 2048)))) (ws (oracle-next! rng 160)))
    (chk! "kont_eq_ttp_tri_tier_partition_packed"
          (ewm.ttp-tri-tier-pyramid-partition-packed q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)
          q3s? q2s? sm bc nl ne tk q4k q3k q2k ws))
  (let* ((sg? (oracle-bool! rng)) (rk (oracle-next! rng 3))
         (rf  (oracle-pick! rng '#(32768 39322 52429 65536)))
         (B   (fx+ 1 (oracle-next! rng 20))) (ne (fx+ 8 (oracle-next! rng 136)))
         (ml  (if (fx= (oracle-next! rng 3) 0) ne (oracle-next! rng (fx+ ne 8)))))
    (chk! "kont_eq_ttp_row0_root_floor_q16"
          (ewm.ttp-row0-root-floor-q16 sg? rk rf B ml ne) sg? rk rf B ml ne))
  (let* ((sg? (oracle-bool! rng)) (cr? (oracle-bool! rng))
         (ne  (fx+ 8 (oracle-next! rng 136))) (cap (oracle-next! rng (fx+ ne 8)))
         (ml  (if (fx= (oracle-next! rng 3) 0) ne (oracle-next! rng (fx+ ne 8))))
         (B   (oracle-next! rng 20)) (cc (oracle-next! rng 4)))
    (chk! "kont_eq_ttp_mode_a_full_1cb"
          (ewm.ttp-mode-a-full-single-cb-admissible? cap ml ne sg? cr? B cc) sg? cr? cap ml ne B cc))
  (let* ((sg? (oracle-bool! rng)) (fls (oracle-pick! rng '#(32768 39322 52429 65536)))
         (B   (fx+ 1 (oracle-next! rng 16))) (tk (fx+ 1 (oracle-next! rng 16)))
         (ne  (fx+ 16 (oracle-next! rng 128))) (ec (oracle-next! rng (fx+ ne 8)))
         (ml  (if (fx= (oracle-next! rng 3) 0) ne (oracle-next! rng (fx+ ne 8))))
         (cl  (oracle-next! rng (fx+ ne 8))) (cp (fx+ 10 (oracle-next! rng 91))))
    (chk! "kont_eq_ttp_spec_union_cap"
          (ewm.ttp-tri-tier-spec-union-cap sg? fls B tk ec ml cl ne cp) sg? fls B tk ec ml cl ne cp))
  (let ((B (oracle-next! rng 20)) (H (fx* 32 (oracle-next! rng 128))) (ffe (fx* 32 (oracle-next! rng 64))))
    (chk! "kont_eq_ttp_q3q2_mma_admissible" (ewm.ttp-q3q2-kmajor-mma-admissible? B H ffe) B H ffe))
  (let ((cnt (oracle-next! rng 40)))
    (chk! "kont_eq_ttp_q3q2_mma_reads" (ewm.ttp-q3q2-mma-weight-reads cnt) cnt))
  (let ((act? (oracle-bool! rng)) (pdf? (oracle-bool! rng))
        (kd? (oracle-bool! rng)) (esd? (oracle-bool! rng))
        (prs (if (fx= (oracle-next! rng 5) 0) 1 0)) (swp (if (fx= (oracle-next! rng 5) 0) 1 0)))
    (chk! "kont_eq_ttp_http_dflash_attach"
          (ewm.ttp-live-http-dflash-attach-admissible? act? pdf? kd? esd? prs swp) act? pdf? kd? esd? prs swp))
  (let ((ir? (oracle-bool! rng)) (sc? (oracle-bool! rng))
        (yld? (fx= (oracle-next! rng 4) 0)) (slv? (oracle-bool! rng))
        (vsz (fx+ 1024 (fx* 1024 (oracle-next! rng 300)))) (kfr (fx* 1024 (oracle-next! rng 320)))
        (prs (if (fx= (oracle-next! rng 5) 0) 1 0)) (swp (if (fx= (oracle-next! rng 5) 0) 1 0)))
    (chk! "kont_eq_ttp_lumi_shortlist_prewarm"
          (ewm.ttp-lumi-shortlist-prewarm-admissible? ir? sc? yld? slv? kfr vsz prs swp)
          ir? sc? yld? slv? kfr vsz prs swp))
  (let ((ok? (not (fx= (oracle-next! rng 8) 0))) (mm (oracle-next! rng 8000)))
    (chk! "kont_eq_zpr_pruner_calibrated_mbits" (ewm.zpr-pruner-calibrated-entropy-mbits ok? mm) ok? mm))
  (let ((ir? (fx= (oracle-next! rng 3) 0)) (fp? (oracle-bool! rng)) (cr? (oracle-bool! rng))
        (rk  (oracle-next! rng 4))
        (prs (if (fx= (oracle-next! rng 5) 0) 1 0)) (swp (if (fx= (oracle-next! rng 5) 0) 1 0)))
    (chk! "kont_eq_zpr_resident_dflash_regime"
          (ewm.zpr-zero-miss-resident-dflash-regime? ir? fp? cr? rk prs swp) ir? fp? cr? rk prs swp))
  (let ((ct? (fx= (oracle-next! rng 4) 0)) (tmb? (fx= (oracle-next! rng 4) 0))
        (ablk (oracle-pick! rng '#(1 4 8 12 16 24))) (obsb (oracle-next! rng 20)))
    (chk! "kont_eq_zpr_tau16_obs_valid" (ewm.zpr-tau16-obs-valid? ct? tmb? ablk obsb) ct? tmb? ablk obsb))
  (let ((cfg (oracle-pick! rng '#(4 8 12 16 24))) (cur (oracle-pick! rng '#(4 8 12 16)))
        (cal? (fx= (oracle-next! rng 3) 0)) (ow (oracle-next! rng 6))
        (rzm? (oracle-bool! rng)) (ep (fx+ 400 (oracle-next! rng 601)))
        (nk (oracle-next! rng 10)) (mvc (oracle-pick! rng '#(0 8 12 16 24))))
    (chk! "kont_eq_zpr_wide_horizon_probe"
          (ewm.zpr-wide-horizon-probe-admissible? cfg cur cal? ow rzm? ep nk mvc) cfg cur cal? ow rzm? ep nk mvc))
  (let ((sl? (oracle-bool! rng)) (lane (oracle-next! rng 4))
        (t8  (fx+ 1500 (oracle-next! rng 2000))) (t16 (fx+ 1800 (oracle-next! rng 2000))))
    (chk! "kont_eq_zpr_resident_coal_init_tau16"
          (ewm.zpr-resident-coal-init-tau16-milli sl? lane t8 t16) sl? lane t8 t16))
  (let ((B (oracle-next! rng 20)) (rk (oracle-next! rng 4)) (lhv? (oracle-bool! rng))
        (lhm (oracle-next! rng 4000)) (bp (if (fx= (oracle-next! rng 8) 0) 0 (fx+ 50 (oracle-next! rng 450)))))
    (chk! "kont_eq_acp_spec_union_cap_pct" (ewm.acp-spec-union-cap-pct B rk lhv? lhm bp) B rk lhv? lhm bp))
  (let ((res? (oracle-bool! rng)) (rk (oracle-next! rng 4)) (B (oracle-next! rng 18))
        (bf   (oracle-pick! rng '#(0 32768 39322 45875 52429 52431 60000 65536))))
    (chk! "kont_eq_acp_resident_spec_floor_q16" (ewm.acp-resident-spec-floor-q16 res? rk B bf) res? rk B bf))
  (let ((ir? (fx= (oracle-next! rng 3) 0)) (fp? (oracle-bool! rng)) (cr? (oracle-bool! rng))
        (cfrk (oracle-next! rng 4))
        (prs (if (fx= (oracle-next! rng 5) 0) 1 0)) (swp (if (fx= (oracle-next! rng 5) 0) 1 0)))
    (chk! "kont_eq_acp_resident_tau_regime_stable"
          (ewm.acp-resident-tau-regime-stable? ir? fp? cr? cfrk prs swp) ir? fp? cr? cfrk prs swp))
  (let ((rzm? (oracle-bool! rng)) (sc? (oracle-bool! rng)) (added (oracle-next! rng 18))
        (p1 (oracle-next! rng 1200)) (t2 (fx+ 900 (oracle-next! rng 900))) (cobs (oracle-next! rng 2500)))
    (chk! "kont_eq_acp_sunk_cost_b2_admissible"
          (ewm.acp-sunk-cost-b2-admissible? rzm? sc? added p1 t2 cobs) rzm? sc? added p1 t2 cobs)))

(register-lean-equivalence-suite! 'tri-tier-and-zero-pingpong 18 step-tri-tier-and-zero-pingpong-oracle!)

(def tri-tier-and-zero-pingpong-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Tri-Tier Pyramid & Zero-Pingpong DFlash"
    (test-case "18 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'tri-tier-and-zero-pingpong 18 step-tri-tier-and-zero-pingpong-oracle! 10000)))))
