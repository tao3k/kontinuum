;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Long-Horizon & Multi-Envelope Epistemic Evolution Scenario Suite (`S16`–`S18`)
;;; (`t/yanxu/Reasoning/evolution/epistemic-evolution-long-horizon-scenarios-test.ss`).
;;;
;;; Dual-Mode Execution (modular companion to `epistemic-evolution-scenario-matrix-test.ss`):
;;;   - Offline / CI mode: deterministic frontier proposer on live Apple Silicon Metal 3.
;;;   - Live LLM x Metal 3 mode (`KONTINUUM_SCENARIO_LIVE_URL` set): drives real
;;;     `Gemma-4-26B-A4B` via `make-ics-structural-context-superwave-optimizer`.
;;;
;;; Scenarios:
;;;   S16: Live Metal 3 Joint Spec-Envelope Admissibility (`RD + Tail-Jitter`) Across
;;;        Calm-Anchor Dominance, Shannon Backoff Unlock & Transfer Suppression (Thm 51)
;;;   S17: Live Metal 3 Quarantine- & Envelope-Filtered Pareto Archive Non-Eclipse
;;;        & Stage-1c Ghost Immunity (Thm 52)
;;;   S18: Live `Gemma-4-26B-A4B x Metal 3` Long-Horizon Multi-Epoch Evolution Under
;;;        Anchor-Pinned Hysteresis Transcript Folding (Thm 53)

(import :std/test
        (only-in :clan/poo/object .@ .o .mix)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-shannon-metal-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/reasoning/evolution/optimizer
        :tao3k/kontinuum/runtime/inference-context/system)

(export epistemic-evolution-long-horizon-scenarios-test)

(def (%lh-fmt2 x)
  (let* ((s (inexact->exact (round (* (exact->inexact x) 100.0))))
         (a (abs s)) (w (quotient a 100)) (f (remainder a 100)))
    (string-append (if (< s 0) "-" "") (number->string w) "." (if (< f 10) "0" "") (number->string f))))

(def (%lh-make-frontier-proposer)
  (make-kernel-human-optimizer
    callback-fn:
    (lambda (sess _diag)
      (let ((fr (causal-optimizer-action-frontier sess max-moves: 12)))
        (and (pair? fr)
             (causal-frontier-move-overrides (car fr)))))))

