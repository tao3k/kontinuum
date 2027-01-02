;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0073 Phase 2 (Plane B) Integration Test:
;;;   1. Embedded `:gerbil-ascent` transitive Datalog subgoal closure ->
;;;      `'short-circuit-think` + SRFI-226 `'ascent-subgoal-solved` effect.
;;;   2. Contradiction detection -> `'early-rewind-contradiction` + SRFI-226
;;;      `'ascent-contradiction` abort-effect unwind.
;;;   3. Fail-closed `Audit0ULP` custody guard (`'custody-audit-blocked`,
;;;      `Qwen4EscapeVelocitySafety.lean` Thm 8).
;;;   4. Exact `ContinuationChoiceElimination.lean` 4-cell receipt decision rule
;;;      across ALL 16 subsets (`8 forced-yes`, `4 forced-no`, `4 ambiguous`) +
;;;      contradictory receipt detection.
;;;   5. Supervised Actor-Fanout `:std/actor` Lane-B async probe & clean zero-leak teardown.

(import :std/test
        :std/sync/completion
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools)

(export ascent-think-coprocessor-test)

(def ascent-think-coprocessor-test
  (test-suite "ADR-0073 Phase 2: Ascent Think Co-Processor & Receipt Choice Elimination"

    (test-case "Transitive Datalog subgoal closure short-circuits <think> and fires SRFI-226 effect"
      (set-ascent-think-effect-dispatcher! try-perform!)
      (reset-ascent-think-coprocessor-metrics!)
      (let* ((spec (make-ascent-think-spec
                     '((x is_prime true))
                     '((is_prime is_integer)
                       (is_integer is_rational)
                       (is_rational satisfies_contract))
                     '((is_prime is_composite))
                     '((x satisfies_contract true))))
             (fired #f)
             (ht (make-effect-handler-table
                   (cons 'ascent-subgoal-solved
                         (make-tail-effect-handler
                           (lambda (vd)
                             (set! fired (ascent-think-verdict-conclusion-text vd))
                             vd)))))
             (v (with-effect-handlers ht
                  (lambda ()
                    (ascent-think-step-with-effects! spec '() #f)))))
        (check (ascent-think-verdict-action v) => 'short-circuit-think)
        (check (length (ascent-think-verdict-solved-goals v)) => 1)
        (check (fx>= (ascent-think-verdict-derived-count v) 4) => #t)
        (check (string? fired) => #t)
        (let* ((suf "</think>")
               (n (string-length fired))
               (m (string-length suf)))
          (check (and (fx>= n m) (string=? (substring fired (fx- n m) n) suf)) => #t))))

    (test-case "Contradiction triggers immediate early-rewind via SRFI-226 abort-effect-handler"
      (let* ((spec (make-ascent-think-spec
                     '((x is_prime true))
                     '((divisible_by_4 is_composite))
                     '((is_prime is_composite))
                     '((x satisfies_contract true))))
             (ht (make-effect-handler-table
                   (cons 'ascent-contradiction
                         (make-abort-effect-handler
                           (lambda (vd)
                             (list 'aborted-for-rewind
                                   (ascent-think-verdict-action vd)
                                   (length (ascent-think-verdict-conflicts vd))))))))
             (res (with-effect-handlers ht
                    (lambda ()
                      ;; Live streamed clause introduces contradiction via implication
                      (ascent-think-step-with-effects! spec '((x divisible_by_4 true)) #f)
                      'must-not-reach))))
        (check (car res) => 'aborted-for-rewind)
        (check (cadr res) => 'early-rewind-contradiction)
        (check (fx>= (caddr res) 1) => #t)))

    (test-case "Audit0ULP custody strictly fail-closes Plane B (Qwen4EscapeVelocitySafety Thm 8)"
      (let* ((spec (make-ascent-think-spec
                     '((x is_prime true))
                     '((is_prime satisfies_contract))
                     '()
                     '((x satisfies_contract true))))
             (v (ascent-deduce-think-state spec '() #t)))
        (check (ascent-think-verdict-action v) => 'custody-audit-blocked)
        (check (ascent-think-verdict-derived-count v) => 0)
        (check (ascent-think-verdict-conclusion-text v) => "")))

    (test-case "Exact ContinuationChoiceElimination.lean 4-cell receipt decision across all 16 subsets"
      ;; Matches `ContinuationChoiceElimination.lean` worked example:
      ;; Universe = {0, 1, 2, 3}, pos = {{0, 1}}, neg = {{1, 2}}.
      ;; Effective U = {0, 3}, P_U = {{0}}.
      ;; Across all 16 subsets Q of {0,1,2,3}:
      ;;   - Q contains 0               -> 8 forced-yes
      ;;   - Q disjoint from {0, 3}     -> 4 forced-no ({}, {1}, {2}, {1,2})
      ;;   - Q has 3 but not 0          -> 4 ambiguous ({3}, {1,3}, {2,3}, {1,2,3})
      (let ((univ '(0 1 2 3))
            (pos  '((0 1)))
            (neg  '((1 2)))
            (n-yes 0) (n-no 0) (n-amb 0))
        (let lp ((mask 0))
          (when (fx< mask 16)
            (let* ((q (let build ((b 0) (acc '()))
                        (if (fx>= b 4)
                          (reverse acc)
                          (build (fx+ b 1)
                                 (if (not (fx= (fxand mask (fxarithmetic-shift-left 1 b)) 0))
                                   (cons b acc)
                                   acc)))))
                   (verdict (ascent-decide-from-receipts univ pos neg q)))
              (cond
               ((eq? verdict 'forced-yes) (set! n-yes (fx+ n-yes 1)))
               ((eq? verdict 'forced-no)  (set! n-no  (fx+ n-no  1)))
               ((eq? verdict 'ambiguous)  (set! n-amb (fx+ n-amb 1)))
               (else (error "unexpected verdict" verdict))))
            (lp (fx+ mask 1))))
        (check n-yes => 8)
        (check n-no  => 4)
        (check n-amb => 4)
        ;; Contradictory receipt: pos={0,1} completely covered by neg={0,1}
        (check (ascent-decide-from-receipts '(0 1 2) '((0 1)) '((0 1)) '(0))
               => 'contradictory)))

    (test-case "Supervised Lane-B :std/actor async probe, live lifecycle & zero-leak teardown"
      (install-ascent-think-coprocessor!)
      (let* ((actor (spawn-ascent-think-coprocessor!))
             (spec  (make-ascent-think-spec
                      '((doc_a verified true))
                      '((verified ready_to_answer))
                      '()
                      '((doc_a ready_to_answer true))))
             (fut   (ascent-think-probe-async actor spec '() #f))
             (v     (completion-wait! fut))
             (tel   (ascent-think-coprocessor-telemetry)))
        (check (ascent-think-verdict-action v) => 'short-circuit-think)
        (check (hash-get tel "domain") => "reasoning/temporal-causality")
        (check (hash-get tel "hot_path_wired") => #t)
        (check (hash-get tel "live_actor") => #t)
        (check (fx> (hash-get tel "probes") 0) => #t)
        (check (stop-ascent-think-coprocessor! actor) => 'stopped)
        (check (shutdown-ascent-think-coprocessor!) => 'stopped)
        (check (hash-get (ascent-think-coprocessor-telemetry) "live_actor") => #f)))

    (test-case "Live streaming <think> clause extractor -> Lane-B actor -> forced </think> draft staging"
      (reset-ascent-think-coprocessor-metrics!)
      (install-ascent-think-coprocessor!)
      (let* ((spec (make-ascent-think-spec
                     '()
                     '((is_valid ready_for_commit)
                       (ready_for_commit goal_done))
                     '((is_valid corrupted))
                     '((tx1 goal_done ok))))
             (enc  (lambda (txt) (vector 101 102 103 (string-length txt))))
             (req-id "req-live-think-1")
             (sbuf (make-s32vector 8 0))
             (eff-hit #f))
        (attach-req-ascent-think-stream! req-id spec #f)
        (check (ascent-extract-clause-facts "step 1: fact(tx1, is_valid, ok) done")
               => '((tx1 is_valid ok)))
        ;; Stream pieces across `<think>` boundary; clause triggers non-blocking Lane-B actor probe.
        (check (ascent-think-observe-piece! req-id "<think> checking " enc) => 'continue)
        (let ((r2 (ascent-think-observe-piece! req-id "assert(tx1, is_valid, ok)" enc)))
          (check (or (eq? r2 'probe-dispatched) (eq? r2 'short-circuit-think)) => #t))
        ;; Harvest Lane-B verdict under SRFI-226 effect handler.
        (let ((ht (make-effect-handler-table
                    (cons 'ascent-subgoal-solved
                          (make-tail-effect-handler
                            (lambda (vd)
                              (set! eff-hit (ascent-think-verdict-action vd))
                              vd))))))
          (with-effect-handlers ht
            (lambda ()
              (ascent-think-await-pending! req-id enc))))
        (check eff-hit => 'short-circuit-think)
        ;; Verify forced-closure token span is staged directly for `spec-batch.ss`!
        (let ((nw (ascent-think-stage-forced-drafts! req-id 6 sbuf)))
          (check nw => 4)
          (check (s32vector-ref sbuf 0) => 101)
          (check (s32vector-ref sbuf 1) => 102)
          (check (s32vector-ref sbuf 2) => 103))
        (check (ascent-think-stage-forced-drafts! req-id 6 sbuf) => 0)
        (detach-req-ascent-think-stream! req-id)
        (check (hash-get (ascent-think-coprocessor-telemetry) "active_streams") => 0)
        (shutdown-ascent-think-coprocessor!)))

    (test-case "DraftProvider Lane-B lookahead hook registration and clean unregister"
      (reset-draft-provider-metrics!)
      (let ((seen 0))
        (register-frontier-lookahead-hook!
          (lambda (_f drafted _pid) (set! seen (fx+ seen drafted))))
        (unregister-frontier-lookahead-hook!)
        (check (hash-get (draft-provider-telemetry) "lookahead_hook_fires") => 0)
        (check seen => 0)))

    (test-case "C7/C8/C9 CALM frontier, opaque isTop frame & max-rewinds ranking guards"
      (reset-ascent-think-coprocessor-metrics!)
      (let* ((neg-spec  (make-ascent-think-spec
                          '((x is_prime true))
                          '((is_prime satisfies_contract))
                          '((is_prime is_composite))
                          '((x satisfies_contract true))))
             (mono-spec (make-ascent-think-spec
                          '((x is_prime true))
                          '((is_prime satisfies_contract))
                          '()
                          '((x satisfies_contract true))))
             (fired? #f)
             (ht (make-effect-handler-table
                   (cons 'ascent-subgoal-solved
                         (make-tail-effect-handler (lambda (vd) (set! fired? #t) vd)))
                   (cons 'ascent-contradiction
                         (make-tail-effect-handler (lambda (vd) (set! fired? #t) vd))))))
        ;; Stratified negation (`contradictions` non-empty) MUST wait when frontier is open:
        (let ((v-open (with-effect-handlers ht
                        (lambda () (ascent-think-step-with-effects! neg-spec '() #f #f #f)))))
          (check (ascent-think-verdict-action v-open) => 'await-frontier-closed)
          (check fired? => #f))
        ;; Opaque indirect-call frame (`isTop = #t`) blocks negation close even when tracked frontier closed:
        (let ((v-top (with-effect-handlers ht
                       (lambda () (ascent-think-step-with-effects! neg-spec '() #f #t #t)))))
          (check (ascent-think-verdict-action v-top) => 'await-frontier-closed)
          (check fired? => #f))
        ;; Purely monotone spec (`contradictions = '()`) CAN short-circuit under open frontier (CALM):
        (let ((v-mono (ascent-deduce-think-state mono-spec '() #f #f #f)))
          (check (ascent-think-verdict-action v-mono) => 'short-circuit-think))
        ;; Exhausted rewind budget (`rewinds-used == max-rewinds`) fails closed without abort livelock:
        (let ((v-cap (with-effect-handlers ht
                       (lambda ()
                         (ascent-think-step-with-effects!
                           neg-spec '((x is_composite true)) #f #t #f 3 3)))))
          (check (ascent-think-verdict-action v-cap) => 'rewind-budget-exhausted)
          (check fired? => #f))
        (let ((tel (ascent-think-coprocessor-telemetry)))
          (check (hash-get tel "frontier_blocks") => 2)
          (check (hash-get tel "rewind_budget_exhausted") => 1))))

    (test-case "C1/C2/C5/C6/C7/C8/C9b formal contract enforcement across Reasoning & Strata"
      ;; C6: 60-bit unboxed fixnum residency word (no 16-bit ABA wrap across 65535 -> 65536 -> 1000000)
      (let ((w0 (strata-pack-word 1 3 0))
            (wh (strata-pack-word 1 3 65535))
            (wn (strata-pack-word 1 3 65536))
            (w1m (strata-pack-word 2 16383 1000000)))
        (check (strata-word-epoch wh) => 65535)
        (check (strata-word-epoch wn) => 65536)
        (check (fx> wn wh) => #t)
        (check (not (fx= wn w0)) => #t)
        (check (strata-word-tier w1m) => 2)
        (check (strata-word-pins w1m) => 16383)
        (check (strata-word-epoch w1m) => 1000000))
      ;; C6 strict '>' dual-epoch reclamation (rejects == off-by-one!)
      (check (moe-strata-dual-epoch-reclaim-ok? 2 2 1) => #t)
      (check (moe-strata-dual-epoch-reclaim-ok? 1 2 1) => #f)
      (check (moe-strata-dual-epoch-reclaim-ok? 2 1 1) => #f)
      ;; C1 MoE DRAM break-even & C2xC1 PLE burst chunking
      (check (moe-spec-window-admissible? 16 4 8 1000 100 0) => #t)
      (check (moe-spec-window-admissible? 221 8 8 1000 100 0) => #f)
      (check (dfa-ple-safe-max-span 63 16 4) => 4)
      (check (dfa-ple-safe-max-span 2 16 4) => 2)
      ;; C9b adaptive DRed vs batch crossover
      (check (ascent-use-dred-incremental? 10 5 100) => #t)
      (check (ascent-use-dred-incremental? 50 0 100) => #f)
      ;; C5 x C7 x C8 CALM frontier deferral, opaque-frame guard, unified rewind floor & rank cap
      (let ((rid "req-c5-c7-c8")
            (spec (make-ascent-think-spec
                    '() '((a b)) '() '((x b ok)))))
        (attach-req-ascent-think-stream! rid spec #f 2)
        (ascent-think-set-frontier! rid #f #f)
        (check (ascent-think-observe-piece! rid "<think> fact(x, a, ok)" #f)
               => 'frontier-open-deferred)
        (ascent-think-set-frontier! rid #t #t)
        (check (ascent-think-observe-piece! rid " fact(x, a, ok)" #f)
               => 'frontier-open-deferred)
        (ascent-think-advance-floors! rid 12 20)
        (check (ascent-think-unified-rewind-floor rid) => 20)
        (check (ascent-think-request-rewind! rid 15) => 'unresolved)
        (check (ascent-think-request-rewind! rid 20) => 'rewind-admitted)
        (check (ascent-think-request-rewind! rid 25) => 'rewind-admitted)
        (check (ascent-think-request-rewind! rid 25) => 'unresolved)
        (detach-req-ascent-think-stream! rid)))

    (test-case "Ceiling XXXII (M31) streaming HTTP/SSE M19 post-close </think> de-echo hygiene"
      (reset-ascent-think-deduction-metrics!)
      ;; 1. Chunk-split duplicate `</think>` after first close is suppressed cleanly
      (let-values (((step! flush! stats) (make-sse-m19-deecho-filter #f)))
        (let* ((pieces '("<think>verify node A</th" "ink>\n</" "thi" "nk>\nNode A is quarantined.</think>"))
               (emitted (apply string-append (append (map step! pieces) (list (flush!)))))
               (st (stats)))
          (check emitted => "<think>verify node A</think>\n\nNode A is quarantined.")
          (check (cdr (assq 'think-closed? st)) => #t)
          (check (cdr (assq 'echoes-suppressed st)) => 2)))
      ;; 2. Normal partial `<` prose at EOF flushes intact without data loss
      (let-values (((step! flush! _stats) (make-sse-m19-deecho-filter #f)))
        (let ((emitted (string-append (step! "a < b and c </") (flush!))))
          (check emitted => "a < b and c </")))
      ;; 3. Sync HTTP responder sanitizer preserves first close and strips duplicates
      (check (sanitize-http-dup-think-close "<think>ok</think>Final</think>!")
             => "<think>ok</think>Final!"))))
