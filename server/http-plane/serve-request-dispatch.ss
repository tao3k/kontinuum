;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/serve-request-dispatch
;;; Module:    Server.HttpPlane — Unified OpenAI Request Router, Dual-Epoch
;;;            `+l0-morphism-gateway` Pre-GPU Short-Circuit, Zero-GPU Pressure
;;;            Rescue, and Converged Feature Ingress Dispatch (`< 375 LOC`).

(import :std/sync/atomic
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-server-make-static-mux)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/evolution/device-eval-adapter
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/agent-context-shield
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/multi-choice
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/scheduler-plane/causal-dispatch
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/device-span-wave-actuator
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/http-plane/features/short-circuit/handler
        :tao3k/kontinuum/server/http-plane/jepa-duplex-serving
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler
        (prefix-in :tao3k/kontinuum/server/http-plane/features/mcone-serving/interface mcone-srv.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.))

(export
  kontinuum-serve-fault-count
  reset-kontinuum-serve-fault-count!
  submit-and-serve!
  make-http-router)

(declare (block) (standard-bindings) (extended-bindings))

(def *kontinuum-serve-fault-count* (make-atomic-fxbox 0))
(def (kontinuum-serve-fault-count) => :fixnum
  (:- (atomic-fxbox-ref *kontinuum-serve-fault-count* (memory-order acquire)) :fixnum))
(def (reset-kontinuum-serve-fault-count!) => :void
  (atomic-fxbox-set! *kontinuum-serve-fault-count* 0 (memory-order release)) (void))
