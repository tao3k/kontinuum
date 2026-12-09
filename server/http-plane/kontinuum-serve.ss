;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum True-SMP OpenAI HTTP/1.1 + SSE + C4 Graph-KV Inference Server:
;;; continuous batching, 0-ULP chunked prefill, hierarchical C4 Prefix-Tree
;;; COW sharing, opaque 4-tuple KV scope isolation, Graph-Guided 0-ULP
;;; speculative COW verify, Vyukov SMP post-step pipeline, and SRFI-226
;;; verified plan rollback.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        (only-in :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
                 probe-model-format-kind resolve-linear-det-flag)
        :std/sync/atomic
        :std/os/device
        :std/os/fcntl
        :std/os/pipe
        :std/os/signal
        :std/os/signal-handler
        :std/net/http/server
        :std/time/timeout
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/sampler-config
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/kv-tiering-plane/kv-disk-store
        :tao3k/kontinuum/server/kv-tiering-plane/graph-kv-serve
        :tao3k/kontinuum/server/http-plane/agent-context-shield
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/kv-tiering-plane/kv-tiering
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/speculative-plane/self-spec
        :tao3k/kontinuum/server/scheduler-plane/mode-selector
        :tao3k/kontinuum/server/scheduler-plane/hw-calibration
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools
        :tao3k/kontinuum/server/epistemic-plane/multi-choice
        :tao3k/kontinuum/server/scheduler-plane/causal-dispatch
        :tao3k/kontinuum/server/scheduler-plane/online-cut-policy
        :tao3k/kontinuum/server/scheduler-plane/runtime-profile
        :tao3k/kontinuum/server/epistemic-plane/dag-compiler
        :tao3k/kontinuum/server/compute-plane/kernel-staging
        :tao3k/kontinuum/server/scheduler-plane/dual-slot-pipeline
        :tao3k/kontinuum/server/scheduler-plane/pareto-kdt-governor
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/kv-tiering-plane/moe-strata-cache
        :tao3k/kontinuum/server/speculative-plane/external-draft
        :tao3k/kontinuum/server/continuation-plane/continuation-vm
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/http-plane/turn-span-compiler
        :tao3k/kontinuum/server/http-plane/decision-head-adapter
        :tao3k/kontinuum/server/http-plane/single-machine-residency-bootstrap
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/compute-plane/worker-executor
        :tao3k/kontinuum/server/compute-plane/worker-pool
        :tao3k/kontinuum/server/scheduler-plane/cadence-evolution-bootstrap
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/runtime/evolution/metal-eval-bridge
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/reasoning/temporal-causality/objects)
(export main)

(def (gkv-receipt-opt? x)
  => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

(def (submit-and-serve! (st : server-state)
                        (resp : ResponseHandler)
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
                        (on-complete-fn #f))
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
                                   stop-seqs sampling priority-boost scope)))
        (enqueue-request! s req)
        (if stream?
          (serve-sse-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec include-usage? stop-seqs on-complete-fn)
          (serve-sync-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec on-complete-fn))))))

