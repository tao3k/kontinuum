;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Verification for Universe-A Bounded Thinking -> `</think>` ->
;;; Deterministic `R1` Grammar FSM Seamless Handoff (`TG-1 .. TG-4`):
;;;   - `TG-1`: Answer-headroom-conserving think budget clamping (`max_tokens >= 24`)
;;;   - `TG-2`: Phase-strict `REASONING -> </think> -> CONTENT` handoff with zero bleed
;;;   - `TG-3`: Multi-actor concurrent stream isolation under bounded thinking + grammar
;;;   - `TG-4`: Disjoint effort-tier / explicit `max_thinking_tokens` wire round-trip

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy
                 +ect-min-explicit-think-budget+
                 +ect-max-explicit-think-budget+
                 ect-encode-effort-wire
                 ect-decode-effort-wire
                 ect-answer-headroom-reserve
                 ect-clamp-think-budgets-for-max-tokens
                 ect-think-grammar-two-phase-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/live-stream-adapter
                 ect-stream-create-guard
                 ect-stream-in-think-phase?
                 ect-stream-classify-token!
                 ect-stream-force-close-ready?
                 ect-stream-think-tokens
                 ect-live-stream-guard-max-think-budget
                 ect-live-stream-guard-soft-think-budget
                 ect-live-stream-guard-min-think-floor)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/chat-session-orchestrator
                 chat-session-parse-reasoning-effort
                 chat-session-resolve-effort-wire)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/reasoning-parser
                 StandardThinkTagParser.
                 create-streaming-reasoning-parser
                 reasoning-parser-telemetry)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming
                 make-delimited-token-streamer
                 with-delimited-reasoning-stream!
                 idwr-eff-emit-typed-piece!))

(export delimited-think-to-grammar-handoff-pbt-test)

(def (%mock-probe-chat-ids think?)
  (if think? '(10 20 9001) '(10 20 9001 9002 9003)))

(def (%mock-decode-toks toks)
  (apply string-append
         (map (lambda (t)
                (cond ((fx= t 9001) "<think>")
                      ((fx= t 9002) "</think>")
                      ((fx= t 9003) "\n")
                      (else "x")))
              toks)))

