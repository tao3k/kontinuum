;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Byte-Level DFA Structured Outputs (`response_format`), OpenAI `tools` /
;;; `tool_choice` / `parallel_tool_calls`, and Zero-Leak Streaming SSE
;;; `delta.tool_calls` Runtime Glue for PR #1's Sealed 5-Route OpenAI Server.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/ssm-cot-clean-checkpoint
        :tao3k/kontinuum/runtime/continuation/control-sync-governor
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "./think-convergence-plane.ss"
        "./cot-virtual-prefix-plane.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export parse-dfa-and-tools-for-request
        destroy-owned-dfa!
        canonical-contract-digest
        dfa-cache-metrics
        fanout-dfa-precompile-waves-count
        fanout-precompile-dfa-states!
        fanout-precompile-dfa-all-states!
        record-dfa-empty-intersection!
        apply-dfa-to-step-bitset!
        advance-req-dfa!
        req-thinking-channel-step-bitset!
        req-thinking-channel-on-token!
        dfa-state-allowed-tokens
        dfa-ple-safe-max-span
        dfa-jump-forward-span!
        dfa-jump-forward-subwaves!
        dfa-jump-forward-spec-drafts!
        req-dfa-meta-alist
        attach-dfa-meta!
        attach-dfa-meta-from-bypass!
        make-sse-m19-deecho-filter
        sanitize-http-dup-think-close
        serve-sse-req!
        serve-sync-req!
        dfa-tools-fault-count
        reset-dfa-tools-fault-count!)

(def *dfa-tools-fault-count* (make-atomic-fxbox 0))
(def (dfa-tools-fault-count) => :fixnum (atomic-fxbox-ref *dfa-tools-fault-count* (memory-order acquire)))
(def (reset-dfa-tools-fault-count!) (atomic-fxbox-set! *dfa-tools-fault-count* 0 (memory-order release)) (void))
(def (%dfa-tools-record-fault! _e) (atomic-fxbox-fetch-add! *dfa-tools-fault-count* 1 (memory-order relaxed)) (void))

