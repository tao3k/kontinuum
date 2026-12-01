;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum True-SMP OpenAI HTTP/1.1 + SSE + C4 Graph-KV Inference Server
;;; (ADR-0005..0008): continuous batching, 0-ULP chunked prefill, hierarchical
;;; C4 Prefix-Tree COW sharing, Graph-Guided 0-ULP speculative COW verify,
;;; P4 Vyukov SMP post-step pipeline, and SRFI-226 verified plan rollback.

(import :std/sync/atomic
        :std/os/signal
        :std/os/signal-handler
        :std/net/http/server
        :std/time/timeout
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/plan-repair
        :tao3k/kontinuum/server/control-envelope
        :tao3k/kontinuum/server/trust-governance
        :tao3k/kontinuum/server/marlin-dispatch
        :tao3k/kontinuum/server/evolution-dispatch
        :tao3k/kontinuum/server/graph-frontier
        :tao3k/kontinuum/server/convergent-trunk
        :tao3k/kontinuum/server/fleet-orchestrator
        :tao3k/kontinuum/server/security-gates
        :tao3k/kontinuum/server/context-assembly
        :tao3k/kontinuum/server/graph-kv-serve
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/kv-tiering
        :tao3k/kontinuum/server/spec-pipeline
        :tao3k/kontinuum/server/mode-selector
        :tao3k/kontinuum/server/dfa-tools
        :tao3k/kontinuum/server/causal-dispatch
        :tao3k/kontinuum/server/online-cut-policy
        :tao3k/kontinuum/server/metrics-routes
        :tao3k/kontinuum/server/scheduler-core
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/runtime/evidence/store
        :tao3k/kontinuum/runtime/evolution/engine)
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
                        (gov-in #f)
                        (marlin-ctx #f)
                        (ctrl-env #f))
  => :void
  (using (s st :- server-state)
    (let* ((gov (if (kv-isolation-context? gov-in)
                  gov-in
                  (default-kv-isolation-context producer-key)))
           (scope-key (kv-isolation-context-composite-scope-key gov)))
      (unless disable-sharing?
        (let ((sh (and c4-receipt (json-get c4-receipt "spine_hash"))))
          (kv-tiering-hint-prefetch! s session-id (and (integer? sh) sh) scope-key)))
      (let-values (((req plen)
                    (build-gen-req s req-id prompt-str max-toks stream? ban-substr session-id
                                   tool-ttl-ms timeout-ms contract c4-receipt producer-key
                                   spec-w spec-b ad-cut verify-logits? disable-sharing? cdfa dfa-owned?
                                   stop-seqs sampling priority-boost gov)))
        (enqueue-request! s req)
        (if stream?
          (serve-sse-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec include-usage? stop-seqs marlin-ctx producer-key ctrl-env)
          (serve-sync-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec marlin-ctx producer-key ctrl-env))))))

(def (make-http-router (st : server-state))
  => ServerMux
  (using (s st :- server-state)
    (def evo-engine (make-live-evolution-engine 16 4))
    (def ev-store (make-live-evidence-store))
    (def causal-bypass-hits (make-atomic-fxbox 0))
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

    (def (compile-context-graph! graph-obj ep gov)
      (let* ((ep-id (let ((v (json-get ep "epoch_id"))) (if (fixnum? v) v 1)))
             (prod-key (epoch->producer-key ep))
             (healthy? (eq? (json-get ep "worker_healthy") #t))
             (retracted (fact-store-retracted-ids s.facts)))
        (graph-kv-compile-request!
          s.graph-kv graph-obj ep-id prod-key healthy? retracted gov)))

    (def (serve-control-short-circuit! (resp : ResponseHandler)
                                       (is-chat? : :boolean)
                                       (stream? : :boolean)
                                       (include-usage? : :boolean)
                                       (req-id : :string)
                                       ep
                                       (live-prod-key : :string)
                                       gov
                                       marlin-ctx
                                       (applied-facts : :list)
                                       (fin-reason : :symbol)
                                       ctrl-env)
      => :void
      (let ((kont-meta (hash ("batch_invariant_0ulp" #t)
                             ("radix_ttl_hit" #f)
                             ("radix_ttl_cached_tokens" 0)
                             ("global_spine_hit" #f)
                             ("producer_key" live-prod-key)
                             ("epoch_id" (json-get ep "epoch_id"))
                             ("producer_digest" (json-get ep "producer_digest"))
                             ("fact_updates_applied" (length applied-facts)))))
        (attach-control-plane-envelope! kont-meta ctrl-env)
        (when (kv-isolation-context-explicit? gov)
          (hash-put! kont-meta "governance" (kv-isolation-context->hash gov "")))
        (when marlin-ctx
          (let ((mrcpt (finalize-marlin-dispatch! marlin-ctx "" fin-reason live-prod-key)))
            (when mrcpt
              (hash-put! kont-meta "marlin_handoff" mrcpt))))
        (if stream?
          (let ((writer (begin-sse-stream! resp))
                (usage-obj (and include-usage?
                                (hash ("prompt_tokens" 0)
                                      ("completion_tokens" 0)
                                      ("total_tokens" 0)))))
            (with-catch
              (lambda (_e) (void))
              (lambda ()
                (write-sse-meta-chunk! writer req-id fin-reason kont-meta s.model-name usage-obj)
                (write-sse-done! writer))))
          (write-completion-response! resp is-chat? req-id s.model-name fin-reason "" 0 0 kont-meta #f #f))))

    ;; Sole Canonical Client Entrypoint (`POST /v1/chat/completions` & `POST /v1/completions`):
    ;; Unifies standard OpenAI generation, bi-temporal `fact_updates`, C4 `context_graph`
    ;; KV compilation, and `causal_context` Tier-0 Zero-Thinking Bypass behind a fail-closed
    ;; typed contract (`validate-canonical-generate-request`).
    (def (handle-generate (is-chat? : :boolean))
      => :procedure
      (lambda ((req : Request) (resp : ResponseHandler))
        (if (server-shutting-down?)
          (write-openai-error! resp Service-Unavailable
            "Server is shutting down and draining active requests"
            "server_error"
            "server_shutting_down")
          (let* ((ep0 (evolution-engine-epoch-snapshot evo-engine))
                 (worker-healthy? (eq? (json-get ep0 "worker_healthy") #t))
                 (obj (read-request-json req))
                 (evo-cand-raw (and (hash-table? obj) (json-get obj "evolution_candidate")))
                 (is-worker-reset? (and (hash-table? evo-cand-raw)
                                        (let ((a (json-get evo-cand-raw "action")))
                                          (and (string? a) (string=? a "reset_worker"))))))
            (if (and (not worker-healthy?) (not is-worker-reset?))
              (write-openai-error! resp Service-Unavailable
                "Evolution worker unhealthy; failing closed"
                "server_error"
                "evolution_worker_unhealthy_fail_closed"
                #f
                `(("epoch_id" . ,(json-get ep0 "epoch_id"))))
              (let ((contract-err (or (validate-canonical-generate-request obj)
                                      (validate-sampling-request obj)
                                      (validate-graph-frontier-request obj)
                                      (validate-convergent-trunk-request obj)
                                      (validate-fleet-orchestrator-request obj)
                                      (validate-security-gates-request obj)
                                      (validate-governed-context-request obj))))
                (if contract-err
                  (write-openai-error! resp Bad-Request
                    contract-err
                    "invalid_request_error"
                    "canonical_entrypoint_contract_violation")
                  (let* ((live-prod-key0 (epoch->producer-key ep0))
                         (live-evo-epoch0 (let ((v (json-get ep0 "epoch_id"))) (if (fixnum? v) v 1)))
                         (gov0 (parse-and-evaluate-trust-governance obj live-prod-key0)))
                    (if (not (kv-isolation-context-trust-admitted? gov0))
                      (write-openai-error! resp Forbidden
                        (string-append "Trust Lattice escalation denied: "
                                       (kv-isolation-context-trust-reason gov0))
                        "permission_error"
                        "trust_lattice_escalation_denied"
                        #f
                        `(("governance" . ,(kv-isolation-context->hash gov0 ""))))
                      (let* ((custom-rid (json-get obj "request_id"))
                             (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
                             (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0))
                                       custom-rid
                                       (string-append "kont-" (number->string (now-ms)) "-" (number->string seq-n))))
                             (marlin-ctx (evaluate-marlin-dispatch! obj req-id live-evo-epoch0 gov0)))
                        (if (and marlin-ctx (not (marlin-dispatch-ctx-admitted? marlin-ctx)))
                          (write-openai-error! resp
                            (if (fx= (marlin-dispatch-ctx-http-status marlin-ctx) 409) Conflict Forbidden)
                            (marlin-dispatch-ctx-error-message marlin-ctx)
                            (if (fx= (marlin-dispatch-ctx-http-status marlin-ctx) 409) "conflict_error" "permission_error")
                            (marlin-dispatch-ctx-error-code marlin-ctx)
                            #f
                            `(("marlin_handoff" . ,(marlin-dispatch-ctx->error-details marlin-ctx))))
                          (let ((evo-res (evaluate-evolution-candidate! obj evo-engine s.facts gov0)))
                            (if (and evo-res (not (evolution-dispatch-res-admitted? evo-res)))
                              (write-openai-error! resp
                                (if (fx= (evolution-dispatch-res-http-status evo-res) 409) Conflict Forbidden)
                                (evolution-dispatch-res-error-message evo-res)
                                (if (fx= (evolution-dispatch-res-http-status evo-res) 409) "conflict_error" "permission_error")
                                (evolution-dispatch-res-error-code evo-res)
                                #f
                                `(("evolution_receipt" . ,(evolution-dispatch-res-receipt evo-res))))
                              (let* ((evo-receipt (and evo-res (evolution-dispatch-res-receipt evo-res)))
                                     (ep (if evo-res (evolution-engine-epoch-snapshot evo-engine) ep0))
                                     (live-prod-key (if evo-res (epoch->producer-key ep) live-prod-key0))
                                     (gov (kv-isolation-context-with-producer gov0 live-prod-key))
                                     (fact-updates-raw (json-get obj "fact_updates"))
                                     (applied-facts (if (list? fact-updates-raw) (apply-fact-updates! fact-updates-raw) '()))
                                     (live-evo-epoch (let ((v (json-get ep "epoch_id"))) (if (fixnum? v) v 1)))
                                     (gf-res (evaluate-graph-frontier! obj s.facts live-evo-epoch))
                                     (gf-receipt (and gf-res (graph-frontier-res-receipt gf-res)))
                                     (ct-res (evaluate-convergent-trunk! obj s.facts live-evo-epoch live-prod-key))
                                     (ct-receipt (and ct-res (convergent-trunk-res-receipt ct-res)))
                                     (fl-res (evaluate-fleet-orchestrator! obj s.facts live-evo-epoch live-prod-key))
                                     (fl-receipt (and fl-res (fleet-orch-res-receipt fl-res)))
                                     (sg-res (evaluate-security-gates! obj live-evo-epoch))
                                     (sg-receipt (and sg-res (security-gates-res-receipt sg-res)))
                                     (ca-res (evaluate-governed-context! obj s.facts live-evo-epoch))
                                     (ca-receipt (and ca-res (context-assembly-res-receipt ca-res)))
                                     (ctrl-env (make-control-plane-envelope
                                                 evo-receipt gf-receipt ct-receipt
                                                 fl-receipt ca-receipt sg-receipt))
                                     (ca-prefix (if (and ca-res (context-assembly-res-admitted? ca-res))
                                                  (context-assembly-res-assembled-prompt ca-res)
                                                  ""))
                                     (ctx-graph (json-get obj "context_graph"))
                                     (msgs (json-get obj "messages"))
                                     (raw-prompt (json-get obj "prompt"))
                                     (mt-raw (or (json-get obj "max_completion_tokens") (json-get obj "max_tokens")))
                                     (max-toks (if (and (real? mt-raw) (> mt-raw 0)) (inexact->exact (floor mt-raw)) 32))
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
                                     (causal-ctx (json-get obj "causal_context")))
                                (cond
                                 ((and gf-res (not (graph-frontier-res-admitted? gf-res)))
                                  (write-openai-error! resp
                                    (if (fx= (graph-frontier-res-http-status gf-res) 409) Conflict Forbidden)
                                    (graph-frontier-res-error-message gf-res)
                                    (if (fx= (graph-frontier-res-http-status gf-res) 409) "conflict_error" "permission_error")
                                    (graph-frontier-res-error-code gf-res)
                                    #f
                                    `(("graph_frontier" . ,gf-receipt))))
                                 ((and ct-res (not (convergent-trunk-res-admitted? ct-res)))
                                  (write-openai-error! resp
                                    (if (fx= (convergent-trunk-res-http-status ct-res) 409) Conflict Forbidden)
                                    (convergent-trunk-res-error-message ct-res)
                                    (if (fx= (convergent-trunk-res-http-status ct-res) 409) "conflict_error" "permission_error")
                                    (convergent-trunk-res-error-code ct-res)
                                    #f
                                    `(("convergent_trunk" . ,ct-receipt))))
                                 ((and fl-res (not (fleet-orch-res-admitted? fl-res)))
                                  (write-openai-error! resp
                                    (if (fx= (fleet-orch-res-http-status fl-res) 409) Conflict Forbidden)
                                    (fleet-orch-res-error-message fl-res)
                                    (if (fx= (fleet-orch-res-http-status fl-res) 409) "conflict_error" "permission_error")
                                    (fleet-orch-res-error-code fl-res)
                                    #f
                                    `(("fleet_orchestrator" . ,fl-receipt))))
                                 ((and sg-res (not (security-gates-res-admitted? sg-res)))
                                  (write-openai-error! resp
                                    (if (fx= (security-gates-res-http-status sg-res) 409) Conflict Forbidden)
                                    (security-gates-res-error-message sg-res)
                                    (if (fx= (security-gates-res-http-status sg-res) 409) "conflict_error" "permission_error")
                                    (security-gates-res-error-code sg-res)
                                    #f
                                    `(("security_gates" . ,sg-receipt))))
                                 ((and ca-res (not (context-assembly-res-admitted? ca-res)))
                                  (write-openai-error! resp
                                    (if (fx= (context-assembly-res-http-status ca-res) 409) Conflict Forbidden)
                                    (context-assembly-res-error-message ca-res)
                                    (if (fx= (context-assembly-res-http-status ca-res) 409) "conflict_error" "permission_error")
                                    (context-assembly-res-error-code ca-res)
                                    #f
                                    `(("governed_context" . ,ca-receipt))))
                                 ((and gf-res (graph-frontier-res-short-circuit? gf-res))
                                  (serve-control-short-circuit!
                                    resp is-chat? stream? include-usage? req-id
                                    ep live-prod-key gov marlin-ctx applied-facts
                                    (graph-frontier-res-finish-reason gf-res) ctrl-env))
                                 ((and ct-res (convergent-trunk-res-short-circuit? ct-res))
                                  (serve-control-short-circuit!
                                    resp is-chat? stream? include-usage? req-id
                                    ep live-prod-key gov marlin-ctx applied-facts
                                    (convergent-trunk-res-finish-reason ct-res) ctrl-env))
                                 ((and fl-res (fleet-orch-res-short-circuit? fl-res))
                                  (serve-control-short-circuit!
                                    resp is-chat? stream? include-usage? req-id
                                    ep live-prod-key gov marlin-ctx applied-facts
                                    (fleet-orch-res-finish-reason fl-res) ctrl-env))
                                 ((and sg-res (security-gates-res-short-circuit? sg-res))
                                  (serve-control-short-circuit!
                                    resp is-chat? stream? include-usage? req-id
                                    ep live-prod-key gov marlin-ctx applied-facts
                                    (security-gates-res-finish-reason sg-res) ctrl-env))
                                 ((and ca-res (context-assembly-res-short-circuit? ca-res))
                                  (serve-control-short-circuit!
                                    resp is-chat? stream? include-usage? req-id
                                    ep live-prod-key gov marlin-ctx applied-facts
                                    (context-assembly-res-finish-reason ca-res) ctrl-env))
                                 (else
                                  (let-values (((dfa-err-tag dfa-err-msg tool-spec rf-spec cdfa dfa-owned?)
                                                (parse-dfa-and-tools-for-request obj is-chat? contract)))
                                    (if dfa-err-tag
                                      (write-openai-error! resp Bad-Request
                                        dfa-err-msg
                                        "invalid_request_error"
                                        dfa-err-tag)
                                      (let* ((tools-block (and tool-spec (tool-call-spec-tools-prompt-text tool-spec)))
                                             (contract-dig (canonical-contract-digest tool-spec rf-spec))
                                             (raw-base-prompt (cond ((list? msgs)
                                                                     (format-chat-prompt msgs tools-block (c-kont-model-arch-name s.model)))
                                                                    ((string? raw-prompt) raw-prompt)
                                                                    (else "")))
                                             (base-prompt (if (fx> (string-length ca-prefix) 0)
                                                            (string-append ca-prefix "\n" raw-base-prompt)
                                                            raw-base-prompt))
                                             (dfa-handed-off? #f))
                                        (with-catch
                                          (lambda (e)
                                            (unless dfa-handed-off? (destroy-owned-dfa! cdfa dfa-owned?))
                                            (write-openai-error! resp Bad-Request
                                              (call-with-output-string (lambda (p) (display-exception e p)))
                                              "invalid_request_error"
                                              "canonical_entrypoint_compile_error"))
                                          (lambda ()
                                            (let-values (((prompt-str c4-receipt eff-sid eff-ttl contaminated?)
                                                          (if (hash-table? ctx-graph)
                                                            (let-values (((g-prompt g-rcpt) (compile-context-graph! ctx-graph ep gov)))
                                                              (values
                                                                (if (fx> (string-length base-prompt) 0) (string-append g-prompt base-prompt) g-prompt)
                                                                g-rcpt
                                                                (or session-id (json-get g-rcpt "session_id"))
                                                                (or tool-ttl-ms 600000)
                                                                (eq? (json-get g-rcpt "producer_contaminated") #t)))
                                                            (values base-prompt #f session-id tool-ttl-ms #f)))
                                                         ((spec-w spec-b ad-cut verify-logits? disable-sharing?)
                                                          (parse-spec-options obj req-id)))
                                              (let ((eff-disable-sharing? (or disable-sharing? contaminated?)))
                                                (if (hash-table? causal-ctx)
                                                  (begin
                                                    (set! dfa-handed-off? #t)
                                                    (serve-causal-req!
                                                      s resp ev-store causal-bypass-hits ep causal-ctx
                                                      is-chat? stream? req-id prompt-str max-toks
                                                      ban-substr eff-sid eff-ttl timeout-ms contract c4-receipt
                                                      live-prod-key contaminated? applied-facts
                                                      spec-w spec-b ad-cut verify-logits? eff-disable-sharing?
                                                      tool-spec rf-spec cdfa dfa-owned? contract-dig stop-seqs include-usage? sampling prio-boost gov marlin-ctx ctrl-env))
                                                  (begin
                                                    (set! dfa-handed-off? #t)
                                                    (submit-and-serve! s resp is-chat? req-id prompt-str max-toks stream?
                                                                       ban-substr eff-sid eff-ttl timeout-ms contract c4-receipt
                                                                       live-prod-key spec-w spec-b ad-cut verify-logits?
                                                                       eff-disable-sharing? tool-spec rf-spec cdfa dfa-owned?
                                                                       stop-seqs include-usage? sampling prio-boost gov marlin-ctx ctrl-env))))))))))))))))))))))))))

    (new-static-mux
      path: (assert-admitted-server-route! "/health") (new-closure-handler handle-health)
      path: (assert-admitted-server-route! "/v1/models") (new-closure-handler handle-models)
      path: (assert-admitted-server-route! "/metrics") (new-closure-handler handle-metrics)
      path: (assert-admitted-server-route! "/v1/chat/completions") (new-closure-handler (handle-generate #t))
      path: (assert-admitted-server-route! "/v1/completions") (new-closure-handler (handle-generate #f)))))

(def (main . _args)
  (let* ((port-num (env-int "KONTINUUM_PORT" 8080))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
         (backend-req (or (getenv "KONTINUUM_BACKEND" #f) "auto"))
         (format-req (or (getenv "KONTINUUM_FORMAT" #f) "auto"))
         (dtype-req (or (getenv "KONTINUUM_DTYPE" #f) "q4_0"))
         (max-seq-len (env-int "KONTINUUM_MAX_SEQ_LEN" 4096))
         (max-batch (env-int "KONTINUUM_MAX_BATCH" 16))
         (tpb (env-int "KONTINUUM_TOKENS_PER_BLOCK" 16))
         (arena-blocks (env-int "KONTINUUM_ARENA_BLOCKS" 1024))
         (prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK" 64))
         (pf-chunk-mode (or (getenv "KONTINUUM_PREFILL_CHUNK_MODE" #f) "adaptive"))
         (pf-chunk-max (if (string=? pf-chunk-mode "fixed")
                         prefill-chunk
                         (fxmax prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK_MAX" 256))))
         (gpu-batch (fxmax max-batch pf-chunk-max))
         (tok-path (or (getenv "KONTINUUM_TOKENIZER_PATH" #f)
                       (if (= (c-kont-format-probe model-dir) 2)
                         model-dir
                         (string-append model-dir "/tokenizer.json"))))
         (model-name (detect-model-name model-dir)))
    (unless (= (c-kont-backend-available backend-req) 1)
      (error "Requested inference backend unavailable" backend-req))
    (displayln "=== Kontinuum True-SMP Inference Server ===")
    (displayln "  Loading " model-name " (format=" format-req " dtype=" dtype-req " backend=" backend-req
               ") from " model-dir
               " | max_batch=" max-batch " prefill_chunk=" prefill-chunk " max_seq=" max-seq-len
               " arena_blocks=" arena-blocks " tpb=" tpb)
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (model (c-kont-model-load model-dir format-req dtype-req tpb))
           (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (c-kont-arena-create arena-blocks kv-bytes))
           (engine (c-kont-engine-create backend-req model arena gpu-batch max-seq-len))
           (bctx (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (bctx-pf (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (radix (c-kont-radix-create arena 256))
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
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
           (_ (start-smp-post-worker! st))
           (_ (configure-kv-dram-pool! st))
           (_ (start-kv-prefetch-worker!))
           (_ (calibrate-hardware-wave-curve! st))
           (_ (init-online-cut-solver! st))
           (httpd (new-http-server
                    (ServerConfig
                      mux: (make-http-router st)
                      log: (make-quiet-http-log-sink)
                      listen: (list (string-append "inet4:127.0.0.1:" (number->string port-num)))
                      max-connections: 512
                      request-timeout: (IOTimeout 30)
                      response-timeout: (IOTimeout 300)))))
      (reset-server-shutdown!)
      (add-signal-handler! SIGINT (lambda () (request-server-shutdown! st)))
      (add-signal-handler! SIGTERM (lambda () (request-server-shutdown! st)))
      (Server-start! httpd)
      (displayln "  READY on http://127.0.0.1:" port-num
                 " (Gerbil :std/net/http/server + v0.19 Typed MOP)"
                 " | Backend: " (c-kont-engine-backend-name engine)
                 " | Device: " (c-kont-engine-device-name engine)
                 " | Dtype: " (c-kont-dtype-name (c-kont-model-weight-dtype model))
                 " | Plan: " (c-kont-engine-active-plan-id engine)
                 " | RSS: " (quotient (c-kont-process-rss-kb) 1024) " MB"
                 " | Loaded in " (inexact->exact (round (* (- (now-s) t0) 1000.0))) " ms")
      (force-output)
      (scheduler-loop! st)
      ;; Graceful SIGINT/SIGTERM drain completed: stop HTTP listener, flush all
      ;; pinned HBM/DRAM sessions & spines, verify live_cow_slabs == 0, destroy C11.
      (with-catch void (lambda () (Server-stop! httpd)))
      (sweep-expired-sessions! st #t)
      (c-kont-arena-trim-dram-pool arena)
      (clear-lineage-pool!)
      (let ((live-hbm (c-kont-arena-live-blocks arena))
            (live-dram (c-kont-arena-dram-live-blocks arena)))
        (displayln "  SHUTDOWN_OK live_cow_slabs=" live-hbm " dram_live_slabs=" live-dram)
        (force-output)
        (c-kont-radix-destroy radix)
        (c-kont-batch-ctx-destroy bctx-pf)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy engine)
        (c-kont-arena-destroy arena)
        (c-kont-model-destroy model)
        (c-kont-tok-destroy tok)
        (when (or (fx> live-hbm 0) (fx> live-dram 0))
          (exit 2)))
      (void))))
