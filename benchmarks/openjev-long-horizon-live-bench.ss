;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Live Real-LLM Long-Horizon Benchmark (`OpenJEV-4B` on Apple Metal):
;;; (`benchmarks/openjev-long-horizon-live-bench.ss`)
;;;
;;; Drives REAL `OpenJEV-4B` (`arch=qwen35`, 32L Hybrid GDN+GQA, Q4_0 / PTQ1_0)
;;; on live Apple Silicon Metal through Kontinuum's Unified 6-Plane Long-Horizon
;;; Resumable Coordinator (Ceilings XIX-XXIV + Defects M6/M7/M8/M9) and compares:
;;;   - Arm A (Flat Accumulation Baseline): feeds growing unexcised prompt + dead
;;;     backtrack attempts into `OpenJEV-4B` across 8 multi-episode reasoning steps.
;;;   - Arm B (Kontinuum 6-Plane Governed `OpenJEV-4B`): excises dead attempts,
;;;     seals O(1) hierarchical A/B checkpoints (with mid-run crash + atomic
;;;     resume), enforces M8 parallel branch winner fence and M9 open-world
;;;     dirty-cone surgical re-verification before every `OpenJEV-4B` episode!
;;;
;;; Usage:
;;;   gxi -e '(import :tao3k/kontinuum/benchmarks/openjev-long-horizon-live-bench) (run-openjev-long-horizon-live-bench!)'

(import :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/runtime/evolution/long-horizon-resumable-coordinator)

(export main run-openjev-long-horizon-live-bench!)

(def +DEFAULT-OPENJEV-Q4+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b/backbone-q4_0.gguf")
(def +DEFAULT-OPENJEV-PTQ1+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b/backbone-ptq1_0.gguf")
(def +DEFAULT-QWEN4-TOK+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%aget al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "missing key" k))))

