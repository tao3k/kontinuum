;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Warp-Autonomous K-Split (`WKS`)
;;; `Q4_0` Hot-MoE / `BM=16` Dense Roofline Saturation & Scale-Invariant
;;; Dual-Pass Native-`bd=8` -> `B=16` Shannon Super-Wave (9 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/wks-moe-dual-pass-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export wks-moe-dual-pass-oracle-test
        step-wks-moe-dual-pass-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-wks-moe-dual-pass-oracle! rng chk!)
  (let ((ig? (oracle-bool! rng))
        (bm  (oracle-pick! rng '#(1 4 8 9 12 16 32))))
    (chk! "kont_eq_wmd_wks_hot_moe_sram"
          (ewm.wks-hot-moe-sram-bytes ig? bm)
          ig? bm))
  (let ((ig? (oracle-bool! rng))
        (dt  (oracle-pick! rng '#(0 2 6 8 12 14)))
        (b   (oracle-next! rng 20))
        (h   (oracle-pick! rng '#(0 32 64 2816 2832 4096)))
        (fe  (oracle-pick! rng '#(0 32 64 704 712 2048)))
        (cap (oracle-pick! rng '#(4096 5888 7168 8192 11776 14336 16384 32768))))
    (chk! "kont_eq_wmd_wks_hot_moe_admissible"
          (ewm.wks-hot-moe-admissible? ig? dt b h fe cap)
          ig? dt b h fe cap))
  (let ((igl? (oracle-bool! rng)))
    (chk! "kont_eq_wmd_wks_dense_m16_sram"
          (ewm.wks-dense-m16-sram-bytes igl?)
          igl?))
  (let ((igl? (oracle-bool! rng))
        (rk   (oracle-next! rng 4))
        (b    (oracle-next! rng 20))
        (h    (oracle-pick! rng '#(0 32 64 2816 2832 4096)))
        (n    (oracle-pick! rng '#(0 16 32 2112 2816 4096)))
        (cap  (oracle-pick! rng '#(4096 7168 8192 14336 16384))))
    (chk! "kont_eq_wmd_wks_dense_m16_admissible"
          (ewm.wks-dense-m16-admissible? igl? rk b h n cap)
          igl? rk b h n cap))
  (let ((fd (oracle-next! rng 9))
        (pp (oracle-next! rng 1050))
        (p2 (oracle-next! rng 1050))
        (ep (oracle-next! rng 1050))
        (bd (oracle-pick! rng '#(0 4 8 12 16 20))))
    (chk! "kont_eq_wmd_dual_pass_fork_gain"
          (ewm.shannon-dual-pass-fork-gain-milli fd pp p2 ep bd)
          fd pp p2 ep bd))
  (let ((ts  (oracle-next! rng 1050))
        (epc (oracle-next! rng 1050))
        (ext (oracle-next! rng 20)))
    (chk! "kont_eq_wmd_dual_pass_cascade_gain"
          (ewm.shannon-dual-pass-cascade-gain-milli ts epc ext)
          ts epc ext))
  (let ((zm? (oracle-bool! rng))
        (bd  (oracle-pick! rng '#(4 8 16)))
        (vn  (oracle-pick! rng '#(2 4 6 8 10)))
        (mc  (oracle-pick! rng '#(4 8 16 32)))
        (fd  (oracle-next! rng 7))
        (pp  (oracle-next! rng 1050))
        (p1  (oracle-next! rng 1050))
        (p2  (oracle-next! rng 1050))
        (ts  (oracle-next! rng 1050))
        (ep  (oracle-next! rng 1050))
        (epc (oracle-next! rng 1050))
        (t8  (oracle-pick! rng '#(0 260 300 520)))
        (t16 (oracle-pick! rng '#(0 300 324 380 600)))
        (c1  (oracle-pick! rng '#(0 15 40)))
        (c2f (oracle-pick! rng '#(0 42 84)))
        (c2c (oracle-pick! rng '#(0 48 96))))
    (chk! "kont_eq_wmd_dual_pass_mode"
          (ewm.shannon-dual-pass-superwave-mode
            zm? bd vn mc fd pp p1 p2 ts ep epc t8 t16 c1 c2f c2c)
          zm? bd vn mc fd pp p1 p2 ts ep epc t8 t16 c1 c2f c2c))
  (let ((zm? (oracle-bool! rng))
        (md  (oracle-next! rng 4))
        (vn  (oracle-pick! rng '#(1 4 8 12 16)))
        (mc  (oracle-pick! rng '#(4 8 16 32))))
    (chk! "kont_eq_wmd_dual_pass_verify_cap"
          (ewm.shannon-dual-pass-verify-cap zm? md vn mc)
          zm? md vn mc))
  (let ((ben (oracle-pick! rng '#(1000 3200 4841 5500)))
        (ext (oracle-pick! rng '#(0 1315 2178 3000)))
        (wms (oracle-pick! rng '#(0 250 300 345 420))))
    (chk! "kont_eq_wmd_dual_pass_velocity_x10"
          (ewm.shannon-dual-pass-effective-velocity-toks-x10 ben ext wms)
          ben ext wms)))

(register-lean-equivalence-suite! 'wks-moe-dual-pass 9 step-wks-moe-dual-pass-oracle!)

(def wks-moe-dual-pass-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: WKS Q4_0 Hot-MoE / M16 & Dual-Pass 8->16 Super-Wave"
    (test-case "9 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'wks-moe-dual-pass 9 step-wks-moe-dual-pass-oracle! 10000)))))
