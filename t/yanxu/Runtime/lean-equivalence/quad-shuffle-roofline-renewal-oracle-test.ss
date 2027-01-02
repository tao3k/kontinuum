;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Aligned `uint32` Quad-Shuffle `Q4_0`
;;; Hot-MoE Roofline, Single-Barrier FP32 Hot-MoE, Hyper-Calm Shannon Union/Shortlist,
;;; & Scale-Invariant Exact Geometric Renewal-Reward Super-Wave (8 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/quad-shuffle-roofline-renewal-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export quad-shuffle-roofline-renewal-oracle-test
        step-quad-shuffle-roofline-renewal-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-quad-shuffle-roofline-renewal-oracle! rng chk!)
  (let ((iq? (oracle-bool! rng)))
    (chk! "kont_eq_qsr_quad_loads_per_row"
          (ewm.q40-quad-shuffle-loads-per-row iq?)
          iq?))
  (let ((dt  (oracle-pick! rng '#(0 2 6 8 12 14)))
        (k   (oracle-pick! rng '#(0 32 64 704 2816 2848)))
        (am  (oracle-next! rng 8))
        (v16 (oracle-bool! rng)))
    (chk! "kont_eq_qsr_quad_admissible"
          (ewm.q40-quad-shuffle-admissible? dt k am v16)
          dt k am v16))
  (let ((dt (oracle-pick! rng '#(0 2 6 8 12 14)))
        (b  (oracle-next! rng 20))
        (h  (oracle-pick! rng '#(0 32 64 2816 2832 4096)))
        (fe (oracle-pick! rng '#(0 32 64 704 712 2048))))
    (chk! "kont_eq_qsr_hot_moe_fp32_1bar_admissible"
          (ewm.hot-moe-fp32-single-barrier-admissible? dt b h fe)
          dt b h fe))
  (let ((b   (oracle-next! rng 36))
        (rk  (oracle-next! rng 4))
        (zm? (oracle-bool! rng))
        (lhv (oracle-bool! rng))
        (lh  (oracle-next! rng 4200))
        (ep  (oracle-next! rng 1050))
        (bp  (oracle-pick! rng '#(0 100 150 200 275 325 450))))
    (chk! "kont_eq_qsr_hyper_calm_ucap"
          (ewm.shannon-hyper-calm-union-cap-pct b rk zm? lhv lh ep bp)
          b rk zm? lhv lh ep bp))
  (let ((rk  (oracle-next! rng 4))
        (lh  (oracle-next! rng 4200))
        (ep  (oracle-next! rng 1050))
        (oov (oracle-next! rng 3))
        (bk  (oracle-pick! rng '#(4096 8192 16384 32768 65536 131072))))
    (chk! "kont_eq_qsr_hyper_calm_frspec_k"
          (ewm.shannon-hyper-calm-frspec-k rk lh ep oov bk)
          rk lh ep oov bk))
  (let ((w  (oracle-next! rng 36))
        (ep (oracle-next! rng 1050)))
    (chk! "kont_eq_qsr_geo_expected_acc_milli"
          (ewm.shannon-geometric-expected-accepted-milli w ep)
          w ep))
  (let ((zm?  (oracle-bool! rng))
        (cb   (oracle-pick! rng '#(1 2 4 8 16)))
        (mb   (oracle-pick! rng '#(4 8 16 32)))
        (ep   (oracle-next! rng 1050))
        (t8   (oracle-pick! rng '#(0 1200 1500 1700 3400)))
        (t16  (oracle-pick! rng '#(0 1600 2040 2400 4080)))
        (cd8  (oracle-pick! rng '#(0 250 320 640)))
        (cd16 (oracle-pick! rng '#(0 300 380 760))))
    (chk! "kont_eq_qsr_renewal_superwave_blk"
          (ewm.shannon-renewal-superwave-block zm? cb mb ep t8 t16 cd8 cd16)
          zm? cb mb ep t8 t16 cd8 cd16))
  (let ((w  (oracle-pick! rng '#(1 4 8 16)))
        (ep (oracle-next! rng 1050))
        (wm (oracle-pick! rng '#(0 103 300 335 385 450))))
    (chk! "kont_eq_qsr_renewal_velocity_toks_x10"
          (ewm.shannon-renewal-velocity-toks-x10 w ep wm)
          w ep wm)))

(register-lean-equivalence-suite! 'quad-shuffle-roofline-renewal 8 step-quad-shuffle-roofline-renewal-oracle!)

(def quad-shuffle-roofline-renewal-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Quad-Shuffle Roofline & Scale-Invariant Renewal Velocity"
    (test-case "8 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'quad-shuffle-roofline-renewal 8 step-quad-shuffle-roofline-renewal-oracle! 10000)))))