(def (%lh-make-proposer max-transcript-chars: (mtc +opt-transcript-default-max-chars+))
  (let ((url (getenv "KONTINUUM_SCENARIO_LIVE_URL" #f))
        (mdl (getenv "KONTINUUM_SCENARIO_LIVE_MODEL" "gemma-4-26b-a4b")))
    (if (and (string? url) (fx> (string-length url) 0))
      (.mix (.o max-transcript-chars: mtc)
            (make-ics-structural-context-superwave-optimizer
              base-url: url model: mdl
              max-tokens: 96 temperature: 0.0
              enable-thinking?: #f use-json-schema?: #t))
      (.mix (.o max-transcript-chars: mtc) (%lh-make-frontier-proposer)))))

(def (%lh-print-row tag rcpt m z1-ok?)
  (displayln "[SCENARIO-ROW] " tag
             " | halt=" (.@ rcpt halt-decision)
             " | llm=" (.@ rcpt oracle-steps)
             " | det=" (.@ rcpt deterministic-steps)
             " | p50=" (%lh-fmt2 (.@ m p50-us)) "us"
             " | jr=" (%lh-fmt2 (.@ m tail-jitter-ratio)) "x"
             " | ts_ok=" (.@ m tail-stability-admissible?)
             " | sp=" (%lh-fmt2 (.@ m speedup-vs-base)) "x"
             " | tier=" (.@ m roofline-tier)
             " | hier_roof=" (%lh-fmt2 (.@ m hierarchical-roofline-pct)) "%"
             " | eff_bw=" (%lh-fmt2 (.@ m effective-semantic-bw-gb-s)) "GB/s"
             " | sigma=" (%lh-fmt2 (.@ m shannon-super-roofline-mult)) "x"
             " | err=" (%lh-fmt2 (.@ m max-abs-err))
             " | rd_ok=" (.@ m rate-distortion-admissible?)
             " | z1_kv=" z1-ok?))

(def (%lh-check-ics-clean! tag sess)
  (let ((cv (ics-build-unified-causality-view sess)))
    (displayln "[SCENARIO-ICS] " tag
               " | scc0=" (ics-unified-causality-view-scc-zero? cv)
               " | lineage_dag=" (ics-unified-causality-view-lineage-dag-valid? cv)
               " | ev_seals=" (ics-unified-causality-view-evidence-sealed-count cv)
               " | noneof_bans=" (ics-unified-causality-view-lineage-immortal-bans cv)
               " | org_bytes=" (string-length (ics-unified-causality-view-org-ssot-doc cv)))
    (check (ics-unified-causality-view-scc-zero? cv) => #t)
    (check (ics-unified-causality-view-lineage-dag-valid? cv) => #t)))

(def epistemic-evolution-long-horizon-scenarios-test
  (test-suite "Long-Horizon & Multi-Envelope Epistemic Evolution Scenarios (S16-S18)"

    (test-case "S16: Live Joint Spec-Envelope Admissibility Across Calm-Anchor Dominance & Transfer Gate (Thm 51)"
      ;; Tight tail budget (`1.15x`): jittery quarantined anchor (`tg=512, jr=1.45x`) MUST lose
      ;; Tier-0 priority to calm quarantined anchor (`tg=256, jr=1.04x`), AND a jitter-inadmissible
      ;; incumbent MUST unlock Shannon backoff and suppress transfer hijacking at M1.
      (let* ((axes (list (make-operator-factor-axis 'tg-size '(128 256 512) 128 'tiling "tg")
                         (make-operator-factor-axis 'vec-width '(1 2 4) 1 'vectorization "vw")
                         (make-operator-factor-axis 'coding '(fp32 q8 q4) 'fp32 'shannon-coding "code")))
             (ev   (lambda (cfg)
                     (let ((tg (operator-config-ref cfg 'tg-size 128))
                           (vw (operator-config-ref cfg 'vec-width 1))
                           (cd (operator-config-ref cfg 'coding 'fp32)))
                       (cond
                         ((and (= tg 512) (= vw 1) (eq? cd 'fp32))
                          (make-operator-eval-report 'S16EnvelopeMetal. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 90.0 tail-latency-us: 130.5 achieved-gb-s: 230.0 memory-bytes: 65536 launch-count: 1))
                         ((and (= tg 256) (= vw 1) (eq? cd 'fp32))
                          (make-operator-eval-report 'S16EnvelopeMetal. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 108.0 tail-latency-us: 112.3 achieved-gb-s: 210.0 memory-bytes: 65536 launch-count: 1))
                         ((and (= tg 256) (= vw 4) (eq? cd 'fp32))
                          (make-operator-eval-report 'S16EnvelopeMetal. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 98.0 tail-latency-us: 101.9 achieved-gb-s: 245.0 memory-bytes: 65536 launch-count: 1))
                         ((and (= tg 128) (= vw 1) (eq? cd 'fp32))
                          (make-operator-eval-report 'S16EnvelopeMetal. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 240.0 tail-latency-us: 250.0 achieved-gb-s: 110.0 memory-bytes: 65536 launch-count: 2))
                         (else
                          (make-operator-eval-report 'S16EnvelopeMetal. 'apple-metal cfg
                            compile-ok?: #t audit-ok?: #t parity-ok?: #t max-abs-err: 0.0 nan-inf-count: 0
                            latency-us: 140.0 tail-latency-us: 145.0 achieved-gb-s: 180.0 memory-bytes: 65536 launch-count: 1))))))
             (spec (.o (:: @ [OperatorVerificationSpec.])
                       (operator-name 'S16EnvelopeMetal.) (backend 'apple-metal)
                       (factor-axes axes) (baseline-config '((tg-size . 128) (vec-width . 1) (coding . fp32)))
                       (peak-bandwidth-gb-s 400.0) (max-abs-err-budget 0.01)
                       (max-tail-jitter-ratio 1.15) (target-tail-jitter-ratio 1.10)
                       (.evaluate-candidate := ev)))
             (sess (create-opt-session spec))
             (reg  (create-silicon-law-registry)))
        (opt-step! sess (make-opt-proposal 's16 '((tg-size . 512)) "jitter-anchor" "" #t))
        (opt-step! sess (make-opt-proposal 's16 '((tg-size . 256)) "calm-anchor" "" #t))
        (causal-opt-mark-hw-quarantine! sess '((tg-size . 512) (vec-width . 1) (coding . fp32)) "thermal")
        (causal-opt-mark-hw-quarantine! sess '((tg-size . 256) (vec-width . 1) (coding . fp32)) "thermal")
        (set! (opt-session-incumbent-report sess) (opt-session-baseline-report sess))
        (set! (opt-session-incumbent-config sess) (OperatorEvalReport-config-alist (opt-session-baseline-report sess)))
        (let* ((fr (causal-optimizer-action-frontier sess max-moves: 6))
               (m1 (car fr)))
          (check (causal-frontier-move-move-kind m1) => 'quarantine-saddle-escape)
          (check (operator-config-ref (causal-frontier-move-target-config m1) 'tg-size 0) => 256))
        ;; Run full graph loop to verify calm escape converges cleanly to `tg=256, vw=4` (`jr=1.04 <= 1.15`)!
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess (%lh-make-proposer)
                        target-speedup: 2.20
                        max-tail-jitter-ratio: 1.15
                        deterministic-first?: #t
                        silicon-law-registry: reg
                        safety-fuse-cap: 8)))
          (let ((m (.@ (.@ rcpt final-state) metric-snapshot)))
            (%lh-print-row "S16_ENVELOPE_ANCHOR_ESCAPE" rcpt m #t)
            (%lh-check-ics-clean! "S16" sess)
            (check (.@ rcpt halt-decision) => 'obligation-discharged)
            (check (.@ m tail-stability-admissible?) => #t)
            (check (operator-config-ref (opt-session-incumbent-config sess) 'tg-size 0) => 256)))))

    (test-case "S17: Live Metal 3 Quarantine- & Envelope-Filtered Pareto Archive Non-Eclipse (Thm 52)"
      ;; Run live Metal 3 Shannon arena, then quarantine the fastest champion and verify:
      ;;   1. `pareto-session-frontier-summary` excludes the quarantined champion ghost,
      ;;   2. Safe fallback incumbent remains ON the Pareto frontier (`incumbent-on-frontier? = #t`),
      ;;   3. Stage-1c Pareto archive delta generation never injects quarantined ghosts.
      (let* ((sess (create-opt-session STileShannonMetalArenaSpec.))
             (reg  (create-silicon-law-registry)))
        (let-values (((_s rcpt1 _sum1)
                      (opt-run-epistemic-graph-loop!
                        sess (%lh-make-proposer)
                        target-speedup: 5.0
                        max-tail-jitter-ratio: 1.50
                        deterministic-first?: #t
                        silicon-law-registry: reg
                        safety-fuse-cap: 10)))
          (let* ((qcfg (opt-session-incumbent-config sess))
                 (qlat (OperatorEvalReport-latency-us (opt-session-incumbent-report sess))))
            (check (not (eq? (.@ rcpt1 halt-decision) 'safety-fuse-tripped)) => #t)
            ;; Trigger real circuit-breaker quarantine on the winning Metal 3 config
            (let-values (((reop? st-cb _impact _cone)
                          (opt-reopen-graph-loop-on-circuit-breaker!
                            rcpt1 sess qcfg 50 51
                            quarantine-reason: "s17-metal3-thermal-quarantine"
                            target-speedup: 2.0
                            max-tail-jitter-ratio: 1.50
                            deterministic-first?: #t
                            silicon-law-registry: reg)))
              (check reop? => #t)
              (let ((ps (pareto-session-frontier-summary sess)))
                (displayln "[SCENARIO-S17] pareto_size=" (cdr (assq 'frontier-size ps))
                           " inc_on_frontier=" (cdr (assq 'incumbent-on-frontier? ps))
                           " best_lat=" (%lh-fmt2 (cdr (assq 'best-latency-us ps))) "us"
                           " quarantined_lat=" (%lh-fmt2 qlat) "us")
                (check (cdr (assq 'incumbent-on-frontier? ps)) => #t)
                ;; Quarantined ghost MUST NOT appear in Pareto archive points!
                (check (let lp ((pts (cdr (assq 'pareto-points ps))))
                         (or (null? pts)
                             (and (not (equal? (operator-config-merge (.@ STileShannonMetalArenaSpec. factor-axes)
                                                                      (cdr (assq 'config (car pts))) '())
                                               (operator-config-merge (.@ STileShannonMetalArenaSpec. factor-axes) qcfg '())))
                                  (lp (cdr pts)))))
                       => #t))
              (let-values (((_s2 rcpt2 _sum2)
                            (opt-run-epistemic-graph-loop!
                              sess (%lh-make-proposer)
                              initial-state: st-cb
                              target-speedup: 2.0
                              max-tail-jitter-ratio: 1.50
                              deterministic-first?: #t
                              silicon-law-registry: reg
                              safety-fuse-cap: 10)))
                (let ((m2 (.@ (.@ rcpt2 final-state) metric-snapshot)))
                  (%lh-print-row "S17_METAL3_PARETO_NON_ECLIPSE" rcpt2 m2 #t)
                  (%lh-check-ics-clean! "S17" sess)
                  (check (not (eq? (.@ rcpt2 halt-decision) 'safety-fuse-tripped)) => #t)
                  (check (cdr (assq 'incumbent-on-frontier? (pareto-session-frontier-summary sess))) => #t))))))))

    (test-case "S18: Live Gemma-4-26B x Metal 3 Long-Horizon Anchor-Pinned Hysteresis Folding (Thm 53)"
      ;; Drives real multi-turn evolution on live Metal 3 (`STileSoftmaxMetalSpec.`) with
      ;; `deterministic-first?: #f` (forcing real LLM / proposer turns!) and tight
      ;; `max-transcript-chars: 5600` to exercise Anchor-Pinned Hysteresis Compaction LIVE:
      ;;   1. Verifies `compactions >= 1` bounds active prompt size `<= 5600` chars,
      ;;   2. Verifies `prefix-stable-turns >= 1` (zero sliding-window thrashing!),
      ;;   3. Verifies `msg[0]` (`system`) and `msg[1]` (`Stratum-0`) stay bit-identical,
      ;;   4. Verifies clean live multi-turn convergence with `0` safety fuses.
      (let* ((sess  (create-opt-session STileSoftmaxMetalSpec.))
             ;; Probe Turn-0 Stratum-0 anchor size first so the hysteresis budget scales
             ;; identically across compact JSON (offline CI) and rich Orgize+GQL (live 26B).
             (prop0 (%lh-make-proposer max-transcript-chars: 16000))
             (m0    (optimizer-build-messages prop0 sess))
             (sys0  (hash-get (car m0) "content"))
             (s0-0  (hash-get (cadr m0) "content"))
             (bud   (fx+ (fx+ (string-length sys0) (string-length s0-0)) 3800))
             (prop  (%lh-make-proposer max-transcript-chars: bud)))
        ;; Seed 6 real Metal 3 steps to force live transcript growth across the hysteresis budget,
        ;; building messages after EVERY step (mirroring turn-by-turn live LLM invocation!)
        (let ((fr0 (causal-optimizer-action-frontier sess max-moves: 8)))
          (let lp ((ms fr0) (k 0))
            (when (and (pair? ms) (fx< k 6))
              (opt-step! sess (make-opt-proposal 's18-warmup
                                (causal-frontier-move-overrides (car ms))
                                "s18-warmup"
                                "{\"action\":\"M1\",\"hypothesis\":\"s18-warmup\"}" #t))
              (optimizer-build-messages prop sess)
              (lp (cdr ms) (fx+ k 1)))))
        ;; Now run live epistemic graph loop (`deterministic-first?: #f` -> real 26B LLM turns on folded context!)
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess prop
                        target-speedup: 10.0
                        max-tail-jitter-ratio: 1.50
                        deterministic-first?: #f
                        enable-ceiling-halt?: #t
                        safety-fuse-cap: 8)))
          (let* ((m   (.@ (.@ rcpt final-state) metric-snapshot))
                 (mf  (optimizer-build-messages prop sess))
                 (tot (apply + (map (lambda (h) (string-length (or (hash-get h "content") ""))) mf)))
                 (tel (opt-transcript-folding-telemetry sess))
                 (s0-pin? (and (string=? sys0 (hash-get (car mf) "content"))
                               (string=? s0-0 (hash-get (cadr mf) "content")))))
            (displayln "[SCENARIO-S18] msgs=" (length mf)
                       " total_chars=" tot
                       " budget=" bud
                       " s0_pinned=" s0-pin?
                       " folding_tel=" tel)
            (%lh-print-row "S18_LIVE_26B_HYSTERESIS_FOLDING" rcpt m s0-pin?)
            (%lh-check-ics-clean! "S18" sess)
            (check s0-pin? => #t)
            (check (fx<= tot bud) => #t)
            (check (fx>= (cdr (assq 'compactions tel)) 1) => #t)
            (check (fx>= (cdr (assq 'prefix-stable-turns tel)) 1) => #t)
            (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)))))
  ))
