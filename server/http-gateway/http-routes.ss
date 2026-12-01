;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; HTTP/1.1 + SSE Route Handlers for `Server.http-gateway` (`kontinuum-serve`).

(import :std/sync/atomic
        :std/net/http/server
        (only-in :std/net/uri form-url-decode)
        (only-in :std/string/uuid uuid->string random-uuid)
        :std/net/url
        :kontinuum-substrate/ffi
        "../../compiler/contract-decoder/dfa-compiler.ss"
        "../../compiler/contract-decoder/tool-call-compiler.ss"
        "../../kernel/tile-schedule/online-solver.ss"
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-owner.ss"
        "./plan-repair.ss"
        "./serve-types.ss"
        "./scheduler-loop.ss"
        "./tree-orchestrator.ss"
        "./tree-search.ss"
        "./live-evolution-routes.ss"
        "./graph-kv-bridge-routes.ss")

(export make-http-router)

(def (queue-overloaded? (st : server-state))
  => :boolean
  (using (s st :- server-state)
    (and (fx> s.max-queue 0)
         (fx>= (fx+ (atomic-fxbox-ref s.queued-reqs (memory-order acquire))
                    (atomic-fxbox-ref s.reserved-queue (memory-order acquire)))
               s.max-queue))))

(def (reject-queue-full! (st : server-state) (resp : ResponseHandler))
  => :void
  (using (s st :- server-state)
    (atomic-fxbox-fetch-add! s.reqs-queue-rejected 1 (memory-order relaxed))
    (write-json-response-with-headers!
      resp Service-Unavailable '(("Retry-After" . "1"))
      (hash ("error" "queue_full")
            ("retry_after_s" 1)
            ("max_queue" s.max-queue)
            ("queued_requests" (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
            ("reserved_queue_slots" (atomic-fxbox-ref s.reserved-queue (memory-order acquire)))))))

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
                        (parent-session-id #f)
                        (scfg default-sample-cfg)
                        (tool-spec #f))
  => :void
  (using (s st :- server-state)
    (if (queue-overloaded? s)
      (reject-queue-full! s resp)
      (let ((req-or-err
             (with-catch
               (lambda (e) (cons 'err (error-message e)))
               (lambda ()
                 (cons 'ok (make-pending-gen-req s req-id prompt-str max-toks stream?
                                                 ban-substr session-id tool-ttl-ms timeout-ms contract
                                                 parent-session-id scfg))))))
        (if (eq? (car req-or-err) 'err)
          (write-json-response! resp Bad-Request
            (hash ("error" "invalid_response_format")
                  ("message" (cdr req-or-err))))
          (let* ((req (cdr req-or-err))
                 (plen (gen-req-plen req)))
            (if (not (try-enqueue-request! s req))
              (begin
                (reclaim-req-resources! req)
                (reject-queue-full! s resp))
              (if stream?
            (let ((writer (begin-sse-stream! resp))
                  (stream-tools? (and is-chat? tool-spec
                                      (memq (tool-call-spec-mode tool-spec) '(required forced)))))
              (with-catch
                (lambda (_e)
                  (req-cancel! req)
                  (void))
                (lambda ()
                  (let sloop ((buf-pieces '()))
                    (let ((ev (req-pop-event-timeout! req 0.25)))
                      (when ev
                        (cond
                         ((eq? (car ev) 'timeout)
                          (write-sse-keepalive! writer)
                          (sloop buf-pieces))
                         ((eq? (car ev) 'token)
                          (if stream-tools?
                            (sloop (cons (cdr ev) buf-pieces))
                            (begin
                              (write-sse-chunk! writer req-id (cdr ev))
                              (sloop buf-pieces))))
                         ((eq? (car ev) 'done)
                          (let* ((info (cdr ev))
                                 (reason (cdr (assq 'reason info)))
                                 (text (cdr (assq 'text info)))
                                 (dfa-states (let ((p (assq 'dfa-states info))) (if p (cdr p) 0)))
                                 (dfa-accepted? (let ((p (assq 'dfa-accepted? info))) (if p (cdr p) #f)))
                                 (receipt-obj (cdr (assq 'receipt-obj info))))
                            (if stream-tools?
                              (let* ((full-text (if (and (string? text) (fx> (string-length text) 0))
                                                  text
                                                  (apply string-append (reverse buf-pieces))))
                                     (tcalls (extract-openai-tool-calls tool-spec req-id full-text))
                                     (kont-meta
                                      (using (sc scfg :- sample-cfg)
                                        (let ((ht (hash ("batch_invariant_0ulp" #t))))
                                          (when sc.rf-spec
                                            (hash-put! ht "structured_output"
                                                       (hash ("type" (symbol->string (response-format-spec-kind sc.rf-spec)))
                                                             ("dfa_states" dfa-states)
                                                             ("dfa_accepted" (if dfa-accepted? #t #f)))))
                                          (when receipt-obj
                                            (hash-put! ht "plan_verification" receipt-obj))
                                          ht))))
                                (if tcalls
                                  (write-sse-tool-call-deltas! writer req-id s.model-name tcalls kont-meta)
                                  (begin
                                    (when (fx> (string-length full-text) 0)
                                      (write-sse-chunk! writer req-id full-text))
                                    (write-sse-meta-chunk! writer req-id reason kont-meta))))
                              (when receipt-obj
                                (write-sse-meta-chunk!
                                  writer req-id reason
                                  (hash ("plan_verification" receipt-obj)
                                        ("batch_invariant_0ulp" #t)))))
                            (write-sse-done! writer))))))))))
            (let wait-done ()
              (let ((ev (req-pop-event! req)))
                (cond
                 ((not ev)
                  (write-json-response! resp Internal-Server-Error (hash ("error" "aborted"))))
                 ((eq? (car ev) 'done)
                  (let* ((info (cdr ev))
                         (reason (cdr (assq 'reason info)))
                         (text (cdr (assq 'text info)))
                         (n-gen (cdr (assq 'n-gen info)))
                         (ttl-hit? (cdr (assq 'ttl-hit? info)))
                         (ttl-cached (cdr (assq 'ttl-cached info)))
                         (sum-lp (let ((p (assq 'sum-logprob info))) (if p (cdr p) 0.0)))
                         (avg-lp (let ((p (assq 'avg-logprob info))) (if p (cdr p) 0.0)))
                         (tok-lps (let ((p (assq 'token-logprobs info))) (if p (cdr p) '())))
                         (dfa-states (let ((p (assq 'dfa-states info))) (if p (cdr p) 0)))
                         (dfa-accepted? (let ((p (assq 'dfa-accepted? info))) (if p (cdr p) #f)))
                         (receipt-obj (cdr (assq 'receipt-obj info)))
                         (kont-meta
                          (using (sc scfg :- sample-cfg)
                            (let ((ht (hash ("radix_ttl_hit" ttl-hit?)
                                            ("radix_ttl_cached_tokens" ttl-cached)
                                            ("batch_invariant_0ulp" #t)
                                            ("sum_logprob" sum-lp)
                                            ("avg_logprob" avg-lp)
                                            ("sampling"
                                             (hash ("temperature" sc.temperature)
                                                   ("top_p" sc.top-p)
                                                   ("top_k" sc.top-k)
                                                   ("seed" sc.seed))))))
                              (when sc.return-logprobs?
                                (hash-put! ht "token_logprobs" tok-lps))
                              (when sc.rf-spec
                                (hash-put! ht "structured_output"
                                           (hash ("type" (symbol->string (response-format-spec-kind sc.rf-spec)))
                                                 ("dfa_states" dfa-states)
                                                 ("dfa_accepted" (if dfa-accepted? #t #f)))))
                              (when receipt-obj
                                (hash-put! ht "plan_verification" receipt-obj))
                              ht))))
                    (let ((tcalls (and is-chat? tool-spec
                                       (extract-openai-tool-calls tool-spec req-id text))))
                      (write-completion-response! resp is-chat? req-id s.model-name
                                                  reason text plen n-gen kont-meta tcalls))))
                 (else (wait-done)))))))))))))

(def (make-http-router (st : server-state))
  => ServerMux
  (using (s st :- server-state)
    (def plan-owner (make-plan-owner s.facts))
    (defvalues (handle-evolution-epoch
                handle-evolution-admit
                handle-evolution-calibrate
                try-causal-bypass!)
      (make-evolution-gateway s.facts))
    (defvalues (handle-graph-kv-epoch
                handle-graph-kv-consult
                handle-graph-kv-reconcile
                bind-live-session-facts!)
      (make-graph-kv-gateway
        (graph-kv-gateway-config-from-env (max 64 s.arena-blocks))
        (lambda (sids) (enqueue-live-session-releases! s sids))))
    (def (handle-plans update?)
      (lambda ((req : Request) (resp : ResponseHandler))
        (def method (Request-method req))
        (def result
          (with-catch
           (lambda (_) (hash ("status" 400) ("body" (hash ("error" "invalid plan request")))))
           (lambda ()
             (cond
              ((string=? method "POST")
               (let (body (read-request-json req))
                 (if update?
                   (plan-owner-call plan-owner "update" (json-get body "plan_id") body)
                   (plan-owner-call plan-owner "create" (uuid->string (random-uuid)) body))))
              ((and (not update?) (member method '("GET" "DELETE")))
               (let* ((params (form-url-decode (or (URL-query (Request-url req)) "")))
                      (id (assoc "id" params))
                      (revision (assoc "revision" params))
                      (n (and revision (cdr revision) (string->number (cdr revision)))))
                 (if (and id (string? (cdr id))
                          (or (not revision) (and (exact-integer? n) (> n 0)
                                                  (string=? method "GET"))))
                   (plan-owner-call plan-owner (if (string=? method "GET") "read" "close")
                                    (cdr id) (if n (hash ("revision" n)) (hash)))
                   (hash ("status" 400) ("body" (hash ("error" "invalid plan id or revision")))))))
              (else (hash ("status" 405) ("body" (hash ("error" "unsupported method")))))))))
        (write-json-response! resp (status-code->status (hash-ref result "status"))
                              (hash-ref result "body"))))

    (def (handle-health (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK
        (hash ("status" "ok")
              ("engine" "kontinuum")
              ("http_stack" "gerbil-std-net-http-server")
              ("backend" (c-kont-exec-backend-name s.ectx))
              ("device" (c-kont-exec-device-name s.ectx))
              ("async_device_pipeline" #t)
              ("model" s.model-name)
              ("continuous_batching" #t)
              ("max_batch" s.max-batch)
              ("max_queue" s.max-queue)
              ("max_seq_len" s.max-seq-len)
              ("zero_copy_cow" #t)
              ("linear_mode" s.linear-mode)
              ("linear_provider" s.linear-provider)
              ("batch_invariant_0ulp" s.linear-0ulp?)
              ("actor_protocol" "/tao3k/kontinuum/engine/v1")
              ("actor_runtime" "gerbil-std-actor-direct-reply")
              ("gpu_wakeup" "gambit-smp-wait-for-io")
              ("completion_fastpath" #t)
              ("zero_sleep_session_reclaim" #t)
              ("structured_outputs_dfa" #t)
              ("openai_tool_calling_dfa" #t)
              ("streaming_tool_calls_sse" #t)
              ("parallel_tool_calls_dfa" #t)
              ("async_metal_pipeline" (string=? (c-kont-exec-backend-name s.ectx) "metal"))
              ("prefix_lineage_packing" s.prefix-pack?)
              ("joint_cut_policy" s.joint-cut-mode)
              ("tile_schedule_solver" "kernel/tile-schedule")
              ("exec_plan_backend" (online-exec-plan-backend-name s.exec-plan))
              ("exec_plan_pack_width" (online-exec-plan-pack-group-width s.exec-plan))
              ("exec_plan_prefill_chunk" (online-exec-plan-prefill-chunk s.exec-plan))
              ("admission_policy" s.admission-policy)
              ("plas_age_ms" s.plas-age-ms)
              ("short_reserve_slots" s.short-reserve-slots)
              ("short_work_thresh" s.short-work-thresh)
              ("extent_captured_continuations" #t)
              ("tree_orchestration" #t)
              ("tree_early_cancel" #t)
              ("tree_multi_level_search" #t)
              ("tree_streaming_sse" #t)
              ("cross_tenant_cow_dedup" s.cross-tenant-dedup?)
              ("result_cache_ttl_ms" s.result-cache-ttl-ms))))

    (def (handle-models (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK
        (hash ("object" "list")
              ("data" (list (hash ("id" s.model-name)
                                  ("object" "model")
                                  ("owned_by" "kontinuum")))))))

    (def (handle-metrics (_req : Request) (resp : ResponseHandler))
      => :void
      (let* ((qw (queue-wait-percentiles-ms s))
             (qw-samples (car qw))
             (qw-p50 (cadr qw))
             (qw-p95 (caddr qw))
             (qw-p99 (cadddr qw)))
      (write-json-response! resp OK
        (hash ("requests_served" (atomic-fxbox-ref s.reqs-served (memory-order acquire)))
              ("active_requests" (atomic-fxbox-ref s.active-reqs (memory-order acquire)))
              ("queued_requests" (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
              ("reserved_queue_slots" (atomic-fxbox-ref s.reserved-queue (memory-order acquire)))
              ("queue_wait_samples" qw-samples)
              ("queue_wait_p50_ms" qw-p50)
              ("queue_wait_p95_ms" qw-p95)
              ("queue_wait_p99_ms" qw-p99)
              ("cancelled_requests" (atomic-fxbox-ref s.reqs-cancelled (memory-order acquire)))
              ("timed_out_requests" (atomic-fxbox-ref s.reqs-timed-out (memory-order acquire)))
              ("oom_rejected_requests" (atomic-fxbox-ref s.reqs-oom (memory-order acquire)))
              ("queue_rejected_requests" (atomic-fxbox-ref s.reqs-queue-rejected (memory-order acquire)))
              ("plas_reordered_admissions" (atomic-fxbox-ref s.plas-reorders (memory-order acquire)))
              ("fastlane_admissions" (atomic-fxbox-ref s.fastlane-admissions (memory-order acquire)))
              ("tokens_generated" (atomic-fxbox-ref s.toks-generated (memory-order acquire)))
              ("live_cow_slabs" (c-kont-arena-live-blocks s.arena))
              ("peak_cow_slabs" (c-kont-arena-peak-live-blocks s.arena))
              ("dram_live_slabs" (c-kont-arena-dram-live-blocks s.arena))
              ("dram_offloaded_blocks" (c-kont-arena-offloaded-blocks s.arena))
              ("dram_restored_blocks" (c-kont-arena-restored-blocks s.arena))
              ("cow_copy_blocks" (c-kont-arena-cow-copy-blocks s.arena))
              ("cow_copy_bytes" (c-kont-arena-cow-copy-bytes s.arena))
              ("radix_ttl_hits" (atomic-fxbox-ref s.ttl-hits (memory-order acquire)))
              ("radix_ttl_pins" (atomic-fxbox-ref s.ttl-pins (memory-order acquire)))
              ("proactive_zombie_releases" (atomic-fxbox-ref s.proactive-zombie-releases (memory-order acquire)))
              ("live_pinned_sessions" (atomic-fxbox-ref s.live-pinned-sessions (memory-order acquire)))
              ("semantic_bitset_guards" (atomic-fxbox-ref s.bitset-guards (memory-order acquire)))
              ("dfa_schemas_compiled" (atomic-fxbox-ref s.dfa-compiled (memory-order acquire)))
              ("dfa_cache_hits" (atomic-fxbox-ref s.dfa-cache-hits (memory-order acquire)))
              ("dfa_masked_steps" (atomic-fxbox-ref s.dfa-masked-steps (memory-order acquire)))
              ("plan_repairs" (atomic-fxbox-ref s.plan-repairs (memory-order acquire)))
              ("sse_discarded_tokens" (atomic-fxbox-ref s.sse-discarded-t (memory-order acquire)))
              ("prefix_packed_waves" (atomic-fxbox-ref s.prefix-packed-waves (memory-order acquire)))
              ("prefix_coalesced_rows" (atomic-fxbox-ref s.prefix-coalesced-rows (memory-order acquire)))
              ("joint_cuts_kept" (atomic-fxbox-ref s.joint-cuts-kept (memory-order acquire)))
              ("joint_cuts_replayed" (atomic-fxbox-ref s.joint-cuts-replayed (memory-order acquire)))
              ("solver_invocations" (atomic-fxbox-ref s.solver-invocations (memory-order acquire)))
              ("solver_paired_decisions" (atomic-fxbox-ref s.solver-paired-decisions (memory-order acquire)))
              ("solver_serial_decisions" (atomic-fxbox-ref s.solver-serial-decisions (memory-order acquire)))
              ("solver_wait_orphan_decisions" (atomic-fxbox-ref s.solver-wait-decisions (memory-order acquire)))
              ("solver_estimated_saved_us" (atomic-fxbox-ref s.solver-saved-us (memory-order acquire)))
              ("live_prefill_us_per_tok" (live-prefill-us-per-tok s))
              ("live_decode_us_per_wave" (live-decode-us-per-wave s))
              ("cross_tenant_cow_hits" (atomic-fxbox-ref s.cross-tenant-hits (memory-order acquire)))
              ("single_flight_defers" (atomic-fxbox-ref s.single-flight-defers (memory-order acquire)))
              ("single_flight_coalesced" (atomic-fxbox-ref s.single-flight-coalesced (memory-order acquire)))
              ("result_cache_hits" (atomic-fxbox-ref s.result-cache-hits (memory-order acquire)))
              ("prefill_waves" (atomic-fxbox-ref s.prefill-waves (memory-order acquire)))
              ("prefill_tokens_computed" (atomic-fxbox-ref s.prefill-tokens (memory-order acquire)))
              ("prefill_ms" (/ (exact->inexact (atomic-fxbox-ref s.prefill-us (memory-order acquire))) 1000.0))
              ("decode_waves" (atomic-fxbox-ref s.decode-waves (memory-order acquire)))
              ("decode_ms" (/ (exact->inexact (atomic-fxbox-ref s.decode-us (memory-order acquire))) 1000.0))
              ("gpu_prefill_ms" (/ (exact->inexact (c-kont-exec-ctx-prefill-us s.ectx)) 1000.0))
              ("gpu_decode_ms" (/ (exact->inexact (c-kont-exec-ctx-decode-us s.ectx)) 1000.0))
              ("gpu_active_ms" (/ (exact->inexact (+ (c-kont-exec-ctx-prefill-us s.ectx)
                                                     (c-kont-exec-ctx-decode-us s.ectx)))
                                  1000.0))
              ("fact_mutations" (fact-store-mutation-count s.facts))
              ("selective_fact_invalidations" (fact-store-selective-invalidations s.facts))
              ("external_writes_committed" (fact-store-write-count s.facts))
              ("inflight_gpu_slots" (c-kont-exec-ctx-inflight-slots s.ectx))
              ("io_wake_events" (atomic-fxbox-ref s.io-wake-events (memory-order acquire)))
              ("completion_fastpath_hits" (atomic-fxbox-ref s.completion-fastpath-hits (memory-order acquire)))
              ("zero_sleep_reclaims" (atomic-fxbox-ref s.zero-sleep-reclaims (memory-order acquire)))
              ("actor_tree_runs" (atomic-fxbox-ref s.actor-tree-runs (memory-order acquire)))
              ("actor_branch_spawns" (atomic-fxbox-ref s.actor-branch-spawns (memory-order acquire)))
              ("actor_rpc_calls" (atomic-fxbox-ref s.actor-rpc-calls (memory-order acquire)))
              ("rss_kb" (c-kont-process-rss-kb))
              ("peak_rss_kb" (c-kont-process-peak-rss-kb))))))

    (def (handle-facts (req : Request) (resp : ResponseHandler))
      => :void
      (let ((m (Request-method req)))
        (cond
         ((string=? m "GET")
          (write-json-response! resp OK (hash ("facts" (fact-store-list-facts s.facts)))))
         ((string=? m "DELETE")
          (let ((q (URL-query (Request-url req))))
            (fact-store-reset! s.facts (and (string? q) (string-contains? q "clear_writes=1")))
            (write-json-response! resp OK (hash ("status" "facts_cleared")))))
         (else
          (write-json-response! resp Method-Not-Allowed (hash ("error" "use GET or DELETE /v1/facts")))))))

    (def (handle-facts-update (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "POST")
        (let* ((obj (read-request-json req))
               (fid-raw (or (json-get obj "id") (json-get obj "subject_key")))
               (fid (cond
                     ((string? fid-raw) fid-raw)
                     ((fixnum? fid-raw) (number->string fid-raw))
                     ((integer? fid-raw) (number->string fid-raw))
                     (else #f)))
               (v-raw (json-get obj "valid"))
               (ret-raw (json-get obj "retract"))
               (valid? (cond
                        ((boolean? v-raw) v-raw)
                        ((eq? ret-raw #t) #f)
                        (else #t)))
               (p-raw (json-get obj "price"))
               (price (and (real? p-raw) p-raw))
               (l-raw (json-get obj "label"))
               (label (and (string? l-raw) l-raw))
               (vt-raw (json-get obj "valid_time"))
               (vt (and (fixnum? vt-raw) vt-raw))
               (kt-raw (json-get obj "knowledge_time"))
               (kt (and (fixnum? kt-raw) kt-raw)))
          (if (and (string? fid) (fx> (string-length fid) 0))
            (let ((res (fact-store-upsert! s.facts fid valid? price label vt kt)))
              (mutex-lock! s.q-mutex)
              (condition-variable-signal! s.q-cv)
              (mutex-unlock! s.q-mutex)
              (write-json-response! resp OK res))
            (write-json-response! resp Bad-Request (hash ("error" "missing fact id")))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use POST /v1/facts/update")))))

    (def (handle-writes (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "GET")
        (write-json-response! resp OK (hash ("writes" (fact-store-list-writes s.facts))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use GET /v1/writes")))))

    (def (handle-writes-commit (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "POST")
        (let* ((obj (read-request-json req))
               (wid (json-get obj "write_id"))
               (rid (or (json-get obj "request_id") "external"))
               (sid-raw (json-get obj "session_id"))
               (sid (and (string? sid-raw) sid-raw))
               (tool (or (json-get obj "tool") "tool_write"))
               (fid-raw (json-get obj "fact_id"))
               (fid (and (string? fid-raw) fid-raw)))
          (if (and (string? wid) (fx> (string-length wid) 0))
            (let ((res (fact-store-commit-write! s.facts wid rid sid tool fid)))
              (write-json-response! resp OK
                (hash ("committed" #t) ("created" (car res)) ("receipt" (cdr res)))))
            (write-json-response! resp Bad-Request (hash ("error" "missing write_id")))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use POST /v1/writes/commit")))))

    (def (handle-sessions (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "DELETE")
        (begin
          (atomic-fxbox-set! s.clear-sessions? 1 (memory-order release))
          (mutex-lock! s.q-mutex)
          (condition-variable-signal! s.q-cv)
          (mutex-unlock! s.q-mutex)
          (write-json-response! resp OK (hash ("status" "sessions_clearing"))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use DELETE /v1/sessions")))))

    (def (run-live-decode-sync! (prompt-str : :string) (max-toks : :fixnum))
      (let* ((req-id (string-append "causal-" (uuid->string (random-uuid))))
             (req    (make-pending-gen-req s req-id prompt-str max-toks #f #f #f #f #f #f #f)))
        (if (not (try-enqueue-request! s req))
          (values "" 0)
          (let wait-loop ()
            (let ((ev (req-pop-event! req)))
              (cond
                ((not ev) (values "" 0))
                ((eq? (car ev) 'done)
                 (let ((info (cdr ev)))
                   (values (cdr (assq 'text info)) (cdr (assq 'n-gen info)))))
                (else (wait-loop))))))))

    (def (handle-generate (is-chat? : :boolean))
      => :procedure
      (lambda ((req : Request) (resp : ResponseHandler))
        (let* ((obj (read-request-json req))
               (msgs (json-get obj "messages"))
               (raw-prompt (json-get obj "prompt"))
               (tools-or-err
                (if is-chat?
                  (with-catch
                    (lambda (e) (cons 'err (error-message e)))
                    (lambda () (cons 'ok (parse-openai-tools-spec obj))))
                  (cons 'ok #f)))
               (tool-spec (and (eq? (car tools-or-err) 'ok) (cdr tools-or-err)))
               (tools-block (and tool-spec (tool-call-spec-tools-prompt-text tool-spec)))
               (prompt-str (cond
                            ((list? msgs) (format-chat-prompt msgs tools-block))
                            ((string? raw-prompt) raw-prompt)
                            (else "")))
               (mt-raw (json-get obj "max_tokens"))
               (max-toks (if (and (real? mt-raw) (> mt-raw 0))
                           (inexact->exact (floor mt-raw))
                           32))
               (stream? (eq? (json-get obj "stream") #t))
               (ban-raw (json-get obj "ban_substr"))
               (ban-substr (and (string? ban-raw) ban-raw))
               (sid-raw (json-get obj "session_id"))
               (session-id (and (string? sid-raw) (fx> (string-length sid-raw) 0) sid-raw))
               (fks-raw (json-get obj "fact_keys"))
               (fks-invalid?
                (and fks-raw
                     (or (not (and (list? fks-raw)
                                   (let lp ((xs fks-raw))
                                     (or (null? xs)
                                         (and (string? (car xs))
                                              (fx> (string-length (car xs)) 0)
                                              (lp (cdr xs)))))))
                         (and (pair? fks-raw) (not session-id)))))
               (psid-raw (json-get obj "parent_session_id"))
               (parent-session-id (and (string? psid-raw) psid-raw))
               (ttl-raw (json-get obj "tool_ttl_ms"))
               (tool-ttl-ms (and (real? ttl-raw) (> ttl-raw 0)
                                 (inexact->exact (floor ttl-raw))))
               (to-raw (json-get obj "timeout_ms"))
               (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw))
               (contract (parse-plan-contract (json-get obj "plan_contract")))
               (scfg-or-err
                (with-catch
                  (lambda (e) (cons 'err (error-message e)))
                  (lambda ()
                    (let* ((sc0 (parse-sample-cfg obj))
                           (tc-rf (and tool-spec (tool-call-spec-dfa-rf-spec tool-spec)))
                           (jl-rf (and contract (plan-contract-strict-json-lines? contract)
                                       (make-json-lines-rf-spec)))
                           (auto-rf (or tc-rf jl-rf))
                           (sc (if (and auto-rf (not (sample-cfg-rf-spec sc0)))
                                 (sample-cfg-with-rf sc0 auto-rf)
                                 sc0)))
                      (cons 'ok sc)))))
               (causal-ctx (json-get obj "causal_context"))
               (custom-rid (json-get obj "request_id"))
               (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
               (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0))
                         custom-rid
                         (string-append "kont-" (number->string (now-ms)) "-" (number->string seq-n)))))
          (cond
           ((eq? (car tools-or-err) 'err)
            (write-json-response! resp Bad-Request
              (hash ("error" "invalid_tools_spec")
                    ("message" (cdr tools-or-err)))))
           ((eq? (car scfg-or-err) 'err)
            (write-json-response! resp Bad-Request
              (hash ("error" "invalid_response_format")
                    ("message" (cdr scfg-or-err)))))
           (fks-invalid?
            (write-json-response! resp Bad-Request
              (hash ("error" "invalid_fact_keys")
                    ("message" "fact_keys must be a JSON array of non-empty strings and requires a non-empty session_id"))))
           ((and (not stream?) (hash-table? causal-ctx))
            (let* ((cb (try-causal-bypass! causal-ctx prompt-str max-toks run-live-decode-sync!))
                   (text (or (json-get cb "text") ""))
                   (n-gen (let ((v (json-get cb "thinking_tokens"))) (if (fixnum? v) v 0)))
                   (tier (or (json-get cb "selected_tier") "tier-full-cold"))
                   (reason (cond
                            ((string=? tier "tier-bypass") 'causal_bypass)
                            ((string=? tier "tier-decline") 'declined)
                            (else 'stop)))
                   (kont-meta (hash ("batch_invariant_0ulp" #t)
                                    ("causal_bypass" cb))))
              (write-completion-response! resp is-chat? req-id s.model-name
                                          reason text 0 n-gen kont-meta)))
           (else
            (when (and session-id (list? fks-raw) (pair? fks-raw))
              (bind-live-session-facts! session-id fks-raw))
            (submit-and-serve! s resp is-chat? req-id prompt-str max-toks stream?
                               ban-substr session-id tool-ttl-ms timeout-ms contract
                               parent-session-id (cdr scfg-or-err) tool-spec))))))

    (def (handle-tree-generate (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "POST")
        (let* ((obj (read-request-json req))
               (branches (json-get obj "branches")))
          (if (and (list? branches) (pair? branches))
            (let ((budget (try-reserve-tree-admission! s (length branches))))
              (if (not budget)
                (reject-queue-full! s resp)
                (let ((res (with-catch
                             (lambda (e)
                               (release-tree-admission! s budget)
                               (raise e))
                             (lambda () (execute-tree-generate! s obj budget)))))
                  (release-tree-admission! s budget)
                  (write-json-response! resp OK res))))
            (write-json-response! resp Bad-Request
                                  (hash ("error" "branches must be a non-empty array")))))
        (write-json-response! resp Method-Not-Allowed
                              (hash ("error" "use POST /v1/tree/generate")))))

    (def (handle-tree-search (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "POST")
        (let* ((obj (read-request-json req))
               (rounds (json-get obj "rounds"))
               (stream? (eq? (json-get obj "stream") #t)))
          (if (and (list? rounds) (pair? rounds))
            (let* ((demand
                    (let lp ((rs rounds) (frontier-w 1) (best 1))
                      (if (null? rs)
                        best
                        (let* ((rk (car rs))
                               (bs (and (hash-table? rk) (json-get rk "branches")))
                               (n-b (if (and (list? bs) (pair? bs)) (length bs) 1))
                               (bw-raw (and (hash-table? rk) (json-get rk "beam_width")))
                               (bw (if (and (real? bw-raw) (> bw-raw 0))
                                     (inexact->exact (floor bw-raw))
                                     (if (null? (cdr rs)) 1 2)))
                               (w (fx* frontier-w n-b)))
                          (lp (cdr rs) (fxmin w bw) (fxmax best w))))))
                   (budget (try-reserve-tree-admission! s demand)))
              (if (not budget)
                (reject-queue-full! s resp)
                (if stream?
                  (let ((writer (begin-sse-stream! resp)))
                    (with-catch
                      (lambda (_e)
                        (release-tree-admission! s budget)
                        (void))
                      (lambda ()
                        (let ((res (execute-tree-search!
                                     s obj
                                     (lambda (round-obj)
                                       (write-sse-event! writer "round" round-obj))
                                     budget)))
                          (release-tree-admission! s budget)
                          (write-sse-event! writer "winner" res)
                          (write-sse-done! writer)))))
                  (let ((res (with-catch
                               (lambda (e)
                                 (release-tree-admission! s budget)
                                 (raise e))
                               (lambda () (execute-tree-search! s obj #f budget)))))
                    (release-tree-admission! s budget)
                    (write-json-response! resp OK res)))))
            (write-json-response! resp Bad-Request
                                  (hash ("error" "rounds must be a non-empty array")))))
        (write-json-response! resp Method-Not-Allowed
                              (hash ("error" "use POST /v1/tree/search")))))

    (new-static-mux
      path: "/health" (new-closure-handler handle-health)
      path: "/v1/models" (new-closure-handler handle-models)
      path: "/metrics" (new-closure-handler handle-metrics)
      path: "/v1/sessions" (new-closure-handler handle-sessions)
      path: "/v1/facts" (new-closure-handler handle-facts)
      path: "/v1/facts/update" (new-closure-handler handle-facts-update)
      path: "/v1/writes" (new-closure-handler handle-writes)
      path: "/v1/writes/commit" (new-closure-handler handle-writes-commit)
      path: "/v1/chat/completions" (new-closure-handler (handle-generate #t))
      path: "/v1/completions" (new-closure-handler (handle-generate #f))
      path: "/v1/plans" (new-closure-handler (handle-plans #f))
      path: "/v1/plans/facts" (new-closure-handler (handle-plans #t))
      path: "/v1/plan/generate" (new-closure-handler (handle-generate #t))
      path: "/v1/tree/generate" (new-closure-handler handle-tree-generate)
      path: "/v1/tree/search" (new-closure-handler handle-tree-search)
      path: "/v1/evolution/epoch" (new-closure-handler handle-evolution-epoch)
      path: "/v1/evolution/admit" (new-closure-handler handle-evolution-admit)
      path: "/v1/evolution/calibrate" (new-closure-handler handle-evolution-calibrate)
      path: "/v1/graph-kv/epoch" (new-closure-handler handle-graph-kv-epoch)
      path: "/v1/graph-kv/consult" (new-closure-handler handle-graph-kv-consult)
      path: "/v1/graph-kv/reconcile" (new-closure-handler handle-graph-kv-reconcile))))
