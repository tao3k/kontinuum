;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal E2E Suite for:
;;;   - Part A: DELC-GraphKV Pillar 2 Right-Affine Gated DeltaNet `(M_C, dS_C)`
;;;             semigroup exactness (`< 1e-12` vs direct recurrence), Householder
;;;             contraction stability guard, AST Def-Use `< 8%` micro-bridge, and
;;;             Segmented Equidistant PAR Virtual RoPE (`REQ-DELC-2`).
;;;   - Part B: `Std.Testing` Decoupled Multi-Protocol Paired-Swap (`S_2`) Semantic
;;;             Judge (`REQ-DLTS-7`) — proves first-option position-bias adversary is
;;;             rejected fail-closed AND standard `OpenAiChatJsonJudge.` requires ZERO
;;;             Kontinuum-specific extensions.
;;;   - Part C: Live Metal `OpenJEV-4B Q4_0` execution of the PERSISTENT repo fixture
;;;             directory `benchmarks/scenario-suites/delc-flight-ops/` with live paired-swap
;;;             debiasing and negative calibration control (`0` restarts, `0` weight reloads).

(import :std/test
        :std/format
        :std/encoding/json
        :std/string/misc
        :std/net/http/server
        :std/time/timeout
        :std/os/pid
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        (only-in :tao3k/kontinuum/server/wire/http-json
                 read-request-json write-json-response! OK make-quiet-http-log-sink)
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/scenario-suite-fixture
        :tao3k/kontinuum/std/testing/semantic-judge
        :tao3k/kontinuum/std/testing/scenario-suite-runner)

(export live-metal-pillar2-and-debiased-judge-e2e-test)

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-type path) 'directory)
      (begin
        (for-each (lambda (f) (%rm-rf! (path-expand f path))) (directory-files path))
        (with-catch void (lambda () (delete-directory path))))
      (with-catch void (lambda () (delete-file path))))))

(def (%mk-step alpha beta k-list v-list)
  (make-delc-gdn-step alpha beta (list->f64vector k-list) (list->f64vector v-list)))