(def (%record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *kontinuum-serve-fault-count* 1 (memory-order relaxed)) #f)

(def (gkv-receipt-opt? x) => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

(def (submit-and-serve! (st : server-state) resp (is-chat? : :boolean)
                        (req-id : :string) (prompt-str : :string) (max-toks : :fixnum)
                        (stream? : :boolean) (ban-substr :? :string) (session-id :? :string)
                        (tool-ttl-ms :? :fixnum) (timeout-ms :? :real) (contract :? plan-contract)
                        (c4-receipt :~ gkv-receipt-opt?) (producer-key : :string)
                        (spec-w : :fixnum) (spec-b : :fixnum) (ad-cut : :fixnum)
                        (verify-logits? : :boolean) (disable-sharing? : :boolean)
                        (tool-spec #f) (rf-spec #f) (cdfa #f) (dfa-owned? #f)
                        (stop-seqs '()) (include-usage? #f) (sampling #f)
                        (priority-boost 0) (scope-in #f) (on-complete-fn #f)
                        (enable-thinking? #f) (thinking-budget 0)) => :void
  (using (s st :- server-state)
    (let* ((scope (if (kv-scope? scope-in) scope-in (default-kv-scope producer-key)))
           (scope-key (kv-scope-composite-scope-key scope)))
      (unless disable-sharing?
        (let ((sh (and c4-receipt (json-get c4-receipt "spine_hash"))))
          (kv-tiering-hint-prefetch! s session-id (and (integer? sh) sh) scope-key)))
      (let-values (((req plen)
                    (build-gen-req s req-id prompt-str max-toks stream? ban-substr session-id
                                   tool-ttl-ms timeout-ms contract c4-receipt producer-key
                                   spec-w spec-b ad-cut verify-logits? disable-sharing? cdfa dfa-owned?
                                   stop-seqs sampling priority-boost scope #f
                                   enable-thinking?: enable-thinking?
                                   thinking-budget: thinking-budget)))
        (l0gw.l0-morphism-gateway-record-gpu-dispatch! (l0gw.default-l0-morphism-gateway))
        (enqueue-request! s req)
        (if stream?
          (serve-sse-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec include-usage? stop-seqs on-complete-fn)
          (serve-sync-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec on-complete-fn))
        (void)))))

;; Converged feature-ingress dispatcher shared by both zero-GPU pressure rescue
;; and canonical `/v1/chat/completions` serving (eliminates duplicated side-door tables).
(def (%try-serve-feature-ingress! resp obj (is-chat? : :boolean) (stream? : :boolean)
                                  (req-id : :string) (model-name : :string) (sid #f)
                                  zero-gpu-only?: (zgpu? : :boolean := #f)
                                  contaminated?:  (contam? : :boolean := #f)) => :boolean
  (cond
    ((l0gw.try-serve-openai-l0-morphism-gateway!
       resp obj is-chat? stream? req-id model-name contaminated?: contam?)
     #t)
    ((and (not zgpu?) (hash-table? (json-get obj "decision_request")))
     (try-serve-decision-head-request! resp is-chat? stream? req-id model-name obj sid)
     #t)
    ((and zgpu? (hash-table? (json-get obj "decision_request"))
          (try-serve-decision-head-request! resp is-chat? stream? req-id model-name obj sid #f #t))
     #t)
    ((and (thought-graph-request-enabled? obj)
          (try-serve-openai-thought-graph-request!
            resp obj is-chat? stream? req-id model-name
            make-sse-span-emitter-iface sse-emitter-flushed-watermark zero-gpu-only?: zgpu?))
     #t)
    ((and (jepa-duplex-request-enabled? obj)
          (try-serve-openai-jepa-duplex-request!
            resp obj is-chat? stream? req-id model-name
            make-sse-span-emitter-iface sse-emitter-flushed-watermark zero-gpu-only?: zgpu?))
     #t)
    ((and (mcone-srv.whitebox-thinking-request-enabled? obj)
          (mcone-srv.try-serve-openai-whitebox-thinking-request!
            resp obj is-chat? stream? req-id model-name zero-gpu-only?: zgpu?))
     #t)
    ((and (jepa-cluster-ingress-request-enabled? obj)
          (try-serve-openai-jepa-cluster-request!
            resp obj is-chat? stream? req-id model-name
            make-sse-span-emitter-iface sse-emitter-flushed-watermark zero-gpu-only?: zgpu?))
     #t)
    (else #f)))

(def (make-http-router (st : server-state) (evo-engine : evolution-engine))
  (using (s st :- server-state)
    (def ev-store (create-evidence-store))
    (def causal-bypass-hits (make-atomic-fxbox 0))
    (def _qcrucible (install-server-quiescent-crucible-coordinator! evo-engine: evo-engine))
    (let ((br (default-epistemic-bridge)))
      (unless (epistemic-serving-online? br) (epistemic-boot-serving-plane! br 1))
      (epistemic-sync-dynamic-config! br))

    (def (handle-health _req resp) => :void
      (let ((ep (evolution-engine-epoch-snapshot evo-engine)))
        (write-json-response! resp OK
          (build-health-payload s ep (evidence-store-count ev-store)
            (atomic-fxbox-ref causal-bypass-hits (memory-order acquire))))
        (void)))
    (def (handle-models _req resp) => :void (write-json-response! resp OK (build-models-payload s)) (void))
    (def (handle-metrics _req resp) => :void (write-json-response! resp OK (build-metrics-payload s)) (void))

    (def (apply-fact-updates! items)
      (if (list? items)
        (let ((res (apply-server-fact-updates! s items)))
          (when (pair? items)
            (l0gw.l0-morphism-gateway-retract-dred-epoch! (l0gw.default-l0-morphism-gateway)))
          res)
        '()))

    (def (compile-context-graph! graph-obj ep scope)
      (let* ((ep-id (let ((v (json-get ep "epoch_id"))) (if (fixnum? v) v 1)))
             (prod-key (epoch->producer-key ep (dtype-name (c-kont-model-kv-dtype s.model))))
             (healthy? (eq? (json-get ep "worker_healthy") #t))
             (retracted (fact-store-retracted-ids s.facts)))
        (graph-kv-compile-request! s.graph-kv graph-obj ep-id prod-key healthy? retracted scope)))

    (def (try-serve-zero-gpu-pressure-rescue! req resp (is-chat? : :boolean)) => :boolean
      (let ((obj (with-catch %record-fault-false! (lambda () (read-request-json req)))))
        (if (not (hash-table? obj))
          #f
          (let* ((arb     (default-wave-residency-arbiter))
                 (stream? (eq? (json-get obj "stream") #t))
                 (sid     (json-get obj "session_id"))
                 (rid     (string-append "kont-0gpu-" (number->string (now-ms)))))
            (cond
              ((try-serve-openai-zero-gpu-under-pressure! req resp is-chat? s.model-name obj)
               (.call arb record-zero-gpu-rescue!) #t)
              ((%try-serve-feature-ingress! resp obj is-chat? stream? rid s.model-name sid zero-gpu-only?: #t)
               (.call arb record-zero-gpu-rescue!) #t)
              ((hash-table? (json-get obj "causal_context"))
               (let* ((cctx (json-get obj "causal_context"))
                      (ep   (evolution-engine-epoch-snapshot evo-engine))
                      (lpd  (json-get ep "producer_digest"))
                      (_    (unless (hash-table? (json-get cctx "producer_digest"))
                              (hash-put! cctx "producer_digest" lpd)))
                      (cb   (evidence-store-execute-or-bypass!
                              ev-store s.facts cctx "" 0 (lambda (_p _m) (values "" 0 #f))))
                      (tier (or (and (hash-table? cb) (json-get cb "selected_tier")) ""))
                      (text (or (and (hash-table? cb) (json-get cb "text")) "")))
                 (if (not (string=? tier "tier-bypass"))
                   #f
                   (begin
                     (atomic-fxbox-fetch-add! causal-bypass-hits 1 (memory-order relaxed))
                     (residency-wave-guard-record-zero-gpu-save!)
                     (.call arb record-zero-gpu-rescue!)
                     (if stream?
                       (let ((writer (begin-sse-stream! resp)))
                         (write-sse-chunk! writer rid text s.model-name 0 is-chat?)
                         (write-sse-meta-chunk! writer rid 'stop (hash ("causal_bypass" cb)) s.model-name #f 0 is-chat?)
                         (write-sse-done! writer))
                       (write-json-response! resp OK
                         (hash ("id" rid) ("object" (if is-chat? "chat.completion" "text_completion"))
                               ("created" (now-epoch-s)) ("model" s.model-name)
                               ("choices" (list (if is-chat?
                                                  (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" text))) ("finish_reason" "stop"))
                                                  (hash ("index" 0) ("text" text) ("finish_reason" "stop")))))
                               ("kontinuum" (hash ("causal_bypass" cb) ("zero_gpu_pressure_rescue" #t))))))
                     #t))))
              (else #f))))))

    (def (handle-generate (is-chat? : :boolean)) => :procedure
      (lambda (req resp)
        (let* ((rwg-bud (residency-wave-guard-snapshot-budget))
               (rwg-ok? (residency-wave-budget-admit-gpu-wave? rwg-bud))
               (gpu-ok? (wave-arbiter-gpu-admissible? (memory-governor-admit-allowed?) rwg-ok? (not rwg-ok?))))
          (cond
           ((server-shutting-down?)
            (write-openai-error! resp Service-Unavailable
              "Server is shutting down and draining active requests" "server_error" "server_shutting_down"))
           ((not gpu-ok?)
            (unless (try-serve-zero-gpu-pressure-rescue! req resp is-chat?)
              (memory-governor-record-reject!)
              (.call (default-wave-residency-arbiter) record-fail-closed-503!)
              (write-openai-error! resp Service-Unavailable
                "Unified memory budget or residency breaker saturated; failing closed after 0-GPU rescue check"
                "server_error" "memory_budget_exceeded" #f
                `(("budget_mb" . ,(memory-governor-budget-mb))
                  ("pressure_level" . ,(memory-governor-pressure-level))
                  ("breaker_admit_gpu" . ,rwg-ok?)))))
           (else
            (let* ((ep (evolution-engine-epoch-snapshot evo-engine))
                   (worker-healthy? (eq? (json-get ep "worker_healthy") #t)))
              (if (not worker-healthy?)
                (write-openai-error! resp Service-Unavailable
                  "Evolution worker unhealthy; failing closed" "server_error"
                  "evolution_worker_unhealthy_fail_closed" #f `(("epoch_id" . ,(json-get ep "epoch_id"))))
                (let* ((obj (read-request-json req))
                       (contract-err (or (validate-canonical-generate-request obj)
                                         (validate-sampling-request obj))))
                  (if contract-err
                    (write-openai-error! resp Bad-Request contract-err
                      "invalid_request_error" "canonical_entrypoint_contract_violation")
                    (let* ((_cfg (let ((n (poll-serve-dynamic-config-throttled!)))
                                   (when (fx> n 0) (epistemic-sync-dynamic-config! (default-epistemic-bridge))) n))
                           (live-prod-key (epoch->producer-key ep (dtype-name (c-kont-model-kv-dtype s.model))))
                           (scope (parse-kv-scope obj live-prod-key))
                           (applied-facts (let ((fu (json-get obj "fact_updates"))) (if (list? fu) (apply-fact-updates! fu) '())))
                           (ctx-graph (json-get obj "context_graph"))
                           (msgs (json-get obj "messages"))
                           (raw-prompt (json-get obj "prompt"))
                           (rctl (resolve-serve-request-controls obj))
                           (enable-thinking? (vector-ref rctl 0)) (max-toks (vector-ref rctl 1))
                           (n-choices (vector-ref rctl 2)) (stream? (vector-ref rctl 3))
                           (include-usage? (vector-ref rctl 4)) (prio-boost (vector-ref rctl 5))
                           (ban-substr (vector-ref rctl 6)) (session-id (vector-ref rctl 7))
                           (tool-ttl-ms (vector-ref rctl 8)) (timeout-ms (vector-ref rctl 9))
                           (thinking-budget (vector-ref rctl 10))
                           (stop-seqs (parse-stop-sequences obj))
                           (sampling (parse-sampling-params obj (now-ms)))
                           (contract (parse-plan-contract (json-get obj "plan_contract")))
                           (causal-ctx (json-get obj "causal_context"))
                           (custom-rid (json-get obj "request_id"))
                           (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
                           (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0)) custom-rid
                                     (string-append "kont-" (number->string (now-ms)) "-" (number->string seq-n)))))
                      (let-values (((eff-obj reordered-tools?) (prepare-agent-shield-tools-obj obj is-chat?)))
                        (let-values (((dfa-err-tag dfa-err-msg tool-spec rf-spec cdfa dfa-owned?)
                                      (parse-dfa-and-tools-for-request eff-obj is-chat? contract)))
                          (if dfa-err-tag
                            (write-openai-error! resp Bad-Request dfa-err-msg "invalid_request_error" dfa-err-tag)
                            (let* ((tools-block (and tool-spec (tool-call-spec-tools-prompt-text tool-spec)))
                                   (contract-dig (canonical-contract-digest tool-spec rf-spec))
                                   (shield-on? (agent-shield-enabled-for-request? eff-obj is-chat?))
                                   (arch-name (c-kont-model-arch-name s.model))
                                   (raw-base-prompt (cond (shield-on? "")
                                                          ((list? msgs) (format-chat-prompt msgs tools-block arch-name))
                                                          ((string? raw-prompt) raw-prompt) (else "")))
                                   (base-prompt
                                    (let* ((tcs (resolve-thinking-channel-spec arch-name))
                                           (sup (thinking-channel-spec-empty-suppress tcs))
                                           (opn (thinking-channel-spec-open-prefix tcs)))
                                      (if (and enable-thinking? (fx> (string-length sup) 0) (string-suffix? raw-base-prompt sup))
                                        (string-append (substring raw-base-prompt 0 (fx- (string-length raw-base-prompt) (string-length sup))) opn)
                                        raw-base-prompt)))
                                   (_at (when enable-thinking?
                                          (attach-req-thinking-governance! req-id
                                            (resolve-req-thinking-governance obj enable-thinking? thinking-budget)
                                            (fx= s.deterministic-gemm 1))))
                                   (dfa-handed-off? #f))
                              (with-catch
                                (lambda (e)
                                  (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                  (unless dfa-handed-off? (destroy-owned-dfa! cdfa dfa-owned?))
                                  (write-openai-error! resp Bad-Request
                                    (call-with-output-string (lambda (p) (display-exception e p)))
                                    "invalid_request_error" "canonical_entrypoint_compile_error"))
                                (lambda () (with-http-quiescent-serving-turn! (and tool-spec #t) (lambda (_qsnap _qcoord)
                                  (let-values (((prompt-str c4-receipt eff-sid eff-ttl contaminated?)
                                                (cond
                                                 ((hash-table? ctx-graph)
                                                  (let-values (((g-prompt g-rcpt) (compile-context-graph! ctx-graph ep scope)))
                                                    (values (if (fx> (string-length base-prompt) 0) (string-append g-prompt base-prompt) g-prompt)
                                                            g-rcpt (or session-id (json-get g-rcpt "session_id"))
                                                            (or tool-ttl-ms 600000) (eq? (json-get g-rcpt "producer_contaminated") #t))))
                                                 (shield-on?
                                                  (let-values (((s-prompt s-rcpt s-ttl)
                                                                (compile-agent-shield-request! eff-obj msgs tools-block arch-name scope reordered-tools? tool-ttl-ms)))
                                                    (values s-prompt s-rcpt session-id s-ttl #f)))
                                                 (else (values base-prompt #f session-id tool-ttl-ms #f))))
                                               ((spec-w spec-b ad-cut verify-logits? disable-sharing?)
                                                (parse-spec-options eff-obj req-id)))
                                    (let ((eff-disable-sharing? (or disable-sharing? contaminated?))
                                          (inf-prog-obj (json-get eff-obj "inference_program"))
                                          (rlvr-obj (json-get eff-obj "rlvr_rollout")))
                                      (cond
                                       ((%try-serve-feature-ingress! resp eff-obj is-chat? stream? req-id s.model-name eff-sid
                                                                     zero-gpu-only?: #f contaminated?: contaminated?)
                                        (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                        (destroy-owned-dfa! cdfa dfa-owned?))
                                       ((or (hash-table? inf-prog-obj) (hash-table? rlvr-obj))
                                        (let ((pspec (if (hash-table? inf-prog-obj)
                                                       (parse-inference-program-spec inf-prog-obj (sampling-params-temperature sampling)
                                                                                     (sampling-params-top-p sampling) (sampling-params-seed sampling))
                                                       (parse-rlvr-rollout->program-spec rlvr-obj max-toks n-choices
                                                                                         (sampling-params-temperature sampling)
                                                                                         (sampling-params-top-p sampling) (sampling-params-seed sampling)))))
                                          (set! dfa-handed-off? #t)
                                          (serve-continuation-program! s resp is-chat? req-id prompt-str pspec c4-receipt
                                                                       live-prod-key scope cdfa dfa-owned?)))
                                       ((hash-table? causal-ctx)
                                        (set! dfa-handed-off? #t)
                                        (serve-causal-req! s resp ev-store causal-bypass-hits ep causal-ctx is-chat? stream? req-id
                                                           prompt-str max-toks ban-substr eff-sid eff-ttl timeout-ms contract c4-receipt
                                                           live-prod-key contaminated? applied-facts spec-w spec-b ad-cut verify-logits?
                                                           eff-disable-sharing? tool-spec rf-spec cdfa dfa-owned? contract-dig stop-seqs
                                                           include-usage? sampling prio-boost scope))
                                       (else
                                        (let* ((l2-cb (make-epistemic-l2-distill-callback prompt-str contract-dig
                                                        (sampling-params-temperature sampling) n-choices contaminated? eff-obj))
                                               (dev-op (and (not ban-substr) (not contract) (not verify-logits?)
                                                            (not (sampling-params-needs-host-sampler? sampling))
                                                            (make-server-device-span-session-opener s #f cdfa))))
                                          (let-values (((span-served? _sp _ss)
                                                        (try-serve-openai-span-direct! resp is-chat? stream? req-id s.model-name prompt-str
                                                          contract-dig (sampling-params-temperature sampling) n-choices contaminated?
                                                          enable-thinking? eff-obj (fx= (c-kont-model-state-kind s.model) 2)
                                                          cdfa s.tok (c-kont-model-vocab-size s.model) #f #f #f #f max-toks stop-seqs l2-cb dev-op)))
                                            (if span-served?
                                              (begin (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                                     (destroy-owned-dfa! cdfa dfa-owned?))
                                              (begin
                                                (set! dfa-handed-off? #t)
                                                (if (fx> n-choices 1)
                                                  (submit-and-serve-multi! s resp is-chat? req-id prompt-str max-toks stream? n-choices
                                                    ban-substr eff-sid eff-ttl timeout-ms c4-receipt live-prod-key spec-w spec-b ad-cut
                                                    verify-logits? eff-disable-sharing? tool-spec rf-spec cdfa dfa-owned? stop-seqs
                                                    include-usage? sampling prio-boost scope)
                                                  (submit-and-serve! s resp is-chat? req-id prompt-str max-toks stream? ban-substr
                                                    eff-sid eff-ttl timeout-ms contract c4-receipt live-prod-key spec-w spec-b ad-cut
                                                    verify-logits? eff-disable-sharing? tool-spec rf-spec cdfa dfa-owned? stop-seqs
                                                    include-usage? sampling prio-boost scope l2-cb enable-thinking? thinking-budget))))))))))))))))))))))))))))

    (host-http-server-make-static-mux
      (list (cons (assert-admitted-server-route! "/health") handle-health)
            (cons (assert-admitted-server-route! "/v1/models") handle-models)
            (cons (assert-admitted-server-route! "/metrics") handle-metrics)
            (cons (assert-admitted-server-route! "/v1/chat/completions") (handle-generate #t))
            (cons (assert-admitted-server-route! "/v1/completions") (handle-generate #f))))))
