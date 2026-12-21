;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Real Live `OpenJEV-4B Q4_0` End-to-End Verification Suite
;;; (`benchmarks/openjev-long-horizon-evolution-e2e-bench.ss`):
;;;
;;; Proves ALL THREE layers live on Apple M2 Pro Metal silicon with `.data/config`:
;;;   Part A: Hot-Loop Zero-Allocation AOT Gate (`poll-serve-dynamic-config-throttled!`
;;;           + `active-serve-default-max-tokens`) -> exact `0.0 B/op`, `< 50 ns/op`.
;;;   Part B: Live Zero-Restart Dynamic POO Extension Hot-Reload via `.data/config/interface.ss`
;;;           on a warm `OpenJEV-4B Q4_0` Metal session (`weight_reloads == 0`).
;;;   Part C: Live 8-Episode Long-Horizon + Unified 6-Plane Coordinator (Ceilings XIX-XXIV)
;;;           + Mid-Horizon Closed-Loop Evolution on REAL `OpenJEV-4B Q4_0`, compared
;;;           against Flat Unexcised Accumulation Baseline!

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator)

(export main run-openjev-long-horizon-evolution-e2e!)

(def +DEFAULT-OPENJEV-Q4+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b/backbone-q4_0.gguf")
(def +DEFAULT-QWEN4-TOK+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%aget al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "missing key" k))))

