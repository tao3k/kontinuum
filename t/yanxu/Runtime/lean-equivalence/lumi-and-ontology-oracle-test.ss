;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: LUMI Bounded RSS, Ontology
;;; Intent Elastic Hotload & Split-Surge Session Lease (12 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/lumi-and-ontology-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/std/lease/host-os-probe host-os-probe-cache-action))

(export lumi-and-ontology-oracle-test
        step-lumi-and-ontology-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-lumi-and-ontology-oracle! rng chk!)
  (let* ((tr (fx+ 4096 (fx* 1024 (oracle-next! rng 64)))) (av (oracle-next! rng tr))
         (bc (if (fx= (oracle-next! rng 3) 0) 0 (fx+ 1024 (oracle-next! rng 16384))))
         (dm (fx+ 256 (oracle-next! rng 3072))) (km (fx+ 128 (oracle-next! rng 1024)))
         (nl (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 64))))
         (ne (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 256))))
         (tk (fx+ 1 (oracle-next! rng 8))) (sk (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 128 (oracle-next! rng 4096))))
         (pr (oracle-next! rng 3)) (sw (oracle-next! rng 3)))
    (chk! "kont_eq_lumi_bounded_rss_plan_pack" (ewm.lumi-bounded-rss-plan-pack tr av bc dm km nl ne tk sk pr sw)
          tr av bc dm km nl ne tk sk pr sw))
  (let ((sp? (fx= (oracle-next! rng 3) 0)) (pf? (oracle-bool! rng)) (dt? (oracle-bool! rng))
        (ge (oracle-next! rng 500)) (ce (oracle-next! rng 500)) (vu (oracle-next! rng 200000)) (cu (oracle-next! rng 200000)) (hy (oracle-next! rng 5000)))
    (chk! "kont_eq_lumi_slab_replace_action" (ewm.lumi-slab-replace-action sp? pf? dt? ge ce vu cu hy) sp? pf? dt? ge ce vu cu hy))
  (let ((bc? (oracle-bool! rng)) (pm? (oracle-bool! rng)) (mq (oracle-next! rng 100000)) (dw (oracle-next! rng 64)) (hm (oracle-next! rng 4000)))
    (chk! "kont_eq_lumi_shannon_expert_utility" (ewm.lumi-shannon-expert-utility bc? pm? mq dw hm) bc? pm? mq dw hm))
  (let* ((hs? (fx= (oracle-next! rng 5) 0)) (inf? (oracle-bool! rng)) (am (oracle-next! rng 3000))
         (tm (fx+ 50 (oracle-next! rng 300))) (hm (fx+ 500 (oracle-next! rng 2500)))
         (s1 (ewm.host-os-probe-cache-action hs? inf? am tm hm))
         (s2 (host-os-probe-cache-action hs? inf? am tm hm)))
    (unless (fx= s1 s2) (error "host-os-probe-cache-action drift" s1 s2))
    (chk! "kont_eq_host_os_probe_cache_action" s2 hs? inf? am tm hm))
  (let* ((tr (fx+ 4096 (fx* 1024 (oracle-next! rng 64)))) (av (oracle-next! rng (fx+ tr 1)))
         (dm (fx+ 256 (oracle-next! rng 3072))) (km (fx+ 128 (oracle-next! rng 1024)))
         (nl (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 64))))
         (ne (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 256))))
         (tk (fx+ 1 (oracle-next! rng 8))) (sk (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 128 (oracle-next! rng 4096))))
         (pr (oracle-next! rng 3)) (sw (oracle-next! rng 3)) (dem (if (fx= (oracle-next! rng 3) 0) 0 (oracle-next! rng 12000))))
    (chk! "kont_eq_oeh_adaptive_envelope_pack" (ewm.oeh-adaptive-envelope-pack tr av dm km nl ne tk sk pr sw dem)
          tr av dm km nl ne tk sk pr sw dem))
  (let ((bc? (fx= (oracle-next! rng 4) 0)) (pl (oracle-next! rng 3)) (hp (oracle-next! rng 4))
        (def? (fx= (oracle-next! rng 3) 0)) (cls? (fx= (oracle-next! rng 3) 0))
        (pins (oracle-next! rng 5)) (aff (oracle-next! rng 70000)) (minp (oracle-next! rng 32768)))
    (chk! "kont_eq_oeh_ontology_residency_action" (ewm.oeh-ontology-residency-action bc? pl hp def? cls? pins aff minp)
          bc? def? cls? pl hp pins aff minp))
  (let ((sp? (fx= (oracle-next! rng 4) 0)) (pf? (fx= (oracle-next! rng 3) 0)) (dt? (oracle-bool! rng))
        (op? (fx= (oracle-next! rng 3) 0)) (t2? (oracle-bool! rng))
        (si (oracle-next! rng 64)) (bc (oracle-next! rng 16)) (ge (oracle-next! rng 500)) (ce (oracle-next! rng 500))
        (ch (oracle-next! rng 32)) (vf (oracle-next! rng 32)) (hy (oracle-next! rng 8)))
    (chk! "kont_eq_oeh_continuous_hotreload_decision" (ewm.oeh-continuous-hotreload-decision sp? pf? dt? op? t2? si bc ge ce ch vf hy)
          sp? pf? dt? op? t2? si bc ge ce ch vf hy))
  (let ((rh? (fx= (oracle-next! rng 3) 0)) (tg (oracle-next! rng 50000)) (ti (oracle-next! rng 50000))
        (bw (oracle-next! rng 17)) (uc (oracle-next! rng 64)) (sk (fx+ 128 (oracle-next! rng 4096))))
    (chk! "kont_eq_oeh_overlap_amortization_pack" (ewm.oeh-overlap-amortization-pack tg ti bw uc sk rh?) rh? tg ti bw uc sk))
  (let* ((cl? (fx= (oracle-next! rng 8) 0)) (si? (fx> (oracle-next! rng 8) 0)) (t2? (fx> (oracle-next! rng 8) 0))
         (ig? (fx> (oracle-next! rng 8) 0)) (cp? (fx> (oracle-next! rng 8) 0)) (sr? (fx> (oracle-next! rng 8) 0))
         (hr? (oracle-bool! rng)) (gr? (fx> (oracle-next! rng 4) 0)) (gbr? (oracle-bool! rng))
         (b (oracle-next! rng 12)) (mb (oracle-next! rng 12)) (gdn (oracle-next! rng 3))
         (cd (if (fx= (oracle-next! rng 4) 0) (fx+ 1 (oracle-next! rng 4)) 0))
         (sg (if (fx= (oracle-next! rng 4) 0) 0 (fx+ 1 (oracle-next! rng 80))))
         (ef (oracle-next! rng 260)) (ne (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 1 (oracle-next! rng 256)))) (tk (oracle-next! rng 12)))
    (chk! "kont_eq_sso_split_surge_admissible" (ewm.sso-split-surge-single-cb-admissible? cl? si? t2? ig? cp? sr? hr? gr? gbr? b mb gdn cd sg ef ne tk)
          cl? si? t2? ig? cp? sr? hr? gr? gbr? b mb gdn cd sg ef ne tk))
  (let ((hl? (oracle-bool! rng)) (t2d? (oracle-bool! rng)) (pf? (oracle-bool! rng)))
    (chk! "kont_eq_sso_lumi_defer_evict" (ewm.sso-lumi-mid-decode-defer-evict? hl? t2d? pf?) hl? t2d? pf?))
  (let* ((ev (oracle-next! rng 6)) (sc? (oracle-bool! rng))
         (tr (if (fx= (oracle-next! rng 16) 0) 0 (fx+ 4096 (fx* 1024 (oracle-next! rng 64)))))
         (av (if (fx= tr 0) 0 (oracle-next! rng (fx+ tr 1))))
         (pr (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 2)) 0))
         (sw (if (fx= (oracle-next! rng 5) 0) (fx+ 1 (oracle-next! rng 4)) 0))
         (id (oracle-next! rng 200)) (sa? (oracle-bool! rng)) (hl? (oracle-bool! rng)))
    (chk! "kont_eq_sso_session_lease_pack" (ewm.sso-session-lease-pack ev sc? av tr pr sw id sa? hl?) sc? sa? hl? ev av tr pr sw id))
  (let ((ar? (fx= (oracle-next! rng 4) 0)) (bw (oracle-next! rng 10)) (uc (oracle-next! rng 64)) (sk (fx+ 128 (oracle-next! rng 4096))))
    (chk! "kont_eq_sso_wave_union_kib_per_tok" (ewm.sso-wave-union-cold-kib-per-tok bw uc sk ar?) ar? bw uc sk)))

(register-lean-equivalence-suite! 'lumi-and-ontology 12 step-lumi-and-ontology-oracle!)

(def lumi-and-ontology-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: LUMI Bounded RSS & Ontology Hotload"
    (test-case "12 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'lumi-and-ontology 12 step-lumi-and-ontology-oracle! 10000)))))
