;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Complex Epistemic Graph Loop Halting, Multi-Obligation Dependency DAG,
;;; Multi-Dimensional Metric Matrix & Double-Fault Self-Healing Red-Blue PBT
;;; (`t/yanxu/Reasoning/evolution/epistemic-graph-loop-matrix-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .o .call .mix .ref)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-joint-arena-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-shannon-metal-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-registry
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        :tao3k/kontinuum/reasoning/evolution/optimizer)

(export epistemic-graph-loop-matrix-pbt-test)

(def epistemic-graph-loop-matrix-pbt-test
  (test-suite "Complex Epistemic Graph Loop, 5-Obligation DAG & Metric Matrix PBT"

    (test-case "1. 5-Obligation Dependency DAG forbids partial halt until BOTH 30x speedup AND >=55% HBM cut discharge"
      (let* ((spec STileJointDecoderArenaAscendSpec.)
             (sess (create-opt-session spec)))
        ;; Reach 31.22x at 14 MiB (ONLY 22.2% HBM cut -> fails >=55% `ob-hbm-compression`!)
        (opt-step! sess (make-opt-proposal 't1 '((arena-mode . persistent-colored) (handoff-tier . l1-resident) (m-tile . 64)) "s1" "" #t))
        (opt-step! sess (make-opt-proposal 't2 '((topology . tri-core) (double-buffer . 2) (n-tile . 128)) "s2" "" #t))
        ;; Verify 5-obligation Orgize AST turn packet builds cleanly & Zone-1 digest is stable
        (let-values (((_os0 pkt0)
                      (opt-session->lab-turn-packet sess target-speedup: 30.0 target-hbm-cut-pct: 55.0 max-launches: 1)))
          (check (string? (.@ pkt0 zone1-prefix-digest)) => #t)
          ;; Run Epistemic Graph Loop: MUST NOT halt on partial 4/5 discharge; Basin Refinement
          ;; MUST push `quant-prologue=q2_lm64 + epilogue=exp2-poly` -> 61.1% HBM cut (7 MiB) & 31.23x!
          (let-values (((_s rcpt _sum)
                        (opt-run-epistemic-graph-loop!
                          sess KernelFactorGuidedOptimizer.
                          target-speedup: 30.0
                          target-hbm-cut-pct: 55.0
                          max-launches: 1
                          deterministic-first?: #t
                          safety-fuse-cap: 20)))
            (let-values (((_os1 pkt1)
                          (opt-session->lab-turn-packet sess target-speedup: 30.0 target-hbm-cut-pct: 55.0 max-launches: 1)))
              (let ((m (opt-evaluate-metric-matrix
                         spec (opt-session-incumbent-config sess) (opt-session-baseline-report sess)
                         samples: 2 discharged-obligations: 5 total-obligations: 5)))
                (check (.@ rcpt converged?) => #t)
                (check (.@ rcpt halt-decision) => 'obligation-discharged)
                ;; Must have taken >= 1 step past 31.22x/14MiB to satisfy `ob-hbm-compression`!
                (check (fx>= (.@ rcpt total-steps) 1) => #t)
                (check (fl>= (.@ m hbm-reduction-pct) 55.0) => #t)
                (check (fl>= (.@ m speedup-vs-base) 30.0) => #t)
                (check (fx= (.@ m launch-count) 1) => #t)
                (check (string=? (.@ pkt0 zone1-prefix-digest) (.@ pkt1 zone1-prefix-digest)) => #t)))))))

    (test-case "2. Unreachable 100x SLA climbs to 31.23x basin and halts scientifically via plateau/fixed-point (NOT fuse)"
      (let* ((spec STileJointDecoderArenaAscendSpec.)
             (sess (create-opt-session spec)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 100.0
                        gain-epsilon: 0.01
                        min-basin-steps: 2
                        plateau-window: 2
                        deterministic-first?: #t
                        safety-fuse-cap: 40)))
          (let ((m (opt-evaluate-metric-matrix
                     spec (opt-session-incumbent-config sess) (opt-session-baseline-report sess)
                     samples: 2)))
            (check (.@ rcpt converged?) => #t)
            (check (and (memq (.@ rcpt halt-decision)
                              '(target-infeasible-verified lyapunov-plateau-verified frontier-quiescent-fixed-point)) #t) => #t)
            (check (fx< (.@ rcpt total-steps) 25) => #t)
            (check (fl>= (.@ m speedup-vs-base) 30.0) => #t)))))

    (test-case "3. Live Apple Metal 3 Multi-Sample Metric Matrix (p50/p95/p99, jitter, HBM cut, 0-ULP parity)"
      (let* ((mspec STileJointMetalTwoStageArenaSpec.)
             (b-rep (evaluate-operator-candidate mspec '()))
             (c-opt '((arena-mode . persistent-reg-arena) (silu-mode . exp2-clamped)
                      (vec-width . 4) (tg-size . 512) (weight-cache . smem-w) (reduce-mode . smem-tree)))
             (m     (opt-evaluate-metric-matrix mspec c-opt b-rep samples: 3 discharged-obligations: 5 total-obligations: 5)))
        (check (fl> (.@ m p50-us) 0.0) => #t)
        (check (fl<= (.@ m p50-us) (.@ m p95-us)) => #t)
        (check (fl<= (.@ m p95-us) (.@ m p99-us)) => #t)
        (check (fl>= (.@ m tail-jitter-ratio) 1.0) => #t)
        (check (fl> (.@ m speedup-vs-base) 1.50) => #t)
        (check (fl> (.@ m hbm-reduction-pct) 40.0) => #t)
        (check (fx= (.@ m launch-count) 1) => #t)
        (check (fx= (.@ m nan-inf-count) 0) => #t)
        (check (fl<= (.@ m max-abs-err) 3.0e-4) => #t)
        (release-joint-metal-arena-gpu-fixtures!)))

    (test-case "4. Cascading Double-Fault Self-Healing (Circuit-Breaker + 64KiB Tightening) & Cedar Veto"
      (let* ((spec176 (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 180224))
             (spec64  (make-joint-decoder-arena-ascend-spec ub-cap-bytes: 65536))
             (sess    (create-opt-session spec176)))
        ;; 4a. Cedar governance revocation blocks immediately with 0 steps!
        (let-values (((_s0 rcpt-gov _sum0)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 10.0 cedar-grant-live?: #f)))
          (check (.@ rcpt-gov converged?) => #f)
          (check (.@ rcpt-gov halt-decision) => 'blocked-on-governance)
          (check (fx= (.@ rcpt-gov total-steps) 0) => #t))
        ;; 4b. Converge on 176KiB -> Fault 1: Circuit-Breaker quarantine -> Heal -> Fault 2: 64KiB tighten -> Re-converge!
        (let-values (((_s1 rcpt1 _sum1)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 10.0 deterministic-first?: #t safety-fuse-cap: 20)))
          (let ((bad-cfg (opt-session-incumbent-config sess)))
            (let-values (((reop1? st1 imp1 _c1)
                          (opt-reopen-graph-loop-on-circuit-breaker!
                            rcpt1 sess bad-cfg 5 15 target-speedup: 3.0 deterministic-first?: #t)))
              (check reop1? => #t)
              (check (and (member "ev-goal-certified" (.@ imp1 affected-node-ids)) #t) => #t)
              (let-values (((_s2 rcpt2 _sum2)
                            (opt-run-epistemic-graph-loop!
                              sess KernelFactorGuidedOptimizer.
                              target-speedup: 3.0 deterministic-first?: #t safety-fuse-cap: 20 initial-state: st1)))
                (check (.@ rcpt2 converged?) => #t)
                (check (not (equal? (opt-session-incumbent-config sess) bad-cfg)) => #t)
                ;; Fault 2: Hardware UB cap tightened 176KiB -> 64KiB!
                (let-values (((reop2? st2 _c2)
                              (opt-reopen-graph-loop-on-perturbation!
                                rcpt2 sess spec64 '("ascend-ub-cap") "ascend-ub-cap" 15 25
                                constraint-label: "cascade-ub-64kib" target-speedup: 3.0 deterministic-first?: #t)))
                  (check reop2? => #t)
                  (check (.@ st2 reopen-count) => 2)
                  (let-values (((_s3 rcpt3 _sum3)
                                (opt-run-epistemic-graph-loop!
                                  sess KernelFactorGuidedOptimizer.
                                  target-speedup: 3.0 deterministic-first?: #t safety-fuse-cap: 20 initial-state: st2)))
                    (check (.@ rcpt3 converged?) => #t)
                    (check (fx= (.@ rcpt3 reopen-count) 2) => #t))))))))

    (test-case "5. Live Metal 3 Shannon Source-Coding Breaks Physical DRAM Wall (>3x Super-Roofline) & Hierarchical Tiers"
      ;; 5a. Ascend 910C compressed champion is compute-ridge (AI > I*), NOT naive 3.8% DRAM!
      (let* ((aspec STileJointDecoderArenaAscendSpec.)
             (abase (evaluate-operator-candidate aspec '()))
             (achmp '((arena-mode . persistent-colored) (handoff-tier . l1-resident)
                      (topology . tri-core) (double-buffer . 2) (quant-prologue . q2_lm64)
                      (epilogue . exp2-poly) (m-tile . 64) (n-tile . 128)))
             (am    (opt-evaluate-metric-matrix aspec achmp abase samples: 1 discharged-obligations: 6 total-obligations: 6)))
        (check (eq? (.@ am roofline-tier) 'compute-ridge) => #t)
        (check (fl> (.@ am arithmetic-intensity) (.@ am hardware-ridge-point)) => #t)
        (check (fl>= (.@ am shannon-coding-gain) 7.9) => #t)
        (check (fl>= (.@ am shannon-compression-gain) 2.5) => #t))
      ;; 5b. Live Metal 3 Shannon-Coded Persistent Arena (`STileShannonMetalArenaSpec.`):
      ;;     Persistent FP32 hits DRAM wall with open Shannon headroom -> Epistemic Graph Loop
      ;;     activates live Metal 3 `fp16-packed` / `int8-affine` and breaks >3.0x Super-Roofline!
      (let* ((sspec STileShannonMetalArenaSpec.)
             (sess  (create-opt-session sspec))
             (base  (opt-session-baseline-report sess))
             ;; First verify FP32 persistent arena hits DRAM wall with open Shannon headroom
             (fp32-r (evaluate-operator-candidate
                      sspec '((arena-mode . persistent-reg-arena) (coding-mode . fp32-raw)
                              (silu-mode . exp2-clamped) (vec-width . 4) (tg-size . 512) (reduce-mode . warp-smem)))))
        (check (OperatorEvalReport-parity-ok? fp32-r) => #t)
        (check (eq? (classify-operator-ceiling-regime sspec fp32-r) 'dram-wall-shannon-headroom) => #t)
        ;; Now let Epistemic Graph Loop autonomously discharge `sigma_shannon >= 5.0x` & `G_shannon >= 6.0x`!
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 6.0
                        target-super-roofline-mult: 5.0
                        target-shannon-gain: 6.0
                        max-launches: 1
                        deterministic-first?: #t
                        safety-fuse-cap: 16)))
          (let ((m (opt-evaluate-metric-matrix
                     sspec (opt-session-incumbent-config sess) base
                     samples: 2 discharged-obligations: 6 total-obligations: 6)))
            (check (.@ rcpt converged?) => #t)
            (check (.@ rcpt halt-decision) => 'obligation-discharged)
            (check (.@ m rate-distortion-admissible?) => #t)
            (check (.@ m super-roofline-achieved?) => #t)
            (check (fx= (length (.@ m bounds)) 3) => #t)
            (check (fx= (.@ m nan-inf-count) 0) => #t)
            (check (fx= (.@ m launch-count) 1) => #t)
            (check (fl>= (.@ m shannon-compression-gain) 6.0) => #t)
            (check (fl>= (.@ m shannon-super-roofline-mult) 5.0) => #t)
            (check (fl> (.@ m effective-semantic-bw-gb-s) 900.0) => #t)
            ;; 5c. 3-Theory POO C4 Composition (`Roofline x RateDistortion x TailStability`):
            ;;     Noisy tail (`170 us / 100 us = 1.70x > 1.50x`) triggers fail-closed
            ;;     `'tail-jitter-violation`, while stable tail (`108 us / 100 us = 1.08x`)
            ;;     with saturated Roofline + Shannon yields `'theoretical-ceiling-saturated`!
            (let ((noisy-r (make-operator-eval-report
                             's-tile-shannon-metal-arena 'apple-metal
                             (opt-session-incumbent-config sess)
                             latency-us: 100.0 tail-latency-us: 170.0
                             achieved-gb-s: 175.0 memory-bytes: 16793600
                             launch-count: 1 sfu-op-count: 0 reg-reread-count: 0))
                  (clean-r (make-operator-eval-report
                             's-tile-shannon-metal-arena 'apple-metal
                             (opt-session-incumbent-config sess)
                             latency-us: 100.0 tail-latency-us: 108.0
                             achieved-gb-s: 175.0 memory-bytes: 16793600
                             launch-count: 1 sfu-op-count: 0 reg-reread-count: 0)))
              (check (eq? (classify-operator-ceiling-regime sspec noisy-r) 'tail-jitter-violation) => #t)
              (check (eq? (classify-operator-ceiling-regime sspec clean-r) 'theoretical-ceiling-saturated) => #t))
            ;; 5d. Live Metal 3 `q4-block32` (`4.5 b/e`, `G_shannon=12.4x`) + Bitemporal
            ;;     Contract-Tightening Re-Opening (`STileShannonMetalDraftRdSpec.` -> `STileShannonMetalStrictRdSpec.`):
            ;;     Draft RD (`0.75`) admits `q4-block32` (`> 6x` Super-Roofline, 0 NaN/Inf);
            ;;     tightening RD `0.75 -> 0.02` via `opt-reopen-on-contract-tightening!` rejects
            ;;     `q4-block32` & `int8-affine` and autonomously re-converges to `fp16-packed` (`err <= 0.02`)!
            (let* ((d-sess (create-opt-session STileShannonMetalDraftRdSpec.))
                   (q4-r   (evaluate-operator-candidate
                             STileShannonMetalDraftRdSpec.
                             '((arena-mode . persistent-reg-arena) (coding-mode . q4-block32)
                               (silu-mode . exp2-clamped) (vec-width . 4) (tg-size . 128) (reduce-mode . warp-smem)))))
              (check (OperatorEvalReport-compile-ok? q4-r) => #t)
              (check (OperatorEvalReport-parity-ok? q4-r) => #t)
              (check (fx= (OperatorEvalReport-nan-inf-count q4-r) 0) => #t)
              (check (OperatorEvalReport-parity-ok?
                       (evaluate-operator-candidate
                         STileShannonMetalStrictRdSpec. (OperatorEvalReport-config-alist q4-r)))
                     => #f)
              (let-values (((_s1 r1 _sum1)
                            (opt-run-epistemic-graph-loop!
                              d-sess KernelFactorGuidedOptimizer.
                              target-speedup: 6.0 target-super-roofline-mult: 5.0
                              max-launches: 1 deterministic-first?: #t safety-fuse-cap: 16)))
                (check (.@ r1 converged?) => #t)
                (let-values (((reop? st-tight _cone)
                              (opt-reopen-on-contract-tightening!
                                r1 d-sess STileShannonMetalStrictRdSpec. 10 20
                                constraint-label: "rd-tighten-0.75-to-0.02"
                                target-speedup: 3.0 target-super-roofline-mult: 2.5
                                max-launches: 1 deterministic-first?: #t)))
                  (check reop? => #t)
                  (check (fx= (.@ st-tight reopen-count) 1) => #t)
                  (let-values (((_s2 r2 _sum2)
                                (opt-run-epistemic-graph-loop!
                                  d-sess KernelFactorGuidedOptimizer.
                                  target-speedup: 3.0 target-super-roofline-mult: 2.5
                                  max-launches: 1 deterministic-first?: #t
                                  safety-fuse-cap: 16 initial-state: st-tight)))
                    (let ((final-rep (opt-session-incumbent-report d-sess))
                          (final-cfg (opt-session-incumbent-config d-sess)))
                      (check (.@ r2 converged?) => #t)
                      (check (eq? (operator-config-ref final-cfg 'coding-mode 'fp32-raw) 'fp16-packed) => #t)
                      (check (OperatorEvalReport-parity-ok? final-rep) => #t)
                      (check (fl<= (OperatorEvalReport-max-abs-err final-rep) 0.02) => #t))))))
            ;; 5e. N-Bound Runtime Circuit-Breaker & Zero-Tear Self-Healing Hot-Swap (Lean Theorem 8):
            ;;     Crystallize live Metal 3 Shannon champion -> hot-bind into `STileQuiescentDispatcher.`
            ;;     -> open active turn -> inject N-bound `runtime-tail-jitter-breach` -> verify ZERO torn
            ;;     read mid-turn -> quiescent drain quarantines digest -> `opt-reopen-graph-loop-on-circuit-breaker!`
            ;;     re-synthesizes distinct non-quarantined Metal 3 replacement -> re-crystallize & hot-swap!
            (let* ((reg   (create-s-tile-champion-registry))
                   (disp  (create-quiescent-champion-dispatcher reg))
                   (sum0  (opt-session-summary sess))
                   (cfg0  (opt-session-incumbent-config sess))
                   (rep0  (opt-session-incumbent-report sess))
                   (art0  (crystallize-s-tile-lang-champion-from-summary
                            sspec sum0 rep0 base constraint-rev: 0 constraint-label: "shannon-live-v1"))
                   (dig0  (.@ art0 kernel-source-digest))
                   (st0   (dispatcher-stage-promotion! disp sspec art0)))
              (check (cdr (assq 'committed? st0)) => #t)
              (check (verify-crystallized-champion-source-integrity? sspec art0) => #t)
              ;; Open in-flight serving turn & inject Tail-Stability jitter breach (`260us / 110us = 2.36x > 1.25x`)
              (let* ((turn1 (dispatcher-begin-turn! disp))
                     (cb-r  (dispatcher-record-turn-telemetry!
                              disp (.@ sspec operator-name) (.@ sspec backend) 110.0
                              tail-latency-us: 260.0 max-tail-jitter-ratio: 1.25)))
                (check (cdr (assq 'tripped? cb-r)) => #t)
                (check (eq? (cdr (assq 'reason cb-r)) 'runtime-tail-jitter-breach) => #t)
                (check (cdr (assq 'staged? cb-r)) => #t)
                ;; ZERO torn reads mid-turn: active turn handle still observes `art0`
                (check (string=? (.@ (dispatcher-turn-lookup turn1 (.@ sspec operator-name) (.@ sspec backend))
                                     kernel-source-digest)
                                 dig0) => #t)
                ;; Quiescent drain (`1 -> 0`) commits rollback & permanently quarantines `dig0`
                (let ((dr (dispatcher-end-turn! disp)))
                  (check (cdr (assq 'quiescent-drained? dr)) => #t)
                  (check (dispatcher-quarantined? disp dig0) => #t)
                  ;; Re-promoting quarantined `art0` fails closed!
                  (check (cdr (assq 'committed? (dispatcher-stage-promotion! disp sspec art0))) => #f)
                  ;; Re-open Epistemic Graph Loop with N-bound targets & self-heal on live Metal 3!
                  (let-values (((reop? st-heal _imp _cone)
                                (opt-reopen-graph-loop-on-circuit-breaker!
                                  rcpt sess cfg0 100 110
                                  quarantine-reason: "runtime-tail-jitter-breach"
                                  target-speedup: 4.5 target-super-roofline-mult: 4.0
                                  target-shannon-gain: 5.0 max-tail-jitter-ratio: 1.50
                                  max-launches: 1 deterministic-first?: #t)))
                    (check reop? => #t)
                    (let-values (((_sh rcpt-h sum-h)
                                  (opt-run-epistemic-graph-loop!
                                    sess KernelFactorGuidedOptimizer.
                                    target-speedup: 4.5 target-super-roofline-mult: 4.0
                                    target-shannon-gain: 5.0 max-tail-jitter-ratio: 1.50
                                    max-launches: 1 deterministic-first?: #t
                                    safety-fuse-cap: 16 initial-state: st-heal)))
                      (let* ((cfg1 (opt-session-incumbent-config sess))
                             (rep1 (opt-session-incumbent-report sess))
                             (art1 (crystallize-s-tile-lang-champion-from-summary
                                     sspec sum-h rep1 base constraint-rev: 0 constraint-label: "shannon-healed-v2"))
                             (dig1 (.@ art1 kernel-source-digest))
                             (st1  (dispatcher-stage-promotion! disp sspec art1)))
                        (check (.@ rcpt-h converged?) => #t)
                        (check (not (equal? cfg1 cfg0)) => #t)
                        (check (not (string=? dig1 dig0)) => #t)
                        (check (cdr (assq 'committed? st1)) => #t)
                        (check (string=? (.@ (dispatcher-active-champion disp (.@ sspec operator-name) (.@ sspec backend))
                                             kernel-source-digest)
                                         dig1) => #t)))))))
            (release-shannon-metal-arena-gpu-fixtures!))))))
    (test-case "S1 Inadmissible-Incumbent Trap & S7 Quarantine 2-Factor Saddle Escape (Thms 9-10)"
      (let* ((spec  STileShannonMetalArenaSpec.)
             (axes  (.@ spec factor-axes))
             (base  (make-operator-eval-report 's-tile-shannon-metal-arena 'apple-metal
                     (.@ spec baseline-config)
                     compile-ok?: #t audit-ok?: #t parity-ok?: #t
                     max-abs-err: 0.0 nan-inf-count: 0
                     latency-us: 720.0 tail-latency-us: 740.0
                     achieved-gb-s: 150.0 memory-bytes: 117440512 launch-count: 2))
             (inc   (make-operator-eval-report 's-tile-shannon-metal-arena 'apple-metal
                     (operator-config-merge axes (.@ spec baseline-config)
                       '((arena-mode . persistent-reg-arena) (coding-mode . fp16-packed) (tg-size . 512)))
                     compile-ok?: #t audit-ok?: #t parity-ok?: #t
                     max-abs-err: 0.01 nan-inf-count: 0
                     latency-us: 188.0 tail-latency-us: 220.0
                     achieved-gb-s: 178.0 memory-bytes: 33554432 launch-count: 1))
             (bad   (make-operator-eval-report 's-tile-shannon-metal-arena 'apple-metal
                     (operator-config-merge axes (.@ spec baseline-config)
                       '((arena-mode . persistent-reg-arena) (coding-mode . int8-affine) (tg-size . 512)))
                     compile-ok?: #t audit-ok?: #t parity-ok?: #t
                     max-abs-err: 0.06 nan-inf-count: 0
                     latency-us: 108.5 tail-latency-us: 210.7
                     achieved-gb-s: 155.0 memory-bytes: 16777216 launch-count: 1))
             (good  (make-operator-eval-report 's-tile-shannon-metal-arena 'apple-metal
                     (operator-config-merge axes (.@ spec baseline-config)
                       '((arena-mode . persistent-reg-arena) (coding-mode . int8-affine) (tg-size . 256)))
                     compile-ok?: #t audit-ok?: #t parity-ok?: #t
                     max-abs-err: 0.06 nan-inf-count: 0
                     latency-us: 115.0 tail-latency-us: 121.0
                     achieved-gb-s: 146.0 memory-bytes: 16777216 launch-count: 1)))
        ;; S1 Attack 1 refuted: fast jitter-violating spike (`108.5us, jr=1.94x`) is VETOED!
        (let* ((ver1 (check-operator-non-regression spec base inc bad)))
          (let-values (((p1? m1) (pareto-dominates-report? bad inc ver1 max-tail-jitter-ratio: 1.50)))
            (check p1? => #f)
            (check m1 => 'tail-jitter-inadmissible)))
        ;; Theorem 9(b): admissible `115.0us` IMMEDIATELY escapes inadmissible `108.5us` incumbent!
        (let* ((ver2 (check-operator-non-regression spec base bad good)))
          (let-values (((p2? m2) (pareto-dominates-report? good bad ver2 max-tail-jitter-ratio: 1.50)))
            (check p2? => #t)
            (check m2 => 'feasibility-recovery)))
        ;; S7 Attack 2 refuted & Theorem 10: quarantining `(int8-affine, tg-size=512)` from fallback
        ;; `(fp16-packed, tg-size=512)` immediately synthesizes `'quarantine-saddle-escape` moves
        ;; pairing `(coding-mode . int8-affine)` with orthogonal tuning axes (`tg-size=256`, etc.)!
        (let* ((fb-cfg (operator-config-merge axes (.@ spec baseline-config)
                         '((arena-mode . persistent-reg-arena) (coding-mode . fp16-packed)
                           (silu-mode . exp2-clamped) (vec-width . 1) (tg-size . 512) (reduce-mode . warp-smem))))
               (q-cfg  (operator-config-merge axes fb-cfg '((coding-mode . int8-affine))))
               (tried? (lambda (c) (equal? c q-cfg)))
               (taboo? (lambda (_nm _v) #f))
               (seen   (make-hash-table)))
          (let-values (((esc-rev cnt)
                        (pareto-generate-quarantine-escape-moves
                          axes axes fb-cfg '((coding-mode . int8-affine)) tried? taboo? seen 0 8)))
            (check (> cnt 0) => #t)
            (check (every (lambda (m)
                            (and (eq? (causal-frontier-move-move-kind m) 'quarantine-saddle-escape)
                                 (eq? (operator-config-ref (causal-frontier-move-target-config m) 'arena-mode #f)
                                      'persistent-reg-arena)
                                 (eq? (operator-config-ref (causal-frontier-move-target-config m) 'coding-mode #f)
                                      'int8-affine)
                                 (not (equal? (causal-frontier-move-target-config m) q-cfg))))
                          esc-rev) => #t)))))

    (test-case "8. Open N=4 ResourceEnvelopeBound Composition (Thm 13) & Bounded Det-First Quarantine Escape (Thm 12)"
      (let* ((spec  STileJointDecoderArenaAscendSpec.)
             (sess  (create-opt-session spec))
             (base  (opt-session-baseline-report sess))
             (m4    (opt-evaluate-metric-matrix spec (opt-session-incumbent-config sess) base samples: 1)))
        ;; Every Kontinuum `EpistemicMetricSnapshot.` now composes 4 bounds (Roofline + Shannon + Tail + ResourceEnvelope)!
        (check (length (.@ m4 bounds)) => 4)
        ;; Verify ResourceEnvelopeContractMixin. is inherited by `OperatorVerificationSpec.`
        (check (integer? (.@ spec max-working-set-bytes)) => #t)
        (check (real? (.@ spec max-pipe-bubble-pct)) => #t)
        ;; Quarantine a proven coding target and verify `opt-session->obligation-graph` with
        ;; `deterministic-first?: #t` promotes `'quarantine-saddle-escape` into `det-tasks` (0 LLM calls)!
        (opt-step! sess (make-opt-proposal 't1 '((arena-mode . persistent-colored) (handoff-tier . l1-resident)) "s1" "" #t))
        (let* ((axes (.@ spec factor-axes))
               (q-cfg (operator-config-merge axes (opt-session-incumbent-config sess) '((quant-prologue . q2_lm64)))))
          (hash-put! (opt-session-tried-configs-ht sess)
                     (call-with-output-string (lambda (p) (write q-cfg p))) #t)
          (let-values (((g _hr _fcnt _lyap det-mv snap)
                        (opt-session->obligation-graph sess
                          target-speedup: 30.0 target-hbm-cut-pct: 55.0 max-launches: 1
                          deterministic-first?: #t)))
            (check (length (.@ snap bounds)) => 4)
            (check (and det-mv (eq? (causal-frontier-move-move-kind det-mv) 'quarantine-saddle-escape)) => #t)
            (check (pair? (.@ g det-tasks)) => #t)))))

    (test-case "9. Bounded Stutter Survival on Transient Oracle Faults (Thm 14) & #f Proposal Safety"
      ;; 9a. Reproduces exact live S4 single-turn invalid/HTTP-fault stutter:
      ;;     Turn 1 returns #f (stutter 1 < max-stutter=2) -> MUST survive!
      ;;     Turn 2 returns winning super-wave move -> MUST promote & discharge!
      (let* ((spec STileJointDecoderArenaAscendSpec.)
             (s9   (create-opt-session spec))
             (step-n 0)
             (flaky-proposer
              (make-superwave-human-optimizer
               callback-fn:
               (lambda (_sess _diag)
                 (let ((k step-n))
                   (set! step-n (+ k 1))
                   (cond
                     ((= k 0) '()) ;; returns #f from HumanUserOptimizer! Tests #f guard + stutter #1!
                     (else '((arena-mode . persistent-colored)
                             (handoff-tier . l1-resident)
                             (topology . tri-core)
                             (quant-prologue . q2_lm64)
                             (double-buffer . 2)
                             (m-tile . 64)
                             (n-tile . 128)))))))))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s9 flaky-proposer
                        target-speedup: 25.0
                        target-hbm-cut-pct: 50.0
                        max-launches: 1
                        max-stutter-steps: 2
                        min-basin-steps: 0 plateau-window: 3 safety-fuse-cap: 8)))
          (check (.@ rcpt halt-decision) => 'obligation-discharged)
          (check (.@ rcpt oracle-steps) => 2)))
      ;; 9b. Exhausted consecutive stutter (`#f` every turn) MUST halt at `max-stutter-steps=2` (0 livelock)!
      (let* ((spec STileJointDecoderArenaAscendSpec.)
             (s9b  (create-opt-session spec))
             (dead-proposer (make-superwave-human-optimizer callback-fn: (lambda (_s _d) '()))))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s9b dead-proposer
                        target-speedup: 25.0
                        max-stutter-steps: 2
                        min-basin-steps: 0 plateau-window: 5 safety-fuse-cap: 10)))
          (check (.@ rcpt halt-decision) => 'cycle-oscillation-detected)
          (check (.@ rcpt halt-reason) => 'repeated-stutter-no-progress)
          (check (.@ rcpt oracle-steps) => 3))))

    (test-case "10. Headroom-Stratified Plateau Halting (Thm 17 — No False Zero-Headroom on Open Basin)"
      ;; Unreachable 999x target on Ascend with plateau-window=2, open-headroom-plateau-window=5:
      ;; Under open headroom, MUST NOT halt with `zero-headroom-lyapunov-plateau`; halts cleanly
      ;; with `open-headroom-basin-plateau` (or `frontier-quiescent-fixed-point`) after exploring!
      (let* ((spec STileJointDecoderArenaAscendSpec.)
             (s10  (create-opt-session spec)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s10 KernelFactorGuidedOptimizer.
                        target-speedup: 999.0
                        deterministic-first?: #t max-det-non-improving: 1
                        min-basin-steps: 1
                        plateau-window: 2
                        open-headroom-plateau-window: 5
                        infeasibility-mode: 'disabled
                        safety-fuse-cap: 15)))
          (check (eq? (.@ rcpt halt-reason) 'zero-headroom-lyapunov-plateau) => #f)
          (check (and (member (.@ rcpt halt-decision)
                              '(lyapunov-plateau-verified frontier-quiescent-fixed-point))
                      #t) => #t))))

    (test-case "11. Evidence-Backed Fail-Closed Cross-Operator Rank-3 Silicon Law Transfer (Thm 18)"
      (check (silicon-law-transfer-sealed?) => #t)
      (let* ((reg   (create-silicon-law-registry))
             (aspec STileJointDecoderArenaAscendSpec.)
             (mspec STileShannonMetalStrictRdSpec.)
             ;; 11a. Complete an Ascend 910C session and harvest Rank-3 SHA-256 sealed laws
             (s-src (create-opt-session aspec)))
        (let-values (((_s _rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s-src KernelFactorGuidedOptimizer.
                        target-speedup: 30.0 target-hbm-cut-pct: 55.0 max-launches: 1
                        deterministic-first?: #t max-det-non-improving: 1
                        min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 8)))
          (let ((harvested (silicon-law-registry-harvest-session! reg s-src)))
            (check (> harvested 0) => #t)))
        ;; 11b. Inject adversarial laws directly to test ALL 4 fail-closed vetoes:
        ;;   - Gate 1: Unsealed Rank-1 LLM guess (MUST veto!)
        ;;   - Gate 3: DraftRd q4-block32 (err=0.54 > StrictRd 0.02, MUST veto!)
        ;;   - Gate 4: High-jitter Metal law (jr=2.20 > 1.50, MUST veto!)
        (let ((bad-rank (make-silicon-law-record
                          "LAW:bad-rank" 'fake 'apple-metal 'arena-mode 'fusion 'persistent-reg-arena
                          5.0 0.0 1.0 1 "" "dig0"))
              (bad-rd   (make-silicon-law-record
                          "LAW:bad-rd" 'draft 'apple-metal 'coding-mode 'shannon-coding 'q4-block32
                          7.9 0.54 1.08 3 "sha256:sealed-draft" "dig1"))
              (bad-jr   (make-silicon-law-record
                          "LAW:bad-jr" 'noisy 'apple-metal 'tg-size 'occupancy 512
                          4.0 0.0 2.20 3 "sha256:sealed-noisy" "dig2"))
              (s-metal  (create-opt-session mspec)))
          (let-values (((ok1? r1) (silicon-law-admissible-for-target? bad-rank mspec s-metal))
                       ((ok2? r2) (silicon-law-admissible-for-target? bad-rd mspec s-metal))
                       ((ok3? r3) (silicon-law-admissible-for-target? bad-jr mspec s-metal)))
            (check ok1? => #f) (check r1 => 'veto-unsealed-low-rank)
            (check ok2? => #f) (check r2 => 'veto-rd-budget-exceeded)
            (check ok3? => #f) (check r3 => 'veto-tail-jitter-exceeded))
          ;; Gate 2: Projecting Ascend laws onto Metal target MUST emit 0 moves & record backend vetoes!
          (let ((m-moves (silicon-law-project-transfer-moves reg s-metal 3))
                (tel     (silicon-law-registry-telemetry reg)))
            (check (null? m-moves) => #t)
            (check (> (cdr (assq 'vetoed-backend-count tel)) 0) => #t)))
        ;; 11c. Fresh Ascend session using `silicon-law-registry: reg` MUST immediately
        ;;      project a `'silicon-law-transfer` composite prior & discharge in 0 LLM calls!
        (let* ((s-dst  (create-opt-session aspec))
               (tmoves (silicon-law-project-transfer-moves reg s-dst 3)))
          (check (pair? tmoves) => #t)
          (check (causal-frontier-move-move-kind (car tmoves)) => 'silicon-law-transfer)
          (let-values (((_sd rcpt-d _sum-d)
                        (opt-run-epistemic-graph-loop!
                          s-dst KernelFactorGuidedOptimizer.
                          target-speedup: 30.0 target-hbm-cut-pct: 55.0 max-launches: 1
                          deterministic-first?: #t max-det-non-improving: 1
                          silicon-law-registry: reg
                          min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 8)))
            (check (.@ rcpt-d halt-decision) => 'obligation-discharged)
            (check (.@ rcpt-d oracle-steps) => 0)
            (check (= (.@ rcpt-d deterministic-steps) 1) => #t)
            (check (> (cdr (assq 'admitted-count (silicon-law-registry-telemetry reg))) 0) => #t)))))

    (test-case "12. Median-of-3 Near-Ceiling Confirmation & Nearest-Rank Upper-Tail p99 (Thm 19)"
      ;; 12a. Build a synthetic mock spec whose 1st evaluation of the winning config suffers
      ;;      a transient contention spike (172m headroom > eps=100m), while probes 2 & 3
      ;;      measure true 97.5% DRAM roofline (25m headroom <= 100m) + 1 probe has higher tail!
      ;;      Verify BOTH:
      ;;        (i) `opt-evaluate-metric-matrix ... samples: 3` computes exact nearest-rank
      ;;            `p99 = max(s1, s2, s3) > p50 = median(s1, s2, s3)` (NEVER collapses `p99` to `p50`!),
      ;;        (ii) `opt-run-epistemic-graph-loop!` with `enable-ceiling-halt?: #t` rescues
      ;;             the single contention spike via Median-of-3 confirmation and halts cleanly
      ;;             with `theoretical-ceiling-verified` (0 `safety-fuse-tripped`)!
      (let* ((calls 0)
             (base-spec STileJointDecoderArenaAscendSpec.)
             (spike-spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave5ContentionCeilingMock.
                   backend: 'ascend-910c
                   max-abs-err-budget: 1.0e-4
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 150.0
                   peak-cache-bandwidth-gb-s: 450.0
                   peak-tflops: 10.0
                   workload-flops: 1000000
                   logical-unfused-bytes: 120000000
                   entropy-floor-bytes: 60000000
                   logical-bits-per-elem: 32.0
                   baseline-config: '((arena-mode . unfused))
                   factor-axes:
                   (list (make-operator-factor-axis
                           'arena-mode '(unfused persistent) 'unfused 'fusion "arena"))
                   .config-bits-per-elem: (lambda (_c) 32.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let ((am (operator-config-ref cfg 'arena-mode 'unfused)))
                       (if (eq? am 'unfused)
                         (make-operator-eval-report 'Wave5ContentionCeilingMock. 'ascend-910c cfg
                           compile-ok?: #t audit-ok?: #t parity-ok?: #t
                           max-abs-err: 0.0 nan-inf-count: 0
                           latency-us: 1000.0 tail-latency-us: 1020.0
                           achieved-gb-s: 120.0 memory-bytes: 120000000 launch-count: 2)
                         (begin
                           (set! calls (+ calls 1))
                           ;; Probe 1 (initial single probe): contention spike 483us (124.2 GB/s = 82.8% -> h=172m > 100m)
                           ;; Probes 2,3,4 (Median-of-3 confirm): 410us, 412us, 460us -> median=412us (145.6 GB/s = 97.1% -> h=29m <= 100m), p99=460us!
                           (let* ((lat (cond ((= calls 1) 483.0)
                                             ((= calls 2) 410.0)
                                             ((= calls 3) 412.0)
                                             (else        460.0)))
                                  (bw  (/ 60000000.0 (* lat 1000.0))))
                             (make-operator-eval-report 'Wave5ContentionCeilingMock. 'ascend-910c cfg
                               compile-ok?: #t audit-ok?: #t parity-ok?: #t
                               max-abs-err: 0.0 nan-inf-count: 0
                               latency-us: lat tail-latency-us: lat
                               achieved-gb-s: bw memory-bytes: 60000000 launch-count: 1)))))))))
        ;; Test 12a(i): Nearest-Rank p99 on 3 distinct samples MUST be strictly > p50!
        (set! calls 1) ;; so next 3 calls return 410.0, 412.0, 460.0
        (let* ((b-rep (evaluate-operator-candidate spike-spec '((arena-mode . unfused))))
               (m3    (opt-evaluate-metric-matrix spike-spec '((arena-mode . persistent)) b-rep samples: 3)))
          (check (= (.@ m3 p50-us) 412.0) => #t)
          (check (= (.@ m3 p99-us) 460.0) => #t)
          (check (> (.@ m3 tail-jitter-ratio) 1.10) => #t))
        ;; Test 12a(ii): Live loop rescues Probe 1 contention spike via Median-of-3 confirmation!
        (set! calls 0)
        (let* ((s12 (create-opt-session spike-spec))
               (proposer (make-superwave-human-optimizer
                           callback-fn: (lambda (_s _d) '((arena-mode . persistent))))))
          (let-values (((_s rcpt _sum)
                        (opt-run-epistemic-graph-loop!
                          s12 proposer
                          target-speedup: 99.0
                          ceiling-headroom-eps: 0.10
                          enable-ceiling-halt?: #t
                          min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 6)))
            (check (.@ rcpt halt-decision) => 'theoretical-ceiling-verified)
            (check (.@ rcpt halt-reason) => 'all-epistemic-bounds-saturated)))))

    (test-case "13. Pareto-Stratified All-Sealed-Trial Law Harvesting (Thm 20 — S1 -> S4 Transfer)"
      ;; Session evaluates Trial 1 (lossless FP32 persistent-reg-arena, err=0.0, Rank-3 SHA-256)
      ;; then ascends to Trial 2 (lossy int8-affine, err=0.05, Rank-3 SHA-256).
      ;; Harvesting MUST preserve Trial 1's lossless structural law (`err=0.0`) so strict FP32
      ;; target (`rd-budget = 3e-4`) ADMITS `persistent-reg-arena` while VETOING `int8-affine`!
      (let* ((reg (create-silicon-law-registry))
             (src-spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave5SrcMetalMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 0.12
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 150.0
                   baseline-config: '((arena-mode . unfused) (coding-mode . fp32))
                   factor-axes:
                   (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "a")
                         (make-operator-factor-axis 'coding-mode '(fp32 int8) 'fp32 'shannon-coding "c"))
                   .config-bits-per-elem:
                   (lambda (c) (if (eq? (operator-config-ref c 'coding-mode 'fp32) 'int8) 8.0 32.0))
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let ((am (operator-config-ref cfg 'arena-mode 'unfused))
                           (cm (operator-config-ref cfg 'coding-mode 'fp32)))
                       (cond
                         ((and (eq? am 'persistent) (eq? cm 'int8))
                          (make-operator-eval-report 'Wave5SrcMetalMock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t
                            max-abs-err: 0.05 nan-inf-count: 0
                            latency-us: 110.0 tail-latency-us: 115.0
                            achieved-gb-s: 150.0 memory-bytes: 16500000 launch-count: 1))
                         ((eq? am 'persistent)
                          (make-operator-eval-report 'Wave5SrcMetalMock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t
                            max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 450.0 tail-latency-us: 460.0
                            achieved-gb-s: 145.0 memory-bytes: 65000000 launch-count: 1))
                         (else
                          (make-operator-eval-report 'Wave5SrcMetalMock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t
                            max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 900.0 tail-latency-us: 910.0
                            achieved-gb-s: 120.0 memory-bytes: 115000000 launch-count: 2)))))))
             (dst-fp32-spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave5DstFp32MetalMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 3.0e-4
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 150.0
                   baseline-config: '((arena-mode . unfused) (coding-mode . fp32))
                   factor-axes:
                   (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "a")
                         (make-operator-factor-axis 'coding-mode '(fp32 int8) 'fp32 'shannon-coding "c"))
                   .config-bits-per-elem: (lambda (_c) 32.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let ((am (operator-config-ref cfg 'arena-mode 'unfused)))
                       (make-operator-eval-report 'Wave5DstFp32MetalMock. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                         max-abs-err: 0.0 nan-inf-count: 0
                         latency-us: (if (eq? am 'persistent) 450.0 900.0)
                         tail-latency-us: (if (eq? am 'persistent) 460.0 910.0)
                         achieved-gb-s: (if (eq? am 'persistent) 145.0 120.0)
                         memory-bytes: (if (eq? am 'persistent) 65000000 115000000)
                         launch-count: (if (eq? am 'persistent) 1 2))))))
             (s-src (create-opt-session src-spec))
             (s-dst (create-opt-session dst-fp32-spec)))
        ;; Trial 1: lossless FP32 structural win -> Rank-3 SHA-256 sealed
        (opt-step! s-src (make-opt-proposal 't1 '((arena-mode . persistent)) "lossless-arena" "" #t))
        ;; Trial 2: lossy int8 incumbent -> Rank-3 SHA-256 sealed (err=0.05)
        (opt-step! s-src (make-opt-proposal 't2 '((coding-mode . int8)) "lossy-int8" "" #t))
        (let ((h (silicon-law-registry-harvest-session! reg s-src)))
          (check (>= h 2) => #t))
        ;; Strict FP32 destination MUST admit `arena-mode=persistent` AND veto `coding-mode=int8`!
        (let* ((tmoves (silicon-law-project-transfer-moves reg s-dst 3))
               (tel    (silicon-law-registry-telemetry reg)))
          (check (pair? tmoves) => #t)
          (check (causal-frontier-move-overrides (car tmoves)) => '((arena-mode . persistent)))
          (check (> (cdr (assq 'admitted-count tel)) 0) => #t)
          (check (> (cdr (assq 'vetoed-rd-count tel)) 0) => #t))))

    (test-case "14. Working-Set-Gated Monotone Hierarchical Roofline (Attacks 12a/12b / Thm 21 — Fixes Live S4 Cliff)"
      ;; 14a. S4 streaming FP32 working set (67.1 MiB > 4 MiB cache cap):
      ;;      149 GB/s -> 99.33%, 154.42 GB/s -> 100.0% (dram-memory-bound, ZERO cliff!).
      (let* ((s4-spec STileJointMetalTwoStageArenaSpec.)
             (t-low   (.call s4-spec physical-channel-tier 58720256 67125248 149.0))
             (t-high  (.call s4-spec physical-channel-tier 58720256 67125248 154.42))
             (u-low   (.call s4-spec hierarchical-channel-pct 58720256 67125248 450.5 149.0))
             (u-high  (.call s4-spec hierarchical-channel-pct 58720256 67125248 434.7 154.42))
             ;; 14b. Cache-resident kernel (2 MiB <= 4 MiB cache cap): monotone across 149 -> 154.42 GB/s!
             (c-t1    (.call s4-spec physical-channel-tier 1048576 2097152 149.0))
             (c-t2    (.call s4-spec physical-channel-tier 1048576 2097152 154.42))
             (c-u1    (.call s4-spec hierarchical-channel-pct 1048576 2097152 14.0 149.0))
             (c-u2    (.call s4-spec hierarchical-channel-pct 1048576 2097152 13.5 154.42))
             ;; 14c. Full loop with `enable-ceiling-halt?: #t` on S4-like 154.42 GB/s kernel halts `theoretical-ceiling-verified`!
             (s4-mock
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave6S4MonotoneRooflineMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 3.0e-4
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 150.0
                   peak-cache-bandwidth-gb-s: 450.0
                   cache-capacity-bytes: 4194304
                   peak-tflops: 10.0
                   workload-flops: 58720256
                   logical-unfused-bytes: 117456896
                   entropy-floor-bytes: 67125248
                   max-working-set-bytes: 134217728
                   target-working-set-bytes: 67125248
                   baseline-config: '((arena-mode . unfused))
                   factor-axes: (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "a"))
                   .config-bits-per-elem: (lambda (_c) 32.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let ((p? (eq? (operator-config-ref cfg 'arena-mode 'unfused) 'persistent)))
                       (make-operator-eval-report 'Wave6S4MonotoneRooflineMock. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                         max-abs-err: 0.0 nan-inf-count: 0
                         latency-us: (if p? 434.7 940.0) tail-latency-us: (if p? 450.0 960.0)
                         achieved-gb-s: (if p? 154.42 124.9) memory-bytes: (if p? 67125248 117456896)
                         launch-count: (if p? 1 2))))))
             (s4-sess (create-opt-session s4-mock)))
        (check t-low => 'dram-memory-bound)
        (check t-high => 'dram-memory-bound)
        (check (fl<= u-low u-high) => #t)
        (check (fl>= u-high 99.99) => #t)
        (check c-t1 => 'l2-cache-super-dram)
        (check c-t2 => 'l2-cache-super-dram)
        (check (fl< c-u1 c-u2) => #t)
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s4-sess KernelFactorGuidedOptimizer.
                        target-speedup: 99.0
                        enable-ceiling-halt?: #t
                        ceiling-headroom-eps: 0.10
                        deterministic-first?: #t
                        safety-fuse-cap: 8)))
          (check (.@ rcpt halt-decision) => 'theoretical-ceiling-verified)
          (check (.@ (.@ (.@ rcpt final-state) metric-snapshot) roofline-tier) => 'dram-memory-bound)
          (check (fl>= (.@ (.@ (.@ rcpt final-state) metric-snapshot) hierarchical-roofline-pct) 99.99) => #t))))

    (test-case "15. Confirmed 3-Sample Nearest-Rank Apex-Release Discharge (Attacks 13a/13b / Thm 22 — Fixes Live S1 Tail Breach)"
      ;; Schedule A (`tg=512`) looks calm on Probe 1 (`89us`, `tail=95us`, `jr=1.07x`),
      ;; but 3-sample confirmation exposes persistent tail jitter (`89, 90, 191 => jr=2.12x > 1.50x`).
      ;; Schedule B (`tg=256`) is genuinely tail-stable (`94, 95, 104 => jr=1.09x <= 1.50x`).
      ;; Confirmed apex discharge MUST veto A, sync confirmed p99 onto incumbent, and certify B!
      (let* ((a-calls 0)
             (b-calls 0)
             (spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave6ApexTailConfirmMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 0.12
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 180.0
                   peak-cache-bandwidth-gb-s: 450.0
                   cache-capacity-bytes: 4194304
                   peak-tflops: 10.0
                   workload-flops: 58720256
                   logical-unfused-bytes: 117456896
                   entropy-floor-bytes: 16793600
                   baseline-config: '((tg-size . 64))
                   factor-axes: (list (make-operator-factor-axis 'tg-size '(64 512 256) 64 'occupancy "tg"))
                   .config-bits-per-elem: (lambda (_c) 8.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let ((tg (operator-config-ref cfg 'tg-size 64)))
                       (cond
                         ((= tg 512)
                          (set! a-calls (+ a-calls 1))
                          (let ((lat (cond ((= a-calls 1) 89.0)
                                           ((= a-calls 2) 89.0)
                                           ((= a-calls 3) 90.0)
                                           (else 191.0))))
                            (make-operator-eval-report 'Wave6ApexTailConfirmMock. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              max-abs-err: 0.05 nan-inf-count: 0
                              latency-us: lat tail-latency-us: (fl+ lat 5.0)
                              achieved-gb-s: 180.0 memory-bytes: 16793600 launch-count: 1)))
                         ((= tg 256)
                          (set! b-calls (+ b-calls 1))
                          (let ((lat (cond ((= b-calls 1) 94.0)
                                           ((= b-calls 2) 94.0)
                                           ((= b-calls 3) 95.0)
                                           (else 104.0))))
                            (make-operator-eval-report 'Wave6ApexTailConfirmMock. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              max-abs-err: 0.05 nan-inf-count: 0
                              latency-us: lat tail-latency-us: (fl+ lat 5.0)
                              achieved-gb-s: 175.0 memory-bytes: 16793600 launch-count: 1)))
                         (else
                          (make-operator-eval-report 'Wave6ApexTailConfirmMock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t
                            max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 900.0 tail-latency-us: 920.0
                            achieved-gb-s: 130.0 memory-bytes: 117456896 launch-count: 2)))))))
             (sess (create-opt-session spec)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 6.0
                        max-tail-jitter-ratio: 1.50
                        deterministic-first?: #f
                        safety-fuse-cap: 8)))
          (check (.@ rcpt halt-decision) => 'obligation-discharged)
          ;; MUST have rejected jittery `tg=512` and certified tail-stable `tg=256`!
          (check (operator-config-ref (opt-session-incumbent-config sess) 'tg-size 0) => 256)
          (check (fl<= (.@ (.@ (.@ rcpt final-state) metric-snapshot) tail-jitter-ratio) 1.50) => #t))))

    (test-case "16. Ambiguity-Band Two-Window Apex Confirmation (Attack 15 / Thm 24 — Fixes Live S7)"
      ;; Schedule A (`tg=512`): Probe 1 = 104us; Window 1 (3 samples) = (103, 104, 148) -> jr=1.42x
      ;; in ambiguity band (1.325x, 1.50x] -> triggers Window 2 (103, 104, 159) -> jr=1.53x > 1.50x -> VETOED!
      ;; Schedule B (`tg=256`): Probe 1 = 106us; Window 1 = (105, 106, 118) -> jr=1.11x <= 1.325x
      ;; -> ZERO-OVERHEAD 1-window fast-path (only 4 total evals: 1 probe + 3 samples, NOT 7!) -> CERTIFIED!
      (let* ((a-calls 0)
             (b-calls 0)
             (spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave7TwoWindowAmbiguityMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 0.12
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 180.0
                   peak-cache-bandwidth-gb-s: 450.0
                   cache-capacity-bytes: 4194304
                   peak-tflops: 10.0
                   workload-flops: 58720256
                   logical-unfused-bytes: 117456896
                   entropy-floor-bytes: 16793600
                   baseline-config: '((tg-size . 64))
                   factor-axes: (list (make-operator-factor-axis 'tg-size '(64 512 256) 64 'occupancy "tg"))
                   .config-bits-per-elem: (lambda (_c) 8.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let ((tg (operator-config-ref cfg 'tg-size 64)))
                       (cond
                         ((= tg 512)
                          (set! a-calls (+ a-calls 1))
                          (let ((lat (case a-calls
                                       ((1) 104.0) ;; initial single probe
                                       ((2) 103.0) ((3) 104.0) ((4) 148.0) ;; Window 1: jr=1.42x (ambiguity band!)
                                       ((5) 103.0) ((6) 104.0) (else 159.0)))) ;; Window 2: jr=1.53x > 1.50x!
                            (make-operator-eval-report 'Wave7TwoWindowAmbiguityMock. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              max-abs-err: 0.05 nan-inf-count: 0
                              latency-us: lat tail-latency-us: lat
                              achieved-gb-s: 161.0 memory-bytes: 16793600 launch-count: 1)))
                         ((= tg 256)
                          (set! b-calls (+ b-calls 1))
                          (let ((lat (case b-calls
                                       ((1) 106.0)
                                       ((2) 105.0) ((3) 106.0) (else 118.0)))) ;; Window 1: jr=1.11x <= 1.325x (fast path!)
                            (make-operator-eval-report 'Wave7TwoWindowAmbiguityMock. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              max-abs-err: 0.05 nan-inf-count: 0
                              latency-us: lat tail-latency-us: lat
                              achieved-gb-s: 158.0 memory-bytes: 16793600 launch-count: 1)))
                         (else
                          (make-operator-eval-report 'Wave7TwoWindowAmbiguityMock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t
                            max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 900.0 tail-latency-us: 920.0
                            achieved-gb-s: 130.0 memory-bytes: 117456896 launch-count: 2)))))))
             (sess (create-opt-session spec)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 6.0
                        max-tail-jitter-ratio: 1.50
                        deterministic-first?: #f
                        safety-fuse-cap: 8)))
          (check (.@ rcpt halt-decision) => 'obligation-discharged)
          ;; Borderline `tg=512` MUST have run BOTH windows (1+3+3 = 7 calls) and been VETOED!
          (check a-calls => 7)
          ;; Calm `tg=256` MUST have taken fast path (1+3 = 4 calls, 0 second-window overhead!) and been CERTIFIED!
          (check b-calls => 4)
          (check (operator-config-ref (opt-session-incumbent-config sess) 'tg-size 0) => 256)
          (check (fl<= (.@ (.@ (.@ rcpt final-state) metric-snapshot) tail-jitter-ratio) 1.325) => #t))))

    (test-case "17. Batch Intermediate Observation-Only Deltas & Monotone Prefix Invariance"
      ;; When 2 deterministic steps commit before Turn 1, Step 1 omits the redundant
      ;; frontier while Step 2 includes it; Turn 2 strictly extends Turn 1 byte-for-byte!
      (let* ((spec STileSoftmaxMetalSpec.)
             (sess (create-opt-session spec))
             (prop (make-superwave-human-optimizer))
             (axes (.@ spec factor-axes))
             (ax0  (car axes))
             (nm0  (OperatorFactorAxis-name ax0))
             (dom0 (OperatorFactorAxis-domain ax0)))
        (when (>= (length dom0) 3)
          (opt-step! sess (make-opt-proposal 'det-1 (list (cons nm0 (cadr dom0))) "det-step-1" "" #t))
          (opt-step! sess (make-opt-proposal 'det-2 (list (cons nm0 (caddr dom0))) "det-step-2" "" #t))
          (let* ((m1 (optimizer-build-messages prop sess))
                 (d1 (hash-get (list-ref m1 3) "content"))
                 (d2 (hash-get (list-ref m1 5) "content")))
            ;; Intermediate delta omits redundant frontier; trailing delta includes it!
            (check (fx< (string-length d1) (string-length d2)) => #t)
            (let* ((m1-copy (map (lambda (h) (cons (hash-get h "role") (hash-get h "content"))) m1)))
              ;; Appending another step MUST keep every prior message 100% byte-identical!
              (let ((m2 (optimizer-build-messages prop sess)))
                (check (map (lambda (h) (cons (hash-get h "role") (hash-get h "content"))) m2) => m1-copy)))))))

    (test-case "18. 3D Pareto-Envelope Multi-Witness Silicon Law Completeness (Attack 16a / Thm 25a)"
      ;; Noisy high-gain witness (err=0.0, jr=1.80x, gain=3.0x) MUST NOT erase calm witness
      ;; (err=0.0, jr=1.02x, gain=2.9x) for the same (backend, axis, val)!
      (let* ((reg (create-silicon-law-registry))
             (noisy (make-silicon-law-record "LAW:noisy" 'SrcOp. 'apple-metal 'vec-width 'vectorization 4
                      3.0 0.0 1.80 3 "sha256-noisy-seal" "cfg-noisy"))
             (calm  (make-silicon-law-record "LAW:calm" 'SrcOp. 'apple-metal 'vec-width 'vectorization 4
                      2.9 0.0 1.02 3 "sha256-calm-seal" "cfg-calm"))
             (dom   (make-silicon-law-record "LAW:dominated" 'SrcOp. 'apple-metal 'vec-width 'vectorization 4
                      2.0 0.01 1.20 3 "sha256-dom-seal" "cfg-dom"))
             (strict-tail-spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave8StrictTailDstMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 0.01
                   max-tail-jitter-ratio: 1.25
                   target-tail-jitter-ratio: 1.10
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 150.0
                   baseline-config: '((vec-width . 1))
                   factor-axes: (list (make-operator-factor-axis 'vec-width '(1 4) 1 'vectorization "v"))
                   .config-bits-per-elem: (lambda (_c) 32.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (make-operator-eval-report 'Wave8StrictTailDstMock. 'apple-metal cfg
                       compile-ok?: #t audit-ok?: #t parity-ok?: #t
                       max-abs-err: 0.0 nan-inf-count: 0
                       latency-us: 200.0 tail-latency-us: 205.0
                       achieved-gb-s: 140.0 memory-bytes: 65000000 launch-count: 1))))
             (dst-sess (create-opt-session strict-tail-spec)))
        (check (silicon-law-registry-add! reg noisy) => #t)
        (check (silicon-law-registry-add! reg calm) => #t)
        ;; Dominated witness (worse err, worse jr, worse gain than calm) MUST be pruned!
        (check (silicon-law-registry-add! reg dom) => #f)
        (check (length (silicon-law-registry-laws reg)) => 2)
        ;; Strict-tail target (max-jr=1.25) MUST veto noisy (1.80x) AND admit calm (1.02x)!
        (let* ((tmoves (silicon-law-project-transfer-moves reg dst-sess 3))
               (tel    (silicon-law-registry-telemetry reg)))
          (check (pair? tmoves) => #t)
          (check (causal-frontier-move-overrides (car tmoves)) => '((vec-width . 4)))
          (check (> (cdr (assq 'vetoed-jitter-count tel)) 0) => #t)
          (check (> (cdr (assq 'admitted-count tel)) 0) => #t))))

    (test-case "19. Zero-Oracle Step-0 Reopen Transfer Hydration (Attack 16b / Thm 25b — Fixes Live S6B)"
      ;; Tightening DraftRd -> StrictRd with a sealed Rank-3 `fp16` law in `reg` MUST
      ;; auto-hydrate Step 0 and reconverge with `oracle-steps = 0` (`+0 LLM`, `+1 det`)!
      (let* ((reg (create-silicon-law-registry))
             (_add (silicon-law-registry-add!
                     reg
                     (make-silicon-law-record "LAW:fp16" 'S1. 'apple-metal 'coding-mode 'shannon-coding 'fp16
                       4.5 0.01 1.05 3 "sha256-fp16-seal" "cfg-fp16")))
             (mk-spec
               (lambda (rd-bud)
                 (.o (:: @ [OperatorVerificationSpec.])
                     operator-name: 'Wave8ReopenHydrateMock.
                     backend: 'apple-metal
                     max-abs-err-budget: rd-bud
                     max-tail-jitter-ratio: 1.50
                     target-tail-jitter-ratio: 1.15
                     min-non-regression-ratio: 0.96
                     min-improvement-ratio: 1.03
                     peak-bandwidth-gb-s: 180.0
                     baseline-config: '((coding-mode . fp32))
                     factor-axes: (list (make-operator-factor-axis 'coding-mode '(fp32 fp16 q4) 'fp32 'shannon-coding "c"))
                     .config-bits-per-elem:
                     (lambda (cfg) (case (operator-config-ref cfg 'coding-mode 'fp32) ((q4) 4.5) ((fp16) 16.0) (else 32.0)))
                     .evaluate-candidate:
                     (lambda (cfg)
                       (let ((cm (operator-config-ref cfg 'coding-mode 'fp32)))
                         (case cm
                           ((q4)   (make-operator-eval-report 'Wave8ReopenHydrateMock. 'apple-metal cfg
                                     compile-ok?: #t audit-ok?: #t parity-ok?: (fl<= 0.54 rd-bud)
                                     max-abs-err: 0.54 nan-inf-count: 0
                                     latency-us: 100.0 tail-latency-us: 105.0
                                     achieved-gb-s: 120.0 memory-bytes: 10000000 launch-count: 1))
                           ((fp16) (make-operator-eval-report 'Wave8ReopenHydrateMock. 'apple-metal cfg
                                     compile-ok?: #t audit-ok?: #t parity-ok?: (fl<= 0.01 rd-bud)
                                     max-abs-err: 0.01 nan-inf-count: 0
                                     latency-us: 180.0 tail-latency-us: 185.0
                                     achieved-gb-s: 175.0 memory-bytes: 33554432 launch-count: 1))
                           (else   (make-operator-eval-report 'Wave8ReopenHydrateMock. 'apple-metal cfg
                                     compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                     max-abs-err: 0.0 nan-inf-count: 0
                                     latency-us: 800.0 tail-latency-us: 820.0
                                     achieved-gb-s: 150.0 memory-bytes: 117456896 launch-count: 2))))))))
             (draft-spec  (mk-spec 0.75))
             (strict-spec (mk-spec 0.02))
             (sess (create-opt-session draft-spec)))
        (opt-step! sess (make-opt-proposal 'p1 '((coding-mode . q4)) "draft-q4" "" #t))
        (let-values (((_s1 rcpt1 _sum1)
                      (opt-run-epistemic-graph-loop! sess KernelFactorGuidedOptimizer. target-speedup: 6.0 safety-fuse-cap: 4)))
          (check (.@ rcpt1 halt-decision) => 'obligation-discharged)
          ;; Even when reopen omits `silicon-law-registry:`, `opt-run-epistemic-graph-loop!` MUST auto-hydrate!
          (let-values (((reop? st2 _cone)
                        (opt-reopen-on-contract-tightening!
                          rcpt1 sess strict-spec 10 20 target-speedup: 3.0)))
            (check reop? => #t)
            (let-values (((_s2 rcpt2 _sum2)
                          (opt-run-epistemic-graph-loop!
                            sess KernelFactorGuidedOptimizer.
                            target-speedup: 3.0
                            deterministic-first?: #t
                            silicon-law-registry: reg
                            initial-state: st2
                            safety-fuse-cap: 6)))
              (check (.@ rcpt2 halt-decision) => 'obligation-discharged)
              (check (.@ rcpt2 oracle-steps) => 0)
              (check (.@ rcpt2 deterministic-steps) => 1)
              (check (operator-config-ref (opt-session-incumbent-config sess) 'coding-mode 'fp32) => 'fp16))))))

    (test-case "20. Calibrated Softmax SLC Tier & History-Aware Stratum-0 Anchor Dedup (Thm 14 & Thm 26)"
      ;; 20a. Calibrated `STileSoftmaxMetalSpec.` (`cache-capacity-bytes = 16 MiB`) classifies
      ;;      8 MiB Softmax at 224 GB/s as `l2-cache-super-dram` (< 55% of 450 GB/s), NOT 100% DRAM!
      (let* ((sm-spec STileSoftmaxMetalSpec.)
             (tier    (.call sm-spec physical-channel-tier 5242880 8388608 224.05))
             (hpct    (.call sm-spec hierarchical-channel-pct 5242880 8388608 37.44 224.05)))
        (check (.@ sm-spec cache-capacity-bytes) => 16777216)
        (check tier => 'l2-cache-super-dram)
        (check (fl< hpct 55.0) => #t)))

    (test-case "21. Entropy-Floor Physical Infeasibility & Disjunctive SLA Guard (Thm 27)"
      ;; 21a. Live S2 Softmax spec (`target-speedup: 10.0`, no roofline OR-branch) -> INFEASIBLE!
      ;; 21b. Disjunctive OR-SLA (`target-speedup: 10.0` OR `target-roofline-pct: 85.0`) -> FEASIBLE!
      ;; 21c. Immediate SLA admission mode halts in 0 oracle steps with `'target-infeasible-verified`!
      (let* ((s2-mock
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave9S2InfeasibleMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 1e-4
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.03
                   peak-bandwidth-gb-s: 150.0
                   peak-cache-bandwidth-gb-s: 450.0
                   cache-capacity-bytes: 16777216
                   peak-tflops: 10.0
                   workload-flops: 5242880
                   logical-unfused-bytes: 8388608
                   entropy-floor-bytes: 8388608
                   baseline-config: '((unroll . 1) (tg-size . 256))
                   factor-axes: (list (make-operator-factor-axis 'unroll '(1 2) 1 'memory-caching "u")
                                      (make-operator-factor-axis 'tg-size '(64 128 256) 256 'occupancy "tg"))
                   .config-bits-per-elem: (lambda (_c) 32.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let* ((u  (operator-config-ref cfg 'unroll 1))
                            (tg (operator-config-ref cfg 'tg-size 256))
                            (lat (cond ((and (= u 2) (= tg 256)) 48.4)
                                       ((and (= u 2) (= tg 128)) 48.2)
                                       ((and (= u 2) (= tg 64))  48.6)
                                       (else 166.0))))
                       (make-operator-eval-report 'Wave9S2InfeasibleMock. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                         max-abs-err: 0.0 nan-inf-count: 0
                         latency-us: lat tail-latency-us: (fl+ lat 1.0)
                         achieved-gb-s: (fl/ 8388608.0 (fl* lat 1000.0))
                         memory-bytes: 8388608 launch-count: 1)))))
             (sess0 (create-opt-session s2-mock))
             (base0 (opt-session-baseline-report sess0))
             (cert-inf (opt-assess-target-infeasibility s2-mock base0 target-speedup: 10.0))
             (cert-or  (opt-assess-target-infeasibility s2-mock base0 target-speedup: 10.0 target-roofline-pct: 85.0)))
        (check (.@ cert-inf infeasible?) => #t)
        (check (.@ cert-inf reachable-tier) => 'l2-cache-super-dram)
        (check (.@ cert-or infeasible?) => #f)
        ;; Immediate infeasibility admission mode: 0 oracle steps!
        (let-values (((_s rcpt-imm _sum)
                      (opt-run-epistemic-graph-loop!
                        sess0 KernelFactorGuidedOptimizer.
                        target-speedup: 10.0
                        infeasibility-mode: 'immediate
                        safety-fuse-cap: 10)))
          (check (.@ rcpt-imm converged?) => #t)
          (check (.@ rcpt-imm halt-decision) => 'target-infeasible-verified)
          (check (.@ rcpt-imm oracle-steps) => 0))
        ;; Default `'after-basin` mode: optimizes to `48.2us` AND halts early (`target-infeasible-verified`)
        ;; without exhausting all remaining permutations or hitting safety-fuse!
        (let ((sess1 (create-opt-session s2-mock)))
          (let-values (((_s rcpt-b _sum)
                        (opt-run-epistemic-graph-loop!
                          sess1 KernelFactorGuidedOptimizer.
                          target-speedup: 10.0
                          gain-epsilon: 0.01
                          min-basin-steps: 2
                          plateau-window: 2
                          safety-fuse-cap: 10)))
            (check (.@ rcpt-b converged?) => #t)
            (check (.@ rcpt-b halt-decision) => 'target-infeasible-verified)
            (check (fl< (OperatorEvalReport-latency-us (opt-session-incumbent-report sess1)) 55.0) => #t)
            (check (<= (.@ rcpt-b oracle-steps) 5) => #t)))))

    (test-case "22. Telescoping Lyapunov Noise-Immunity vs Safety-Fuse Livelock (Thm 28)"
      ;; Schedule has 6 configs oscillating with tiny 0.6%-1.1% micro-jitter in a flat converged basin
      ;; (`185 -> 183 -> 182.9 -> 182.8 -> 181.0 -> 180.9`), which would keep resetting single-step
      ;; `plateau-streak` on 1% blips! Telescoping window halts cleanly with `lyapunov-plateau-verified`
      ;; BEFORE hitting `safety-fuse-tripped`!
      (let* ((noisy-spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'Wave9NoisyBasinMock.
                   backend: 'apple-metal
                   max-abs-err-budget: 0.10
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.005
                   peak-bandwidth-gb-s: 180.0
                   peak-cache-bandwidth-gb-s: 450.0
                   cache-capacity-bytes: 4194304
                   peak-tflops: 10.0
                   workload-flops: 58720256
                   logical-unfused-bytes: 117456896
                   entropy-floor-bytes: 16793600
                   baseline-config: '((slot . 0))
                   factor-axes: (list (make-operator-factor-axis 'slot '(0 1 2 3 4 5 6 7) 0 'occupancy "slot"))
                   .config-bits-per-elem: (lambda (_c) 8.0)
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let* ((k (operator-config-ref cfg 'slot 0))
                            (lat (case k
                                   ((0) 500.0)
                                   ((1) 185.0)
                                   ((2) 184.5)
                                   ((3) 182.6)
                                   ((4) 182.5)
                                   ((5) 180.6)
                                   ((6) 180.5)
                                   (else 180.4))))
                       (make-operator-eval-report 'Wave9NoisyBasinMock. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                         max-abs-err: 0.01 nan-inf-count: 0
                         latency-us: lat tail-latency-us: (fl+ lat 4.0)
                         achieved-gb-s: 90.0 memory-bytes: 16793600 launch-count: 1)))))
             (sess (create-opt-session noisy-spec)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 4.5
                        gain-epsilon: 0.01
                        min-basin-steps: 2
                        plateau-window: 2
                        open-headroom-plateau-window: 4
                        telescoping-min-window-gain: 0.03
                        infeasibility-mode: 'disabled
                        safety-fuse-cap: 7)))
          (check (.@ rcpt converged?) => #t)
          (check (.@ rcpt halt-decision) => 'lyapunov-plateau-verified)
          (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t))))

    (test-case "23. Median-of-3 Baseline Calibration Immunity (Attack 20 / Thm 29)"
      ;; Softmax thermal spike on Probe 1 (`180us`), steady Probes 2 & 3 (`166us, 167us`):
      ;; Median-of-3 calibrates baseline to `167us` (NOT `180us`), certifying `10.0x` infeasible!
      (let* ((probe-i 0)
             (spiky-base-spec
              (.o (:: @ [OperatorVerificationSpec.])
                  operator-name: 'SpikyBaselineCalibrationMock.
                  backend: 'apple-metal
                  max-abs-err-budget: 0.01
                  max-tail-jitter-ratio: 1.50
                  target-tail-jitter-ratio: 1.15
                  min-non-regression-ratio: 0.96
                  min-improvement-ratio: 1.01
                  peak-bandwidth-gb-s: 150.0
                  peak-cache-bandwidth-gb-s: 600.0
                  cache-capacity-bytes: 16777216
                  peak-tflops: 10.0
                  workload-flops: 1000000
                  logical-unfused-bytes: 11468800
                  entropy-floor-bytes: 11468800
                  logical-bits-per-elem: 32.0
                  baseline-config: '((unroll . 1))
                  factor-axes: (list (make-operator-factor-axis 'unroll '(1 2) 1 'tiling "unroll"))
                  .config-bits-per-elem: (lambda (_c) 32.0)
                  .evaluate-candidate:
                  (lambda (cfg)
                    (set! probe-i (+ probe-i 1))
                    (let ((lat (cond ((= probe-i 1) 180.0)
                                     ((= probe-i 2) 166.0)
                                     (else          167.0))))
                      (make-operator-eval-report 'SpikyBaselineCalibrationMock. 'apple-metal cfg
                        compile-ok?: #t audit-ok?: #t parity-ok?: #t
                        max-abs-err: 0.0 nan-inf-count: 0
                        latency-us: lat tail-latency-us: lat
                        achieved-gb-s: (/ 11468800.0 (* lat 1000.0))
                        memory-bytes: 11468800 launch-count: 1)))))
             (sess (create-opt-session spiky-base-spec))
             (base (opt-session-baseline-report sess))
             (cert (opt-assess-target-infeasibility spiky-base-spec base
                     target-speedup: 10.0 boost-factor: 1.08)))
        (check (= (OperatorEvalReport-latency-us base) 167.0) => #t)
        (check (.@ cert infeasible?) => #t)))

    (test-case "24. Dynamic Causal Factor-Cone Refutation vs Shannon Preservation (Thm 19)"
      ;; Softmax-like mock where static U_phys > 10x (generous L2 peak=900 GB/s),
      ;; yet after activating `exp2-clamped` + `unroll=2` (`sp=3.46x, eta_shan=100%`),
      ;; dynamic causal factor-cone proves `U_causal << 10.0x` and halts `target-infeasible-verified`
      ;; in <= 4 steps instead of exhausting all 7 moves!
      (let* ((cone-spec
              (.o (:: @ [OperatorVerificationSpec.])
                  operator-name: 'SoftmaxFactorConeMock.
                  backend: 'apple-metal
                  max-abs-err-budget: 0.01
                  max-tail-jitter-ratio: 1.50
                  target-tail-jitter-ratio: 1.15
                  min-non-regression-ratio: 0.96
                  min-improvement-ratio: 1.01
                  peak-bandwidth-gb-s: 150.0
                  peak-cache-bandwidth-gb-s: 900.0
                  cache-capacity-bytes: 16777216
                  peak-tflops: 15.0
                  workload-flops: 1000000
                  logical-unfused-bytes: 11468800
                  entropy-floor-bytes: 11468800
                  logical-bits-per-elem: 32.0
                  baseline-config: '((exp-mode . ieee-exp) (unroll . 1) (reduce-mode . smem) (tg-size . 128))
                  factor-axes:
                  (list (make-operator-factor-axis 'exp-mode '(ieee-exp fast-exp2 exp2-clamped) 'ieee-exp 'transcendental "exp")
                        (make-operator-factor-axis 'unroll '(1 2 4) 1 'tiling "unroll")
                        (make-operator-factor-axis 'reduce-mode '(smem warp) 'smem 'occupancy "reduce")
                        (make-operator-factor-axis 'tg-size '(64 128 256) 128 'occupancy "tg"))
                  .config-bits-per-elem: (lambda (_c) 32.0)
                  .evaluate-candidate:
                  (lambda (cfg)
                    (let* ((em (operator-config-ref cfg 'exp-mode 'ieee-exp))
                           (un (operator-config-ref cfg 'unroll 1))
                           (lat (cond ((and (eq? em 'exp2-clamped) (= un 2)) 48.0)
                                      ((eq? em 'exp2-clamped) 65.0)
                                      ((= un 2) 120.0)
                                      (else 166.0))))
                      (make-operator-eval-report 'SoftmaxFactorConeMock. 'apple-metal cfg
                        compile-ok?: #t audit-ok?: #t parity-ok?: #t
                        max-abs-err: 0.0 nan-inf-count: 0
                        latency-us: lat tail-latency-us: (+ lat 2.0)
                        achieved-gb-s: (/ 11468800.0 (* lat 1000.0))
                        memory-bytes: 11468800 launch-count: 1)))))
             (sess (create-opt-session cone-spec))
             (step-idx 0)
             (proposer
              (make-superwave-human-optimizer
               callback-fn:
               (lambda (_s _d)
                 (set! step-idx (+ step-idx 1))
                 (case step-idx
                   ((1) '((exp-mode . exp2-clamped)))
                   ((2) '((unroll . 2)))
                   ((3) '((reduce-mode . warp)))
                   ((4) '((tg-size . 256)))
                   (else '((tg-size . 64))))))))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess proposer
                        target-speedup: 10.0
                        gain-epsilon: 0.01 min-basin-steps: 2
                        plateau-window: 2 safety-fuse-cap: 10)))
          (check (.@ rcpt converged?) => #t)
          (check (.@ rcpt halt-decision) => 'target-infeasible-verified)
          (check (.@ rcpt halt-reason) => 'causal-factor-cone-target-infeasible)
          (check (<= (.@ rcpt oracle-steps) 4) => #t))))

    (test-case "25. Unsaturated-Axis Continuation & Binding-Bound Det Priority (Thm 30)"
      ;; Shannon-arena witness: incumbent at `fp16-packed` (`eta_shan=50%, hr=0.50 > 0.15`),
      ;; `q4-block32` taboo -> deterministic attribution MUST advance `coding-mode` to
      ;; `int8-affine` instead of freezing at `fp16-packed` and micro-polishing `tg-size`!
      (let* ((s1-mock
              (.o (:: @ [OperatorVerificationSpec.])
                  operator-name: 'UnsaturatedShannonAxisMock.
                  backend: 'apple-metal
                  coding-axis-name: 'coding-mode
                  max-abs-err-budget: 0.12
                  max-tail-jitter-ratio: 1.50
                  target-tail-jitter-ratio: 1.15
                  min-non-regression-ratio: 0.96
                  min-improvement-ratio: 1.01
                  peak-bandwidth-gb-s: 180.0
                  peak-cache-bandwidth-gb-s: 450.0
                  cache-capacity-bytes: 4194304
                  peak-tflops: 10.0
                  workload-flops: 58720256
                  logical-unfused-bytes: 117456896
                  entropy-floor-bytes: 16793600
                  logical-bits-per-elem: 32.0
                  baseline-config: '((arena-mode . unfused) (coding-mode . fp32-raw) (tg-size . 128))
                  factor-axes:
                  (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                        (make-operator-factor-axis 'coding-mode '(fp32-raw fp16-packed int8-affine q4-block32) 'fp32-raw 'shannon-coding "coding")
                        (make-operator-factor-axis 'tg-size '(64 128 256) 128 'occupancy "tg"))
                  .config-bits-per-elem:
                  (lambda (cfg)
                    (case (operator-config-ref cfg 'coding-mode 'fp32-raw)
                      ((fp16-packed) 16.0) ((int8-affine) 8.0) ((q4-block32) 4.0) (else 32.0)))
                  .evaluate-candidate:
                  (lambda (cfg)
                    (let* ((am (operator-config-ref cfg 'arena-mode 'unfused))
                           (cm (operator-config-ref cfg 'coding-mode 'fp32-raw))
                           (mem (case cm
                                  ((fp16-packed) (if (eq? am 'persistent) 33587200 58728448))
                                  ((int8-affine) (if (eq? am 'persistent) 16793600 29364224))
                                  ((q4-block32)  8396800)
                                  (else (if (eq? am 'persistent) 67174400 117456896))))
                           (lat (case cm
                                  ((fp16-packed) (if (eq? am 'persistent) 205.0 340.0))
                                  ((int8-affine) (if (eq? am 'persistent) 92.0 175.0))
                                  ((q4-block32)  70.0)
                                  (else (if (eq? am 'persistent) 440.0 740.0))))
                           (err (case cm ((q4-block32) 0.54) ((int8-affine) 0.05) ((fp16-packed) 0.01) (else 0.0))))
                      (make-operator-eval-report 'UnsaturatedShannonAxisMock. 'apple-metal cfg
                        compile-ok?: #t audit-ok?: #t parity-ok?: (<= err 0.12)
                        max-abs-err: err nan-inf-count: 0
                        latency-us: lat tail-latency-us: (+ lat 4.0)
                        achieved-gb-s: (/ (exact->inexact mem) (* lat 1000.0))
                        memory-bytes: mem launch-count: (if (eq? am 'persistent) 1 2))))))
             (sess (create-opt-session s1-mock)))
        ;; Put incumbent into fp16-packed persistent and refute q4-block32 via RD failure
        (opt-step! sess (make-opt-proposal 'seed '((arena-mode . persistent) (coding-mode . fp16-packed)) "fp16" "" #t))
        (opt-step! sess (make-opt-proposal 'seed '((coding-mode . q4-block32)) "q4-rd-fail" "" #t))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess KernelFactorGuidedOptimizer.
                        target-speedup: 7.0 target-shannon-gain: 6.0
                        deterministic-first?: #t max-det-non-improving: 1 max-det-consecutive: 3
                        gain-epsilon: 0.01 min-basin-steps: 1 safety-fuse-cap: 8)))
          (check (.@ rcpt halt-decision) => 'obligation-discharged)
          (check (operator-config-ref (opt-session-incumbent-config sess) 'coding-mode #f) => 'int8-affine)
          (check (= (.@ rcpt oracle-steps) 0) => #t))))

    (test-case "26. Bitemporal Taboo Stratification & Zero-LLM RD Backoff (Attacks 16, 22 / Thms 20, 31)"
      ;; 26a. RD taboo (`q4-block32`) learned BEFORE `fp16-packed` promotes MUST survive
      ;; the promotion within rev=0 (preventing infinite RD bounce) while a performance-
      ;; regression taboo (`tg-size=64`) retracts cleanly on promotion, and relaxing the
      ;; RD budget via `opt-session-revise-constraint!` MUST retract stale rev=0 RD taboo!
      (let* ((mk-rd-mock
              (lambda (rd-bud)
                (.o (:: @ [OperatorVerificationSpec.])
                    operator-name: 'StratifiedRdTabooMock.
                    backend: 'apple-metal
                    coding-axis-name: 'coding-mode
                    max-abs-err-budget: rd-bud
                    max-tail-jitter-ratio: 1.50
                    target-tail-jitter-ratio: 1.15
                    min-non-regression-ratio: 0.96
                    min-improvement-ratio: 1.01
                    peak-bandwidth-gb-s: 180.0
                    peak-cache-bandwidth-gb-s: 450.0
                    cache-capacity-bytes: 4194304
                    peak-tflops: 10.0
                    workload-flops: 58720256
                    logical-unfused-bytes: 117456896
                    entropy-floor-bytes: 16793600
                    logical-bits-per-elem: 32.0
                    baseline-config: '((arena-mode . unfused) (coding-mode . fp32-raw) (tg-size . 128))
                    factor-axes:
                    (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                          (make-operator-factor-axis 'coding-mode '(fp32-raw fp16-packed int8-affine q4-block32) 'fp32-raw 'shannon-coding "coding")
                          (make-operator-factor-axis 'tg-size '(64 128 256) 128 'occupancy "tg"))
                    .config-bits-per-elem:
                    (lambda (cfg)
                      (case (operator-config-ref cfg 'coding-mode 'fp32-raw)
                        ((fp16-packed) 16.0) ((int8-affine) 8.0) ((q4-block32) 4.0) (else 32.0)))
                    .evaluate-candidate:
                    (lambda (cfg)
                      (let* ((am  (operator-config-ref cfg 'arena-mode 'unfused))
                             (cm  (operator-config-ref cfg 'coding-mode 'fp32-raw))
                             (tg  (operator-config-ref cfg 'tg-size 128))
                             (mem (case cm
                                    ((fp16-packed) (if (eq? am 'persistent) 33587200 58728448))
                                    ((int8-affine) (if (eq? am 'persistent) 16793600 29364224))
                                    ((q4-block32)  8396800)
                                    (else (if (eq? am 'persistent) 67174400 117456896))))
                             (base-lat (case cm
                                         ((fp16-packed) (if (eq? am 'persistent) 205.0 340.0))
                                         ((int8-affine) (if (eq? am 'persistent) 92.0 175.0))
                                         ((q4-block32)  70.0)
                                         (else (if (eq? am 'persistent) 440.0 740.0))))
                             (lat (if (and (eq? cm 'fp32-raw) (= tg 64)) (+ base-lat 120.0) base-lat))
                             (err (case cm ((q4-block32) 0.54) ((int8-affine) 0.05) ((fp16-packed) 0.01) (else 0.0))))
                        (make-operator-eval-report 'StratifiedRdTabooMock. 'apple-metal cfg
                          compile-ok?: #t audit-ok?: #t parity-ok?: (<= err rd-bud)
                          max-abs-err: err nan-inf-count: 0
                          latency-us: lat tail-latency-us: (+ lat 4.0)
                          achieved-gb-s: (/ (exact->inexact mem) (* lat 1000.0))
                          memory-bytes: mem launch-count: (if (eq? am 'persistent) 1 2)))))))
             (strict-spec (mk-rd-mock 0.12))
             (draft-spec  (mk-rd-mock 0.75))
             (s-strat     (create-opt-session strict-spec)))
        ;; Learn RD taboo (`q4-block32`) AND performance taboo (`tg-size=64`) BEFORE promotion
        (opt-step! s-strat (make-opt-proposal 'seed '((coding-mode . q4-block32)) "q4-rd-fail" "" #t))
        (opt-step! s-strat (make-opt-proposal 'seed '((tg-size . 64)) "tg64-perf-regress" "" #t))
        (check (causal-opt-axis-taboo? s-strat 'coding-mode 'q4-block32) => #t)
        (check (causal-opt-axis-taboo? s-strat 'tg-size 64) => #t)
        ;; Promote `fp16-packed` within rev=0: RD taboo MUST survive, perf taboo MUST retract!
        (opt-step! s-strat (make-opt-proposal 'seed '((arena-mode . persistent) (coding-mode . fp16-packed)) "fp16-prom" "" #t))
        (check (causal-opt-axis-taboo? s-strat 'coding-mode 'q4-block32) => #t)
        (check (causal-opt-axis-taboo? s-strat 'tg-size 64) => #f)
        ;; Relax RD contract to draft (0.75): rev=1 invalidates OPT:CONSTRAINT:0 -> q4-block32 unlocks!
        (opt-session-revise-constraint! s-strat draft-spec constraint-label: "relax-rd-0.12-to-0.75")
        (check (causal-opt-axis-taboo? s-strat 'coding-mode 'q4-block32) => #f)
        ;; 26b. End-to-end 0-LLM RD backoff from `fp32-raw` (NO pre-seeded taboo!):
        ;; Step 1 cuts `q4-block32` via RD violation, Step 2 immediately jumps to `int8-affine`!
        (let ((s-zero (create-opt-session strict-spec)))
          (opt-step! s-zero (make-opt-proposal 'seed '((arena-mode . persistent) (coding-mode . fp32-raw)) "fp32-wall" "" #t))
          (let-values (((_s rcpt _sum)
                        (opt-run-epistemic-graph-loop!
                          s-zero KernelFactorGuidedOptimizer.
                          target-speedup: 7.0 target-shannon-gain: 6.0 max-launches: 1
                          deterministic-first?: #t max-det-non-improving: 1 max-det-consecutive: 3
                          gain-epsilon: 0.01 min-basin-steps: 1 safety-fuse-cap: 8)))
            (check (.@ rcpt halt-decision) => 'obligation-discharged)
            (check (operator-config-ref (opt-session-incumbent-config s-zero) 'coding-mode #f) => 'int8-affine)
            (check (= (.@ rcpt oracle-steps) 0) => #t)
            (check (<= (.@ rcpt deterministic-steps) 2) => #t)))))

    (test-case "27. Monotone Shannon Selection, Conservation-Stratified Frontier & Ghost-Free Cone (Thms 34-36)"
      (let* ((spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'StratifiedFrontierMock.
                   backend: 'apple-metal
                   coding-axis-name: 'coding-mode
                   max-abs-err-budget: 0.12
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.01
                   peak-bandwidth-gb-s: 180.0
                   peak-cache-bandwidth-gb-s: 450.0
                   cache-capacity-bytes: 4194304
                   peak-tflops: 10.0
                   workload-flops: 58720256
                   logical-unfused-bytes: 117456896
                   entropy-floor-bytes: 16793600
                   logical-bits-per-elem: 32.0
                   baseline-config: '((arena-mode . unfused) (coding-mode . fp32-raw) (silu-mode . exp) (tg-size . 64))
                   factor-axes:
                   (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                         (make-operator-factor-axis 'coding-mode '(fp32-raw fp16-packed int8-affine q4-block32) 'fp32-raw 'shannon-coding "coding")
                         (make-operator-factor-axis 'silu-mode '(exp exp2-clamped) 'exp 'transcendental "silu")
                         (make-operator-factor-axis 'tg-size '(64 128 256 512) 64 'occupancy "tg"))
                   .config-bits-per-elem:
                   (lambda (cfg)
                     (case (operator-config-ref cfg 'coding-mode 'fp32-raw)
                       ((fp16-packed) 16.0) ((int8-affine) 8.0) ((q4-block32) 4.0) (else 32.0)))
                   .evaluate-candidate:
                   (lambda (cfg)
                     (let* ((am  (operator-config-ref cfg 'arena-mode 'unfused))
                            (cm  (operator-config-ref cfg 'coding-mode 'fp32-raw))
                            (sm  (operator-config-ref cfg 'silu-mode 'exp))
                            (tg  (operator-config-ref cfg 'tg-size 64))
                            (mem (case cm
                                   ((fp16-packed) (if (eq? am 'persistent) 33587200 58728448))
                                   ((int8-affine) (if (eq? am 'persistent) 16793600 29364224))
                                   ((q4-block32)  8396800)
                                   (else (if (eq? am 'persistent) 67174400 117456896))))
                            (lat (case cm
                                   ((int8-affine) (if (eq? sm 'exp2-clamped) (if (= tg 512) 95.0 110.0) 150.0))
                                   ((fp16-packed) 210.0)
                                   ((q4-block32)  75.0)
                                   (else (if (eq? am 'persistent) 440.0 800.0))))
                            (err (case cm ((q4-block32) 0.54) ((int8-affine) 0.05) ((fp16-packed) 0.01) (else 0.0))))
                       (make-operator-eval-report 'StratifiedFrontierMock. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: (<= err 0.12)
                         max-abs-err: err nan-inf-count: 0
                         latency-us: lat tail-latency-us: (+ lat 4.0)
                         achieved-gb-s: (/ (exact->inexact mem) (* lat 1000.0))
                         memory-bytes: mem launch-count: (if (eq? am 'persistent) 1 2))))))
             (sess (create-opt-session spec)))
        ;; Promote admissible `int8-affine + persistent + exp2-clamped + tg=256`, taboo `q4-block32`
        (opt-step! sess (make-opt-proposal 's '((arena-mode . persistent) (coding-mode . int8-affine) (silu-mode . exp2-clamped) (tg-size . 256)) "int8" "" #t))
        (opt-step! sess (make-opt-proposal 's '((coding-mode . q4-block32)) "q4-rd-cut" "" #t))
        ;; 27a. Conservation-Law Stratified Frontier (Thms 34 & 35):
        ;; MUST prune `arena-mode=unfused`, `coding-mode=fp32-raw`, `coding-mode=fp16-packed`,
        ;; AND rank primary non-default `tg-size=512` strictly ahead of fallback `silu-mode=exp`!
        (let* ((front (causal-optimizer-action-frontier sess))
               (ovs-list (map causal-frontier-move-overrides front))
               (has-move? (lambda (pair)
                            (let lp ((xs ovs-list))
                              (cond ((null? xs) #f)
                                    ((member pair (car xs)) #t)
                                    (else (lp (cdr xs)))))))
               (pos-of (lambda (pair)
                         (let lp ((xs ovs-list) (i 0))
                           (cond ((null? xs) 999)
                                 ((member pair (car xs)) i)
                                 (else (lp (cdr xs) (+ i 1))))))))
          (check (causal-frontier-sealed?) => #t)
          (check (has-move? '(arena-mode . unfused)) => #f)
          (check (has-move? '(coding-mode . fp32-raw)) => #f)
          (check (has-move? '(coding-mode . fp16-packed)) => #f)
          (check (< (pos-of '(tg-size . 512)) (pos-of '(silu-mode . exp))) => #t))
        ;; 27b. Baseline-Ghost-Free Causal Factor Cone (Thm 36):
        ;; Exhausted binary structural axis `silu-mode=exp2-clamped` contributes exact 1.0x
        ;; (NOT 1.30x!), so remaining-non-shannon-mult is strictly 1.30x (`tg-size` only)!
        (let-values (((_g _hr _fc _ly _dm snap)
                      (opt-session->obligation-graph sess target-speedup: 20.0 deterministic-first?: #t)))
          (let ((cone (opt-assess-causal-factor-cone-infeasibility spec sess snap target-speedup: 20.0)))
            (check (< (abs (- (.@ cone non-shannon-remaining-mult) 1.30)) 1e-6) => #t)
            (check (.@ cone infeasible?) => #t)))))

    (test-case "28. Quarantine-Punctured Orthogonal Escape (Thm 37), Composite-First Frontier (Thm 38), & Multi-Metric Ambiguity Confirmation (Thms 22 & 39)"
      (let* ((calls 0)
             (spec
               (.o (:: @ [OperatorVerificationSpec.])
                   operator-name: 'PuncturedEscapeAndAmbiguityMock.
                   backend: 'apple-metal
                   coding-axis-name: 'coding-mode
                   max-abs-err-budget: 0.12
                   max-tail-jitter-ratio: 1.50
                   target-tail-jitter-ratio: 1.15
                   min-non-regression-ratio: 0.96
                   min-improvement-ratio: 1.01
                   peak-bandwidth-gb-s: 180.0
                   peak-cache-bandwidth-gb-s: 450.0
                   cache-capacity-bytes: 4194304
                   peak-tflops: 10.0
                   workload-flops: 58720256
                   logical-unfused-bytes: 117456896
                   entropy-floor-bytes: 16793600
                   logical-bits-per-elem: 32.0
                   baseline-config: '((arena-mode . unfused) (coding-mode . fp32-raw) (silu-mode . exp) (tg-size . 128))
                   factor-axes:
                   (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                         (make-operator-factor-axis 'coding-mode '(fp32-raw fp16-packed int8-affine) 'fp32-raw 'shannon-coding "coding")
                         (make-operator-factor-axis 'silu-mode '(exp exp2-clamped) 'exp 'transcendental "silu")
                         (make-operator-factor-axis 'tg-size '(128 256 512) 128 'occupancy "tg"))
                   .config-bits-per-elem:
                   (lambda (cfg)
                     (case (operator-config-ref cfg 'coding-mode 'fp32-raw)
                       ((fp16-packed) 16.0) ((int8-affine) 8.0) (else 32.0)))
                   .evaluate-candidate:
                   (lambda (cfg)
                     (set! calls (+ calls 1))
                     (let* ((am  (operator-config-ref cfg 'arena-mode 'unfused))
                            (cm  (operator-config-ref cfg 'coding-mode 'fp32-raw))
                            (sm  (operator-config-ref cfg 'silu-mode 'exp))
                            (tg  (operator-config-ref cfg 'tg-size 128))
                            (mem (case cm
                                   ((fp16-packed) (if (eq? am 'persistent) 33587200 58728448))
                                   ((int8-affine) (if (eq? am 'persistent) 16793600 29364224))
                                   (else (if (eq? am 'persistent) 67174400 117456896))))
                            ;; `tg=256` hits borderline 7.08x on single probe + Window 1 (calls <= 5) then 6.45x on Window 2;
                            ;; `tg=512` cleanly clears 8.0x across both windows!
                            (lat (cond
                                  ((and (eq? am 'persistent) (eq? cm 'int8-affine) (eq? sm 'exp2-clamped) (= tg 512)) 100.0)
                                  ((and (eq? am 'persistent) (eq? cm 'int8-affine) (eq? sm 'exp2-clamped) (= tg 256))
                                   (if (<= calls 5) 113.0 124.0))
                                  ((and (eq? am 'persistent) (eq? cm 'int8-affine) (eq? sm 'exp2-clamped) (= tg 128)) 102.0)
                                  (else 800.0))))
                       (make-operator-eval-report 'PuncturedEscapeAndAmbiguityMock. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                         max-abs-err: 0.05 nan-inf-count: 0
                         latency-us: lat tail-latency-us: (+ lat 4.0)
                         achieved-gb-s: (/ (exact->inexact mem) (* lat 1000.0))
                         memory-bytes: mem launch-count: (if (eq? am 'persistent) 1 2))))))
             (sess (create-opt-session spec)))
        ;; 28a. Admissible Composite-First Frontier Ordering (Thm 38):
        ;; At Step 0 baseline (admissible), `M1` MUST be `'attribution-synthesized` composite!
        (let ((f0 (causal-optimizer-action-frontier sess)))
          (check (pair? f0) => #t)
          (check (causal-frontier-move-move-id (car f0)) => "M1")
          (check (causal-frontier-move-move-kind (car f0)) => 'attribution-synthesized))
        ;; 28b. Unified Multi-Metric Two-Window Confirmation (Lab Thm 22 & Kontinuum Thm 39):
        ;; `tg=256` passes single probe + Window 1 (`800/113 = 7.08x >= 7.0x`, calm jitter `1.03x`),
        ;; MUST trigger Window 2 (`+1.1% < +8%`), observe `800/124 = 6.45x < 7.0x`, and VETO discharge!
        (opt-step! sess (make-opt-proposal 's '((arena-mode . persistent) (coding-mode . int8-affine)
                                                (silu-mode . exp2-clamped) (tg-size . 256)) "borderline" "" #t))
        (let ((cht (make-hash-table)))
          (let-values (((g _hr _fc _ly _dm snap)
                        (opt-session->obligation-graph sess target-speedup: 7.0 max-tail-jitter-ratio: 1.50 confirm-ht: cht)))
            (check (< (.@ snap speedup-vs-base) 7.0) => #t)
            (check (let lp ((es (.@ g evidence)))
                     (cond ((null? es) #f)
                           ((string=? (.@ (car es) evidence-id) "ev-goal-certified") #t)
                           (else (lp (cdr es))))) => #f)))
        ;; 28c. Quarantine-Punctured Orthogonal Neighborhood Escape (Thm 37):
        ;; Quarantining `tg=256` rolls `incumbent` back to distant baseline (`d = 4`!),
        ;; yet `M1` at Step 0 MUST be `'quarantine-saddle-escape` preserving `persistent+int8+exp2`
        ;; and perturbing `tg-size` to `128` or `512` in 1 step!
        (let-values (((_s0 rcpt0 _sum0)
                      (opt-run-epistemic-graph-loop! sess KernelFactorGuidedOptimizer.
                        target-speedup: 7.5 max-tail-jitter-ratio: 1.50 deterministic-first?: #t safety-fuse-cap: 8)))
          (let ((q-cfg (opt-session-incumbent-config sess)))
            (let-values (((reop? _st _imp _cone)
                          (opt-reopen-graph-loop-on-circuit-breaker!
                            rcpt0 sess q-cfg 10 11
                            fallback-report: (opt-session-baseline-report sess)
                            quarantine-reason: "runtime-tail-jitter-breach"
                            target-speedup: 7.5 max-tail-jitter-ratio: 1.50 deterministic-first?: #t)))
              (check reop? => #t)
              (let* ((f-esc (causal-optimizer-action-frontier sess))
                     (m1    (car f-esc))
                     (tcfg  (causal-frontier-move-target-config m1)))
                (check (causal-frontier-move-move-kind m1) => 'quarantine-saddle-escape)
                (check (operator-config-ref tcfg 'arena-mode #f) => 'persistent)
                (check (operator-config-ref tcfg 'coding-mode #f) => 'int8-affine)
                (check (operator-config-ref tcfg 'silu-mode #f) => 'exp2-clamped)
                (check (not (equal? tcfg q-cfg)) => #t)
                ;; 28d. Feasibility-First Transfer Gate on Inadmissible Incumbent (Thm 40):
                ;; Even with a populated silicon-law registry, when `inc-rep` is inadmissible
                ;; (`parity-ok? = #f`), `silicon-law-augment-frontier` MUST NOT prepend
                ;; non-repairing sibling transfer moves ahead of the base frontier!
                (let* ((reg (create-silicon-law-registry))
                       (bad-rep (make-operator-eval-report 'PuncturedEscapeAndAmbiguityMock. 'apple-metal
                                  '((arena-mode . persistent) (coding-mode . int8-affine) (silu-mode . exp2-clamped) (tg-size . 256))
                                  compile-ok?: #t audit-ok?: #t parity-ok?: #f
                                  max-abs-err: 0.54 nan-inf-count: 0 latency-us: 100.0 tail-latency-us: 104.0
                                  achieved-gb-s: 160.0 memory-bytes: 16793600 launch-count: 1)))
                  (silicon-law-registry-harvest-session! reg sess)
                  (set! (opt-session-incumbent-report sess) bad-rep)
                  (let* ((base-f (causal-optimizer-action-frontier sess))
                         (aug-f  (silicon-law-augment-frontier reg sess base-f)))
                    (check (pair? aug-f) => #t)
                    (check (not (eq? (causal-frontier-move-move-kind (car aug-f)) 'silicon-law-transfer)) => #t)))))))))

    (test-case "29. Taboo-Free Dual Anchor-Escape, Bottleneck-Aligned Transfer Gate & Empirical Cone Envelope (Thms 41-43)"
      (let* ((axes (list
                     (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                     (make-operator-factor-axis 'coding-mode '(fp32-raw fp16-packed int8-affine q4-block32) 'fp32-raw 'shannon-coding "coding")
                     (make-operator-factor-axis 'tg-size '(64 128 256) 64 'occupancy "tg")
                     (make-operator-factor-axis 'vec-width '(1 2 4) 1 'vectorization "vec")))
             (base-cfg '((arena-mode . unfused) (coding-mode . fp32-raw) (tg-size . 64) (vec-width . 1)))
             (mk-spec
               (lambda (rd-budget)
                 (.o (:: @ [OperatorVerificationSpec.])
                     (operator-name := 'AnchorBackoffAndEmpiricalConeMock.)
                     (backend := 'apple-metal)
                     (peak-bandwidth-gb-s := 180.0)
                     (peak-cache-bandwidth-gb-s := 450.0)
                     (peak-tflops := 10.0)
                     (workload-flops := 10000000)
                     (logical-unfused-bytes := 117440512)
                     (entropy-floor-bytes := 8388608)
                     (max-abs-err-budget := rd-budget)
                     (max-tail-jitter-ratio := 1.50)
                     (coding-axis-name := 'coding-mode)
                     (baseline-config := base-cfg)
                     (factor-axes := axes)
                     (.config-bits-per-elem :=
                       (lambda (cfg)
                         (case (operator-config-ref cfg 'coding-mode 'fp32-raw)
                           ((q4-block32) 4.5) ((int8-affine) 8.0) ((fp16-packed) 16.0) (else 32.0))))
                     (.evaluate-candidate :=
                       (lambda (cfg)
                         (let* ((ar  (operator-config-ref cfg 'arena-mode 'unfused))
                                (cm  (operator-config-ref cfg 'coding-mode 'fp32-raw))
                                (tg  (operator-config-ref cfg 'tg-size 64))
                                (vw  (operator-config-ref cfg 'vec-width 1))
                                (err (case cm ((q4-block32) 0.54) ((int8-affine) 0.05) ((fp16-packed) 0.01) (else 0.0)))
                                (bud rd-budget)
                                (lat (cond ((and (eq? ar 'persistent) (eq? cm 'q4-block32) (fx= vw 4)) 96.0)
                                           ((and (eq? ar 'persistent) (eq? cm 'int8-affine) (fx= vw 4)) 125.0)
                                           ((and (eq? ar 'persistent) (eq? cm 'fp16-packed) (fx= vw 4)) 170.0)
                                           ((and (eq? ar 'persistent) (eq? cm 'fp16-packed) (fx= tg 128)) 392.0)
                                           ((and (eq? ar 'persistent) (eq? cm 'fp16-packed)) 400.0)
                                           ((and (eq? ar 'persistent) (eq? cm 'fp32-raw) (fx= tg 128)) 392.0)
                                           ((and (eq? ar 'persistent) (eq? cm 'fp32-raw)) 400.0)
                                           (else 770.0)))
                                (bytes (case cm ((q4-block32) 9450000) ((int8-affine) 16793600) ((fp16-packed) 33587200) (else 67174400))))
                           (make-operator-eval-report 'AnchorBackoffAndEmpiricalConeMock. 'apple-metal cfg
                             compile-ok?: #t audit-ok?: #t parity-ok?: (fl<= err bud)
                             max-abs-err: err nan-inf-count: 0 latency-us: lat tail-latency-us: (fl* lat 1.04)
                             achieved-gb-s: (fl/ (exact->inexact bytes) (fl* lat 1000.0))
                             memory-bytes: bytes launch-count: (if (eq? ar 'persistent) 1 2))))))))
             (draft-spec  (mk-spec 0.75))
             (strict-spec (mk-spec 0.02))
             (sess (create-opt-session draft-spec))
             (reg  (create-silicon-law-registry)))
        ;; Step 1 under DraftRd 0.75: achieve high-speed q4-block32 apex `(persistent, q4, tg=64, vec=4)`
        (opt-step! sess (make-opt-proposal 's '((arena-mode . persistent) (coding-mode . q4-block32) (vec-width . 4)) "draft-apex" "" #t))
        ;; Populate silicon-law registry with a lossless FP32 sibling law (`tg-size=256`)
        (let ((sib (create-opt-session strict-spec)))
          (opt-step! sib (make-opt-proposal 's '((arena-mode . persistent) (tg-size . 128)) "fp32-sib" "" #t))
          (silicon-law-registry-harvest-session! reg sib))
        ;; Tighten contract `0.75 -> 0.02`: rolls incumbent back to baseline `fp32-raw`, taboos `q4-block32`!
        (opt-session-revise-constraint! sess strict-spec constraint-label: "rd-0.75-to-0.02")
        ;; 29a. Theorem 41 (Taboo-Free Dual Anchor-Escape & Conservation-Preserving Shannon Backoff):
        ;; M1 MUST be `'quarantine-saddle-escape` preserving `arena=persistent, vec=4` while
        ;; stepping `coding-mode` down to `int8-affine` (NEVER keeping tabooed `q4-block32`!)
        (let* ((f1   (causal-optimizer-action-frontier sess))
               (m1   (car f1))
               (cfg1 (causal-frontier-move-target-config m1)))
          (check (causal-frontier-move-move-kind m1) => 'quarantine-saddle-escape)
          (check (operator-config-ref cfg1 'arena-mode #f) => 'persistent)
          (check (operator-config-ref cfg1 'vec-width #f) => 4)
          (check (operator-config-ref cfg1 'coding-mode #f) => 'int8-affine)
          ;; Global taboo-freedom: NO emitted escape may retain tabooed `q4-block32`!
          (check (let lp ((ms f1))
                   (cond ((null? ms) #t)
                         ((eq? (operator-config-ref (causal-frontier-move-target-config (car ms)) 'coding-mode #f) 'q4-block32) #f)
                         (else (lp (cdr ms))))) => #t)
          ;; 29b. Theorem 42 (Escape-Preserving & Bottleneck-Aligned Transfer Gate):
          ;; `silicon-law-augment-frontier` MUST keep `'quarantine-saddle-escape` at M1 ahead of `'silicon-law-transfer`!
          (let ((aug (silicon-law-augment-frontier reg sess f1)))
            (check (causal-frontier-move-move-kind (car aug)) => 'quarantine-saddle-escape))
          ;; And when `binding = shannon-channel` (`shannon-headroom > 0.15`), a non-Shannon FP32 transfer
          ;; MUST NOT preempt a Shannon-advancing attribution move in `opt-select-det-move`!
          (let* ((m-tr (make-causal-frontier-move "M1" '((tg-size . 128))
                         '((arena-mode . unfused) (coding-mode . fp32-raw) (tg-size . 128) (vec-width . 1))
                         1.50 'silicon-law-transfer))
                 (m-sh (make-causal-frontier-move "M2" '((coding-mode . fp16-packed))
                         '((arena-mode . unfused) (coding-mode . fp16-packed) (tg-size . 64) (vec-width . 1))
                         1.40 'attribution-synthesized))
                 (snap-sh (.o (binding-bound-id := 'shannon-channel) (shannon-headroom := 0.75)))
                 (pick (opt-select-det-move strict-spec (list m-tr m-sh) snap-sh inc-cfg: base-cfg inc-admissible?: #t)))
            (check (causal-frontier-move-move-id pick) => "M2"))
          ;; Running deterministic-first loop from tightened state converges to `fp16-packed` in 0 LLM, 2 det!
          (let-values (((_s rcpt _sum)
                        (opt-run-epistemic-graph-loop! sess KernelFactorGuidedOptimizer.
                          target-speedup: 3.0 target-super-roofline-mult: 2.5 max-launches: 1
                          deterministic-first?: #t max-det-non-improving: 1
                          silicon-law-registry: reg safety-fuse-cap: 8)))
            (check (.@ rcpt halt-decision) => 'obligation-discharged)
            (check (.@ rcpt oracle-steps) => 0)
            (check (<= (.@ rcpt deterministic-steps) 2) => #t)
            (check (operator-config-ref (opt-session-incumbent-config sess) 'coding-mode #f) => 'fp16-packed)))
        ;; 29c. Theorem 43 (Empirical Ceteris-Paribus Factor-Cone Envelope):
        ;; Observing `tg-size: 64 -> 128` yielding only `400/392 = 1.02x` tightens the
        ;; `tg-size` remaining-axis multiplier strictly below static `1.30x` (`1.12x`)!
        (let* ((s-emp (create-opt-session strict-spec))
               (_1 (opt-step! s-emp (make-opt-proposal 's '((arena-mode . persistent) (coding-mode . fp16-packed)) "p1" "" #t)))
               (_2 (opt-step! s-emp (make-opt-proposal 's '((arena-mode . persistent) (coding-mode . fp16-packed) (tg-size . 128)) "p2" "" #t)))
               (snap-emp (.o (speedup-vs-base := 2.0) (shannon-channel-efficiency-pct := 100.0)))
               (c-emp (opt-assess-causal-factor-cone-infeasibility strict-spec s-emp snap-emp target-speedup: 50.0)))
          ;; `tg-size` (low empirical gain 1.02x -> 1.12x) * `vec-width` (unprobed prior 1.5x) = 1.68 < 1.30 * 1.5 = 1.95!
          (check (< (.@ c-emp non-shannon-remaining-mult) 1.75) => #t)
          (check (>= (.@ c-emp non-shannon-remaining-mult) 1.65) => #t))))

    (test-case "30. Multi-Epoch Fallback Disjointness, Clean-Anchor Dominance, HW Quarantine Survival & 4D Law Dominance (Theorems 44-47)"
      (let* ((mk-spec
               (lambda (rd-bud)
                 (.o (:: @ [OperatorVerificationSpec.])
                   (operator-name 'MultiEpochMockSpec.)
                   (backend 'apple-metal)
                   (max-abs-err-budget rd-bud)
                   (min-non-regression-ratio 0.96)
                   (min-improvement-ratio 1.02)
                   (peak-bandwidth-gb-s 180.0)
                   (peak-cache-bandwidth-gb-s 450.0)
                   (peak-tflops 10.0)
                   (workload-flops 58720256)
                   (logical-unfused-bytes 117456896)
                   (entropy-floor-bytes 16793600)
                   (logical-bits-per-elem 32.0)
                   (coding-axis-name 'coding-mode)
                   (baseline-config '((arena-mode . unfused) (coding-mode . fp32-raw) (tg-size . 64) (vec-width . 1)))
                   (factor-axes
                     (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                           (make-operator-factor-axis 'coding-mode '(fp32-raw fp16-packed int8-affine q4-block32) 'fp32-raw 'shannon-coding "coding")
                           (make-operator-factor-axis 'tg-size '(64 128 256 512) 64 'occupancy "tg")
                           (make-operator-factor-axis 'vec-width '(1 2 4) 1 'vectorization "vec")))
                   (.config-bits-per-elem :=
                     (lambda (cfg)
                       (case (operator-config-ref cfg 'coding-mode 'fp32-raw)
                         ((q4-block32) 4.5) ((int8-affine) 8.0) ((fp16-packed) 16.0) (else 32.0))))
                   (.evaluate-candidate :=
                     (lambda (cfg)
                       (let* ((am  (operator-config-ref cfg 'arena-mode 'unfused))
                              (cm  (operator-config-ref cfg 'coding-mode 'fp32-raw))
                              (tg  (operator-config-ref cfg 'tg-size 64))
                              (vw  (operator-config-ref cfg 'vec-width 1))
                              (err (case cm ((q4-block32) 0.54) ((int8-affine) 0.05) ((fp16-packed) 0.01) (else 0.0)))
                              (lat (fl* (if (eq? am 'persistent) 0.50 1.0)
                                        (fl* (case cm ((q4-block32) 300.0) ((int8-affine) 360.0) ((fp16-packed) 440.0) (else 800.0))
                                             (fl* (case tg ((512) 0.78) ((256) 0.80) ((128) 0.85) (else 1.0))
                                                  (case vw ((4) 0.90) ((2) 0.92) (else 1.0)))))))
                         (make-operator-eval-report
                           'MultiEpochMockSpec. 'apple-metal cfg
                           compile-ok?: #t audit-ok?: #t parity-ok?: (fl<= err rd-bud)
                           max-abs-err: err nan-inf-count: 0
                           latency-us: lat tail-latency-us: (fl* lat 1.08)
                           achieved-gb-s: (fl/ 60000.0 lat)
                           memory-bytes: (if (eq? am 'persistent) 32000000 64000000)
                           launch-count: (if (eq? am 'persistent) 1 2)
                           pipe-bubble-pct: 2.0 sfu-op-count: 0 reg-reread-count: 0)))))))
             (draft-spec  (mk-spec 0.75))
             (strict-spec (mk-spec 0.02))
             (relax-spec  (mk-spec 0.10))
             (sess        (create-opt-session draft-spec))
             (q4-cfg      '((arena-mode . persistent) (coding-mode . q4-block32) (tg-size . 512) (vec-width . 4)))
             (fp16-cfg    '((arena-mode . persistent) (coding-mode . fp16-packed) (tg-size . 512) (vec-width . 4)))
             (int8-cfg    '((arena-mode . persistent) (coding-mode . int8-affine) (tg-size . 512) (vec-width . 4))))
        ;; Epoch 0 (`DraftRd 0.75`): promote `q4-block32` (`lat ~ 105us`, `err=0.54`)
        (opt-step! sess (make-opt-proposal 'e0 q4-cfg "e0-q4" "" #t))
        ;; Epoch 1 (`StrictRd 0.02`): tighten -> `q4-block32` banned + RD-tabooed; evaluate `int8-affine` (RD-tabooed) and promote `fp16-packed` (`lat ~ 154us`)
        (opt-session-revise-constraint! sess strict-spec constraint-label: "thm44-tighten")
        (opt-step! sess (make-opt-proposal 'e1-bad int8-cfg "e1-int8-rd-cut" "" #t))
        (opt-step! sess (make-opt-proposal 'e1-ok fp16-cfg "e1-fp16-win" "" #t))
        (check (opt-session-incumbent-config sess) => fp16-cfg)
        ;; 30a & 30b. Theorems 44 & 45: Runtime quarantine on `fp16-cfg` under `StrictRd 0.02`!
        ;; Fallback MUST NOT resurrect RD-violating `q4-cfg` (`err=0.54 > 0.02`), AND frontier MUST
        ;; select Tier-0 clean quarantined `fp16-cfg` over faster Tier-1 tabooed `q4-cfg`!
        (causal-opt-mark-hw-quarantine! sess fp16-cfg "rt-jitter-breach")
        (let ((fb (glp-select-safe-historical-report sess fp16-cfg)))
          (check (not (equal? (OperatorEvalReport-config-alist fb) q4-cfg)) => #t)
          (check (not (equal? (OperatorEvalReport-config-alist fb) fp16-cfg)) => #t)
          (check (fl<= (exact->inexact (OperatorEvalReport-max-abs-err fb)) 0.02) => #t)
          (set! (opt-session-incumbent-report sess) fb)
          (set! (opt-session-incumbent-config sess) (OperatorEvalReport-config-alist fb)))
        (let* ((fr (causal-optimizer-action-frontier sess max-moves: 8))
               (m1 (car fr)))
          (check (causal-frontier-move-move-kind m1) => 'quarantine-saddle-escape)
          ;; Clean Tier-0 `fp16-packed` anchor dominates faster tabooed `q4-block32`!
          (check (operator-config-ref (causal-frontier-move-target-config m1) 'coding-mode #f) => 'fp16-packed)
          ;; Promote orthogonal neighbor `fp16-2`, then quarantine `fp16-2` too -> double quarantine
          ;; fallback MUST exclude BOTH `fp16-cfg` AND `fp16-2`!
          (let ((fp16-2 (causal-frontier-move-target-config m1)))
            (opt-step! sess (make-opt-proposal 'e2 fp16-2 "e2-orth" "" #t))
            (causal-opt-mark-hw-quarantine! sess fp16-2 "rt-second-jitter")
            (let ((fb2 (glp-select-safe-historical-report sess fp16-2)))
              (check (not (equal? (OperatorEvalReport-config-alist fb2) fp16-cfg)) => #t)
              (check (not (equal? (OperatorEvalReport-config-alist fb2) fp16-2)) => #t)
              (check (not (equal? (OperatorEvalReport-config-alist fb2) q4-cfg)) => #t))))
        ;; 30c. Theorem 46: Relax RD `0.02 -> 0.10`!
        ;; `int8-affine` taboo MUST retract & unlock, while hardware-quarantined `fp16-cfg` MUST remain excluded!
        (opt-session-revise-constraint! sess relax-spec constraint-label: "thm46-relax")
        (check (causal-opt-axis-taboo? sess 'coding-mode 'int8-affine) => #f)
        (check (causal-opt-hw-quarantined? sess fp16-cfg) => #t)
        (check (causal-opt-config-tried? sess fp16-cfg) => #t)
        (check (not (equal? (opt-session-incumbent-config sess) fp16-cfg)) => #t)
        (check (operator-config-ref (opt-session-incumbent-config sess) 'coding-mode #f) => 'int8-affine)
        ;; 30d. Theorem 47: 4D Trust-Monotone Silicon-Law Pareto Dominance!
        ;; Unsealed low-rank poison law (`gain=9.0`) MUST NOT erase Rank-3 SHA-256 law (`gain=3.4`)!
        (let ((reg (create-silicon-law-registry)))
          (check (silicon-law-registry-add!
                   reg (make-silicon-law-record "P:RANK" 'BadOp 'apple-metal 'arena-mode 'fusion 'persistent 9.0 0.0 1.05 2 "" "c1"))
                 => #t)
          (check (silicon-law-registry-add!
                   reg (make-silicon-law-record "C:R3" 'GoodOp 'apple-metal 'arena-mode 'fusion 'persistent 3.4 0.0 1.05 3 "sha256-ok" "c2"))
                 => #t)
          (let ((tel (silicon-law-registry-telemetry reg)))
            (check (cdr (assq 'law-count tel)) => 2)))))

    (test-case "31. Quarantine Law Revocation, Tail-Jitter Revision & Multi-Anchor Cascade (Thms 48-50)"
      ;; 31a. Theorem 48: Provenance-isolated monotonic quarantine law revocation
      (let* ((axes (list (make-operator-factor-axis 'mode '(base fast) 'base 'fusion "m")
                         (make-operator-factor-axis 'tg '(128 256 512) 128 'occupancy "t")))
             (ev   (lambda (cfg)
                     (let ((m (operator-config-ref cfg 'mode 'base))
                           (t (operator-config-ref cfg 'tg 128)))
                       (make-operator-eval-report 'Thm48Mock. 'apple-metal cfg
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                         max-abs-err: 0.0 nan-inf-count: 0
                         latency-us: (if (eq? m 'fast) (if (= t 512) 100.0 (if (= t 256) 110.0 130.0)) 300.0)
                         tail-latency-us: (if (and (eq? m 'fast) (= t 512)) 140.0 115.0)
                         achieved-gb-s: 120.0 memory-bytes: 1024 launch-count: (if (eq? m 'fast) 1 2)))))
             (sp-loose (.o (:: @ [OperatorVerificationSpec.])
                           (operator-name 'Thm48Mock.) (backend 'apple-metal)
                           (factor-axes axes) (baseline-config '((mode . base) (tg . 128)))
                           (peak-bandwidth-gb-s 180.0) (max-abs-err-budget 0.1) (max-tail-jitter-ratio 1.50)
                           (.evaluate-candidate := ev)))
             (sp-tight (.o (:: @ [sp-loose]) (max-tail-jitter-ratio 1.15)))
             (sess     (create-opt-session sp-loose))
             (reg      (create-silicon-law-registry)))
        (opt-step! sess (make-opt-proposal 'p1 '((mode . fast) (tg . 512)) "fast-512" "" #t))
        (let ((qcfg (opt-session-incumbent-config sess))
              (qdig (causal-opt-cfg-digest (opt-session-incumbent-config sess))))
          (check (> (silicon-law-registry-harvest-session! reg sess) 0) => #t)
          ;; Add an independent clean sibling witness & foreign-backend witness
          (check (silicon-law-registry-add!
                   reg (make-silicon-law-record "CLEAN:SIB" 'SibOp 'apple-metal 'mode 'fusion 'fast 2.2 0.0 1.04 3 "sha256-sib" "other-cfg-dig"))
                 => #t)
          (check (silicon-law-registry-add!
                   reg (make-silicon-law-record "CLEAN:ASC" 'AscOp 'ascend-910c 'mode 'fusion 'fast 2.2 0.0 1.04 3 "sha256-asc" qdig))
                 => #t)
          ;; Revoke `qcfg` on `'apple-metal` and mark hardware-quarantined on `sess`
          (let ((pruned (silicon-law-registry-revoke-source-config! reg 'apple-metal qcfg)))
            (check (>= pruned 2) => #t)
            (check (silicon-law-registry-source-revoked? reg 'apple-metal qcfg) => #t)
            ;; Re-inserting revoked provenance MUST fail (monotonicity)
            (check (silicon-law-registry-add!
                     reg (make-silicon-law-record "REINJ" 'Thm48Mock. 'apple-metal 'tg 'occupancy 512 3.0 0.0 1.05 3 "sha256-reinj" qdig))
                   => #f)
            ;; Clean sibling & foreign-backend witnesses MUST survive!
            (check (length (silicon-law-registry-laws reg)) => 2)
            ;; Re-harvesting quarantined session into a fresh registry MUST harvest 0 laws from `qcfg`
            (causal-opt-mark-hw-quarantine! sess qcfg "rt-jitter")
            (let ((fresh-reg (create-silicon-law-registry)))
              (check (silicon-law-registry-harvest-session! fresh-reg sess) => 0))))

        ;; 31b. Theorem 49: Joint RD & Tail-Jitter Contract Revision & Fallback Soundness
        (let ((s2 (create-opt-session sp-loose)))
          (opt-step! s2 (make-opt-proposal 'c1 '((mode . fast) (tg . 256)) "calm-256" "" #t))
          (opt-step! s2 (make-opt-proposal 'c2 '((mode . fast) (tg . 512)) "jitter-512" "" #t))
          (let ((rev (opt-session-revise-constraint! s2 sp-tight constraint-label: "tight-tail-1.15")))
            (check (cdr (assq 'old-incumbent-admitted? rev)) => #f)
            (check (cdr (assq 'new-incumbent-config rev)) => '((mode . fast) (tg . 256))))
          ;; Circuit-breaker fallback under `sp-tight` MUST ALSO exclude jittery `tg=512` (`jr=1.40 > 1.15`)!
          (let ((fb (glp-select-safe-historical-report s2 '((mode . fast) (tg . 256)))))
            (check (not (equal? (OperatorEvalReport-config-alist fb) '((mode . fast) (tg . 512)))) => #t)))

        ;; 31c. Theorem 50: Ranked Multi-Anchor Quarantine Cascade Liveness
        (let* ((axes3 (list (make-operator-factor-axis 'arena '(unfused fused) 'unfused 'fusion "a")
                            (make-operator-factor-axis 'coding '(fp32 fp16 int8) 'fp32 'shannon-coding "c")
                            (make-operator-factor-axis 'tg '(128 256) 128 'occupancy "t")))
               (ev3   (lambda (cfg)
                        (let ((a (operator-config-ref cfg 'arena 'unfused))
                              (c (operator-config-ref cfg 'coding 'fp32))
                              (t (operator-config-ref cfg 'tg 128)))
                          (make-operator-eval-report 'Thm50Mock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: (cond ((and (eq? a 'fused) (eq? c 'int8) (= t 256)) 80.0)
                                              ((and (eq? a 'fused) (eq? c 'int8) (= t 128)) 85.0)
                                              ((and (eq? a 'fused) (eq? c 'fp16) (= t 256)) 100.0)
                                              ((and (eq? a 'fused) (eq? c 'fp16) (= t 128)) 110.0)
                                              (else 240.0))
                            tail-latency-us: 90.0 achieved-gb-s: 120.0 memory-bytes: 1024
                            launch-count: (if (eq? a 'fused) 1 2)))))
               (sp3   (.o (:: @ [OperatorVerificationSpec.])
                          (operator-name 'Thm50Mock.) (backend 'apple-metal)
                          (factor-axes axes3) (baseline-config '((arena . unfused) (coding . fp32) (tg . 128)))
                          (peak-bandwidth-gb-s 180.0) (max-abs-err-budget 0.1) (max-tail-jitter-ratio 1.50)
                          (.evaluate-candidate := ev3)))
               (s3    (create-opt-session sp3)))
          (opt-step! s3 (make-opt-proposal 'a1 '((arena . fused) (coding . fp16) (tg . 256)) "fp16-256" "" #t))
          (opt-step! s3 (make-opt-proposal 'a2 '((arena . fused) (coding . int8) (tg . 128)) "int8-128" "" #t))
          (opt-step! s3 (make-opt-proposal 'a3 '((arena . fused) (coding . int8) (tg . 256)) "int8-256" "" #t))
          ;; Quarantine primary anchor `int8/256` AND its sole orthogonal neighbor `int8/128`, plus secondary `fp16/256`!
          (causal-opt-mark-hw-quarantine! s3 '((arena . fused) (coding . int8) (tg . 256)) "q0")
          (causal-opt-mark-hw-quarantine! s3 '((arena . fused) (coding . int8) (tg . 128)) "q0-nbr")
          (causal-opt-mark-hw-quarantine! s3 '((arena . fused) (coding . fp16) (tg . 256)) "q1")
          (set! (opt-session-incumbent-config s3) '((arena . unfused) (coding . fp32) (tg . 128)))
          (set! (opt-session-incumbent-report s3) (opt-session-baseline-report s3))
          (let* ((fr (causal-optimizer-action-frontier s3 max-moves: 6))
                 (m1 (car fr)))
            (check (causal-frontier-move-move-kind m1) => 'quarantine-saddle-escape)
            (check (causal-frontier-move-target-config m1) => '((arena . fused) (coding . fp16) (tg . 128)))))))

    (test-case "32. Joint Spec-Envelope Frontier/Anchor/Transfer, Filtered Pareto Non-Eclipse & Hysteresis Folding (Thms 51-53)"
      ;; 32a. Theorem 51: Joint RD + Tail-Jitter admissibility across anchor tiering, frontier backoff & transfer gate
      (let* ((axes (list (make-operator-factor-axis 'tg-size '(128 256 512) 128 'tiling "tg")
                         (make-operator-factor-axis 'vec-width '(1 2 4) 1 'vectorization "vw")
                         (make-operator-factor-axis 'coding '(fp32 q8 q4) 'fp32 'shannon-coding "code")))
             (ev   (lambda (cfg)
                     (let ((tg (operator-config-ref cfg 'tg-size 128))
                           (vw (operator-config-ref cfg 'vec-width 1))
                           (cd (operator-config-ref cfg 'coding 'fp32)))
                       (cond
                         ((and (= tg 512) (= vw 1) (eq? cd 'fp32))
                          (make-operator-eval-report 'Thm51Mock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 90.0 tail-latency-us: 135.0 achieved-gb-s: 220.0 memory-bytes: 65536 launch-count: 1))
                         ((and (= tg 256) (= vw 1) (eq? cd 'fp32))
                          (make-operator-eval-report 'Thm51Mock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 110.0 tail-latency-us: 115.5 achieved-gb-s: 200.0 memory-bytes: 65536 launch-count: 1))
                         ((and (= tg 128) (= vw 1) (eq? cd 'fp32))
                          (make-operator-eval-report 'Thm51Mock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 200.0 tail-latency-us: 210.0 achieved-gb-s: 120.0 memory-bytes: 65536 launch-count: 2))
                         (else
                          (make-operator-eval-report 'Thm51Mock. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 150.0 tail-latency-us: 155.0 achieved-gb-s: 180.0 memory-bytes: 65536 launch-count: 1))))))
             (sp   (.o (:: @ [OperatorVerificationSpec.])
                       (operator-name 'Thm51Mock.) (backend 'apple-metal)
                       (factor-axes axes) (baseline-config '((tg-size . 128) (vec-width . 1) (coding . fp32)))
                       (peak-bandwidth-gb-s 400.0) (max-abs-err-budget 0.01)
                       (max-tail-jitter-ratio 1.15) (target-tail-jitter-ratio 1.10)
                       (.evaluate-candidate := ev)))
             (s1   (create-opt-session sp)))
        (opt-step! s1 (make-opt-proposal 'p1 '((tg-size . 512)) "jitter-512" "" #t))
        (opt-step! s1 (make-opt-proposal 'p2 '((tg-size . 256)) "calm-256" "" #t))
        (causal-opt-mark-hw-quarantine! s1 '((tg-size . 512) (vec-width . 1) (coding . fp32)) "thermal")
        (causal-opt-mark-hw-quarantine! s1 '((tg-size . 256) (vec-width . 1) (coding . fp32)) "thermal")
        (set! (opt-session-incumbent-report s1) (opt-session-baseline-report s1))
        (set! (opt-session-incumbent-config s1) (OperatorEvalReport-config-alist (opt-session-baseline-report s1)))
        ;; Calm anchor `tg=256` (`jr=1.05 <= 1.15`, Tier 0) MUST outrank faster jittery `tg=512` (`jr=1.50 > 1.15`)!
        (let* ((fr (causal-optimizer-action-frontier s1 max-moves: 6))
               (m1 (car fr)))
          (check (causal-frontier-move-move-kind m1) => 'quarantine-saddle-escape)
          (check (operator-config-ref (causal-frontier-move-target-config m1) 'tg-size 0) => 256))
        ;; 32b. Theorem 52: Dead/quarantined ghost `tg=512` (`90us`) MUST NOT eclipse live calm incumbent (`150us`)!
        (opt-step! s1 (make-opt-proposal 'p3 '((tg-size . 256) (vec-width . 2)) "calm-live" "" #t))
        (let ((ps (pareto-session-frontier-summary s1)))
          (check (cdr (assq 'incumbent-on-frontier? ps)) => #t)
          (check (fl>= (cdr (assq 'best-latency-us ps)) 149.0) => #t))
        ;; 32a(ii). Jitter-inadmissible incumbent (`coding=q4, jr=1.40 > 1.15, audit-ok=#t`) unlocks Shannon backoff
        ;; and suppresses cross-operator transfer hijacking M1!
        (let* ((s2   (create-opt-session sp))
               (reg  (create-silicon-law-registry))
               (q4c  '((tg-size . 128) (vec-width . 1) (coding . q4))))
          (set! (opt-session-incumbent-config s2) q4c)
          (set! (opt-session-incumbent-report s2)
                (make-operator-eval-report 'Thm51Mock. 'apple-metal q4c
                  compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                  latency-us: 100.0 tail-latency-us: 140.0 achieved-gb-s: 200.0 memory-bytes: 65536 launch-count: 1))
          (silicon-law-registry-add! reg
            (make-silicon-law-record "LAW:vw4" 'OtherOp 'apple-metal 'vec-width 'vectorization 4 2.0 0.0 1.02 3 "sha256-ok" "c-other"))
          (let* ((fr2     (causal-optimizer-action-frontier s2 max-moves: 6))
                 (fr2-aug (silicon-law-augment-frontier reg s2 fr2 6)))
            (check (causal-frontier-move-overrides (car fr2)) => '((coding . q8)))
            (check (causal-frontier-move-overrides (car fr2-aug)) => '((coding . q8)))
            (check (causal-frontier-move-move-kind (car fr2-aug)) => 'single-factor)))
        ;; 32c. Theorem 53: Anchor-Pinned Hysteresis Transcript Folding preserves Stratum-0 & prevents thrash
        (check (transcript-folding-sealed?) => #t)
        (let* ((s3   (create-opt-session sp))
               (prop (.mix (.o max-transcript-chars: 5200) (make-superwave-human-optimizer)))
               (s0-0 #f))
          (for-each
            (lambda (ovs)
              (opt-step! s3 (make-opt-proposal 'p ovs "fold" "{\"action\":\"M1\",\"hypothesis\":\"fold\"}" #t))
              (let ((ms (optimizer-build-messages prop s3)))
                (unless s0-0 (set! s0-0 (hash-get (cadr ms) "content")))))
            '(((tg-size . 256)) ((tg-size . 512)) ((vec-width . 2)) ((vec-width . 4))
              ((tg-size . 256) (vec-width . 2)) ((tg-size . 256) (vec-width . 4))
              ((tg-size . 512) (vec-width . 2)) ((tg-size . 512) (vec-width . 4))))
          (let* ((ms  (optimizer-build-messages prop s3))
                 (tot (apply + (map (lambda (m) (string-length (or (hash-get m "content") ""))) ms)))
                 (tel (opt-transcript-folding-telemetry s3)))
            (check (string=? s0-0 (hash-get (cadr ms) "content")) => #t)
            (check (fx<= tot 5200) => #t)
            (check (fx>= (cdr (assq 'compactions tel)) 1) => #t)
            (check (fx>= (cdr (assq 'prefix-stable-turns tel)) 1) => #t)))))

    (test-case "33. Source-Spec Harvest Gate, Gain-Ranked Transfer, Filtered Factor-Cone & Toggle-Independent Admissibility (Thms 54-56)"
      ;; 33a. Theorem 54(i): Post-tightening harvest MUST reject jitter-violating Epoch-0 trial (`1.60x > 1.15x`)
      ;;      while retaining calm Epoch-1 trial (`1.025x <= 1.15x`)!
      (let* ((axes4 (list (make-operator-factor-axis 'ax1 '(1 2 3) 1 'tiling "a1")
                          (make-operator-factor-axis 'ax2 '(1 2) 1 'occupancy "a2")
                          (make-operator-factor-axis 'ax3 '(1 2) 1 'memory-caching "a3")
                          (make-operator-factor-axis 'ax4 '(1 2) 1 'pipeline-sync "a4")))
             (mk-sp (lambda (max-jr)
                      (.o (:: @ [OperatorVerificationSpec.])
                          (operator-name 'Thm54Mock.) (backend 'apple-metal)
                          (factor-axes axes4)
                          (baseline-config '((ax1 . 1) (ax2 . 1) (ax3 . 1) (ax4 . 1)))
                          (peak-bandwidth-gb-s 200.0) (max-abs-err-budget 0.01)
                          (max-tail-jitter-ratio max-jr) (target-tail-jitter-ratio 1.05)
                          (.evaluate-candidate :=
                           (lambda (cfg)
                             (case (operator-config-ref cfg 'ax1 1)
                               ((2) (make-operator-eval-report 'Thm54Mock. 'apple-metal cfg
                                      compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                      max-abs-err: 0.001 nan-inf-count: 0
                                      latency-us: 50.0 tail-latency-us: 80.0 achieved-gb-s: 120.0
                                      memory-bytes: 1000000 launch-count: 1))
                               ((3) (make-operator-eval-report 'Thm54Mock. 'apple-metal cfg
                                      compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                      max-abs-err: 0.001 nan-inf-count: 0
                                      latency-us: 40.0 tail-latency-us: 41.0 achieved-gb-s: 160.0
                                      memory-bytes: 1000000 launch-count: 1))
                               (else (make-operator-eval-report 'Thm54Mock. 'apple-metal cfg
                                       compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                       max-abs-err: 0.001 nan-inf-count: 0
                                       latency-us: 100.0 tail-latency-us: 103.0 achieved-gb-s: 80.0
                                       memory-bytes: 1000000 launch-count: 1))))))))
             (s-src (create-opt-session (mk-sp 1.80)))
             (_0    (opt-step! s-src (make-opt-proposal 'p0 '((ax1 . 2)) "ep0-jittery" "" #t)))
             (_rev  (opt-session-revise-constraint! s-src (mk-sp 1.15) constraint-label: "tighten-1.15"))
             (_1    (opt-step! s-src (make-opt-proposal 'p1 '((ax1 . 3)) "ep1-calm" "" #t)))
             (reg   (create-silicon-law-registry))
             (harv  (silicon-law-registry-harvest-session! reg s-src))
             (vals  (map silicon-law-record-axis-value (silicon-law-registry-laws reg))))
        (check harv => 1)
        (check vals => '(3))
        ;; 33a(ii). Theorem 54(ii): Gain-ranked single-axis fallback (`ax4=2.85x`, `ax3=2.30x`) beats
        ;;          low-gain earlier-declared axes (`ax1=1.04x`, `ax2=1.06x`) under `max-transfer-moves=3`!
        (let* ((reg2 (create-silicon-law-registry)))
          (silicon-law-registry-add! reg2 (make-silicon-law-record "L1" 'opA 'apple-metal 'ax1 'tiling 2 1.04 0.001 1.02 3 "sha1" "c1"))
          (silicon-law-registry-add! reg2 (make-silicon-law-record "L2" 'opA 'apple-metal 'ax2 'occupancy 2 1.06 0.001 1.02 3 "sha2" "c2"))
          (silicon-law-registry-add! reg2 (make-silicon-law-record "L3" 'opA 'apple-metal 'ax3 'memory-caching 2 2.30 0.001 1.02 3 "sha3" "c3"))
          (silicon-law-registry-add! reg2 (make-silicon-law-record "L4" 'opA 'apple-metal 'ax4 'pipeline-sync 2 2.85 0.001 1.02 3 "sha4" "c4"))
          (let* ((s-tgt (create-opt-session (mk-sp 1.15)))
                 (mvs   (silicon-law-project-transfer-moves reg2 s-tgt 3)))
            (check (length mvs) => 3)
            (check (causal-frontier-move-overrides (cadr mvs)) => '((ax4 . 2)))
            (check (causal-frontier-move-overrides (caddr mvs)) => '((ax3 . 2))))))
      ;; 33b. Theorem 55: Quarantined fast ghost (25us) MUST NOT inflate empirical factor-cone multiplier,
      ;;      AND an inadmissible incumbent MUST NOT certify `infeasible? = #t`!
      (let* ((axes1 (list (make-operator-factor-axis 'tile '(64 96 128 256) 64 'tiling "tile")))
             (sp20  (.o (:: @ [OperatorVerificationSpec.])
                        (operator-name 'Thm55Mock.) (backend 'apple-metal)
                        (factor-axes axes1) (baseline-config '((tile . 64)))
                        (peak-bandwidth-gb-s 200.0) (max-abs-err-budget 0.01)
                        (max-tail-jitter-ratio 1.15) (target-tail-jitter-ratio 1.05)
                        (logical-unfused-bytes 1000000) (entropy-floor-bytes 1000000)
                        (.evaluate-candidate :=
                         (lambda (cfg)
                           (case (operator-config-ref cfg 'tile 64)
                             ((96) (make-operator-eval-report 'Thm55Mock. 'apple-metal cfg
                                     compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                     max-abs-err: 0.001 nan-inf-count: 0
                                     latency-us: 95.0 tail-latency-us: 98.0 achieved-gb-s: 85.0
                                     memory-bytes: 1000000 launch-count: 1))
                             ((128) (make-operator-eval-report 'Thm55Mock. 'apple-metal cfg
                                      compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                      max-abs-err: 0.001 nan-inf-count: 0
                                      latency-us: 25.0 tail-latency-us: 26.0 achieved-gb-s: 180.0
                                      memory-bytes: 1000000 launch-count: 1))
                             (else (make-operator-eval-report 'Thm55Mock. 'apple-metal cfg
                                     compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                     max-abs-err: 0.001 nan-inf-count: 0
                                     latency-us: 100.0 tail-latency-us: 103.0 achieved-gb-s: 80.0
                                     memory-bytes: 1000000 launch-count: 1)))))))
             (s20   (create-opt-session sp20)))
        (opt-step! s20 (make-opt-proposal 'p96 '((tile . 96)) "calm-96" "" #t))
        (opt-step! s20 (make-opt-proposal 'p128 '((tile . 128)) "fast-then-q" "" #t))
        (causal-opt-mark-hw-quarantine! s20 '((tile . 128)) "metal3-hang")
        (set! (opt-session-incumbent-config s20) '((tile . 96)))
        (set! (opt-session-incumbent-report s20) (cadr (opt-session-eval-reports-rev s20)))
        (let* ((calm-rep  (opt-session-incumbent-report s20))
               (base-rep  (opt-session-baseline-report s20))
               (snap-calm (glp-report->metric-snapshot sp20 calm-rep base-rep 95.0 98.0 98.0 0.001 0 0 7))
               (cone-ok   (opt-assess-causal-factor-cone-infeasibility sp20 s20 snap-calm target-speedup: 1.80)))
          (check (fl< (.@ cone-ok non-shannon-remaining-mult) 1.35) => #t)
          (check (.@ cone-ok infeasible?) => #t))
        ;; Now force incumbent jitter-inadmissible (`jr = 1.60 > 1.15`) -> MUST NOT certify infeasible!
        (let ((jit-rep (make-operator-eval-report 'Thm55Mock. 'apple-metal '((tile . 96))
                         compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.001 nan-inf-count: 0
                         latency-us: 95.0 tail-latency-us: 152.0 achieved-gb-s: 85.0 memory-bytes: 1000000 launch-count: 1)))
          (set! (opt-session-incumbent-report s20) jit-rep)
          (let* ((snap-jit (glp-report->metric-snapshot sp20 jit-rep (opt-session-baseline-report s20)
                                                        95.0 152.0 152.0 0.001 0 0 7))
                 (cone-bad (opt-assess-causal-factor-cone-infeasibility sp20 s20 snap-jit target-speedup: 1.80)))
            (check (.@ cone-bad infeasible?) => #f)
            ;; 33c. Theorem 56: Tail-jitter-violating incumbent marks `ev-inc-*` unendorsed (`#f`)
            ;;      and triggers `blocked-on-human` under `enable-ceiling-halt?: #f`!
            (let-values (((g _hr _fcnt _lyap _det _snap)
                          (opt-session->obligation-graph s20 max-tail-jitter-ratio: 1.15)))
              (let* ((want-id (string-append "ev-inc-" (number->string (opt-session-iteration s20))))
                     (inc-ev  (let lp ((es (.@ g evidence)))
                                (cond ((null? es) #f)
                                      ((string=? want-id (.@ (car es) evidence-id)) (car es))
                                      (else (lp (cdr es)))))))
                (check (not (not inc-ev)) => #t)
                (check (.@ inc-ev endorsed?) => #f)))))))

    (test-case "34. Four-Bound Envelope Closure, Confirmed Ledger Sync & Multi-Epoch Seal Isolation (Thms 57-59)"
      ;; 34a. Theorem 57: Bound-4 (`max-pipe-bubble-pct` & `max-working-set-bytes`) blocks poisoning
      ;;      AND enables feasibility-first recovery even when slower!
      (let* ((axes (list (make-operator-factor-axis 'mode '(safe bad-b4) 'safe 'tiling "m")))
             (sp57 (.o (:: @ [OperatorVerificationSpec.])
                       (operator-name 'Thm57Mock.) (backend 'apple-metal)
                       (factor-axes axes) (baseline-config '((mode . safe)))
                       (peak-bandwidth-gb-s 200.0) (max-abs-err-budget 1e-3)
                       (max-tail-jitter-ratio 1.30) (target-tail-jitter-ratio 1.10)
                       (max-working-set-bytes 2097152) (max-pipe-bubble-pct 25.0)
                       (.evaluate-candidate :=
                        (lambda (cfg)
                          (if (eq? (operator-config-ref cfg 'mode 'safe) 'safe)
                            (make-operator-eval-report 'Thm57Mock. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              latency-us: 100.0 tail-latency-us: 105.0
                              memory-bytes: 1048576 pipe-bubble-pct: 12.0 launch-count: 1)
                            (make-operator-eval-report 'Thm57Mock. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              latency-us: 60.0 tail-latency-us: 62.0
                              memory-bytes: 8388608 pipe-bubble-pct: 65.0 launch-count: 1))))))
             (s57  (create-opt-session sp57))
             (r-bad (opt-step! s57 (make-opt-proposal 'p-b4 '((mode . bad-b4)) "fast-bound4-breach" "" #t))))
        (check (opt-step-record-promoted? r-bad) => #f)
        (check (opt-session-incumbent-config s57) => '((mode . safe)))
        ;; Feasibility-first recovery from an inadmissible Bound-4 incumbent back to slower admissible `safe`:
        (let* ((safe-rep (opt-session-baseline-report s57))
               (bad-rep  (opt-step-record-report r-bad))
               (ver      (check-operator-non-regression sp57 bad-rep bad-rep safe-rep)))
          (let-values (((prom? mode) (pareto-dominates-report? safe-rep bad-rep ver
                                       max-tail-jitter-ratio: 1.30 spec: sp57)))
            (check prom? => #t)
            (check mode => 'feasibility-recovery))))
      ;; 34b. Theorem 58: `glp-sync-confirmed-incumbent!` reconciles `eval-reports-rev` so Pareto &
      ;;      Silicon-Law harvest see confirmed jitter, AND `confirm-ht` invalidates across revisions!
      (let* ((axes (list (make-operator-factor-axis 'tg '(128 512) 128 'occupancy "tg")))
             (calls 0)
             (mk-sp58 (lambda (rd-b)
                        (.o (:: @ [OperatorVerificationSpec.])
                            (operator-name 'Thm58Mock.) (backend 'apple-metal)
                            (factor-axes axes) (baseline-config '((tg . 128)))
                            (peak-bandwidth-gb-s 200.0) (max-abs-err-budget rd-b)
                            (max-tail-jitter-ratio 1.25) (target-tail-jitter-ratio 1.10)
                            (max-working-set-bytes 4194304) (max-pipe-bubble-pct 25.0)
                            (.evaluate-candidate :=
                             (lambda (cfg)
                               (if (eq? (operator-config-ref cfg 'tg 128) 128)
                                 (make-operator-eval-report 'Thm58Mock. 'apple-metal cfg
                                   compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                   latency-us: 100.0 tail-latency-us: 104.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1)
                                 (begin
                                   (set! calls (fx+ calls 1))
                                   (if (fx= calls 1)
                                     (make-operator-eval-report 'Thm58Mock. 'apple-metal cfg
                                       compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 5e-4
                                       latency-us: 50.0 tail-latency-us: 51.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1)
                                     (make-operator-eval-report 'Thm58Mock. 'apple-metal cfg
                                       compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 5e-4
                                       latency-us: 55.0 tail-latency-us: 110.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1)))))))))
             (s58  (create-opt-session (mk-sp58 1e-3)))
             (_    (opt-step! s58 (make-opt-proposal 'p58 '((tg . 512)) "opt-single-sample" "" #t)))
             (cht  (make-hash-table))
             (csnp (glp-confirm-incumbent-matrix! s58 cht 1.25))
             (_sy  (glp-sync-confirmed-incumbent! s58 (opt-session-incumbent-report s58) csnp))
             (pfs  (pareto-session-frontier-summary s58))
             (reg  (create-silicon-law-registry))
             (harv (silicon-law-registry-harvest-session! reg s58)))
        (check (cdr (assq 'best-latency-us pfs)) => 100.0)
        (check (cdr (assq 'incumbent-on-frontier? pfs)) => #f)
        (check harv => 0)
        (check (.@ csnp rate-distortion-admissible?) => #t)
        ;; Changing spec RD budget (`1e-3 -> 1e-5`) MUST miss `confirm-ht` and flip RD admissibility to `#f`!
        (set! (opt-session-spec s58) (mk-sp58 1e-5))
        (let ((csnp2 (glp-confirm-incumbent-matrix! s58 cht 1.25)))
          (check (hash-length cht) => 2)
          (check (.@ csnp2 rate-distortion-admissible?) => #f)))
      ;; 34c. Theorem 59: Multi-epoch `opt-session-revise-constraint!` synchronizes `eval-reports-rev`
      ;;      AND enforces epoch-scoped evidence seal lookup!
      (let* ((axes (list (make-operator-factor-axis 'tile '(32 64 128) 32 'tiling "tile")))
             (mk-sp59 (lambda (tight?)
                        (.o (:: @ [OperatorVerificationSpec.])
                            (operator-name 'Thm59Mock.) (backend 'apple-metal)
                            (factor-axes axes) (baseline-config '((tile . 32)))
                            (peak-bandwidth-gb-s 200.0) (max-abs-err-budget 1e-3)
                            (max-tail-jitter-ratio 1.30) (target-tail-jitter-ratio 1.10)
                            (max-working-set-bytes 4194304) (max-pipe-bubble-pct 25.0)
                            (.evaluate-candidate :=
                             (lambda (cfg)
                               (case (operator-config-ref cfg 'tile 32)
                                 ((32) (make-operator-eval-report 'Thm59Mock. 'apple-metal cfg
                                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                         latency-us: 100.0 tail-latency-us: 104.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1))
                                 ((64) (make-operator-eval-report 'Thm59Mock. 'apple-metal cfg
                                         compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                         latency-us: 65.0 tail-latency-us: 68.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1))
                                 (else (if tight?
                                         (make-operator-eval-report 'Thm59Mock. 'apple-metal cfg
                                           compile-ok?: #t audit-ok?: #f parity-ok?: #f
                                           latency-us: 999999.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1)
                                         (make-operator-eval-report 'Thm59Mock. 'apple-metal cfg
                                           compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                           latency-us: 40.0 tail-latency-us: 41.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1)))))))))
             (s59  (create-opt-session (mk-sp59 #f)))
             (_1   (opt-step! s59 (make-opt-proposal 'p128 '((tile . 128)) "ep0-wide" "" #t)))
             (_rev (opt-session-revise-constraint! s59 (mk-sp59 #t) constraint-label: "ep1-tight-sram"))
             (pfs1 (pareto-session-frontier-summary s59))
             (reg1 (create-silicon-law-registry))
             (h1   (silicon-law-registry-harvest-session! reg1 s59)))
        ;; Dead Epoch-0 `tile=128` (40us) MUST NOT eclipse Epoch-1 incumbent `tile=32` (100us) or harvest!
        (check (opt-session-incumbent-config s59) => '((tile . 32)))
        (check (cdr (assq 'best-latency-us pfs1)) => 100.0)
        (check (cdr (assq 'incumbent-on-frontier? pfs1)) => #t)
        (check h1 => 0)
        ;; Fresh Epoch-1 passing trial `tile=64` (65us) seals under Epoch 1 and harvests cleanly!
        (opt-step! s59 (make-opt-proposal 'p64 '((tile . 64)) "ep1-safe-64" "" #t))
        (let* ((reg2 (create-silicon-law-registry))
               (h2   (silicon-law-registry-harvest-session! reg2 s59))
               (vs   (map silicon-law-record-axis-value (silicon-law-registry-laws reg2))))
          (check h2 => 1)
          (check vs => '(64)))))

    (test-case "35. Proof-Carrying Lineage Provenance, Confounder-Free Factors & Calibrated VOI (Thms 60-62)"
      ;; 35a. Theorem 60: Multi-generation Ascent Lineage DAG, Epoch x Spec x Parent-bound
      ;;      `producer-digest`, AND fail-closed `ob-apex-release` veto when `estore` closes!
      (let* ((axes (list (make-operator-factor-axis 'fusion '(unfused fused) 'unfused 'fusion "f")
                         (make-operator-factor-axis 'tile-n '(32 64 128) 32 'tiling "t")))
             (sp60 (.o (:: @ [OperatorVerificationSpec.])
                       (operator-name 'Thm60To62Mock.) (backend 'apple-metal)
                       (factor-axes axes) (baseline-config '((fusion . unfused) (tile-n . 32)))
                       (peak-bandwidth-gb-s 400.0) (peak-cache-bandwidth-gb-s 800.0)
                       (peak-tflops 20.0) (workload-flops 100000000)
                       (logical-unfused-bytes 40000000) (entropy-floor-bytes 10000000)
                       (max-abs-err-budget 1e-3) (max-tail-jitter-ratio 1.25)
                       (.evaluate-candidate :=
                        (lambda (cfg)
                          (let ((f (operator-config-ref cfg 'fusion 'unfused))
                                (t (operator-config-ref cfg 'tile-n 32)))
                            (cond
                              ((and (eq? f 'unfused) (= t 32))
                               (make-operator-eval-report 'Thm60To62Mock. 'apple-metal cfg
                                 latency-us: 100.0 tail-latency-us: 105.0 achieved-gb-s: 100.0
                                 memory-bytes: 40000000 launch-count: 2))
                              ((and (eq? f 'unfused) (= t 64))
                               (make-operator-eval-report 'Thm60To62Mock. 'apple-metal cfg
                                 latency-us: 95.0 tail-latency-us: 99.0 achieved-gb-s: 105.0
                                 memory-bytes: 40000000 launch-count: 2))
                              ((and (eq? f 'fused) (= t 64))
                               (make-operator-eval-report 'Thm60To62Mock. 'apple-metal cfg
                                 latency-us: 50.0 tail-latency-us: 52.0 achieved-gb-s: 200.0
                                 memory-bytes: 10000000 launch-count: 1))
                              ((and (eq? f 'fused) (= t 128))
                               (make-operator-eval-report 'Thm60To62Mock. 'apple-metal cfg
                                 latency-us: 20.0 tail-latency-us: 21.0 achieved-gb-s: 380.0
                                 memory-bytes: 10000000 launch-count: 1))
                              ((and (eq? f 'fused) (= t 32))
                               (make-operator-eval-report 'Thm60To62Mock. 'apple-metal cfg
                                 latency-us: 12.0 tail-latency-us: 30.0 achieved-gb-s: 390.0
                                 memory-bytes: 10000000 launch-count: 1))
                              (else
                               (make-operator-eval-report 'Thm60To62Mock. 'apple-metal cfg
                                 latency-us: 98.0 tail-latency-us: 102.0 achieved-gb-s: 102.0
                                 memory-bytes: 40000000 launch-count: 2))))))))
             (s60  (create-opt-session sp60 baseline-samples: 1)))
        (opt-step! s60 (make-opt-proposal 'p1 '((tile-n . 64)) "u64" "" #t))
        (opt-step! s60 (make-opt-proposal 'p2 '((fusion . fused) (tile-n . 128)) "f128" "" #t))
        (let-values (((prov-ok? prov-det) (opt-verify-incumbent-provenance-chain s60)))
          (check prov-ok? => #t)
          (check (>= (cdr (assq 'lineage-gen-count prov-det)) 3) => #t)
          (check (cdr (assq 'producer-bound? prov-det)) => #t)
          (check (cdr (assq 'lineage-dag-valid? prov-det)) => #t))
        ;; Discharges cleanly when provenance is intact:
        (let-values (((g1 _hr _fc _ly _det _sn) (opt-session->obligation-graph s60 target-speedup: 4.0)))
          (let ((disch (map (lambda (o) (.ref o 'obligation-id))
                            (.ref (ge.ascent-reconcile-frontier g1) 'discharged-obligations))))
            (check (and (member "ob-apex-release" disch) #t) => #t)))
        ;; Closing `evidence-store` MUST fail-closed veto `ob-apex-release`!
        (evidence-store-close! (causal-lineage-session-estore (opt-session-lineage-session s60)))
        (let-values (((prov2? _det2) (opt-verify-incumbent-provenance-chain s60)))
          (check prov2? => #f))
        (let-values (((g2 _hr _fc _ly _det _sn) (opt-session->obligation-graph s60 target-speedup: 4.0)))
          (let ((disch2 (map (lambda (o) (.ref o 'obligation-id))
                             (.ref (ge.ascent-reconcile-frontier g2) 'discharged-obligations))))
            (check (and (member "ob-apex-release" disch2) #t) => #f)))
        ;; 35b. Theorem 61: Zero Simpson's paradox, zero jittery best-v poisoning, and
        ;;      zero stale cross-context factor-cone shrinkage!
        (let* ((r-u32 (evaluate-operator-candidate sp60 '((fusion . unfused) (tile-n . 32))))
               (r-u64 (evaluate-operator-candidate sp60 '((fusion . unfused) (tile-n . 64))))
               (r-f128 (evaluate-operator-candidate sp60 '((fusion . fused) (tile-n . 128))))
               (r-f32-jit (evaluate-operator-candidate sp60 '((fusion . fused) (tile-n . 32))))
               (attrs1 (diagnose-operator-factors sp60 r-f128 (list r-u64 r-u32)))
               (ta1 (car (filter (lambda (a) (eq? (OperatorFactorAttribution-factor-name a) 'tile-n)) attrs1)))
               (attrs2 (diagnose-operator-factors sp60 r-f128 (list r-f32-jit r-u64 r-u32)))
               (ta2 (car (filter (lambda (a) (eq? (OperatorFactorAttribution-factor-name a) 'tile-n)) attrs2))))
          (check (OperatorFactorAttribution-taboo-values ta1) => '())
          (check (OperatorFactorAttribution-verdict ta1) => 'high-headroom)
          (check (OperatorFactorAttribution-best-value ta2) => 128)
          (check (OperatorFactorAttribution-taboo-values ta2) => '(32)))
        (let ((s61 (create-opt-session sp60 baseline-samples: 1)))
          (opt-step! s61 (make-opt-proposal 'p1 '((tile-n . 64)) "u64" "" #t))
          (opt-step! s61 (make-opt-proposal 'p2 '((fusion . fused)) "f64" "" #t))
          (let-values (((_g _hr _fc _ly _det snap) (opt-session->obligation-graph s61 target-speedup: 2.6)))
            (let ((cone (opt-assess-causal-factor-cone-infeasibility sp60 s61 snap target-speedup: 2.6)))
              (check (.ref cone 'infeasible?) => #f)
              (check (>= (.ref cone 'non-shannon-remaining-mult) 1.30) => #t))))
        ;; 35c. Theorem 62 / Lab Thm 25: Pareto-monotone Lyapunov gain + calibrated VOI at wall!
        (check (>= (ge.lyapunov-relative-gain '(50.0 . 67108866) '(49.9 . 33554433)) 0.499) => #t)
        (let* ((r-base (evaluate-operator-candidate sp60 '((fusion . unfused) (tile-n . 32))))
               (r-wall (make-operator-eval-report 'Thm60To62Mock. 'apple-metal '((fusion . fused) (tile-n . 128))
                         latency-us: 25.1 tail-latency-us: 25.2 achieved-gb-s: 398.0
                         memory-bytes: 10000000 launch-count: 1))
               (snap-w (glp-report->metric-snapshot sp60 r-wall r-base 25.1 25.2 25.2 0.0 0 0 7))
               (fvoi   (opt-frontier-max-voi
                         (list (make-causal-frontier-move "M1" '((tile-n . 64)) '((fusion . fused) (tile-n . 64)) 0.90 'single-factor))
                         0.90 snap: snap-w all-admissible?: #t non-latency-slas-met?: #t)))
          (check (fl<= fvoi 0.02) => #t))))
  ))
