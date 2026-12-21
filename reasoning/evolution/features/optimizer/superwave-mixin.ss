;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO Subclass Specialization of `Evolution.Optimizing` for Proof-Carrying
;;; S-Tile-Lang Super-Wave & Cross-Layer Counterfactual Optimization
;;; (`reasoning/evolution/features/optimizer/superwave-mixin.ss`).
;;;
;;; Mechanically certified by
;;; `dev/proofs/lean/STileLang/PersistentLayerAndEvolutionSoundness.lean`
;;; (Theorems 4 & 5: monotone certified-champion improvement + ceteris-paribus
;;; causal taboo isolation).
;;;
;;; Includes live-26B-hardened closed-loop refinements:
;;;   - Explicit enumeration of remaining untried non-taboo single-factor moves
;;;     in `optimizer-build-prompt` (eliminates blind guessing / duplicate loops).
;;;   - Strict anti-duplicate & parse-recovery guard in `optimizer-propose-next`
;;;     for `SuperwaveOpenAiAgentOptimizer.`: detects already-tried configs via
;;;     `(opt-session-tried-configs-ht session)`, performs 1 bounded retry at
;;;     elevated temperature, and falls back transparently to highest-headroom
;;;     `SuperwaveFactorGuidedOptimizer.` only when the retry still repeats.
;;;
;;; Strictly Layer 6 (`reasoning/evolution/`) — ZERO `kernel/` imports;
;;; polymorphic over any `Std.Testing` `OperatorVerificationSpec.`!

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix object? force-object)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/testing/operator-bench
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-transport-http-post
                 host-http-client-response-status
                 host-http-client-response-content)
        "objects.ss"
        "wave-runner.ss")

(export
  SuperwaveOptimizationMixin.
  SuperwaveHumanUserOptimizer.
  SuperwaveFactorGuidedOptimizer.
  SuperwaveOpenAiAgentOptimizer.
  make-superwave-human-optimizer
  make-superwave-openai-optimizer
  list-untried-single-factor-moves
  run-superwave-counterfactual-evolution!
  superwave-optimizer-sealed?)

(def (%sw-sexpr->str x)
  (call-with-output-string (lambda (p) (write x p))))

