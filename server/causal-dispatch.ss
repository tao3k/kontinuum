;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Sync + Streaming SSE `causal_context` Governed Dispatch
;;; (`server/causal-dispatch.ss`):
;;;   Extracts causal evidence execution / Tier-0 Zero-Thinking Bypass out of
;;;   `bin/kontinuum-serve.ss` and closes the streaming gap so `stream: true` +
;;;   `causal_context` NEVER skips taint/authorization `tier-decline` gating or
;;;   Tier-0 Bypass (including zero-leak SSE `delta.tool_calls` & Axis-5 isolation).
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :std/net/http/server
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/plan-repair
        :tao3k/kontinuum/server/trust-governance
        :tao3k/kontinuum/server/marlin-dispatch
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/kv-tiering
        :tao3k/kontinuum/server/spec-pipeline
        :tao3k/kontinuum/server/dfa-tools
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/runtime/evidence/store)

(export serve-causal-req!)

(def (serve-causal-req! (st : server-state)
                        (resp : ResponseHandler)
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
                        (gov-in #f)
                        (marlin-ctx #f)
                        (evo-receipt #f)
                        (gf-receipt #f)
                        (ct-receipt #f)
                        (fl-receipt #f)
                        (ca-receipt #f))
  => :void
  (using (s st :- server-state)
    (let* ((gpu-info #f)
           (gpu-plen 0)
           (dfa-handed-off? #f)
           (gov (if (kv-isolation-context? gov-in)
                  gov-in
                  (default-kv-isolation-context live-prod-key)))
           (scope-key (kv-isolation-context-composite-scope-key gov))
           (host-samp? (sampling-params-needs-host-sampler? sampling))
           (live-pd-obj (json-get ep "producer_digest"))
           (_ (unless (hash-table? (json-get causal-ctx "producer_digest"))
                (hash-put! causal-ctx "producer_digest" live-pd-obj)))
           ;; Axis-5 server-authoritative structured contract isolation + ADR-0013 Stage 1D
           ;; stochastic/logprobs isolation + ADR-0014 Stage B 4-tuple governance scope isolation:
           ;; distinct (domain, principal, restriction_digest) NEVER collide on Tier-0 Bypass!
           (base-cdig (if (kv-isolation-context-explicit? gov)
                        (string-append contract-dig "|gov:" scope-key)
                        contract-dig))
           (eff-contract-dig (if host-samp?
                               (string-append base-cdig "|host-sampler:" req-id)
                               base-cdig))
           (_ (hash-put! causal-ctx "contract_digest" eff-contract-dig))
           (pd-matches-live?
            (producer-digest-equal?
              (hash->producer-digest (json-get causal-ctx "producer_digest"))
              (hash->producer-digest live-pd-obj)))
           (run-governed-decode!
            (lambda ((p-str : :string) (m-toks : :fixnum))
              (set! dfa-handed-off? #t)
              (unless eff-disable-sharing?
                (let ((sh (and c4-receipt (json-get c4-receipt "spine_hash"))))
                  (kv-tiering-hint-prefetch! s eff-sid (and (integer? sh) sh) scope-key)))
              (let-values (((greq plen)
                            (build-gen-req s req-id p-str m-toks #f ban-substr eff-sid eff-ttl
                                           timeout-ms contract c4-receipt live-prod-key
                                           spec-w spec-b ad-cut verify-logits? eff-disable-sharing?
                                           cdfa dfa-owned? stop-seqs sampling priority-boost gov)))
                (set! gpu-plen plen)
                (enqueue-request! s greq)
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
                     (else (wait-loop))))))))
           (cb (evidence-store-execute-or-bypass!
                 ev-store s.facts causal-ctx prompt-str max-toks run-governed-decode!))
           (text (or (json-get cb "text") ""))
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
      (unless dfa-handed-off? (destroy-owned-dfa! cdfa dfa-owned?))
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
                           (lp (cdr xs) (if (hash-table? p) (cons p acc) acc)))))))
          (when (pair? plans)
            (hash-put! kont-meta "fact_invalidation_plans" plans))))
      (hash-put! kont-meta "causal_bypass" cb)
      (when (and (kv-isolation-context-explicit? gov) (not (hash-get kont-meta "governance")))
        (hash-put! kont-meta "governance" (kv-isolation-context->hash gov "")))
      (when marlin-ctx
        (let ((mrcpt (finalize-marlin-dispatch! marlin-ctx (if (string? text) text "") reason live-prod-key)))
          (when mrcpt
            (hash-put! kont-meta "marlin_handoff" mrcpt))))
      (when (hash-table? evo-receipt)
        (hash-put! kont-meta "evolution_receipt" evo-receipt))
      (when (hash-table? gf-receipt)
        (hash-put! kont-meta "graph_frontier" gf-receipt))
      (when (hash-table? ct-receipt)
        (hash-put! kont-meta "convergent_trunk" ct-receipt))
      (when (hash-table? fl-receipt)
        (hash-put! kont-meta "fleet_orchestrator" fl-receipt))
      (when (hash-table? ca-receipt)
        (hash-put! kont-meta "governed_context" ca-receipt))
      (when (and c4-receipt (not (hash-get kont-meta "c4_graph_kv")))
        (hash-put! kont-meta "c4_graph_kv" c4-receipt))
      (if stream?
        (let ((writer (begin-sse-stream! resp))
              (usage-obj (and include-usage?
                              (hash ("prompt_tokens" gpu-plen)
                                    ("completion_tokens" n-gen)
                                    ("total_tokens" (fx+ gpu-plen n-gen))))))
          (with-catch
            (lambda (_e) (void))
            (lambda ()
              (if (and is-chat? (list? tcalls) (pair? tcalls))
                (write-sse-tool-call-deltas! writer req-id s.model-name tcalls kont-meta usage-obj)
                (begin
                  (when (and (string? text) (fx> (string-length text) 0))
                    (write-sse-chunk! writer req-id text s.model-name))
                  (write-sse-meta-chunk! writer req-id reason kont-meta s.model-name usage-obj)))
              (write-sse-done! writer))))
        (write-completion-response! resp is-chat? req-id s.model-name reason text gpu-plen n-gen kont-meta tcalls lp-obj)))))
