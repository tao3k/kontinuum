;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Adaptive Hot-Expert `Q4_0_GPU`
;;; Swizzle Arena, Zero-Barrier `WKS-M8`/`DFlash` Dense Roofline, Instantaneous
;;; Wave-Confidence Blending & Dyadic `B=16` Super-Wave Fill (9 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/adaptive-swizzle-wave-confidence-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export adaptive-swizzle-wave-confidence-oracle-test
        step-adaptive-swizzle-wave-confidence-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-adaptive-swizzle-wave-confidence-oracle! rng chk!)
  (let ((zm?  (oracle-bool! rng))
        (av   (oracle-pick! rng '#(0 2048 4096 6144 10240 13693 24576 65536)))
        (fl   (oracle-pick! rng '#(0 2048 4096 8192)))
        (sh   (oracle-pick! rng '#(0 15 30 50 100 120)))
        (pe   (oracle-pick! rng '#(0 1048576 3345408 4194304)))
        (nl   (oracle-pick! rng '#(0 1 16 30 48)))
        (ne   (oracle-pick! rng '#(0 8 64 128 256)))
        (prs  (oracle-next! rng 3))
        (swp  (oracle-next! rng 3)))
    (chk! "kont_eq_aswc_swizzle_slots_per_layer"
          (ewm.adaptive-hot-expert-swizzle-slots-per-layer zm? av fl sh pe nl ne prs swp)
          zm? av fl sh pe nl ne prs swp))
  (let ((ig? (oracle-bool! rng)))
    (chk! "kont_eq_aswc_swizzle_sram_bytes"
          (ewm.swizzle-wks-hot-moe-sram-bytes ig?)
          ig?))
  (let ((ig? (oracle-bool! rng))
        (dt  (oracle-pick! rng '#(0 2 6 8 12 14)))
        (b   (oracle-next! rng 20))
        (h   (oracle-pick! rng '#(0 32 64 2816 2832 4096)))
        (fe  (oracle-pick! rng '#(0 32 64 704 712 2048)))
        (cap (oracle-pick! rng '#(4096 7168 8192 14336 16384 32768))))
    (chk! "kont_eq_aswc_swizzle_admissible"
          (ewm.swizzle-wks-hot-moe-admissible? ig? dt b h fe cap)
          ig? dt b h fe cap))
  (let ((rk  (oracle-next! rng 4))
        (b   (oracle-next! rng 20))
        (h   (oracle-pick! rng '#(0 32 64 2816 2832 4096)))
        (n   (oracle-pick! rng '#(0 16 32 2112 2816 4096)))
        (cap (oracle-pick! rng '#(4096 5888 8192 16384))))
    (chk! "kont_eq_aswc_wks_m8_admissible"
          (ewm.wks-dense-m8-f16-admissible? rk b h n cap)
          rk b h n cap))
  (let ((pk? (oracle-bool! rng))
        (bd  (oracle-pick! rng '#(1 4 8 12 16 32)))
        (k   (oracle-pick! rng '#(0 32 64 2816 2832)))
        (n   (oracle-pick! rng '#(0 16 32 2816 8192)))
        (cap (oracle-pick! rng '#(4096 5888 7168 8192 16384))))
    (chk! "kont_eq_aswc_dflash_wks_admissible"
          (ewm.dflash-wks-dispatch-admissible? pk? bd k n cap)
          pk? bd k n cap))
  (let ((lh (oracle-pick! rng '#(0 150 250 350 351 500 600 601 1200 3200)))
        (ts (oracle-pick! rng '#(0 80 120 199 200 399 400 650 1000))))
    (chk! "kont_eq_aswc_wave_conf_lb"
          (ewm.shannon-wave-instantaneous-confidence-lb lh ts)
          lh ts))
  (let ((zm? (oracle-bool! rng))
        (rk  (oracle-next! rng 4))
        (hv? (oracle-bool! rng))
        (lh  (oracle-pick! rng '#(0 250 350 500 600 950 2000)))
        (ep  (oracle-pick! rng '#(0 100 249 250 329 515 760 900 1000 1100)))
        (ts  (oracle-pick! rng '#(0 100 120 200 250 400 600 1000)))
        (vn  (oracle-pick! rng '#(0 1 3 4 8 16)))
        (oov (oracle-next! rng 3)))
    (chk! "kont_eq_aswc_wave_eff_conf"
          (ewm.shannon-wave-effective-confidence-milli zm? rk hv? lh ep ts vn oov)
          zm? rk hv? lh ep ts vn oov))
  (let ((zm? (oracle-bool! rng))
        (cn  (oracle-next! rng 20))
        (ce  (oracle-pick! rng '#(1 4 8 12 16 32))))
    (chk! "kont_eq_aswc_dyadic_fill_target"
          (ewm.shannon-dyadic-superwave-fill-target zm? cn ce)
          zm? cn ce))
  (let ((en  (oracle-pick! rng '#(1000 3800 4000 6500 7500)))
        (wms (oracle-pick! rng '#(0 230 330 360 450))))
    (chk! "kont_eq_aswc_velocity_x10"
          (ewm.shannon-swizzled-roofline-velocity-toks-x10 en wms)
          en wms)))

(register-lean-equivalence-suite! 'adaptive-swizzle-wave-confidence 9 step-adaptive-swizzle-wave-confidence-oracle!)

(def adaptive-swizzle-wave-confidence-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Adaptive Swizzle, WKS-M8 & Wave-Confidence"
    (test-case "9 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'adaptive-swizzle-wave-confidence 9 step-adaptive-swizzle-wave-confidence-oracle! 10000)))))
