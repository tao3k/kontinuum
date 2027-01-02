;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Weight Apple Silicon Metal Span-First & M-Cone Continuation Suite:
;;;   1. Zero-sleep `:std/sync/completion` `mcone-hole-supervisor` shutdown drain
;;;      under NCPU concurrent multi-hole turns.
;;;   2. Real Metal (`openjev-4b` 2.3 GiB Q4_0) Tier-3 Coalesced Speculative
;;;      Verification: 100% 0-ULP EXACT greedy parity vs 1-token sequential
;;;      Metal baseline, real BPE workspace suffix-drafter wave amplification,
;;;      and exact `ResidencyWaveGuard` borrow conservation.
;;;   3. Real Metal Tier-2 M-Cone Multi-Hole Execution (`BatchedWaveActuatorIface`)
;;;      over a single resident 5 GiB floor Metal session.
;;;   4. Real Metal Adversarial `ResidencyWaveGuard` `'warn` throttling,
;;;      `'critical` fail-closed + Tier-0 zero-GPU rescue, and track hibernation.
;;;   5. End-to-End Real Metal Multi-Turn Coding/Chat Effective TQS Benchmark.

(import :std/test
        :std/io
        :std/interface
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/http-plane/features/short-circuit/handler
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/device-span-wave-actuator
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/device-graph-span-actuator)

(export real-weight-metal-span-continuation-e2e-test)

;; ============================================================================
;; Helpers
;; ============================================================================

