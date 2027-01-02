;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Quaternary Manifold, Bucket-3
;;; Failover, Cross-Vocab Margin & Federated L0 Promotion (16 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/quaternary-and-federation-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.))

(export quaternary-and-federation-oracle-test
        step-quaternary-and-federation-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-quaternary-and-federation-oracle! rng chk!)
  (let ((gr (oracle-next! rng 2000)) (vm (oracle-next! rng 2000)) (dt (oracle-next! rng 4000000)))
    (chk! "kont_eq_sgpt_fault_dispatch_mode" (qsm.quaternary-sgpt-fault-dispatch-mode gr vm dt) gr vm dt))
  (let ((ht? (oracle-bool! rng)) (sv? (oracle-bool! rng)) (ts (oracle-next! rng 2048)) (uf (oracle-next! rng 2048)) (bl (oracle-next! rng 512)))
    (chk! "kont_eq_cot_turn_compaction_plan" (qsm.quaternary-cot-turn-compaction-plan ht? sv? ts uf bl) ht? sv? ts uf bl))
  (let ((q? (oracle-bool! rng)) (a? (oracle-bool! rng)) (b? (oracle-bool! rng))
        (rk (oracle-next! rng 200)) (tc (oracle-next! rng 160)) (ds (oracle-next! rng 900)) (rs (oracle-next! rng 800))
        (cm (if (fx= (oracle-next! rng 2) 0) #b1111 (oracle-next! rng 16))))
    (chk! "kont_eq_plasticity_quiescent_commit_gate" (qsm.quaternary-plasticity-commit-gate q? a? b? rk tc ds rs cm #b1111)
          q? a? b? rk tc ds rs cm #b1111))
  (let ((d? (oracle-bool! rng)) (n? (oracle-bool! rng)) (c? (oracle-bool! rng))
        (ed (oracle-next! rng 10)) (ld (oracle-next! rng 10)) (ep (oracle-next! rng 10)) (lp (oracle-next! rng 10))
        (rs (if (fx= (oracle-next! rng 3) 0) 0 (oracle-next! rng 4))) (rk (oracle-next! rng 180)))
    (chk! "kont_eq_l0_morphism_admissible" (qsm.l0-serving-short-circuit-admissible? d? n? c? ed ld ep lp rs rk 105)
          d? n? c? ed ld ep lp rs rk 105))
  (let ((w? (oracle-bool! rng)) (l? (oracle-bool! rng)) (f? (oracle-bool! rng)) (sp? (oracle-bool! rng))
        (as (oracle-next! rng 4)) (ss (oracle-next! rng 3)) (si (oracle-next! rng 10)) (ts (oracle-next! rng 10))
        (pb (if (fx= (oracle-next! rng 4) 0) (fx+ 8388500 (oracle-next! rng 120)) (oracle-next! rng 8000000))) (rk (oracle-next! rng 140)))
    (chk! "kont_eq_bucket3_split_merkle_slab_admitted" (qsm.bucket3-split-merkle-slab-admissible? w? l? f? sp? as ss si ts pb rk 105)
          w? l? f? sp? as ss si ts pb rk 105))
  (let ((ok0? (oracle-bool! rng)) (ok1? (oracle-bool! rng)) (g0 (oracle-next! rng 20)) (g1 (oracle-next! rng 20)))
    (chk! "kont_eq_bucket3_pingpong_takeover_select" (qsm.bucket3-pingpong-takeover-select ok0? ok1? g0 g1) ok0? ok1? g0 g1))
  (let* ((cc? (oracle-bool! rng)) (wo? (oracle-bool! rng)) (lo? (oracle-bool! rng))
         (cp (oracle-next! rng 512)) (tp2 (fxmax 0 (fx+ cp (fx- (oracle-next! rng 32) 4))))
         (sd (oracle-next! rng 32)) (td (oracle-next! rng 32)) (tc (if (fx= (oracle-next! rng 5) 0) 300 16)))
    (chk! "kont_eq_bucket3_failover_replay_plan" (qsm.bucket3-failover-replay-plan cc? wo? lo? cp tp2 sd td tc)
          cc? wo? lo? cp tp2 sd td tc))
  (let ((u? (oracle-bool! rng)) (m? (oracle-bool! rng)) (sv? (oracle-bool! rng)) (sw? (oracle-bool! rng))
        (ht? (oracle-bool! rng)) (av? (oracle-bool! rng)) (ek (oracle-next! rng 4))
        (pb (if (fx= (oracle-next! rng 5) 0) (fx+ 65460 (oracle-next! rng 40)) (oracle-next! rng 65472)))
        (rk (oracle-next! rng 130)) (bm (fx+ 999800 (oracle-next! rng 400))) (eh (fx+ 1 (oracle-next! rng 40))))
    (chk! "kont_eq_bucket1_heterogeneous_cartridge_verdict"
          (qsm.bucket1-heterogeneous-cartridge-verdict u? ek pb m? rk 105 sv? sw? ht? av? bm eh)
          u? m? sv? sw? ht? av? ek pb rk 105 bm eh))
  (let* ((vs (if (fx= (oracle-next! rng 8) 0) (oracle-next! rng 3) (fx+ 2 (oracle-next! rng 262200))))
         (bw (if (fx= (oracle-next! rng 10) 0) 0 16))
         (t1 (if (fx> vs 0) (oracle-next! rng (fx+ vs 4)) 0))
         (tt (if (fx= (oracle-next! rng 3) 0) t1 (oracle-next! rng (fx+ vs 8)))))
    (chk! "kont_eq_targeted_margin_mode" (qsm.targeted-lmhead-margin-probe-mode tt t1 vs bw) tt t1 vs bw))
  (let ((hp? (oracle-bool! rng)) (pm (fx+ 999500 (oracle-next! rng 1000))) (cm (fx+ 999500 (oracle-next! rng 1000))) (eh (fx+ 1 (oracle-next! rng 40))))
    (chk! "kont_eq_cross_vocab_seq_step" (qsm.cross-vocab-sequence-margin-step hp? pm cm eh) hp? pm cm eh))
  (let ((tc (oracle-next! rng 72)) (bm (fx+ 999800 (oracle-next! rng 400))) (eh (fx+ 1 (oracle-next! rng 40))))
    (chk! "kont_eq_cross_vocab_seq_verdict" (qsm.cross-vocab-sequence-margin-verdict tc 64 bm eh) tc 64 bm eh))
  (let ((vc (oracle-next! rng 4)) (pn? (oracle-bool! rng)) (ln? (oracle-bool! rng)) (rk (oracle-next! rng 140))
        (cd (oracle-next! rng 12)) (ld (oracle-next! rng 12)) (cp (oracle-next! rng 12)) (lp (oracle-next! rng 12)))
    (chk! "kont_eq_federated_l0_promotion_admitted" (qsm.federated-l0-promotion-admissible? vc pn? ln? rk 105 cd ld cp lp)
          pn? ln? vc rk 105 cd ld cp lp))
  (let ((pc (oracle-next! rng 5)) (mc (oracle-next! rng 5)) (mm? (oracle-bool! rng)) (ws? (oracle-bool! rng))
        (cm (fx+ 999800 (oracle-next! rng 500))) (eh (fx+ 1 (oracle-next! rng 40))))
    (chk! "kont_eq_template_prefix_align_action" (qsm.template-prefix-align-action pc mc mm? ws? cm eh) mm? ws? pc mc cm eh))
  (let ((ts (oracle-next! rng 24)) (ci (oracle-next! rng 20)) (tl (if (fx= (oracle-next! rng 6) 0) 300 (oracle-next! rng 24)))
        (db (if (fx= (oracle-next! rng 4) 0) (fx+ 8388500 (oracle-next! rng 120)) (oracle-next! rng 8000000)))
        (ms (if (fx= (oracle-next! rng 12) 0) 0 8388544)))
    (chk! "kont_eq_bucket3_cutset_cadence_action" (qsm.bucket3-cutset-cadence-action ts ci tl db ms) ts ci tl db ms))
  (let ((att (oracle-next! rng 12)) (ma (oracle-next! rng 12)) (tc? (oracle-bool! rng)) (si? (fx= (oracle-next! rng 3) 0))
        (bb (if (fx= (oracle-next! rng 10) 0) 0 (fx+ 50 (oracle-next! rng 600))))
        (cb (if (fx= (oracle-next! rng 8) 0) 65000 (fx+ 200 (oracle-next! rng 4000)))))
    (chk! "kont_eq_bucket3_lease_retry_action" (qsm.bucket3-takeover-lease-retry-action att ma tc? si? bb cb) tc? si? att ma bb cb))
  (let ((hs? (oracle-bool! rng)) (ci (oracle-next! rng 20)) (tl (oracle-next! rng 22)) (eh (oracle-next! rng 600)) (lr (oracle-next! rng 22)))
    (chk! "kont_eq_live_federation_boot_admitted" (qsm.live-federation-boot-admitted hs? ci tl eh lr) hs? ci tl eh lr)))

(register-lean-equivalence-suite! 'quaternary-and-federation 16 step-quaternary-and-federation-oracle!)

(def quaternary-and-federation-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Quaternary Manifold & Federation"
    (test-case "16 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'quaternary-and-federation 16 step-quaternary-and-federation-oracle! 10000)))))
