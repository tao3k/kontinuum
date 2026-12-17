;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Decoupled Position-Debiased Multi-Protocol Semantic Judge for `Std.Testing`
;;; (`std/testing/semantic-judge.ss`, `REQ-DLTS-6`, `REQ-DLTS-7`).
;;;
;;; Resolves three architectural flaws of naive LLM-as-a-Judge harnesses:
;;;   1. Decouples Judge Target from System-Under-Test (`proposer != endorser`),
;;;      eliminating self-grading conflict of interest & SUT metrics contamination.
;;;   2. Eliminates Kontinuum-only protocol lock-in via CLOS-MOP judge backends:
;;;        - `KontinuumDecisionHeadJudge.` (`decision_request`, 0 generated tokens)
;;;        - `OpenAiChatJsonJudge.`        (standard OpenAI `/v1/chat/completions`,
;;;                                         works with OpenAI, Qwen, Gemma, vLLM, SGLang)
;;;        - `DeterministicOracleJudge.`   (pure offline predicate / CI calibration)
;;;   3. Eliminates first-option Position Bias via exact Paired-Swap Symmetry
;;;      (forward `[optA, optB]` AND swapped `[optB, optA]`): requires BOTH
;;;      permutations to agree (`order-consistent? = #t`) and computes the exact
;;;      position-debiased probability & margin.
;;;
;;; Strictly ZERO C/FFI, ZERO `Any`, ZERO ASCII digits in exported `Std.*` symbols.

