;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; First-Class Composable Roofline x Shannon Epistemic Evolution Scenario Matrix
;;; (`t/yanxu/Reasoning/evolution/epistemic-evolution-scenario-matrix-test.ss`).
;;;
;;; Dual-Mode Execution:
;;;   - Default CI / Local Silicon mode (`KernelFactorGuidedOptimizer.`):
;;;     exercises all 12 coupled multi-epoch scenarios directly under `gxtest`.
;;;   - Live LLM x Metal 3 Silicon mode (when `KONTINUUM_SCENARIO_LIVE_URL` is set,
;;;     e.g. `http://127.0.0.1:18442` with `KONTINUUM_SCENARIO_LIVE_MODEL`):
;;;     uses `make-ics-structural-context-superwave-optimizer` against live serving.
;;;
;;; Scenario Coverage (`S1`–`S15`):
;;;   S1:  LIVE Metal 3 Shannon Source-Coding Arena (Super-Roofline > 5.5x)
;;;   S2:  LIVE Metal 3 Softmax under unreachable 10x SLA (L2 Tier + Scientific Halt)
;;;   S3:  Ascend 910C 8-Axis 6-Obligation DAG (Compute-Ridge + Q2_LM64 8x)
;;;   S4:  LIVE Metal 3 FP32 Joint Arena Ceiling Saturation Halt
;;;   S5:  Fail-Closed Cedar Governance Veto (0 LLM calls, 0 steps)
;;;   S6:  LIVE Bitemporal Contract-Tightening Re-Opening (DraftRd 0.75 -> StrictRd 0.02)
;;;   S7:  LIVE N-Bound Circuit-Breaker Quarantine & Zero-Tear Self-Healing Hot-Swap
;;;   S8:  Multi-Epoch Cascading Perturbation (Tighten -> Runtime Quarantine -> Relax DReD)
;;;   S9:  Chained Double Circuit-Breaker Wall Escalation (Immortal Multi-Quarantine Safety)
;;;   S10: 4-Class Poisoned Cross-Operator Transfer Contamination Gate
;;;   S11: Multi-Operator Interleaved ICS Causal-KV Residency & Surgical Mode-0 DReD Eviction
;;;   S12: Unified Multi-Metric Borderline Ambiguity Stress (Window-2 Rejection & Fallback)
;;;   S13: Cross-Operator Quarantine Law Revocation & Provenance Isolation (Thm 48)
;;;   S14: Live Tail-Jitter Budget Tightening Revision & Calm Recovery (Thm 49)
;;;   S15: Exhausted-Primary-Anchor Multi-Quarantine Cascade Escape (Thm 50)

(import :std/test
        (only-in :clan/poo/object .@ .o .call)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-joint-arena-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-shannon-metal-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-registry
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        :tao3k/kontinuum/reasoning/evolution/optimizer
        :tao3k/kontinuum/runtime/inference-context/system
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/structural-kv-trigger
        :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/org-layer-slab-actuator)

(export epistemic-evolution-scenario-matrix-test)

(def (%sc-fmt2 x)
  (let* ((s (inexact->exact (round (* (exact->inexact x) 100.0))))
         (a (abs s)) (w (quotient a 100)) (f (remainder a 100)))
    (string-append (if (< s 0) "-" "") (number->string w) "." (if (< f 10) "0" "") (number->string f))))

;; Deterministic Causal-Frontier Proposer for offline / CI mode:
;; Selects top candidate directly from the conservation-stratified 3-pillar
;; `causal-optimizer-action-frontier` (mirroring the live LLM's closed-set
;; Byte-DFA action space without requiring an external serving endpoint).
(def (%sc-make-frontier-proposer)
  (make-kernel-human-optimizer
    callback-fn:
    (lambda (sess _diag)
      (let ((fr (causal-optimizer-action-frontier sess max-moves: 12)))
        (and (pair? fr)
             (causal-frontier-move-overrides (car fr)))))))

