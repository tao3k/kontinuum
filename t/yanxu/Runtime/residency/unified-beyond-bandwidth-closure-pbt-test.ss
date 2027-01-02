;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Constitutional Law 16 PBT:
;;;   Unified Beyond-Bandwidth BPAT Collapse, Reactive 4-Accelerator Defeat
;;;   Epoch Fan-Out, Zero-Cold-Turn-1 KONTGAR1 Hydration & Dense-vs-MoE Separation.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/runtime/residency/epistemic-unified-pipeline)

(export unified-beyond-bandwidth-closure-pbt-test)

(def unified-beyond-bandwidth-closure-pbt-test
  (test-suite "Constitutional Law 16: Unified Beyond-Bandwidth BPAT & Epoch-Coherent Closure"
    (test-case "UC-1a..1c & [RED-NEG-UC-1..2]: reactive 4-accelerator defeat fan-out"
      (let ((c (create-unified-epoch-coord 0)))
        (check (unified-epoch-all-coherent? c) => #t)
        (check (unified-epoch-admit-draft? c) => #t)
        (check (unified-epoch-admit-super32-anchors? c) => #t)
        ;; Defeat bump MUST fail-closed before fan-out completes (`UC-1a`, `[RED-NEG-UC-1..2]`).
        (let ((plan (unified-epoch-bump-defeat! c '("work-legacy-valve-offset"))))
          (check (unified-fanout-plan-target-gen plan) => 1)
          (check (unified-fanout-plan-purge-drafter? plan) => #t)
          (check (unified-fanout-plan-purge-trace-jit? plan) => #t)
          (check (unified-fanout-plan-resync-super32? plan) => #t)
          (check (unified-fanout-plan-clear-holo-moe? plan) => #t)
          (check (unified-epoch-all-coherent? c) => #f)
          (check (unified-epoch-admit-draft? c) => #f)
          (check (unified-epoch-admit-super32-anchors? c) => #f)
          ;; Surviving anchor filter strips defeated physical block (`[RED-NEG-UC-2]`).
          (let ((blks (unified-epoch-filter-surviving-anchors
                        c '(("charter-thermal-core" . 4)
                            ("work-legacy-valve-offset" . 9)
                            ("charter-thermal-core" . 4)
                            ("aux-coolant-spec" . 12)))))
            (check blks => '(4 12))))
        ;; Atomic fan-out restores full coherency & is idempotent (`UC-1b/1c`).
        (check (unified-epoch-complete-fanout! c) => #t)
        (check (unified-epoch-all-coherent? c) => #t)
        (check (unified-epoch-admit-draft? c) => #t)
        (check (unified-epoch-admit-super32-anchors? c) => #t)
        (check (unified-epoch-coord-closure-gen c) => 1)
        (check (unified-epoch-coord-fanouts-completed c) => 1)))

    (test-case "UC-2a..2c & [RED-NEG-UC-3..4]: model-digest / domain / epoch fence codec"
      (let* ((fp-openjev #x112233445566)
             (fp-gemma4  #x665544332211)
             (tr1 (make-epistemic-trajectory-cartridge fp-openjev '#s32(101 202) '#s32(303 404 505) 4))
             (tr2 (make-epistemic-trajectory-cartridge fp-openjev '#s32(606 707) '#s32(808 909) 2))
             (coords '((0 . 12) (1 . 47) (2 . 99)))
             (u8 (unified-encode-accel-bundle
                   "openjev-4b/q4_0" fp-openjev "orbital_a" 3 (list tr1 tr2) coords)))
        ;; Same-model, same-domain, fresh-epoch restart admits 100% (`UC-2c`).
        (let ((ok (unified-decode-and-fence-accel-bundle u8 "openjev-4b/q4_0" fp-openjev "orbital_a" 3)))
          (check (unified-hydration-fence-receipt-admitted? ok) => #t)
          (check (unified-hydration-fence-receipt-reason ok) => 'ok)
          (check (length (unified-hydration-fence-receipt-admitted-trajs ok)) => 2)
          (check (unified-hydration-fence-receipt-admitted-holo-coords ok) => coords)
          (check (unified-hydration-fence-receipt-foreign-traj-rejected ok) => 0)
          (check (unified-hydration-fence-receipt-foreign-holo-rejected ok) => 0))
        ;; Cross-model upgrade (`OpenJEV-4B -> Gemma-4-26B-A4B`) rejects 100% fail-closed (`UC-2b`, `[RED-NEG-UC-3]`).
        (let ((xm (unified-decode-and-fence-accel-bundle u8 "gemma4-26b/q4_0" fp-gemma4 "orbital_a" 3)))
          (check (unified-hydration-fence-receipt-admitted? xm) => #f)
          (check (unified-hydration-fence-receipt-reason xm) => 'foreign-model-rejected)
          (check (unified-hydration-fence-receipt-admitted-trajs xm) => '())
          (check (unified-hydration-fence-receipt-admitted-holo-coords xm) => '())
          (check (unified-hydration-fence-receipt-foreign-traj-rejected xm) => 2)
          (check (unified-hydration-fence-receipt-foreign-holo-rejected xm) => 3))
        ;; Cross-tenant domain isolation rejects 100% fail-closed (`[RED-NEG-UC-4]`).
        (let ((xd (unified-decode-and-fence-accel-bundle u8 "openjev-4b/q4_0" fp-openjev "orbital_b" 3)))
          (check (unified-hydration-fence-receipt-admitted? xd) => #f)
          (check (unified-hydration-fence-receipt-reason xd) => 'foreign-domain-rejected)
          (check (unified-hydration-fence-receipt-foreign-traj-rejected xd) => 2))
        ;; Stale pre-defeat bundle (`gen=3 < min-gen=4`) rejects fail-closed (`UC-1a`).
        (let ((st (unified-decode-and-fence-accel-bundle u8 "openjev-4b/q4_0" fp-openjev "orbital_a" 4)))
          (check (unified-hydration-fence-receipt-admitted? st) => #f)
          (check (unified-hydration-fence-receipt-reason st) => 'stale-defeat-epoch-rejected))))

    (test-case "UC-3a..3d & [RED-NEG-UC-5..6]: Law 1 Beyond-Bandwidth regime arbiter & CLOS-MOP"
      ;; Prompt injection ALWAYS fails closed to `shannon-floor-b1` (`UC-3a`).
      (let ((r0 (unified-arbiter-select-regime
                  EpistemicBpatRegimeArbiter. 8 #t #t #t 4 2 128 #f #t)))
        (check (unified-regime-decision-regime r0) => 'shannon-floor-b1)
        (check (unified-regime-decision-reason r0) => 'blocked-prompt-injection))
      ;; Dense M-Cone `W=8` acyclic enters `mcone-antichain-parallel` (`UC-3b/3c`).
      (let ((r1 (unified-arbiter-select-regime
                  EpistemicBpatRegimeArbiter. 8 #t #f #t 0 0 0 #f #f)))
        (check (unified-regime-decision-regime r1) => 'mcone-antichain-parallel)
        (check (unified-regime-decision-beyond-bandwidth? r1) => #t))
      ;; MoE M-Cone WITHOUT `HolographicMoeCoRouter.` blocked fail-closed (`[RED-NEG-UC-5]`).
      (let ((r2 (unified-arbiter-select-regime
                  EpistemicBpatRegimeArbiter. 8 #t #f #t 0 0 0 #t #f)))
        (check (unified-regime-decision-regime r2) => 'shannon-floor-b1)
        (check (unified-regime-decision-reason r2) => 'blocked-unconfined-moe-mcone))
      ;; MoE M-Cone WITH `HolographicMoeCoRouter.` admitted (`UC-3c`).
      (let ((r3 (unified-arbiter-select-regime
                  EpistemicBpatRegimeArbiter. 8 #t #f #t 0 0 0 #t #t)))
        (check (unified-regime-decision-regime r3) => 'mcone-antichain-parallel)
        (check (unified-regime-decision-requires-holo-moe? r3) => #t))
      ;; Grounded 1D enters `grounded-epistemic-1d` iff `epoch-coherent?` (`[RED-NEG-UC-6]`).
      (let ((r4 (unified-arbiter-select-regime
                  EpistemicBpatRegimeArbiter. 1 #t #f #t 3 0 0 #f #f))
            (r5 (unified-arbiter-select-regime
                  EpistemicBpatRegimeArbiter. 1 #t #f #f 3 2 64 #f #f)))
        (check (unified-regime-decision-regime r4) => 'grounded-epistemic-1d)
        (check (unified-regime-decision-beyond-bandwidth? r4) => #t)
        (check (unified-regime-decision-regime r5) => 'shannon-floor-b1)
        (check (unified-regime-decision-reason r5) => 'blocked-stale-defeat-epoch))
      ;; Irreducible 1D cold prose fails closed to Maxwell's Demon `shannon-floor-b1` (`UC-3d`).
      (let ((r6 (unified-arbiter-select-regime
                  EpistemicBpatRegimeArbiter. 1 #t #f #t 0 0 0 #f #f)))
        (check (unified-regime-decision-regime r6) => 'shannon-floor-b1)
        (check (unified-regime-decision-reason r6) => 'maxwell-cold-shannon-floor))
      ;; Beyond-Bandwidth `BPAT` accounting (`OpenJEV-4B` `2.36 GB`, `12 tok/w`, `216 tok/s` -> `509.8 GB/s`!).
      (let ((st (unified-bpat-beyond-bandwidth-stats 2.363e9 2.363e9 0.0 12.0 216.0)))
        (check (cdr (assq 'beyond-bandwidth? st)) => #t)
        (check (> (cdr (assq 'bpat-reduction-x st)) 11.9) => #t)
        (check (> (cdr (assq 'effective-gbs st)) 500.0) => #t))
      ;; POO prototype constitutional invariants (`0` external weights, `0` prompt injection, `0-ULP`).
      (check (.@ EpistemicUnifiedPipeline. endogenous-zero-weight-draft?) => #t)
      (check (.@ EpistemicUnifiedPipeline. zero-prompt-injection?) => #t)
      (check (.@ EpistemicUnifiedPipeline. zero-ulp-exact?) => #t))))
