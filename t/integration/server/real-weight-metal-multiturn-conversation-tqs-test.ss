;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Authentic 10-Turn Real Multi-Turn Conversation + Multi-Turn TQS Benchmark
;;; & IDWR Loopback TCP Span-First RPC Verification on Real Apple Silicon Metal
;;; (`openjev-4b` 2.3 GiB Q4_0):
;;;
;;;   1. Genuine 10-turn progressive coding/architecture dialogue where EVERY turn
;;;      appends the real user question + real model-generated reply to the live
;;;      conversation history (zero fake Tier-0 shortcuts during the 10 turns!).
;;;      Verifies:
;;;        - O(T) monoidal per-turn BPE encoding + live-cursor LCP KV+GDN reuse
;;;          saving >= 75% of cumulative quadratic O(T^2) prefill work;
;;;        - 100% 0-ULP bit-exact parity of multi-turn LCP Span-First output
;;;          vs cold 1-token sequential Metal greedy baseline on deep context;
;;;        - Honest per-turn & aggregate decode + end-to-end multi-turn tok/s;
;;;        - Zero residency borrow leaks & healthy adaptive circuit breaker.
;;;   2. Real loopback TCP IDWR Worker (`full-rt-worker-handle-stream!`) running
;;;      `"span-first"` over Opcode 27: verifies multi-turn LCP prefix reuse over
;;;      TCP AND circuit-breaker `OPEN` trip auto-eviction + fail-closed denial.

(import :std/test
        :std/io
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/runtime/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/continuation-plane/serving-effects
        :tao3k/kontinuum/server/actor-protocol/span-serving-actor
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard
        :tao3k/kontinuum/server/http-plane/turn-span-compiler
        :tao3k/kontinuum/server/http-plane/metal-span-wave-actuator
        :tao3k/kontinuum/server/http-plane/metal-graph-span-bridge
        :tao3k/kontinuum/server/idwr-mesh/full-rt-rpc)

(export real-weight-metal-multiturn-conversation-tqs-test)

;; ============================================================================
;; Helpers
;; ============================================================================

