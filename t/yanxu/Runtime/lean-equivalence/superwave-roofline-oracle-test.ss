;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Single-Stream Super-Wave Roofline (13 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/superwave-roofline-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export superwave-roofline-oracle-test
        step-superwave-roofline-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-superwave-roofline-oracle! rng chk!)
  (let ((bm (oracle-pick! rng '#(4 8 12 16 32))) (sw (oracle-next! rng 4))
        (ms (oracle-pick! rng '#(4096 6784 8192 8960 11392 13568 16384 32768))))
    (chk! "kont_eq_ssw_kmajor_db_admissible" (ewm.kmajor-double-buffer-admissible? bm sw ms) bm sw ms))
  (let ((b (oracle-next! rng 20)) (h (oracle-pick! rng '#(0 32 64 128 2816 4096))) (n (oracle-pick! rng '#(0 16 32 2112 4096))))
    (chk! "kont_eq_ssw_kmajor_q40_narrow_admissible" (ewm.kmajor-q40-narrow-batch-admissible? b h n) b h n))
  (let ((cr? (oracle-bool! rng)) (b (oracle-next! rng 36)) (h (oracle-pick! rng '#(0 32 64 2816)))
        (k (oracle-pick! rng '#(0 2 4 8 16))) (ym (oracle-pick! rng '#(0 100000 500000 2883584 4194304))))
    (chk! "kont_eq_ssw_superwave_coal_admissible" (ewm.superwave-coalesced-moe-admissible? cr? b h k ym) cr? b h k ym))
  (let ((b (oracle-next! rng 36)) (rk (oracle-next! rng 4)) (lhv? (oracle-bool! rng))
        (lhm (oracle-next! rng 4000)) (bp (oracle-pick! rng '#(0 100 200 325 400 450 500 600))))
    (chk! "kont_eq_ssw_saturating_union_cap_pct" (ewm.superwave-saturating-union-cap-pct b rk lhv? lhm bp) b rk lhv? lhm bp))
  (let ((rf? (oracle-bool! rng)) (fl (oracle-pick! rng '#(0 45430 52429 65535 65536 70000)))
        (b (oracle-next! rng 36)) (k (oracle-pick! rng '#(0 2 4 8 16)))
        (e (oracle-pick! rng '#(0 16 64 128 256 300))) (cp (oracle-pick! rng '#(0 100 225 350 450 500 600))))
    (chk! "kont_eq_ssw_speculative_union_cap" (ewm.superwave-speculative-union-cap rf? fl b k e cp) rf? fl b k e cp))
  (let ((pp (oracle-next! rng 1100)) (p0 (oracle-next! rng 1100)) (p1 (oracle-next! rng 1100))
        (ep (oracle-pick! rng '#(0 150 400 700 840 920 980))) (dep (oracle-next! rng 16)) (zm? (oracle-bool! rng)))
    (chk! "kont_eq_ssw_conditional_survival_step" (ewm.conditional-diffusion-step-milli pp p0 p1 ep dep zm?) pp p0 p1 ep dep zm?))
  (let* ((zm? (oracle-bool! rng)) (bk (oracle-next! rng 17)) (ad (fx+ bk (oracle-next! rng (fxmax 1 (fx- 17 bk)))))
         (tb (fx+ 1000 (oracle-next! rng 3000))) (tc (fx+ tb (oracle-next! rng 400)))
         (eb (fx+ 1000 (oracle-next! rng 8000))) (ec (fx+ eb (oracle-next! rng 4000))) (co (oracle-next! rng 1000)))
    (chk! "kont_eq_ssw_flat_tile_fill_width" (ewm.sunk-cost-flat-tile-fill-width zm? bk ad tb tc eb ec co) zm? bk ad tb tc eb ec co))
  (let* ((zm? (oracle-bool! rng)) (ad (oracle-next! rng 18)) (fd (oracle-next! rng 8))
         (p1f (oracle-next! rng 1000)) (p2f (oracle-next! rng 600)) (ts (oracle-next! rng 1000))
         (ep (oracle-next! rng 950)) (tdf (oracle-next! rng 600)) (tv (oracle-next! rng 4000))
         (mc (oracle-pick! rng '#(8 16 24 32))) (t16 (fx+ 1500 (oracle-next! rng 2000))) (t32 (fx+ t16 (oracle-next! rng 1500))))
    (chk! "kont_eq_ssw_dual_block_pass_mode" (ewm.dual-block-pass-mode zm? ad fd p1f p2f ts ep tdf tv mc t16 t32)
          zm? ad fd p1f p2f ts ep tdf tv mc t16 t32))
  (let ((zm? (oracle-bool! rng)) (sw? (oracle-bool! rng)) (dn (oracle-next! rng 20)) (al (oracle-next! rng 20)) (rm (oracle-next! rng 40)))
    (chk! "kont_eq_ssw_hybrid_tree_cap" (ewm.superwave-hybrid-tree-cap zm? sw? dn al rm) zm? sw? dn al rm))
  (let ((b (oracle-next! rng 40)) (e (oracle-pick! rng '#(0 8 64 128 256 512 1024))) (h (oracle-pick! rng '#(0 31 32 64 2816 4096))))
    (chk! "kont_eq_ssw_router_amx_occupancy" (ewm.router-proj-amx-occupancy-admissible? b e h) b e h))
  (let ((ig? (oracle-bool! rng)) (rz? (oracle-bool! rng)) (b (oracle-next! rng 40))
        (h (oracle-pick! rng '#(0 32 64 128 2816))) (n (oracle-pick! rng '#(0 16 32 2112 4096))))
    (chk! "kont_eq_ssw_wide_verify_pk32" (ewm.wide-verify-pk32-admissible? ig? rz? b h n) ig? rz? b h n))
  (let ((eq2? (oracle-bool! rng)) (q3m? (oracle-bool! rng)) (cp? (oracle-bool! rng)) (b (oracle-next! rng 36)))
    (chk! "kont_eq_ssw_compressed_cold_split_cnt" (ewm.compressed-cold-split-dispatch-count eq2? q3m? cp? b) eq2? q3m? cp? b))
  (let* ((zm? (oracle-bool! rng)) (ps? (oracle-bool! rng)) (aw (oracle-next! rng 20))
         (p1 (oracle-next! rng 1000)) (ep (oracle-next! rng 1000)) (cb2 (fx+ 20000 (oracle-next! rng 80000)))
         (t2 (fx+ 900 (oracle-next! rng 1500))) (t4 (fx+ t2 (oracle-next! rng 1000))) (co (oracle-next! rng 700)))
    (chk! "kont_eq_ssw_resident_sunk_rescue_width" (ewm.resident-sunk-cost-rescue-width zm? ps? aw p1 ep cb2 t2 t4 co)
          zm? ps? aw p1 ep cb2 t2 t4 co)))

(register-lean-equivalence-suite! 'superwave-roofline 13 step-superwave-roofline-oracle!)

(def superwave-roofline-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Single-Stream Super-Wave Roofline"
    (test-case "13 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'superwave-roofline 13 step-superwave-roofline-oracle! 10000)))))