(def (make-http-router (st : server-state) (evo-engine : evolution-engine))
  => ServerMux
  (using (s st :- server-state)
    (def ev-store (make-live-evidence-store))
    (def causal-bypass-hits (make-atomic-fxbox 0))
    ;; REQ-EZPR-5 Boot Barrier: hydrate durable epistemic slab & open short-circuit plane.
    (let ((pb (default-post-bandwidth-live-bridge)))
      (unless (post-bandwidth-serving-online? pb)
        (post-bandwidth-boot-serving-plane! pb 1))
      (post-bandwidth-sync-dynamic-config! pb))
    (def (handle-health (_req : Request) (resp : ResponseHandler))
      => :void
      (let ((ep (evolution-engine-epoch-snapshot evo-engine)))
        (write-json-response! resp OK
          (build-health-payload s ep
            (evidence-store-count ev-store)
            (atomic-fxbox-ref causal-bypass-hits (memory-order acquire))))))

    (def (handle-models (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK (build-models-payload s)))

    (def (handle-metrics (_req : Request) (resp : ResponseHandler))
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

    ;; Sole Canonical Client Entrypoint (`POST /v1/chat/completions` & `POST /v1/completions`):
    ;; serves OpenAI generation, bi-temporal `fact_updates`, C4 `context_graph`
    ;; KV compilation, opaque `kv_scope` isolation, and `causal_context` Tier-0
    ;; Zero-Thinking Bypass behind a fail-closed typed contract.
    (def (handle-generate (is-chat? : :boolean))
      => :procedure
      (lambda ((req : Request) (resp : ResponseHandler))
        (cond
         ((server-shutting-down?)
          (write-openai-error! resp Service-Unavailable
            "Server is shutting down and draining active requests"
            "server_error"
            "server_shutting_down"))
         ((not (memory-governor-admit-allowed?))
          (memory-governor-record-reject!)
          (write-openai-error! resp Service-Unavailable
            "Unified memory budget critically saturated; failing closed to prevent OOM/Jetsam"
            "server_error"
            "memory_budget_exceeded"
            #f
            `(("budget_mb" . ,(memory-governor-budget-mb))
              ("pressure_level" . ,(memory-governor-pressure-level)))))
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
                                            (post-bandwidth-sync-dynamic-config! (default-post-bandwidth-live-bridge)))
                                          n))
                         (live-prod-key (epoch->producer-key ep (dtype-name (c-kont-model-kv-dtype s.model))))
                         (scope (parse-kv-scope obj live-prod-key))
                         (fact-updates-raw (json-get obj "fact_updates"))
                         (applied-facts (if (list? fact-updates-raw) (apply-fact-updates! fact-updates-raw) '()))
                         (ctx-graph (json-get obj "context_graph"))
                         (msgs (json-get obj "messages"))
                         (raw-prompt (json-get obj "prompt"))
                         (mt-raw (or (json-get obj "max_completion_tokens") (json-get obj "max_tokens")))
                         (et-raw (json-get obj "enable_thinking"))
                         (enable-thinking? (if (boolean? et-raw) et-raw (active-serve-enable-thinking? #t)))
                         (max-toks (if (and (real? mt-raw) (finite? mt-raw) (> mt-raw 0))
                                     (fxmin 65536 (inexact->exact (floor mt-raw)))
                                     (if enable-thinking?
                                       (fx+ (active-serve-thinking-max-tokens 256)
                                            (active-serve-answer-max-tokens 128))
                                       (active-serve-default-max-tokens 32))))
                         (n-raw (json-get obj "n"))
                         (n-choices (if (and (integer? n-raw) (exact? n-raw) (> n-raw 1)) n-raw 1))
                         (stream? (eq? (json-get obj "stream") #t))
                         (stream-opts (json-get obj "stream_options"))
                         (include-usage? (and (hash-table? stream-opts) (eq? (json-get stream-opts "include_usage") #t)))
                         (stop-seqs (parse-stop-sequences obj))
                         (sampling (parse-sampling-params obj (now-ms)))
                         (prio-raw (json-get obj "priority"))
                         (prio-boost (cond ((and (string? prio-raw) (string=? prio-raw "high")) 1)
                                           ((and (string? prio-raw) (string=? prio-raw "low")) -1)
                                           ((fixnum? prio-raw) (fxmax -2 (fxmin 2 prio-raw)))
                                           (else 0)))
                         (ban-raw (json-get obj "ban_substr")) (ban-substr (and (string? ban-raw) ban-raw))
                         (sid-raw (json-get obj "session_id")) (session-id (and (string? sid-raw) sid-raw))
                         (ttl-raw (json-get obj "tool_ttl_ms"))
                         (tool-ttl-ms (and (real? ttl-raw) (> ttl-raw 0) (inexact->exact (floor ttl-raw))))
                         (to-raw (json-get obj "timeout_ms")) (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw))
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
                                  (let ((sup "<think>\n\n</think>\n\n"))
                                    (if (and enable-thinking?
                                             (string-suffix? sup raw-base-prompt))
                                      (string-append
                                        (substring raw-base-prompt 0
                                                   (fx- (string-length raw-base-prompt) (string-length sup)))
                                        "<think>\n")
                                      raw-base-prompt)))
                                 (_at-attached
                                  (when enable-thinking?
                                    (attach-req-ascent-think-stream!
                                      req-id
                                      (make-ascent-think-spec '() '() '() '())
                                      (fx= s.deterministic-gemm 1))))
                                 (dfa-handed-off? #f))
                            (with-catch
                              (lambda (e)
                                (when enable-thinking? (detach-req-ascent-think-stream! req-id))
                                (unless dfa-handed-off? (destroy-owned-dfa! cdfa dfa-owned?))
                                (write-openai-error! resp Bad-Request
                                  (call-with-output-string (lambda (p) (display-exception e p)))
                                  "invalid_request_error"
                                  "canonical_entrypoint_compile_error"))
                              (lambda ()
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
                                      (when enable-thinking? (detach-req-ascent-think-stream! req-id))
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
                                      (let-values (((span-served? _span-plan _span-sig)
                                                    (try-serve-openai-span-fast-path!
                                                      resp is-chat? stream? req-id s.model-name
                                                      prompt-str contract-dig
                                                      (sampling-params-temperature sampling)
                                                      n-choices contaminated? enable-thinking?
                                                      eff-obj (fx= (c-kont-model-state-kind s.model) 2)
                                                      cdfa s.tok (c-kont-model-vocab-size s.model))))
                                        (if span-served?
                                          (begin
                                            (when enable-thinking? (detach-req-ascent-think-stream! req-id))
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
                                                (make-epistemic-l2-distill-callback
                                                  prompt-str contract-dig
                                                  (sampling-params-temperature sampling)
                                                  n-choices contaminated? eff-obj)))))))))))))))))))))))))

    (new-static-mux
      path: (assert-admitted-server-route! "/health") (new-closure-handler handle-health)
      path: (assert-admitted-server-route! "/v1/models") (new-closure-handler handle-models)
      path: (assert-admitted-server-route! "/metrics") (new-closure-handler handle-metrics)
      path: (assert-admitted-server-route! "/v1/chat/completions") (new-closure-handler (handle-generate #t))
      path: (assert-admitted-server-route! "/v1/completions") (new-closure-handler (handle-generate #f)))))

(def (main . _args)
  (let* ((port-num (env-int "KONTINUUM_PORT" 8080))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen4-35B-A3B"))
         (backend-req (or (getenv "KONTINUUM_BACKEND" #f) "auto"))
         (linear-mode-req (or (getenv "KONTINUUM_LINEAR_MODE" #f) "audit"))
         (format-req (or (getenv "KONTINUUM_FORMAT" #f) "auto"))
         (dtype-req (or (getenv "KONTINUUM_DTYPE" #f) "q4_0"))
         (kv-dtype-req (or (getenv "KONTINUUM_KV_DTYPE" #f) "auto"))
         (weight-mem-req (or (getenv "KONTINUUM_WEIGHT_MEM" #f) "auto"))
         (ssm-decoupled-req (or (getenv "KONTINUUM_SSM_DECOUPLED" #f) "auto"))
         (ssm-state-req (or (getenv "KONTINUUM_SSM_STATE" #f) "auto"))
         (ssm-slots-env (getenv "KONTINUUM_SSM_SLOTS" #f))
         (max-seq-len (env-int "KONTINUUM_MAX_SEQ_LEN" 4096))
         (max-batch (env-int "KONTINUUM_MAX_BATCH" 16))
         (tpb-env (getenv "KONTINUUM_TOKENS_PER_BLOCK" #f))
         (tpb (if (and tpb-env (fx> (string-length tpb-env) 0))
                (env-int "KONTINUUM_TOKENS_PER_BLOCK" 16)
                (if (or (string=? dtype-req "ptq1_0") (string=? dtype-req "bonsai")) 64 16)))
         (arena-blocks-env (getenv "KONTINUUM_ARENA_BLOCKS" #f))
         (max-mem-mb (env-int "KONTINUUM_MAX_MEM_MB" 0))
         (loop-overlay (getenv "KONTINUUM_LOOP_OVERLAY" #f))
         (loop-core-start (env-int "KONTINUUM_LOOP_CORE_START" 24))
         (loop-core-end (env-int "KONTINUUM_LOOP_CORE_END" 40))
         (loop-max-passes (env-int "KONTINUUM_LOOP_MAX_PASSES" 3))
         (loop-passes (env-int "KONTINUUM_LOOP_PASSES" 3))
         (loop-coda-layers (env-int "KONTINUUM_LOOP_CODA_LAYERS" 12))
         (loop-lora-alpha (let* ((s (getenv "KONTINUUM_LOOP_LORA_ALPHA" #f))
                                 (n (and s (string->number s))))
                            (if (real? n) (exact->inexact n) 32.0)))
         (loop-omega (let* ((s (getenv "KONTINUUM_LOOP_OMEGA" #f))
                            (n (and s (string->number s))))
                       (if (real? n) (exact->inexact n) 0.5)))
         (draft-model-dir (getenv "KONTINUUM_DRAFT_MODEL_DIR" #f))
         (has-draft-dir? (and (string? draft-model-dir) (fx> (string-length draft-model-dir) 0)))
         (draft-format (or (getenv "KONTINUUM_DRAFT_FORMAT" #f) "auto"))
         (draft-dtype (or (getenv "KONTINUUM_DRAFT_DTYPE" #f) "auto"))
         (draft-k (fxmax 1 (fxmin 4 (env-int "KONTINUUM_DRAFT_K" 1))))
         (draft-arena-blks (fxmax 32 (env-int "KONTINUUM_DRAFT_ARENA_BLOCKS" 256)))
         (self-spec-env (getenv "KONTINUUM_SELF_SPEC" #f))
         (self-spec-req (cond
                          ((and self-spec-env (not (string=? self-spec-env "auto"))) self-spec-env)
                          (has-draft-dir? "tree")
                          (else "off")))
         (dd-margin (let* ((s (getenv "KONTINUUM_DYNAMIC_DEPTH_MARGIN" #f))
                           (n (and s (string->number s))))
                      (if (real? n) (exact->inexact n) 1.5)))
         (dd-prob (let* ((s (getenv "KONTINUUM_DYNAMIC_DEPTH_PROB" #f))
                         (n (and s (string->number s))))
                    (if (real? n) (exact->inexact n) 0.70)))
         (self-spec-win (env-int "KONTINUUM_SELF_SPEC_WINDOW"
                                 (cond
                                   ((and has-draft-dir? (string=? self-spec-req "tree")) 5)
                                   ((or (string=? self-spec-req "looped")
                                        (string=? self-spec-req "tree")) 4)
                                   (else 1))))
         (prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK" 64))
         (pf-chunk-mode (or (getenv "KONTINUUM_PREFILL_CHUNK_MODE" #f) "adaptive"))
         (pf-chunk-max (if (string=? pf-chunk-mode "fixed")
                         prefill-chunk
                         (fxmax prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK_MAX" 256))))
         (gpu-batch (fxmax max-batch pf-chunk-max))
         (tok-path (or (getenv "KONTINUUM_TOKENIZER_PATH" #f)
                       (if (= (probe-model-format-kind model-dir) 2)
                         model-dir
                         (string-append model-dir "/tokenizer.json")))))
    (unless (= (c-kont-backend-available backend-req) 1)
      (error "Requested inference backend unavailable" backend-req))
    (displayln "=== Kontinuum True-SMP Inference Server ===")
    (displayln "  Loading (format=" format-req " dtype=" dtype-req " backend=" backend-req
               ") from " model-dir
               " | max_batch=" max-batch " prefill_chunk=" prefill-chunk " max_seq=" max-seq-len
               " tpb=" tpb
               (if (and (string? loop-overlay) (fx> (string-length loop-overlay) 0))
                 (string-append " | loop_overlay=" loop-overlay " T=" (number->string loop-passes)
                                " omega=" (number->string loop-omega))
                 ""))
    (force-output)
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (_ (unless tok
                (error "Failed to load tokenizer (for weight-only GGUF set KONTINUUM_TOKENIZER_PATH)" tok-path)))
           (model (c-kont-model-load model-dir format-req dtype-req tpb))
           (_ (unless model
                (error "Failed to load model" model-dir format-req dtype-req)))
           (_ (when (and (string? loop-overlay) (fx> (string-length loop-overlay) 0))
                (unless (fx= (c-kont-model-load-looped-adapter
                               model loop-overlay loop-core-start loop-core-end
                               loop-max-passes loop-passes loop-lora-alpha
                               loop-coda-layers loop-omega) 1)
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Failed to attach KONTINUUM_LOOP_OVERLAY" loop-overlay))))
           (_ (cond
               ((or (string=? self-spec-req "off") (string=? self-spec-req "auto"))
                (configure-self-spec! "off" dd-margin dd-prob self-spec-win 1))
               ((or (string=? self-spec-req "looped")
                    (string=? self-spec-req "dynamic")
                    (string=? self-spec-req "tree"))
                (when (and (not (string=? self-spec-req "tree"))
                           (not (fx> (c-kont-model-loop-max-passes model) 1)))
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Fail-closed KONTINUUM_SELF_SPEC requires KONTINUUM_LOOP_OVERLAY with max_passes > 1"
                         self-spec-req))
                (configure-self-spec! self-spec-req dd-margin dd-prob self-spec-win
                                      (c-kont-model-loop-passes model)))
               (else
                (c-kont-model-destroy model)
                (c-kont-tok-destroy tok)
                (error "Unknown KONTINUUM_SELF_SPEC mode (expected off|looped|dynamic|tree)"
                       self-spec-req))))
           (model-name (resolve-model-identity model))
           (w-dtype (c-kont-model-weight-dtype model))
           (backend-canon (if (string=? backend-req "auto")
                            (cond ((= (c-kont-backend-available "metal") 1) "metal")
                                  ((= (c-kont-backend-available "cuda") 1) "cuda")
                                  (else "cpu"))
                            backend-req))
           (det-flag (resolve-linear-det-flag backend-canon linear-mode-req w-dtype))
           (_ (when (fx< det-flag 0)
                (c-kont-model-destroy model)
                (c-kont-tok-destroy tok)
                (error "Fail-closed KONTINUUM_LINEAR_MODE custody violation"
                       linear-mode-req backend-canon (dtype-name w-dtype))))
           ;; Wave B1: Zero-copy single-buffer mmap Metal weight views (default on >= 2 GiB mmap models).
           (mmap-bytes (c-kont-model-mmap-bytes model))
           (wmem-mode (cond ((string=? weight-mem-req "mmap") 1)
                            ((string=? weight-mem-req "q2t") 2)
                            ((or (string=? weight-mem-req "q2t-mmap")
                                 (string=? weight-mem-req "q2t_mmap")) 3)
                            ((and (string=? weight-mem-req "auto")
                                  (> mmap-bytes 0)
                                  (or (fx= w-dtype 11) (>= mmap-bytes 2147483648)))
                             1)
                            (else 0)))
           (_ (when (fx> wmem-mode 0)
                (unless (fx= (c-kont-model-set-weight-mem-mode model wmem-mode) 0)
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Unsupported KONTINUUM_WEIGHT_MEM for model" weight-mem-req))))
           ;; Wave B1: Decoupled O(1) COW Hybrid-SSM State Pool (F32 / F16 / Split-SoA Q8_0).
           (is-hybrid-ssm? (fx= (c-kont-model-state-kind model) 2))
           (ssm-decoupled
            (if (not is-hybrid-ssm?)
              0
              (cond ((string=? ssm-decoupled-req "1") 1)
                    ((string=? ssm-decoupled-req "0") 0)
                    ((>= (c-kont-model-ssm-snapshot-bytes model) 1048576) 1)
                    (else 0))))
           (ssm-state-mode
            (if (not is-hybrid-ssm?)
              0
              (cond ((string=? ssm-state-req "f32") 0)
                    ((string=? ssm-state-req "f16") 1)
                    ((or (string=? ssm-state-req "q8") (string=? ssm-state-req "q8_0")) 2)
                    ((fx= det-flag 1) 0)
                    ((and (fx= ssm-decoupled 1) (fx= (c-kont-model-ssm-head-k-dim model) 128)) 2)
                    ((fx= ssm-decoupled 1) 1)
                    (else 0))))
           (_ (when (and is-hybrid-ssm? (fx= det-flag 1) (fx> ssm-state-mode 0))
                (c-kont-model-destroy model)
                (c-kont-tok-destroy tok)
                (error "Fail-closed KONTINUUM_SSM_STATE shrunk F16/Q8_0 slab disallowed in Audit0ULP mode"
                       ssm-state-req)))
           (_ (when is-hybrid-ssm?
                (unless (fx= (c-kont-model-set-ssm-pool-config model ssm-state-mode ssm-decoupled) 0)
                  (c-kont-model-destroy model)
                  (c-kont-tok-destroy tok)
                  (error "Unsupported KONTINUUM_SSM_STATE / KONTINUUM_SSM_DECOUPLED for model"
                         ssm-state-req ssm-decoupled))))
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
           ;; Declarative fail-closed physical memory budget governance:
           ;; demand-paged virtual arena + prefix-bound decoupled SSM pool.
           (min-ctx-blks (fxmax 16 (fx+ (fxquotient (fx+ max-seq-len tpb -1) tpb) 8)))
           (arena-blocks-raw (if (and arena-blocks-env (fx> (string-length arena-blocks-env) 0))
                               (env-int "KONTINUUM_ARENA_BLOCKS" 1024)
                               (if (fx= ssm-decoupled 1)
                                 (fxmin 1024 (fxmax min-ctx-blks (quotient (* 512 1024 1024) (fxmax 1 kv-bytes))))
                                 (fxmin 1024 (fxmax 8 (quotient (* 2048 1024 1024) (fxmax 1 kv-bytes)))))))
           (ssm-slots-raw (if (fx= ssm-decoupled 1)
                            (if (and ssm-slots-env (fx> (string-length ssm-slots-env) 0))
                              (env-int "KONTINUUM_SSM_SLOTS" 12)
                              (fxmax 8 (fxmin 32 (fx* max-batch 2))))
                            0))
           ;; When `KONTINUUM_MAX_MEM_MB` is set (e.g. 4096--5120 MB for 27B 4G--5G deployment)
           ;; and the caller did not explicitly pin pool capacities, auto-cap dynamic KV+SSM pools.
           (caps-pair (let-values (((ca cs) (compute-budgeted-pool-caps
                                              max-mem-mb ssm-decoupled kv-bytes ssm-slot-bytes
                                              arena-blocks-raw ssm-slots-raw min-ctx-blks)))
                        (cons (if (and arena-blocks-env (fx> (string-length arena-blocks-env) 0))
                                arena-blocks-raw ca)
                              (if (and ssm-slots-env (fx> (string-length ssm-slots-env) 0))
                                ssm-slots-raw cs))))
           (arena-blocks (car caps-pair))
           (ssm-slots (cdr caps-pair))
           (min-commit-mb (if (fx= ssm-decoupled 1)
                            (quotient (+ (* (fxmin arena-blocks 8) kv-bytes) ssm-slot-bytes) (* 1024 1024))
                            (quotient (* arena-blocks kv-bytes) (* 1024 1024))))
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
                            (fxmax gpu-batch (env-int "KONTINUUM_SPEC_VERIFY_ROWS" 384))))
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
                        (let-values (((idev ofd) (pipe 'in)))
                          (fcntl-setfl! ofd O_NONBLOCK)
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
                 (make-live-fact-store)
                 (create-graph-kv-store)
                 #f
                 (make-mutex 'kont-q) (make-condition-variable 'kont-q) '()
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
                (let* ((m1 (moe-strata-live-shed-and-evict! take-mib))
                       (ev-b (c-kont-engine-advise-cold-weights engine 2))
                       (m2 (if (> ev-b 0) (quotient ev-b 1024) 0)))
                  (fxmin take-mib (fx+ m1 m2))))))
           (_ (start-smp-post-worker! st))
           (_ (configure-kv-dram-pool! st))
           (_ (let ((disk-dir (getenv "KONTINUUM_KV_DISK_DIR" #f))
                    (disk-mb  (env-int "KONTINUUM_KV_DISK_MAX_MB" 1024))
                    (disk-fs  (fx> (env-int "KONTINUUM_KV_DISK_FSYNC" 0) 0)))
                (when (and (string? disk-dir) (fx> (string-length disk-dir) 0))
                  (unless (configure-kv-disk-store! st disk-dir disk-mb disk-fs)
                    (error "Failed to initialize KONTINUUM_KV_DISK_DIR" disk-dir)))))
           (_ (set-server-gpu-batch-cap! eff-gpu-batch))
           (_ (install-server-runtime-profile! st))
           (_ (start-kv-prefetch-worker!))
           (_ (install-server-dag! st))
           (evo-engine (make-live-evolution-engine 16 4))
           (staged-info (stage-server-kernels! st evo-engine))
           (_ (install-live-pareto-kdt-governor! active-backend (fx= det-flag 1)))
           (_ (set-ascent-think-effect-dispatcher! try-perform!))
           (_ (install-live-ascent-think-coprocessor!))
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
           (_ (when has-draft-dir?
                (let-values (((d-ok? d-rsn) (admit-external-draft-track! residency-bind (:- draft-model-dir :string) draft-dtype max-seq-len)))
                  (unless (and d-ok?
                               (attach-external-draft-model!
                                 (:- draft-model-dir :string) draft-format draft-dtype active-backend tpb
                                 (c-kont-model-vocab-size model) (c-kont-tok-eos-id tok)
                                 draft-arena-blks max-seq-len (fxmax 64 prefill-chunk) draft-k det-flag))
                    (for-each (lambda (f) (f))
                              (list (lambda () (shutdown-single-machine-residency! residency-bind))
                                    (lambda () (shutdown-default-moe-strata! model))
                                    shutdown-default-dual-slot-pipeline! shutdown-live-ascent-think-coprocessor!
                                    shutdown-live-server-cadence-evolution! shutdown-live-pareto-kdt-governor!))
                    (error "Fail-closed KONTINUUM_DRAFT_MODEL_DIR rejected (residency guard or vocab/EOS incompatible)"
                           draft-model-dir d-rsn)))))
           (_ (calibrate-hardware-wave-curve! st))
           (_ (unless (fx= (hw-b-ridge) 16)
                (hotswap-server-dag! st 'mixed (hw-b-ridge))))
           (_ (init-online-cut-solver! st))
           (ens-hdl (start-serve-ensemble-listener! st))
           (_ (start-live-server-cadence-evolution! st ens-hdl))
           (httpd (new-http-server
                    (ServerConfig
                      mux: (make-http-router st evo-engine)
                      log: (make-quiet-http-log-sink)
                      listen: (list (string-append "inet4:127.0.0.1:" (number->string port-num)))
                      max-connections: 512
                      request-timeout: (IOTimeout 30)
                      response-timeout: (IOTimeout 300)))))
      (reset-server-shutdown!)
      (add-signal-handler! SIGINT (lambda () (request-server-shutdown! st)))
      (add-signal-handler! SIGTERM (lambda () (request-server-shutdown! st)))
      (Server-start! httpd)
      (displayln "  READY on http://127.0.0.1:" port-num " (Gerbil :std/net/http/server + v0.19 Typed MOP)"
                 " | Model: " model-name " | Backend: " (c-kont-engine-backend-name engine)
                 " | Device: " (c-kont-engine-device-name engine) " | Dtype: " (dtype-name (c-kont-model-weight-dtype model))
                 " | KV: " (dtype-name (c-kont-model-kv-dtype model))
                 " | Plan: " (c-kont-engine-active-plan-id engine) " (" (c-kont-engine-active-plan-op-count engine) " ops)"
                 " | DAG: " (number->string (c-kont-engine-active-dag-digest engine) 16)
                 (if (fx> (or (hash-get staged-info "promoted") 0) 0)
                   (string-append " | StagedMSL: " (number->string (hash-get staged-info "promoted"))
                                  " (pso_gen=" (number->string (c-kont-metal-pso-generation)) ")") "")
                 " | Footprint: " (quotient (host-process-rss-kb) 1024) " MB"
                 " | MmapRes: " (quotient (c-kont-engine-mmap-resident-kb engine) 1024) "/"
                 (quotient (c-kont-model-mmap-bytes model) (* 1024 1024)) " MB"
                 (if (fx> max-mem-mb 0) (string-append " | MemGov: " (number->string max-mem-mb) " MB") "")
                 " | FloorGuard: " (if (single-machine-residency-binding-primary-admitted? residency-bind) "active" "denied")
                 (if (fx= (c-kont-model-ssm-decoupled model) 1)
                   (string-append " | DecoupledSSM: "
                                  (cond ((fx= (c-kont-model-ssm-state-mode model) 2) "q8_0")
                                        ((fx= (c-kont-model-ssm-state-mode model) 1) "f16") (else "f32"))
                                  "x" (number->string (emmu-arena-ssm-capacity arena))) "")
                 (if (not (string=? (self-spec-mode) "off")) (string-append " | SelfSpec: " (self-spec-mode)) "")
                 (if (decision-head? decision-head)
                   (string-append " | DecisionHead: "
                                  (if (live-decision-head-runtime? dh-live-rt) "mounted"
                                      (symbol->string (single-machine-residency-binding-aux-reason residency-bind)))
                                  " (mode=" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)) ")") "")
                 " | Loaded in " (inexact->exact (round (* (- (now-s) t0) 1000.0))) " ms"
                 (if (serve-ensemble-handle? ens-hdl)
                   (string-append " | Ensemble: " (serve-ensemble-handle-did ens-hdl) " @ " (serve-ensemble-handle-listen-addr ens-hdl)) ""))
      (force-output)
      (scheduler-loop! st)
      ;; Graceful SIGINT/SIGTERM drain completed: stop HTTP listener, close Ensemble
      ;; actor host BEFORE arena teardown (`ProductionServeEnsembleDualPlane.lean`),
      ;; flush all pinned HBM/DRAM sessions & spines, verify live_cow_slabs == 0.
      (with-catch void (lambda () (Server-stop! httpd)))
      (stop-serve-ensemble-listener! ens-hdl)
      (shutdown-live-server-cadence-evolution!)
      (shutdown-external-draft!)
      (shutdown-default-moe-strata! model)
      (shutdown-default-dual-slot-pipeline!)
      (shutdown-live-ascent-think-coprocessor!)
      (shutdown-live-decision-head-runtime!)
      (shutdown-single-machine-residency! residency-bind)
      (shutdown-live-pareto-kdt-governor!)
      (shutdown-spec-actor-pool!)
      (smp-exec-shutdown!)
      (sweep-expired-sessions! st #t)
      (c-kont-engine-reclaim-idle-gpu-mem engine)
      (emmu-arena-dram-trim-pool! arena)
      (shutdown-kv-disk-store!)
      (clear-lineage-pool!)
      (let ((live-hbm (emmu-arena-live-blocks arena))
            (live-ssm (emmu-arena-ssm-live-slots arena))
            (live-dram (emmu-arena-dram-live-blocks arena)))
        (displayln "  SHUTDOWN_OK live_cow_slabs=" live-hbm
                   " ssm_live_slots=" live-ssm
                   " dram_live_slabs=" live-dram)
        (force-output)
        (c-kont-engine-set-wake-fd engine -1)
        (when (car wake-pair)
          (with-catch void (lambda () (device-close (car wake-pair)))))
        (radix-destroy! radix)
        (c-kont-batch-ctx-destroy bctx-pf)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy engine)
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy model)
        (c-kont-tok-destroy tok)
        (when (or (fx> live-hbm 0) (fx> live-ssm 0) (fx> live-dram 0))
          (exit 2)))
      (void))))