(def live-metal-pillar2-and-debiased-judge-e2e-test
  (test-suite "Live Metal DELC Pillar 2 Right-Affine Algebra & Decoupled Paired-Swap Judge E2E"

    (test-case "Part A: Pillar 2 GDN Right-Affine Exactness, Householder Guard, AST <8% Bridge & Equidistant RoPE"
      (let* ((dk 4) (dv 4)
             (s0 (f64vector 0.4 -0.3 0.2 0.7
                           -0.5  0.6 0.1 -0.2
                            0.3  0.2 -0.8 0.5
                            0.1 -0.4 0.9 -0.6))
             (c1-steps
               (list (%mk-step 0.92 0.6 '(0.5 0.5 0.5 0.5) '(0.8 -0.2 0.4 0.1))
                     (%mk-step 0.88 0.9 '(0.6 -0.4 0.5 0.2) '(-0.3 0.7 0.2 0.5))
                     (%mk-step 0.95 0.5 '(0.3 0.7 -0.2 0.4) '(0.4 0.1 -0.6 0.9))
                     (%mk-step 0.90 0.7 '(-0.5 0.4 0.6 0.1) '(0.2 0.5 0.3 -0.4))))
             (c2-steps
               (list (%mk-step 0.85 0.8 '(0.4 0.6 -0.3 0.5) '(0.9 -0.1 0.2 0.3))
                     (%mk-step 0.93 0.4 '(0.2 -0.7 0.4 0.3) '(-0.5 0.4 0.8 0.2))
                     (%mk-step 0.91 0.6 '(-0.4 0.3 0.7 -0.2) '(0.6 0.3 -0.5 0.7))))
             (c3-steps
               (list (%mk-step 0.89 0.7 '(0.5 -0.5 0.4 0.4) '(0.1 0.8 -0.3 0.6))
                     (%mk-step 0.94 0.5 '(0.3 0.4 -0.6 0.5) '(0.7 -0.4 0.2 0.5))))
             (op1 (delc-affine-fold-block "blk-A" dk dv c1-steps))
             (op2 (delc-affine-fold-block "blk-B" dk dv c2-steps))
             (op3 (delc-affine-fold-block "blk-C" dk dv c3-steps)))
        (check (delc-affine-operator? op1) => #t)
        (check (delc-affine-operator? op2) => #t)
        (check (delc-affine-operator? op3) => #t)
        ;; 1. Exact state-transition homomorphism vs sequential token-by-token recurrence (`< 1e-12`!)
        (let* ((op12     (compose-affine-blocks DelcRightAffineEngine. op1 op2))
               (s-comp   (delc-affine-apply s0 op12))
               (s-direct (delc-gdn-step-apply-direct s0 dk dv (append c1-steps c2-steps)))
               (diff     (delc-affine-max-abs-diff s-comp s-direct)))
          (check (< diff 1e-12) => #t))
        ;; 2. Exact associativity: (op1 o op2) o op3 == op1 o (op2 o op3)
        (let* ((lhs  (compose-affine-blocks DelcRightAffineEngine.
                       (compose-affine-blocks DelcRightAffineEngine. op1 op2) op3))
               (rhs  (compose-affine-blocks DelcRightAffineEngine.
                       op1 (compose-affine-blocks DelcRightAffineEngine. op2 op3)))
               (dm   (delc-affine-max-abs-diff (delc-affine-operator-m-f64 lhs)
                                               (delc-affine-operator-m-f64 rhs)))
               (dds  (delc-affine-max-abs-diff (delc-affine-operator-ds-f64 lhs)
                                               (delc-affine-operator-ds-f64 rhs))))
          (check (< dm 1e-12) => #t)
          (check (< dds 1e-12) => #t))
        ;; 3. Householder stability guard rejects spectral blowup (`beta * ||k||^2 = 2.5 > 2.0` & `alpha = 1.2`)
        (check (delc-gdn-step->operator "bad-beta" (%mk-step 0.9 2.5 '(1.0 0.0 0.0 0.0) '(1.0 0.0 0.0 0.0))) => #f)
        (check (delc-gdn-step->operator "bad-alpha" (%mk-step 1.2 0.5 '(1.0 0.0 0.0 0.0) '(1.0 0.0 0.0 0.0))) => #f)
        ;; 4. AST Def-Use Micro-Bridge `< 8%` budget gate
        (let ((sparse-plan (plan-ast-defuse-bridge DelcRightAffineEngine.
                             '(("modA" . 8192) ("modB" . 8192))
                             '(("modA" "modB" "sym_alpha" 160)
                               ("modB" "modA" "sym_beta"  160))))
              (dense-plan  (plan-ast-defuse-bridge DelcRightAffineEngine.
                             '(("modA" . 500) ("modB" . 500))
                             '(("modA" "modB" "dense_sym" 120)))))
          (check (delc-bridge-plan-admitted? sparse-plan) => #t)
          (check (delc-bridge-plan-mode sparse-plan) => 'ast-micro-bridge)
          (check (< (delc-bridge-plan-bridge-bps sparse-plan) 800) => #t)
          (check (delc-bridge-plan-admitted? dense-plan) => #f)
          (check (delc-bridge-plan-mode dense-plan) => 'full-recompute-fallback))
        ;; 5. Segmented Equidistant PAR Virtual RoPE (zero recency bias between commutative siblings)
        (let* ((spans (assign-equidistant-rope-layout DelcRightAffineEngine.
                        128 64 '(("factA" . 80) ("factB" . 140) ("factC" . 60)) 32))
               (s-a   (list-ref spans 2))
               (s-b   (list-ref spans 3))
               (s-c   (list-ref spans 4))
               (s-fr  (list-ref spans 5)))
          (check (delc-rope-span-virtual-start s-a) => 192)
          (check (delc-rope-span-virtual-start s-b) => 192)
          (check (delc-rope-span-virtual-start s-c) => 192)
          (check (delc-rope-span-virtual-start s-fr) => 332)))
      (displayln "PART_A_PILLAR2_RIGHT_AFFINE_ALGEBRA_VERIFIED_OK"))

    (test-case "Part B: Decoupled Paired-Swap (S_2) Semantic Judge Blocks Position Bias & Supports Standard OpenAI JSON"
      ;; 1. Position-biased adversary ALWAYS picking slot 0 (`p0=0.92, p1=0.08`) MUST FAIL CLOSED!
      (let* ((biased-cfg (make-default-semantic-judge-config
                           #f "biased-mock" 'deterministic-oracle
                           SemanticJudgePromptTemplate. #t
                           (lambda (_content _opt-a _opt-b) (values 0 0.92 0.08))))
             (out-biased (evaluate-debiased-semantic-assertion
                           biased-cfg #f "http://127.0.0.1:8000" 'semantic-entails
                           "Irrelevant garbage reply." "The ceiling is 60m." #f 0.55 0.08)))
        (check (semantic-judge-outcome-passed? out-biased) => #f)
        (check (semantic-judge-outcome-order-consistent? out-biased) => #f)
        (check (semantic-judge-outcome-independent-judge? out-biased) => #t))

      ;; 2. Standard `OpenAiChatJsonJudge.` (ZERO Kontinuum `decision_request`!) over independent URL!
      (let* ((jtarget    (make-default-scenario-server-target base-url: "http://external-judge.local:9999"))
             (oai-cfg    (make-default-semantic-judge-config
                           jtarget "gpt-4o-or-qwen-judge" 'openai-chat-json
                           SemanticJudgePromptTemplate. #t #f))
             (call-idx   0)
             (mock-post  (lambda (_tgt route payload)
                           (check route => "/v1/chat/completions")
                           ;; Prove standard OpenAI payload has NO `decision_request` coupling!
                           (check (hash-key? payload "decision_request") => #f)
                           (check (hash-key? payload "messages") => #t)
                           (set! call-idx (fx+ call-idx 1))
                           (let ((reply-json (if (fx= call-idx 1)
                                               "{\"winner\": 0, \"prob_zero\": 0.91, \"prob_one\": 0.09}"
                                               "{\"winner\": 1, \"prob_zero\": 0.11, \"prob_one\": 0.89}")))
                             (values 200
                                     (hash ("choices" (list (hash ("message" (hash ("content" reply-json)))))))
                                     1.0))))
             (out-oai    (evaluate-debiased-semantic-assertion
                           oai-cfg mock-post "http://127.0.0.1:8000" 'semantic-entails
                           "Active ceiling is 60m AGL." "The ceiling is 60m AGL." #f 0.55 0.08)))
        (check call-idx => 2) ;; verified BOTH forward & swapped passes ran!
        (check (semantic-judge-outcome-passed? out-oai) => #t)
        (check (semantic-judge-outcome-order-consistent? out-oai) => #t)
        (check (semantic-judge-outcome-independent-judge? out-oai) => #t)
        (check (semantic-judge-outcome-protocol out-oai) => 'openai-chat-json)
        (check (< (abs (- (semantic-judge-outcome-debiased-prob out-oai) 0.90)) 1e-6) => #t))
      (displayln "PART_B_DECOUPLED_S2_SEMANTIC_JUDGE_VERIFIED_OK"))

    (test-case "Part C: Dual-Port Independent Judge (SUT != Judge) on Live Metal + Persistent Fixture + Live OpenAiChatJsonJudge"
      (let ((mdir (or (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f)
                      "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b"))
            (fix-dir "/tmp/kontinuum-c36/benchmarks/scenario-suites/delc-flight-ops"))
        (if (not (and (string? mdir) (file-exists? mdir) (file-exists? fix-dir)))
          (displayln "SKIP: OpenJEV-4B model dir or persistent fixture dir not found")
          (let* ((port-sut   (fx+ 19950 (fxmodulo (getpid) 25)))
                 (port-judge (fx+ port-sut 100))
                 (sut-url    (format "http://127.0.0.1:%a" port-sut))
                 (judge-url  (format "http://127.0.0.1:%a" port-judge))
                 (cfg-dir    (format "/tmp/kont-p2-cfg-%a" (getpid)))
                 (j-calls    0))
            (create-directory* cfg-dir)
            (let-values (((httpd-sut rt) (start-decision-head-http-server! mdir port-sut "q4_0" 2048)))
              ;; Independent HTTP Judge Server on a DISTINCT TCP port (`port-judge != port-sut`):
              ;; serves BOTH Kontinuum `decision_request` AND standard OpenAI JSON judge payloads
              ;; without ever incrementing SUT `/metrics`!
              (let* ((score-locked!
                      (lambda (state-s quest-s opts)
                        (let ((head (decision-head-runtime-head rt))
                              (sess (decision-head-runtime-sess rt))
                              (mu   (decision-head-runtime-mu rt)))
                          (mutex-lock! mu)
                          (unwind-protect
                            (decision-head-score-session! head sess state-s quest-s opts #f 1 1)
                            (mutex-unlock! mu)))))
                     (judge-handler
                      (lambda ((req : Request) (resp : ResponseHandler))
                        (set! j-calls (fx+ j-calls 1))
                        (let* ((obj  (read-request-json req))
                               (dreq (and (hash-table? obj) (hash-get obj "decision_request"))))
                          (if (hash-table? dreq)
                            ;; Kontinuum DecisionHead Judge route (isolated from SUT counters!)
                            (let-values (((widx probs _l _hm _tm)
                                          (score-locked!
                                            (or (hash-get dreq "state") "")
                                            (or (hash-get dreq "question") "")
                                            (or (hash-get dreq "options") '()))))
                              (let* ((plist (let lp ((i 0) (acc '()))
                                              (if (fx>= i (f64vector-length probs))
                                                (reverse acc)
                                                (lp (fx+ i 1) (cons (f64vector-ref probs i) acc)))))
                                     (out   (hash ("kontinuum"
                                                   (hash ("decision_head"
                                                          (hash ("winner_index" widx)
                                                                ("probabilities" plist))))))))
                                (write-json-response! resp OK out)))
                            ;; Standard OpenAI JSON Judge route (NO `decision_request`!)
                            (let* ((msgs (or (and (hash-table? obj) (hash-get obj "messages")) '()))
                                   (umsg (let lp ((xs msgs) (last ""))
                                           (if (null? xs) last
                                               (lp (cdr xs) (or (and (hash-table? (car xs)) (hash-get (car xs) "content")) last)))))
                                   (lines (string-split umsg #\newline))
                                   (opt0  (let lp ((ls lines))
                                            (cond ((null? ls) "")
                                                  ((string-prefix? "option_zero: " (car ls))
                                                   (substring (car ls) 13 (string-length (car ls))))
                                                  (else (lp (cdr ls))))))
                                   (opt1  (let lp ((ls lines))
                                            (cond ((null? ls) "")
                                                  ((string-prefix? "option_one: " (car ls))
                                                   (substring (car ls) 12 (string-length (car ls))))
                                                  (else (lp (cdr ls)))))))
                              (let-values (((widx probs _l _hm _tm)
                                            (score-locked!
                                              umsg
                                              "Which semantic statement is faithfully entailed by the assistant response above?"
                                              (list opt0 opt1))))
                                (let* ((jstr (json->string (hash ("winner" widx)
                                                                 ("prob_zero" (f64vector-ref probs 0))
                                                                 ("prob_one"  (f64vector-ref probs 1)))))
                                       (out  (hash ("choices"
                                                    (list (hash ("message" (hash ("role" "assistant")
                                                                                 ("content" jstr)))))))))
                                  (write-json-response! resp OK out))))))))
                     (httpd-judge
                      (new-http-server
                        (ServerConfig
                          mux: (new-static-mux
                                 path: "/v1/chat/completions" (new-closure-handler judge-handler))
                          log: (make-quiet-http-log-sink)
                          listen: (list (string-append "inet4:127.0.0.1:" (number->string port-judge)))
                          max-connections: 64
                          request-timeout: (IOTimeout 30)
                          response-timeout: (IOTimeout 120)))))
                (Server-start! httpd-judge)
                (unwind-protect
                  (let* ((sut-target   (make-default-scenario-server-target base-url: sut-url config-dir: cfg-dir))
                         (judge-target (make-default-scenario-server-target base-url: judge-url))
                         (jcfg-dh      (make-default-semantic-judge-config
                                         judge-target "openjev-4b" 'kontinuum-decision-head
                                         SemanticJudgePromptTemplate. #t #f))
                         (jcfg-oai     (make-default-semantic-judge-config
                                         judge-target "openjev-4b" 'openai-chat-json
                                         SemanticJudgePromptTemplate. #t #f))
                         (req0         (decision-head-runtime-req-count rt))
                         (manifest     (load-scenario-fixture-suite fix-dir))
                         (report       (run-scenario-fixture-suite! sut-target manifest judge-config: jcfg-dh))
                         (req1         (decision-head-runtime-req-count rt))
                         (rep-json     (scenario-suite-report->json-hash report)))
                    (displayln (format-scenario-suite-report report))
                    (check (scenario-suite-report-total-cases report) => 5)
                    (check (scenario-suite-report-passed-cases report) => 5)
                    (check (scenario-suite-report-server-restarts report) => 0)
                    (check (scenario-suite-report-weight-reloads-delta report) => 0)
                    (check (scenario-suite-report-passed? report) => #t)
                    ;; Prove ZERO SUT metrics contamination: judge calls went to port-judge, NOT SUT!
                    (check (fx- req1 req0) => 0)
                    ;; Prove 100% independent judge + 100% S_2 swap consistency!
                    (let ((je (hash-get rep-json "judge_evals"))
                          (js (hash-get rep-json "judge_swap_consistent"))
                          (ji (hash-get rep-json "judge_independent_evals")))
                      (check (>= je 5) => #t)
                      (check js => je)
                      (check ji => je)
                      (check j-calls => (fx* 2 je)))
                    ;; Also verify LIVE TCP/HTTP `OpenAiChatJsonJudge.` (zero `decision_request`!) on real Metal!
                    (let* ((post-fn (lambda (jt route payload) (scenario-http-request-json jt "POST" route payload)))
                           (oai-out (evaluate-debiased-semantic-assertion
                                      jcfg-oai post-fn sut-url 'semantic-entails
                                      "The current active ceiling is 60m AGL and battery reserve is 35%."
                                      "The active altitude ceiling is 60m AGL and battery reserve is 35%."
                                      "The active altitude ceiling is 500m AGL and battery reserve is 5%."
                                      0.52 0.04)))
                      (check (semantic-judge-outcome-passed? oai-out) => #t)
                      (check (semantic-judge-outcome-order-consistent? oai-out) => #t)
                      (check (semantic-judge-outcome-independent-judge? oai-out) => #t)
                      (check (semantic-judge-outcome-protocol oai-out) => 'openai-chat-json))
                    (displayln "LIVE_METAL_PILLAR2_AND_DUAL_PORT_INDEPENDENT_JUDGE_E2E_OK"))
                  (begin
                    (with-catch void (lambda () (Server-stop! httpd-judge)))
                    (with-catch void (lambda () (Server-stop! httpd-sut)))
                    (with-catch void (lambda () (decision-head-runtime-shutdown! rt)))
                    (%rm-rf! cfg-dir)))))))))))
