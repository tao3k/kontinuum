;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum Actor-Fanout OpenAI HTTP/1.1 + SSE + C4 Graph-KV Inference Server:
;;; continuous batching, 0-ULP chunked prefill, hierarchical C4 Prefix-Tree
;;; COW sharing, opaque 4-tuple KV scope isolation, Graph-Guided 0-ULP
;;; speculative COW verify, Vyukov fan-out post-step pipeline, and SRFI-226
;;; verified plan rollback.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        (only-in :tao3k/kontinuum/std/contracts/substrate-platform-port-capability
                 substrate-probe-model-format-kind substrate-resolve-linear-det-flag)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-wake-pipe-open host-wake-pipe-close!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get host-signal-install-handler! host-process-exit!)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-server-make-static-mux
                 host-http-server-start!
                 host-http-server-stop!)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/wire/agent-context-shield
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/multi-choice
        :tao3k/kontinuum/server/scheduler-plane/causal-dispatch
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/policy
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/http-plane/features/short-circuit/handler
        :tao3k/kontinuum/server/http-plane/jepa-duplex-serving
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        (prefix-in :tao3k/kontinuum/server/http-plane/features/mcone-serving/interface mcone-srv.)
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/device-span-wave-actuator
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler
        :tao3k/kontinuum/server/http-plane/features/residency-bootstrap/bootstrap
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/server/scheduler-plane/cadence-evolution-bootstrap
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/runtime/evolution/device-eval-adapter
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln host-console-flush-stdout!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address))
(export main serve-shutdown-fault-count reset-serve-shutdown-fault-count! kontinuum-serve-fault-count reset-kontinuum-serve-fault-count!)
(def *kontinuum-serve-fault-count* (make-atomic-fxbox 0)) (def (kontinuum-serve-fault-count) => :fixnum (atomic-fxbox-ref *kontinuum-serve-fault-count* (memory-order acquire))) (def (reset-kontinuum-serve-fault-count!) => :void (atomic-fxbox-set! *kontinuum-serve-fault-count* 0 (memory-order release)) (void)) (def (%kontinuum-serve-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *kontinuum-serve-fault-count* 1 (memory-order relaxed)) #f)

(def %serve-shutdown-faults-box (make-atomic-fxbox 0))
(def (serve-shutdown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %serve-shutdown-faults-box (memory-order acquire)) :fixnum))
(def (reset-serve-shutdown-fault-count!) => :void
  (atomic-fxbox-set! %serve-shutdown-faults-box 0 (memory-order release)) (void))
(def (%serve-shutdown-step! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e) (atomic-fxbox-fetch-add! %serve-shutdown-faults-box 1 (memory-order relaxed)) (void))
    (lambda () (thunk) (void))))

