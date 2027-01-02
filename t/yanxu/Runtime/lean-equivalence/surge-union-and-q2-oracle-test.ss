;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Surge Wave Union DAG, Mid-Turn
;;; Blit & Dual-Tier Elastic Q2 Surge Partition Laws (14 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/surge-union-and-q2-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export surge-union-and-q2-oracle-test
        step-surge-union-and-q2-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-surge-union-and-q2-oracle! rng chk!)
  (let ((rk (oracle-next! rng 4)) (rf (oracle-next! rng 70000))
        (b  (oracle-next! rng 24)) (sg? (oracle-bool! rng)))
    (chk! "kont_eq_swu_coalesced_spec_floor"
          (ewm.swu-coalesced-spec-floor-q16 rk rf b sg?) sg? rk rf b))
  (let ((sg? (fx> (oracle-next! rng 5) 0))
        (fl  (if (fx= (oracle-next! rng 6) 0) 65536 (fx+ 39322 (oracle-next! rng 26214))))
        (b   (oracle-next! rng 24)) (tk (oracle-next! rng 16))
        (ec  (oracle-next! rng 256)) (ne (oracle-next! rng 256)) (cp (oracle-next! rng 350)))
    (chk! "kont_eq_swu_spec_union_cap"
          (ewm.swu-surge-spec-union-cap sg? fl b tk ec ne cp) sg? fl b tk ec ne cp))
  (let ((b (oracle-next! rng 24)) (cap (oracle-next! rng 256)) (ne (oracle-next! rng 256))
        (sg? (oracle-bool! rng)) (fm? (oracle-bool! rng)) (cc (oracle-next! rng 6)))
    (chk! "kont_eq_swu_lmhead_tail_fuse"
          (ewm.swu-surge-lmhead-tail-fuse-admissible? b cap ne sg? fm? cc) sg? fm? b cap ne cc))
  (let ((de? (oracle-bool! rng)) (ot? (oracle-bool! rng)) (sg? (oracle-bool! rng))
        (b (oracle-next! rng 24)) (cap (oracle-next! rng 256)) (ne (oracle-next! rng 256)))
    (chk! "kont_eq_swu_concurrent_dag"
          (ewm.swu-surge-concurrent-dag-admissible? de? ot? b cap ne sg?) de? ot? sg? b cap ne))
  (let* ((cl? (fx= (oracle-next! rng 8) 0)) (pf? (fx= (oracle-next! rng 8) 0))
         (t1? (fx= (oracle-next! rng 8) 0)) (ins? (fx= (oracle-next! rng 8) 0))
         (inf? (fx= (oracle-next! rng 8) 0)) (b (oracle-next! rng 12))
         (pr  (if (fx= (oracle-next! rng 8) 0) 1 0))
         (sw  (if (fx= (oracle-next! rng 8) 0) 1 0))
         (sc  (if (fx= (oracle-next! rng 10) 0) 0 (fx+ 1 (oracle-next! rng 96))))
         (sl  (oracle-next! rng 96)) (stc (fx+ 1 (oracle-next! rng 64)))
         (t2s (oracle-next! rng (fx+ stc 4))) (gep (oracle-next! rng 100))
         (cep (oracle-next! rng 120)) (wb (oracle-next! rng 6)) (mwb (oracle-next! rng 6))
         (ca  (oracle-next! rng 20000)) (va (oracle-next! rng 20000)) (hy (oracle-next! rng 60)))
    (chk! "kont_eq_swu_midturn_t2_blit_action"
          (ewm.swu-midturn-t2-blit-action cl? pf? t1? ins? inf? b pr sw sc sl t2s stc gep cep wb mwb ca va hy)
          cl? pf? t1? ins? inf? b pr sw sc sl t2s stc gep cep wb mwb ca va hy))
  (let ((hsd? (oracle-bool! rng))
        (sc (if (fx= (oracle-next! rng 10) 0) 0 (oracle-next! rng 160)))
        (bc (oracle-next! rng 64))
        (ne (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 256))))
        (tk (oracle-next! rng 16))
        (ob (if (fx= (oracle-next! rng 8) 0) 0 (oracle-next! rng 96))))
    (chk! "kont_eq_swu_working_set_surge_target"
          (ewm.swu-working-set-surge-target sc bc ne tk ob hsd?) hsd? sc bc ne tk ob))
  (let ((ar? (fx> (oracle-next! rng 5) 0)) (ps? (fx> (oracle-next! rng 5) 0))
        (isp? (fx= (oracle-next! rng 6) 0)) (fr? (fx> (oracle-next! rng 6) 0))
        (cg (oracle-next! rng 4)) (cf (oracle-next! rng 4)) (dw (oracle-next! rng 6))
        (hm (oracle-next! rng 6000)) (mg (oracle-next! rng 1500)))
    (chk! "kont_eq_swu_partial_surge_cert_next"
          (ewm.swu-partial-surge-cert-next-packed ar? ps? isp? fr? cg cf dw hm mg)
          ar? ps? isp? fr? cg cf dw hm mg))
  (let* ((q2s? (fx> (oracle-next! rng 5) 0))
         (sm  (if (fx= (oracle-next! rng 10) 0) 0 (oracle-next! rng 16000)))
         (ne  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 256))))
         (bc  (oracle-next! rng (fx+ ne 16)))
         (nl  (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 1 (oracle-next! rng 48))))
         (tk  (oracle-next! rng 16))
         (q4k (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 256 (oracle-next! rng 4096))))
         (q2k (if (fx= (oracle-next! rng 12) 0) 0 (fx+ 128 (oracle-next! rng 4096)))))
    (chk! "kont_eq_eqd_dual_tier_partition"
          (ewm.eqd-dual-tier-surge-partition-packed q2s? sm bc nl ne tk q4k q2k)
          q2s? sm bc nl ne tk q4k q2k))
  (let ((nz? (oracle-bool! rng)) (iq2? (oracle-bool! rng))
        (fl  (if (fx= (oracle-next! rng 4) 0) 65536 (oracle-next! rng 80000))))
    (chk! "kont_eq_eqd_tagged_addr_admissible"
          (ewm.eqd-tagged-addr-admissible? nz? iq2? fl) nz? iq2? fl))
  (let* ((cl? (fx= (oracle-next! rng 8) 0)) (pf? (fx= (oracle-next! rng 8) 0))
         (t1? (fx= (oracle-next! rng 8) 0)) (iq4? (fx= (oracle-next! rng 8) 0))
         (iq2? (fx= (oracle-next! rng 4) 0)) (inf? (fx= (oracle-next! rng 8) 0))
         (rk (oracle-next! rng 3)) (b (oracle-next! rng 12))
         (pr (if (fx= (oracle-next! rng 8) 0) 1 0))
         (sw (if (fx= (oracle-next! rng 8) 0) 1 0))
         (q4c (if (fx= (oracle-next! rng 8) 0) 0 (fx+ 1 (oracle-next! rng 48))))
         (q4l (oracle-next! rng 52))
         (q2c (if (fx= (oracle-next! rng 8) 0) 0 (fx+ 1 (oracle-next! rng 96))))
         (q2l (oracle-next! rng 100)) (stc (fx+ 1 (oracle-next! rng 64)))
         (t2s (oracle-next! rng (fx+ stc 4))) (gep (oracle-next! rng 100))
         (cep (oracle-next! rng 120)) (wb (oracle-next! rng 6)) (mwb (oracle-next! rng 6))
         (ca (oracle-next! rng 20000)) (va4 (oracle-next! rng 20000))
         (va2 (oracle-next! rng 20000)) (hy (oracle-next! rng 60)))
    (chk! "kont_eq_eqd_midturn_dual_tier_blit"
          (ewm.eqd-midturn-dual-tier-blit-action
            cl? pf? t1? iq4? iq2? inf? rk b pr sw q4c q4l q2c q2l t2s stc gep cep wb mwb ca va4 va2 hy)
          cl? pf? t1? iq4? iq2? inf? rk b pr sw q4c q4l q2c q2l t2s stc gep cep wb mwb ca va4 va2 hy))
  (let ((cl? (fx= (oracle-next! rng 8) 0)) (act? (fx> (oracle-next! rng 4) 0))
        (pr  (if (fx= (oracle-next! rng 8) 0) 1 0))
        (sw  (if (fx= (oracle-next! rng 8) 0) 1 0))
        (cur (oracle-next! rng 128)) (wnt (oracle-next! rng 160)))
    (chk! "kont_eq_eqd_retained_surge_resize"
          (ewm.eqd-retained-surge-resize-action cl? act? pr sw cur wnt) cl? act? pr sw cur wnt))
  (let ((ar? (fx> (oracle-next! rng 5) 0)) (ps? (fx> (oracle-next! rng 5) 0))
        (isp? (oracle-bool! rng)) (fr? (fx> (oracle-next! rng 6) 0))
        (cg (oracle-next! rng 4)) (cf (oracle-next! rng 4)) (dw (oracle-next! rng 6))
        (hm (oracle-next! rng 4500)) (mg (oracle-next! rng 1800)))
    (chk! "kont_eq_eqd_protected_span_cert_next"
          (ewm.eqd-protected-span-cert-next-packed ar? ps? isp? fr? cg cf dw hm mg)
          ar? ps? isp? fr? cg cf dw hm mg))
  (let ((sg? (fx> (oracle-next! rng 5) 0))
        (fl  (if (fx= (oracle-next! rng 6) 0) 65536 (fx+ 39322 (oracle-next! rng 26214))))
        (b   (oracle-next! rng 24)) (tk (oracle-next! rng 16))
        (ec  (oracle-next! rng 256)) (q2l (if (fx= (oracle-next! rng 3) 0) 0 (oracle-next! rng 128)))
        (ne  (oracle-next! rng 256)) (cp (oracle-next! rng 350)))
    (chk! "kont_eq_eqd_dual_tier_spec_union_cap"
          (ewm.eqd-dual-tier-spec-union-cap sg? fl b tk ec q2l ne cp) sg? fl b tk ec q2l ne cp))
  (let* ((sg? (fx> (oracle-next! rng 5) 0)) (rk (oracle-next! rng 4))
         (fl  (if (fx= (oracle-next! rng 6) 0) 65536 (fx+ 35000 (oracle-next! rng 35000))))
         (b   (oracle-next! rng 24)) (ne (fx+ 16 (oracle-next! rng 240)))
         (ec  (oracle-next! rng (fx+ ne 16))))
    (chk! "kont_eq_eqd_surge_root_floor_q16"
          (ewm.eqd-surge-coalesced-root-floor-q16 sg? rk fl b ec ne) sg? rk fl b ec ne)))

(register-lean-equivalence-suite! 'surge-union-and-q2 14 step-surge-union-and-q2-oracle!)

(def surge-union-and-q2-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Surge Wave Union & Elastic Q2 Dual-Tier"
    (test-case "14 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'surge-union-and-q2 14 step-surge-union-and-q2-oracle! 10000)))))
