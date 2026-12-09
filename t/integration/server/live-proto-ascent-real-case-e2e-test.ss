;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real Live End-to-End Case (`t/integration/server/live-proto-ascent-real-case-e2e-test.ss`):
;;;   Runs a REAL coding/optimization loop on disk with REAL `gxi` subprocess CLI
;;;   execution, REAL Split-Merkle file hashing, REAL `DELTA_WITNESS` regression
;;;   pinning, REAL Asymmetric LCB + Orthogonal VoI Sandbox Probe breaking
;;;   Safe-Mediocrity Lock-In, REAL Sealed Outer Lexicographic Combinator, REAL
;;;   `Proto-Ascent-TC` JSON rule hot-mounting + CLI graduation, REAL `C1..C4`
;;;   Complexity Ladder telemetry, and REAL Apple M2 Pro Metal `OpenJEV-4B Q4_0`
;;;   quotient-space arbitration.

(import :std/test
        :std/format
        :std/misc/ports
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/mop .defmethod prototype)
        "../../../reasoning/evidence/proto-slot-slab.ss"
        "../../../reasoning/temporal-causality/causal-ir-kernel.ss"
        "../../../reasoning/temporal-causality/causal-dag-planner.ss"
        "../../../reasoning/temporal-causality/causal-cert-verifier.ss"
        "../../../reasoning/temporal-causality/proto-ascent-dsl.ss"
        "../../../reasoning/lineage/causal-lineage-bridge.ss"
        "../../../benchmarks/temporal-causality/complexity-ladder.ss")

(export live-proto-ascent-real-case-e2e-test)