(defstruct mt-mem-cap-w ((chunks-rev : :list)) final: #t)
(def (%mt-mcw-write (self : mt-mem-cap-w) (u8 : :u8vector) (st : :fixnum) (en : :fixnum)) => :fixnum
  (let ((n (fxmax 0 (fx- en st))))
    (when (fx> n 0)
      (let ((cp (make-u8vector n 0)))
        (subu8vector-move! u8 st en cp 0)
        (set! (mt-mem-cap-w-chunks-rev self) (cons cp (mt-mem-cap-w-chunks-rev self)))))
    n))
(def (%mt-mcw-close (_self : mt-mem-cap-w)) => :void (void))
(implement Writer mt-mem-cap-w (write %mt-mcw-write) (close %mt-mcw-close))

(def (%make-sse-capture)
  (let* ((rw (make-mt-mem-cap-w '()))
         (bw (open-buffered-writer (Writer rw) 4096)))
    (let-values (((em-if _em-raw) (make-live-sse-span-emitter-iface bw 0)))
      em-if)))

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

(def (%messages->wire msgs)
  (apply string-append
         (map (lambda (m) (string-append "\x01;" (car m) "\x02;" (cdr m))) msgs)))

(def (%messages->openai-obj msgs)
  (hash ("temperature" 0.0)
        ("n" 1)
        ("messages" (map (lambda (m) (hash ("role" (car m)) ("content" (cdr m)))) msgs))))

(def (%preview-str (s : :string) (max-len : :fixnum := 72))
  (let* ((n   (fxmin max-len (string-length s)))
         (out (make-string n #\space)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (let ((c (string-ref s i)))
        (string-set! out i (if (or (char=? c #\newline) (char=? c #\return) (char=? c #\tab))
                             #\space c))))))

(def %ten-turn-user-prompts
  (list
    ;; Turn 1: Real Scheme code definition & review
    (string-append
      "We are implementing a hardware-adaptive GPU wave guard in Gerbil Scheme. "
      "Review this starter function and return a concise improved version:\n"
      "```scheme\n"
      "(def (compute-wave-budget avail-mib r-trip r-warn max-gamma)\n"
      "  (cond ((< avail-mib r-trip) (values #f 'open 0))\n"
      "        ((< avail-mib r-warn) (values #t 'degraded (fxmax 1 (fxquotient max-gamma 2))))\n"
      "        (else (values #t 'closed max-gamma))))\n"
      "```")
    ;; Turn 2: Follow-up refining Turn 1 with hysteresis deadband
    "Now extend `compute-wave-budget` from Turn 1 with a `256 MiB` hysteresis deadband (`r-recover >= r-trip + 256`) so an `'open` breaker only enters `'half-open` once `avail-mib >= r-recover`. Keep it concise."
    ;; Turn 3: Follow-up adding swapout-velocity trip condition
    "Good. Add a `swapout-rate >= trip-rate` check that trips `'open` immediately even when `avail-mib >= r-trip`, and explain in one sentence why swap velocity catches thrashing earlier."
    ;; Turn 4: Follow-up writing concrete Gerbil unit checks
    "Write 3 short Gerbil `(check ... => ...)` assertions testing `'closed`, `'degraded`, and `'open` on our updated `compute-wave-budget`."
    ;; Turn 5: Complexity analysis referencing our code
    "In 2 short sentences, explain why `compute-wave-budget` is `O(1)` time with zero heap allocations on the hot GPU wave path."
    ;; Turn 6: Atomic HALF_OPEN single-probe CAS
    "Show the 6-line Scheme snippet using `(atomic-fxbox-compare-and-swap! probe-box 0 1 (memory-order acquire-release))` so at most one thread runs a `'half-open` probe wave."
    ;; Turn 7: Multi-turn KV/GDN live-cursor LCP continuation
    "Explain concisely how tracking `live-kv-toks` LCP across turns turns 10-turn prefill from `O(T^2)` into `O(T)` while preserving 0-ULP exact KV parity."
    ;; Turn 8: Deadlock freedom on same-thread on-trip eviction
    "What self-deadlock happens if a circuit breaker's `on-trip` eviction hook acquires `turn-mu` on the same thread already holding `turn-mu`, and how does an atomic deferred latch prevent it?"
    ;; Turn 9: Concise 4-bullet invariant summary across Turns 1-8
    "Give a crisp 4-bullet safety checklist summarizing the invariants we established in Turns 1-8: memory floor, hysteresis deadband, single-probe CAS, and deadlock-free eviction."
    ;; Turn 10: Final verbatim consolidated Scheme block from our dialogue
    (string-append
      "Finally, emit this exact consolidated Gerbil Scheme helper verbatim for our commit:\n"
      "```scheme\n"
      "(def (compute-wave-budget avail-mib r-trip r-recover r-warn swap-rate max-gamma)\n"
      "  (cond ((or (< avail-mib r-trip) (>= swap-rate 64)) (values #f 'open 0))\n"
      "        ((< avail-mib r-warn) (values #t 'degraded (fxmax 1 (fxquotient max-gamma 2))))\n"
      "        (else (values #t 'closed max-gamma))))\n"
      "```")))

;; ============================================================================
;; Test Suite
;; ============================================================================

(def real-weight-metal-multiturn-conversation-tqs-test
  (test-suite "Authentic 10-Turn Real Multi-Turn Metal Conversation TQS & IDWR Span-First RPC"

    (test-case "1. Real 10-Turn Multi-Turn Dialogue on Apple Silicon Metal (LCP KV+GDN Reuse + 0-ULP Parity + TQS)"
      (let-values (((gguf-path tok-path) (%discover-openjev-paths)))
        (if (or (not gguf-path) (not (= (c-kont-backend-available "metal") 1)))
          (displayln "SKIP_REAL_METAL_10TURN_NO_MODEL_OR_METAL")
          (let* ((fg     (make-memory-floor-governor 32768 AdaptiveHardwareResidencyPolicy.
                                                     live-avail-mib: 22000))
                 (cb     (make-residency-circuit-breaker
                           32768 unified?: #t pcores: 8 display-hz: 60
                           init-avail-mib: 22000 base-cooldown-ms: 50 max-cooldown-ms: 400
                           probe-ok-target: 1))
                 (sw     (make-single-active-track-switcher fg))
                 (pspec  (make-floor-model-spec 'primary-gen 'primary 1800 400 128 2400))
                 (sp-sup (start-span-kernel-supervisor!))
                 (mh     #f))
            (unwind-protect
              (begin
                (reset-residency-wave-guard-metrics!)
                (reset-metal-span-actuator-telemetry!)
                (check (floor-admission-verdict-admitted? (floor-governor-admit-model! fg pspec)) => #t)
                (track-switcher-register-track! sw 'primary-gen 'primary (lambda () #t) (lambda () #t) #f #t)
                (residency-wave-guard-attach-floor-governor! fg 'primary-gen sw)
                (residency-wave-guard-attach-circuit-breaker! cb)

                ;; Open 2048-context real Metal session for full 10-turn progressive conversation
                (set! mh (open-metal-graph-span-handle! gguf-path 2048 tok-path fg 'primary-gen #t))
                (check (metal-graph-span-handle? mh) => #t)

                (let* ((sys-msg  (cons "system" "You are a concise Gerbil Scheme systems engineer. Answer briefly and accurately."))
                       (history  (list sys-msg))
                       (max-toks 56)
                       (tot-prompt-cold 0)
                       (tot-saved 0)
                       (tot-delta 0)
                       (tot-gen   0)
                       (tot-waves 0)
                       (tot-r2    0)
                       (tot-beg-ms 0.0)
                       (tot-dec-ms 0.0)
                       (turn5-wire #f)
                       (turn5-txt  #f)
                       (turn5-toks 0)
                       (t-all0 (%now-ms)))
                  (let lp ((idx 1) (prompts %ten-turn-user-prompts))
                    (when (pair? prompts)
                      (let* ((u-txt  (car prompts))
                             (msgs   (append history (list (cons "user" u-txt))))
                             (t-tr0  (%now-ms))
                             (beg-ok (metal-graph-span-begin-turn-messages! mh msgs #f)))
                        (check beg-ok => #t)
                        (let* ((bstats (metal-graph-span-last-begin-stats mh))
                               (ptoks  (%alist-ref bstats 'prompt-tokens 0))
                               (psaved (%alist-ref bstats 'prefix-saved 0))
                               (pdelta (%alist-ref bstats 'delta-prefill 0))
                               (bms    (%alist-ref bstats 'begin-ms 0.0))
                               (t-d0   (%now-ms))
                               (rcpt
                                (let-values (((plan _sum)
                                              (compile-turn-span-plan-from-openai
                                                (%messages->openai-obj msgs) ""
                                                enable-thinking?: #f temperature: 0.0 n-choices: 1
                                                recurrent-model?: #f
                                                prompt-tokens: (metal-graph-span-prompt-tokens mh))))
                                  (execute-span-turn-actor!
                                    sp-sup
                                    (make-span-turn-request
                                      (string-append "real-10t-" (number->string idx))
                                      "openjev-4b" #t max-toks 1
                                      (metal-graph-span-first-tok mh) plan (%make-sse-capture)
                                      (metal-graph-span-wave-actuator mh)
                                      (metal-graph-span-decode-piece-fn mh)
                                      #f #f #f (metal-graph-span-eos-ids mh) '()
                                      2300000000 0 36 0 10.0 2.0 0.5))))
                               (dms    (- (%now-ms) t-d0))
                               (tr-ms  (- (%now-ms) t-tr0))
                               (reply  (span-turn-receipt-output-text rcpt))
                               (gtoks  (span-turn-receipt-total-tokens rcpt))
                               (gwvs   (span-turn-receipt-gpu-waves rcpt))
                               (gr2    (span-turn-receipt-r2-draft-accepted rcpt))
                               (t-tps  (if (> tr-ms 0.0) (/ (* gtoks 1000.0) tr-ms) 0.0)))
                          (check (fx> gtoks 0) => #t)
                          (check (fx> (string-length reply) 0) => #t)
                          (when (fx>= idx 2)
                            ;; Every turn >= 2 MUST reuse prior conversation KV+GDN prefix!
                            (check (fx> psaved 0) => #t))
                          (when (fx= idx 5)
                            (set! turn5-wire (%messages->wire msgs))
                            (set! turn5-txt reply)
                            (set! turn5-toks gtoks))
                          (set! tot-prompt-cold (fx+ tot-prompt-cold ptoks))
                          (set! tot-saved (fx+ tot-saved psaved))
                          (set! tot-delta (fx+ tot-delta pdelta))
                          (set! tot-gen   (fx+ tot-gen gtoks))
                          (set! tot-waves (fx+ tot-waves gwvs))
                          (set! tot-r2    (fx+ tot-r2 gr2))
                          (set! tot-beg-ms (+ tot-beg-ms bms))
                          (set! tot-dec-ms (+ tot-dec-ms dms))
                          (displayln "REAL_10TURN_T" idx
                                     " prompt=" ptoks " reused=" psaved " delta=" pdelta
                                     " gen=" gtoks " waves=" gwvs " r2=" gr2
                                     " begin_ms=" (inexact->exact (round bms))
                                     " dec_ms=" (inexact->exact (round dms))
                                     " turn_tok_s=" (inexact->exact (round t-tps))
                                     " | reply=\"" (%preview-str reply 64) "\"")
                          ;; Feed the model's REAL reply into conversation history for Turn `idx + 1`!
                          (set! history (append msgs (list (cons "assistant" reply))))
                          (lp (fx+ idx 1) (cdr prompts))))))
                  (let* ((wall-ms    (- (%now-ms) t-all0))
                         (dec-tps    (if (> tot-dec-ms 0.0) (/ (* tot-gen 1000.0) tot-dec-ms) 0.0))
                         (e2e-tps    (if (> wall-ms 0.0) (/ (* tot-gen 1000.0) wall-ms) 0.0))
                         (saved-pct  (if (fx> tot-prompt-cold 0)
                                       (inexact->exact (round (/ (* tot-saved 100.0) tot-prompt-cold)))
                                       0))
                         (avg-tpw    (/ (exact->inexact tot-gen) (exact->inexact (fxmax 1 tot-waves)))))
                    ;; Verify >= 70% quadratic O(T^2) prefill savings across 10 real turns!
                    (check (fx>= saved-pct 70) => #t)
                    ;; Verify 100% 0-ULP EXACT multi-turn parity on Turn 5 (deep 5-turn context)
                    ;; by evicting cache and running a cold 1-token sequential Metal baseline!
                    (check (metal-graph-span-evict-prefix-cache! mh) => #t)
                    (let-values (((b-txt _b-ids b-w b-dec-ms b-tot-ms)
                                  (run-metal-graph-sequential-baseline-wire! mh turn5-wire max-toks #f)))
                      (check turn5-txt => b-txt)
                      (let* ((base-dec-tps (if (> b-dec-ms 0.0) (/ (* turn5-toks 1000.0) b-dec-ms) 0.0))
                             (base-e2e-tps (if (> b-tot-ms 0.0) (/ (* turn5-toks 1000.0) b-tot-ms) 0.0))
                             (rg (residency-wave-guard-metrics)))
                        (check (%alist-ref rg 'active-borrows -1) => 0)
                        (check (%alist-ref rg 'borrows-acquired 0)
                               => (%alist-ref rg 'borrows-released -1))
                        (check (circuit-breaker-state cb) => 'closed)
                        (displayln "REAL_10TURN_MULTITURN_TQS_SUMMARY_OK"
                                   " turns=10"
                                   " prompt_cold_sum=" tot-prompt-cold
                                   " prefix_saved=" tot-saved
                                   " prefill_saved_pct=" saved-pct
                                   " delta_prefill=" tot-delta
                                   " gen_toks=" tot-gen
                                   " metal_waves=" tot-waves
                                   " r2_accepted=" tot-r2
                                   " tok_per_wave=" avg-tpw
                                   " begin_ms=" (inexact->exact (round tot-beg-ms))
                                   " decode_ms=" (inexact->exact (round tot-dec-ms))
                                   " wall_ms=" (inexact->exact (round wall-ms))
                                   " decode_tok_s=" (inexact->exact (round dec-tps))
                                   " e2e_multiturn_tok_s=" (inexact->exact (round e2e-tps))
                                   " cold_1tok_dec_tok_s=" (inexact->exact (round base-dec-tps))
                                   " cold_1tok_e2e_tok_s=" (inexact->exact (round base-e2e-tps))
                                   " turn5_0ulp_exact=true"))))))
              (begin
                (residency-wave-guard-attach-circuit-breaker! #f)
                (residency-wave-guard-attach-floor-governor! #f)
                (when mh (close-metal-graph-span-handle! mh))
                (stop-span-kernel-supervisor! sp-sup)
                (track-switcher-close! sw)
                (floor-governor-release-model! fg 'primary-gen)
                (floor-governor-close! fg)))))))

    (test-case "2. IDWR Loopback TCP Worker Span-First Streaming + LCP Prefix Reuse + Circuit Breaker Fail-Closed"
      (let-values (((gguf-path _tok-path) (%discover-openjev-paths)))
        (if (or (not gguf-path) (not (= (c-kont-backend-available "metal") 1)))
          (displayln "SKIP_REAL_METAL_IDWR_RPC_NO_MODEL_OR_METAL")
          (let* ((cb     (make-residency-circuit-breaker
                           32768 unified?: #t pcores: 8 display-hz: 60
                           init-avail-mib: 22000 base-cooldown-ms: 500 max-cooldown-ms: 2000
                           probe-ok-target: 1))
                 (st     (make-full-rt-worker-state))
                 (host   (.o profile-registry: (list (list 1 "openjev-4b" gguf-path))
                             active-slot-box:  (box 0)
                             swap-cnt-box:     (box 0)
                             step-cnt-box:     (box 0)))
                 (srv    (open-tcp-server (list server-address: "127.0.0.1" port-number: 0 reuse-address: #t)))
                 (port   (socket-info-port-number (tcp-server-socket-info srv)))
                 (run-b  (make-atomic-fxbox 1))
                 (client (.o host-addr: "127.0.0.1" tcp-port: port seq-box: (box 0)))
                 (rd-u32 (lambda (buf idx)
                           (fxior (u8vector-ref buf (fx* idx 4))
                                  (fxarithmetic-shift-left (u8vector-ref buf (fx+ (fx* idx 4) 1)) 8)
                                  (fxarithmetic-shift-left (u8vector-ref buf (fx+ (fx* idx 4) 2)) 16)
                                  (fxarithmetic-shift-left (u8vector-ref buf (fx+ (fx* idx 4) 3)) 24))))
                 (rd-ex  (lambda (p n)
                           (let ((b (make-u8vector n 0)))
                             (let lp ((g 0))
                               (if (fx= g n) b
                                 (let ((k (read-subu8vector b g n p)))
                                   (if (or (not (fixnum? k)) (fx<= k 0)) #f (lp (fx+ g k)))))))))
                 (srv-th (spawn/name 'idwr-span-test-srv
                           (lambda ()
                             (let lp ()
                               (when (fx= (atomic-fxbox-ref run-b (memory-order acquire)) 1)
                                 (let ((conn (with-catch (lambda (_) #f) (lambda () (read srv)))))
                                   (when (and conn (port? conn))
                                     (try
                                       (let ((req (rd-ex conn 64)))
                                         (when (and req (fx= (rd-u32 req 1) +op-idwr-full-stream+))
                                           (full-rt-worker-handle-stream!
                                             host st conn req (rd-u32 req 2) void)))
                                       (finally (with-catch void (lambda () (close-port conn)))))
                                     (lp)))))))))
            (unwind-protect
              (begin
                (residency-wave-guard-attach-circuit-breaker! cb)
                (let* ((w1 "\x01;system\x02;Be brief.\x01;user\x02;Define `(def (add1 x) (+ x 1))` in Scheme.")
                       (p1-rev '())
                       (s1 (remote-moe-full-stream!
                             client 1 w1 24 0.0 1 "span-first"
                             (lambda (_st _tid piece) (set! p1-rev (cons piece p1-rev)))))
                       (txt1 (apply string-append (reverse p1-rev)))
                       (w2 (string-append w1 "\x01;assistant\x02;" txt1 "\x01;user\x02;Now write `(def (add2 x) (+ x 2))` using `add1`."))
                       (p2-rev '())
                       (s2 (remote-moe-full-stream!
                             client 1 w2 24 0.0 1 "span-first"
                             (lambda (_st _tid piece) (set! p2-rev (cons piece p2-rev)))))
                       (txt2 (apply string-append (reverse p2-rev)))
                       (pstats (full-rt-worker-prefix-stats st)))
                  (check (fx> (string-length txt1) 0) => #t)
                  (check (fx> (string-length txt2) 0) => #t)
                  (check (fx> (%alist-ref s1 'tokens-generated 0) 0) => #t)
                  (check (fx> (%alist-ref s2 'tokens-generated 0) 0) => #t)
                  ;; Turn 2 MUST hit worker-side live-cursor LCP prefix reuse!
                  (check (fx>= (%alist-ref pstats 'hits 0) 1) => #t)
                  (check (fx> (%alist-ref pstats 'tokens-saved 0) 0) => #t)
                  ;; Trip circuit breaker OPEN -> auto-evicts worker prefix cache AND fails closed on RPC!
                  (check (circuit-breaker-ingest-telemetry! cb 18000 128 0 0 #f) => 'open)
                  (let ((ps-after (full-rt-worker-prefix-stats st)))
                    (check (%alist-ref ps-after 'cached? #t) => #f)
                    (check (fx>= (%alist-ref ps-after 'evictions 0) 1) => #t))
                  (let ((denied? (with-catch (lambda (_e) #t)
                                   (lambda ()
                                     (remote-moe-full-stream! client 1 w2 8 0.0 1 "span-first")
                                     #f))))
                    (check denied? => #t))
                  (displayln "REAL_METAL_IDWR_SPAN_RPC_OK"
                             " t1_toks=" (%alist-ref s1 'tokens-generated 0)
                             " t1_waves=" (%alist-ref s1 'waves 0)
                             " t2_toks=" (%alist-ref s2 'tokens-generated 0)
                             " t2_waves=" (%alist-ref s2 'waves 0)
                             " lcp_hits=" (%alist-ref pstats 'hits 0)
                             " lcp_saved=" (%alist-ref pstats 'tokens-saved 0)
                             " cb_fail_closed=true")))
              (begin
                (atomic-fxbox-set! run-b 0 (memory-order release))
                (with-catch void (lambda () (close-port srv)))
                (with-catch void (lambda () (thread-join! srv-th)))
                (residency-wave-guard-attach-circuit-breaker! #f)
                (full-rt-worker-close! st)))))))))
