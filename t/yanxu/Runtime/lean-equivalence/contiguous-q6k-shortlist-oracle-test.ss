;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Lossless Contiguous `Q6_K_GPU`
;;; Shortlist Arena, Width-Normalized Survival Confidence, Quiescent Swizzle
;;; Refresh, & Contiguous-Roofline `tau16` Prior (9 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/contiguous-q6k-shortlist-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export contiguous-q6k-shortlist-oracle-test
        step-contiguous-q6k-shortlist-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-contiguous-q6k-shortlist-oracle! rng chk!)
  (let ((kf (oracle-pick! rng '#(0 32 64 8192 65536 88064 131072)))
        (h  (oracle-pick! rng '#(0 32 64 256 2048 2816 4096))))
    (chk! "kont_eq_q6sl_arena_bytes"
          (ewm.q6k-gpu-shortlist-arena-bytes kf h)
          kf h))
  (let ((zm? (oracle-bool! rng))
        (dt  (oracle-pick! rng '#(0 2 8 12 14)))
        (h   (oracle-pick! rng '#(0 128 256 2816 2832 4096)))
        (kf  (oracle-pick! rng '#(0 32 64 8192 65536 88064)))
        (av  (oracle-pick! rng '#(0 2048 3072 4096 6144 12288 24576)))
        (fl  (oracle-pick! rng '#(0 2048 3072 4096 8192)))
        (sh  (oracle-pick! rng '#(0 15 30 50 100 120)))
        (prs (oracle-next! rng 3))
        (swp (oracle-next! rng 3)))
    (chk! "kont_eq_q6sl_arena_admissible"
          (ewm.q6k-gpu-shortlist-arena-admissible? zm? dt h kf av fl sh prs swp)
          zm? dt h kf av fl sh prs swp))
  (let ((bm (oracle-pick! rng '#(1 4 8 9 16 32))))
    (chk! "kont_eq_q6sl_lmhead_sram_bytes"
          (ewm.q6k-gpu-lmhead-sram-bytes bm)
          bm))
  (let ((en? (oracle-bool! rng))
        (sb? (oracle-bool! rng))
        (qb? (oracle-bool! rng))
        (sl  (oracle-pick! rng '#(0 32 64 8192 88064 262144)))
        (ql  (oracle-pick! rng '#(0 8192 65536 88064 262144)))
        (vv  (oracle-pick! rng '#(65536 88064 262144)))
        (dt  (oracle-pick! rng '#(2 12 14)))
        (h   (oracle-pick! rng '#(128 256 2816 2832 4096)))
        (b   (oracle-pick! rng '#(0 1 2 8 16 32 33))))
    (chk! "kont_eq_q6sl_lmhead_dispatch_admissible"
          (ewm.q6k-gpu-lmhead-dispatch-admissible? en? sb? qb? sl ql vv dt h b)
          en? sb? qb? sl ql vv dt h b))
  (let ((lh (oracle-pick! rng '#(0 200 350 351 500 600 601 1200)))
        (ts (oracle-pick! rng '#(0 80 90 140 150 245 250 320 450 1000)))
        (sp (oracle-pick! rng '#(0 1 3 7 15))))
    (chk! "kont_eq_q6sl_width_norm_conf_lb"
          (ewm.shannon-width-normalized-confidence-lb lh ts sp)
          lh ts sp))
  (let ((zm? (oracle-bool! rng))
        (rk  (oracle-next! rng 4))
        (hv? (oracle-bool! rng))
        (lh  (oracle-pick! rng '#(0 250 350 500 600 950)))
        (ep  (oracle-pick! rng '#(0 100 249 250 590 760 900 1000 1100)))
        (ts  (oracle-pick! rng '#(0 90 150 250 400 800 1000)))
        (sp  (oracle-pick! rng '#(0 2 3 7 15)))
        (oov (oracle-next! rng 3)))
    (chk! "kont_eq_q6sl_width_norm_eff_conf"
          (ewm.shannon-width-normalized-effective-confidence-milli zm? rk hv? lh ep ts sp oov)
          zm? rk hv? lh ep ts sp oov))
  (let ((zm?  (oracle-bool! rng))
        (pop? (oracle-bool! rng))
        (act  (oracle-next! rng 3))
        (obs  (oracle-pick! rng '#(0 15360 30720 46080 76800)))
        (lobs (oracle-pick! rng '#(0 15360 30720)))
        (md   (oracle-pick! rng '#(0 15360 30720)))
        (rc   (oracle-next! rng 4))
        (mr   (oracle-pick! rng '#(0 1 2 3)))
        (prs  (oracle-next! rng 3))
        (swp  (oracle-next! rng 3)))
    (chk! "kont_eq_q6sl_quiescent_swiz_refresh"
          (ewm.quiescent-swizzle-refresh-admissible? zm? pop? act obs lobs md rc mr prs swp)
          zm? pop? act obs lobs md rc mr prs swp))
  (let ((zm?  (oracle-bool! rng))
        (cr?  (oracle-bool! rng))
        (ctg? (oracle-bool! rng))
        (b8   (oracle-pick! rng '#(0 1400 1650 1740 2000)))
        (b16  (oracle-pick! rng '#(0 1800 2200 2450 3000))))
    (chk! "kont_eq_q6sl_contig_tau16_prior"
          (ewm.shannon-contiguous-lmhead-tau16-prior-milli zm? cr? ctg? b8 b16)
          zm? cr? ctg? b8 b16))
  (let ((en (oracle-pick! rng '#(1000 4520 6170 8150)))
        (bm (oracle-pick! rng '#(0 294 385 388)))
        (lm (oracle-pick! rng '#(0 15 18 43 79))))
    (chk! "kont_eq_q6sl_velocity_x10"
          (ewm.shannon-contiguous-roofline-velocity-toks-x10 en bm lm)
          en bm lm)))

(register-lean-equivalence-suite! 'contiguous-q6k-shortlist 9 step-contiguous-q6k-shortlist-oracle!)

(def contiguous-q6k-shortlist-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Contiguous Q6_K_GPU Shortlist & Dual-Slot Roofline"
    (test-case "9 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'contiguous-q6k-shortlist 9 step-contiguous-q6k-shortlist-oracle! 10000)))))
