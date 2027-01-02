;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Zero-`sB` Register-Direct Roofline,
;;; Zero-SRAM `Q4_0` Hot-MoE & Shannon Ultra-Low-Entropy Velocity (8 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/register-direct-roofline-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export register-direct-roofline-oracle-test
        step-register-direct-roofline-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-register-direct-roofline-oracle! rng chk!)
  (let ((ig? (oracle-bool! rng))
        (bm  (oracle-pick! rng '#(0 4 8 16))))
    (chk! "kont_eq_rdr_dense_sram_bytes"
          (ewm.reg-direct-dense-sram-bytes ig? bm)
          ig? bm))
  (let ((f16? (oracle-bool! rng))
        (bm   (oracle-pick! rng '#(0 4 8 16 32))))
    (chk! "kont_eq_rdr_dense_gpr_words"
          (ewm.reg-direct-dense-live-gpr-words f16? bm)
          f16? bm))
  (let ((rk   (oracle-next! rng 4))
        (b    (oracle-next! rng 20))
        (f16? (oracle-bool! rng))
        (ig?  (oracle-bool! rng))
        (lm?  (oracle-bool! rng))
        (ms   (oracle-pick! rng '#(4096 8192 12288 16384)))
        (mg   (oracle-pick! rng '#(32 48 64 96))))
    (chk! "kont_eq_rdr_dense_admissible"
          (ewm.reg-direct-dense-admissible? rk b f16? ig? lm? ms mg)
          rk b f16? ig? lm? ms mg))
  (let ((dt (oracle-pick! rng '#(0 2 6 8 12 14)))
        (b  (oracle-next! rng 20))
        (h  (oracle-pick! rng '#(0 64 256 2816 2832 4096)))
        (fe (oracle-pick! rng '#(0 32 704 712 2048))))
    (chk! "kont_eq_rdr_hot_moe_q40_admissible"
          (ewm.hot-moe-reg-q40-admissible? dt b h fe)
          dt b h fe))
  (let ((pk?  (oracle-bool! rng))
        (bd   (oracle-pick! rng '#(1 4 8 12 16 32)))
        (k    (oracle-pick! rng '#(0 32 64 2816 2848 4096)))
        (f16? (oracle-bool! rng))
        (rk   (oracle-next! rng 4)))
    (chk! "kont_eq_rdr_dflash_admissible"
          (ewm.dflash-reg-direct-admissible? pk? bd k f16? rk)
          pk? bd k f16? rk))
  (let ((b   (oracle-next! rng 36))
        (rk  (oracle-next! rng 4))
        (zm? (oracle-bool! rng))
        (lhv (oracle-bool! rng))
        (lh  (oracle-next! rng 4200))
        (ep  (oracle-next! rng 1050))
        (bp  (oracle-pick! rng '#(0 150 200 275 325 400 450 500))))
    (chk! "kont_eq_rdr_ultra_low_entropy_ucap"
          (ewm.shannon-ultra-low-entropy-union-cap-pct b rk zm? lhv lh ep bp)
          b rk zm? lhv lh ep bp))
  (let ((zm? (oracle-bool! rng))
        (cb  (oracle-pick! rng '#(1 2 4 8 16)))
        (mb  (oracle-pick! rng '#(4 8 16 32)))
        (ep  (oracle-next! rng 1000))
        (t8  (oracle-pick! rng '#(0 1100 1350 1500 1800)))
        (t16 (oracle-pick! rng '#(0 1500 1700 1950 2100 2600))))
    (chk! "kont_eq_rdr_calibrated_superwave_blk"
          (ewm.shannon-calibrated-superwave-block zm? cb mb ep t8 t16)
          zm? cb mb ep t8 t16))
  (let ((ea (oracle-next! rng 10000))
        (wm (oracle-pick! rng '#(0 102 240 270 300 429))))
    (chk! "kont_eq_rdr_effective_toks_x10"
          (ewm.roofline-to-shannon-effective-toks-x10 ea wm)
          ea wm)))

(register-lean-equivalence-suite! 'register-direct-roofline 8 step-register-direct-roofline-oracle!)

(def register-direct-roofline-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Register-Direct Roofline & Shannon Velocity"
    (test-case "8 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'register-direct-roofline 8 step-register-direct-roofline-oracle! 10000)))))