(defstruct mem-cap-w ((chunks-rev : :list)) final: #t)
(def (%mcw-write (self : mem-cap-w) (u8 : :u8vector) (st : :fixnum) (en : :fixnum)) => :fixnum
  (let ((n (fxmax 0 (fx- en st))))
    (when (fx> n 0)
      (let ((cp (make-u8vector n 0)))
        (subu8vector-move! u8 st en cp 0)
        (set! (mem-cap-w-chunks-rev self) (cons cp (mem-cap-w-chunks-rev self)))))
    n))
(def (%mcw-close (_self : mem-cap-w)) => :void (void))
(implement Writer mem-cap-w (write %mcw-write) (close %mcw-close))

(def (make-mem-sse-capture)
  (let* ((rw (make-mem-cap-w '()))
         (bw (open-buffered-writer (Writer rw) 4096)))
    (let-values (((em-if em-raw) (make-sse-span-emitter-iface bw 0)))
      (values em-if em-raw bw rw))))

(def (%discover-openjev-paths)
  (let* ((env-dir (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f))
         (fallback "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b")
         (dir     (cond ((and (string? env-dir) (file-exists? env-dir)) env-dir)
                        ((file-exists? fallback) fallback)
                        (else #f))))
    (if (not dir)
      (values #f #f)
      (let* ((gguf (path-expand "backbone-q4_0.gguf" dir))
             (t1   (path-expand "tokenizer/tokenizer.json" dir))
             (t2   (path-expand "tokenizer.json" dir))
             (tokp (cond ((file-exists? t1) t1) ((file-exists? t2) t2) (else #f))))
        (if (file-exists? gguf)
          (values gguf tokp)
          (values #f #f))))))

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%alist-ref al k d)
  (let ((p (assq k al))) (if p (cdr p) d)))

;; ============================================================================
;; Test Suite
;; ============================================================================

(def real-weight-metal-span-continuation-e2e-test
  (test-suite "Real-Weight Apple Silicon Metal Span-First & M-Cone Continuation Serving"

    (test-case "1. Zero-sleep completion-based mcone-hole-supervisor shutdown drain & fast-abort manifest"
      (let* ((fm    +fast-span-effects-manifest+)
             (fmode (cdr (assq 'modes fm))))
        (check (cdr (assq 'dispatch-kind fm)) => 'fast-abort)
        (check (cdr (assq 'await-gpu-wave fmode)) => 'tail-resumptive)
        (check (cdr (assq 'abort-turn fmode)) => 'abort-only))
      (let* ((ncpu   (fxmax 2 (##current-vm-processor-count)))
             (sup    (start-mcone-hole-supervisor!))
             (ok-b   (make-atomic-fxbox 0))
             (done-b (make-atomic-fxbox 0))
             (act    (make-closure-batched-wave-actuator-iface
                       (lambda (_h _s _sl _d _dl _cm n _mf)
                         (thread-yield!)
                         (vector (make-vector n (vector 0 -1 0 #f 1000 200 100)) 4096))))
             (lvec   (s64vector 4 200 100 1)))
        (let ((workers
               (let lp ((i 0) (acc '()))
                 (if (fx>= i ncpu)
                   acc
                   (lp (fx+ i 1)
                       (cons
                         (spawn/name 'mcone-drain-worker
                           (lambda ()
                             (let-values (((em _er _bw _rw) (make-mem-sse-capture)))
                               (let* ((dag  (parse-template-into-hole-dag
                                              "fn ok() { {{H0:ident:1}} }" 'coding-edit 1 4))
                                      (req  (make-mcone-turn-request
                                              (string-append "drain-" (number->string i))
                                              "drain-model" #t dag MConeCodingEditRegime.
                                              em act (make-msb-bitplane-interval-oracle-iface)
                                              (lambda (_t) "x") '(-1) lvec 4096 #f #f #f))
                                      (rcpt (execute-mcone-turn-actor! sup req)))
                                 (when (memq (mcone-turn-receipt-status rcpt) '(ok aborted pure-skeleton))
                                   (atomic-fxbox-fetch-add! ok-b 1 (memory-order relaxed)))
                                 (atomic-fxbox-fetch-add! done-b 1 (memory-order release))))))
                         acc))))))
          (thread-yield!)
          (check (stop-mcone-hole-supervisor! sup) => #t)
          (check (stop-mcone-hole-supervisor! sup) => #f)
          (for-each thread-join! workers)
          (check (atomic-fxbox-ref done-b (memory-order acquire)) => ncpu)
          (check (atomic-fxbox-ref ok-b (memory-order acquire)) => ncpu)
          (check (mcone-hole-supervisor-closed? sup) => #t)
          (check (cdr (assq 'active-turns (mcone-hole-supervisor-stats sup))) => 0)
          (check (cdr (assq 'lease-conserved? (mcone-hole-supervisor-stats sup))) => #t))))

    (test-case "2-5. Real Apple Silicon Metal openjev-4b: 0-ULP Parity, Tier 0/2/3 Amplification, Residency Guard & Multi-Turn TQS"
      (let-values (((gguf-path tok-path) (%discover-openjev-paths)))
        (if (or (not gguf-path) (not (= (c-kont-backend-available "metal") 1)))
          (displayln "SKIP_REAL_METAL_SPAN_E2E_NO_MODEL_OR_METAL")
          (let* ((fg     (make-memory-floor-governor 32768 AdaptiveHardwareResidencyPolicy.
                                                     live-avail-mib: 22000))
                 (cb     (make-residency-circuit-breaker
                           32768 unified?: #t pcores: 8 display-hz: 60
                           init-avail-mib: 22000 base-cooldown-ms: 50 max-cooldown-ms: 400
                           probe-ok-target: 1))
                 (sw     (make-single-active-track-switcher fg))
                 (pspec  (make-floor-model-spec 'primary-gen 'primary 1800 400 128 2400))
                 (sp-sup (start-span-kernel-supervisor!))
                 (mc-sup (start-mcone-hole-supervisor!))
                 (pb     (default-epistemic-bridge))
                 (mh     #f))
            (unwind-protect
              (begin
                (reset-residency-wave-guard-metrics!)
                (reset-device-span-actuator-telemetry!)
                (reset-http-epistemic-cascade-telemetry!)
                (unless (epistemic-serving-online? pb)
                  (epistemic-boot-serving-plane! pb 1))
                (check (floor-admission-verdict-admitted? (floor-governor-admit-model! fg pspec)) => #t)
                (track-switcher-register-track! sw 'primary-gen 'primary (lambda () #t) (lambda () #t) #f #t)
                (residency-wave-guard-attach-floor-governor! fg 'primary-gen sw)
                (residency-wave-guard-attach-circuit-breaker! cb)

                (set! mh (open-device-graph-span-handle! gguf-path 1024 tok-path fg 'primary-gen #t))
                (check (device-graph-span-handle? mh) => #t)

                ;; ── Test 2: Real Metal 0-ULP Exact Parity + BPE Suffix-Drafter Amplification ──
                (let* ((code-prompt
                        (string-append
                          "Repeat the exact Scheme function below verbatim with zero changes:\n"
                          "```scheme\n"
                          "(def (compute-residency-wave-budget avail-mib os-reserve-mib max-holes max-gamma)\n"
                          "  (if (< avail-mib os-reserve-mib)\n"
                          "    (values #f 0 0)\n"
                          "    (values #t (fxmin max-holes 4) (fxmin max-gamma 8))))\n"
                          "```"))
                       (max-toks 48))
                  (let-values (((base-txt base-ids base-waves base-dec-ms _base-tot-ms)
                                (run-device-graph-sequential-baseline! mh code-prompt max-toks #f)))
                    (check (fx> (length base-ids) 8) => #t)

                    ;; Execute the EXACT same turn via Tier-3 Entropy-Driven Span-First Actor Kernel!
                    (check (device-graph-span-begin-turn! mh code-prompt #f) => #t)
                    (let* ((t-s0 (%now-ms))
                           (span-rcpt
                            (let-values (((plan _sum)
                                          (compile-turn-span-plan-from-openai
                                            #f code-prompt
                                            enable-thinking?: #f temperature: 0.0 n-choices: 1
                                            recurrent-model?: #f
                                            prompt-tokens: (device-graph-span-prompt-tokens mh))))
                              (let-values (((em _er _bw _rw) (make-mem-sse-capture)))
                                (execute-span-turn-actor!
                                  sp-sup
                                  (make-span-turn-request
                                    "real-metal-t3" "openjev-4b" #t max-toks 1
                                    (device-graph-span-first-tok mh) plan em
                                    (device-graph-span-wave-actuator mh)
                                    (device-graph-span-decode-piece-fn mh)
                                    #f #f #f (device-graph-span-eos-ids mh) '()
                                    2300000000 0 36 0 10.0 2.0 0.5)))))
                           (span-ms  (- (%now-ms) t-s0))
                           (span-txt (span-turn-receipt-output-text span-rcpt))
                           (span-w   (span-turn-receipt-gpu-waves span-rcpt))
                           (span-r2  (span-turn-receipt-r2-draft-accepted span-rcpt))
                           (span-tok (span-turn-receipt-total-tokens span-rcpt))
                           (base-tps (if (> base-dec-ms 0.0) (/ (* (length base-ids) 1000.0) base-dec-ms) 0.0))
                           (span-tps (if (> span-ms 0.0) (/ (* span-tok 1000.0) span-ms) 0.0)))
                      ;; STRICT 0-ULP EXACT GREEDY PARITY ON REAL APPLE SILICON METAL!
                      (check span-txt => base-txt)
                      ;; Real multi-token coalesced wave amplification AND real Metal speedup!
                      (check (<= span-w base-waves) => #t)
                      (check (> span-r2 0) => #t)
                      (check (< span-w span-tok) => #t)
                      (check (> span-tps base-tps) => #t)
                      (let ((rg (residency-wave-guard-metrics)))
                        (check (%alist-ref rg 'active-borrows -1) => 0)
                        (check (%alist-ref rg 'borrows-acquired 0)
                               => (%alist-ref rg 'borrows-released -1)))
                      (displayln "REAL_METAL_TIER3_0ULP_PARITY_OK"
                                 " tokens=" span-tok
                                 " base_waves=" base-waves " span_waves=" span-w
                                 " r2_accepted=" span-r2
                                 " tok_per_wave=" (/ (exact->inexact span-tok) (exact->inexact (fxmax 1 span-w)))
                                 " base_tok_s=" (inexact->exact (round base-tps))
                                 " tier3_tok_s=" (inexact->exact (round span-tps)))

                      ;; ── Test 3: Real Metal Tier-2 M-Cone Multi-Hole Execution ──
                      (check (device-graph-span-begin-turn! mh "Fill three identifiers for patch:" #f) => #t)
                      (let* ((tpl "fn patch() { let a = {{HOLE:H0:ident:3}}; let b = {{HOLE:H1:ident:3}}; let c = {{HOLE:H2:ident:3}}; return a + b + c; }")
                             (mcone-rcpt
                              (let-values (((em _er _bw _rw) (make-mem-sse-capture)))
                                (let* ((dag  (parse-template-into-hole-dag tpl 'coding-edit 1 4))
                                       (mreq (make-mcone-turn-request
                                               "real-metal-t2" "openjev-4b" #t dag MConeCodingEditRegime.
                                               em (device-graph-span-batched-actuator mh)
                                               (make-msb-bitplane-interval-oracle-iface)
                                               (device-graph-span-decode-piece-fn mh)
                                               (device-graph-span-eos-ids mh)
                                               (s64vector 4 200 100 1) 2300000000 #f #f #f)))
                                  (execute-mcone-turn-actor! mc-sup mreq))))
                             (ms-snap (device-span-actuator-telemetry-snapshot)))
                        (check (mcone-turn-receipt-status mcone-rcpt) => 'ok)
                        (check (mcone-turn-receipt-num-holes mcone-rcpt) => 3)
                        (check (>= (%alist-ref ms-snap 'mcone-holes-batched 0) 3) => #t)
                        (check (> (mcone-turn-receipt-dram-bytes-saved mcone-rcpt) 0) => #t)
                        (displayln "REAL_METAL_TIER2_MCONE_BATCHED_OK"
                                   " holes=" (mcone-turn-receipt-num-holes mcone-rcpt)
                                   " gpu_waves=" (mcone-turn-receipt-gpu-waves mcone-rcpt)
                                   " total_tokens=" (mcone-turn-receipt-total-tokens mcone-rcpt)
                                   " coalesced_batches=" (mcone-turn-receipt-coalesced-batches mcone-rcpt)))

                      ;; ── Test 4: Real Metal Adversarial Residency Guard (`'warn` -> `'critical` -> Hibernated) ──
                      ;; Probationary distillation requires k >= 3 verified deterministic observations to graduate to L0.
                      (let lp-dist ((k 0))
                        (when (fx< k 3)
                          (observe-epistemic-l2-completion! pb code-prompt "" 0.0 1 #f span-txt #f)
                          (lp-dist (fx+ k 1))))
                      ;; 4a. `'warn` (`11000 MiB`, above adaptive OS reserve): throttles gamma <= 2, still 0-ULP exact!
                      (floor-governor-update-telemetry! fg 11000 'warn)
                      (check (device-graph-span-begin-turn! mh code-prompt #f) => #t)
                      (let ((warn-rcpt
                             (let-values (((plan _s)
                                           (compile-turn-span-plan-from-openai
                                             #f code-prompt enable-thinking?: #f temperature: 0.0 n-choices: 1
                                             recurrent-model?: #f
                                             prompt-tokens: (device-graph-span-prompt-tokens mh))))
                               (let-values (((em _er _bw _rw) (make-mem-sse-capture)))
                                 (execute-span-turn-actor!
                                   sp-sup
                                   (make-span-turn-request
                                     "real-metal-warn" "openjev-4b" #t max-toks 1
                                     (device-graph-span-first-tok mh) plan em
                                     (device-graph-span-wave-actuator mh)
                                     (device-graph-span-decode-piece-fn mh)
                                     #f #f #f (device-graph-span-eos-ids mh) '()
                                     2300000000 0 36 0 10.0 2.0 0.5))))))
                        (check (span-turn-receipt-output-text warn-rcpt) => base-txt)
                        (check (> (%alist-ref (residency-wave-guard-metrics) 'warn-throttled-waves 0) 0) => #t))
                      ;; 4b. Circuit-Breaker Swapout-Velocity Trip (`OPEN`): auto-evicts GPU KV/GDN prefix anchor,
                      ;; blocks Metal fail-closed, AND Tier-0 zero-GPU rescues cleanly!
                      (floor-governor-update-telemetry! fg 22000 'nominal)
                      (check (device-graph-span-begin-turn! mh code-prompt #f) => #t)
                      (check (%alist-ref (device-graph-span-prefix-cache-stats mh) 'cached? #f) => #t)
                      (check (circuit-breaker-ingest-telemetry! cb 18000 128 0 0 #f) => 'open)
                      (check (%alist-ref (device-graph-span-prefix-cache-stats mh) 'cached? #t) => #f)
                      (check (>= (%alist-ref (device-graph-span-prefix-cache-stats mh) 'evictions 0) 1) => #t)
                      (check (device-graph-span-begin-turn! mh code-prompt #f) => #f)
                      (let ((rescued-json #f))
                        (let ((ok0? (serve-openai-zero-gpu-under-pressure-core!
                                      (hash ("temperature" 0.0) ("n" 1) ("stream" #f)
                                            ("messages" (list (hash ("role" "user") ("content" code-prompt)))))
                                      'mock-resp #t "openjev-4b"
                                      (lambda (_p) #f)
                                      make-sse-span-emitter-iface
                                      sse-emitter-flushed-watermark
                                      (lambda (_r) (error "no-sse"))
                                      (lambda (_r _st payload) (set! rescued-json payload)))))
                          (check ok0? => #t)
                          (check (hash-table? rescued-json) => #t)
                          (check (> (%alist-ref (residency-wave-guard-metrics) 'zero-gpu-pressure-saves 0) 0) => #t)))
                      ;; Recover circuit breaker cleanly before hibernation check
                      (circuit-breaker-reset! cb 22000)
                      ;; 4c. Hibernated `'primary-gen` track -> FAILS CLOSED!
                      (floor-governor-update-telemetry! fg 22000)
                      (let-values (((_h-ok _h-r) (track-switcher-hibernate-active! sw)))
                        (check (device-graph-span-begin-turn! mh code-prompt #f) => #f))
                      (track-switcher-activate! sw 'primary-gen)

                      ;; ── Test 5: Real Metal Zero-Reset GPU KV+GDN Prefix Reuse & Multi-Turn Effective TQS ──
                      ;; Warm the GPU KV+GDN prefix anchor once before timing warm multi-turn reuse!
                      (check (device-graph-span-begin-turn! mh code-prompt #f) => #t)
                      (let* ((t-mix0 (%now-ms))
                             (mix-toks 0)
                             (mix-waves 0)
                             (hits-before (%alist-ref (device-graph-span-prefix-cache-stats mh) 'hits 0)))
                        ;; 2 warm Tier-3 real-Metal coding-edit turns (zero-reset KV/GDN prefix reuse!) + 6 Tier-0
                        (let ((t3-warm-ms 0.0)
                              (t3-warm-toks 0)
                              (t3-warm-waves 0))
                        (let lp-t3 ((k 0))
                          (when (fx< k 2)
                            (check (device-graph-span-begin-turn! mh code-prompt #f) => #t)
                            (let* ((tw0 (%now-ms))
                                   (r (let-values (((plan _s)
                                                    (compile-turn-span-plan-from-openai
                                                      #f code-prompt enable-thinking?: #f temperature: 0.0 n-choices: 1
                                                      recurrent-model?: #f
                                                      prompt-tokens: (device-graph-span-prompt-tokens mh))))
                                        (let-values (((em _er _bw _rw) (make-mem-sse-capture)))
                                          (execute-span-turn-actor!
                                            sp-sup
                                            (make-span-turn-request
                                              (string-append "mix-t3-" (number->string k))
                                              "openjev-4b" #t max-toks 1
                                              (device-graph-span-first-tok mh) plan em
                                              (device-graph-span-wave-actuator mh)
                                              (device-graph-span-decode-piece-fn mh)
                                              #f #f #f (device-graph-span-eos-ids mh) '()
                                              2300000000 0 36 0 10.0 2.0 0.5)))))
                                   (dtw (- (%now-ms) tw0)))
                              ;; Verify zero-reset GPU prefix reuse preserves 100% 0-ULP EXACT output!
                              (check (span-turn-receipt-output-text r) => base-txt)
                              (set! t3-warm-ms (+ t3-warm-ms dtw))
                              (set! t3-warm-toks (fx+ t3-warm-toks (span-turn-receipt-total-tokens r)))
                              (set! t3-warm-waves (fx+ t3-warm-waves (span-turn-receipt-gpu-waves r)))
                              (set! mix-toks (fx+ mix-toks (span-turn-receipt-total-tokens r)))
                              (set! mix-waves (fx+ mix-waves (span-turn-receipt-gpu-waves r))))
                            (lp-t3 (fx+ k 1))))
                        (let* ((pstats (device-graph-span-prefix-cache-stats mh))
                               (hits-delta (fx- (%alist-ref pstats 'hits 0) hits-before))
                               (toks-saved (%alist-ref pstats 'tokens-saved 0)))
                          (check (fx>= hits-delta 2) => #t)
                          (check (fx> toks-saved 0) => #t)
                          (displayln "REAL_METAL_PREFIX_REUSE_AND_WARM_DECODE_OK"
                                     " prefix_hits=" hits-delta " prefix_tokens_saved=" toks-saved
                                     " tokens=" t3-warm-toks " waves=" t3-warm-waves
                                     " decode_ms=" (inexact->exact (round t3-warm-ms))
                                     " warm_tier3_tok_s=" (inexact->exact (round (if (> t3-warm-ms 0.0) (/ (* t3-warm-toks 1000.0) t3-warm-ms) 0.0))))))
                        (let lp-t0 ((k 0))
                          (when (fx< k 6)
                            (let-values (((hit? _st _pl _meta)
                                          (evaluate-epistemic-http-short-circuit
                                            pb (string-append "mix-t0-" (number->string k))
                                            "openjev-4b" #t code-prompt "" 0.0 1 #f #f)))
                              (check hit? => #t)
                              (set! mix-toks (fx+ mix-toks span-tok)))
                            (lp-t0 (fx+ k 1))))
                        (let* ((mix-ms (- (%now-ms) t-mix0))
                               (eff-tqs (if (> mix-ms 0.0) (/ (* mix-toks 1000.0) mix-ms) 0.0)))
                          (check (> eff-tqs base-tps) => #t)
                          (let ((rg (residency-wave-guard-metrics)))
                            (check (%alist-ref rg 'active-borrows -1) => 0)
                            (check (%alist-ref rg 'borrows-acquired 0)
                                   => (%alist-ref rg 'borrows-released -1)))
                          (displayln "REAL_METAL_MULTI_TURN_EFFECTIVE_TQS_OK"
                                     " total_tokens=" mix-toks
                                     " metal_waves=" mix-waves
                                     " wall_ms=" (inexact->exact (round mix-ms))
                                     " baseline_1tok_s=" (inexact->exact (round base-tps))
                                     " effective_tqs_tok_s=" (inexact->exact (round eff-tqs))
                                     " amplification_x=" (/ (exact->inexact mix-toks) (exact->inexact (fxmax 1 mix-waves))))))))))
              (begin
                (residency-wave-guard-attach-circuit-breaker! #f)
                (residency-wave-guard-attach-floor-governor! #f)
                (when mh (close-device-graph-span-handle! mh))
                (stop-span-kernel-supervisor! sp-sup)
                (stop-mcone-hole-supervisor! mc-sup)
                (track-switcher-close! sw)
                (floor-governor-release-model! fg 'primary-gen)
                (floor-governor-close! fg)))))))))
