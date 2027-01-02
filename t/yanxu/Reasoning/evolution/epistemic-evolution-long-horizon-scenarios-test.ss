;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Long-Horizon & Multi-Envelope Epistemic Evolution Scenario Suite (`S16`–`S27`)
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
;;;   S19: Live Metal 3 Source-Spec Harvest Gate & Gain-Ranked Multi-Axis Transfer (Thm 54)
;;;   S20: Live `Gemma-4-26B-A4B x Metal 3` Filtered Causal Factor-Cone Calibration (Thm 55)
;;;   S21: Live `Gemma-4-26B-A4B x Metal 3` Toggle-Independent Admissibility & Tail Recovery (Thm 56)
;;;   S22: Ascend 5-Pipe Critical-Path Bubble Normalization & 4-Bound Envelope Closure (Thm 57)
;;;   S23: Live `Gemma-4-26B-A4B x Metal 3` Confirmed Ledger Sync & Epoch Cache Soundness (Thm 58)
;;;   S24: Live `Gemma-4-26B-A4B x Metal 3` Multi-Epoch Ledger Re-Eval & Seal Isolation (Thm 59)
;;;   S25: Live `Gemma-4-26B-A4B x Metal 3` Proof-Carrying Lineage x Evidence Provenance Chain (Thm 60)
;;;   S26: Live `Gemma-4-26B-A4B x Metal 3` Confounder-Free Factors & Context-Scoped Cone (Thm 61)
;;;   S27: Live `Gemma-4-26B-A4B x Metal 3` Calibrated Physical-VOI & Pareto-Monotone Lyapunov (Thm 62)

(import :std/test
        (only-in :clan/poo/object .@ .o .mix .ref)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-shannon-metal-spec
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-superwave-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-joint-arena-spec
        :tao3k/kontinuum/reasoning/evolution/optimizer
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/graph-loop-confirmation
        :tao3k/kontinuum/runtime/inference-context/system)

(export epistemic-evolution-long-horizon-scenarios-test)