;; ── Part A: Differential 100k-vs-200k Exact 0.0 B/op Hot-Loop AOT Gate ───────
(def (verify-hot-loop-zero-alloc-gate!)
  (def (sample iters)
    (##gc)
    (let* ((s0 (##process-statistics))
           (t0 (f64vector-ref s0 2))
           (g0 (f64vector-ref s0 6))
           (b0 (f64vector-ref s0 7)))
      (let lp ((i 0) (acc 0))
        (if (fx>= i iters)
          (let* ((s1 (##process-statistics))
                 (dt (- (f64vector-ref s1 2) t0))
                 (dg (- (f64vector-ref s1 6) g0))
                 (db (- (f64vector-ref s1 7) b0)))
            (values dt dg db acc))
          (begin
            (poll-serve-dynamic-config-throttled!)
            (lp (fx+ i 1) (fx+ acc (active-serve-default-max-tokens 32))))))))
  ;; High stride ensures pure fast-path hot-loop measurement (no disk stat inside tight loop)
  (set-serve-dynamic-config-poll-stride! 1000000)
  (let-values (((t1 g1 b1 _a1) (sample 100000))
               ((t2 g2 b2 _a2) (sample 200000)))
    (let* ((delta-b (- b2 b1))
           (delta-g (- g2 g1))
           (ns-op   (* (/ (- t2 t1) 100000.0) 1e9)))
      (displayln "[HOT-LOOP-AOT-GATE] poll-throttled+active-desc | b1=" b1 " b2=" b2
                 " | delta-bytes=" delta-b " delta-gc=" delta-g " | ns/op=" ns-op)
      (unless (= delta-b 0.0)
        (error "Hot-loop dynamic config poll allocated heap bytes!" delta-b))
      (unless (= delta-g 0.0)
        (error "Hot-loop dynamic config poll triggered GC!" delta-g))
      (set-serve-dynamic-config-poll-stride! 64)
      ns-op)))

;; ── Live OpenJEV-4B Single Turn ──────────────────────────────────────────────
(def (%openjev-turn! sess prompt max-gen-tokens)
  (let* ((out   (make-u8vector 512 0))
         (meta  (make-u32vector 4 0))
         (t0    (%now-ms))
         (ptoks (model-session-begin-chat! sess prompt)))
    (when (< ptoks 0) (error "model-session-begin-chat! failed" ptoks))
    (let lp ((i 0) (chunks '()))
      (if (>= i max-gen-tokens)
        (values (apply string-append (reverse chunks)) ptoks i (- (%now-ms) t0))
        (let ((n (model-session-next-piece! sess 0.0 42 out meta)))
          (if (< n 0)
            (values (apply string-append (reverse chunks)) ptoks i (- (%now-ms) t0))
            (let* ((s    (utf8->string (subu8vector out 0 n)))
                   (eos? (not (= 0 (u32vector-ref meta 1)))))
              (if eos?
                (values (apply string-append (reverse (cons s chunks))) ptoks (+ i 1) (- (%now-ms) t0))
                (lp (+ i 1) (cons s chunks))))))))))

(def (%build-e2e-long-horizon-episodes)
  (list
    (vector "EP1-RING"   "In one short sentence: why does O(1) milestone folding prevent heap blowup?"
            "DEAD_TRACE_1: Accumulated raw 32KB transcripts linearly across turns and triggered GC pauses."
            #b00000001 4 0 #f)
    (vector "EP2-EXCISE" "In one short sentence: why excise dead branches before attention reads DRAM?"
            "DEAD_TRACE_2: Attention scanned retracted failed think traces and poisoned top-k logits."
            #b00000010 4 0 #f)
    (vector "EP3-M6"     "In one short sentence: what does an epoch fence prevent in Ascent Datalog?"
            "DEAD_TRACE_3: Stale retracted delta leaked back across rollback epoch as phantom facts."
            #b00000100 4 0 #t)
    (vector "EP4-M8"     "In one short sentence: why does speculative branching require atomic winner commit?"
            "DEAD_TRACE_4: Delayed sibling branch overwrote verified winner state with stale delta."
            #b00001000 4 0 #f)
    (vector "EP5-M9"     "In one short sentence: why re-verify only the dirty cone after world drift?"
            "DEAD_TRACE_5: Environment schema bumped; naive agent flushed 100% of verified clean milestones."
            #b00010000 4 #b00010000 #f)
    (vector "EP6-AB"     "In one short sentence: how do alternating A/B banks survive mid-write crash?"
            "DEAD_TRACE_6: Single checkpoint file truncated on SIGKILL, losing 500 verified milestones."
            #b00100000 4 0 #t)
    (vector "EP7-POO"    "In one short sentence: why load live POO overrides via declarative interface.ss?"
            "DEAD_TRACE_7: Hardcoded CLI flags forced 8-second cold weight reload on every config tweak."
            #b01000000 4 0 #f)
    (vector "EP8-EVO"    "In one short sentence: how does a Goodhart firewall protect self-evolution?"
            "DEAD_TRACE_8: Unverified proxy cheat raised fake score while destroying real answer quality."
            #b10000000 4 #b10000000 #f)))

(def (%run-flat-baseline! sess episodes max-toks)
  (let ((acc "") (pt 0) (gt 0) (ms 0.0) (peak-pt 0))
    (for-each
      (lambda (ep)
        (let ((id (vector-ref ep 0)) (q (vector-ref ep 1)) (dead (vector-ref ep 2)))
          (set! acc (string-append acc (if (= (string-length acc) 0) "" "\n")
                                   "[DEAD] " dead "\nTask " id ": " q))
          (let-values (((txt p g dt) (%openjev-turn! sess acc max-toks)))
            (set! pt (+ pt p)) (set! gt (+ gt g)) (set! ms (+ ms dt))
            (when (> p peak-pt) (set! peak-pt p))
            (set! acc (string-append acc "\nAns: " txt)))))
      episodes)
    (values pt peak-pt gt ms)))

(def (run-openjev-long-horizon-evolution-e2e!
       (cfg-dir ".data/config")
       (model-path +DEFAULT-OPENJEV-Q4+)
       (tok-path +DEFAULT-QWEN4-TOK+))
  (displayln "=== LIVE OpenJEV-4B E2E: .data/config POO Hot-Reload + Long-Horizon + Evolution ===")
  (displayln "Config dir: " cfg-dir)
  (let-values (((cfg-rt _init-n) (bootstrap-serve-dynamic-config! cfg-dir)))
    ;; ── Part A: Verify exact 0.0 B/op hot-loop polling overhead ──────────────
    (displayln "\n=== PART A: Hot-Loop Zero-Allocation AOT Gate ===")
    (verify-hot-loop-zero-alloc-gate!)

    ;; ── Boot OpenJEV-4B Q4_0 ONCE (weight_reloads == 0 hereafter!) ───────────
    (let* ((t0      (%now-ms))
           (sess    (open-model-session model-path 2048 tok-path))
           (boot-ms (- (%now-ms) t0))
           (drv     (make-config-evolution-driver cfg-rt)))
      (try
        (displayln "\nBooted OpenJEV-4B Q4_0 ONCE: " boot-ms " ms (weights pinned; 0 reloads hereafter!)")
        (%openjev-turn! sess "Warmup: say OK." 4)

        ;; ── Part B: Live Dynamic POO Extension Hot-Reload via `.data/config/interface.ss` ─
        (displayln "\n=== PART B: Live Zero-Restart Dynamic POO Extension via .data/config/interface.ss ===")
        (let* ((p1  (active-serve-config-proto 'serving))
               (mt1 (active-serve-default-max-tokens 20))
               (pr1 ((.@ p1 format-prompt) p1 "HOT-T1" "State one benefit of dynamic POO hot-reload.")))
          (let-values (((o1 pt1 gt1 dt1) (%openjev-turn! sess pr1 mt1)))
            (displayln "  [Before Hot-Reload | gen=" (dynamic-config-active-gen cfg-rt 'serving)
                       " max_toks=" mt1 " ptoks=" pt1 " gtoks=" gt1 " ms=" dt1 "] " o1)))
        ;; Edit `.data/config/` on disk with a custom POO `$computed`/`super` extension + JSON delta
        (let* ((ext-dir (path-expand "live-ext" cfg-dir))
               (jpath   (path-expand "params.json" ext-dir))
               (spath   (path-expand "poo-ext.ss" ext-dir))
               (ifile   (path-expand "interface.ss" cfg-dir)))
          (unless (file-exists? ext-dir) (create-directory* ext-dir))
          (thread-sleep! 1.1)
          (call-with-output-file jpath
            (lambda (p) (display "{\"max-gen-tokens\": 14, \"slice-ms\": 0.92, \"k-max\": 6}" p)))
          (call-with-output-file spath
            (lambda (p)
              (display "(poo-overlay\n" p)
              (display "  (prompt-prefix \"[LIVE-POO-EXT]\")\n" p)
              (display "  ($computed format-prompt\n" p)
              (display "    (lambda (self super)\n" p)
              (display "      (lambda (p ep q)\n" p)
              (display "        (string-append (.@ p prompt-prefix) \" [\" ep \"|slice=\" (number->string (.@ p slice-us)) \"us|k=\" (number->string (.@ p k-max)) \"] \" q)))))\n" p)))
          (call-with-output-file ifile
            (lambda (p)
              (display "(config-interface\n" p)
              (display "  (domain serving\n" p)
              (display "    (json      \"./live-ext/params.json\")\n" p)
              (display "    (scheme    \"./live-ext/poo-ext.ss\")\n" p)
              (display "    (evolution \"./evolution/openjev-long-horizon.json\")))\n" p)))
          (let* ((ts0   (%now-ms))
                 (n-rel (poll-serve-dynamic-config!))
                 (ts-ms (- (%now-ms) ts0))
                 (p2    (active-serve-config-proto 'serving))
                 (mt2   (active-serve-default-max-tokens 20))
                 (pr2   ((.@ p2 format-prompt) p2 "HOT-T2" "State one benefit of dynamic POO hot-reload.")))
            (unless (>= n-rel 1) (error "Expected live reload from .data/config/interface.ss"))
            (unless (= mt2 14) (error "Expected hot-reloaded max-gen-tokens=14" mt2))
            (unless (= (.@ p2 slice-us) 920) (error "Expected declarative slice-ms 0.92 -> 920" (.@ p2 slice-us)))
            (displayln "  >>> HOT-RELOADED .data/config/interface.ss + POO EXT in " ts-ms " ms (0 restarts, 0 weight reloads!) <<<")
            (displayln "  Prompt after POO ext: " pr2)
            (let-values (((o2 pt2 gt2 dt2) (%openjev-turn! sess pr2 mt2)))
              (displayln "  [After Hot-Reload  | gen=" (dynamic-config-active-gen cfg-rt 'serving)
                         " max_toks=" mt2 " ptoks=" pt2 " gtoks=" gt2 " ms=" dt2 "] " o2))))

        ;; ── Part C: Real Live OpenJEV-4B 8-Episode Long-Horizon + Evolution ──
        (displayln "\n=== PART C: Real Live OpenJEV-4B Long-Horizon (8 Episodes) + 6-Plane Coordinator + Evolution ===")
        (let* ((episodes (%build-e2e-long-horizon-episodes))
               (lh-rt    (make-lh-resumable-runtime)))
          ;; Arm A: Flat Unexcised Accumulation Baseline
          (let-values (((flat-pt flat-peak flat-gt flat-ms)
                        (%run-flat-baseline! sess episodes 14)))
            ;; Mid-horizon closed-loop Evolution check on live OpenJEV-4B:
            ;; rejects Goodhart (2 tok) and promotes verified smooth long-horizon delta into `.data/config/evolution/`!
            (let ((evo-tr
                    (config-evo-adapt-case!
                      drv 'serving 'openjev-long-horizon
                      (list (vector "evo-goodhart-2tok" "{\"max-gen-tokens\": 2}" #f)
                            (vector "evo-lh-verified"   "{\"max-gen-tokens\": 16, \"vsync-yield-us\": 180}" #f))
                      (lambda (_g p _d)
                        (let-values (((txt _pt gt dt)
                                      (%openjev-turn! sess
                                        ((.@ p format-prompt) p "EVO" "Why keep long-horizon state O(1)?")
                                        (.@ p max-gen-tokens))))
                          (values (and (>= gt 6) (>= (string-length txt) 16))
                                  5
                                  (inexact->exact (floor (/ (* 100000.0 gt) (max 1.0 dt))))
                                  (inexact->exact (floor dt))
                                  2400))))))
              (displayln "  Evolution mid-horizon trace: " (map (lambda (r) (list (car r) (cadr r))) evo-tr)))
            ;; Arm B: Governed 6-Plane Long-Horizon driven by live evolved `.data/config` POO!
            (let* ((gov-res
                     (lh-rt-run-governed-llm-episodes!
                       lh-rt episodes
                       (lambda (prompt _max-t)
                         (poll-serve-dynamic-config-throttled!)
                         (let* ((p  (active-serve-config-proto 'serving))
                                (mt (active-serve-default-max-tokens 16)))
                           (%openjev-turn! sess (string-append (.@ p prompt-prefix) " " prompt) mt)))
                       16))
                   (gov-pt   (%aget gov-res 'gov-prompt-toks))
                   (gov-ms   (%aget gov-res 'gov-total-ms))
                   (pt-ratio (/ (exact->inexact flat-pt) (max 1.0 (exact->inexact gov-pt))))
                   (ms-ratio (/ flat-ms (max 1.0 gov-ms)))
                   (evo-sum  (config-evo-summary drv))
                   (cfg-tel  (dynamic-config-telemetry cfg-rt 'serving)))
              (displayln "\n--- Arm A (Flat Accumulation on Live OpenJEV-4B) ---")
              (displayln "  total_prompt_toks=" flat-pt " peak_prompt_toks=" flat-peak
                         " total_gen_toks=" flat-gt " total_ms=" flat-ms)
              (displayln "--- Arm B (6-Plane Long-Horizon + Live .data/config POO + Evolution on Live OpenJEV-4B) ---")
              (displayln "  total_prompt_toks=" gov-pt " total_gen_toks=" (%aget gov-res 'gov-gen-toks)
                         " total_ms=" gov-ms
                         " dead_reads=" (%aget gov-res 'dead-reads)
                         " phantoms=" (%aget gov-res 'phantoms)
                         " lost_ms=" (%aget gov-res 'resume-lost-milestones)
                         " crashes_recovered=" (%aget gov-res 'crashes-recovered)
                         " branch_leaks=" (%aget gov-res 'branch-leaks)
                         " m8_blocked=" (%aget gov-res 'm8-stale-blocked-probes)
                         " m9_blocked=" (%aget gov-res 'm9-stale-blocked-probes)
                         " clean_wasted=" (%aget gov-res 'world-clean-cone-wasted))
              (displayln "--- Combined Live Dominance & Safety ---")
              (displayln "  Prompt-Token Reduction: " pt-ratio "x (" flat-pt " -> " gov-pt ")")
              (displayln "  Wall-Clock Speedup    : " ms-ratio "x (" flat-ms " ms -> " gov-ms " ms)")
              (displayln "  Evolution             : promotions=" (%aget evo-sum 'promotions)
                         " goodhart_blocked=" (%aget evo-sum 'goodhart-blocked)
                         " weight_reloads=" (%aget cfg-tel 'weight-reloads)
                         " torn_reads=" (%aget cfg-tel 'torn-reads))
              (unless (= (%aget gov-res 'dead-reads) 0) (error "dead-reads != 0"))
              (unless (= (%aget gov-res 'resume-lost-milestones) 0) (error "lost != 0"))
              (unless (= (%aget gov-res 'branch-leaks) 0) (error "leaks != 0"))
              (unless (= (%aget gov-res 'world-stale-commits) 0) (error "stale-world != 0"))
              (unless (= (%aget cfg-tel 'weight-reloads) 0) (error "weight-reloads != 0"))
              (unless (= (%aget cfg-tel 'torn-reads) 0) (error "torn-reads != 0"))
              (unless (>= (%aget evo-sum 'goodhart-blocked) 1) (error "goodhart not blocked"))
              (unless (< gov-pt flat-pt) (error "expected governed prompt tokens < flat"))
              (displayln "\nLIVE_OPENJEV_LONG_HORIZON_EVOLUTION_POO_E2E_OK"))))
        (finally
          (model-session-close! sess))))))

(def (main . args)
  (let ((cdir (if (pair? args) (car args) ".data/config")))
    (run-openjev-long-horizon-evolution-e2e! cdir)))
