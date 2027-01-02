;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Surge In-Place Refresh, MTP Slot
;;; Control & Elastic Surge DFlash Single-CB Laws (10 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/surge-refresh-and-dflash-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export surge-refresh-and-dflash-oracle-test
        step-surge-refresh-and-dflash-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-surge-refresh-and-dflash-oracle! rng chk!)
  (let* ((ov? (fx= (oracle-next! rng 4) 0)) (sp? (fx> (oracle-next! rng 5) 0))
         (mw? (fx> (oracle-next! rng 5) 0)) (mk? (fx> (oracle-next! rng 5) 0))
         (pr  (if (fx= (oracle-next! rng 6) 0) (fx+ 1 (oracle-next! rng 2)) 0))
         (sw  (if (fx= (oracle-next! rng 6) 0) (fx+ 1 (oracle-next! rng 3)) 0))
         (bh  (oracle-next! rng 160))
         (sl  (if (fx= (oracle-next! rng 3) 0) 0 (oracle-next! rng 96)))
         (bc  (oracle-next! rng 160))
         (sc  (if (fx= (oracle-next! rng 3) 0) 0 (oracle-next! rng 96)))
         (ne  (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 256))))
         (tk  (oracle-next! rng 12)))
    (chk! "kont_eq_srm_surge_mtp_turn_admissible"
          (ewm.srm-surge-mtp-turn-admissible? ov? sp? mw? mk? pr sw bh sl bc sc ne tk)
          ov? sp? mw? mk? pr sw bh sl bc sc ne tk))
  (let ((hd? (fx= (oracle-next! rng 3) 0)) (ov? (oracle-bool! rng))
        (ca? (oracle-bool! rng)) (ro? (oracle-bool! rng))
        (pr  (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 2)) 0))
        (sw  (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 3)) 0)))
    (chk! "kont_eq_srm_dynamic_mtp_slot_action"
          (ewm.srm-dynamic-mtp-slot-action hd? ov? ca? ro? pr sw)
          hd? ov? ca? ro? pr sw))
  (let ((t1? (fx= (oracle-next! rng 6) 0)) (sg? (fx= (oracle-next! rng 6) 0))
        (vp? (fx= (oracle-next! rng 6) 0))
        (pr  (if (fx= (oracle-next! rng 6) 0) 1 0))
        (sw  (if (fx= (oracle-next! rng 6) 0) 1 0))
        (rl  (oracle-next! rng 12))
        (sc  (if (fx= (oracle-next! rng 10) 0) 0 (fx+ 1 (oracle-next! rng 96))))
        (ca  (oracle-next! rng 20000)) (va (oracle-next! rng 20000)) (hy (oracle-next! rng 60)))
    (chk! "kont_eq_srm_surge_replace_admissible"
          (ewm.srm-surge-replace-admissible? t1? sg? vp? pr sw rl sc ca va hy)
          t1? sg? vp? pr sw rl sc ca va hy))
  (let* ((cl? (fx= (oracle-next! rng 8) 0)) (in? (fx= (oracle-next! rng 6) 0))
         (sc  (if (fx= (oracle-next! rng 10) 0) 0 (fx+ 1 (oracle-next! rng 64))))
         (stc (fx+ 1 (oracle-next! rng 64)))
         (t2s (oracle-next! rng (fx+ stc 4)))
         (tgl (oracle-next! rng 40))
         (t2l (if (fx= (oracle-next! rng 5) 0) (oracle-next! rng 40) tgl))
         (tge (oracle-next! rng 256))
         (t2e (if (fx= (oracle-next! rng 5) 0) (oracle-next! rng 256) tge))
         (cep (oracle-next! rng 200)) (t2ep (oracle-next! rng 220)))
    (chk! "kont_eq_srm_t2_to_surge_blit_admissible"
          (ewm.srm-t2-to-surge-blit-admissible? cl? in? sc t2s stc t2l tgl t2e tge t2ep cep)
          cl? in? sc t2s stc t2l tgl t2e tge t2ep cep))
  (let* ((hc? (fx> (oracle-next! rng 5) 0))
         (tr  (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 4096 (fx* 1024 (oracle-next! rng 64)))))
         (av  (if (fx= tr 0) 0 (oracle-next! rng (fx+ tr 1))))
         (bf  (if (fx= tr 0) 0 (oracle-next! rng (fx+ tr 1))))
         (df  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 64 (oracle-next! rng 1024))))
         (pr  (if (fx= (oracle-next! rng 6) 0) (fx+ 1 (oracle-next! rng 2)) 0))
         (sw  (if (fx= (oracle-next! rng 6) 0) (fx+ 1 (oracle-next! rng 3)) 0)))
    (chk! "kont_eq_esd_dflash_load_admissible"
          (ewm.esd-dflash-load-admissible? hc? tr av bf df pr sw)
          hc? tr av bf df pr sw))
  (let ((cl? (fx= (oracle-next! rng 8) 0)) (hr? (fx= (oracle-next! rng 8) 0))
        (t2? (fx> (oracle-next! rng 6) 0)) (b (oracle-next! rng 24))
        (mb  (fx+ 1 (oracle-next! rng 24)))
        (cd  (if (fx= (oracle-next! rng 6) 0) (fx+ 1 (oracle-next! rng 4)) 0))
        (sl  (if (fx= (oracle-next! rng 4) 0) 0 (oracle-next! rng 64)))
        (ef  (oracle-next! rng 160))
        (ne  (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 256))))
        (tk  (oracle-next! rng 12)))
    (chk! "kont_eq_esd_fused_surge_single_cb_admissible"
          (ewm.esd-fused-surge-single-cb-admissible? cl? hr? t2? b mb cd sl ef ne tk)
          cl? hr? t2? b mb cd sl ef ne tk))
  (let ((ir? (fx= (oracle-next! rng 4) 0)) (t2? (fx> (oracle-next! rng 6) 0))
        (co? (fx> (oracle-next! rng 6) 0))
        (pr  (if (fx= (oracle-next! rng 6) 0) (fx+ 1 (oracle-next! rng 2)) 0))
        (sw  (if (fx= (oracle-next! rng 6) 0) (fx+ 1 (oracle-next! rng 3)) 0))
        (sl  (if (fx= (oracle-next! rng 4) 0) 0 (oracle-next! rng 64)))
        (ef  (oracle-next! rng 160))
        (ne  (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 256))))
        (tk  (oracle-next! rng 12)))
    (chk! "kont_eq_esd_surge_dflash_fastpath_admissible"
          (ewm.esd-surge-dflash-fastpath-admissible? ir? t2? co? pr sw sl ef ne tk)
          ir? t2? co? pr sw sl ef ne tk))
  (let ((ov? (fx= (oracle-next! rng 3) 0)) (sp? (fx> (oracle-next! rng 5) 0))
        (cf  (oracle-next! rng 5)) (en (oracle-next! rng 5))
        (sl  (if (fx= (oracle-next! rng 4) 0) 0 (oracle-next! rng 96)))
        (ef  (oracle-next! rng 160))
        (ne  (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 256)))))
    (chk! "kont_eq_esd_surge_mtp_rollout_cap"
          (ewm.esd-surge-mtp-rollout-cap ov? sp? cf en sl ef ne)
          ov? sp? cf en sl ef ne))
  (let ((ri? (oracle-bool! rng)) (rp? (fx= (oracle-next! rng 3) 0))
        (pr  (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 2)) 0))
        (sw  (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 3)) 0)))
    (chk! "kont_eq_esd_mtp_preserve_ewma"
          (ewm.esd-mtp-preserve-ewma-on-begin-turn? ri? rp? pr sw)
          ri? rp? pr sw))
  (let ((sc (if (fx= (oracle-next! rng 10) 0) 0 (oracle-next! rng 128)))
        (bc (oracle-next! rng 64))
        (ne (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 256))))
        (tk (oracle-next! rng 16))
        (ob (if (fx= (oracle-next! rng 8) 0) 0 (oracle-next! rng 96))))
    (chk! "kont_eq_esd_surge_working_set_slot_target"
          (ewm.esd-surge-working-set-slot-target sc bc ne tk ob)
          sc bc ne tk ob)))

(register-lean-equivalence-suite! 'surge-refresh-and-dflash 10 step-surge-refresh-and-dflash-oracle!)

(def surge-refresh-and-dflash-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Surge Refresh & Elastic DFlash"
    (test-case "10 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'surge-refresh-and-dflash 10 step-surge-refresh-and-dflash-oracle! 10000)))))