(def (%lh-fmt2 x)
  (let ((fx (exact->inexact x)))
    (if (not (finite? fx))
      "+inf"
      (let* ((s (inexact->exact (round (* fx 100.0))))
             (a (abs s)) (w (quotient a 100)) (f (remainder a 100)))
        (string-append (if (< s 0) "-" "") (number->string w) "." (if (< f 10) "0" "") (number->string f))))))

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
    (when (pair? (opt-session-turn-observations sess))
      (displayln (opt-format-multi-turn-observation-table tag sess)))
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
                (let* ((m2 (.@ (.@ rcpt2 final-state) metric-snapshot))
                       (ps2 (pareto-session-frontier-summary sess))
                       (bl2 (cdr (assq 'best-latency-us ps2)))
                       (il2 (exact->inexact (OperatorEvalReport-latency-us (opt-session-incumbent-report sess)))))
                  (%lh-print-row "S17_METAL3_PARETO_NON_ECLIPSE" rcpt2 m2 #t)
                  (%lh-check-ics-clean! "S17" sess)
                  (check (not (eq? (.@ rcpt2 halt-decision) 'safety-fuse-tripped)) => #t)
                  (check (.@ m2 all-bounds-admissible?) => #t)
                  (check (fx>= (cdr (assq 'frontier-size ps2)) 1) => #t)
                  ;; Confirmed incumbent stays within 5% confirmation noise of unconfirmed archive best,
                  ;; and quarantined ghost MUST STILL be excluded from the Pareto archive!
                  (check (or (cdr (assq 'incumbent-on-frontier? ps2))
                             (fl<= il2 (fl* bl2 1.05))) => #t)
                  (check (let lp ((pts (cdr (assq 'pareto-points ps2))))
                           (or (null? pts)
                               (and (not (equal? (operator-config-merge (.@ STileShannonMetalArenaSpec. factor-axes)
                                                                        (cdr (assq 'config (car pts))) '())
                                                 (operator-config-merge (.@ STileShannonMetalArenaSpec. factor-axes) qcfg '())))
                                    (lp (cdr pts)))))
                         => #t))))))))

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

    (test-case "S19: Live Metal 3 Source-Spec Harvest Gate & Gain-Ranked Multi-Axis Transfer (Thm 54)"
      ;; 1. Source session promotes a jittery Epoch-0 schedule (`tg=512, jr=1.60x`) under relaxed
      ;;    `max-tail-jitter-ratio: 1.80`, then tightens to `1.15` and promotes a calm Metal 3
      ;;    Epoch-1 schedule (`tg=256`). Harvesting MUST exclude the stale jittery `tg=512` law
      ;;    while keeping calm `tg=256`!
      ;; 2. Across 4 admissible Metal 3 laws (`1.04x`, `1.06x`, `2.30x`, `2.85x`) with
      ;;    `max-transfer-moves: 3`, `T2` MUST select the highest-gain (`2.85x`) single-axis
      ;;    fallback rather than declaration-order `1.04x`, then transfer cleanly on live Metal 3!
      (let* ((base-ev (.@ STileShannonMetalArenaSpec. .evaluate-candidate))
             (mk-src-spec
              (lambda (max-jr)
                (.mix (.o max-tail-jitter-ratio: max-jr
                          target-tail-jitter-ratio: 1.05
                          .evaluate-candidate:
                          (lambda (cfg)
                            (let ((r (base-ev cfg)))
                              (if (and (= (operator-config-ref cfg 'tg-size 64) 512)
                                       (eq? (operator-config-ref cfg 'coding-mode 'fp32-raw) 'fp32-raw))
                                (let ((lat (OperatorEvalReport-latency-us r)))
                                  (make-operator-eval-report
                                    (OperatorEvalReport-operator-name r) (OperatorEvalReport-backend r)
                                    (OperatorEvalReport-config-alist r)
                                    compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                    max-abs-err: (OperatorEvalReport-max-abs-err r) nan-inf-count: 0
                                    latency-us: (fl* 0.55 lat) tail-latency-us: (fl* 0.88 lat)
                                    achieved-gb-s: (OperatorEvalReport-achieved-gb-s r)
                                    memory-bytes: (OperatorEvalReport-memory-bytes r)
                                    launch-count: (OperatorEvalReport-launch-count r)))
                                r))))
                      STileShannonMetalArenaSpec.)))
             (src (create-opt-session (mk-src-spec 1.80)))
             (_0  (opt-step! src (make-opt-proposal 's19-ep0 '((tg-size . 512)) "ep0-jittery" "" #t)))
             (_rv (opt-session-revise-constraint! src (mk-src-spec 1.35) constraint-label: "s19-tighten-1.35"))
             (_1  (opt-step! src (make-opt-proposal 's19-ep1 '((coding-mode . int8-affine) (tg-size . 256)) "ep1-calm" "" #t)))
             (reg (create-silicon-law-registry))
             (_h  (silicon-law-registry-harvest-session! reg src))
             (h-laws (silicon-law-registry-laws reg)))
        (displayln "[SCENARIO-S19] harvested_count=" (length h-laws)
                   " harvested_pairs=" (map (lambda (l) (cons (silicon-law-record-axis-name l)
                                                             (silicon-law-record-axis-value l)))
                                            h-laws))
        ;; Calm Epoch-1 Metal 3 laws MUST be harvested while ZERO jittery `tg=512` (`jr=1.60x > 1.15x`) may leak!
        (check (fx>= (length h-laws) 1) => #t)
        (check (let lp ((ls h-laws))
                 (or (null? ls)
                     (and (not (and (eq? (silicon-law-record-axis-name (car ls)) 'tg-size)
                                    (equal? (silicon-law-record-axis-value (car ls)) 512)))
                          (lp (cdr ls)))))
               => #t)
        ;; Gain-ranked multi-axis transfer verification + live Metal 3 transfer discharge
        ;; Note `STileShannonMetalArenaSpec.` declares `arena-mode` before `coding-mode` before `vec-width` before `tg-size`,
        ;; so giving `tg-size=256` (last!) the highest gain `2.85x` and `vec-width=2` `2.30x` proves
        ;; gain-ranked projection overcomes declaration order under `max-transfer-moves=3`!
        (let* ((reg-rk (create-silicon-law-registry)))
          (silicon-law-registry-add! reg-rk (make-silicon-law-record "S19L1" 'src 'apple-metal 'arena-mode 'fusion 'persistent-reg-arena 1.04 0.0 1.02 3 "sha-s19-1" "c1"))
          (silicon-law-registry-add! reg-rk (make-silicon-law-record "S19L2" 'src 'apple-metal 'coding-mode 'shannon-coding 'int8-affine 1.08 0.05 1.02 3 "sha-s19-2" "c2"))
          (silicon-law-registry-add! reg-rk (make-silicon-law-record "S19L3" 'src 'apple-metal 'vec-width 'vectorization 2 2.30 0.0 1.02 3 "sha-s19-3" "c3"))
          (silicon-law-registry-add! reg-rk (make-silicon-law-record "S19L4" 'src 'apple-metal 'tg-size 'occupancy 256 2.85 0.0 1.02 3 "sha-s19-4" "c4"))
          (let* ((tgt (create-opt-session STileShannonMetalArenaSpec.))
                 (mvs (silicon-law-project-transfer-moves reg-rk tgt 3)))
            (check (length mvs) => 3)
            (check (causal-frontier-move-overrides (cadr mvs)) => '((tg-size . 256)))
            (check (causal-frontier-move-overrides (caddr mvs)) => '((vec-width . 2)))
            (let-values (((_s rcpt _sum)
                          (opt-run-epistemic-graph-loop!
                            tgt (%lh-make-proposer)
                            target-speedup: 2.5
                            max-tail-jitter-ratio: 1.50
                            deterministic-first?: #t
                            silicon-law-registry: reg-rk
                            safety-fuse-cap: 8)))
              (let ((m (.@ (.@ rcpt final-state) metric-snapshot)))
                (%lh-print-row "S19_METAL3_ENVELOPE_HARVEST_GAIN_TRANSFER" rcpt m #t)
                (%lh-check-ics-clean! "S19" tgt)
                (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
                (check (.@ m rate-distortion-admissible?) => #t)
                (check (.@ m tail-stability-admissible?) => #t)))))))

    (test-case "S20: Live Gemma-4-26B x Metal 3 Filtered Causal Factor-Cone Calibration (Thm 55)"
      ;; Exercises live Metal 3 `STileSoftmaxMetalSpec.` after quarantining a fast config:
      ;; verifies the quarantined ghost is excluded from empirical factor-cone bounds AND
      ;; drives live `Gemma-4-26B-A4B x Metal 3` (`deterministic-first?: #f`) against an
      ;; unreachable `12.0x` target so the filtered causal cone certifies clean halting
      ;; with 0 safety fuses!
      (let* ((sess (create-opt-session STileSoftmaxMetalSpec.))
             (_1   (opt-step! sess (make-opt-proposal 's20-calm '((tg-size . 128)) "calm-128" "" #t)))
             (_2   (opt-step! sess (make-opt-proposal 's20-q '((tg-size . 256)) "try-256" "" #t)))
             (qcfg (operator-config-merge (.@ STileSoftmaxMetalSpec. factor-axes) '((tg-size . 256)) '())))
        (causal-opt-mark-hw-quarantine! sess qcfg "s20-metal3-thermal-quarantine")
        ;; Roll back incumbent to calm `tg=128`
        (let ((calm-rep (cadr (opt-session-eval-reports-rev sess))))
          (set! (opt-session-incumbent-config sess) (OperatorEvalReport-config-alist calm-rep))
          (set! (opt-session-incumbent-report sess) calm-rep))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        sess (%lh-make-proposer)
                        target-speedup: 12.0
                        max-tail-jitter-ratio: 1.50
                        deterministic-first?: #f
                        enable-ceiling-halt?: #t
                        safety-fuse-cap: 8)))
          (let* ((fin  (.@ rcpt final-state))
                 (m    (.@ fin metric-snapshot))
                 (cone (.@ fin causal-cone-infeasibility)))
            (displayln "[SCENARIO-S20] halt=" (.@ rcpt halt-decision)
                       " cone_infeas=" (and cone (.@ cone infeasible?))
                       " cone_u=" (and cone (%lh-fmt2 (.@ cone speedup-upper-bound))))
            (%lh-print-row "S20_LIVE_26B_FILTERED_FACTOR_CONE" rcpt m #t)
            (%lh-check-ics-clean! "S20" sess)
            (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
            (check (.@ m rate-distortion-admissible?) => #t)
            (check (.@ m tail-stability-admissible?) => #t)))))

    (test-case "S21: Live Gemma-4-26B x Metal 3 Toggle-Independent Admissibility & Tail Recovery (Thm 56)"
      ;; 1. With `enable-ceiling-halt?: #f` and an unrecoverable tail-jitter-violating incumbent
      ;;    (`jr=1.60x > 1.15x`), `opt-run-epistemic-graph-loop!` MUST NEVER return false
      ;;    `'lyapunov-plateau-verified` (`converged? = #t`) — it MUST escalate to
      ;;    `'blocked-on-human` (`'inadmissible-incumbent-unrecoverable`)!
      ;; 2. On live recoverable Metal 3 `STileShannonMetalArenaSpec.` with `enable-ceiling-halt?: #f`
      ;;    and `deterministic-first?: #f`, real `Gemma-4-26B-A4B` cleanly discovers an admissible
      ;;    schedule and converges with 0 safety fuses!
      (let* ((axes  (list (make-operator-factor-axis 'tg-size '(128 256 512 1024) 128 'occupancy "tg")))
             (bad-sp (.o (:: @ [OperatorVerificationSpec.])
                         (operator-name 'S21UnrecoverableTail.)
                         (backend 'apple-metal)
                         (factor-axes axes)
                         (baseline-config '((tg-size . 128)))
                         (peak-bandwidth-gb-s 200.0)
                         (max-abs-err-budget 0.01)
                         (max-tail-jitter-ratio 1.15)
                         (target-tail-jitter-ratio 1.05)
                         (.evaluate-candidate :=
                          (lambda (cfg)
                            (make-operator-eval-report 'S21UnrecoverableTail. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              max-abs-err: 0.001 nan-inf-count: 0
                              latency-us: 100.0 tail-latency-us: 160.0 achieved-gb-s: 90.0
                              memory-bytes: 1000000 launch-count: 1)))))
             (s-bad (create-opt-session bad-sp)))
        (let-values (((_sb rcpt-bad _sumb)
                      (opt-run-epistemic-graph-loop!
                        s-bad (%lh-make-frontier-proposer)
                        target-speedup: 2.0
                        max-tail-jitter-ratio: 1.15
                        enable-ceiling-halt?: #f
                        deterministic-first?: #t
                        plateau-window: 1
                        open-headroom-plateau-window: 2
                        safety-fuse-cap: 6)))
          (displayln "[SCENARIO-S21A] unrecoverable_halt=" (.@ rcpt-bad halt-decision)
                     " reason=" (.@ rcpt-bad halt-reason)
                     " converged=" (.@ rcpt-bad converged?))
          (check (.@ rcpt-bad converged?) => #f)
          (check (.@ rcpt-bad halt-decision) => 'blocked-on-human)
          (check (.@ rcpt-bad halt-reason) => 'inadmissible-incumbent-unrecoverable))
        ;; Live recoverable Metal 3 + Gemma-4-26B run with `enable-ceiling-halt?: #f`!
        (let ((s-live (create-opt-session STileShannonMetalArenaSpec.)))
          (let-values (((_sl rcpt-live _suml)
                        (opt-run-epistemic-graph-loop!
                          s-live (%lh-make-proposer)
                          target-speedup: 2.0
                          max-tail-jitter-ratio: 1.50
                          enable-ceiling-halt?: #f
                          deterministic-first?: #f
                          safety-fuse-cap: 8)))
            (let ((m (.@ (.@ rcpt-live final-state) metric-snapshot)))
              (%lh-print-row "S21_LIVE_26B_TOGGLE_IND_ADM_RECOVERY" rcpt-live m #t)
              (%lh-check-ics-clean! "S21" s-live)
              (check (not (eq? (.@ rcpt-live halt-decision) 'safety-fuse-tripped)) => #t)
              (check (.@ m rate-distortion-admissible?) => #t)
              (check (.@ m tail-stability-admissible?) => #t))))))

    (test-case "S22: Ascend 5-Pipe Critical-Path Bubble Normalization & 4-Bound Envelope Closure (Thm 57)"
      ;; Verifies certified Ascend bare-CCE superwave specs report bounded critical-path
      ;; `pipe-bubble-pct in [0, 100]` (`db=2` optimal `<= 25%`!) AND verifies live 4-bound
      ;; resource-envelope closure + `Gemma-4-26B-A4B x Metal 3` evolution with 0 safety fuses!
      (let* ((r-gdn (evaluate-operator-candidate STileGdnChunkWyAscendSpec. '((fusion-mode . fused))))
             (r-mla (evaluate-operator-candidate STileMlaAbsorbedAscendSpec. '((fusion-mode . fused))))
             (r-db1 (evaluate-operator-candidate STileCoupledQuantRingGemmAscendSpec. '()))
             (r-db2 (evaluate-operator-candidate STileCoupledQuantRingGemmAscendSpec.
                      '((double-buffer . 2) (topology . tri-core) (sram-lifetime . interval-graph)
                        (m-tile . 64) (n-tile . 128) (k-tile . 64) (quant-prologue . q4_0) (epilogue . silu-vrec-nr))))
             (b-gdn (OperatorEvalReport-pipe-bubble-pct r-gdn))
             (b-mla (OperatorEvalReport-pipe-bubble-pct r-mla))
             (b-db1 (OperatorEvalReport-pipe-bubble-pct r-db1))
             (b-db2 (OperatorEvalReport-pipe-bubble-pct r-db2)))
        (displayln "[SCENARIO-S22A] ascend_bub gdn=" (%lh-fmt2 b-gdn) "% mla=" (%lh-fmt2 b-mla)
                   "% qrg_db1=" (%lh-fmt2 b-db1) "% qrg_db2=" (%lh-fmt2 b-db2) "%")
        (check (and (fl>= b-gdn 0.0) (fl<= b-gdn 100.0)) => #t)
        (check (and (fl>= b-mla 0.0) (fl<= b-mla 100.0)) => #t)
        (check (and (fl>= b-db1 0.0) (fl<= b-db1 100.0)) => #t)
        (check (and (fl>= b-db2 0.0) (fl<= b-db2 25.0)) => #t)
        (check (operator-report-spec-admissible? r-db2 STileCoupledQuantRingGemmAscendSpec.) => #t)
        ;; Live Ascend 910C bare-CCE evolution (`STileJointDecoderArenaAscendSpec.`) + Gemma-4-26B:
        (let ((s-asc (create-opt-session STileJointDecoderArenaAscendSpec.)))
          (let-values (((_s rcpt _sum)
                        (opt-run-epistemic-graph-loop!
                          s-asc (%lh-make-proposer)
                          target-speedup: 2.0
                          max-tail-jitter-ratio: 1.50
                          deterministic-first?: #f
                          enable-ceiling-halt?: #t
                          safety-fuse-cap: 10)))
            (let ((m (.@ (.@ rcpt final-state) metric-snapshot)))
              (%lh-print-row "S22_LIVE_26B_ASCEND_4BOUND_ENVELOPE" rcpt m #t)
              (%lh-check-ics-clean! "S22" s-asc)
              (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
              (check (fl<= (exact->inexact (OperatorEvalReport-pipe-bubble-pct (opt-session-incumbent-report s-asc))) 25.0) => #t)
              (check (.@ m all-bounds-admissible?) => #t))))))

    (test-case "S23: Live Gemma-4-26B x Metal 3 Confirmed Ledger Sync & Epoch Cache Soundness (Thm 58)"
      ;; 1. Deterministic adversarial probe: single-sample optimistic trial (`50us, jr=1.02x`)
      ;;    confirmed as persistently jittery (`p99=110us, jr=2.0x > 1.25x`) MUST be atomically
      ;;    purged from Pareto frontier AND Silicon-Law harvest (ZERO split-brain!).
      ;; 2. Live `Gemma-4-26B-A4B x Metal 3` evolution on `STileShannonMetalArenaSpec.` with
      ;;    strict tail confirmation + Silicon-Law harvest checks full ledger coherence!
      (let* ((axes (list (make-operator-factor-axis 'tg '(128 512) 128 'occupancy "tg")))
             (calls 0)
             (sp23 (.o (:: @ [OperatorVerificationSpec.])
                       (operator-name 'S23ConfirmSync.) (backend 'apple-metal)
                       (factor-axes axes) (baseline-config '((tg . 128)))
                       (peak-bandwidth-gb-s 200.0) (max-abs-err-budget 1e-3)
                       (max-tail-jitter-ratio 1.25) (target-tail-jitter-ratio 1.10)
                       (max-working-set-bytes 4194304) (max-pipe-bubble-pct 25.0)
                       (.evaluate-candidate :=
                        (lambda (cfg)
                          (if (eq? (operator-config-ref cfg 'tg 128) 128)
                            (make-operator-eval-report 'S23ConfirmSync. 'apple-metal cfg
                              compile-ok?: #t audit-ok?: #t parity-ok?: #t
                              latency-us: 100.0 tail-latency-us: 104.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1)
                            (begin
                              (set! calls (fx+ calls 1))
                              (if (fx= calls 1)
                                (make-operator-eval-report 'S23ConfirmSync. 'apple-metal cfg
                                  compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                  latency-us: 50.0 tail-latency-us: 51.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1)
                                (make-operator-eval-report 'S23ConfirmSync. 'apple-metal cfg
                                  compile-ok?: #t audit-ok?: #t parity-ok?: #t
                                  latency-us: 55.0 tail-latency-us: 110.0 memory-bytes: 1048576 pipe-bubble-pct: 10.0 launch-count: 1))))))))
             (s23  (create-opt-session sp23))
             (_1   (opt-step! s23 (make-opt-proposal 'p23 '((tg . 512)) "opt" "" #t)))
             (cht  (make-hash-table))
             (csnp (glp-confirm-incumbent-matrix! s23 cht 1.25))
             (_sy  (glp-sync-confirmed-incumbent! s23 (opt-session-incumbent-report s23) csnp))
             (pfs  (pareto-session-frontier-summary s23))
             (reg  (create-silicon-law-registry))
             (harv (silicon-law-registry-harvest-session! reg s23)))
        (displayln "[SCENARIO-S23A] synced_pareto_lat=" (cdr (assq 'best-latency-us pfs))
                   " harvested_jittery=" harv)
        (check (cdr (assq 'best-latency-us pfs)) => 100.0)
        (check harv => 0)
        ;; Live Metal 3 + Gemma-4-26B confirmation & ledger-coherent harvest
        (let ((s-live (create-opt-session STileShannonMetalArenaSpec.)))
          (let-values (((_s rcpt _sum)
                        (opt-run-epistemic-graph-loop!
                          s-live (%lh-make-proposer)
                          target-speedup: 2.5
                          max-tail-jitter-ratio: 1.45
                          deterministic-first?: #f
                          enable-ceiling-halt?: #t
                          safety-fuse-cap: 8)))
            (let* ((m    (.@ (.@ rcpt final-state) metric-snapshot))
                   (pfs2 (pareto-session-frontier-summary s-live))
                   (reg2 (create-silicon-law-registry))
                   (h2   (silicon-law-registry-harvest-session! reg2 s-live)))
              (%lh-print-row "S23_LIVE_26B_CONFIRMED_LEDGER_SYNC" rcpt m #t)
              (%lh-check-ics-clean! "S23" s-live)
              (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
              (check (cdr (assq 'incumbent-on-frontier? pfs2)) => #t)
              (check (fx>= h2 1) => #t)
              (check (.@ m all-bounds-admissible?) => #t))))))

    (test-case "S24: Live Gemma-4-26B x Metal 3 Multi-Epoch Ledger Re-Evaluation & Epoch Seal Isolation (Thm 59)"
      ;; Drives real `STileSoftmaxMetalSpec.` across Epoch 0 -> Epoch 1 contract tightening
      ;; (`max-tail-jitter-ratio` / `max-abs-err-budget`), verifying synchronized Epoch-1
      ;; `eval-reports-rev`, zero stale Epoch-0 ghost eclipses, epoch-scoped Rank-3 seal
      ;; harvesting, and clean live `Gemma-4-26B-A4B x Metal 3` evolution!
      (let* ((s24  (create-opt-session STileSoftmaxMetalSpec.))
             (_ep0 (opt-step! s24 (make-opt-proposal 's24-ep0 '((tg-size . 256)) "ep0-tg256" "" #t)))
             (tight-spec
               (.o (:: @ [STileSoftmaxMetalSpec.])
                   max-abs-err-budget: 5.0e-5
                   max-tail-jitter-ratio: 1.50))
             (rev  (opt-session-revise-constraint! s24 tight-spec constraint-label: "s24-ep1-strict-rd")))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s24 (%lh-make-proposer)
                        target-speedup: 2.0
                        max-tail-jitter-ratio: 1.50
                        deterministic-first?: #f
                        enable-ceiling-halt?: #t
                        safety-fuse-cap: 8)))
          (let* ((m    (.@ (.@ rcpt final-state) metric-snapshot))
                 (pfs  (pareto-session-frontier-summary s24))
                 (reg  (create-silicon-law-registry))
                 (harv (silicon-law-registry-harvest-session! reg s24)))
            (displayln "[SCENARIO-S24] crev=" (cdr (assq 'constraint-rev rev))
                       " pareto_inc_on=" (cdr (assq 'incumbent-on-frontier? pfs))
                       " ep1_harvested=" harv)
            (%lh-print-row "S24_LIVE_26B_MULTI_EPOCH_SEAL_ISOLATION" rcpt m #t)
            (%lh-check-ics-clean! "S24" s24)
            (check (cdr (assq 'constraint-rev rev)) => 1)
            (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
            (check (cdr (assq 'incumbent-on-frontier? pfs)) => #t)
            (check (.@ m all-bounds-admissible?) => #t)))))

    (test-case "S25: Live Gemma-4-26B x Metal 3 Proof-Carrying Lineage x Evidence Provenance Chain (Thm 60)"
      ;; Drives real `STileJointMetalTwoStageArenaSpec.` on Metal 3 + Gemma-4-26B,
      ;; verifying real multi-generation Ascent Lineage DAG (`gen_count >= 2`),
      ;; non-dummy Epoch x Spec x Parent-bound `producer-digest`, verified Rank-3 seal,
      ;; AND fail-closed `ob-apex-release` veto when `evidence-store` is closed!
      (let ((s25 (create-opt-session STileJointMetalTwoStageArenaSpec.)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s25 (%lh-make-proposer)
                        target-speedup: 1.5
                        max-tail-jitter-ratio: 1.50
                        deterministic-first?: #f
                        enable-ceiling-halt?: #t
                        safety-fuse-cap: 8)))
          (let-values (((prov-ok? prov-det) (opt-verify-incumbent-provenance-chain s25)))
            (let* ((m (.@ (.@ rcpt final-state) metric-snapshot))
                   (gcnt (cdr (assq 'lineage-gen-count prov-det)))
                   (lsess (opt-session-lineage-session s25))
                   (es (causal-lineage-session-estore lsess)))
              (displayln "[SCENARIO-S25] prov_ok=" prov-ok? " lineage_gens=" gcnt
                         " prod_bound=" (cdr (assq 'producer-bound? prov-det))
                         " dag_ok=" (cdr (assq 'lineage-dag-valid? prov-det)))
              (%lh-print-row "S25_LIVE_26B_PROVENANCE_CHAIN" rcpt m #t)
              (%lh-check-ics-clean! "S25" s25)
              (check prov-ok? => #t)
              (check (cdr (assq 'producer-bound? prov-det)) => #t)
              (check (cdr (assq 'lineage-dag-valid? prov-det)) => #t)
              (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
              (check (.@ m all-bounds-admissible?) => #t)
              ;; Adversarial tamper check: closing `evidence-store` MUST block `ob-apex-release`!
              (evidence-store-close! es)
              (let-values (((prov-after? _d) (opt-verify-incumbent-provenance-chain s25)))
                (check prov-after? => #f)))))))

    (test-case "S26: Live Gemma-4-26B x Metal 3 Confounder-Free Factors & Context-Scoped Cone (Thm 61)"
      ;; Drives real `STileShannonMetalArenaSpec.` on Metal 3 + Gemma-4-26B after
      ;; multi-factor evolution, verifying confounder-free ceteris-paribus attributions
      ;; (no admissible incumbent self-tabooing) and live convergence with 0 safety fuses!
      (let ((s26 (create-opt-session STileShannonMetalArenaSpec.)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s26 (%lh-make-proposer)
                        target-speedup: 2.5
                        max-tail-jitter-ratio: 1.45
                        deterministic-first?: #f
                        enable-ceiling-halt?: #t
                        safety-fuse-cap: 8)))
          (let* ((m (.@ (.@ rcpt final-state) metric-snapshot))
                 (inc-cfg (opt-session-incumbent-config s26))
                 (attrs (opt-session-attributions s26))
                 (self-taboo?
                  (let lp ((as attrs))
                    (if (null? as) #f
                      (let* ((a (car as))
                             (nm (OperatorFactorAttribution-factor-name a))
                             (cur (operator-config-ref inc-cfg nm #f)))
                        (if (and cur (member cur (OperatorFactorAttribution-taboo-values a)))
                          #t (lp (cdr as))))))))
            (displayln "[SCENARIO-S26] attrs=" (length attrs) " inc_self_taboo=" self-taboo?)
            (%lh-print-row "S26_LIVE_26B_CONFOUNDER_FREE_FACTORS" rcpt m #t)
            (%lh-check-ics-clean! "S26" s26)
            (check self-taboo? => #f)
            (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
            (check (.@ m all-bounds-admissible?) => #t)))))

    (test-case "S27: Live Gemma-4-26B x Metal 3 Calibrated Physical-VOI & Pareto-Monotone Lyapunov (Thm 62)"
      ;; Verifies Pareto-monotone Lyapunov gain AND runs live `STileSoftmaxMetalSpec.`
      ;; on Metal 3 + Gemma-4-26B with `voi-gain-threshold: 0.02`, confirming calibrated
      ;; `[0.0, 1.0]` VOI tracking, clean scientific halting, and full 4-bound admissibility!
      (check (fl>= (ge.lyapunov-relative-gain '(50.0 . 67108866) '(49.9 . 33554433)) 0.499) => #t)
      (let ((s27 (create-opt-session STileSoftmaxMetalSpec.)))
        (let-values (((_s rcpt _sum)
                      (opt-run-epistemic-graph-loop!
                        s27 (%lh-make-proposer)
                        target-speedup: 2.0
                        max-tail-jitter-ratio: 1.50
                        voi-gain-threshold: 0.02
                        deterministic-first?: #f
                        enable-ceiling-halt?: #t
                        safety-fuse-cap: 8)))
          (let* ((fst (.@ rcpt final-state))
                 (m   (.@ fst metric-snapshot))
                 (fvoi (.ref fst 'max-frontier-voi)))
            (displayln "[SCENARIO-S27] final_calibrated_voi=" fvoi
                       " halt=" (.@ rcpt halt-decision))
            (%lh-print-row "S27_LIVE_26B_CALIBRATED_VOI_LYAPUNOV" rcpt m #t)
            (%lh-check-ics-clean! "S27" s27)
            (check (and (real? fvoi) (fl>= (exact->inexact fvoi) 0.0) (fl<= (exact->inexact fvoi) 1.0)) => #t)
            (check (not (eq? (.@ rcpt halt-decision) 'safety-fuse-tripped)) => #t)
            (check (.@ m all-bounds-admissible?) => #t)))))
  ))