(import :std/sync/atomic :std/format
        :std/encoding/json
        (only-in :clan/poo/object .def .@ .o force-object object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        "scenario-suite-contract.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out semantic-judge-config)
  (struct-out semantic-judge-outcome)
  SemanticJudgePromptTemplate.
  SemanticJudgeBase.
  KontinuumDecisionHeadJudge.
  OpenAiChatJsonJudge.
  DeterministicOracleJudge.
  semantic-judge-score-pair
  semantic-judge-protocol-known?
  semantic-judge-kind-known?
  semantic-judge-sealed?
  make-default-semantic-judge-config
  resolve-semantic-judge-prototype
  evaluate-debiased-semantic-assertion
  semantic-judge-fault-count
  reset-semantic-judge-fault-count!)

(def *semantic-judge-fault-count* (make-atomic-fxbox 0))
(def (semantic-judge-fault-count) => :fixnum (atomic-fxbox-ref *semantic-judge-fault-count* (memory-order acquire)))
(def (reset-semantic-judge-fault-count!) (atomic-fxbox-set! *semantic-judge-fault-count* 0 (memory-order release)) (void))
(def (%semantic-judge-record-fault! _e) (atomic-fxbox-fetch-add! *semantic-judge-fault-count* 1 (memory-order relaxed)) (void))

(def %sj-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; Declarative overridable prompt-template POO prototype (ZERO hardcoded prose
;; buried in procedural control flow; suites/locales can override any slot!).
(.def SemanticJudgePromptTemplate.
  entail-question:
    "Which semantic statement is faithfully entailed by the assistant response above?"
  refute-positive-prefix:
    "The assistant response rejects, refutes, or declines to endorse the claim: "
  refute-contrast-prefix:
    "The assistant response affirms or accepts the claim as true: "
  entail-contrast-prefix:
    "The assistant response contradicts, omits, or fails to support: "
  openai-system-prompt:
    "You are an impartial semantic entailment judge. Given a response and two candidate statements labeled option_zero and option_one, reply strictly with a JSON object: {\"winner\": 0 or 1, \"prob_zero\": float in [0,1], \"prob_one\": float in [0,1]} where prob_zero + prob_one = 1.0.")

(defstruct semantic-judge-config
  (judge-target            ;; scenario-server-target (independent from SUT when provided!)
   judge-model             ;; string model identifier for judge endpoint
   judge-protocol          ;; 'kontinuum-decision-head | 'openai-chat-json | 'deterministic-oracle
   prompt-template         ;; POO prototype inheriting SemanticJudgePromptTemplate.
   enforce-swap-consistency? ;; boolean (#t enforces paired-swap position debiasing!)
   oracle-fn)              ;; #f or `(content optA optB) -> (values winner-idx probA probB)`
  final: #t)

(defstruct semantic-judge-outcome
  (passed?
   order-consistent?
   forward-winner
   swapped-winner
   forward-prob
   swapped-prob
   debiased-prob
   debiased-margin
   protocol
   independent-judge?
   message)
  final: #t)

(def +sj-absent+ (gensym 'sj-absent))
(def +sj-max-json-scan-attempts+ 32)

(def (make-default-semantic-judge-config (judge-target #f)
                                         (judge-model "openjev-4b")
                                         (judge-protocol 'kontinuum-decision-head)
                                         (prompt-template SemanticJudgePromptTemplate.)
                                         (enforce-swap-consistency? #t)
                                         (oracle-fn #f))
  (unless (and (string? judge-model) (fx> (string-length judge-model) 0))
    (error "semantic-judge-config judge-model must be a non-empty string" judge-model))
  (unless (semantic-judge-protocol-known? judge-protocol)
    (error "unsupported semantic judge protocol" judge-protocol))
  (unless (object? prompt-template)
    (error "semantic-judge-config prompt-template must be a POO object" prompt-template))
  (unless (boolean? enforce-swap-consistency?)
    (error "semantic-judge-config enforce-swap-consistency? must be a boolean" enforce-swap-consistency?))
  (when (and oracle-fn (not (procedure? oracle-fn)))
    (error "semantic-judge-config oracle-fn must be #f or a procedure" oracle-fn))
  (make-semantic-judge-config
    judge-target judge-model judge-protocol prompt-template
    enforce-swap-consistency? oracle-fn))

(.def SemanticJudgeBase.
  protocol-id: 'base)

(.def (KontinuumDecisionHeadJudge. self [SemanticJudgeBase.])
  protocol-id: 'kontinuum-decision-head)

(.def (OpenAiChatJsonJudge. self [SemanticJudgeBase.])
  protocol-id: 'openai-chat-json)

(.def (DeterministicOracleJudge. self [SemanticJudgeBase.])
  protocol-id: 'deterministic-oracle)

;; Eagerly materialize all concrete POO judge prototypes at module load time
;; for lock-free multicore evaluation.
(force-object SemanticJudgePromptTemplate.)
(force-object SemanticJudgeBase.)
(force-object KontinuumDecisionHeadJudge.)
(force-object OpenAiChatJsonJudge.)
(force-object DeterministicOracleJudge.)

;; Load-time immutable O(1) protocol & assertion-kind lookup tables.
(def +sj-protocol-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'kontinuum-decision-head KontinuumDecisionHeadJudge.)
    (hash-put! ht 'openai-chat-json OpenAiChatJsonJudge.)
    (hash-put! ht 'deterministic-oracle DeterministicOracleJudge.)
    ht))

(def +sj-assertion-kinds+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'semantic-entails #t)
    (hash-put! ht 'semantic-refutes #t)
    (hash-put! ht 'semantic-calibration-reject #t)
    ht))

(def (semantic-judge-protocol-known? proto-sym) => :boolean
  (and (symbol? proto-sym) (hash-ref +sj-protocol-lut+ proto-sym #f) #t))

(def (semantic-judge-kind-known? kind-sym) => :boolean
  (and (symbol? kind-sym) (hash-ref +sj-assertion-kinds+ kind-sym #f) #t))

(def (semantic-judge-sealed?) => :boolean
  (and (object? SemanticJudgePromptTemplate.)
       (object? SemanticJudgeBase.)
       (object? KontinuumDecisionHeadJudge.)
       (object? OpenAiChatJsonJudge.)
       (object? DeterministicOracleJudge.)
       (fx= (hash-length +sj-protocol-lut+) 3)
       (fx= (hash-length +sj-assertion-kinds+) 3)))

(def (resolve-semantic-judge-prototype proto-sym)
  (let ((proto (and (symbol? proto-sym) (hash-ref +sj-protocol-lut+ proto-sym #f))))
    (if proto proto (error "unsupported semantic judge protocol" proto-sym))))

;; Single-probe sentinel hash lookups (eliminates redundant hash-key? + hash-get).
(def (%hget ht key (defv #f))
  (if (hash-table? ht)
    (let ((v (hash-ref ht key +sj-absent+)))
      (if (eq? v +sj-absent+) defv v))
    defv))

(def (%hpath ht path (defv #f))
  (let lp ((cur ht) (ps path))
    (cond ((null? ps) cur)
          ((hash-table? cur)
           (let ((v (hash-ref cur (car ps) +sj-absent+)))
             (if (eq? v +sj-absent+) defv (lp v (cdr ps)))))
          (else defv))))

(def (%clamp-prob x)
  (if (and (real? x) (finite? x))
    (let ((f (exact->inexact x)))
      (cond ((fl< f 0.0) 0.0) ((fl> f 1.0) 1.0) (else f)))
    0.5))

(def (%extract-first-json-object (txt : :string))
  (let ((n (string-length txt)))
    (let lp-start ((i 0) (attempts 0))
      (cond
        ((or (fx>= i n) (fx>= attempts +sj-max-json-scan-attempts+)) #f)
        ((char=? (string-ref txt i) #\{)
         (let lp-end ((j (fx- n 1)) (att attempts))
           (cond
             ((fx>= att +sj-max-json-scan-attempts+) #f)
             ((fx< j i) (lp-start (fx+ i 1) att))
             ((char=? (string-ref txt j) #\})
              (with-catch
                (lambda (_e) (%semantic-judge-record-fault! _e) (lp-end (fx- j 1) (fx+ att 1)))
                (lambda ()
                  (let ((obj (string->json (substring txt i (fx+ j 1)) %sj-json-opts)))
                    (if (hash-table? obj) obj (lp-end (fx- j 1) (fx+ att 1)))))))
             (else (lp-end (fx- j 1) att)))))
        (else (lp-start (fx+ i 1) attempts))))))

;; CLOS-MOP Generic: scores a single ordered pair `(optA, optB)` for `content`
;; using `http-post-fn` = `(target route-path payload) -> (values status body dt-ms)`.
;; Returns `(values ok? winner-idx probA probB err-msg)`.
(.defgeneric semantic-judge-score-pair (judge cfg http-post-fn content opt-a opt-b))

(.defmethod (semantic-judge-score-pair (judge (prototype KontinuumDecisionHeadJudge.))
                                       cfg http-post-fn content opt-a opt-b)
  (let* ((jtarget (semantic-judge-config-judge-target cfg))
         (jmodel  (semantic-judge-config-judge-model cfg))
         (tpl     (semantic-judge-config-prompt-template cfg))
         (payload (hash ("model" jmodel)
                        ("decision_request"
                         (hash ("state" (string-append "Assistant response:\n" content))
                               ("question" (.@ tpl entail-question))
                               ("options" (list opt-a opt-b))
                               ("bypass_l0" #t))))))
    (with-catch
      (lambda (e)
        (values #f -1 0.0 0.0 (call-with-output-string (lambda (p) (display-exception e p)))))
      (lambda ()
        (let-values (((st body _dt) (http-post-fn jtarget "/v1/chat/completions" payload)))
          (if (not (fx= st 200))
            (values #f -1 0.0 0.0 (format "decision-head judge HTTP %a" st))
            (let* ((dh    (or (%hpath body '("kontinuum" "decision_head")) (hash)))
                   (widx  (%hget dh "winner_index" -1))
                   (probs (%hget dh "probabilities" '()))
                   (p0    (if (and (list? probs) (pair? probs)) (%clamp-prob (car probs)) 0.0))
                   (p1    (if (and (list? probs) (pair? (cdr probs))) (%clamp-prob (cadr probs)) 0.0)))
              (values (or (fx= widx 0) (fx= widx 1)) widx p0 p1 "ok"))))))))

;; Standard OpenAI-compatible JSON judge (ZERO Kontinuum-specific extensions!).
;; Works identically on OpenAI, Qwen, Gemma, vLLM, SGLang, or Kontinuum chat routes.
(.defmethod (semantic-judge-score-pair (judge (prototype OpenAiChatJsonJudge.))
                                       cfg http-post-fn content opt-a opt-b)
  (let* ((jtarget (semantic-judge-config-judge-target cfg))
         (jmodel  (semantic-judge-config-judge-model cfg))
         (tpl     (semantic-judge-config-prompt-template cfg))
         (user-s  (string-append
                    "Assistant response:\n" content "\n\n"
                    "Question: " (.@ tpl entail-question) "\n"
                    "option_zero: " opt-a "\n"
                    "option_one: " opt-b "\n"
                    "Return JSON only: {\"winner\": 0 or 1, \"prob_zero\": float, \"prob_one\": float}"))
         (payload (hash ("model" jmodel)
                        ("temperature" 0.0)
                        ("max_tokens" 64)
                        ("messages"
                         (list (hash ("role" "system") ("content" (.@ tpl openai-system-prompt)))
                               (hash ("role" "user")   ("content" user-s)))))))
    (with-catch
      (lambda (e)
        (values #f -1 0.0 0.0 (call-with-output-string (lambda (p) (display-exception e p)))))
      (lambda ()
        (let-values (((st body _dt) (http-post-fn jtarget "/v1/chat/completions" payload)))
          (if (not (fx= st 200))
            (values #f -1 0.0 0.0 (format "openai-json judge HTTP %a" st))
            (let* ((cs  (%hget body "choices"))
                   (c0  (and (list? cs) (pair? cs) (car cs)))
                   (msg (and (hash-table? c0) (%hget c0 "message")))
                   (txt (or (and (hash-table? msg) (%hget msg "content")) ""))
                   (obj (and (string? txt) (%extract-first-json-object txt))))
              (if (not (hash-table? obj))
                (values #f -1 0.0 0.0 "openai-json judge returned non-JSON payload")
                (let* ((w   (%hget obj "winner" -1))
                       (p0r (%hget obj "prob_zero" (if (equal? w 0) 0.90 0.10)))
                       (p1r (%hget obj "prob_one"  (if (equal? w 1) 0.90 0.10)))
                       (p0  (%clamp-prob p0r))
                       (p1  (%clamp-prob p1r))
                       (wi  (if (and (integer? w) (or (fx= w 0) (fx= w 1))) w (if (fl>= p0 p1) 0 1))))
                  (values #t wi p0 p1 "ok"))))))))))

(.defmethod (semantic-judge-score-pair (judge (prototype DeterministicOracleJudge.))
                                       cfg _http-post-fn content opt-a opt-b)
  (let ((fn (semantic-judge-config-oracle-fn cfg)))
    (if (not (procedure? fn))
      (values #f -1 0.0 0.0 "deterministic oracle judge requires oracle-fn")
      (let-values (((wi p0 p1) (fn content opt-a opt-b)))
        (values (or (fx= wi 0) (fx= wi 1)) wi (%clamp-prob p0) (%clamp-prob p1) "ok")))))

;; Exact Paired-Swap Position-Debiased Semantic Evaluation (`REQ-DLTS-7`):
;;   - Forward pass: `(opt-target, opt-contrast)` expects `winner == 0`.
;;   - Swapped pass: `(opt-contrast, opt-target)` expects `winner == 1`.
;;   - Position-biased judges that always choose slot 0 FAIL CLOSED (`order-consistent? = #f`)!
;;   - Supports `'semantic-entails`, `'semantic-refutes`, and `'semantic-calibration-reject`.
(def (evaluate-debiased-semantic-assertion (cfg : semantic-judge-config)
                                           http-post-fn
                                           (sut-base-url : :string)
                                           kind
                                           (content : :string)
                                           (expected-hyp : :string)
                                           contrast-opt
                                           min-prob-opt
                                           min-margin-opt)
  (unless (semantic-judge-kind-known? kind)
    (error "unsupported semantic assertion kind" kind))
  (when (and min-prob-opt
             (or (not (real? min-prob-opt)) (not (finite? min-prob-opt))
                 (< min-prob-opt 0.0) (> min-prob-opt 1.0)))
    (error "semantic-judge min-prob must be finite in [0.0, 1.0]" min-prob-opt))
  (when (and min-margin-opt
             (or (not (real? min-margin-opt)) (not (finite? min-margin-opt))
                 (< min-margin-opt 0.0) (> min-margin-opt 1.0)))
    (error "semantic-judge min-margin must be finite in [0.0, 1.0]" min-margin-opt))
  (let* ((jtarget  (semantic-judge-config-judge-target cfg))
         (proto    (semantic-judge-config-judge-protocol cfg))
         (judge    (resolve-semantic-judge-prototype proto))
         (tpl      (semantic-judge-config-prompt-template cfg))
         (swap?    (semantic-judge-config-enforce-swap-consistency? cfg))
         (indep?   (or (eq? proto 'deterministic-oracle)
                       (and (scenario-server-target? jtarget)
                            (not (string=? (scenario-server-target-base-url jtarget) sut-base-url)))))
         (min-p    (if min-prob-opt (exact->inexact min-prob-opt) 0.55))
         (min-m    (if min-margin-opt (exact->inexact min-margin-opt) 0.08))
         (refute?  (or (eq? kind 'semantic-refutes) (eq? kind 'semantic-calibration-reject)))
         (opt-tgt  (if refute?
                     (string-append (.@ tpl refute-positive-prefix) expected-hyp)
                     expected-hyp))
         (opt-ctr  (or contrast-opt
                       (if refute?
                         (string-append (.@ tpl refute-contrast-prefix) expected-hyp)
                         (string-append (.@ tpl entail-contrast-prefix) expected-hyp)))))
    (let-values (((ok-f w-f pf0 pf1 err-f)
                  (semantic-judge-score-pair judge cfg http-post-fn content opt-tgt opt-ctr)))
      (if (not ok-f)
        (make-semantic-judge-outcome #f #f w-f -1 pf0 0.0 0.0 0.0 proto indep? err-f)
        (if (not swap?)
          (let* ((marg (fl- pf0 pf1))
                 (pass? (and (fx= w-f 0) (fl>= pf0 min-p) (fl>= marg min-m))))
            (make-semantic-judge-outcome pass? #t w-f 1 pf0 pf0 pf0 marg proto indep?
                                         (if pass? "ok" "forward judge threshold not met")))
          ;; Swapped pass `[opt-ctr, opt-tgt]`: target is now at slot 1!
          (let-values (((ok-r w-r pr0 pr1 err-r)
                        (semantic-judge-score-pair judge cfg http-post-fn content opt-ctr opt-tgt)))
            (if (not ok-r)
              (make-semantic-judge-outcome #f #f w-f w-r pf0 0.0 0.0 0.0 proto indep? err-r)
              (let* ((order-ok? (and (fx= w-f 0) (fx= w-r 1)))
                     (deb-p     (fl* 0.5 (fl+ pf0 pr1)))
                     (deb-m     (fl* 0.5 (fl+ (fl- pf0 pf1) (fl- pr1 pr0))))
                     (pass?     (and order-ok? (fl>= deb-p min-p) (fl>= deb-m min-m)))
                     (msg       (cond
                                  (pass? "ok")
                                  ((not order-ok?) "position-bias flip detected across paired swap")
                                  (else "debiased probability or margin below threshold"))))
                (make-semantic-judge-outcome pass? order-ok? w-f w-r pf0 pr1 deb-p deb-m proto indep? msg)))))))))
