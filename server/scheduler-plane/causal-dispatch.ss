;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Sync + Streaming SSE `causal_context` Dispatch
;;; (`server/scheduler-plane/causal-dispatch.ss`): causal evidence execution and Tier-0
;;; Zero-Thinking Bypass with bi-temporal invalidation, SSE `delta.tool_calls`,
;;; and physical 4-tuple KV scope isolation.

(import :std/sync/atomic
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/reasoning/evidence/store)

(export serve-causal-req! causal-dispatch-fault-count reset-causal-dispatch-fault-count!)

(def *causal-dispatch-fault-count* (make-atomic-fxbox 0))
(def (causal-dispatch-fault-count) => :fixnum (atomic-fxbox-ref *causal-dispatch-fault-count* (memory-order acquire)))
(def (reset-causal-dispatch-fault-count!) => :void (atomic-fxbox-set! *causal-dispatch-fault-count* 0 (memory-order release)) (void))
(def (%causal-dispatch-record-fault! _e) (atomic-fxbox-fetch-add! *causal-dispatch-fault-count* 1 (memory-order relaxed)) (void))

(def (serve-causal-req! (st : server-state)
                        resp
                        (ev-store : evidence-store)
                        (causal-bypass-hits : AtomicFxBox)
                        (ep :~ hash-table?)
                        (causal-ctx :~ hash-table?)
                        (is-chat? : :boolean)
                        (stream? : :boolean)
                        (req-id : :string)
                        (prompt-str : :string)
                        (max-toks : :fixnum)
                        (ban-substr :? :string)
                        (eff-sid :? :string)
                        (eff-ttl :? :fixnum)
                        (timeout-ms :? :real)
                        (contract :? plan-contract)
                        c4-receipt
                        (live-prod-key : :string)
                        (contaminated? : :boolean)
                        (applied-facts : :list)
                        (spec-w : :fixnum)
                        (spec-b : :fixnum)
                        (ad-cut : :fixnum)
                        (verify-logits? : :boolean)
                        (eff-disable-sharing? : :boolean)
                        tool-spec
                        rf-spec
                        cdfa
                        (dfa-owned? : :boolean)
                        (contract-dig : :string)
                        (stop-seqs '())
                        (include-usage? #f)
                        (sampling #f)
                        (priority-boost 0)
                        (scope-in #f))
  => :void
  (using (s st :- server-state)
    (let* ((gpu-info #f)
           (gpu-plen 0)
           (gpu-denied? #f)
           (dfa-handed-off? #f)
           (scope (if (kv-scope? scope-in)
                    scope-in
                    (default-kv-scope live-prod-key)))
           (scope-key (kv-scope-composite-scope-key scope))
           (host-samp? (sampling-params-needs-host-sampler? sampling))
           (live-pd-obj (json-get ep "producer_digest"))
           ;; Request-local clone of `causal-ctx` so caller hash table is never mutated in place.
           (work-ctx (let ((ht (make-hash-table)))
                       (hash-for-each (lambda (k v) (hash-put! ht k v)) causal-ctx)
                       ht))
           (_ (unless (hash-table? (json-get work-ctx "producer_digest"))
                (hash-put! work-ctx "producer_digest" live-pd-obj)))
           ;; Structured contract + host-sampler + physical KV scope isolation:
           ;; distinct `(domain, principal, restriction_digest)` scopes never collide on Tier-0 Bypass.
           (base-cdig (if (kv-scope-explicit? scope)
                        (string-append contract-dig "|scope:" scope-key)
                        contract-dig))
           (eff-contract-dig (if host-samp?
                               (string-append base-cdig "|host-sampler:" req-id)
                               base-cdig))
           (_ (hash-put! work-ctx "contract_digest" eff-contract-dig))
           (pd-matches-live?
            (producer-digest-equal?
              (hash->producer-digest (json-get work-ctx "producer_digest"))
              (hash->producer-digest live-pd-obj)))
           (run-scoped-decode!
            (lambda ((p-str : :string) (m-toks : :fixnum))
              ;; Enforce unified MemoryGovernor + ResidencyWaveGuard breaker firewall
              ;; BEFORE allocating/enqueuing GPU work on Tier-0 bypass miss!
              (let-values (((rwg-admit? rwg-lvl _vcap) (residency-wave-guard-horizon-state)))
                (if (not (wave-arbiter-gpu-admissible?
                           (memory-governor-admit-allowed?) rwg-admit? (fx>= rwg-lvl 3)))
                  (begin
                    (set! gpu-denied? #t)
                    (memory-governor-record-reject!)
                    (.call (default-wave-horizon-governor) record-causal-gpu-deny!)
                    (values "" 0 #f))
                  (begin
                    (unless eff-disable-sharing?
                      (let ((sh (and c4-receipt (json-get c4-receipt "spine_hash"))))
                        (kv-tiering-hint-prefetch! s eff-sid (and (integer? sh) sh) scope-key)))
                    (let-values (((greq plen)
                                  (build-gen-req s req-id p-str m-toks #f ban-substr eff-sid eff-ttl
                                                 timeout-ms contract c4-receipt live-prod-key
                                                 spec-w spec-b ad-cut verify-logits? eff-disable-sharing?
                                                 cdfa dfa-owned? stop-seqs sampling priority-boost scope)))
                      (set! gpu-plen plen)
                      (enqueue-request! s greq)
                      ;; Mark DFA owned by scheduler ONLY after enqueue succeeds (unwind-safe!).
                      (set! dfa-handed-off? #t)
                      (let wait-loop ()
                        (let ((ev (req-pop-event! greq)))
                          (cond
                           ((not ev) (values "" 0 #f))
                           ((eq? (car ev) 'done)
                            (let* ((info (cdr ev))
                                   (rsn (cdr (assq 'reason info)))
                                   (rcpt-p (assq 'receipt-obj info))
                                   (rcpt (and rcpt-p (cdr rcpt-p)))
                                   (contract-ok? (or (not rcpt) (eq? (cdr (assq 'accepted rcpt)) #t)))
                                   (dfa-ac-p (assq 'dfa-accepted? info))
                                   (dfa-ok? (or (not cdfa) (and dfa-ac-p (eq? (cdr dfa-ac-p) #t))))
                                   (seal-ok? (and (not host-samp?)
                                                  pd-matches-live?
                                                  (not contaminated?)
                                                  contract-ok?
                                                  dfa-ok?
                                                  (or (eq? rsn 'stop) (eq? rsn 'length)))))
                              (set! gpu-info info)
                              (values (cdr (assq 'text info)) (cdr (assq 'n-gen info)) seal-ok?)))
                           (else (wait-loop)))))))))))
           (cb (try
                 (evidence-store-execute-or-bypass!
                   ev-store s.facts work-ctx prompt-str max-toks run-scoped-decode!)
                 (finally
                   ;; Always reclaim C-heap DFA on unwind or bypass if not handed off.
                   (unless dfa-handed-off?
                     (destroy-owned-dfa! cdfa dfa-owned?))))))
      ;; Pre-SSE fail-closed HTTP 503 firewall when Tier-0 missed & GPU was denied!
      (if gpu-denied?
        (write-openai-error! resp Service-Unavailable
          "GPU residency guard denied causal fallback under memory pressure; zero-GPU Tier-0 bypass missed"
          "server_error" "residency_guard_denied")
        (let* ((text (or (json-get cb "text") ""))
               (n-gen (let ((v (json-get cb "thinking_tokens"))) (if (fixnum? v) v 0)))
               (tier (or (json-get cb "selected_tier") "tier-full-cold"))
               (_ (when (and host-samp?
                             (not (string=? tier "tier-decline"))
                             (eq? (json-get cb "auto_sealed") #f))
                    (hash-put! cb "seal_blocked_reason" "non-deterministic-or-logprobs-sampling")))
               (_ (when (string=? tier "tier-bypass")
                    (atomic-fxbox-fetch-add! causal-bypass-hits 1 (memory-order relaxed))))
               (reason (cond ((string=? tier "tier-bypass") 'causal_bypass)
                             ((string=? tier "tier-decline") 'declined)
                             (gpu-info (cdr (assq 'reason gpu-info)))
                             (else 'stop)))
               (kont-meta (if gpu-info
                            (attach-dfa-meta!
                              (build-kont-response-meta gpu-info gpu-plen c4-receipt 0.0)
                              gpu-info rf-spec)
                            (let ((bm (hash ("batch_invariant_0ulp" #t) ("radix_ttl_hit" #f)
                                            ("radix_ttl_cached_tokens" 0) ("global_spine_hit" #f)
                                            ("producer_key" live-prod-key))))
                              (if (string=? tier "tier-bypass")
                                (attach-dfa-meta-from-bypass! bm rf-spec cdfa)
                                bm))))
               (tcalls (and is-chat? tool-spec
                            (extract-openai-tool-calls tool-spec req-id text)))
               (lp-p (and gpu-info (assq 'logprob-entries gpu-info)))
               (lp-obj (and lp-p (pair? (cdr lp-p))
                            (build-openai-logprobs-obj is-chat? (cdr lp-p)))))
          (hash-put! kont-meta "epoch_id" (json-get ep "epoch_id"))
          (hash-put! kont-meta "producer_digest" (json-get ep "producer_digest"))
          (hash-put! kont-meta "fact_updates_applied" (length applied-facts))
          (when (pair? applied-facts)
            (let ((plans (let lp ((xs applied-facts :- :list) (acc '() :- :list))
                           => :list
                           (if (null? xs)
                             (reverse acc)
                             (let ((p (and (hash-table? (car xs))
                                           (json-get (car xs) "invalidation_plan"))))
                               (lp (cdr xs) (if (hash-table? p) (cons p acc) acc))))))
                  (cinvs (let lp ((xs applied-facts :- :list) (acc '() :- :list))
                           => :list
                           (if (null? xs)
                             (reverse acc)
                             (let ((c (and (hash-table? (car xs))
                                           (json-get (car xs) "continuation_invalidation"))))
                               (lp (cdr xs) (if (hash-table? c) (cons c acc) acc)))))))
              (when (pair? plans)
                (hash-put! kont-meta "fact_invalidation_plans" plans))
              (when (pair? cinvs)
                (hash-put! kont-meta "continuation_invalidations" cinvs))))
          (hash-put! kont-meta "causal_bypass" cb)
          (when (and (kv-scope-explicit? scope) (not (hash-get kont-meta "kv_scope")))
            (hash-put! kont-meta "kv_scope" (kv-scope->hash scope "")))
          (when (and c4-receipt (not (hash-get kont-meta "c4_graph_kv")))
            (hash-put! kont-meta "c4_graph_kv" c4-receipt))
          (if stream?
            (let ((writer (begin-sse-stream! resp))
                  (usage-obj (and include-usage?
                                  (hash ("prompt_tokens" gpu-plen)
                                        ("completion_tokens" n-gen)
                                        ("total_tokens" (fx+ gpu-plen n-gen))))))
              (with-catch %causal-dispatch-record-fault!
                (lambda ()
                  (if (and is-chat? (list? tcalls) (pair? tcalls))
                    (write-sse-tool-call-deltas! writer req-id s.model-name tcalls kont-meta usage-obj)
                    (begin
                      (when (and (string? text) (fx> (string-length text) 0))
                        (write-sse-chunk! writer req-id text s.model-name))
                      (write-sse-meta-chunk! writer req-id reason kont-meta s.model-name usage-obj)))
                  (write-sse-done! writer))))
            (write-completion-response! resp is-chat? req-id s.model-name reason text gpu-plen n-gen kont-meta tcalls lp-obj)))))))