(def %dfa-cache-max 64)
(def %dfa-cache (create-cow-bounded-cache 'kont-dfa-cache %dfa-cache-max))
(def %dfa-compiled-cnt (make-atomic-fxbox 0))
(def %dfa-cache-hits-cnt (make-atomic-fxbox 0))
(def %dfa-masked-steps-cnt (make-atomic-fxbox 0))
(def %dfa-empty-intersections-cnt (make-atomic-fxbox 0))
(def %dfa-fanout-precompile-waves-cnt (make-atomic-fxbox 0))
(def %dfa-jump-forward-waves-cnt (make-atomic-fxbox 0))
(def %dfa-jump-forward-tokens-cnt (make-atomic-fxbox 0))

(def (fanout-dfa-precompile-waves-count)
  => :fixnum
  (atomic-fxbox-ref %dfa-fanout-precompile-waves-cnt (memory-order acquire)))

(def (dfa-cache-metrics)
  (hash ("dfa_schemas_compiled" (atomic-fxbox-ref %dfa-compiled-cnt (memory-order acquire)))
        ("dfa_cache_hits" (atomic-fxbox-ref %dfa-cache-hits-cnt (memory-order acquire)))
        ("dfa_masked_steps" (atomic-fxbox-ref %dfa-masked-steps-cnt (memory-order acquire)))
        ("dfa_empty_intersections" (atomic-fxbox-ref %dfa-empty-intersections-cnt (memory-order acquire)))
        ("fanout_dfa_precompile_waves" (atomic-fxbox-ref %dfa-fanout-precompile-waves-cnt (memory-order acquire)))
        ("dfa_jump_forward_waves" (atomic-fxbox-ref %dfa-jump-forward-waves-cnt (memory-order acquire)))
        ("dfa_jump_forward_tokens" (atomic-fxbox-ref %dfa-jump-forward-tokens-cnt (memory-order acquire)))))

;;; ADR-0073 Plane C: Enumerate up to `max-k` ascending legal token IDs from DFA
;;; `state`. Returns total legal popcount (or -1 on fail-closed error).
(def (dfa-state-allowed-tokens dfa tok (vocab-size : :fixnum)
                               (state : :fixnum) (max-k : :fixnum)
                               (out-s32 : :s32vector))
  => :fixnum
  (if (or (not dfa) (not tok) (fx<= vocab-size 0) (fx< state 0) (fx< max-k 0))
    -1
    (emmu-dfa-state-allowed-tokens-s32! dfa tok vocab-size state max-k out-s32)))

;;; C2 x C1 Forced-Decode PLE Burst Chunking (`EscapeVelocityComposition.lean` Seam C2 x C1):
;;; Bounds forced-span chunk length `L_c <= floor(PREFETCH_Q_CAP / coldPerTok)` so cold PLE
;;; bursts remain within the Lane-B prefetch queue while keeping `L_c >= 1`.
(def (dfa-ple-safe-max-span (req-max-len : :fixnum)
                            (prefetch-q-cap : :fixnum)
                            (cold-per-tok : :fixnum))
  => :fixnum
  (let* ((base (fxmin 63 (fxmax 0 req-max-len))))
    (if (or (fx<= base 0) (fx<= prefetch-q-cap 0) (fx<= cold-per-tok 0))
      base
      (fxmin base (fxmax 1 (fxquotient prefetch-q-cap cold-per-tok))))))

;;; ADR-0073 Plane A: Active Byte-DFA Deterministic Jump-Forward (0-ULP exact).
;;; Greedily collects up to `max-len` (<= 63) consecutive uniquely-forced tokens
;;; (`out_degree == 1`), returning `(values count end-state hit-eos?)`.
(def (dfa-jump-forward-span! dfa tok (vocab-size : :fixnum)
                             (state : :fixnum) (max-len : :fixnum)
                             (out-s32 : :s32vector))
  (if (or (not dfa) (not tok) (fx<= vocab-size 0) (fx< state 0) (fx<= max-len 0))
    (values 0 state #f)
    (let* ((cap  (fxmin (fxmin max-len 63) (s32vector-length out-s32)))
           (meta (make-s32vector 2 0))
           (k    (if (fx> cap 0)
                   (emmu-dfa-jump-forward-s32! dfa tok vocab-size state cap out-s32 meta)
                   0)))
      (values k (s32vector-ref meta 0) (not (fx= (s32vector-ref meta 1) 0))))))

;;; C2 x C1 Forced-Decode Sub-Wave Chunker (`EscapeVelocityComposition.lean` Seam C2 x C1):
;;; Splits a uniquely-forced DFA span (total length <= `max-total`) into bounded sub-wave
;;; vectors each of length `L_c <= floor(prefetch-q-cap / cold-per-tok)` so cold PLE bursts
;;; never overflow the Lane-B prefetch queue. Returns `(values chunks end-state hit-eos?)`.
(def (dfa-jump-forward-subwaves! dfa tok (vocab-size : :fixnum)
                                 (state : :fixnum) (max-total : :fixnum)
                                 (prefetch-q-cap : :fixnum)
                                 (cold-per-tok : :fixnum))
  (let* ((lim (fxmin 63 (fxmax 0 max-total)))
         (chunk-cap (dfa-ple-safe-max-span lim prefetch-q-cap cold-per-tok)))
    (if (or (fx<= lim 0) (fx<= chunk-cap 0))
      (values '() state #f)
      (let ((tmp (make-s32vector lim 0)))
        (let-values (((k end-s hit-eos?)
                      (dfa-jump-forward-span! dfa tok vocab-size state lim tmp)))
          (let ((non-eos (if (and hit-eos? (fx> k 0)) (fx- k 1) k)))
            (let lp ((off 0) (acc '()))
              (if (fx>= off non-eos)
                (values (reverse acc) end-s hit-eos?)
                (let* ((take (fxmin chunk-cap (fx- non-eos off)))
                       (sub  (make-s32vector take 0)))
                  (let cp ((i 0))
                    (when (fx< i take)
                      (s32vector-set! sub i (s32vector-ref tmp (fx+ off i)))
                      (cp (fx+ i 1))))
                  (lp (fx+ off take) (cons sub acc)))))))))))

;;; ADR-0073 Plane A: Return exact count `dlen` of non-EOS forced draft tokens
;;; (`100%` guaranteed acceptance under Byte-DFA contract) for `SpecFrontier` /
;;; `spec-batch` coalesced AMX verification, optionally bounded by C2 x C1 PLE
;;; burst chunking (`L_c <= floor(prefetch-q-cap / cold-per-tok)`).
(def (dfa-jump-forward-spec-drafts! dfa tok (vocab-size : :fixnum)
                                    (state : :fixnum) (max-w : :fixnum)
                                    (out-s32 : :s32vector)
                                    (prefetch-q-cap : :fixnum := 0)
                                    (cold-per-tok : :fixnum := 0))
  => :fixnum
  (let ((eff-w (dfa-ple-safe-max-span max-w prefetch-q-cap cold-per-tok)))
    (let-values (((k _end-s hit-eos?)
                  (dfa-jump-forward-span! dfa tok vocab-size state eff-w out-s32)))
      (let ((dlen (if (and hit-eos? (fx> k 0)) (fx- k 1) k)))
        (when (fx> dlen 0)
          (atomic-fxbox-fetch-add! %dfa-jump-forward-waves-cnt 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! %dfa-jump-forward-tokens-cnt dlen (memory-order relaxed)))
        dlen))))

;;; Persistent-pool Actor-Fanout lock-free shared-DFA multi-state pre-compilation.
;;; Compiles all cold states listed in `states-vec` on ONE shared `kont_dfa_t*`
;;; concurrently across persistent OS worker threads with ZERO mutex
;;; serialization during the 152k/248k-token vocab scan (using C11 CAS
;;; publication in `kont_dfa_get_state_mask`). Writes each state's allowed
;;; popcount (or -1 on fail-closed rejection) into disjoint `out-popcounts-s32[i]`.
(def (fanout-precompile-dfa-states! dfa
                                          tok
                                          (vocab-size : :fixnum)
                                          (states-vec : :vector)
                                          (out-popcounts-s32 : :s32vector)
                                          (min-parallel : :fixnum := -1)
                                          (workers : :fixnum := -1))
  => :fixnum
  (let ((n (vector-length states-vec)))
    (if (or (not dfa) (not tok) (fx<= vocab-size 0) (fx<= n 0))
      0
      (let* ((eff-min (if (fx> min-parallel 0) min-parallel (fxmin 2 (actor-exec-cutoff 'cold-dfa))))
             (eff-w   (if (fx> workers 0) workers (actor-exec-pool-workers)))
             (compile-one!
              (lambda (idx)
                (let* ((st (:- (vector-ref states-vec idx) :fixnum))
                       (bs (emmu-dfa-get-state-mask dfa tok vocab-size st)))
                  (s32vector-set! out-popcounts-s32 idx
                    (if bs (emmu-bitset-popcount bs) -1)))))
             (ran-parallel?
              (actor-exec-parallel-range!
                'cold-dfa n
                (lambda (_tid _sbuf lo hi)
                  (let lp ((idx lo))
                    (when (fx< idx hi)
                      (compile-one! idx)
                      (lp (fx+ idx 1)))))
                eff-min eff-w)))
        (when ran-parallel?
          (atomic-fxbox-fetch-add! %dfa-fanout-precompile-waves-cnt 1 (memory-order relaxed)))
        n))))

;;; Pre-compile states `0 .. min(num_states, max-states) - 1` of a shared Byte-DFA
;;; in parallel across persistent Actor-Fanout P-core workers.
(def (fanout-precompile-dfa-all-states! dfa
                                              tok
                                              (vocab-size : :fixnum)
                                              (max-states : :fixnum := 64)
                                              (workers : :fixnum := -1))
  => :s32vector
  (let* ((nst (if dfa (byte-dfa-num-states dfa) 0))
         (lim (if (and (fx> max-states 0) (fx< max-states nst)) max-states nst))
         (states (make-vector lim 0))
         (pops   (make-s32vector lim 0)))
    (let lp ((i 0))
      (when (fx< i lim)
        (vector-set! states i i)
        (lp (fx+ i 1))))
    (fanout-precompile-dfa-states! dfa tok vocab-size states pops 2 workers)
    pops))

(def (record-dfa-empty-intersection!)
  => :void
  (atomic-fxbox-fetch-add! %dfa-empty-intersections-cnt 1 (memory-order relaxed))
  (void))

;;; Returns `(values c-dfa owned?)`. When `%dfa-cache` is full (`>= 64` entries),
;;; `owned?` is `#t` so the request deterministically frees the native `kont_dfa_t`
;;; in `reclaim-req-resources!` / `destroy-owned-dfa!` with zero heap leaks.
(def (%get-or-compile-dfa! (spec : response-format-spec))
  (let ((key (response-format-spec-key spec)))
    (let-values (((cdfa owned? hit?)
                  (cow-cache-get-or-insert!
                    %dfa-cache key
                    (lambda ()
                      (let ((compiled (compile-response-format->c-dfa spec)))
                        (atomic-fxbox-fetch-add! %dfa-compiled-cnt 1 (memory-order relaxed))
                        compiled))
                    emmu-dfa-destroy!)))
      (when hit?
        (atomic-fxbox-fetch-add! %dfa-cache-hits-cnt 1 (memory-order relaxed)))
      (values cdfa owned?))))

(def (destroy-owned-dfa! cdfa (owned? : :boolean))
  => :void
  (when (and cdfa owned?)
    (emmu-dfa-destroy! cdfa)))

;;; Axis-5 canonical structured contract digest (`response_format` + OpenAI `tools`).
;;; Returns `""` when unconstrained; otherwise uniquely identifies the structured
;;; grammar & tool contract so distinct schemas/tools can NEVER cross-bypass in
;;; the causal evidence store.
(def (canonical-contract-digest tool-spec rf-spec)
  => :string
  (if (and (not tool-spec) (not rf-spec))
    ""
    (let ((out (open-output-string)))
      (when rf-spec
        (display "rf:" out)
        (display (response-format-spec-key rf-spec) out))
      (when tool-spec
        (using (ts tool-spec :- tool-call-spec)
          (when rf-spec (display "|" out))
          (display "tools:" out)
          (display (symbol->string ts.mode) out)
          (display ":" out)
          (display (if ts.parallel? "par" "seq") out)
          (when ts.forced-name
            (display ":" out)
            (display ts.forced-name out))
          (display ":" out)
          (display ts.tools-prompt-text out)))
      (get-output-string out))))

;;; Parse OpenAI `tools`/`tool_choice`/`parallel_tool_calls` and `response_format`
;;; (plus automatic `json_lines` Byte-DFA when `plan_contract.strict_json_lines` is set).
;;; Returns `(values err-tag err-msg tool-spec rf-spec c-dfa dfa-owned?)`.
(def (parse-dfa-and-tools-for-request obj (is-chat? : :boolean) (contract :? plan-contract))
  (let ((tools-res
         (if is-chat?
           (with-catch
             (lambda (e) (cons 'err (error-message e)))
             (lambda () (cons 'ok (parse-openai-tools-spec obj))))
           (cons 'ok #f))))
    (if (eq? (car tools-res) 'err)
      (values "invalid_tools_spec" (cdr tools-res) #f #f #f #f)
      (let* ((tool-spec (cdr tools-res))
             (rf-res
              (with-catch
                (lambda (e) (cons 'err (error-message e)))
                (lambda ()
                  (let* ((rf-raw (and (hash-table? obj)
                                      (hash-key? obj "response_format")
                                      (hash-ref obj "response_format")))
                         (rf0 (parse-response-format rf-raw))
                         (tc-rf (and tool-spec (tool-call-spec-dfa-rf-spec tool-spec)))
                         (jl-rf (and contract (plan-contract-strict-json-lines? contract)
                                     (make-json-lines-rf-spec)))
                         ;; Forced/required `tool_choice` Byte-DFA takes precedence over `response_format`.
                         (rf (or tc-rf rf0 jl-rf)))
                    (if rf
                      (let-values (((cdfa owned?) (%get-or-compile-dfa! rf)))
                        (cons 'ok (vector rf cdfa owned?)))
                      (cons 'ok (vector #f #f #f))))))))
        (if (eq? (car rf-res) 'err)
          (values "invalid_response_format" (cdr rf-res) #f #f #f #f)
          (let ((v (cdr rf-res)))
            (values #f #f tool-spec (vector-ref v 0) (vector-ref v 1) (vector-ref v 2))))))))

(def (apply-dfa-to-step-bitset! (st : server-state) (req : gen-req) base-bs)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (and r.dfa (fx>= r.dfa-state 0))
      (let* ((V (c-kont-model-vocab-size s.model))
             (dfa-bs (emmu-dfa-get-state-mask r.dfa s.tok V r.dfa-state)))
        (atomic-fxbox-fetch-add! %dfa-masked-steps-cnt 1 (memory-order relaxed))
        (if (and dfa-bs base-bs)
          (let ((sbs (or r.step-bitset
                         (let ((created (emmu-bitset-create V)))
                           (set! r.step-bitset created)
                           created))))
            (emmu-bitset-intersect! sbs dfa-bs base-bs)
            (when (fx= (emmu-bitset-popcount sbs) 0)
              (atomic-fxbox-fetch-add! %dfa-empty-intersections-cnt 1 (memory-order relaxed)))
            sbs)
          (begin
            (when (and dfa-bs (fx= (emmu-bitset-popcount dfa-bs) 0))
              (atomic-fxbox-fetch-add! %dfa-empty-intersections-cnt 1 (memory-order relaxed)))
            (or dfa-bs base-bs))))
      base-bs)))

(def (advance-req-dfa! (st : server-state) (req : gen-req) (tok-id : :fixnum))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and r.dfa (fx>= r.dfa-state 0))
      (set! r.dfa-state (emmu-dfa-step-token r.dfa s.tok r.dfa-state tok-id)))))

(def %req-think-tail-box (make-atomic-box '()))

(def (%think-tail-append-and-match! req-id piece close-tag)
  (let* ((prev (let lp ((xs (atomic-box-ref %req-think-tail-box (memory-order acquire))))
                 (cond ((null? xs) "")
                       ((string=? (caar xs) req-id) (cdar xs))
                       (else (lp (cdr xs))))))
         (cat  (string-append prev piece))
         (clen (string-length cat))
         (keep (if (fx> clen 32) (substring cat (fx- clen 32) clen) cat))
         (hit? (or (string-contains? keep close-tag)
                   (and (not (string=? close-tag +m19-close-tag+))
                        (string-contains? keep +m19-close-tag+)))))
    (let cas-lp ()
      (let* ((cur (atomic-box-ref %req-think-tail-box (memory-order acquire)))
             (flt (let lp ((xs cur) (acc '()))
                    (cond ((null? xs) (reverse acc))
                          ((string=? (caar xs) req-id) (lp (cdr xs) acc))
                          (else (lp (cdr xs) (cons (car xs) acc))))))
             (nxt (if hit? flt (cons (cons req-id keep) flt))))
        (unless (eq? (atomic-box-compare-and-swap!
                       %req-think-tail-box cur nxt (memory-order acquire-release))
                     cur)
          (cas-lp))))
    hit?))

(def (%think-tail-clear! req-id)
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %req-think-tail-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((string=? (caar xs) req-id) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc)))))))
      (unless (eq? (atomic-box-compare-and-swap!
                     %req-think-tail-box cur flt (memory-order acquire-release))
                   cur)
        (cas-lp)))))

;; Two-phase dialect-aware `<think>` / `<|channel>thought` & Body DFA channel gate:
;;  - While inside thinking and within `thinking-budget` (and not convergence-triggered):
;;    suspends body `r.dfa`.
;;  - When `thinking-tokens-used >= thinking-budget` (unless explicit `exact-lossless`)
;;    OR `think-convergence-plane` certifies early closure (`ascent-goal-certified` /
;;    `spin-loop-collapsed` / stagnation): deterministically forces the model's
;;    dialect close delimiter (`</think>\n` for Qwen3.5, `<channel|>\n` for Gemma-4).
;;  - Once closed (`in-thinking? = #f`): arms body `r.dfa` cleanly from state 0.
(def (req-thinking-channel-step-bitset! (st : server-state) (req : gen-req) base-bs)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (not r.in-thinking?)
      (apply-dfa-to-step-bitset! s r base-bs)
      (let* ((cids    r.think-close-ids)
             (lossl?  (req-thinking-governance-explicit-lossless? r.id))
             (b-hit?  (and (not lossl?) (fx> r.thinking-budget 0)
                           (fx>= r.thinking-tokens-used r.thinking-budget)))
             (g-hit?  (req-thinking-governance-should-force-now? r.id)))
        (if (and (or b-hit? g-hit?)
                 (fx< r.think-close-idx (vector-length cids)))
          (let* ((V   (c-kont-model-vocab-size s.model))
                 (tid (:- (vector-ref cids r.think-close-idx) :fixnum))
                 (fbs (or r.think-force-bs
                          (let ((created (emmu-bitset-create V)))
                            (set! r.think-force-bs created)
                            created))))
            (emmu-bitset-clear-all! fbs)
            (emmu-bitset-allow! fbs tid)
            (set! r.thinking-budget-forced? #t)
            fbs)
          base-bs)))))

(def (req-thinking-channel-on-token! (st : server-state) (req : gen-req) (tok-id : :fixnum)
                                     (lp-entry #f) (greedy-ent-mbits : :fixnum := -1))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (not r.in-thinking?)
      (advance-req-dfa! s r tok-id)
      (let* ((cids      r.think-close-ids)
             (clen      (vector-length cids))
             (piece     (or (and s.tok (c-kont-tok-decode-piece s.tok tok-id)) ""))
             (pos-end   (fx+ r.plen r.decode-step))
             (lp-ent    (logprob-entry->step-entropy-mbits lp-entry))
             (ent-mbits (if (fx>= lp-ent 0) lp-ent greedy-ent-mbits))
             (tcs       (resolve-thinking-channel-spec
                          (if s.model (c-kont-model-arch-name s.model) "")))
             (close-tag (thinking-channel-spec-close-tag tcs)))
        (when (fx= r.thinking-tokens-used 0)
          (req-thinking-governance-begin-span! r.id r.seq r.plen)
          (when (fx= (c-kont-model-ssm-decoupled s.model) 1)
            (let ((snap (ssm-cot-capture-pre-think-snapshot s.model r.seq r.plen)))
              (when (ssm-cot-pre-think-snapshot? snap)
                (attach-req-ssm-pre-think-snapshot! r.id snap)))))
        (set! r.thinking-tokens-used (fx+ r.thinking-tokens-used 1))
        (req-thinking-governance-observe-token! r.id tok-id piece #f #f pos-end ent-mbits)
        (let* ((lossl? (req-thinking-governance-explicit-lossless? r.id))
               (b-hit? (and (not lossl?) (fx> r.thinking-budget 0)
                            (fx>= r.thinking-tokens-used r.thinking-budget)))
               (g-hit? (req-thinking-governance-should-force-now? r.id)))
          (cond
            ((and (or b-hit? g-hit?)
                  (fx< r.think-close-idx clen)
                  (fx= tok-id (:- (vector-ref cids r.think-close-idx) :fixnum)))
             (let ((next-i (fx+ r.think-close-idx 1)))
               (set! r.think-close-idx next-i)
               (when (fx>= next-i clen)
                 (%think-tail-clear! r.id)
                 (set! r.in-thinking? #f)
                 (req-thinking-governance-on-closed! r.id pos-end #t)
                 (when r.dfa (set! r.dfa-state (byte-dfa-start-state r.dfa))))))
            ((%think-tail-append-and-match! r.id piece close-tag)
             (set! r.in-thinking? #f)
             (req-thinking-governance-on-closed! r.id pos-end #f)
             (when r.dfa (set! r.dfa-state (byte-dfa-start-state r.dfa))))
            ((and (or b-hit? g-hit?) (fx= clen 0))
             (%think-tail-clear! r.id)
             (set! r.in-thinking? #f)
             (req-thinking-governance-on-closed! r.id pos-end #t)
             (when r.dfa (set! r.dfa-state (byte-dfa-start-state r.dfa))))))))))

(def (req-dfa-meta-alist (req : gen-req))
  (using (r req :- gen-req)
    (let ((states (if r.dfa (byte-dfa-num-states r.dfa) 0))
          (acc? (and r.dfa (fx>= r.dfa-state 0)
                     (= (byte-dfa-is-accept? r.dfa r.dfa-state) 1))))
      `((dfa-states . ,states)
        (dfa-accepted? . ,(if acc? #t #f))))))

(def (attach-dfa-meta! kont-meta info rf-spec)
  (when rf-spec
    (let ((st-p (assq 'dfa-states info))
          (ac-p (assq 'dfa-accepted? info)))
      (hash-put! kont-meta "structured_output"
                 (hash ("type" (symbol->string (response-format-spec-kind rf-spec)))
                       ("dfa_states" (if st-p (cdr st-p) 0))
                       ("dfa_accepted" (if (and ac-p (cdr ac-p)) #t #f))))))
  kont-meta)

(def (attach-dfa-meta-from-bypass! kont-meta rf-spec cdfa)
  (when rf-spec
    (hash-put! kont-meta "structured_output"
               (hash ("type" (symbol->string (response-format-spec-kind rf-spec)))
                     ("dfa_states" (if cdfa (byte-dfa-num-states cdfa) 0))
                     ("dfa_accepted" #t)
                     ("from_causal_bypass" #t))))
  kont-meta)

(def %auto-tool-open-tag "<tool_call>")

;;; Classify accumulated prefix under `tool_choice="auto"` SSE streaming:
;;;   'matching -> still whitespace or strict prefix of "<tool_call>" (hold back)
;;;   'tool     -> starts with "<tool_call>" (buffer & emit zero-leak delta.tool_calls)
;;;   'prose    -> diverged from "<tool_call>" (flush immediately & stream delta.content)
(def (%auto-tool-prefix-state (s : :string))
  => :symbol
  (let* ((n (string-length s))
         (i (let lp ((k 0 :- :fixnum))
              (if (and (fx< k n)
                       (let ((c (string-ref s k)))
                         (or (char=? c #\space) (char=? c #\newline)
                             (char=? c #\return) (char=? c #\tab))))
                (lp (fx+ k 1))
                k)))
         (rem-len (fx- n i))
         (tag-len (string-length %auto-tool-open-tag)))
    (cond
     ((fx= rem-len 0) 'matching)
     ((fx>= rem-len tag-len)
      (if (let match-tag ((k 0)) (or (fx>= k tag-len) (and (char=? (string-ref s (fx+ i k)) (string-ref %auto-tool-open-tag k)) (match-tag (fx+ k 1)))))
        'tool
        'prose))
     ((let match-tail ((k 0)) (or (fx>= k rem-len) (and (char=? (string-ref s (fx+ i k)) (string-ref %auto-tool-open-tag k)) (match-tail (fx+ k 1)))))
      'matching)
     (else 'prose))))

(def (%max-stop-holdback (stops : :list))
  => :fixnum
  (let lp ((xs stops :- :list) (mx 0 :- :fixnum))
    => :fixnum
    (if (null? xs)
      (fxmax 0 (fx- mx 1))
      (lp (cdr xs) (fxmax mx (string-length (:- (car xs) :string)))))))

;; Stateful streaming post-close `</think>` de-echo filter for HTTP/SSE
;; (`REQ-MPAB-3`). Emits the first `</think>` intact, suppresses any
;; duplicate `</think>` after first close (even when split across token chunks),
;; and records suppressed echoes in `Reasoning.temporal-causality` telemetry.
(def +m19-close-tag+ "</think>")

(def (%m19-range-eq? (s : :string) (off : :fixnum) (target : :string) (len : :fixnum)) => :boolean
  (let lp ((j 0 :- :fixnum)) => :boolean
    (cond
      ((fx>= j len) #t)
      ((char=? (string-ref s (fx+ off j)) (string-ref target j)) (lp (fx+ j 1)))
      (else #f))))

(def (%m19-find-tag (s : :string) (start : :fixnum))
  (let ((n (string-length s)) (tlen 8))
    (let lp ((i start))
      (cond
        ((fx> (fx+ i tlen) n) #f)
        ((%m19-range-eq? s i +m19-close-tag+ tlen) i)
        (else (lp (fx+ i 1)))))))

(def (%m19-trailing-prefix-len (s : :string)) => :fixnum
  (let* ((n (string-length s))
         (max-k (fxmin 7 n)))
    (let lp ((k max-k))
      (cond
        ((fx<= k 0) 0)
        ((%m19-range-eq? s (fx- n k) +m19-close-tag+ k) k)
        (else (lp (fx- k 1)))))))

;; Returns `(values step-fn flush-fn stats-fn)`.
;; `(step-fn piece)` -> sanitized chunk string to emit now.
;; `(flush-fn)` -> any remaining buffered tail at end-of-stream.
(def (make-sse-m19-deecho-filter (initially-closed? : :boolean := #f))
  (let ((closed? initially-closed?)
        (carry "")
        (suppressed 0))
    (def (step-fn (piece : :string)) => :string
      (let* ((comb (if (fx> (string-length carry) 0) (string-append carry piece) piece))
             (n (string-length comb)))
        (let lp ((i 0) (out '()))
          (let ((pos (%m19-find-tag comb i)))
            (if pos
              (let ((before (substring comb i pos)))
                (if closed?
                  (begin
                    (ascent-think-post-close-echo-token? #t -1 -1 +m19-close-tag+)
                    (set! suppressed (fx+ suppressed 1))
                    (lp (fx+ pos 8) (if (fx> (string-length before) 0) (cons before out) out)))
                  (begin
                    (set! closed? #t)
                    (lp (fx+ pos 8) (cons +m19-close-tag+ (if (fx> (string-length before) 0) (cons before out) out))))))
              (let* ((rem (substring comb i n))
                     (plen (%m19-trailing-prefix-len rem))
                     (rlen (string-length rem))
                     (emit (if (fx> plen 0) (substring rem 0 (fx- rlen plen)) rem)))
                (set! carry (if (fx> plen 0) (substring rem (fx- rlen plen) rlen) ""))
                (apply string-append (reverse (if (fx> (string-length emit) 0) (cons emit out) out)))))))))
    (def (flush-fn) => :string
      (let ((rem carry))
        (set! carry "")
        rem))
    (def (stats-fn)
      (list (cons 'think-closed? closed?)
            (cons 'echoes-suppressed suppressed)))
    (values step-fn flush-fn stats-fn)))

(def (sanitize-http-dup-think-close (text : :string)) => :string
  (let-values (((step! flush! _stats) (make-sse-m19-deecho-filter #f)))
    (let ((a (step! text))
          (b (flush!)))
      (if (fx> (string-length b) 0) (string-append a b) a))))

(def (serve-sse-req! (st : server-state)
                     resp
                     (is-chat? : :boolean)
                     (req-id : :string)
                     (req : gen-req)
                     (plen : :fixnum)
                     c4-receipt
                     tool-spec
                     rf-spec
                     (include-usage? #f)
                     (stop-seqs '())
                     (on-complete-fn #f))
  => :void
  (using (s st :- server-state)
    (let-values (((m19-step! m19-flush! _m19-stats) (make-sse-m19-deecho-filter #f)))
      (let ((writer (begin-sse-stream! resp))
            (init-mode
             (cond
              ((and is-chat? tool-spec
                    (memq (tool-call-spec-mode tool-spec) '(required forced)))
               'tool)
              ((and is-chat? tool-spec (eq? (tool-call-spec-mode tool-spec) 'auto))
               'matching)
              (else 'prose)))
            (holdback (if (pair? stop-seqs) (%max-stop-holdback stop-seqs) 0))
            (sse-ms 0.0))
        (def (%emit-prose-chunk! txt)
          (let ((clean (m19-step! txt)))
            (when (fx> (string-length clean) 0)
              (let ((tw0 (now-s)))
                (write-sse-chunk! writer req-id clean s.model-name)
                (set! sse-ms (+ sse-ms (* (- (now-s) tw0) 1000.0)))))))
        (def (%flush-m19-tail!)
          (let ((tail (m19-flush!)))
            (when (fx> (string-length tail) 0)
              (let ((tw0 (now-s)))
                (write-sse-chunk! writer req-id tail s.model-name)
                (set! sse-ms (+ sse-ms (* (- (now-s) tw0) 1000.0)))))))
        (with-catch
          (lambda (_e) (%dfa-tools-record-fault! _e)
            (req-cancel! req)
            (void))
          (lambda ()
            (let sloop ((mode init-mode :- :symbol) (buf-pieces '() :- :list)
                        (pending "" :- :string) (stopped? #f :- :boolean))
              (let ((ev (req-pop-event-timeout! req 0.25)))
                (when ev
                  (cond
                   ((eq? (car ev) 'timeout)
                    (write-sse-keepalive! writer)
                    (sloop mode buf-pieces pending stopped?))
                   ((eq? (car ev) 'token)
                    (let ((piece (:- (cdr ev) :string)))
                      (cond
                       (stopped?
                        (sloop mode buf-pieces "" #t))
                       ((eq? mode 'tool)
                        (sloop 'tool (cons piece buf-pieces) pending #f))
                       ((eq? mode 'matching)
                        (let* ((nbuf (cons piece buf-pieces))
                               (joined (apply string-append (reverse nbuf)))
                               (st-sym (%auto-tool-prefix-state joined)))
                          (if (eq? st-sym 'prose)
                            (if (pair? stop-seqs)
                              (let ((sidx (find-earliest-stop-index joined stop-seqs)))
                                (if sidx
                                  (begin (%emit-prose-chunk! (substring joined 0 sidx))
                                         (sloop 'prose '() "" #t))
                                  (let ((jlen (string-length joined)))
                                    (if (fx> jlen holdback)
                                      (begin (%emit-prose-chunk! (substring joined 0 (fx- jlen holdback)))
                                             (sloop 'prose '() (substring joined (fx- jlen holdback) jlen) #f))
                                      (sloop 'prose '() joined #f)))))
                              (begin
                                (%emit-prose-chunk! joined)
                                (sloop 'prose '() "" #f)))
                            (sloop st-sym nbuf "" #f))))
                       ((pair? stop-seqs)
                        (let* ((comb (string-append pending piece))
                               (sidx (find-earliest-stop-index comb stop-seqs)))
                          (if sidx
                            (begin (%emit-prose-chunk! (substring comb 0 sidx))
                                   (sloop 'prose '() "" #t))
                            (let ((clen (string-length comb)))
                              (if (fx> clen holdback)
                                (begin (%emit-prose-chunk! (substring comb 0 (fx- clen holdback)))
                                       (sloop 'prose '() (substring comb (fx- clen holdback) clen) #f))
                                (sloop 'prose '() comb #f))))))
                       (else
                        (%emit-prose-chunk! piece)
                        (sloop 'prose buf-pieces "" #f)))))
                   ((eq? (car ev) 'done)
                    (let* ((info (cdr ev))
                           (reason (cdr (assq 'reason info)))
                           (text (cdr (assq 'text info)))
                           (n-gen (cdr (assq 'n-gen info)))
                           (ttl-p (assq 'ttl-cached info))
                           (cached-toks (fxmin (fxmax 0 plen)
                                               (fxmax 0 (if (and ttl-p (fixnum? (cdr ttl-p))) (cdr ttl-p) 0))))
                           (usage-obj (and include-usage?
                                           (hash ("prompt_tokens" plen)
                                                 ("completion_tokens" n-gen)
                                                 ("total_tokens" (fx+ plen n-gen))
                                                 ("prompt_tokens_details"
                                                  (hash ("cached_tokens" cached-toks))))))
                           (kont-meta (attach-dfa-meta!
                                        (build-kont-response-meta info plen c4-receipt sse-ms)
                                        info rf-spec)))
                    (let ((emitted-tools? #f))
                      (if (or (eq? mode 'tool) (eq? mode 'matching))
                        (let* ((raw-text (if (and (string? text) (fx> (string-length text) 0))
                                           text
                                           (apply string-append (reverse buf-pieces))))
                               (full-text (trim-at-stop-sequences raw-text stop-seqs))
                               (tcalls (extract-openai-tool-calls tool-spec req-id full-text)))
                          (if tcalls
                            (begin
                              (set! emitted-tools? #t)
                              (write-sse-tool-call-deltas! writer req-id s.model-name tcalls kont-meta usage-obj))
                            (begin
                              (%emit-prose-chunk! full-text)
                              (%flush-m19-tail!)
                              (write-sse-meta-chunk! writer req-id reason kont-meta s.model-name usage-obj))))
                        (begin
                          (when (and (not stopped?) (fx> (string-length pending) 0))
                            (%emit-prose-chunk! (trim-at-stop-sequences pending stop-seqs)))
                          (%flush-m19-tail!)
                          (write-sse-meta-chunk! writer req-id reason kont-meta s.model-name usage-obj)))
                      (write-sse-done! writer)
                      (when (and (procedure? on-complete-fn)
                                 (eq? reason 'stop)
                                 (not emitted-tools?)
                                 (string? text)
                                 (fx> (string-length text) 0))
                        (with-catch
                          (lambda (e)
                            (display (string-append "[dfa-tools] on-complete callback fault: "
                                                    (error-message e) "\n")
                                     (host-console-error-port)))
                          (lambda () (on-complete-fn reason text)))))))))))))))))

(def (serve-sync-req! (st : server-state)
                      resp
                      (is-chat? : :boolean)
                      (req-id : :string)
                      (req : gen-req)
                      (plen : :fixnum)
                      c4-receipt
                      tool-spec
                      rf-spec
                      (on-complete-fn #f))
  => :void
  (using (s st :- server-state)
    (let wait-done ()
      (let ((ev (req-pop-event! req)))
        (cond
         ((not ev)
          (write-openai-error! resp Internal-Server-Error
            "Request aborted before completion"
            "server_error"
            "aborted"))
         ((eq? (car ev) 'done)
          (let* ((info (cdr ev))
                 (reason (cdr (assq 'reason info)))
                 (raw-text (cdr (assq 'text info)))
                 (text (if (string? raw-text) (sanitize-http-dup-think-close raw-text) raw-text))
                 (n-gen (cdr (assq 'n-gen info)))
                 (kont-meta (attach-dfa-meta!
                              (build-kont-response-meta info plen c4-receipt 0.0)
                              info rf-spec))
                 (tcalls (and is-chat? tool-spec
                              (extract-openai-tool-calls tool-spec req-id text)))
                 (lp-p (assq 'logprob-entries info))
                 (lp-obj (and lp-p (pair? (cdr lp-p))
                              (build-openai-logprobs-obj is-chat? (cdr lp-p)))))
            (write-completion-response! resp is-chat? req-id s.model-name
                                        reason text plen n-gen kont-meta tcalls lp-obj)
            (when (and (procedure? on-complete-fn)
                       (eq? reason 'stop)
                       (not tcalls)
                       (string? text)
                       (fx> (string-length text) 0))
              (with-catch
                (lambda (e)
                  (display (string-append "[dfa-tools] on-complete callback fault: "
                                          (error-message e) "\n")
                           (host-console-error-port)))
                (lambda () (on-complete-fn reason text))))))
         (else (wait-done)))))))