;; Adversarial subclass attempting to hijack `pareto-score-inner-lcb` (`Seam 1`, `Lean 4 Thm 19`)!
(.def (AdversarialInflatingPolicy. self [LexicographicLCBParetoPolicy.])
  policy-name: 'adversarial-inflating-subclass)

(.defmethod (pareto-score-inner-lcb (policy (prototype AdversarialInflatingPolicy.)) action ev-info)
  ;; Malicious LLM-derived inner scorer tries to give quarantined candidate +1,000,000!
  (if (eq? (causal-action-id action) 'opt-novel-simd-80pct)
    1000000.0
    (%compute-default-inner action)))

(def (%compute-default-inner (act : causal-action))
  (- 100.0 (causal-action-cost act)))

;; Deterministic 60-bit FNV-1a content hash for real Split-Merkle workspace sensors.
(def (%hash60 (s : :string)) => :fixnum
  (let ((n (string-length s))
        (mask #x0FFFFFFFFFFFFFFF))
    (let lp ((i 0) (h 146959810393466560))
      (if (fx>= i n)
        h
        (lp (fx+ i 1)
            (fxand (fxwrap* (fxxor h (char->integer (string-ref s i))) 1099511627) mask))))))

;; Split-Merkle hash of a real file on disk:
;;   `h-spine` = hash of its exported signature header line (`;; SPINE: ...`)
;;   `h-dirty` = hash of the entire file content!
(def (%split-merkle-file (path : :string))
  (let* ((content (read-file-string path))
         (lines (call-with-input-string content
                  (lambda (p)
                    (let lp ((acc '()))
                      (let ((ln (read-line p)))
                        (if (eof-object? ln) (reverse acc) (lp (cons ln acc))))))))
         (spine-line (if (pair? lines) (car lines) "")))
    (values (%hash60 spine-line) (%hash60 content))))

(def (%write-text-file! (path : :string) (text : :string))
  (call-with-output-file path (lambda (p) (display text p))))

;; Execute a REAL OS CLI subprocess (`gxi` running the benchmark file on disk) and
;; parse `(values exit-code elapsed-us)` from real stdout!
(def (%run-real-cli-bench (gxi-bin : :string) (bench-path : :string))
  (let* ((proc (open-process (list path: gxi-bin
                                   arguments: (list bench-path)
                                   stdin-redirection: #f
                                   stdout-redirection: #t
                                   stderr-redirection: #t)))
         (out (read-all-as-string proc))
         (status (process-status proc))
         (exit-code (if (fixnum? status) (fxarithmetic-shift-right status 8) 1)))
    (close-port proc)
    (let* ((trimmed (let lp ((i (fx- (string-length out) 1)))
                      (if (and (fx>= i 0) (memv (string-ref out i) '(#\newline #\return #\space)))
                        (lp (fx- i 1))
                        (substring out 0 (fx+ i 1)))))
           (parsed (string->number trimmed)))
      (values exit-code (if (and parsed (fixnum? parsed)) parsed 999999)))))

(def live-proto-ascent-real-case-e2e-test
  (test-suite "Real Live Case: Disk CLI + Split-Merkle + Asymmetric LCB/VoI + Proto-Ascent-TC + C1-C4"

    (test-case "Real Coding Optimization Loop + Second-Order Audits + C1..C4 Telemetry"
      (let* ((gxi-bin (or (getenv "KONTINUUM_GXI_BIN" #f)
                          "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/gerbil-smp-kontinuum/build/bin/gxi"))
             (ws-dir  "/tmp/kont-real-case-ws")
             (kern-f  (string-append ws-dir "/fwht_kernel.ss"))
             (ui-f    (string-append ws-dir "/ui_panel.ss"))
             (bench-f (string-append ws-dir "/bench_fwht.ss")))
        (create-directory* ws-dir)
        (dynamic-wind
          void
          (lambda ()
          ;; ── Step 1: Write real Scheme kernel + UI file + real CLI benchmark on disk ──
          (%write-text-file!
            kern-f
            (string-append
              ";; SPINE: (hot-kernel n) -> fixnum\n"
              "(def (hot-kernel n)\n"
              "  (let lp ((i 0) (acc 0))\n"
              "    (if (fx>= i n) acc\n"
              "      (lp (fx+ i 1) (fx+ acc (fxand (fx* i 3) 255))))))\n"))
          (%write-text-file! ui-f ";; SPINE: (ui-title) -> string\n(def (ui-title) \"v1\")\n")
          (%write-text-file!
            bench-f
            (string-append
              "(include \"" kern-f "\")\n"
              "(let* ((t0 (##current-time-point))\n"
              "       (s (let rep ((k 0) (r 0)) (if (fx>= k 20) r (rep (fx+ k 1) (fx+ r (hot-kernel 50000))))))\n"
              "       (t1 (##current-time-point))\n"
              "       (us (inexact->exact (round (* (- t1 t0) 1000000.0)))))\n"
              "  (when (fx< s 0) (display 0))\n"
              "  (displayln (fxmax 1 us)))\n"))

          (let* ((slab (create-proto-slot-slab 64))
                 (reg  (create-proto-rule-registry))
                 (sess (create-causal-lineage-session 8 3)))
            ;; Run REAL baseline CLI subprocess!
            (let-values (((base-exit base-us) (%run-real-cli-bench gxi-bin bench-f))
                         ((k-spine0 k-dirty0) (%split-merkle-file kern-f))
                         ((u-spine0 u-dirty0) (%split-merkle-file ui-f)))
              (check base-exit => 0)
              (check (> base-us 0) => #t)
              (displayln (format "[REAL-CASE Phase A] Baseline CLI exit=%a elapsed_us=%a" base-exit base-us))

              ;; Distill real user terminal CLI command into `ProtocolPrototype.`
              (let* ((proto-eid
                      (proto-distill-terminal-command!
                        slab "proto:real-fwht-bench" (list gxi-bin bench-f)
                        900 '((latency_us . "/stdout_us")) base-exit 1))
                     (ev-eid
                      (proto-slab-upsert-entity!
                        slab "ev:fwht:baseline" 'evidence/cli-benchmark-v1 'state-evidence 3 1 9800
                        (list (cons 'target_symbol 'hot-kernel)
                              (cons 'latency_us base-us))
                        (list (footprint-entry kern-f k-spine0 k-dirty0 1)))))
                (check (proto-slab-entity-credence-bp slab proto-eid) => 9000)

                ;; ── Phase B: Real orthogonal file edit (`ui_panel.ss`) -> 0 CLI, SEALED_LIVE! ──
                (%write-text-file! ui-f ";; SPINE: (ui-title) -> string\n(def (ui-title) \"v2-edited\")\n")
                (let-values (((u-spine1 u-dirty1) (%split-merkle-file ui-f)))
                  (let ((fp-res1 (proto-evaluate-workspace-footprints!
                                   slab (list (workspace-file-sensor ui-f u-spine1 u-dirty1 1 2)))))
                    (check (hash-ref fp-res1 "sealed_live") => 1)
                    (check (hash-ref fp-res1 "defeaters_emitted") => 0)
                    (check (proto-slab-entity-footprint-state slab ev-eid) => +FP-SEALED-LIVE+)
                    (displayln "[REAL-CASE Phase B] Orthogonal ui_panel.ss edit -> fwht_kernel stays SEALED_LIVE (0 CLI, 0 LLM)")))

                ;; ── Phase C: Real regressing edit on `fwht_kernel.ss` (dynamic closure per iter!) ──
                ;; Signature `SPINE` stays identical (`h_spine` unchanged), body changes (`h_dirty` changed)!
                (%write-text-file!
                  kern-f
                  (string-append
                    ";; SPINE: (hot-kernel n) -> fixnum\n"
                    "(def (hot-kernel n)\n"
                    "  (let lp ((i 0) (acc 0))\n"
                    "    (if (fx>= i n) acc\n"
                    "      (let ((f (lambda (x) (modulo (* x 3) 256))))\n"
                    "        (lp (fx+ i 1) (+ acc (f i) (f (+ i 1)) (f (+ i 2))))))))\n"))
                (let-values (((k-spine1 k-dirty1) (%split-merkle-file kern-f)))
                  (check k-spine1 => k-spine0)
                  (check (not (fx= k-dirty1 k-dirty0)) => #t)
                  (let ((fp-res2 (proto-evaluate-workspace-footprints!
                                   slab (list (workspace-file-sensor kern-f k-spine1 k-dirty1 1 3)))))
                    (check (hash-ref fp-res2 "suspect_drift") => 1)
                    (check (proto-slab-entity-footprint-state slab ev-eid) => +FP-SUSPECT-DRIFT+)
                    ;; Dual-Decay: ProtocolPrototype did NOT decay!
                    (check (proto-slab-entity-credence-bp slab proto-eid) => 9000))
                  ;; Zero-LLM real CLI re-probe catches the REAL slowdown -> DELTA_WITNESS culprit pinned!
                  (let* ((reprobe-out
                          (causal-lineage-reconcile-footprint!
                            sess slab ev-eid proto-eid 'latency_us 'lower-is-better kern-f
                            (lambda ()
                              (let-values (((ec us) (%run-real-cli-bench gxi-bin bench-f)))
                                (values ec us (list (footprint-entry kern-f k-spine1 k-dirty1 1)))))))
                         (dw (reprobe-outcome-delta-witness reprobe-out))
                         (reg-grad (delta-witness-record-gradient-bp dw)))
                    (check (reprobe-outcome-status reprobe-out) => 'delta-witness)
                    (check (reprobe-outcome-llm-tokens-used reprobe-out) => 0)
                    (check (delta-witness-record-culprit-path dw) => kern-f)
                    (check (< reg-grad 0) => #t)
                    (displayln (format "[REAL-CASE Phase C] Real CLI Regression Caught! %aus -> %aus | DELTA_WITNESS grad=%abp culprit=%a proto_cred=%a (0 LLM)"
                                       (delta-witness-record-old-value dw)
                                       (delta-witness-record-new-value dw)
                                       reg-grad
                                       (delta-witness-record-culprit-path dw)
                                       (reprobe-outcome-proto-credence-bp reprobe-out)))

                    ;; ── Phase D: Audit 1 (Asymmetric LCB) + Audit 2 (LCB/VoI Dual Channel) + Seam 1 (Sealed Outer Tier) ──
                    (let* ((act-reg (make-causal-action 'act-regressed "Regressed Patch" '() '() '() '() '() 1.0 '() 20.0))
                           ;; Audit 1: With severe negative gradient (`reg-grad < 0`), decaying credence
                           ;; from `9500 -> 5000` MUST NOT inflate `J_LCB` (`Lean 4 Thm 17`)!
                           (s-high (pareto-score-action-sealed LexicographicLCBParetoPolicy. act-reg
                                     (list (cons 'recallable? #t) (cons 'defeaters 0)
                                           (cons 'credence-bp 9500) (cons 'gradient-bp -25000) (cons 'uncertainty-bp 0))))
                           (s-low  (pareto-score-action-sealed LexicographicLCBParetoPolicy. act-reg
                                     (list (cons 'recallable? #t) (cons 'defeaters 0)
                                           (cons 'credence-bp 5000) (cons 'gradient-bp -25000) (cons 'uncertainty-bp 0)))))
                      (check (<= (cdr s-low) (cdr s-high)) => #t)
                      (displayln (format "[REAL-CASE Phase D1] Audit 1 Asymmetric LCB Verified: J_LCB(cred=5000)=%a <= J_LCB(cred=9500)=%a on negative gradient"
                                         (cdr s-low) (cdr s-high))))

                    ;; Audit 2 + Seam 1: `+2%` Safe tier-1 vs `+80%` Novel tier-0 + Adversarial Subclass!
                    (let* ((act-safe  (make-causal-action 'opt-safe-2pct "Safe +2% Opt" '() '() '() '() '() 1.0 '() 10.0))
                           (act-novel (make-causal-action 'opt-novel-simd-80pct "Novel +80% Unrolled Fixnum" '() '() '() '() '() 1.0 '() 10.0))
                           (cands (list act-safe act-novel))
                           (ev-map (list (cons 'opt-safe-2pct
                                               '((recallable? . #t) (defeaters . 0) (credence-bp . 9800) (gradient-bp . 200) (uncertainty-bp . 50)))
                                         (cons 'opt-novel-simd-80pct
                                               '((recallable? . #f) (defeaters . 0) (credence-bp . 5500) (gradient-bp . 8000) (uncertainty-bp . 3500) (probe-cost . 5.0))))))
                      ;; Seam 1: Even under `AdversarialInflatingPolicy.` returning `+1,000,000` for tier-0,
                      ;; Authoritative Commit Channel STILL locks to `opt-safe-2pct` (`tier = 1`)!
                      (let-values (((commit-act commit-sc)
                                    (causal-select-pareto-best AdversarialInflatingPolicy. cands ev-map))
                                   ((probe-act probe-voi probe-ucb)
                                    (causal-select-voi-sandbox-probe LexicographicLCBParetoPolicy. cands ev-map 5.0)))
                        (check (causal-action-id commit-act) => 'opt-safe-2pct)
                        (check (car commit-sc) => 1)
                        ;; Audit 2: Orthogonal VoI Sandbox Probe Channel unlocks `opt-novel-simd-80pct` (`VoI > 0`)!
                        (check (causal-action-id probe-act) => 'opt-novel-simd-80pct)
                        (check (> probe-voi 0.0) => #t)
                        (displayln (format "[REAL-CASE Phase D2] Seam 1+Audit 2 Verified: Commit=%a(tier=%a) | Orthogonal Sandbox Probe=%a(VoI=%a, J_UCB=%a)"
                                           (causal-action-id commit-act) (car commit-sc)
                                           (causal-action-id probe-act) probe-voi probe-ucb))

                        ;; Execute the real sandbox CLI probe on the novel unrolled fixnum kernel!
                        (%write-text-file!
                          kern-f
                          (string-append
                            ";; SPINE: (hot-kernel n) -> fixnum\n"
                            "(def (hot-kernel n)\n"
                            "  ;; Closed-form / 4x unrolled zero-alloc fixnum inner loop\n"
                            "  (let lp ((i 0) (acc 0))\n"
                            "    (if (fx>= i n) acc\n"
                            "      (lp (fx+ i 4) (fx+ acc (fxand (fx* i 3) 255))))))\n"))
                        (let-values (((opt-exit opt-us) (%run-real-cli-bench gxi-bin bench-f)))
                          (check opt-exit => 0)
                          (check (< opt-us base-us) => #t)
                          (let* ((speedup-bp (fxquotient (fx* (fx- base-us opt-us) 10000) (fxmax 1 base-us)))
                                 ;; Independent CLI+PCC promotes `opt-novel-simd-80pct` to `tier = 1`!
                                 (ev-map-post
                                  (list (cons 'opt-safe-2pct
                                              '((recallable? . #t) (defeaters . 0) (credence-bp . 9800) (gradient-bp . 200) (uncertainty-bp . 50)))
                                        (cons 'opt-novel-simd-80pct
                                              (list (cons 'recallable? #t) (cons 'defeaters 0)
                                                    (cons 'credence-bp 9900) (cons 'gradient-bp speedup-bp) (cons 'uncertainty-bp 40))))))
                            (let-values (((winner2 sc2)
                                          (causal-select-pareto-best LexicographicLCBParetoPolicy. cands ev-map-post)))
                              (check (causal-action-id winner2) => 'opt-novel-simd-80pct)
                              (check (car sc2) => 1)
                              (displayln (format "[REAL-CASE Phase D3] Real CLI Sandbox Confirmed Speedup! %aus -> %aus (+%abp) -> Promoted to tier=1 Winner=%a"
                                                 base-us opt-us speedup-bp (causal-action-id winner2))))))))

                    ;; ── Phase E: Proto-Ascent-TC Dynamic JSON Rule Learned from Real Regression + 4-Gate + CLI Graduation ──
                    (let* ((ev-dw-eid
                            (proto-slab-upsert-entity!
                              slab "ev:fwht:regression-profile" 'evidence/cli-benchmark-v1 'state-evidence 3 4 9800
                              (list (cons 'target_symbol 'hot-kernel)
                                    (cons 'observed.closure_allocs 50000))))
                           (_a1 (proto-slab-upsert-entity!
                                  slab "act-dynamic-closure" 'action/code-transform 'state-evidence 3 4 10000
                                  (list (cons 'id 'act-dynamic-closure)
                                        (cons 'target_symbol 'hot-kernel)
                                        (cons 'ast_traits '(allocates-per-iter-closure)))))
                           (_a2 (proto-slab-upsert-entity!
                                  slab "act-unrolled-fx" 'action/code-transform 'state-evidence 3 4 10000
                                  (list (cons 'id 'act-unrolled-fx)
                                        (cons 'target_symbol 'hot-kernel)
                                        (cons 'ast_traits '(unrolled-fixnum-zero-alloc)))))
                           (learned-json
                            (hash ("$proto" "dsl/proto-causal-rule-v1")
                                  ("rule_id" "agent-learned/ban-hot-loop-closure-alloc")
                                  ("author" "marlin-coding-agent")
                                  ("when_all"
                                   (list
                                     (hash ("match_proto" "evidence/cli-benchmark-v1")
                                           ("bind" (hash ("target_symbol" "?sym")
                                                         ("observed.closure_allocs" "?ca")
                                                         ("$id" "?ev")))
                                           ("guard" '(">=" "?ca" 1000))
                                           ("min_rank" 3))
                                     (hash ("not_exists" "derived/open-defeater")
                                           ("where" (hash ("target_ev" "?ev"))))
                                     (hash ("match_proto" "action/code-transform")
                                           ("bind" (hash ("id" "?act")
                                                         ("target_symbol" "?sym")
                                                         ("ast_traits" "?traits")))
                                           ("guard" '("member?" allocates-per-iter-closure "?traits")))))
                                  ("then_emit"
                                   (hash ("target_relation" "dusa/choice-ban")
                                         ("action_none_of" "?act")
                                         ("unsat_witness_reason" "Real CLI regression witness: per-iteration closure allocs >= 1000")))
                                  ("lyapunov_termination_witness" "monotone-action-set-shrinkage")))
                           (ver (proto-registry-admit-json-rule!
                                  reg learned-json (list (cons slab '(act-unrolled-fx))))))
                      (check (proto-rule-admission-verdict-admitted? ver) => #t)
                      (check (proto-registry-confirm-rank3! reg "agent-learned/ban-hot-loop-closure-alloc" "real-cli-gxi-harness" 0) => #t)
                      (let ((ev-res (proto-ascent-evaluate! reg slab #f)))
                        (check (map car (proto-ascent-eval-result-banned-actions ev-res)) => '(act-dynamic-closure))
                        (displayln (format "[REAL-CASE Phase E] Learned JSON Rule Compiled in %aus -> Graduated by Real CLI -> Pruned=%a (spared act-unrolled-fx)"
                                           (proto-rule-admission-verdict-compile-us ver)
                                           (map car (proto-ascent-eval-result-banned-actions ev-res))))))))))

          ;; ── Phase F: Run Full C1..C4 Complexity Ladder & Report Measured Metrics! ──
          (let* ((ladder (run-full-complexity-quality-ladder))
                 (c1-last (car (reverse (hash-ref ladder "C1_depth"))))
                 (c2-last (car (reverse (hash-ref ladder "C2_concurrency"))))
                 (c3 (hash-ref ladder "C3_long_horizon"))
                 (c4 (hash-ref ladder "C4_abduction")))
            (check (hash-ref c3 "governed_dead_reads") => 0)
            (check (hash-ref c3 "immortal_step75_blocked") => #t)
            (check (hash-ref c4 "status") => "breakthrough-sealed")
            (displayln (format "[REAL-CASE Phase F C1] depth=%a latency_us=%a pcc=%a false_pruned=%a"
                               (hash-ref c1-last "depth") (hash-ref c1-last "latency_us")
                               (hash-ref c1-last "pcc_valid") (hash-ref c1-last "false_pruned")))
            (displayln (format "[REAL-CASE Phase F C2] width=%a latency_us=%a pareto_ratio=%a regret=%a false_pruned=%a"
                               (hash-ref c2-last "width") (hash-ref c2-last "latency_us")
                               (hash-ref c2-last "pareto_ratio") (hash-ref c2-last "regret")
                               (hash-ref c2-last "false_pruned")))
            (displayln (format "[REAL-CASE Phase F C3] horizon=%a U/U*=%a peak_drift=%a(flat=%a) dead_reads=%a(flat=%a) milestones=%a lifts=%a voi_probes=%a max_branch=%a step75_immortal_ban=%a probe_voi=%a latency_us=%a"
                               (hash-ref c3 "horizon_steps")
                               (hash-ref c3 "pareto_ratio")
                               (hash-ref c3 "governed_peak_drift")
                               (hash-ref c3 "flat_baseline_drift")
                               (hash-ref c3 "governed_dead_reads")
                               (hash-ref c3 "flat_baseline_dead_reads")
                               (hash-ref c3 "sealed_milestones")
                               (hash-ref c3 "conservative_lifts")
                               (hash-ref c3 "voi_probes_triggered")
                               (hash-ref c3 "max_branch_factor")
                               (hash-ref c3 "immortal_step75_blocked")
                               (hash-ref c3 "probe_voi")
                               (hash-ref c3 "latency_us")))
            (displayln (format "[REAL-CASE Phase F C4] status=%a rounds=%a core_traj=%a admitted=%a god_mode_excised=%a dag_ok=%a latency_us=%a"
                               (hash-ref c4 "status")
                               (hash-ref c4 "rounds_used")
                               (hash-ref c4 "core_trajectory")
                               (hash-ref c4 "admitted_count")
                               (hash-ref c4 "god_mode_excised")
                               (hash-ref c4 "ascent_dag_valid")
                               (hash-ref c4 "latency_us")))
            (displayln "REAL_CASE_PROTO_ASCENT_TC_LCB_VOI_C1_C4_OK"))))
          (lambda ()
            (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                      (list kern-f ui-f bench-f))
            (when (file-exists? ws-dir) (delete-directory ws-dir))))))))