;; Single live `OpenJEV-4B` generation turn using `open-model-session`.
(def (openjev-run-turn! sess prompt-text max-gen-tokens)
  (let* ((out   (make-u8vector 512 0))
         (meta  (make-u32vector 4 0))
         (t0    (%now-ms))
         (ptoks (model-session-begin-chat! sess prompt-text)))
    (when (< ptoks 0)
      (error "openjev-run-turn!: model-session-begin-chat! failed" ptoks))
    (let lp ((i 0) (chunks '()))
      (if (>= i max-gen-tokens)
        (let ((dt (- (%now-ms) t0)))
          (values (apply string-append (reverse chunks)) ptoks i dt))
        (let ((n (model-session-next-piece! sess 0.0 42 out meta)))
          (if (< n 0)
            (let ((dt (- (%now-ms) t0)))
              (values (apply string-append (reverse chunks)) ptoks i dt))
            (let* ((s       (utf8->string (subu8vector out 0 n)))
                   (eos?    (not (= 0 (u32vector-ref meta 1))))
                   (nan-inf (u32vector-ref meta 2)))
              (when (not (= nan-inf 0))
                (error "openjev-run-turn!: NaN/Inf detected in live OpenJEV logits" nan-inf))
              (if eos?
                (let ((dt (- (%now-ms) t0)))
                  (values (apply string-append (reverse (cons s chunks))) ptoks (+ i 1) dt))
                (lp (+ i 1) (cons s chunks))))))))))

;; Realistic 8-episode long-horizon software engineering / verification workload
;; with dead backtrack attempts, speculative branch forks, external world shifts,
;; and injected mid-run process crashes.
(def (%build-long-horizon-episodes)
  (list
    (vector "EP1-SPEC"
            "State in one short sentence why O(1) milestone folding prevents long-horizon RAM blowup."
            "FAILED_THINK_1: Tried keeping every token in a flat list; heap grew linearly O(H) and caused GC pauses across 10,000 turns with stale observations and broken invariants."
            #b00000001 4 0 #f)
    (vector "EP2-LINEAGE"
            "State in one short sentence why dead branches must be excised before attention reads DRAM."
            "FAILED_THINK_2: Scanned 48KB of retracted speculative traces and wrong edits during attention; wasted LPDDR bandwidth and poisoned logit ranking with hallucinated symbols."
            #b00000010 4 0 #f)
    (vector "EP3-M6-ASCENT"
            "State in one short sentence what an epoch fence prevents in incremental Datalog."
            "FAILED_THINK_3: Admitted stale delta facts from epoch 1 after rollback to epoch 2, causing phantom derivations that persisted across downstream planning steps."
            #b00000100 4 0 #t)
    (vector "EP4-M8-BRANCH"
            "State in one short sentence why speculative parallel branches need atomic winner commit."
            "FAILED_THINK_4: Merged two sibling branches without checking branch epoch; delayed loser overwrote the verified winner state and leaked unverified side effects."
            #b00001000 4 0 #f)
    (vector "EP5-M9-DRIFT"
            "State in one short sentence why open-world drift should re-verify only the dirty cone."
            "FAILED_THINK_5: Environment API version changed mid-task; naive agent either committed stale facts or flushed 100% of verified clean milestones and restarted from scratch."
            #b00010000 4 #b00010000 #f)
    (vector "EP6-RESUME"
            "State in one short sentence how alternating A/B checkpoint banks survive mid-write crashes."
            "FAILED_THINK_6: Overwrote the single checkpoint file in-place right before SIGKILL; reboot found a half-written header and lost all 500 prior verified milestones."
            #b00100000 4 0 #t)
    (vector "EP7-PARETO"
            "State in one short sentence how a Goodhart firewall guards self-evolution."
            "FAILED_THINK_7: Self-evolution maximized a fast unverified proxy score while dropping real test accuracy and increasing energy per verified milestone by 3x."
            #b01000000 4 0 #f)
    (vector "EP8-SEAL"
            "State in one short sentence the combined guarantee of Lineage + Ascent + Evolution."
            "FAILED_THINK_8: Disconnected planner, cache, and policy optimizer drifted to three different epochs and produced irreproducible non-deterministic outputs."
            #b10000000 4 #b10000000 #f)))

;; Arm A: Unbounded flat prompt-accumulation baseline on the EXACT same live OpenJEV-4B model.
(def (run-flat-baseline-openjev! sess episodes max-gen-tokens)
  (let ((acc-ctx "")
        (tot-ptoks 0)
        (tot-gtoks 0)
        (tot-ms 0.0)
        (peak-ptoks 0)
        (dead-reads 0))
    (for-each
      (lambda (ep)
        (let* ((ep-id    (vector-ref ep 0))
               (core-q   (vector-ref ep 1))
               (dead-txt (vector-ref ep 2)))
          (set! dead-reads (+ dead-reads 1))
          (set! acc-ctx
            (string-append acc-ctx
                           (if (= (string-length acc-ctx) 0) "" "\n")
                           "[DEAD] " dead-txt "\nTask " ep-id ": " core-q))
          (let-values (((out ptoks gtoks ms) (openjev-run-turn! sess acc-ctx max-gen-tokens)))
            (set! tot-ptoks (+ tot-ptoks ptoks))
            (set! tot-gtoks (+ tot-gtoks gtoks))
            (set! tot-ms (+ tot-ms ms))
            (when (> ptoks peak-ptoks) (set! peak-ptoks ptoks))
            (set! acc-ctx (string-append acc-ctx "\nAns: " out)))))
      episodes)
    (list (cons 'flat-total-prompt-toks tot-ptoks)
          (cons 'flat-peak-prompt-toks peak-ptoks)
          (cons 'flat-total-gen-toks tot-gtoks)
          (cons 'flat-total-ms tot-ms)
          (cons 'flat-dead-reads dead-reads)
          (cons 'flat-final-chars (string-length acc-ctx)))))

(def (run-openjev-long-horizon-live-bench!
       (model-path +DEFAULT-OPENJEV-Q4+)
       (tok-path +DEFAULT-QWEN4-TOK+)
       (max-gen-tokens 20))
  (displayln "=== LIVE REAL-LLM LONG-HORIZON BENCHMARK: OpenJEV-4B on Apple Metal ===")
  (displayln "Model: " model-path)
  (let* ((sess     (open-model-session model-path 2048 tok-path))
         (episodes (%build-long-horizon-episodes)))
    (try
      (displayln "Loaded arch=" (model-session-arch sess)
                 " vocab=" (model-session-vocab-size sess)
                 " ops=" (model-session-op-count sess))
      ;; Warmup 1 turn
      (openjev-run-turn! sess "Warmup: reply OK." 4)
      ;; Arm A: Flat Accumulation Baseline
      (let* ((flat-res (run-flat-baseline-openjev! sess episodes max-gen-tokens))
             ;; Arm B: Kontinuum Unified 6-Plane Long-Horizon Governor (Wave-10D + Wave-10E)
             (rt       (make-lh-resumable-runtime))
             (gov-res  (lh-rt-run-governed-llm-episodes!
                         rt episodes
                         (lambda (prompt max-t) (openjev-run-turn! sess prompt max-t))
                         max-gen-tokens))
             (flat-pt  (%aget flat-res 'flat-total-prompt-toks))
             (gov-pt   (%aget gov-res 'gov-prompt-toks))
             (flat-ms  (%aget flat-res 'flat-total-ms))
             (gov-ms   (%aget gov-res 'gov-total-ms))
             (gov-gt   (%aget gov-res 'gov-gen-toks))
             (flat-gt  (%aget flat-res 'flat-total-gen-toks))
             (pt-ratio (/ (exact->inexact flat-pt) (max 1.0 (exact->inexact gov-pt))))
             (ms-ratio (/ flat-ms (max 1.0 gov-ms))))
        (displayln "\n--- Arm A (Flat Unexcised Accumulation on Live OpenJEV-4B) ---")
        (displayln "  total_prompt_toks=" flat-pt
                   " peak_prompt_toks=" (%aget flat-res 'flat-peak-prompt-toks)
                   " total_gen_toks=" flat-gt
                   " total_ms=" flat-ms
                   " dead_branch_reads=" (%aget flat-res 'flat-dead-reads))
        (displayln "\n--- Arm B (Kontinuum 6-Plane Governed Live OpenJEV-4B) ---")
        (displayln "  total_prompt_toks=" gov-pt
                   " total_gen_toks=" gov-gt
                   " total_ms=" gov-ms
                   " dead_reads=" (%aget gov-res 'dead-reads)
                   " phantoms=" (%aget gov-res 'phantoms)
                   " goodhart=" (%aget gov-res 'goodhart-accepted)
                   " lost_ms=" (%aget gov-res 'resume-lost-milestones)
                   " corrupt_rec=" (%aget gov-res 'resume-corrupt-recoveries)
                   " crashes_recovered=" (%aget gov-res 'crashes-recovered)
                   " branch_leaks=" (%aget gov-res 'branch-leaks)
                   " m8_blocked=" (%aget gov-res 'm8-stale-blocked-probes)
                   " m9_blocked=" (%aget gov-res 'm9-stale-blocked-probes)
                   " clean_wasted=" (%aget gov-res 'world-clean-cone-wasted))
        (displayln "\n--- Live Real-LLM Dominance Ratios (Arm B vs Arm A) ---")
        (displayln "  Prompt-Token Reduction Ratio: " pt-ratio "x (" flat-pt " -> " gov-pt " prompt tokens)")
        (displayln "  Wall-Clock Speedup Ratio    : " ms-ratio "x (" flat-ms " ms -> " gov-ms " ms)")
        (displayln "\n--- Sample Live OpenJEV-4B Governed Outputs ---")
        (for-each
          (lambda (row)
            (displayln "  [" (car row) " ptoks=" (cadr row) " gtoks=" (caddr row)
                       " ms=" (cadddr row) "] " (car (cddddr row))))
          (%aget gov-res 'episode-outputs))
        ;; Hard verification assertions on REAL LLM run:
        (unless (= (%aget gov-res 'dead-reads) 0) (error "dead-reads != 0"))
        (unless (= (%aget gov-res 'phantoms) 0) (error "phantoms != 0"))
        (unless (= (%aget gov-res 'goodhart-accepted) 0) (error "goodhart != 0"))
        (unless (= (%aget gov-res 'resume-lost-milestones) 0) (error "lost != 0"))
        (unless (= (%aget gov-res 'resume-corrupt-recoveries) 0) (error "corrupt != 0"))
        (unless (= (%aget gov-res 'branch-leaks) 0) (error "branch-leaks != 0"))
        (unless (= (%aget gov-res 'world-stale-commits) 0) (error "stale-world != 0"))
        (unless (= (%aget gov-res 'world-clean-cone-wasted) 0) (error "clean-wasted != 0"))
        (unless (< gov-pt flat-pt) (error "expected governed prompt tokens < flat baseline"))
        (displayln "\nLIVE_OPENJEV_6PLANE_LONG_HORIZON_BENCH_OK")
        (values flat-res gov-res))
      (finally
        (model-session-close! sess)))))

(def (main . args)
  (let ((mpath (if (and (pair? args) (string=? (car args) "ptq1"))
                 +DEFAULT-OPENJEV-PTQ1+
                 +DEFAULT-OPENJEV-Q4+)))
    (run-openjev-long-horizon-live-bench! mpath +DEFAULT-QWEN4-TOK+ 20)))