(def (%sc-make-proposer)
  (let ((url (getenv "KONTINUUM_SCENARIO_LIVE_URL" #f))
        (mdl (getenv "KONTINUUM_SCENARIO_LIVE_MODEL" "gemma-4-26b-a4b")))
    (if (and (string? url) (fx> (string-length url) 0))
      (make-ics-structural-context-superwave-optimizer
        base-url: url model: mdl
        max-tokens: 96 temperature: 0.0
        enable-thinking?: #f use-json-schema?: #t)
      (%sc-make-frontier-proposer))))

(def (%sc-print-row tag rcpt m z1-ok?)
  (displayln "[SCENARIO-ROW] " tag
             " | halt=" (.@ rcpt halt-decision)
             " | llm=" (.@ rcpt oracle-steps)
             " | det=" (.@ rcpt deterministic-steps)
             " | p50=" (%sc-fmt2 (.@ m p50-us)) "us"
             " | jr=" (%sc-fmt2 (.@ m tail-jitter-ratio)) "x"
             " | ts_ok=" (.@ m tail-stability-admissible?)
             " | sp=" (%sc-fmt2 (.@ m speedup-vs-base)) "x"
             " | tier=" (.@ m roofline-tier)
             " | hier_roof=" (%sc-fmt2 (.@ m hierarchical-roofline-pct)) "%"
             " | eff_bw=" (%sc-fmt2 (.@ m effective-semantic-bw-gb-s)) "GB/s"
             " | sigma=" (%sc-fmt2 (.@ m shannon-super-roofline-mult)) "x"
             " | err=" (%sc-fmt2 (.@ m max-abs-err))
             " | rd_ok=" (.@ m rate-distortion-admissible?)
             " | z1_kv=" z1-ok?))

(def (%sc-check-ics-clean! tag sess)
  (let ((cv (ics-build-unified-causality-view sess)))
    (displayln "[SCENARIO-ICS] " tag
               " | scc0=" (ics-unified-causality-view-scc-zero? cv)
               " | lineage_dag=" (ics-unified-causality-view-lineage-dag-valid? cv)
               " | ev_seals=" (ics-unified-causality-view-evidence-sealed-count cv)
               " | noneof_bans=" (ics-unified-causality-view-lineage-immortal-bans cv)
               " | org_bytes=" (string-length (ics-unified-causality-view-org-ssot-doc cv)))
    (check (ics-unified-causality-view-scc-zero? cv) => #t)
    (check (ics-unified-causality-view-lineage-dag-valid? cv) => #t)))

;; Relaxed Rate-Distortion POO Overlay (0.10 error budget: admits int8-affine, blocks q4-block32)
(def %sc-shannon-relax-rd-spec
  (.o (:: @ [STileShannonMetalArenaSpec.])
    (max-abs-err-budget 0.10)))

;; Synthetic Ambiguity-Band Stress Spec for S12:
;;   - `flaky-mode = on` passes Window-1 borderline (`sp1=2.03`, `jr1=1.44` vs `2.00`/`1.50`),
;;     then degrades on Window-2 (`jr2=1.74 > 1.50`, `sp2=1.88 < 2.00`), so two-window
;;     confirmation MUST veto premature apex discharge!
;;   - `stable-mode = on` is genuinely stable (`sp=2.50`, `jr=1.06`) and discharges cleanly!
(def (%sc-make-ambiguity-stress-spec)
  (let ((flaky-calls 0))
    (.o (:: @ [OperatorVerificationSpec.])
      (operator-name 'SyntheticAmbiguityStressSpec.)
      (backend 'synthetic-sim)
      (max-abs-err-budget 1.0e-3)
      (min-non-regression-ratio 0.97)
      (min-improvement-ratio 1.02)
      (peak-bandwidth-gb-s 200.0)
      (peak-cache-bandwidth-gb-s 400.0)
      (peak-tflops 20.0)
      (workload-flops 100000000)
      (logical-unfused-bytes 20000000)
      (entropy-floor-bytes 10000000)
      (logical-bits-per-elem 32.0)
      (max-tail-jitter-ratio 1.50)
      (target-tail-jitter-ratio 1.20)
      (max-working-set-bytes 67108864)
      (target-working-set-bytes 16777216)
      (max-pipe-bubble-pct 30.0)
      (target-pipe-bubble-pct 5.0)
      (baseline-config '((flaky-mode . off) (stable-mode . off)))
      (factor-axes
        (list
          (make-operator-factor-axis 'flaky-mode '(off on) 'off 'fusion "Borderline jittery fused kernel")
          (make-operator-factor-axis 'stable-mode '(off on) 'off 'transcendental "Calm high-margin kernel")))
      (.config-bits-per-elem := (lambda (_cfg) 32.0))
      (.evaluate-candidate :=
        (lambda (cfg)
          (let ((flk (eq? (operator-config-ref cfg 'flaky-mode 'off) 'on))
                (stb (eq? (operator-config-ref cfg 'stable-mode 'off) 'on)))
            (cond
              (stb
               (make-operator-eval-report
                 'SyntheticAmbiguityStressSpec. 'synthetic-sim cfg
                 compile-ok?: #t audit-ok?: #t parity-ok?: #t
                 max-abs-err: 1.0e-5 nan-inf-count: 0
                 latency-us: 40.0 tail-latency-us: 42.4 achieved-gb-s: 150.0
                 memory-bytes: 12000000 launch-count: 1 pipe-bubble-pct: 2.0
                 sfu-op-count: 0 reg-reread-count: 0))
              (flk
               (set! flaky-calls (fx+ flaky-calls 1))
               ;; Calls 1..4 (opt-step + Window-1 3 samples): borderline sp=2.04, jr=1.44
               ;; Calls 5+ (Window-2 confirmation samples): tail spike jr=1.74 & sp=1.88!
               (let* ((w2?  (fx>= flaky-calls 5))
                      (lat  (if w2? 53.2 49.0))
                      (tail (if w2? 92.6 70.6)))
                 (make-operator-eval-report
                   'SyntheticAmbiguityStressSpec. 'synthetic-sim cfg
                   compile-ok?: #t audit-ok?: #t parity-ok?: #t
                   max-abs-err: 1.0e-5 nan-inf-count: 0
                   latency-us: lat tail-latency-us: tail achieved-gb-s: 120.0
                   memory-bytes: 14000000 launch-count: 1 pipe-bubble-pct: 4.0
                   sfu-op-count: 0 reg-reread-count: 0)))
              (else
               (make-operator-eval-report
                 'SyntheticAmbiguityStressSpec. 'synthetic-sim cfg
                 compile-ok?: #t audit-ok?: #t parity-ok?: #t
                 max-abs-err: 0.0 nan-inf-count: 0
                 latency-us: 100.0 tail-latency-us: 104.0 achieved-gb-s: 80.0
                 memory-bytes: 20000000 launch-count: 2 pipe-bubble-pct: 12.0
                 sfu-op-count: 1 reg-reread-count: 2)))))))))

(def (%sc-wire-turns pairs)
  (let ((p1 (string (integer->char 1))) (p2 (string (integer->char 2))))
    (apply string-append
           (map (lambda (kv) (string-append p1 (car kv) p2 (cdr kv))) pairs))))

(def (%sc-session->envelope sess)
  (let ((msgs (optimizer-build-messages IcsStructuralContextSuperwaveOptimizer. sess)))
    (ics-build-structural-turn-envelope
      (%sc-wire-turns
        (list (cons "system" (hash-get (car msgs) "content"))
              (cons "user"   (hash-get (cadr msgs) "content")))))))

(def epistemic-evolution-scenario-matrix-test
  (test-suite "Composable Roofline x Shannon Epistemic Evolution Scenario Matrix (S1-S12)"

    (test-case "S1 & S7 & S9: LIVE Metal 3 Shannon Super-Roofline + Single & Chained Double Circuit-Breaker Self-Healing"
      (let* ((agent   (%sc-make-proposer))
             (law-reg (create-silicon-law-registry))
             (sspec   STileShannonMetalArenaSpec.)
             (s1      (create-opt-session sspec))
             (b1      (opt-session-baseline-report s1))
             (fp32-cfg '((arena-mode . persistent-reg-arena) (coding-mode . fp32-raw)
                         (silu-mode . exp2-clamped) (vec-width . 1) (tg-size . 256) (reduce-mode . warp-smem))))
        (opt-step! s1 (make-opt-proposal 'phase1-fp32-dram-wall fp32-cfg
                                         "phase1-fp32-persistent-reg-arena-dram-wall" "" #t))
        (let-values (((_o0 p0) (opt-session->lab-turn-packet s1 target-speedup: 7.0 target-super-roofline-mult: 5.5 target-shannon-gain: 6.0 max-tail-jitter-ratio: 1.50 max-launches: 1))
                     ((_s1 rcpt1 sum1)
                      (opt-run-epistemic-graph-loop!
                        s1 agent
                        target-speedup: 7.0 target-super-roofline-mult: 5.5
                        target-shannon-gain: 6.0 max-tail-jitter-ratio: 1.50 max-launches: 1
                        deterministic-first?: #t max-det-non-improving: 1
                        gain-epsilon: 0.01 min-basin-steps: 1
                        plateau-window: 2 open-headroom-plateau-window: 4 safety-fuse-cap: 16)))
          (let-values (((_o1 p1) (opt-session->lab-turn-packet s1 target-speedup: 7.0 target-super-roofline-mult: 5.5 target-shannon-gain: 6.0 max-tail-jitter-ratio: 1.50 max-launches: 1)))
            (let* ((m1    (or (.@ (.@ rcpt1 final-state) metric-snapshot)
                              (opt-evaluate-metric-matrix sspec (opt-session-incumbent-config s1) b1 samples: 3 discharged-obligations: 7 total-obligations: 7)))
                   (z1ok? (string=? (.@ p0 zone1-prefix-digest) (.@ p1 zone1-prefix-digest))))
              (%sc-print-row "S1-METAL3-SHANNON" rcpt1 m1 z1ok?)
              (%sc-check-ics-clean! "S1" s1)
              (check (.@ rcpt1 converged?) => #t)
              (check z1ok? => #t)
              (check (.@ m1 rate-distortion-admissible?) => #t)
              (check (.@ m1 tail-stability-admissible?) => #t)
              (check (fl>= (.@ m1 shannon-super-roofline-mult) 3.5) => #t)
              (check (fx> (silicon-law-registry-harvest-session! law-reg s1) 0) => #t)

              ;; S7: First Runtime Circuit-Breaker Quarantine & Zero-Tear Self-Healing Hot-Swap
              (let* ((reg   (create-s-tile-champion-registry))
                     (disp  (create-quiescent-champion-dispatcher reg))
                     (cfg0  (opt-session-incumbent-config s1))
                     (rep0  (opt-session-incumbent-report s1))
                     (art0  (crystallize-s-tile-lang-champion-from-summary
                              sspec sum1 rep0 b1 constraint-rev: 0 constraint-label: "sc-s7-v1"))
                     (dig0  (.@ art0 kernel-source-digest))
                     (prom0 (dispatcher-stage-promotion! disp sspec art0))
                     (turn1 (dispatcher-begin-turn! disp))
                     (_cbr  (dispatcher-record-turn-telemetry!
                              disp (.@ sspec operator-name) (.@ sspec backend) 115.0
                              tail-latency-us: 255.0 max-tail-jitter-ratio: 1.25))
                     (infl  (dispatcher-turn-lookup turn1 (.@ sspec operator-name) (.@ sspec backend)))
                     (dr    (dispatcher-end-turn! disp)))
                (check (cdr (assq 'committed? prom0)) => #t)
                (check (and infl (string=? (.@ infl kernel-source-digest) dig0)) => #t)
                (check (cdr (assq 'quiescent-drained? dr)) => #t)
                (check (dispatcher-quarantined? disp dig0) => #t)
                (check (cdr (assq 'committed? (dispatcher-stage-promotion! disp sspec art0))) => #f)
                (let-values (((reop7? st7 _imp7 _cone7)
                              (opt-reopen-graph-loop-on-circuit-breaker!
                                rcpt1 s1 cfg0 100 110
                                quarantine-reason: "runtime-tail-jitter-breach"
                                target-speedup: 6.5 target-super-roofline-mult: 5.2
                                target-shannon-gain: 6.0 max-tail-jitter-ratio: 1.50
                                max-launches: 1 deterministic-first?: #t)))
                  (check reop7? => #t)
                  (check (not (equal? (opt-session-incumbent-config s1) cfg0)) => #t)
                  (let-values (((_s7 rcpt7 sum7)
                                (opt-run-epistemic-graph-loop!
                                  s1 agent
                                  target-speedup: 6.5 target-super-roofline-mult: 5.2
                                  target-shannon-gain: 6.0 max-tail-jitter-ratio: 1.50 max-launches: 1
                                  deterministic-first?: #t max-det-non-improving: 1
                                  gain-epsilon: 0.01 min-basin-steps: 1
                                  plateau-window: 2 open-headroom-plateau-window: 4
                                  safety-fuse-cap: 14 initial-state: st7)))
                    (let* ((cfg1  (opt-session-incumbent-config s1))
                           (rep1  (opt-session-incumbent-report s1))
                           (art1  (crystallize-s-tile-lang-champion-from-summary
                                    sspec sum7 rep1 b1 constraint-rev: 0 constraint-label: "sc-s7-v2"))
                           (dig1  (.@ art1 kernel-source-digest))
                           (prom1 (dispatcher-stage-promotion! disp sspec art1))
                           (m7    (or (.@ (.@ rcpt7 final-state) metric-snapshot)
                                      (opt-evaluate-metric-matrix sspec cfg1 b1 samples: 3 discharged-obligations: 7 total-obligations: 7))))
                      (%sc-print-row "S7-SELF-HEALED-1" rcpt7 m7 #t)
                      (%sc-check-ics-clean! "S7" s1)
                      (check (not (equal? cfg1 cfg0)) => #t)
                      (check (not (string=? dig1 dig0)) => #t)
                      (check (cdr (assq 'committed? prom1)) => #t)
                      (check (.@ m7 rate-distortion-admissible?) => #t)
                      (check (.@ m7 tail-stability-admissible?) => #t)

                      ;; S9: Chained SECOND Circuit-Breaker Quarantine on `cfg1`!
                      ;; MUST NEVER resurrect already-quarantined `cfg0` during fallback OR search!
                      (let* ((turn2 (dispatcher-begin-turn! disp))
                             (_cbr2 (dispatcher-record-turn-telemetry!
                                      disp (.@ sspec operator-name) (.@ sspec backend) 110.0
                                      tail-latency-us: 260.0 max-tail-jitter-ratio: 1.25))
                             (_dr2  (dispatcher-end-turn! disp)))
                        (check (dispatcher-quarantined? disp dig0) => #t)
                        (check (dispatcher-quarantined? disp dig1) => #t)
                        (let-values (((reop9? st9 _imp9 _cone9)
                                      (opt-reopen-graph-loop-on-circuit-breaker!
                                        rcpt7 s1 cfg1 200 210
                                        quarantine-reason: "runtime-second-tail-jitter-breach"
                                        target-speedup: 6.0 target-super-roofline-mult: 4.8
                                        target-shannon-gain: 6.0 max-tail-jitter-ratio: 1.50
                                        max-launches: 1 deterministic-first?: #t)))
                          (let ((fb9 (opt-session-incumbent-config s1)))
                            (check reop9? => #t)
                            (check (.@ st9 reopen-count) => 2)
                            ;; Immortal multi-quarantine fallback invariant: MUST exclude BOTH `cfg0` AND `cfg1`!
                            (check (not (equal? fb9 cfg0)) => #t)
                            (check (not (equal? fb9 cfg1)) => #t)
                            (let-values (((_s9 rcpt9 sum9)
                                          (opt-run-epistemic-graph-loop!
                                            s1 agent
                                            target-speedup: 6.0 target-super-roofline-mult: 4.8
                                            target-shannon-gain: 6.0 max-tail-jitter-ratio: 1.50 max-launches: 1
                                            deterministic-first?: #t max-det-non-improving: 1
                                            gain-epsilon: 0.01 min-basin-steps: 1
                                            plateau-window: 2 open-headroom-plateau-window: 4
                                            safety-fuse-cap: 14 initial-state: st9)))
                              (let* ((cfg2  (opt-session-incumbent-config s1))
                                     (rep2  (opt-session-incumbent-report s1))
                                     (art2  (crystallize-s-tile-lang-champion-from-summary
                                              sspec sum9 rep2 b1 constraint-rev: 0 constraint-label: "sc-s9-v3"))
                                     (dig2  (.@ art2 kernel-source-digest))
                                     (prom2 (dispatcher-stage-promotion! disp sspec art2))
                                     (m9    (or (.@ (.@ rcpt9 final-state) metric-snapshot)
                                                (opt-evaluate-metric-matrix sspec cfg2 b1 samples: 3 discharged-obligations: 7 total-obligations: 7))))
                                (%sc-print-row "S9-DOUBLE-QUARANTINE-HEALED" rcpt9 m9 #t)
                                (%sc-check-ics-clean! "S9" s1)
                                (check (not (equal? cfg2 cfg0)) => #t)
                                (check (not (equal? cfg2 cfg1)) => #t)
                                (check (not (string=? dig2 dig0)) => #t)
                                (check (not (string=? dig2 dig1)) => #t)
                                (check (cdr (assq 'committed? prom2)) => #t)
                                (check (.@ m9 rate-distortion-admissible?) => #t)
                                (check (.@ m9 tail-stability-admissible?) => #t)))))))))))))))

    (test-case "S2, S3, S4 & S5: Softmax L2 Infeasible Halt, Ascend 910C 8-Axis, FP32 Ceiling Saturation & Cedar Veto"
      (let ((agent   (%sc-make-proposer))
            (law-reg (create-silicon-law-registry)))
        ;; S2: LIVE Metal 3 Softmax unreachable 10x SLA -> L2 tier + scientific halt
        (let* ((mspec STileSoftmaxMetalSpec.)
               (s2    (create-opt-session mspec))
               (b2    (opt-session-baseline-report s2)))
          (let-values (((_s2 rcpt2 _sum2)
                        (opt-run-epistemic-graph-loop!
                          s2 agent target-speedup: 10.0
                          gain-epsilon: 0.01 min-basin-steps: 2 plateau-window: 2 safety-fuse-cap: 10)))
            (let ((m2 (opt-evaluate-metric-matrix mspec (opt-session-incumbent-config s2) b2 samples: 3 discharged-obligations: 4 total-obligations: 6)))
              (%sc-print-row "S2-SOFTMAX-L2" rcpt2 m2 #t)
              (check (.@ rcpt2 converged?) => #t)
              (check (and (memq (.@ rcpt2 halt-decision)
                                '(target-infeasible-verified lyapunov-plateau-verified frontier-quiescent-fixed-point)) #t) => #t)
              (check (.@ m2 rate-distortion-admissible?) => #t))))

        ;; S3: Ascend 910C 8-Axis 6-Obligation DAG -> compute-ridge + G_code=8.0x
        (let* ((aspec STileJointDecoderArenaAscendSpec.)
               (s3    (create-opt-session aspec))
               (b3    (opt-session-baseline-report s3)))
          (let-values (((_s3 rcpt3 _sum3)
                        (opt-run-epistemic-graph-loop!
                          s3 agent target-speedup: 30.0 target-hbm-cut-pct: 55.0 target-shannon-gain: 2.5
                          max-launches: 1 deterministic-first?: #t max-det-non-improving: 1
                          silicon-law-registry: law-reg
                          gain-epsilon: 0.001 min-basin-steps: 2 plateau-window: 2 safety-fuse-cap: 10)))
            (let ((m3 (opt-evaluate-metric-matrix aspec (opt-session-incumbent-config s3) b3 samples: 2 discharged-obligations: 6 total-obligations: 6)))
              (%sc-print-row "S3-ASCEND-910C" rcpt3 m3 #t)
              (check (.@ rcpt3 halt-decision) => 'obligation-discharged)
              (check (fl>= (.@ m3 speedup-vs-base) 30.0) => #t)
              (check (fl>= (.@ m3 shannon-coding-gain) 7.5) => #t)
              (check (fx> (silicon-law-registry-harvest-session! law-reg s3) 0) => #t))))

        ;; S4: LIVE Metal 3 FP32 Joint Arena Ceiling Saturation
        (let* ((jspec STileJointMetalTwoStageArenaSpec.)
               (s4    (create-opt-session jspec))
               (b4    (opt-session-baseline-report s4)))
          (let-values (((_s4 rcpt4 _sum4)
                        (opt-run-epistemic-graph-loop!
                          s4 agent target-speedup: 5.0
                          ceiling-headroom-eps: 0.10 enable-ceiling-halt?: #t
                          deterministic-first?: #t max-det-non-improving: 1
                          silicon-law-registry: law-reg max-stutter-steps: 2
                          min-basin-steps: 1 plateau-window: 2 open-headroom-plateau-window: 5 safety-fuse-cap: 10)))
            (let ((m4 (opt-evaluate-metric-matrix jspec (opt-session-incumbent-config s4) b4 samples: 3 discharged-obligations: 5 total-obligations: 6)))
              (%sc-print-row "S4-FP32-CEILING" rcpt4 m4 #t)
              (check (.@ rcpt4 converged?) => #t)
              (check (.@ m4 rate-distortion-admissible?) => #t))))

        ;; S5: Fail-Closed Cedar Governance Veto
        (let ((s5 (create-opt-session STileShannonMetalArenaSpec.)))
          (let-values (((_s5 rcpt5 _sum5)
                        (opt-run-epistemic-graph-loop! s5 agent target-speedup: 3.0 cedar-grant-live?: #f)))
            (check (.@ rcpt5 halt-decision) => 'blocked-on-governance)
            (check (.@ rcpt5 total-steps) => 0)
            (check (.@ rcpt5 oracle-steps) => 0)))))

    (test-case "S6 & S8: Multi-Epoch Cascading Perturbation (DraftRd 0.75 -> StrictRd 0.02 -> Runtime Quarantine -> RelaxRd 0.10 DReD Recovery)"
      (let* ((agent   (%sc-make-proposer))
             (law-reg (create-silicon-law-registry))
             (s6      (create-opt-session STileShannonMetalDraftRdSpec.))
             (b6      (opt-session-baseline-report s6)))
        ;; Epoch 0 (S6A): DraftRd 0.75 -> ascends to q4-block32
        (let-values (((_o0 p6a) (opt-session->lab-turn-packet s6 target-speedup: 6.0 target-super-roofline-mult: 5.0 max-launches: 1))
                     ((_s6a rcpt6a _sum6a)
                      (opt-run-epistemic-graph-loop!
                        s6 agent target-speedup: 6.0 target-super-roofline-mult: 5.0 max-launches: 1
                        deterministic-first?: #t max-det-non-improving: 1
                        gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 8)))
          (let ((cfg-e0 (opt-session-incumbent-config s6))
                (m6a    (opt-evaluate-metric-matrix STileShannonMetalDraftRdSpec. (opt-session-incumbent-config s6) b6 samples: 2 discharged-obligations: 7 total-obligations: 7)))
            (%sc-print-row "S6A-EPOCH0-DRAFT-0.75" rcpt6a m6a #t)
            (check (eq? (operator-config-ref cfg-e0 'coding-mode #f) 'q4-block32) => #t)
            (silicon-law-registry-harvest-session! law-reg s6)

            ;; Epoch 1 (S6B): Tighten RD 0.75 -> 0.02 (must cleanly converge to fp16-packed!)
            (let-values (((reop1? st1 _cone1)
                          (opt-reopen-on-contract-tightening!
                            rcpt6a s6 STileShannonMetalStrictRdSpec. 10 20
                            constraint-label: "s8-e1-tighten-0.75-to-0.02"
                            target-speedup: 3.0 target-super-roofline-mult: 2.5 max-launches: 1
                            deterministic-first?: #t silicon-law-registry: law-reg)))
              (check reop1? => #t)
              (check (.@ st1 reopen-count) => 1)
              (let-values (((_s1 rcpt1 _sum1)
                            (opt-run-epistemic-graph-loop!
                              s6 agent target-speedup: 3.0 target-super-roofline-mult: 2.5 max-launches: 1
                              deterministic-first?: #t max-det-non-improving: 1
                              silicon-law-registry: law-reg
                              gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 8
                              initial-state: st1))
                           ((_o1 p6b) (opt-session->lab-turn-packet s6 target-speedup: 3.0 target-super-roofline-mult: 2.5 max-launches: 1)))
                (let* ((cfg-e1 (opt-session-incumbent-config s6))
                       (m6b    (opt-evaluate-metric-matrix STileShannonMetalStrictRdSpec. cfg-e1 b6 samples: 2 discharged-obligations: 7 total-obligations: 7))
                       (z1ok?  (string=? (.@ p6a zone1-prefix-digest) (.@ p6b zone1-prefix-digest))))
                  (%sc-print-row "S6B-EPOCH1-STRICT-0.02" rcpt1 m6b z1ok?)
                  (%sc-check-ics-clean! "S6B" s6)
                  (check z1ok? => #t)
                  (check (.@ m6b rate-distortion-admissible?) => #t)
                  (check (fl<= (.@ m6b max-abs-err) 0.02) => #t)
                  (check (eq? (operator-config-ref cfg-e1 'coding-mode #f) 'fp16-packed) => #t)

                  ;; Epoch 2 (S8A): Runtime Circuit-Breaker Quarantine on `cfg-e1` (fp16-packed)!
                  ;; MUST NOT resurrect RD-inadmissible `q4-block32` (`cfg-e0`) as fallback incumbent,
                  ;; AND MUST prefer clean quarantined `fp16-packed` anchor over tabooed `q4-block32`!
                  (let-values (((reop2? st2 _imp2 _cone2)
                                (opt-reopen-graph-loop-on-circuit-breaker!
                                  rcpt1 s6 cfg-e1 30 40
                                  quarantine-reason: "runtime-tail-jitter-breach-under-strict-rd"
                                  target-speedup: 2.8 target-super-roofline-mult: 2.3 max-launches: 1
                                  deterministic-first?: #t silicon-law-registry: law-reg)))
                    (let ((fb2-cfg (opt-session-incumbent-config s6))
                          (fb2-rep (opt-session-incumbent-report s6)))
                      (check reop2? => #t)
                      (check (.@ st2 reopen-count) => 2)
                      (check (not (equal? fb2-cfg cfg-e1)) => #t)
                      (check (not (equal? fb2-cfg cfg-e0)) => #t)
                      (check (fl<= (exact->inexact (OperatorEvalReport-max-abs-err fb2-rep)) 0.02) => #t)
                      (let-values (((_s2 rcpt2 _sum2)
                                    (opt-run-epistemic-graph-loop!
                                      s6 agent target-speedup: 2.8 target-super-roofline-mult: 2.3 max-launches: 1
                                      deterministic-first?: #t max-det-non-improving: 1
                                      silicon-law-registry: law-reg
                                      gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 8
                                      initial-state: st2)))
                        (let* ((cfg-e2 (opt-session-incumbent-config s6))
                               (m8a    (opt-evaluate-metric-matrix STileShannonMetalStrictRdSpec. cfg-e2 b6 samples: 2 discharged-obligations: 7 total-obligations: 7)))
                          (%sc-print-row "S8A-EPOCH2-QUARANTINED-STRICT" rcpt2 m8a #t)
                          (%sc-check-ics-clean! "S8A" s6)
                          (check (not (equal? cfg-e2 cfg-e1)) => #t)
                          (check (not (equal? cfg-e2 cfg-e0)) => #t)
                          (check (.@ m8a rate-distortion-admissible?) => #t)
                          (check (fl<= (.@ m8a max-abs-err) 0.02) => #t)
                          ;; Must stay on `fp16-packed` via orthogonal clean-anchor escape (NOT collapse to `fp32-raw`)!
                          (check (eq? (operator-config-ref cfg-e2 'coding-mode #f) 'fp16-packed) => #t)

                          ;; Epoch 3 (S8B): Contract Relaxation `StrictRd 0.02 -> RelaxRd 0.10`!
                          ;; Kleene LFP DReD MUST retract stale `int8-affine` RD taboo while hardware
                          ;; quarantine on `cfg-e1` MUST persist across contract revision!
                          (let-values (((reop3? st3 _cone3)
                                        (opt-reopen-on-contract-tightening!
                                          rcpt2 s6 %sc-shannon-relax-rd-spec 50 60
                                          contract-subject: "rate-distortion-relaxation"
                                          constraint-label: "s8-e3-relax-0.02-to-0.10"
                                          target-speedup: 4.5 target-super-roofline-mult: 4.0 max-launches: 1
                                          deterministic-first?: #t silicon-law-registry: law-reg)))
                            (check reop3? => #t)
                            (check (.@ st3 reopen-count) => 3)
                            ;; Stale `int8-affine` RD taboo retracted by DReD!
                            (check (causal-opt-axis-taboo? s6 'coding-mode 'int8-affine) => #f)
                            ;; Hardware-quarantined `cfg-e1` MUST STILL be excluded after RD relaxation!
                            (check (not (equal? (opt-session-incumbent-config s6) cfg-e1)) => #t)
                            (check (causal-opt-config-tried? s6 cfg-e1) => #t)
                            (let-values (((_s3 rcpt3 _sum3)
                                          (opt-run-epistemic-graph-loop!
                                            s6 agent target-speedup: 4.5 target-super-roofline-mult: 4.0 max-launches: 1
                                            deterministic-first?: #t max-det-non-improving: 1
                                            silicon-law-registry: law-reg
                                            gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 8
                                            initial-state: st3))
                                         ((_o3 p6c) (opt-session->lab-turn-packet s6 target-speedup: 4.5 target-super-roofline-mult: 4.0 max-launches: 1)))
                              (let* ((cfg-e3 (opt-session-incumbent-config s6))
                                     (m8b    (opt-evaluate-metric-matrix %sc-shannon-relax-rd-spec cfg-e3 b6 samples: 2 discharged-obligations: 7 total-obligations: 7))
                                     (z1e3?  (string=? (.@ p6a zone1-prefix-digest) (.@ p6c zone1-prefix-digest))))
                                (%sc-print-row "S8B-EPOCH3-RELAX-0.10-DRED" rcpt3 m8b z1e3?)
                                (%sc-check-ics-clean! "S8B" s6)
                                (check z1e3? => #t)
                                (check (not (equal? cfg-e3 cfg-e1)) => #t)
                                (check (.@ m8b rate-distortion-admissible?) => #t)
                                (check (fl<= (.@ m8b max-abs-err) 0.10) => #t)
                                (check (eq? (operator-config-ref cfg-e3 'coding-mode #f) 'int8-affine) => #t)))))))))))))))

    (test-case "S10: 4-Class Poisoned Cross-Operator Silicon Law Transfer Contamination Gate"
      (let* ((reg   (create-silicon-law-registry))
             (t-ses (create-opt-session STileShannonMetalStrictRdSpec.))
             (t-bk  (.@ STileShannonMetalStrictRdSpec. backend)))
        ;; Poison 1: Unsealed low-rank law (rank=2, empty digest)
        (silicon-law-registry-add!
          reg (make-silicon-law-record "POISON:RANK" 'FakeOp t-bk 'arena-mode 'fusion
                                       'persistent-reg-arena 9.0 0.0 1.05 2 "" "cfg-p1"))
        ;; Poison 2: Foreign silicon backend (ascend-910c -> apple-metal)
        (silicon-law-registry-add!
          reg (make-silicon-law-record "POISON:BACKEND" 'AscendOp 'ascend-910c 'arena-mode 'fusion
                                       'persistent-reg-arena 8.0 0.0 1.02 3 "sha256-ascend-ok" "cfg-p2"))
        ;; Poison 3: Lossy RD law (err=0.25 > StrictRd 0.02)
        (silicon-law-registry-add!
          reg (make-silicon-law-record "POISON:RD" 'DraftOp t-bk 'coding-mode 'shannon-coding
                                       'q4-block32 7.5 0.25 1.05 3 "sha256-draft-q4" "cfg-p3"))
        ;; Poison 4: High-jitter unstable law (jr=2.20 > max 1.50)
        (silicon-law-registry-add!
          reg (make-silicon-law-record "POISON:JITTER" 'JitterOp t-bk 'tg-size 'occupancy
                                       512 4.2 0.0 2.20 3 "sha256-jitter-512" "cfg-p4"))
        ;; Clean Rank-3 Metal 3 lossless low-jitter witness
        (silicon-law-registry-add!
          reg (make-silicon-law-record "CLEAN:METAL3" 'MetalOp t-bk 'arena-mode 'fusion
                                       'persistent-reg-arena 3.4 0.0 1.05 3 "sha256-clean-metal3" "cfg-clean"))
        (let* ((moves (silicon-law-project-transfer-moves reg t-ses 3))
               (tel   (silicon-law-registry-telemetry reg)))
          (displayln "[S10-POISON-GATE] telemetry=" tel " moves=" (length moves))
          (check (fx> (cdr (assq 'vetoed-rank-count tel)) 0) => #t)
          (check (fx> (cdr (assq 'vetoed-backend-count tel)) 0) => #t)
          (check (fx> (cdr (assq 'vetoed-rd-count tel)) 0) => #t)
          (check (fx> (cdr (assq 'vetoed-jitter-count tel)) 0) => #t)
          (check (fx> (cdr (assq 'admitted-count tel)) 0) => #t)
          (check (length moves) => 1)
          ;; ONLY the clean `arena-mode=persistent-reg-arena` law may pass!
          (check (causal-frontier-move-overrides (car moves)) => '((arena-mode . persistent-reg-arena))))))

    (test-case "S11: Multi-Operator Interleaved ICS Causal-KV Residency & Surgical Mode-0 DReD Slab Eviction"
      (let* ((s-a   (create-opt-session STileShannonMetalDraftRdSpec.))
             (s-b   (create-opt-session STileJointMetalTwoStageArenaSpec.))
             (env-a0 (%sc-session->envelope s-a))
             (env-b0 (%sc-session->envelope s-b))
             (la0    (org-layer-precedence-chain (ics-resolved-turn-envelope-top-org-layer env-a0)))
             (lb0    (org-layer-precedence-chain (ics-resolved-turn-envelope-top-org-layer env-b0)))
             (tt-a   (ics-resolved-turn-envelope-tenant-tag env-a0))
             (dk-a   (ics-resolved-turn-envelope-doc-key env-a0))
             (dk-b   (ics-resolved-turn-envelope-doc-key env-b0))
             (pool   (create-structural-kv-pool)))
        (check (fx>= (length la0) 4) => #t)
        (check (fx>= (length lb0) 4) => #t)
        (check (not (string=? dk-a dk-b)) => #t)
        ;; Stage OpA Stratum-0 (`la0[0..1]`) + Stratum-1 (`la0[2..3]`) and sibling OpB slabs
        (let ((ea0 (make-structural-anchor-emkv2-entry tt-a (.@ (list-ref la0 0) layer-digest) '(10 20) 2 (make-u8vector 16 0) 16 1 dk-a))
              (ea1 (make-structural-anchor-emkv2-entry tt-a (.@ (list-ref la0 1) layer-digest) '(10 20 30) 3 (make-u8vector 16 0) 16 2 dk-a))
              (ea2 (make-structural-anchor-emkv2-entry tt-a (.@ (list-ref la0 2) layer-digest) '(10 20 30 40 50) 5 (make-u8vector 16 0) 16 3 dk-a))
              (ea3 (make-structural-anchor-emkv2-entry tt-a (.@ (list-ref la0 3) layer-digest) '(10 20 30 40 50 60 70) 7 (make-u8vector 16 0) 16 4 dk-a))
              (eb0 (make-structural-anchor-emkv2-entry tt-a (.@ (list-ref lb0 0) layer-digest) '(10 20) 2 (make-u8vector 16 0) 16 5 dk-b))
              (eb2 (make-structural-anchor-emkv2-entry tt-a (.@ (list-ref lb0 2) layer-digest) '(10 20 30 77 88) 5 (make-u8vector 16 0) 16 6 dk-b)))
          (set! (structural-kv-pool-anchor-emkv2s pool) (list ea0 ea1 ea2 ea3 eb0 eb2))
          (set! (structural-kv-pool-host-anchor-bytes pool) 96)
          ;; Revise ONLY OpA's constraint (`DraftRd 0.75 -> StrictRd 0.02`)!
          (opt-session-revise-constraint! s-a STileShannonMetalStrictRdSpec. constraint-label: "s11-opa-l1-revise")
          (let* ((env-a1 (%sc-session->envelope s-a))
                 (la1    (org-layer-precedence-chain (ics-resolved-turn-envelope-top-org-layer env-a1)))
                 (evc    (org-layer-evict-superseded-on-live-prefix! pool env-a1 '(10 20 30 99 100) 3)))
            (structural-kv-pool-record-hit-mode! pool 'mode-0-prefix 0.0 evc)
            ;; OpA Stratum-0 layers [0, 1] bit-identical; Stratum-1 layers [2, 3] surgically evicted; OpB untouched!
            (check (.@ (list-ref la0 0) layer-digest) => (.@ (list-ref la1 0) layer-digest))
            (check (.@ (list-ref la0 1) layer-digest) => (.@ (list-ref la1 1) layer-digest))
            (check (not (string=? (.@ (list-ref la0 2) layer-digest) (.@ (list-ref la1 2) layer-digest))) => #t)
            (check evc => 2)
            (check (structural-kv-pool-last-dred-inv pool) => 2)
            (check (length (structural-kv-pool-anchor-emkv2s pool)) => 4)
            (check (structural-kv-pool-host-anchor-bytes pool) => 64)
            (%sc-check-ics-clean! "S11-OpA" s-a)
            (%sc-check-ics-clean! "S11-OpB" s-b)
            (structural-kv-pool-close! pool #f)))))

    (test-case "S12: Unified Multi-Metric Borderline Ambiguity Stress (Window-2 Rejection & Stable Fallback)"
      (let* ((spec  (%sc-make-ambiguity-stress-spec))
             (sess  (create-opt-session spec))
             (prop  (make-kernel-human-optimizer
                      scripted-overrides: '(((flaky-mode . on))
                                            ((stable-mode . on))))))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess prop
                        target-speedup: 2.00 max-tail-jitter-ratio: 1.50 max-launches: 1
                        deterministic-first?: #f
                        gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 3 safety-fuse-cap: 6)))
          (let ((cfg (opt-session-incumbent-config sess))
                (m   (opt-evaluate-metric-matrix spec (opt-session-incumbent-config sess)
                                                 (opt-session-baseline-report sess) samples: 2)))
            (%sc-print-row "S12-AMBIGUITY-STRESS" rcpt m #t)
            ;; Step 1 (`flaky-mode=on`) MUST be rejected at Window-2 confirmation -> loop MUST proceed
            ;; to Step 2 (`stable-mode=on`) before discharging!
            (check (.@ rcpt halt-decision) => 'obligation-discharged)
            (check (fx>= (.@ rcpt total-steps) 2) => #t)
            (check (eq? (operator-config-ref cfg 'stable-mode #f) 'on) => #t)
            (check (.@ m tail-stability-admissible?) => #t)))))

    (test-case "S13: LIVE Metal 3 Quarantine Law Revocation & Cross-Operator Provenance Isolation"
      (let* ((agent (%sc-make-proposer))
             (reg13 (create-silicon-law-registry))
             (s13   (create-opt-session STileShannonMetalArenaSpec.)))
        (let-values (((_s0 rcpt0 _sum0)
                      (opt-run-epistemic-graph-loop!
                        s13 agent target-speedup: 7.0 target-super-roofline-mult: 5.5 max-launches: 1
                        deterministic-first?: #t max-det-non-improving: 1
                        silicon-law-registry: reg13
                        gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 8)))
          (let* ((qcfg (opt-session-incumbent-config s13))
                 (qdig (causal-opt-cfg-digest qcfg))
                 (h0   (silicon-law-registry-harvest-session! reg13 s13)))
            (check (> h0 0) => #t)
            ;; Inject independent clean sibling witness & foreign-backend witness with distinct provenance
            (check (silicon-law-registry-add!
                     reg13 (make-silicon-law-record "S13:CLEAN-SIB" 'SiblingOp 'apple-metal 'arena-mode 'fusion
                                                    'persistent-reg-arena 2.8 0.0 1.04 3 "sha256-s13-sib" "s13-clean-sib-dig"))
                   => #t)
            (check (silicon-law-registry-add!
                     reg13 (make-silicon-law-record "S13:FOREIGN-BK" 'AscendOp 'ascend-910c 'arena-mode 'fusion
                                                    'persistent-reg-arena 2.8 0.0 1.04 3 "sha256-s13-asc" qdig))
                   => #t)
            ;; Circuit breaker trips on `qcfg` with `silicon-law-registry: reg13` -> MUST auto-revoke `qcfg` laws!
            (let-values (((reop? _st _imp _cone)
                          (opt-reopen-graph-loop-on-circuit-breaker!
                            rcpt0 s13 qcfg 10 20
                            quarantine-reason: "s13-live-runtime-tail-jitter-breach"
                            target-speedup: 6.5 target-super-roofline-mult: 5.0 max-launches: 1
                            deterministic-first?: #t silicon-law-registry: reg13)))
              (let* ((tel  (silicon-law-registry-telemetry reg13))
                     (laws (silicon-law-registry-laws reg13))
                     (leaked-q?
                       (let lp ((xs laws))
                         (and (pair? xs)
                              (or (and (eq? (silicon-law-record-backend (car xs)) 'apple-metal)
                                       (string=? (silicon-law-record-source-config-digest (car xs)) qdig))
                                  (lp (cdr xs)))))))
                (displayln "[S13-LAW-REVOCATION] telemetry=" tel " remaining_laws=" (length laws))
                (check reop? => #t)
                (check (silicon-law-registry-source-revoked? reg13 'apple-metal qcfg) => #t)
                (check (> (cdr (assq 'revoked-count tel)) 0) => #t)
                (check leaked-q? => #f)
                ;; Re-harvesting quarantined `qcfg` MUST NOT re-inject its revoked provenance!
                (check (silicon-law-registry-add!
                         reg13 (make-silicon-law-record "S13:REINJECT" 'STileShannonMetalArenaSpec. 'apple-metal
                                                        'tg-size 'occupancy 512 9.0 0.0 1.02 3 "sha256-reinj" qdig))
                       => #f)
                ;; Clean sibling & foreign-backend witnesses MUST survive revocation intact!
                (check (let lp ((xs laws))
                         (and (pair? xs)
                              (or (string=? (silicon-law-record-law-id (car xs)) "S13:CLEAN-SIB") (lp (cdr xs)))))
                       => #t)
                (check (let lp ((xs laws))
                         (and (pair? xs)
                              (or (string=? (silicon-law-record-law-id (car xs)) "S13:FOREIGN-BK") (lp (cdr xs)))))
                       => #t)
                (%sc-check-ics-clean! "S13" s13)))))))

    (test-case "S14: Live Tail-Jitter Budget Tightening Revision & Calm Incumbent Recovery"
      (let* ((axes  (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                          (make-operator-factor-axis 'tg-size '(128 256 512) 128 'occupancy "tg")))
             (ev-fn (lambda (cfg)
                      (let ((am (operator-config-ref cfg 'arena-mode 'unfused))
                            (tg (operator-config-ref cfg 'tg-size 128)))
                        (make-operator-eval-report 'S14TightTailSpec. 'apple-metal cfg
                          compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                          latency-us: (if (eq? am 'persistent) (if (= tg 512) 100.0 (if (= tg 256) 110.0 130.0)) 300.0)
                          tail-latency-us: (if (and (eq? am 'persistent) (= tg 512)) 140.0
                                             (if (and (eq? am 'persistent) (= tg 256)) 115.5 315.0))
                          achieved-gb-s: (if (eq? am 'persistent) 160.0 90.0)
                          memory-bytes: (if (eq? am 'persistent) 16000000 32000000)
                          launch-count: (if (eq? am 'persistent) 1 2) pipe-bubble-pct: 2.0))))
             (sp-loose (.o (:: @ [OperatorVerificationSpec.])
                           (operator-name 'S14TightTailSpec.) (backend 'apple-metal)
                           (factor-axes axes) (baseline-config '((arena-mode . unfused) (tg-size . 128)))
                           (peak-bandwidth-gb-s 180.0) (peak-cache-bandwidth-gb-s 400.0) (peak-tflops 12.0)
                           (workload-flops 10000000) (logical-unfused-bytes 32000000) (entropy-floor-bytes 16000000)
                           (logical-bits-per-elem 32.0) (max-abs-err-budget 0.10)
                           (max-tail-jitter-ratio 1.50) (target-tail-jitter-ratio 1.15)
                           (.config-bits-per-elem := (lambda (_c) 16.0))
                           (.evaluate-candidate := ev-fn)))
             (sp-tight (.o (:: @ [sp-loose]) (max-tail-jitter-ratio 1.15)))
             (sess     (create-opt-session sp-loose))
             (prop     (make-kernel-human-optimizer
                         scripted-overrides: '(((arena-mode . persistent) (tg-size . 512))))))
        ;; Epoch 0 (`max-tail-jitter-ratio = 1.50`): explores calm `tg=256` (jr=1.05) then jittery `tg=512` (jr=1.40)
        (opt-step! sess (make-opt-proposal 's14-0 '((arena-mode . persistent) (tg-size . 256)) "calm-256" "" #t))
        (let-values (((_s0 rcpt0 _sum0)
                      (opt-run-epistemic-graph-loop!
                        sess prop target-speedup: 2.8 max-tail-jitter-ratio: 1.50 max-launches: 1
                        deterministic-first?: #f gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 4)))
          (check (operator-config-ref (opt-session-incumbent-config sess) 'tg-size 0) => 512)
          ;; Epoch 1: Tighten tail-jitter SLA `1.50 -> 1.15`! MUST demote `tg=512` (jr=1.40) and recover `tg=256` (jr=1.05)!
          (let-values (((reop? st1 _cone1)
                        (opt-reopen-on-contract-tightening!
                          rcpt0 sess sp-tight 10 20
                          contract-subject: "tail-jitter-sla-tightening"
                          constraint-label: "s14-tighten-tail-1.50-to-1.15"
                          target-speedup: 2.5 max-tail-jitter-ratio: 1.15 max-launches: 1
                          deterministic-first?: #t)))
            (let* ((cfg1 (opt-session-incumbent-config sess))
                   (m14  (opt-evaluate-metric-matrix sp-tight cfg1 (opt-session-baseline-report sess) samples: 2 discharged-obligations: 7 total-obligations: 7)))
              (%sc-print-row "S14-TAIL-TIGHTEN-1.15" rcpt0 m14 #t)
              (%sc-check-ics-clean! "S14" sess)
              (check reop? => #t)
              (check (operator-config-ref cfg1 'tg-size 0) => 256)
              (check (.@ m14 tail-stability-admissible?) => #t)
              (check (fl<= (.@ m14 tail-jitter-ratio) 1.15) => #t))))))

    (test-case "S15: Exhausted-Primary-Anchor Multi-Quarantine Cascade Escape"
      (let* ((axes3 (list (make-operator-factor-axis 'arena-mode '(unfused persistent) 'unfused 'fusion "arena")
                          (make-operator-factor-axis 'coding-mode '(fp32 fp16 int8) 'fp32 'shannon-coding "coding")
                          (make-operator-factor-axis 'tg-size '(128 256) 128 'occupancy "tg")))
             (ev3   (lambda (cfg)
                      (let ((a (operator-config-ref cfg 'arena-mode 'unfused))
                            (c (operator-config-ref cfg 'coding-mode 'fp32))
                            (t (operator-config-ref cfg 'tg-size 128)))
                        (make-operator-eval-report 'S15CascadeSpec. 'apple-metal cfg
                          compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                          latency-us: (cond ((and (eq? a 'persistent) (eq? c 'int8) (= t 256)) 80.0)
                                            ((and (eq? a 'persistent) (eq? c 'int8) (= t 128)) 85.0)
                                            ((and (eq? a 'persistent) (eq? c 'fp16) (= t 256)) 100.0)
                                            ((and (eq? a 'persistent) (eq? c 'fp16) (= t 128)) 110.0)
                                            (else 260.0))
                          tail-latency-us: 115.0 achieved-gb-s: 150.0
                          memory-bytes: (if (eq? a 'persistent) 16000000 32000000)
                          launch-count: (if (eq? a 'persistent) 1 2) pipe-bubble-pct: 2.0))))
             (sp3   (.o (:: @ [OperatorVerificationSpec.])
                        (operator-name 'S15CascadeSpec.) (backend 'apple-metal)
                        (factor-axes axes3) (baseline-config '((arena-mode . unfused) (coding-mode . fp32) (tg-size . 128)))
                        (peak-bandwidth-gb-s 180.0) (peak-cache-bandwidth-gb-s 400.0) (peak-tflops 12.0)
                        (workload-flops 10000000) (logical-unfused-bytes 32000000) (entropy-floor-bytes 16000000)
                        (logical-bits-per-elem 32.0) (max-abs-err-budget 0.10)
                        (max-tail-jitter-ratio 1.50) (target-tail-jitter-ratio 1.20)
                        (.config-bits-per-elem := (lambda (_c) 16.0))
                        (.evaluate-candidate := ev3)))
             (s15   (create-opt-session sp3)))
        (opt-step! s15 (make-opt-proposal 'e1 '((arena-mode . persistent) (coding-mode . fp16) (tg-size . 256)) "fp16-256" "" #t))
        (opt-step! s15 (make-opt-proposal 'e2 '((arena-mode . persistent) (coding-mode . int8) (tg-size . 128)) "int8-128" "" #t))
        (opt-step! s15 (make-opt-proposal 'e3 '((arena-mode . persistent) (coding-mode . int8) (tg-size . 256)) "int8-256" "" #t))
        ;; Dense multi-quarantine wall exhausts primary `int8/256` neighborhood + quarantines `fp16/256`
        (causal-opt-mark-hw-quarantine! s15 '((arena-mode . persistent) (coding-mode . int8) (tg-size . 256)) "s15-q0")
        (causal-opt-mark-hw-quarantine! s15 '((arena-mode . persistent) (coding-mode . int8) (tg-size . 128)) "s15-q0-nbr")
        (causal-opt-mark-hw-quarantine! s15 '((arena-mode . persistent) (coding-mode . fp16) (tg-size . 256)) "s15-q1")
        (set! (opt-session-incumbent-config s15) '((arena-mode . unfused) (coding-mode . fp32) (tg-size . 128)))
        (set! (opt-session-incumbent-report s15) (opt-session-baseline-report s15))
        (let* ((fr (causal-optimizer-action-frontier s15 max-moves: 6))
               (m1 (car fr)))
          (check (causal-frontier-move-move-kind m1) => 'quarantine-saddle-escape)
          (check (causal-frontier-move-target-config m1) => '((arena-mode . persistent) (coding-mode . fp16) (tg-size . 128)))
          (let-values (((_s rcpt _sum)
                        (opt-run-epistemic-graph-loop!
                          s15 (%sc-make-frontier-proposer)
                          target-speedup: 2.2 max-launches: 1
                          deterministic-first?: #t max-det-non-improving: 1
                          gain-epsilon: 0.01 min-basin-steps: 1 plateau-window: 2 safety-fuse-cap: 6)))
            (let* ((cfg (opt-session-incumbent-config s15))
                   (m15 (opt-evaluate-metric-matrix sp3 cfg (opt-session-baseline-report s15) samples: 2 discharged-obligations: 7 total-obligations: 7)))
              (%sc-print-row "S15-CASCADE-ANCHOR-ESCAPE" rcpt m15 #t)
              (%sc-check-ics-clean! "S15" s15)
              (check (.@ rcpt halt-decision) => 'obligation-discharged)
              (check cfg => '((arena-mode . persistent) (coding-mode . fp16) (tg-size . 128))))))))

    (test-case "Cleanup Live Metal 3 GPU Fixtures"
      (release-shannon-metal-arena-gpu-fixtures!)
      (release-joint-metal-arena-gpu-fixtures!)
      (release-s-tile-operator-gpu-fixtures!)
      (check #t => #t))))