(def delimited-think-to-grammar-handoff-pbt-test
  (test-suite "Universe-A Bounded Thinking -> </think> -> R1 Grammar Handoff (TG-1..TG-4)"

    (test-case "TG-1: Answer headroom guarantee across max_tokens and effort tiers"
      (for-each
        (lambda (mt)
          (let ((res (ect-answer-headroom-reserve mt)))
            (check (and (fx>= res 16) (fx<= res 64)) => #t)
            (for-each
              (lambda (clen)
                (for-each
                  (lambda (raw-h)
                    (let-values (((mf sf hf) (ect-clamp-think-budgets-for-max-tokens 32 512 raw-h mt clen)))
                      (check (fx>= hf 1) => #t)
                      (check (fx<= (fx+ hf clen) (fx- mt res)) => #t)
                      (check (fx<= mf sf) => #t)
                      (check (fx<= sf hf) => #t)))
                  '(0 64 192 320 768 1536)))
              '(1 2 4))))
        '(24 48 96 160 256 512 2048))
      ;; Live guard constructed with `max_tokens = 160` and `effort = 0` MUST clamp hard budget below 160!
      (let* ((g (ect-stream-create-guard
                  'mock-prog #t 1 %mock-probe-chat-ids %mock-decode-toks
                  reasoning-effort: 0 max-tokens-opt: 160))
             (hb (ect-live-stream-guard-max-think-budget g))
             (sb (ect-live-stream-guard-soft-think-budget g))
             (mf (ect-live-stream-guard-min-think-floor g)))
        (check (and (fx> hb 0) (fx<= hb 105)) => #t)
        (check (fx<= mf sb) => #t)
        (check (fx<= sb hb) => #t))
      ;; Live guard constructed with explicit wire budget `48` clamps hard budget to `<= 48`!
      (let* ((g (ect-stream-create-guard
                  'mock-prog #t 1 %mock-probe-chat-ids %mock-decode-toks
                  reasoning-effort: 48 max-tokens-opt: 160)))
        (check (ect-live-stream-guard-max-think-budget g) => 48)))

    (test-case "TG-2: Two-phase dispatch gate & phase-strict REASONING -> </think> -> CONTENT isolation"
      (check (ect-think-grammar-two-phase-admissible? #t #t #t #t) => #t)
      (check (ect-think-grammar-two-phase-admissible? #f #t #t #t) => #f)
      (check (ect-think-grammar-two-phase-admissible? #t #f #t #t) => #f)
      (check (ect-think-grammar-two-phase-admissible? #t #t #f #t) => #f)
      (check (ect-think-grammar-two-phase-admissible? #t #t #t #f) => #f)
      ;; Drive real stream guard to force-close at budget = 16, then verify zero bleed!
      (let* ((g (ect-stream-create-guard
                  'mock-prog #t 1 %mock-probe-chat-ids %mock-decode-toks
                  reasoning-effort: 16 max-tokens-opt: 160))
             (r-count 0)
             (c-count 0))
        (let lp ((step 0))
          (when (and (fx< step 32) (not (ect-stream-force-close-ready? g)))
            (let-values (((ph cl? _p) (ect-stream-classify-token! g (fx+ 100 step) "step ")))
              (check ph => 'reasoning)
              (check cl? => #f)
              (set! r-count (fx+ r-count 1)))
            (lp (fx+ step 1))))
        (check (ect-stream-force-close-ready? g) => #t)
        (check (fx<= r-count 16) => #t)
        ;; Simulate natural/forced `</think>` token 9002 closing think phase:
        (let-values (((ph-cl cl-now? _p) (ect-stream-classify-token! g 9002 "</think>")))
          (check ph-cl => 'drop)
          (check cl-now? => #t)
          (check (ect-stream-in-think-phase? g) => #f))
        ;; Every Phase-2 R1 JSON token must classify strictly as `'content` with zero reasoning bleed!
        (for-each
          (lambda (pc)
            (let-values (((ph cl? eff) (ect-stream-classify-token! g 500 pc)))
              (check ph => 'content)
              (check cl? => #f)
              (check eff => pc)
              (set! c-count (fx+ c-count 1))))
          '("{" "\"answer\":" "391" "}"))
        (check c-count => 4)
        (check (ect-stream-think-tokens g) => (fx+ r-count 1))))

    (test-case "TG-3: Delimited streaming reasoning/content separation across concurrent actors"
      (let* ((strm (make-delimited-token-streamer))
             (r1   (make-atomic-box '()))
             (c1   (make-atomic-box '()))
             (r2   (make-atomic-box '()))
             (c2   (make-atomic-box '()))
             (run-actor
               (lambda (rbox cbox think-pcs json-pcs)
                 (let ((rp (create-streaming-reasoning-parser StandardThinkTagParser.)))
                   (with-delimited-reasoning-stream!
                     strm rp
                     (lambda (_s _t pc) (atomic-box-set! rbox (cons pc (atomic-box-ref rbox))) #t)
                     (lambda (_s _t pc) (atomic-box-set! cbox (cons pc (atomic-box-ref cbox))) #t)
                     (lambda (_s) (void))
                     (lambda ()
                       (for-each (lambda (p) (idwr-eff-emit-typed-piece! strm 'reasoning 0 1 p)) think-pcs)
                       (for-each (lambda (p) (idwr-eff-emit-typed-piece! strm 'content 1 2 p)) json-pcs)))
                   (reasoning-parser-telemetry rp))))
             (t1 (spawn (lambda () (run-actor r1 c1 '("alpha " "plan.") '("{\"k\":\"v1\"}")))))
             (t2 (spawn (lambda () (run-actor r2 c2 '("beta " "plan.") '("{\"k\":\"v2\"}")))))
             (tel1 (thread-join! t1))
             (tel2 (thread-join! t2)))
        (check (apply string-append (reverse (atomic-box-ref r1))) => "alpha plan.")
        (check (apply string-append (reverse (atomic-box-ref c1))) => "{\"k\":\"v1\"}")
        (check (apply string-append (reverse (atomic-box-ref r2))) => "beta plan.")
        (check (apply string-append (reverse (atomic-box-ref c2))) => "{\"k\":\"v2\"}")
        (check (cdr (assq 'reasoning-chunks tel1)) => 2)
        (check (cdr (assq 'content-chunks tel1)) => 1)
        (check (cdr (assq 'reasoning-chunks tel2)) => 2)
        (check (cdr (assq 'content-chunks tel2)) => 1)))

    (test-case "TG-4: Disjoint effort-tier / explicit max_thinking_tokens wire round-trip"
      (for-each
        (lambda (sym)
          (let ((w (ect-encode-effort-wire sym 0)))
            (let-values (((ds db) (ect-decode-effort-wire w)))
              (check ds => sym)
              (check db => 0))))
        '(0 1 2 3))
      (for-each
        (lambda (bud)
          (let ((w (ect-encode-effort-wire 2 bud)))
            (let-values (((ds db) (ect-decode-effort-wire w)))
              (check ds => 0)
              (check db => bud))))
        '(16 32 48 64 128 512 4096 16384))
      ;; Gateway request parsing honors `max_thinking_tokens`, `thinking_budget`, and `reasoning_effort = none`!
      (let* ((req1 (hash ("reasoning_effort" "low") ("max_thinking_tokens" 48)))
             (req2 (hash ("reasoning_effort" "medium") ("thinking_budget" 96)))
             (req3 (hash ("reasoning_effort" "none") ("max_thinking_tokens" 64)))
             (req4 (hash ("reasoning_effort" "high"))))
        (check (chat-session-resolve-effort-wire req1 #f (chat-session-parse-reasoning-effort req1 #f)) => 48)
        (check (chat-session-resolve-effort-wire req2 #f (chat-session-parse-reasoning-effort req2 #f)) => 96)
        (check (chat-session-resolve-effort-wire req3 #f (chat-session-parse-reasoning-effort req3 #f)) => 0)
        (check (chat-session-resolve-effort-wire req4 #f (chat-session-parse-reasoning-effort req4 #f)) => 3)))))