(def %sw-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; Enumerate strictly untried, non-taboo single-factor moves relative to the
;; current incumbent in ranked headroom order.
(def (list-untried-single-factor-moves (session : opt-session) (max-moves : :fixnum := 12))
  (let* ((spec     (opt-session-spec session))
         (axes     (.@ spec factor-axes))
         (inc-cfg  (opt-session-incumbent-config session))
         (tried-ht (opt-session-tried-configs-ht session))
         (attrs    (opt-session-attributions session))
         (ordered-axes
           (append
             (let lp ((as attrs) (acc '()))
               (if (null? as)
                 (reverse acc)
                 (let* ((nm (OperatorFactorAttribution-factor-name (car as)))
                        (ax (let f ((xs axes))
                              (cond ((null? xs) #f)
                                    ((eq? (OperatorFactorAxis-name (car xs)) nm) (car xs))
                                    (else (f (cdr xs)))))))
                   (lp (cdr as) (if ax (cons ax acc) acc)))))
             axes)))
    (let ((seen-ax (make-hash-table-eq)))
      (let lp-a ((as ordered-axes) (acc '()) (cnt 0))
        (if (or (null? as) (fx>= cnt max-moves))
          (reverse acc)
          (let* ((ax (car as))
                 (nm (OperatorFactorAxis-name ax)))
            (if (hash-key? seen-ax nm)
              (lp-a (cdr as) acc cnt)
              (begin
                (hash-put! seen-ax nm #t)
                (let ((cur (operator-config-ref inc-cfg nm #f)))
                  (let lp-v ((vs (OperatorFactorAxis-domain ax)) (a acc) (c cnt))
                    (if (or (null? vs) (fx>= c max-moves))
                      (lp-a (cdr as) a c)
                      (let ((v (car vs)))
                        (if (or (equal? v cur)
                                (opt-session-taboo? session nm v))
                          (lp-v (cdr vs) a c)
                          (let ((cand-cfg (operator-config-merge axes inc-cfg (list (cons nm v)))))
                            (if (hash-key? tried-ht (%sw-sexpr->str cand-cfg))
                              (lp-v (cdr vs) a c)
                              (lp-v (cdr vs) (cons (cons nm v) a) (fx+ c 1)))))))))))))))))

(def (%format-untried-moves-block (moves : :list)) => :string
  (if (null? moves)
    ""
    (call-with-output-string
      (lambda (p)
        (display "\nUntried Non-Taboo Single-Factor Moves from Current Incumbent (prefer one of these — NEVER repeat a prior config):\n" p)
        (for-each
          (lambda (mv)
            (display "  - " p) (display (car mv) p) (display " = " p) (write (cdr mv) p) (newline p))
          moves)))))

(def (%extract-sw-assistant-text raw-body)
  (with-catch
    (lambda (_e) raw-body)
    (lambda ()
      (let* ((obj     (string->json raw-body %sw-json-opts))
             (choices (and (hash-table? obj) (hash-get obj "choices")))
             (first   (and (pair? choices) (car choices)))
             (msg     (and (hash-table? first) (hash-get first "message")))
             (content (and (hash-table? msg) (hash-get msg "content"))))
        (cond
          ((and (string? content) (fx> (string-length content) 0)) content)
          ((and (hash-table? msg) (string? (hash-get msg "reasoning_content")))
           (hash-get msg "reasoning_content"))
          (else raw-body))))))

(def (%call-sw-openai-once p axes prompt temp)
  (let* ((pid (or (.@ p proposer-id) 'superwave-openai-llm-optimizer))
         (url (string-append (.@ p base-url) "/v1/chat/completions"))
         (payload
           (json->string
             (hash ("model" (.@ p model))
                   ("temperature" temp)
                   ("max_tokens" (.@ p max-tokens))
                   ("stream" #f)
                   ("enable_thinking" (and (.@ p enable-thinking?) #t))
                   ("response_format" (if (.@ p use-json-schema?)
                                        (build-optimizer-json-schema axes)
                                        (hash ("type" "json_object"))))
                   ("messages"
                    (list (hash ("role" "system") ("content" (.@ p system-prompt)))
                          (hash ("role" "user")   ("content" prompt)))))))
         (hdrs (list (cons "Content-Type" "application/json"))))
    (with-catch
      (lambda (ex)
        (make-opt-proposal pid '()
          (call-with-output-string (lambda (out) (display "http-error: " out) (display ex out)))
          "" #f))
      (lambda ()
        (let* ((resp   (host-transport-http-post url headers: hdrs body: (string->utf8 payload)))
               (status (host-http-client-response-status resp))
               (body   (utf8->string (host-http-client-response-content resp))))
          (if (not (and (fixnum? status) (fx>= status 200) (fx< status 300)))
            (make-opt-proposal pid '()
              (string-append "http-status-" (number->string (if (fixnum? status) status 0)))
              body #f)
            (parse-llm-opt-proposal axes (%extract-sw-assistant-text body) pid)))))))

(def (%proposal-novel-and-legal? (session : opt-session) (prop : opt-proposal)) => :boolean
  (if (not (opt-proposal-valid-proposal? prop))
    #f
    (let* ((spec     (opt-session-spec session))
           (axes     (.@ spec factor-axes))
           (inc-cfg  (opt-session-incumbent-config session))
           (tried-ht (opt-session-tried-configs-ht session))
           (ovs      (opt-proposal-factor-overrides prop)))
      (if (not (and (pair? ovs) (operator-config-valid? axes ovs)))
        #f
        (let* ((cand-cfg (operator-config-merge axes inc-cfg ovs))
               (tried?   (hash-key? tried-ht (%sw-sexpr->str cand-cfg)))
               (taboo?   (let lp ((xs ovs))
                           (if (null? xs)
                             #f
                             (or (opt-session-taboo? session (caar xs) (cdar xs))
                                 (lp (cdr xs)))))))
          (and (not tried?) (not taboo?)))))))

;; POO Subclass Specialization extending `KernelOptimizationMixin.` ->
;; `OptimizerProposerBase.` with 7-gate proof-carrying super-wave reasoning.
(.def (SuperwaveOptimizationMixin. @ [KernelOptimizationMixin.])
  domain-label:
    "S-Tile-Lang 7-Gate Proof-Carrying Super-Wave & Cross-Layer Persistent Arena Optimization"
  system-prompt:
    "You are an autonomous Proof-Carrying Compiler Optimizer for Kontinuum S-Tile-Lang Super-Waves. Reason explicitly over (1) algebraic HBM cuts (MLA weight absorption, GDN Chunked-WY Cube lift, Q4_0/Q2_LM64 prologues), (2) cross-stage interval-graph SRAM lifetime reuse (< 176 KiB UB ceiling), (3) arbitrary non-16 fractal tail efficiency & Ascend 910C uFlag safety, and (4) 1 AIC : 2 AIV WaitFlag bubble elimination. Keep hypothesis under 25 words, NEVER repeat already-tried configs or tabooed regressions, and reply strictly with one compact JSON object.")

(.def (SuperwaveHumanUserOptimizer. @ [SuperwaveOptimizationMixin. KernelHumanUserOptimizer.])
  proposer-id: 'superwave-human-optimizer)

(.def (SuperwaveFactorGuidedOptimizer. @ [SuperwaveOptimizationMixin. KernelFactorGuidedOptimizer.])
  proposer-id: 'superwave-factor-guided-optimizer)

(.def (SuperwaveOpenAiAgentOptimizer. @ [SuperwaveOptimizationMixin. KernelOpenAiAgentOptimizer.])
  proposer-id: 'superwave-openai-llm-optimizer
  anti-duplicate-retry?: #f
  anti-duplicate-guided-fallback?: #t)

;; CLOS-MOP prompt specialization attaching proof-carrying 7-gate & untried moves guidance.
(.defmethod (optimizer-build-prompt (p (prototype SuperwaveOptimizationMixin.)) session)
  (let ((untried (list-untried-single-factor-moves session 10)))
    (string-append
      (build-optimizer-llm-prompt session (.@ p domain-label))
      "\nProof-Carrying Super-Wave Constraints:\n"
      "- Every candidate must pass all 7 compile-time gates (0-ULP, non-16 tail/uFlag, cross-stage SRAM non-overlap, 5-backend CST syntax/0-ULP, NPU linear pipe deadlock-freedom, CANN hygiene).\n"
      "- Prioritize persistent-superwave fusion and low-bit quantization prologues to cut inter-stage HBM flushes and kernel launch overhead.\n"
      (%format-untried-moves-block untried))))

;; CLOS-MOP anti-duplicate & parse-recovery proposal loop for live LLM optimization.
(.defmethod (optimizer-propose-next (p (prototype SuperwaveOpenAiAgentOptimizer.)) session)
  (let* ((spec   (opt-session-spec session))
         (axes   (.@ spec factor-axes))
         (prompt (optimizer-build-prompt p session))
         (temp0  (.@ p temperature))
         (prop1  (%call-sw-openai-once p axes prompt temp0)))
    (if (%proposal-novel-and-legal? session prop1)
      prop1
      (let* ((untried (list-untried-single-factor-moves session 8))
             (prop2   (if (and (.@ p anti-duplicate-retry?) (pair? untried))
                        (let* ((retry-prompt
                                 (string-append
                                   prompt
                                   "\nCORRECTION: Your previous proposal repeated an already-tried/tabooed config or failed JSON parsing. You MUST choose a DIFFERENT untried config, e.g. changing ONE axis from the Untried list above while keeping all other Incumbent values unchanged. Keep hypothesis concise (<= 20 words).")))
                          (%call-sw-openai-once p axes retry-prompt (max 0.35 (exact->inexact temp0))))
                        prop1)))
        (if (%proposal-novel-and-legal? session prop2)
          prop2
          (if (and (.@ p anti-duplicate-guided-fallback?) (pair? untried))
            (let ((guided (optimizer-propose-next SuperwaveFactorGuidedOptimizer. session)))
              (if guided
                (make-opt-proposal
                  (.@ p proposer-id)
                  (opt-proposal-factor-overrides guided)
                  (string-append "anti-duplicate-guided-fallback: " (opt-proposal-hypothesis guided))
                  (opt-proposal-raw-response prop2)
                  #t)
                prop2))
            prop2))))))

(def (make-superwave-human-optimizer callback-fn: (cb #f)
                                     scripted-overrides: (ovs '()))
  (.mix (.o callback-fn: cb
            scripted-queue-box: (make-atomic-box ovs))
        SuperwaveHumanUserOptimizer.))

(def (make-superwave-openai-optimizer base-url: (url "http://127.0.0.1:18440")
                                      model: (mdl "gemma-4-26b-a4b")
                                      max-tokens: (mtok 384)
                                      temperature: (temp 0.0)
                                      enable-thinking?: (think? #f)
                                      use-json-schema?: (jschema? #f))
  (.mix (.o base-url: url
            model: mdl
            max-tokens: mtok
            temperature: temp
            enable-thinking?: think?
            use-json-schema?: jschema?)
        SuperwaveOpenAiAgentOptimizer.))

;; Unified counterfactual evolution runner: executes monotone non-regression
;; super-wave optimization (either sequential or parallel Chase-Lev WSDeque wave)
;; and returns `(values session summary)`.
(def (run-superwave-counterfactual-evolution!
       spec
       proposer: (proposer SuperwaveFactorGuidedOptimizer.)
       max-iters: (max-iters : :fixnum := 6)
       parallel?: (parallel? : :boolean := #f)
       max-workers: (max-workers : :fixnum := 4))
  (if parallel?
    (let-values (((sess _rcpt summary)
                  (run-s-tile-operator-parallel-wave!
                    spec
                    proposer: proposer
                    max-candidates: max-iters
                    max-workers: max-workers)))
      (values sess summary))
    (let-values (((sess _hist summary)
                  (run-s-tile-operator-optimization! spec proposer max-iters)))
      (values sess summary))))

(for-each force-object
          (list SuperwaveOptimizationMixin.
                SuperwaveHumanUserOptimizer.
                SuperwaveFactorGuidedOptimizer.
                SuperwaveOpenAiAgentOptimizer.))

(def (superwave-optimizer-sealed?) => :boolean
  (if (and (object? SuperwaveOptimizationMixin.)
           (object? SuperwaveFactorGuidedOptimizer.)
           (object? SuperwaveHumanUserOptimizer.)
           (object? SuperwaveOpenAiAgentOptimizer.))
    #t
    #f))