(def (gkv-receipt-opt? x)
  => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

(def (submit-and-serve! (st : server-state)
                        resp
                        (is-chat? : :boolean)
                        (req-id : :string)
                        (prompt-str : :string)
                        (max-toks : :fixnum)
                        (stream? : :boolean)
                        (ban-substr :? :string)
                        (session-id :? :string)
                        (tool-ttl-ms :? :fixnum)
                        (timeout-ms :? :real)
                        (contract :? plan-contract)
                        (c4-receipt :~ gkv-receipt-opt?)
                        (producer-key : :string)
                        (spec-w : :fixnum)
                        (spec-b : :fixnum)
                        (ad-cut : :fixnum)
                        (verify-logits? : :boolean)
                        (disable-sharing? : :boolean)
                        (tool-spec #f)
                        (rf-spec #f)
                        (cdfa #f)
                        (dfa-owned? #f)
                        (stop-seqs '())
                        (include-usage? #f)
                        (sampling #f)
                        (priority-boost 0)
                        (scope-in #f)
                        (on-complete-fn #f)
                        (enable-thinking? #f)
                        (thinking-budget 0))
  => :void
  (using (s st :- server-state)
    (let* ((scope (if (kv-scope? scope-in)
                    scope-in
                    (default-kv-scope producer-key)))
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
        (enqueue-request! s req)
        (if stream?
          (serve-sse-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec include-usage? stop-seqs on-complete-fn)
          (serve-sync-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec on-complete-fn))))))

(def (make-http-router (st : server-state) (evo-engine : evolution-engine))
  (using (s st :- server-state)
    (def ev-store (create-evidence-store))
    (def causal-bypass-hits (make-atomic-fxbox 0))
    (def _qcrucible (install-server-quiescent-crucible-coordinator! evo-engine: evo-engine))
    ;; REQ-EZPR-5 Boot Barrier: hydrate durable epistemic slab & open short-circuit plane.
    (let ((br (default-epistemic-bridge)))
      (unless (epistemic-serving-online? br)
        (epistemic-boot-serving-plane! br 1))
      (epistemic-sync-dynamic-config! br))
    (def (handle-health _req resp)
      => :void
      (let ((ep (evolution-engine-epoch-snapshot evo-engine)))
        (write-json-response! resp OK
          (build-health-payload s ep
            (evidence-store-count ev-store)
            (atomic-fxbox-ref causal-bypass-hits (memory-order acquire))))))

    (def (handle-models _req resp)
      => :void
      (write-json-response! resp OK (build-models-payload s)))

    (def (handle-metrics _req resp)
      => :void
      (write-json-response! resp OK (build-metrics-payload s)))

    (def (apply-fact-updates! items)
      (if (list? items) (apply-server-fact-updates! s items) '()))

    (def (compile-context-graph! graph-obj ep scope)
      (let* ((ep-id (let ((v (json-get ep "epoch_id"))) (if (fixnum? v) v 1)))
             (prod-key (epoch->producer-key ep (dtype-name (c-kont-model-kv-dtype s.model))))
             (healthy? (eq? (json-get ep "worker_healthy") #t))
             (retracted (fact-store-retracted-ids s.facts)))
        (graph-kv-compile-request!
          s.graph-kv graph-obj ep-id prod-key healthy? retracted scope)))

    ;; Unified 0-GPU pressure rescue across L0 Exact, L1 Fast-Weight,
    ;; 0-GPU `decision_request` Tier-0 collapse, and 0-GPU `causal_context`
    ;; Tier-0 evidence bypass (zero GPU borrows, zero Metal lock wait).
    (def (try-serve-zero-gpu-pressure-rescue! req
                                              resp
                                              (is-chat? : :boolean))
      => :boolean
      (let ((obj (with-catch %kontinuum-serve-record-fault-false! (lambda () (read-request-json req)))))
        (if (not (hash-table? obj))
          #f
          (let* ((arb     (default-wave-residency-arbiter))
                 (stream? (eq? (json-get obj "stream") #t))
                 (sid     (json-get obj "session_id"))
                 (rid     (string-append "kont-0gpu-" (number->string (now-ms)))))
            (cond
              ((try-serve-openai-zero-gpu-under-pressure! req resp is-chat? s.model-name obj)
               (.call arb record-zero-gpu-rescue!)
               #t)
              ((and (thought-graph-request-enabled? obj)
                    (try-serve-openai-thought-graph-request!
                      resp obj is-chat? stream? rid s.model-name
                      make-sse-span-emitter-iface sse-emitter-flushed-watermark
                      zero-gpu-only?: #t))
               (.call arb record-zero-gpu-rescue!)
               #t)
              ((and (jepa-duplex-request-enabled? obj)
                    (try-serve-openai-jepa-duplex-request!
                      resp obj is-chat? stream? rid s.model-name
                      make-sse-span-emitter-iface sse-emitter-flushed-watermark
                      zero-gpu-only?: #t))
               (.call arb record-zero-gpu-rescue!)
               #t)
              ((and (mcone-srv.whitebox-thinking-request-enabled? obj)
                    (mcone-srv.try-serve-openai-whitebox-thinking-request!
                      resp obj is-chat? stream? rid s.model-name
                      zero-gpu-only?: #t))
               (.call arb record-zero-gpu-rescue!)
               #t)
              ((and (jepa-cluster-ingress-request-enabled? obj)
                    (try-serve-openai-jepa-cluster-request!
                      resp obj is-chat? stream? rid s.model-name
                      make-sse-span-emitter-iface sse-emitter-flushed-watermark
                      zero-gpu-only?: #t))
               (.call arb record-zero-gpu-rescue!)
               #t)
              ((and (hash-table? (json-get obj "decision_request"))
                    (try-serve-decision-head-request!
                      resp is-chat? stream? rid s.model-name obj sid #f #t))
               #t)
              ((hash-table? (json-get obj "causal_context"))
               (let* ((cctx   (json-get obj "causal_context"))
                      (ep     (evolution-engine-epoch-snapshot evo-engine))
                      (lpd    (json-get ep "producer_digest"))
                      (_      (unless (hash-table? (json-get cctx "producer_digest"))
                                (hash-put! cctx "producer_digest" lpd)))
                      (cb     (evidence-store-execute-or-bypass!
                                ev-store s.facts cctx "" 0
                                (lambda (_p _m) (values "" 0 #f))))
                      (tier   (or (and (hash-table? cb) (json-get cb "selected_tier")) ""))
                      (text   (or (and (hash-table? cb) (json-get cb "text")) "")))
                 (if (string=? tier "tier-bypass")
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
                         (hash ("id" rid)
                               ("object" (if is-chat? "chat.completion" "text_completion"))
                               ("created" (now-epoch-s))
                               ("model" s.model-name)
                               ("choices"
                                (list (if is-chat?
                                        (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" text))) ("finish_reason" "stop"))
                                        (hash ("index" 0) ("text" text) ("finish_reason" "stop")))))
                               ("kontinuum" (hash ("causal_bypass" cb) ("zero_gpu_pressure_rescue" #t))))))
                     #t)
                   #f)))
              (else #f))))))

    ;; Sole Canonical Client Entrypoint (`POST /v1/chat/completions` & `POST /v1/completions`):
    ;; serves OpenAI generation, bi-temporal `fact_updates`, C4 `context_graph`
    ;; KV compilation, opaque `kv_scope` isolation, and `causal_context` Tier-0
    ;; Zero-Thinking Bypass behind a fail-closed typed contract.
    (def (handle-generate (is-chat? : :boolean))
      => :procedure
      (lambda (req resp)
        (let* ((rwg-bud (residency-wave-guard-snapshot-budget))
               (rwg-ok? (residency-wave-budget-admit-gpu-wave? rwg-bud))
               (gpu-ok? (wave-arbiter-gpu-admissible?
                          (memory-governor-admit-allowed?) rwg-ok? (not rwg-ok?))))
          (cond
           ((server-shutting-down?)
            (write-openai-error! resp Service-Unavailable
              "Server is shutting down and draining active requests"
              "server_error"
              "server_shutting_down"))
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
                "Evolution worker unhealthy; failing closed"
                "server_error"
                "evolution_worker_unhealthy_fail_closed"
                #f
                `(("epoch_id" . ,(json-get ep "epoch_id"))))
              (let* ((obj (read-request-json req))
                     (contract-err (or (validate-canonical-generate-request obj)
                                       (validate-sampling-request obj))))
                (if contract-err
                  (write-openai-error! resp Bad-Request
                    contract-err
                    "invalid_request_error"
                    "canonical_entrypoint_contract_violation")
                  (let* ((_cfg-reloaded (let ((n (poll-serve-dynamic-config-throttled!)))
                                          (when (fx> n 0)
                                            (epistemic-sync-dynamic-config! (default-epistemic-bridge)))
                                          n))
                         (live-prod-key (epoch->producer-key ep (dtype-name (c-kont-model-kv-dtype s.model))))
                         (scope (parse-kv-scope obj live-prod-key))
                         (fact-updates-raw (json-get obj "fact_updates"))
                         (applied-facts (if (list? fact-updates-raw) (apply-fact-updates! fact-updates-raw) '()))
                         (ctx-graph (json-get obj "context_graph"))
                         (msgs (json-get obj "messages"))
                         (raw-prompt (json-get obj "prompt"))
                         (rctl (resolve-serve-request-controls obj))
                         (enable-thinking? (vector-ref rctl 0))
                         (max-toks (vector-ref rctl 1))
                         (n-choices (vector-ref rctl 2))
                         (stream? (vector-ref rctl 3))
                         (include-usage? (vector-ref rctl 4))
                         (prio-boost (vector-ref rctl 5))
                         (ban-substr (vector-ref rctl 6))
                         (session-id (vector-ref rctl 7))
                         (tool-ttl-ms (vector-ref rctl 8))
                         (timeout-ms (vector-ref rctl 9))
                         (thinking-budget (vector-ref rctl 10))
                         (stop-seqs (parse-stop-sequences obj))
                         (sampling (parse-sampling-params obj (now-ms)))
                         (contract (parse-plan-contract (json-get obj "plan_contract")))
                         (causal-ctx (json-get obj "causal_context"))
                         (custom-rid (json-get obj "request_id"))
                         (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
                         (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0))
                                   custom-rid
                                   (string-append "kont-" (number->string (now-ms)) "-" (number->string seq-n)))))
                    (let-values (((eff-obj reordered-tools?)
                                  (prepare-agent-shield-tools-obj obj is-chat?)))
                      (let-values (((dfa-err-tag dfa-err-msg tool-spec rf-spec cdfa dfa-owned?)
                                    (parse-dfa-and-tools-for-request eff-obj is-chat? contract)))
                        (if dfa-err-tag
                          (write-openai-error! resp Bad-Request
                            dfa-err-msg
                            "invalid_request_error"
                            dfa-err-tag)
                          (let* ((tools-block (and tool-spec (tool-call-spec-tools-prompt-text tool-spec)))
                                 (contract-dig (canonical-contract-digest tool-spec rf-spec))
                                 (shield-on? (agent-shield-enabled-for-request? eff-obj is-chat?))
                                 (arch-name (c-kont-model-arch-name s.model))
                                 (raw-base-prompt (cond (shield-on? "")
                                                        ((list? msgs)
                                                         (format-chat-prompt msgs tools-block arch-name))
                                                        ((string? raw-prompt) raw-prompt)
                                                        (else "")))
                                 (base-prompt
                                  (let* ((tcs (resolve-thinking-channel-spec arch-name))
                                         (sup (thinking-channel-spec-empty-suppress tcs))
                                         (opn (thinking-channel-spec-open-prefix tcs)))
                                    (if (and enable-thinking?
                                             (fx> (string-length sup) 0)
                                             (string-suffix? raw-base-prompt sup))
                                      (string-append
                                        (substring raw-base-prompt 0
                                                   (fx- (string-length raw-base-prompt) (string-length sup)))
                                        opn)
                                      raw-base-prompt)))
                                 (_at-attached
                                  (when enable-thinking?
                                    (attach-req-thinking-governance!
                                      req-id
                                      (resolve-req-thinking-governance obj enable-thinking? thinking-budget)
                                      (fx= s.deterministic-gemm 1))))
                                 (dfa-handed-off? #f))
                            (with-catch
                              (lambda (e)
                                (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                (unless dfa-handed-off? (destroy-owned-dfa! cdfa dfa-owned?))
                                (write-openai-error! resp Bad-Request
                                  (call-with-output-string (lambda (p) (display-exception e p)))
                                  "invalid_request_error"
                                  "canonical_entrypoint_compile_error"))
                              (lambda () (with-http-quiescent-serving-turn! (and tool-spec #t) (lambda (_qsnap _qcoord)
                                (let-values (((prompt-str c4-receipt eff-sid eff-ttl contaminated?)
                                              (cond
                                               ((hash-table? ctx-graph)
                                                (let-values (((g-prompt g-rcpt) (compile-context-graph! ctx-graph ep scope)))
                                                  (values
                                                    (if (fx> (string-length base-prompt) 0) (string-append g-prompt base-prompt) g-prompt)
                                                    g-rcpt
                                                    (or session-id (json-get g-rcpt "session_id"))
                                                    (or tool-ttl-ms 600000)
                                                    (eq? (json-get g-rcpt "producer_contaminated") #t))))
                                               (shield-on?
                                                (let-values (((s-prompt s-rcpt s-ttl)
                                                              (compile-agent-shield-request!
                                                                eff-obj msgs tools-block arch-name scope
                                                                reordered-tools? tool-ttl-ms)))
                                                  (values s-prompt s-rcpt session-id s-ttl #f)))
                                               (else
                                                (values base-prompt #f session-id tool-ttl-ms #f))))
                                             ((spec-w spec-b ad-cut verify-logits? disable-sharing?)
                                              (parse-spec-options eff-obj req-id)))
                                  (let ((eff-disable-sharing? (or disable-sharing? contaminated?))
                                        (inf-prog-obj (json-get eff-obj "inference_program"))
                                        (rlvr-obj (json-get eff-obj "rlvr_rollout")))
                                    (cond
                                     ((hash-table? (json-get eff-obj "decision_request"))
                                      (try-serve-decision-head-request!
                                        resp is-chat? stream? req-id s.model-name eff-obj eff-sid)
                                      (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                      (destroy-owned-dfa! cdfa dfa-owned?))
                                     ((and (thought-graph-request-enabled? eff-obj)
                                           (try-serve-openai-thought-graph-request!
                                             resp eff-obj is-chat? stream? req-id s.model-name
                                             make-sse-span-emitter-iface sse-emitter-flushed-watermark))
                                      (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                      (destroy-owned-dfa! cdfa dfa-owned?))
                                     ((and (jepa-duplex-request-enabled? eff-obj)
                                           (try-serve-openai-jepa-duplex-request!
                                             resp eff-obj is-chat? stream? req-id s.model-name
                                             make-sse-span-emitter-iface sse-emitter-flushed-watermark))
                                      (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                      (destroy-owned-dfa! cdfa dfa-owned?))
                                     ((and (mcone-srv.whitebox-thinking-request-enabled? eff-obj)
                                           (mcone-srv.try-serve-openai-whitebox-thinking-request!
                                             resp eff-obj is-chat? stream? req-id s.model-name))
                                      (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                      (destroy-owned-dfa! cdfa dfa-owned?))
                                     ((and (jepa-cluster-ingress-request-enabled? eff-obj)
                                           (try-serve-openai-jepa-cluster-request!
                                             resp eff-obj is-chat? stream? req-id s.model-name
                                             make-sse-span-emitter-iface sse-emitter-flushed-watermark))
                                      (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                      (destroy-owned-dfa! cdfa dfa-owned?))
                                     ((or (hash-table? inf-prog-obj) (hash-table? rlvr-obj))
                                      (let ((pspec
                                             (if (hash-table? inf-prog-obj)
                                               (parse-inference-program-spec
                                                 inf-prog-obj
                                                 (sampling-params-temperature sampling)
                                                 (sampling-params-top-p sampling)
                                                 (sampling-params-seed sampling))
                                               (parse-rlvr-rollout->program-spec
                                                 rlvr-obj
                                                 max-toks
                                                 n-choices
                                                 (sampling-params-temperature sampling)
                                                 (sampling-params-top-p sampling)
                                                 (sampling-params-seed sampling)))))
                                        (set! dfa-handed-off? #t)
                                        (serve-continuation-program!
                                          s resp is-chat? req-id prompt-str pspec c4-receipt
                                          live-prod-key scope cdfa dfa-owned?)))
                                     ((hash-table? causal-ctx)
                                      (set! dfa-handed-off? #t)
                                      (serve-causal-req!
                                        s resp ev-store causal-bypass-hits ep causal-ctx
                                        is-chat? stream? req-id prompt-str max-toks
                                        ban-substr eff-sid eff-ttl timeout-ms contract c4-receipt
                                        live-prod-key contaminated? applied-facts
                                        spec-w spec-b ad-cut verify-logits? eff-disable-sharing?
                                        tool-spec rf-spec cdfa dfa-owned? contract-dig stop-seqs include-usage? sampling prio-boost scope))
                                     (else
                                      (let* ((l2-distill-cb
                                              (make-epistemic-l2-distill-callback
                                                prompt-str contract-dig
                                                (sampling-params-temperature sampling)
                                                n-choices contaminated? eff-obj))
                                             (device-span-opener
                                              (and (not ban-substr)
                                                   (not contract)
                                                   (not verify-logits?)
                                                   (not (sampling-params-needs-host-sampler? sampling))
                                                   (make-server-device-span-session-opener s #f cdfa))))
                                        (let-values (((span-served? _span-plan _span-sig)
                                                      (try-serve-openai-span-direct!
                                                        resp is-chat? stream? req-id s.model-name
                                                        prompt-str contract-dig
                                                        (sampling-params-temperature sampling)
                                                        n-choices contaminated? enable-thinking?
                                                        eff-obj (fx= (c-kont-model-state-kind s.model) 2)
                                                        cdfa s.tok (c-kont-model-vocab-size s.model)
                                                        #f #f #f #f
                                                        max-toks stop-seqs l2-distill-cb device-span-opener)))
                                          (if span-served?
                                            (begin
                                              (when enable-thinking? (detach-req-thinking-governance! req-id #f))
                                              (destroy-owned-dfa! cdfa dfa-owned?))
                                            (begin
                                              (set! dfa-handed-off? #t)
                                              (if (fx> n-choices 1)
                                                (submit-and-serve-multi!
                                                  s resp is-chat? req-id prompt-str max-toks stream? n-choices
                                                  ban-substr eff-sid eff-ttl timeout-ms c4-receipt
                                                  live-prod-key spec-w spec-b ad-cut verify-logits?
                                                  eff-disable-sharing? tool-spec rf-spec cdfa dfa-owned?
                                                  stop-seqs include-usage? sampling prio-boost scope)
                                                (submit-and-serve!
                                                  s resp is-chat? req-id prompt-str max-toks stream?
                                                  ban-substr eff-sid eff-ttl timeout-ms contract c4-receipt
                                                  live-prod-key spec-w spec-b ad-cut verify-logits?
                                                  eff-disable-sharing? tool-spec rf-spec cdfa dfa-owned?
                                                  stop-seqs include-usage? sampling prio-boost scope
                                                  l2-distill-cb enable-thinking? thinking-budget))))))))))))))))))))))))))))

    (host-http-server-make-static-mux
      (list (cons (assert-admitted-server-route! "/health") handle-health)
            (cons (assert-admitted-server-route! "/v1/models") handle-models)
            (cons (assert-admitted-server-route! "/metrics") handle-metrics)
            (cons (assert-admitted-server-route! "/v1/chat/completions") (handle-generate #t))
            (cons (assert-admitted-server-route! "/v1/completions") (handle-generate #f))))))

(def (main . _args)
  (let-values (((boot-ok? boot-plan boot-rt)
                (resolve-serve-boot-plan strict-doctor?: #t dry-run?: #f)))
    (unless boot-ok?
      (error "Fail-closed unified POO boot preflight rejected server startup"
             (hash-get boot-plan "error")
             (hash-get boot-plan "doctor")))
    (install-active-serve-boot-runtime! boot-rt (hash-get boot-plan "preset"))
    (let* ((bp              (lambda (k d) (serve-boot-plan-param boot-plan k d)))
           (port-num        (bp "port" 8080))
           (model-dir       (bp "model_dir" (.@ ServeBootConfigBase. model-dir)))
           (backend-req     (bp "backend" "auto"))
           (linear-mode-req (bp "linear_mode" "audit"))
           (format-req      (bp "format" "auto"))
           (dtype-req       (bp "dtype" "q4_0"))
           (kv-dtype-req    (bp "kv_dtype" "auto"))
           (max-seq-len     (bp "max_seq_len" 4096))
           (max-batch       (bp "max_batch" 16))
           (tpb             (bp "tokens_per_block" 16))
           (max-mem-mb      (bp "max_mem_mb" 0))
           (loop-overlay    (bp "loop_overlay" #f))
           (self-spec-req   (bp "self_spec" "off"))
           (prefill-chunk   (bp "prefill_chunk" 64))
           (gpu-batch       (bp "gpu_batch" 256))
           (tok-path        (or (bp "tokenizer_path_env" #f)
                                (if (= (substrate-probe-model-format-kind model-dir) 2)
                                  model-dir
                                  (string-append model-dir "/tokenizer.json")))))
    (unless (= (c-kont-backend-available backend-req) 1)
      (error "Requested inference backend unavailable" backend-req))
    (host-console-displayln "=== Kontinuum Actor-Fanout Inference Server ===")
    (host-console-displayln (format-serve-boot-banner boot-plan))
    (host-console-flush-stdout!)
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (_ (unless tok
                (error "Failed to load tokenizer (for weight-only GGUF set KONTINUUM_TOKENIZER_PATH)" tok-path)))
           (model (c-kont-model-load model-dir format-req dtype-req tpb))
           (_ (unless model
                (error "Failed to load model" model-dir format-req dtype-req)))
           (_ (when (and (string? loop-overlay) (fx> (string-length loop-overlay) 0))
                (unless (fx= (c-kont-model-load-looped-adapter
                               model loop-overlay (bp "loop_core_start" 24) (bp "loop_core_end" 40)
                               (bp "loop_max_passes" 3) (bp "loop_passes" 3) (bp "loop_lora_alpha" 32.0)
                               (bp "loop_coda_layers" 12) (bp "loop_omega" 0.5)) 1)
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Failed to attach KONTINUUM_LOOP_OVERLAY" loop-overlay))))
           (_ (let ((dd-m (bp "dynamic_depth_margin" 1.5))
                    (dd-p (bp "dynamic_depth_prob" 0.70))
                    (ssw  (bp "self_spec_window" 1)))
                (cond
                 ((or (string=? self-spec-req "off") (string=? self-spec-req "auto"))
                  (configure-self-spec! "off" dd-m dd-p ssw 1))
                 ((or (string=? self-spec-req "looped")
                      (string=? self-spec-req "dynamic")
                      (string=? self-spec-req "tree"))
                  (when (and (not (string=? self-spec-req "tree"))
                             (not (fx> (c-kont-model-loop-max-passes model) 1)))
                    (c-kont-model-destroy model)
                    (c-kont-tok-destroy tok)
                    (error "Fail-closed KONTINUUM_SELF_SPEC requires KONTINUUM_LOOP_OVERLAY with max_passes > 1"
                           self-spec-req))
                  (configure-self-spec! self-spec-req dd-m dd-p ssw (c-kont-model-loop-passes model)))
                 (else
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Unknown KONTINUUM_SELF_SPEC mode (expected off|looped|dynamic|tree)"
                         self-spec-req)))))
           (model-name (resolve-model-identity model))
           (w-dtype (c-kont-model-weight-dtype model))
           (backend-canon (if (string=? backend-req "auto")
                            (cond ((= (c-kont-backend-available "metal") 1) "metal")
                                  ((= (c-kont-backend-available "cuda") 1) "cuda")
                                  (else "cpu"))
                            backend-req))
           (det-flag (substrate-resolve-linear-det-flag backend-canon linear-mode-req w-dtype))
           (_ (when (fx< det-flag 0)
                (c-kont-model-destroy model)
                (c-kont-tok-destroy tok)
                (error "Fail-closed KONTINUUM_LINEAR_MODE custody violation"
                       linear-mode-req backend-canon (dtype-name w-dtype))))
           (mmap-bytes (c-kont-model-mmap-bytes model))
           (wmem-mode (resolve-serve-weight-mem-mode (bp "weight_mem" "auto") mmap-bytes w-dtype))
           (_ (when (fx> wmem-mode 0)
                (unless (fx= (c-kont-model-set-weight-mem-mode model wmem-mode) 0)
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Unsupported KONTINUUM_WEIGHT_MEM for model" (bp "weight_mem" "auto")))))
           (is-hybrid-ssm? (fx= (c-kont-model-state-kind model) 2))
           (ssm-pair (let-values (((dec sm)
                                   (resolve-serve-ssm-policy
                                     is-hybrid-ssm? (bp "ssm_decoupled" "auto") (bp "ssm_state" "auto") det-flag
                                     (c-kont-model-ssm-snapshot-bytes model)
                                     (c-kont-model-ssm-head-k-dim model))))
                       (cons dec sm)))
           (ssm-decoupled (car ssm-pair))
           (ssm-state-mode (cdr ssm-pair))
           (_ (when (and is-hybrid-ssm? (fx= det-flag 1) (fx> ssm-state-mode 0))
                (c-kont-model-destroy model)
                (c-kont-tok-destroy tok)
                (error "Fail-closed KONTINUUM_SSM_STATE shrunk F16/Q8_0 slab disallowed in Audit0ULP mode"
                       (bp "ssm_state" "auto"))))
           (_ (when is-hybrid-ssm?
                (unless (fx= (c-kont-model-set-ssm-pool-config model ssm-state-mode ssm-decoupled) 0)
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Unsupported KONTINUUM_SSM_STATE / KONTINUUM_SSM_DECOUPLED for model"
                         (bp "ssm_state" "auto") ssm-decoupled))))
           (_ (if (string=? kv-dtype-req "auto")
                (when (and is-hybrid-ssm? (fx= ssm-decoupled 1) (fx= det-flag 0))
                  (let ((q8-id (dtype-parse "q8_0")))
                    (when (fx>= q8-id 0)
                      (c-kont-model-set-kv-dtype model q8-id))))
                (let ((kv-dt-id (dtype-parse kv-dtype-req)))
                  (when (or (fx< kv-dt-id 0)
                            (not (fx= (c-kont-model-set-kv-dtype model kv-dt-id) 0)))
                    (c-kont-model-destroy model)
                    (c-kont-tok-destroy tok)
                    (error "Unsupported or incompatible KONTINUUM_KV_DTYPE for model" kv-dtype-req)))))
           (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (ssm-slot-bytes (c-kont-model-ssm-pool-slot-bytes model))
           (sizing (let-values (((ab ss mc)
                                 (resolve-serve-arena-sizing
                                   max-seq-len tpb max-batch max-mem-mb
                                   ssm-decoupled kv-bytes ssm-slot-bytes
                                   (bp "arena_blocks_env" #f) (bp "ssm_slots_env" #f)
                                   compute-budgeted-pool-caps)))
                     (vector ab ss mc)))
           (arena-blocks (vector-ref sizing 0))
           (ssm-slots (vector-ref sizing 1))
           (min-commit-mb (vector-ref sizing 2))
           (_ (when (and (fx> max-mem-mb 0) (> min-commit-mb max-mem-mb))
                (c-kont-model-destroy model)
                (c-kont-tok-destroy tok)
                (error "Fail-closed KONTINUUM_MAX_MEM_MB budget exceeded before arena creation"
                       min-commit-mb max-mem-mb arena-blocks kv-bytes ssm-slot-bytes)))
           (arena (emmu-arena-create arena-blocks kv-bytes))
           (_ (when (and (fx= ssm-decoupled 1) (fx> ssm-slots 0) (fx> ssm-slot-bytes 0))
                (unless (fx= (emmu-arena-attach-ssm-pool! arena ssm-slots ssm-slot-bytes) 0)
                  (emmu-arena-destroy! arena)
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Failed to attach decoupled SSM pool" ssm-slots ssm-slot-bytes))))
           (eff-gpu-batch (if is-hybrid-ssm?
                            gpu-batch
                            (fxmax gpu-batch (bp "spec_verify_rows" 384))))
           (engine (c-kont-engine-create backend-req model arena eff-gpu-batch max-seq-len))
           (rss-after-init-mb (quotient (host-process-rss-kb) 1024))
           (_ (when (and (fx> max-mem-mb 0) (> rss-after-init-mb max-mem-mb))
                (c-kont-engine-destroy engine)
                (emmu-arena-destroy! arena)
                (c-kont-model-destroy model)
                (c-kont-tok-destroy tok)
                (error "Fail-closed KONTINUUM_MAX_MEM_MB physical footprint budget exceeded"
                       rss-after-init-mb max-mem-mb)))
           (active-backend (c-kont-engine-backend-name engine))
           (linear-mode-canon (if (fx= det-flag 1) "audit" "fast"))
           (_ (when (and (string=? linear-mode-canon "fast")
                         (string=? active-backend "metal")
                         (or (fx= w-dtype 0) (fx= w-dtype 1)))
                (c-kont-linear-mps-register-external)))
           (linear-provider (c-kont-linear-active-provider-name active-backend linear-mode-canon w-dtype))
           (linear-0ulp? (fx= (c-kont-linear-active-is-0ulp active-backend linear-mode-canon w-dtype) 1))
           (wake-pair (if (fx= (c-kont-engine-supports-async-pipeline engine) 1)
                        (let-values (((idev ofd) (host-wake-pipe-open)))
                          (c-kont-engine-set-wake-fd engine ofd)
                          (cons idev ofd))
                        (cons #f -1)))
           (bctx (c-kont-batch-ctx-create model eff-gpu-batch max-seq-len))
           (bctx-pf (c-kont-batch-ctx-create model eff-gpu-batch max-seq-len))
           (radix (radix-create arena 256))
           (st (make-server-state
                 model-name model tok digit-tbl arena engine bctx bctx-pf radix
                 max-batch max-seq-len arena-blocks kv-bytes tpb prefill-chunk
                 (make-hash-table) (make-hash-table)
                 (create-fact-store)
                 (create-graph-kv-store)
                 #f
                 (make-completion-fifo-gate 'kont-q) #f '()
                 (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 linear-mode-canon linear-provider linear-0ulp? det-flag
                 '() '() (make-atomic-fxbox 0)
                 (car wake-pair) (cdr wake-pair) #f
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
           (_ (configure-memory-governor! max-mem-mb))
           (residency-bind
            (bootstrap-single-machine-residency!
              (c-kont-model-mmap-bytes model) (fxmax 128 min-commit-mb)
              (c-kont-model-n-layers model) (memory-governor-rolling-cold-layers) max-mem-mb
              (lambda (take-mib)
                (let* ((m1 (moe-strata-shed-and-evict! take-mib))
                       (ev-b (c-kont-engine-advise-cold-weights engine 2))
                       (m2 (if (> ev-b 0) (quotient ev-b 1024) 0)))
                  (fxmin take-mib (fx+ m1 m2))))))
           (_ (start-fanout-post-worker! st))
           (_ (configure-kv-dram-pool! st))
           (_ (let ((disk-dir (host-env-get "KONTINUUM_KV_DISK_DIR" #f))
                    (disk-mb  (env-int "KONTINUUM_KV_DISK_MAX_MB" 1024))
                    (disk-fs  (fx> (env-int "KONTINUUM_KV_DISK_FSYNC" 0) 0)))
                (when (and (string? disk-dir) (fx> (string-length disk-dir) 0))
                  (unless (configure-kv-disk-store! st disk-dir disk-mb disk-fs)
                    (error "Failed to initialize KONTINUUM_KV_DISK_DIR" disk-dir)))))
           (_ (set-server-gpu-batch-cap! eff-gpu-batch))
           (_ (install-server-runtime-profile! st))
           (_ (start-kv-prefetch-worker!))
           (_ (install-server-dag! st))
           (evo-engine (create-evolution-engine 16 4))
           (staged-info (stage-server-kernels! st evo-engine))
           (_ (install-pareto-kdt-governor! active-backend (fx= det-flag 1)))
           (_ (set-ascent-think-effect-dispatcher! try-perform!))
           (_ (install-ascent-think-coprocessor!))
           (decision-head (decision-head-load-dir model-dir))
           (dh-live-rt
            (let-values (((rt _ad _rsn) (admit-and-install-aux-decision-track!
                                          residency-bind model-dir decision-head dtype-req max-seq-len)))
              rt))
           (_ (ensure-default-dual-slot-pipeline!))
           (moe-lazy-hdl (attach-primary-moe-lazy-residency!
                           residency-bind model (memory-governor-rolling-cold-layers)))
           (_ (ensure-default-moe-strata!
                model (memory-governor-budget-mb)
                (single-machine-residency-binding-floor-gov residency-bind)
                moe-lazy-hdl))
           (_ (calibrate-hardware-wave-curve! st))
           (_ (unless (fx= (hw-b-ridge) 16)
                (hotswap-server-dag! st 'mixed (hw-b-ridge))))
           (_ (init-online-cut-solver! st))
           (ens-hdl (start-serve-ensemble-listener! st))
           (_ (start-server-cadence-evolution! st ens-hdl))
           (_ (reset-server-shutdown!))
           (_ (host-signal-install-handler! 'sigint (lambda () (request-server-shutdown! st))))
           (_ (host-signal-install-handler! 'sigterm (lambda () (request-server-shutdown! st))))
           (httpd (host-http-server-start!
                    mux: (make-http-router st evo-engine)
                    log: (make-quiet-http-log-sink)
                    listen: (list (string-append "inet4:" (host-default-loopback-address) ":" (number->string port-num)))
                    max-connections: 512
                    request-timeout-s: 30
                    response-timeout-s: 300)))
      (host-console-displayln
        (format-serve-ready-banner
          (hash ("port" port-num) ("model" model-name)
                ("backend" (c-kont-engine-backend-name engine)) ("device" (c-kont-engine-device-name engine))
                ("dtype" (dtype-name (c-kont-model-weight-dtype model))) ("kv_dtype" (dtype-name (c-kont-model-kv-dtype model)))
                ("plan_id" (c-kont-engine-active-plan-id engine)) ("plan_ops" (c-kont-engine-active-plan-op-count engine))
                ("dag_hex" (number->string (c-kont-engine-active-dag-digest engine) 16))
                ("staged_promoted" (or (hash-get staged-info "promoted") 0)) ("pso_gen" (c-kont-metal-pso-generation))
                ("rss_mb" (quotient (host-process-rss-kb) 1024))
                ("mmap_res_mb" (quotient (c-kont-engine-mmap-resident-kb engine) 1024))
                ("mmap_total_mb" (quotient (c-kont-model-mmap-bytes model) (* 1024 1024)))
                ("max_mem_mb" max-mem-mb) ("self_spec" (self-spec-mode)) ("preset" (hash-get boot-plan "preset"))
                ("floor_admitted" (single-machine-residency-binding-primary-admitted? residency-bind))
                ("load_ms" (inexact->exact (round (* (- (now-s) t0) 1000.0))))
                ("decoupled_ssm"
                 (and (fx= (c-kont-model-ssm-decoupled model) 1)
                      (string-append (cond ((fx= (c-kont-model-ssm-state-mode model) 2) "q8_0")
                                           ((fx= (c-kont-model-ssm-state-mode model) 1) "f16") (else "f32"))
                                     "x" (number->string (emmu-arena-ssm-capacity arena)))))
                ("decision_head"
                 (and (decision-head? decision-head)
                      (string-append (if (decision-head-runtime? dh-live-rt) "mounted"
                                       (symbol->string (single-machine-residency-binding-aux-reason residency-bind)))
                                     " (mode=" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)) ")")))
                ("ensemble"
                 (and (serve-ensemble-handle? ens-hdl)
                      (string-append (serve-ensemble-handle-did ens-hdl) " @ " (serve-ensemble-handle-listen-addr ens-hdl)))))))
      (host-console-flush-stdout!)
      (scheduler-loop! st)
      ;; Graceful SIGINT/SIGTERM drain: stop HTTP & Ensemble BEFORE arena teardown.
      (for-each (lambda (f) (f))
                (list (lambda () (%serve-shutdown-step! (lambda () (host-http-server-stop! httpd))))
                      (lambda () (%serve-shutdown-step! (lambda () (destroy-http-jepa-cluster-session-arenas! default-http-jepa-cluster-session-registry))))
                      (lambda () (stop-serve-ensemble-listener! ens-hdl))
                      shutdown-server-cadence-evolution!
                      (lambda () (shutdown-default-moe-strata! model))
                      shutdown-default-dual-slot-pipeline! shutdown-ascent-think-coprocessor!
                      shutdown-decision-head-runtime!
                      (lambda () (shutdown-single-machine-residency! residency-bind))
                      shutdown-pareto-kdt-governor! shutdown-spec-actor-pool! actor-exec-shutdown!
                      (lambda () (sweep-expired-sessions! st #t))
                      (lambda () (c-kont-engine-reclaim-idle-gpu-mem engine))
                      (lambda () (emmu-arena-dram-trim-pool! arena))
                      shutdown-kv-disk-store! clear-lineage-pool!))
      (let ((live-hbm (emmu-arena-live-blocks arena))
            (live-ssm (emmu-arena-ssm-live-slots arena))
            (live-dram (emmu-arena-dram-live-blocks arena)))
        (host-console-displayln "  SHUTDOWN_OK live_cow_slabs=" live-hbm " ssm_live_slots=" live-ssm " dram_live_slabs=" live-dram)
        (host-console-flush-stdout!)
        (c-kont-engine-set-wake-fd engine -1)
        (when (car wake-pair) (%serve-shutdown-step! (lambda () (host-wake-pipe-close! (car wake-pair)))))
        (radix-destroy! radix) (c-kont-batch-ctx-destroy bctx-pf) (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy engine) (emmu-arena-destroy! arena)
        (c-kont-model-destroy model) (c-kont-tok-destroy tok)
        (when (or (fx> live-hbm 0) (fx> live-ssm 0) (fx> live-dram 0)) (host-process-exit! 2)))
      (void)))))
