;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Adaptive Waterfill Q2 Spillover &
;;; Rate-Distortion Q3 Single-Read M-Row / GDN Prefix Anchor Laws (17 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/waterfill-and-rdq3-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export waterfill-and-rdq3-oracle-test
        step-waterfill-and-rdq3-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-waterfill-and-rdq3-oracle! rng chk!)
  (let* ((q2s? (fx> (oracle-next! rng 5) 0))
         (sm   (if (fx= (oracle-next! rng 10) 0) 0 (oracle-next! rng 16000)))
         (ne   (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 256))))
         (bc   (oracle-next! rng (fx+ ne 16)))
         (nl   (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 48))))
         (tk   (oracle-next! rng 16))
         (q4k  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 256 (oracle-next! rng 4096))))
         (q2k  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 128 (oracle-next! rng 4096))))
         (ws   (if (fx= (oracle-next! rng 10) 0) 0 (oracle-next! rng (fx+ ne 32)))))
    (chk! "kont_eq_aqs_waterfill_partition_packed"
          (ewm.aqs-waterfill-dual-tier-partition-packed q2s? sm bc nl ne tk q4k q2k ws)
          q2s? sm bc nl ne tk q4k q2k ws))
  (let ((cl? (fx= (oracle-next! rng 8) 0)) (pf? (fx= (oracle-next! rng 8) 0))
        (q2s? (fx> (oracle-next! rng 6) 0)) (ov? (fx> (oracle-next! rng 6) 0))
        (iq4? (fx= (oracle-next! rng 6) 0)) (iq2? (fx= (oracle-next! rng 6) 0))
        (rk (oracle-next! rng 3))
        (pr (if (fx= (oracle-next! rng 8) 0) 1 0))
        (sw (if (fx= (oracle-next! rng 8) 0) 1 0))
        (q2c (if (fx= (oracle-next! rng 8) 0) 0 (fx+ 1 (oracle-next! rng 96))))
        (q2l (oracle-next! rng 100)) (ws (oracle-next! rng 8)) (ms (oracle-next! rng 8))
        (oa (oracle-next! rng 20000)) (va (oracle-next! rng 20000)) (hy (oracle-next! rng 60)))
    (chk! "kont_eq_aqs_t1_evict_q2_spill"
          (ewm.aqs-t1-evict-q2-spill-action cl? pf? q2s? rk pr sw ov? iq4? iq2? q2c q2l ws ms oa va hy)
          cl? pf? q2s? ov? iq4? iq2? rk pr sw q2c q2l ws ms oa va hy))
  (let ((t2? (oracle-bool! rng)) (q4s? (oracle-bool! rng)))
    (chk! "kont_eq_aqs_t1_promote_source" (ewm.aqs-t1-promote-source t2? q4s?) t2? q4s?))
  (let ((sens? (oracle-bool! rng)) (fr? (oracle-bool! rng)))
    (chk! "kont_eq_aqs_pruner_entropy_feed" (ewm.aqs-pruner-entropy-feed-admissible? sens? fr?) sens? fr?))
  (let ((ir? (fx= (oracle-next! rng 4) 0)) (sf? (fx> (oracle-next! rng 4) 0))
        (pr  (if (fx= (oracle-next! rng 6) 0) 1 0)) (sw (if (fx= (oracle-next! rng 6) 0) 1 0))
        (sd  (oracle-next! rng 16)) (hd (oracle-next! rng 16)))
    (chk! "kont_eq_aqs_surge_dflash_transient_miss"
          (ewm.aqs-surge-dflash-transient-miss-burst? ir? sf? pr sw sd hd) ir? sf? pr sw sd hd))
  (let ((c (oracle-next! rng 64)))
    (chk! "kont_eq_aqs_q2_half2_magic_signed_off" (fx+ (ewm.aqs-q2-half2-magic-decode-signed c) 3) c))
  (let ((H  (if (fx= (oracle-next! rng 4) 0) (oracle-next! rng 4096) (fx* 32 (oracle-next! rng 160))))
        (ff (if (fx= (oracle-next! rng 4) 0) (oracle-next! rng 2048) (fx* 32 (oracle-next! rng 96)))))
    (chk! "kont_eq_aqs_split_gu_q2_slice_kib" (ewm.aqs-split-gu-q2-slice-kib H ff) H ff))
  (let ((agn? (fx> (oracle-next! rng 6) 0)) (aun? (fx> (oracle-next! rng 6) 0))
        (agq? (oracle-bool! rng)) (auq? (oracle-bool! rng))
        (fl   (if (fx= (oracle-next! rng 3) 0) 65536 (oracle-next! rng 80000))))
    (chk! "kont_eq_aqs_split_ind_bit63_admissible"
          (ewm.aqs-split-ind-bit63-admissible? agn? aun? agq? auq? fl) agn? aun? agq? auq? fl))
  (let* ((q3s? (fx> (oracle-next! rng 5) 0)) (q2s? (fx> (oracle-next! rng 5) 0))
         (sm   (if (fx= (oracle-next! rng 10) 0) 0 (oracle-next! rng 12000)))
         (ne   (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 256))))
         (bc   (oracle-next! rng (fx+ ne 16)))
         (nl   (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 48))))
         (tk   (oracle-next! rng 16))
         (q4k  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 256 (oracle-next! rng 4096))))
         (q3k  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 192 (oracle-next! rng 4096))))
         (q2k  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 128 (oracle-next! rng 4096))))
         (ws   (if (fx= (oracle-next! rng 10) 0) 0 (oracle-next! rng (fx+ ne 32)))))
    (chk! "kont_eq_rdq_tier_partition_packed"
          (ewm.rdq-rate-distortion-tier-partition-packed q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)
          q3s? q2s? sm bc nl ne tk q4k q3k q2k ws))
  (let ((c (oracle-next! rng 64)))
    (chk! "kont_eq_rdq_q3_half2_magic_offset" (ewm.rdq-q3-half2-magic-decode-offset c) c))
  (let ((H  (if (fx= (oracle-next! rng 4) 0) (oracle-next! rng 4096) (fx* 32 (oracle-next! rng 160))))
        (ff (if (fx= (oracle-next! rng 4) 0) (oracle-next! rng 2048) (fx* 32 (oracle-next! rng 96)))))
    (chk! "kont_eq_rdq_q3_slice_kib" (ewm.rdq-q3-slice-kib H ff) H ff))
  (let* ((agn? (fx> (oracle-next! rng 6) 0)) (aun? (fx> (oracle-next! rng 6) 0))
         (tg   (oracle-next! rng 5))
         (tu   (if (fx= (oracle-next! rng 2) 0) tg (oracle-next! rng 5)))
         (fl   (if (fx= (oracle-next! rng 3) 0) 65536 (oracle-next! rng 80000))))
    (chk! "kont_eq_rdq_addr_tag_admissible"
          (ewm.rdq-addr-tag-admissible? agn? aun? tg tu fl) agn? aun? tg tu fl))
  (let ((cnt (oracle-next! rng 8)))
    (chk! "kont_eq_rdq_single_read_mrow_loads" (ewm.rdq-single-read-mrow-weight-loads cnt) cnt))
  (let ((bp  (oracle-next! rng 4)) (ir? (oracle-bool! rng)) (sg? (oracle-bool! rng))
        (pr  (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 2)) 0))
        (sw  (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 3)) 0)))
    (chk! "kont_eq_rdq_calm_surge_gdn_snapshot"
          (ewm.rdq-calm-surge-gdn-snapshot-admissible? bp ir? sg? pr sw) ir? sg? bp pr sw))
  (let ((lo? (oracle-bool! rng)) (hr? (oracle-bool! rng)) (oc? (fx= (oracle-next! rng 4) 0))
        (ll  (oracle-next! rng 1024)) (sl (if (fx= (oracle-next! rng 8) 0) 0 (oracle-next! rng 1024)))
        (lc  (oracle-next! rng 1024)) (cp (oracle-next! rng 1024)))
    (chk! "kont_eq_rdq_recurrent_anchor_coherent"
          (ewm.rdq-recurrent-anchor-kv-coherent? lo? ll sl hr? oc? lc cp) lo? hr? oc? ll sl lc cp))
  (let* ((oe (oracle-next! rng 128))
         (le (if (fx= (oracle-next! rng 2) 0) oe (oracle-next! rng 128)))
         (pr (if (fx= (oracle-next! rng 6) 0) 1 0))
         (sw (if (fx= (oracle-next! rng 6) 0) 1 0)))
    (chk! "kont_eq_rdq_retained_refresh_admissible"
          (ewm.rdq-retained-refresh-admissible? oe le pr sw) oe le pr sw))
  (let ((cap (oracle-next! rng 256)))
    (chk! "kont_eq_rdq_layer_replace_budget" (ewm.rdq-layer-replace-budget cap) cap)))

(register-lean-equivalence-suite! 'waterfill-and-rdq3 17 step-waterfill-and-rdq3-oracle!)

(def waterfill-and-rdq3-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Adaptive Waterfill Q2 & Rate-Distortion Q3"
    (test-case "17 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'waterfill-and-rdq3 17 step-waterfill-and-rdq3-oracle! 10000)))))
