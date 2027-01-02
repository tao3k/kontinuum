;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: MCONe Resync, Horizon,
;;; Streaming Calibrator, Coexistent Spacetime & Latent Bellman (10 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/mcone-and-spacetime-oracle-test.ss`)

(import :std/test
        (only-in :clan/poo/object .cc)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/device-program-waves wf.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy csp.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/interface ldl.)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/features/mcone/interface mc.))

(export mcone-and-spacetime-oracle-test
        step-mcone-and-spacetime-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%encode-resync-sym sym) => :fixnum
  (case sym ((noop) 0) ((sync-prefill) 1) ((rollback-prefix) 2) ((purge-reset) 3) (else -1)))

(def (%encode-regime-sym sym) => :fixnum
  (case sym ((fanout-guard) 0) ((balanced-adaptive) 1) ((aggressive-deep) 2) (else -1)))

(def (step-mcone-and-spacetime-oracle! rng chk!)
  (let* ((so? (oracle-bool! rng)) (es? (oracle-bool! rng)) (cg? (oracle-bool! rng))
         (db (oracle-next! rng 256)) (da (if (fx= (oracle-next! rng 4) 0) db (fx+ db (oracle-next! rng 256))))
         (tp (if (fx= (oracle-next! rng 5) 0) da (oracle-next! rng 512))))
    (chk! "kont_eq_resync_action" (%encode-resync-sym (mc.mcone-neural-spine-sync-action so? es? cg? db da tp)) so? es? cg? db da tp))
  (let ((dr (fx+ 1 (oracle-next! rng 12))) (mr (oracle-next! rng 6)) (sc (fx+ 4 (oracle-next! rng 29)))
        (pd (fx+ 1 (oracle-next! rng 20))) (mg (oracle-next! rng 10001)) (cm (oracle-next! rng 10001))
        (nf (oracle-next! rng 6)) (en? (oracle-bool! rng)))
    (chk! "kont_eq_adaptive_root_width" (mc.mcone-adaptive-root-width dr mr sc pd mg cm nf en?) dr mr sc pd mg cm nf en?))
  (let ((rec? (oracle-bool! rng)) (p1 (oracle-next! rng 10001)) (mg (oracle-next! rng 10001))
        (ew (oracle-next! rng 10001)) (pl (oracle-next! rng 20)))
    (chk! "kont_eq_neural_horizon_depth" (mc.mcone-neural-spine-horizon-budget rec? p1 mg ew pl) rec? p1 mg ew pl))
  (let ((cw (oracle-next! rng 33)) (na (oracle-next! rng 33)) (pc (oracle-next! rng 65))
        (ng (oracle-next! rng 40)) (rb (fx* 256 (oracle-next! rng 64))) (bb (fx* 65536 (oracle-next! rng 128))))
    (chk! "kont_eq_adaptive_scratch_width" (wf.recur-replay-adaptive-scratch-width cw na pc ng rb bb) cw na pc ng rb bb))
  (let ((cb (oracle-next! rng 12000)) (ob (oracle-next! rng 12000)) (ab (oracle-next! rng 10000)))
    (chk! "kont_eq_ewma_update_bps" (mc.mcone-ewma-update-bps cb ob ab) cb ob ab))
  (let* ((ew (oracle-next! rng 10001)) (lo (oracle-next! rng 9999))
         (hi (fx+ lo (fx+ 1 (oracle-next! rng (fx- 10000 lo)))))
         (pol (.cc mc.MconeCalibratorPolicy. low-accept-bps: lo high-accept-bps: hi init-accept-bps: ew))
         (cal (mc.new-mcone-calibrator-state policy: pol)))
    (chk! "kont_eq_calibrator_regime" (%encode-regime-sym (mc.mcone-calibrator-regime cal)) ew lo hi))
  (let ((ov? (oracle-bool! rng)) (b (oracle-next! rng 17)) (k (oracle-next! rng 17))
        (e (oracle-next! rng 260)) (h (oracle-next! rng 3000)))
    (chk! "kont_eq_sc3_union_cap" (csp.sc3-speculative-union-cap ov? b k e h) ov? b k e h))
  (let* ((ex? (oracle-bool! rng)) (dt (oracle-next! rng 32))
         (wt (if (fx= (oracle-next! rng 4) 0) dt (oracle-next! rng 32)))
         (dc (oracle-next! rng 8)) (wc (if (fx= (oracle-next! rng 2) 0) dc (oracle-next! rng 8)))
         (cu (oracle-next! rng 20000)) (bh (oracle-next! rng 20000))
         (dl (oracle-next! rng 20000)) (wl2 (fxmax 0 (fx+ dl (fx- (oracle-next! rng 1200) 600)))) (eps (oracle-next! rng 700)))
    (chk! "kont_eq_quotient_prefix_accept" (mc.quotient-prefix-accept? ex? dt wt dc wc cu bh dl wl2 eps)
          ex? dt wt dc wc cu bh dl wl2 eps))
  (let* ((tr (fx* 4096 (fx+ 1 (oracle-next! rng 16)))) (av (oracle-next! rng (fx+ tr 1)))
         (mq (fx* 1024 (fx+ 1 (oracle-next! rng 40)))) (nl (oracle-next! rng 65))
         (fw (oracle-next! rng 50)) (qm (oracle-next! rng 17)) (sw (oracle-next! rng 3)) (pl (oracle-next! rng 3)))
    (chk! "kont_eq_coexistent_budget_and_quantum" (csp.coexistent-budget-and-quantum-pack tr av mq nl fw qm sw pl)
          tr av mq nl fw qm sw pl))
  (let ((ta? (oracle-bool! rng)) (rc (oracle-next! rng 2000)) (ra (fx+ 100 (oracle-next! rng 1500)))
        (md (fx+ 1000 (oracle-next! rng 400))) (d1 (oracle-next! rng 200)) (d2 (oracle-next! rng 200))
        (d3 (oracle-next! rng 200)) (eps (oracle-next! rng 100)) (si (oracle-next! rng 8)) (ms (fx+ 1 (oracle-next! rng 8)))
        (lh (oracle-next! rng 2500)) (ch (oracle-next! rng 1500)) (tc (fx+ 1 (oracle-next! rng 500)))
        (sc (oracle-next! rng 100)) (ca (oracle-next! rng 8)) (mg (oracle-next! rng 6)) (bw (fx+ 1 (oracle-next! rng 16))))
    (chk! "kont_eq_latent_bellman_verdict" (ldl.latent-bellman-verdict ta? rc ra md d1 d2 d3 eps si ms lh ch tc sc ca mg bw)
          ta? rc ra md d1 d2 d3 eps si ms lh ch tc sc ca mg bw)))

(register-lean-equivalence-suite! 'mcone-and-spacetime 10 step-mcone-and-spacetime-oracle!)

(def mcone-and-spacetime-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: MCONe & Coexistent Spacetime"
    (test-case "10 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'mcone-and-spacetime 10 step-mcone-and-spacetime-oracle! 10000)))))
