;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/decision-head-eval
;;; Feature:   Fail-closed Decision-Head request & score-bounds firewall,
;;;            lock-free Tier-Zero staged wire-ring lookup, double-checked
;;;            native `:std/sync/mutex-guard` Tier-One/Tier-Two evaluator, and
;;;            120Hz VSync-paced shutdown-interruptible autoregressive chat
;;;            execution.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO `:t`/`Any`.

(import (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 with-completion-fifo-gate)
        :std/sync/threads
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/objects
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-floor-gov?
                 substrate-floor-acquire-wave-borrow!
                 substrate-floor-release-wave-borrow!)
        (only-in :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
                 memory-governor-admit-allowed?
                 memory-governor-record-reject!
                 memory-governor-budget-mb
                 memory-governor-pressure-level)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
                 residency-wave-guard-execute!)
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/epistemic-wire-codec
        :tao3k/kontinuum/server/http-plane/decision-collapse-coordinator
        :tao3k/kontinuum/server/http-plane/decision-head-runtime
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools)

(export
  decision-head-clamp-vsync-chat-slice-us
  decision-head-sanitize-max-tokens
  decision-head-validate-request
  decision-head-score-bounds-valid?
  try-encode-decision-head-l0-wire-into-ring!
  try-evaluate-live-decision-head-zero-gpu!
  evaluate-live-decision-head-request!
  decision-head-generate-chat!)

(def +dh-vsync-min-slice-us+ 800)
(def +dh-vsync-max-slice-us+ 1500)
(def +dh-vsync-chat-check-stride+ 4)
(def +dh-max-chat-tokens+ (profile-max-chat-tokens 'generic))
(def +dh-max-options+     (profile-max-options 'generic))

;; Fail-closed finite `max_tokens` sanitizer preventing `+inf.0`/`+nan.0`
;; conversion crashes and unbounded mutex-hold DoS.
(def (decision-head-sanitize-max-tokens raw (default-toks : :fixnum := 48)) => :fixnum
  (if (and (real? raw) (finite? raw) (> raw 0))
    (let ((n (inexact->exact (floor raw))))
      (if (fixnum? n) (fxmax 1 (fxmin +dh-max-chat-tokens+ n)) +dh-max-chat-tokens+))
    default-toks))

;; Run `thunk` inside `memory-governor` admission +
;; `ResidencyWaveGuard` concave circuit-breaker gating + optional RAII
;; `MemoryFloorGovernor` `'model` wave-borrow. Calls `(on-deny)` if memory budget
;; is saturated, the host circuit breaker is OPEN, or the bound track is hibernated.
(def (%with-dh-gpu-admission! (on-deny : :procedure) (thunk : :procedure))
  (if (not (memory-governor-admit-allowed?))
    (begin
      (memory-governor-record-reject!)
      (on-deny))
    (let* ((bind (decision-head-runtime-floor-governor-binding))
           (fg   (and (pair? bind) (substrate-floor-gov? (car bind)) (car bind)))
           (mid  (if (and fg (symbol? (cdr bind))) (cdr bind) 'aux-decision)))
      (residency-wave-guard-execute!
        (lambda ()
          (let ((ok? (if fg (substrate-floor-acquire-wave-borrow! fg 'model mid) #t)))
            (if (not ok?)
              (begin
                (memory-governor-record-reject!)
                (on-deny))
              (unwind-protect
                (thunk)
                (when fg (substrate-floor-release-wave-borrow! fg 'model mid))))))
        (lambda (_deny)
          (memory-governor-record-reject!)
          (on-deny))
        #f
        mid))))

;; Pure 120Hz VSync chat micro-quantum clamp into `[800, 1500] us`.
(def (decision-head-clamp-vsync-chat-slice-us (raw-us : :fixnum)) => :fixnum
  (cond
    ((fx< raw-us +dh-vsync-min-slice-us+) +dh-vsync-min-slice-us+)
    ((fx> raw-us +dh-vsync-max-slice-us+) +dh-vsync-max-slice-us+)
    (else raw-us)))

(def (%valid-prob-threshold? v)
  (and (real? v)
       (let ((f (exact->inexact v)))
         (and (finite? f) (>= f 0.0) (<= f 1.0)))))

(def (%all-nonempty-strings? xs)
  (and (pair? xs)
       (let lp ((cur xs))
         (cond
           ((null? cur) #t)
           ((and (string? (car cur)) (fx> (string-length (car cur)) 0))
            (lp (cdr cur)))
           (else #f)))))

(def (%valid-state-field? raw-st)
  (cond
    ((string? raw-st) #t)
    ((hash-table? raw-st)
     (let ((a (json-get raw-st "anchor"))
           (d (json-get raw-st "delta")))
       (and (or (not a) (string? a))
            (or (not d) (string? d)))))
    (else #f)))

;; Fail-closed request validation firewall.
;; Returns `#f` when valid, or a descriptive error `:string` when invalid.
(def (decision-head-validate-request dreq)
  (if (not (hash-table? dreq))
    "decision_request must be a JSON object"
    (let ((raw-st   (json-get dreq "state"))
          (question (json-get dreq "question"))
          (options  (json-get dreq "options"))
          (min-conf (json-get dreq "min_confidence"))
          (seal-thr (json-get dreq "seal_threshold")))
      (cond
        ((not (%valid-state-field? raw-st))
         "decision_request.state must be a string or {anchor, delta} object")
        ((not (string? question))
         "decision_request.question must be a string")
        ((not (%all-nonempty-strings? options))
         "decision_request.options must be a non-empty list of non-empty strings")
        ((fx> (length options) +dh-max-options+)
         (string-append "decision_request.options exceeds maximum allowed cardinality ("
                        (number->string +dh-max-options+) ")"))
        ((and min-conf (not (%valid-prob-threshold? min-conf)))
         "decision_request.min_confidence must be a finite number in [0.0, 1.0]")
        ((and seal-thr (not (%valid-prob-threshold? seal-thr)))
         "decision_request.seal_threshold must be a finite number in [0.0, 1.0]")
        (else #f)))))

;; Fail-closed scorer output bounds predicate before vector/list indexing.
(def (decision-head-score-bounds-valid? (best-idx : :fixnum)
                                        (option-count : :fixnum)
                                        (prob-count : :fixnum)) => :boolean
  (and (fx> option-count 0)
       (fx>= best-idx 0)
       (fx< best-idx option-count)
       (fx< best-idx prob-count)))

(def (%f64vec->list v)
  (let ((n (f64vector-length v)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons (f64vector-ref v i) acc))))))

(def (%extract-state-arg raw-st)
  (if (hash-table? raw-st)
    (cons (or (json-get raw-st "anchor") "")
          (or (json-get raw-st "delta") ""))
    raw-st))

(def (%parse-dreq-fields dreq req-session-id)
  (let* ((state-a  (%extract-state-arg (json-get dreq "state")))
         (anchor-s (if (pair? state-a) (car state-a) state-a))
         (delta-s  (if (pair? state-a) (cdr state-a) ""))
         (question (json-get dreq "question"))
         (options  (json-get dreq "options"))
         (flabels  (json-get dreq "fact_labels"))
         (fids     (or (json-get dreq "fact_ids") flabels))
         (cone-msk (decision-collapse-fact-labels->cone-mask fids))
         (min-raw  (json-get dreq "min_confidence"))
         (min-conf (if (real? min-raw) (exact->inexact min-raw) 0.0))
         (seal-raw (json-get dreq "seal_threshold"))
         (seal-thr (and (real? seal-raw) (exact->inexact seal-raw)))
         (bypass?  (eq? (json-get dreq "bypass_l0") #t))
         (sid-raw  (or (json-get dreq "session_id") req-session-id))
         (sid      (and (string? sid-raw) (fx> (string-length sid-raw) 0) sid-raw))
         (reset?   (eq? (json-get dreq "reset_prefix") #t)))
    (values state-a anchor-s delta-s question options flabels cone-msk
            min-conf seal-thr bypass? sid reset?)))

(def (%build-fast-hit-openai-hash (rt : live-decision-head-runtime)
                                  (req-id : :string)
                                  (model-name : :string)
                                  (is-chat? : :boolean)
                                  (hkind : :string)
                                  hinfo flabels sid
                                  t-req0 l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
  (let* ((dt-ms   (* (- (now-s) t-req0) 1000.0))
         (win-lbl (and (list? flabels) (fx>= l0-win 0) (fx< l0-win (length flabels))
                       (list-ref flabels l0-win)))
         (dh-meta
          (hash ("tier" "l0-epistemic-decision-hit") ("gpu_invoked" #f) ("sealed_to_l0" #t) ("lockfree_tier_zero" #t)
                ("world_epoch" l0-wep) ("policy_epoch" l0-pol) ("cone_mask" l0-cone)
                ("head_kind" hkind) ("head_profile_id" (symbol->string (cdr (assq 'head-profile-id hinfo))))
                ("backend" (symbol->string (cdr (assq 'backend hinfo)))) ("device_mounted" (cdr (assq 'device-mounted? hinfo)))
                ("winner_index" l0-win) ("winner_probability" l0-p) ("winner_label" (or win-lbl l0-txt))
                ("logits" (if (f64vector? l0-lvec) (%f64vec->list l0-lvec) '()))
                ("head_gpu_ms" 0.0) ("total_ms" dt-ms) ("zero_copy_handoffs" 0) ("host_roundtrips" 0) ("lmhead_calls" 0)
                ("session_id" (or sid ""))
                ("fact_projection_mode" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)))))
         (choice (if is-chat?
                   (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" l0-txt))) ("finish_reason" "stop"))
                   (hash ("index" 0) ("text" l0-txt) ("finish_reason" "stop")))))
    (decision-head-runtime-record-fast-hit! rt dt-ms)
    (hash ("id" req-id) ("object" (if is-chat? "chat.completion" "text_completion")) ("created" (now-epoch-s))
          ("model" model-name) ("choices" (list choice))
          ("usage" (hash ("prompt_tokens" 0) ("completion_tokens" 0) ("total_tokens" 0)))
          ("kontinuum" (hash ("decision_head" dh-meta))))))

;; Lock-Free Tier-Zero Staged Wire Ring Fast Path (executes outside `rt.mu`).
;; Returns `(values hit? slot-idx buf len)`. When `hit?` and `slot-idx >= 0`,
;; the caller owns the exclusive wire-ring lease and MUST release it with
;; `(still-wire-ring-release-slot! ring slot-idx)`.
(def (try-encode-decision-head-l0-wire-into-ring! (rt : live-decision-head-runtime)
                                                  (req-id : :string)
                                                  (model-name : :string)
                                                  (is-chat? : :boolean)
                                                  (dreq :~ hash-table?)
                                                  (req-session-id #f)
                                                  (ring default-decision-hit-wire-ring))
  (if (or (live-decision-head-runtime-closed? rt)
          (decision-head-validate-request dreq))
    (values #f -1 #f -1)
    (begin
      (decision-head-runtime-sync-policy-epoch! rt)
      (let* ((head     (live-decision-head-runtime-head rt))
             (dc       (live-decision-head-runtime-collapse-slab rt))
             (hinfo    (decision-head-info head))
             (hkind    (symbol->string (cdr (assq 'head-kind hinfo))))
             (hprof    (symbol->string (cdr (assq 'head-profile-id hinfo))))
             (mounted? (and (cdr (assq 'device-mounted? hinfo)) #t)))
        (let-values (((_state-a anchor-s delta-s question options flabels cone-msk
                       min-conf _seal-thr bypass? sid _reset?)
                      (%parse-dreq-fields dreq req-session-id)))
          (if bypass?
            (values #f -1 #f -1)
            (let* ((pol-ep (epistemic-decision-collapse-policy-epoch dc))
                   (ckey   (decision-collapse-canonical-key
                             anchor-s delta-s question options model-name hkind pol-ep)))
              (let-values (((l0-hit? _l0-st l0-win l0-p l0-txt _l0-lvec l0-cone l0-wep l0-pol)
                            (epistemic-decision-collapse-lookup! dc ckey min-conf #f cone-msk)))
                (if (not l0-hit?)
                  (values #f -1 #f -1)
                  (let* ((win-lbl (or (and (list? flabels) (fx>= l0-win 0) (fx< l0-win (length flabels))
                                           (list-ref flabels l0-win))
                                      l0-txt))
                         (prob-bp (fxmax 0 (fxmin 10000 (inexact->exact (flround (fl* l0-p 10000.0))))))
                         (pmode   (symbol->string (active-serve-fact-projection-mode 'dfa-constrained))))
                    (let-values (((idx buf len)
                                  (encode-decision-hit-json-into-ring!
                                    ring is-chat? req-id model-name l0-txt (now-epoch-s)
                                    l0-wep l0-pol l0-cone hkind hprof mounted?
                                    l0-win prob-bp win-lbl (or sid "") pmode)))
                      (if (fx>= len 0)
                        (begin
                          (decision-head-runtime-record-fast-hit! rt 0.0)
                          (values #t idx buf len))
                        (values #f -1 #f -1)))))))))))))

;; Pure lock-free, 0-GPU Tier-0 collapse rescue helper.
;; Returns the certified OpenAI payload hash on L0 hit without acquiring `rt.mu`
;; or touching Metal/GPU, or `#f` on miss so callers can fail closed with HTTP 503
;; BEFORE committing HTTP 200 SSE headers under memory pressure / breaker OPEN.
(def (try-evaluate-live-decision-head-zero-gpu! (rt : live-decision-head-runtime)
                                                (req-id : :string)
                                                (model-name : :string)
                                                (is-chat? : :boolean)
                                                (dreq :~ hash-table?)
                                                (req-session-id #f))
  (if (or (live-decision-head-runtime-closed? rt)
          (decision-head-validate-request dreq))
    #f
    (begin
      (decision-head-runtime-sync-policy-epoch! rt)
      (let* ((t-req0 (now-s))
             (head   (live-decision-head-runtime-head rt))
             (dc     (live-decision-head-runtime-collapse-slab rt))
             (hinfo  (decision-head-info head))
             (hkind  (symbol->string (cdr (assq 'head-kind hinfo)))))
        (let-values (((_state-a anchor-s delta-s question options flabels cone-msk
                       min-conf _seal-thr bypass? sid _reset?)
                      (%parse-dreq-fields dreq req-session-id)))
          (if bypass?
            #f
            (let* ((pol-ep (epistemic-decision-collapse-policy-epoch dc))
                   (ckey   (decision-collapse-canonical-key
                             anchor-s delta-s question options model-name hkind pol-ep)))
              (let-values (((l0-hit? _l0-st l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
                            (epistemic-decision-collapse-lookup! dc ckey min-conf #f cone-msk)))
                (if l0-hit?
                  (%build-fast-hit-openai-hash rt req-id model-name is-chat? hkind hinfo flabels sid
                                               t-req0 l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
                  #f)))))))))

;; Pure socket-free live evaluator (Tier-Zero lock-free + Tier-One/Two owned-mutex).
(def (evaluate-live-decision-head-request! (rt : live-decision-head-runtime)
                                           (req-id : :string)
                                           (model-name : :string)
                                           (is-chat? : :boolean)
                                           (dreq :~ hash-table?)
                                           (req-session-id #f)
                                           (sse-writer #f))
  (when (live-decision-head-runtime-closed? rt)
    (error "live-decision-head-runtime is shut down"))
  (let ((verr (decision-head-validate-request dreq)))
    (when verr
      (decision-head-runtime-record-rejection! rt)
      (error verr)))
  (decision-head-runtime-sync-policy-epoch! rt)
  (let* ((t-req0 (now-s))
         (head   (live-decision-head-runtime-head rt))
         (dc     (live-decision-head-runtime-collapse-slab rt))
         (hinfo  (decision-head-info head))
         (hkind  (symbol->string (cdr (assq 'head-kind hinfo)))))
    (let-values (((state-a anchor-s delta-s question options flabels cone-msk
                   min-conf seal-thr bypass? sid reset?)
                  (%parse-dreq-fields dreq req-session-id)))
      (let* ((pol-ep (epistemic-decision-collapse-policy-epoch dc))
             (ckey   (decision-collapse-canonical-key
                       anchor-s delta-s question options model-name hkind pol-ep)))
        (let-values (((l0-hit? _l0-st l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
                      (if bypass?
                        (values #f 'bypass -1 0.0 "" #f 0 0 0)
                        (epistemic-decision-collapse-lookup! dc ckey min-conf #f cone-msk))))
          (if l0-hit?
            (%build-fast-hit-openai-hash rt req-id model-name is-chat? hkind hinfo flabels sid
                                         t-req0 l0-win l0-p l0-txt l0-lvec l0-cone l0-wep l0-pol)
            ;; REQ-DELC-66: Stage 1 acquires `rt.mu` ONLY for L1 scoring & L0 seal,
            ;; releasing `rt.mu` BEFORE Stage 2 off-lock sliced L2 escalation & SSE I/O.
            (let ((phase1
                   (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
                     (when (live-decision-head-runtime-closed? rt)
                       (error "live-decision-head-runtime is shut down"))
                     (decision-head-runtime-sync-policy-epoch! rt)
                     (let* ((sess    (live-decision-head-runtime-sess rt))
                            (pol-ep2 (epistemic-decision-collapse-policy-epoch dc))
                            (ckey2   (if (fx= pol-ep2 pol-ep) ckey
                                       (decision-collapse-canonical-key
                                         anchor-s delta-s question options model-name hkind pol-ep2))))
                       (let-values (((l0-hit2? _st2 l0-win2 l0-p2 l0-txt2 l0-lvec2 l0-cone2 l0-wep2 l0-pol2)
                                     (if bypass?
                                       (values #f 'bypass -1 0.0 "" #f 0 0 0)
                                       (epistemic-decision-collapse-lookup! dc ckey2 min-conf #f cone-msk))))
                         (if l0-hit2?
                           (cons 'hit
                                 (%build-fast-hit-openai-hash rt req-id model-name is-chat? hkind hinfo flabels sid
                                                              t-req0 l0-win2 l0-p2 l0-txt2 l0-lvec2 l0-cone2 l0-wep2 l0-pol2))
                           (if (or (live-decision-head-runtime-hibernated? rt) (not sess))
                             (begin
                               (decision-head-runtime-record-rejection! rt)
                               (error "memory_budget_exceeded: aux DecisionHead track is hibernated"))
                             (%with-dh-gpu-admission!
                               (lambda ()
                                 (decision-head-runtime-record-rejection! rt)
                                 (error "memory_budget_exceeded: DecisionHead GPU evaluation rejected by MemoryGovernor/FloorGovernor"))
                               (lambda ()
                                 (let* ((pcache   (and sid (decision-head-runtime-acquire-session-cache-locked! rt sid reset?)))
                                        (eval-wep (epistemic-decision-collapse-world-epoch dc))
                                        (eval-pol pol-ep2)
                                        (h0       (decision-head-handoff-stats))
                                        (zc0      (cdr (assq 'zero-copy-handoffs h0)))
                                        (hr0      (cdr (assq 'host-roundtrips h0)))
                                        (lm0      (cdr (assq 'lmhead-vocab-calls h0))))
                                   (let-values (((best-idx probs logits head-ms total-ms)
                                                 (decision-head-score-session!
                                                   head sess state-a question options pcache eval-wep eval-pol)))
                                     (unless (and (fixnum? best-idx)
                                                  (f64vector? probs)
                                                  (decision-head-score-bounds-valid?
                                                    best-idx (length options) (f64vector-length probs)))
                                       (decision-head-runtime-record-rejection! rt)
                                       (error "decision-head scorer returned out-of-bounds winner index" best-idx))
                                     (epistemic-decision-collapse-record-eval! dc)
                                     (let* ((win-opt  (list-ref options best-idx))
                                            (win-p    (f64vector-ref probs best-idx))
                                            (escal?   (and (> min-conf 0.0) (< win-p min-conf)))
                                            (auto-e?  (and escal? (eq? (json-get dreq "auto_escalate") #t)))
                                            (_esc     (when escal? (epistemic-decision-collapse-record-escalation! dc)))
                                            (sealed?  (and (not escal?)
                                                           (epistemic-decision-collapse-seal!
                                                             dc ckey2 cone-msk eval-wep eval-pol
                                                             best-idx win-p win-opt logits #f seal-thr)))
                                            (emt-raw  (json-get dreq "escalation_max_tokens"))
                                            (e-max    (decision-head-sanitize-max-tokens emt-raw +DCC-DEFAULT-ESCALATION-MAX-TOKENS+))
                                            (e-prompt (json-get dreq "escalation_prompt"))
                                            (ethk-raw (json-get dreq "enable_thinking"))
                                            (e-thk?   (if (boolean? ethk-raw) ethk-raw (active-serve-enable-thinking? #t))))
                                       (when auto-e?
                                         (decision-head-runtime-record-escalation! rt))
                                       (cons 'scored
                                             (vector pcache eval-wep eval-pol zc0 hr0 lm0
                                                     best-idx probs logits head-ms total-ms
                                                     win-opt win-p escal? auto-e? sealed?
                                                     e-max e-prompt e-thk?))))))))))))))
              (if (eq? (car phase1) 'hit)
                (cdr phase1)
                (let* ((v        (cdr phase1))
                       (pcache   (vector-ref v 0))
                       (eval-wep (vector-ref v 1))
                       (eval-pol (vector-ref v 2))
                       (zc0      (vector-ref v 3))
                       (hr0      (vector-ref v 4))
                       (lm0      (vector-ref v 5))
                       (best-idx (vector-ref v 6))
                       (probs    (vector-ref v 7))
                       (logits   (vector-ref v 8))
                       (head-ms  (vector-ref v 9))
                       (total-ms (vector-ref v 10))
                       (win-opt  (vector-ref v 11))
                       (win-p    (vector-ref v 12))
                       (escal?   (vector-ref v 13))
                       (auto-e?  (vector-ref v 14))
                       (sealed?  (vector-ref v 15))
                       (e-max    (vector-ref v 16))
                       (e-prompt (vector-ref v 17))
                       (e-thk?   (vector-ref v 18)))
                  (let-values (((out-txt l2-ptoks l2-saved l2-gen l2-ms)
                                (if auto-e?
                                  (decision-collapse-run-l2-escalation-sliced!
                                    (lambda (thunk)
                                      (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
                                        (thunk)))
                                    (lambda ()
                                      (if (or (live-decision-head-runtime-closed? rt)
                                              (live-decision-head-runtime-hibernated? rt)
                                              (not (memory-governor-admit-allowed?)))
                                        #f
                                        (live-decision-head-runtime-sess rt)))
                                    pcache state-a question options win-opt win-p
                                    eval-wep eval-pol e-thk? e-max e-prompt
                                    sse-writer req-id model-name is-chat?)
                                  (values win-opt 0 0 0 0.0))))
                    (let* ((tot-ms  (+ total-ms l2-ms))
                           (tier-s  (resolve-decision-tier-label auto-e? escal? (cdr (assq 'backend hinfo))))
                           (win-lbl (and (list? flabels) (fx< best-idx (length flabels)) (list-ref flabels best-idx)))
                           (h1      (decision-head-handoff-stats))
                           (pstats  (and pcache (decision-head-prefix-cache-stats pcache)))
                           (dh-meta
                            (hash ("tier" tier-s) ("gpu_invoked" #t) ("sealed_to_l0" sealed?)
                                  ("l2_escalated" auto-e?) ("l2_streamed" (and auto-e? (if sse-writer #t #f)))
                                  ("l2_prompt_tokens" l2-ptoks) ("l2_prefix_tokens_saved" l2-saved)
                                  ("l2_completion_tokens" l2-gen) ("l2_decode_ms" l2-ms)
                                  ("world_epoch" eval-wep) ("policy_epoch" eval-pol) ("cone_mask" cone-msk)
                                  ("head_kind" hkind)
                                  ("head_profile_id" (symbol->string (cdr (assq 'head-profile-id hinfo))))
                                  ("backend" (symbol->string (cdr (assq 'backend hinfo))))
                                  ("device_mounted" (cdr (assq 'device-mounted? hinfo)))
                                  ("winner_index" best-idx) ("winner_probability" win-p) ("winner_label" (or win-lbl win-opt))
                                  ("probabilities" (%f64vec->list probs)) ("logits" (%f64vec->list logits))
                                  ("head_gpu_ms" head-ms) ("total_ms" tot-ms)
                                  ("zero_copy_handoffs" (fx- (cdr (assq 'zero-copy-handoffs h1)) zc0))
                                  ("host_roundtrips" (fx- (cdr (assq 'host-roundtrips h1)) hr0))
                                  ("lmhead_calls" (fx- (cdr (assq 'lmhead-vocab-calls h1)) lm0))
                                  ("session_id" (or sid ""))
                                  ("prefix_hits" (if pstats (cdr (assq 'hits pstats)) 0))
                                  ("prefix_promotions" (if pstats (cdr (assq 'promotions pstats)) 0))
                                  ("prefix_tokens_saved" (if pstats (cdr (assq 'tokens-saved pstats)) 0))
                                  ("fact_projection_mode" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)))))
                           (choice
                            (if is-chat?
                              (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" out-txt))) ("finish_reason" "stop"))
                              (hash ("index" 0) ("text" out-txt) ("finish_reason" "stop")))))
                      (decision-head-runtime-record-slow-eval! rt head-ms tot-ms)
                      (hash ("id" req-id) ("object" (if is-chat? "chat.completion" "text_completion"))
                            ("created" (now-epoch-s)) ("model" model-name) ("choices" (list choice))
                            ("usage" (hash ("prompt_tokens" l2-ptoks) ("completion_tokens" l2-gen) ("total_tokens" (fx+ l2-ptoks l2-gen))))
                            ("kontinuum" (hash ("decision_head" dh-meta)))))))))))))))

(def (%messages->wire msgs)
  (apply string-append
         (map (lambda (m)
                (let ((r (or (and (hash-table? m) (json-get m "role")) "user"))
                      (c (or (and (hash-table? m) (json-get m "content")) "")))
                  (string-append "\x01;" r "\x02;" c)))
              msgs)))

;; Closed-guarded, 120Hz VSync-paced autoregressive chat generation (`REQ-DELC-63`).
;; Strictly ZERO lock-held network I/O and ZERO lock-held `thread-yield!`:
;;   - Stage 1 acquires `rt.mu` ONLY for state checks, zero-GPU CNL fast-path,
;;     or initial prompt prefill (`begin-chat`), then releases `rt.mu`.
;;   - Stage 2 (when streaming/decoding) runs `execute-decoupled-step-stream!`:
;;     each bounded slice (<= `+dh-vsync-chat-check-stride+` tokens) briefly
;;     acquires `rt.mu` + GPU admission to generate pieces into a lock-free
;;     `decoupled-sse-channel`, releases `rt.mu`, and drains TCP SSE chunks +
;;     VSync `thread-yield!` strictly OFF `rt.mu`.
(def (decision-head-generate-chat! (rt : live-decision-head-runtime)
                                   (req-id : :string)
                                   (model-name : :string)
                                   (is-chat? : :boolean)
                                   (stream? : :boolean)
                                   resp
                                   obj)
  (let* ((msgs (json-get obj "messages"))
         (et-raw (json-get obj "enable_thinking"))
         (enable-thinking? (if (boolean? et-raw) et-raw (active-serve-enable-thinking? #t)))
         (mt-raw (or (json-get obj "max_completion_tokens") (json-get obj "max_tokens")))
         (max-toks (decision-head-sanitize-max-tokens mt-raw 48))
         (sid-raw (json-get obj "session_id"))
         (build-reply-io
          (lambda (writer text ptoks n-gen proj zero-gpu?)
            (let* ((frame (and (delc-turn-projection? proj) (delc-turn-projection-frame proj)))
                   (led   (and (certified-temporal-frame? frame) (certified-temporal-frame-ledger frame)))
                   (kont  (hash ("decision_head_session" (or sid-raw "")) ("enable_thinking" enable-thinking?)
                                ("m19_deecho_active" #t) ("zero_gpu_short_circuit" zero-gpu?)
                                ("decoupled_lockfree_sse" #t)
                                ("delc_graph_kv" (and (delc-turn-projection? proj) (delc-projection-telemetry-hash proj)))
                                ("epistemic_backbone" (and (delc-turn-projection? proj) (epistemic-backbone-observe-and-telemetry! rt proj)))
                                ("temporal_frame" (and (certified-temporal-frame? frame) (certified-temporal-frame-telemetry-hash frame)))
                                ("epistemic_ledger" (and (context-ledger-state? led) (context-ledger-telemetry-hash led)))))
                   (usage (hash ("prompt_tokens" ptoks) ("completion_tokens" n-gen) ("total_tokens" (fx+ ptoks n-gen)))))
              (lambda ((ext-writer #f))
                (let ((w (or ext-writer writer)))
                  (if w
                    (begin (write-sse-meta-chunk! w req-id 'stop kont model-name usage 0 is-chat?) (write-sse-done! w))
                    (let ((choice (if is-chat?
                                    (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" text))) ("finish_reason" "stop"))
                                    (hash ("index" 0) ("text" text) ("finish_reason" "stop")))))
                      (write-json-response! resp OK
                        (hash ("id" req-id) ("object" (if is-chat? "chat.completion" "text_completion"))
                              ("created" (now-epoch-s)) ("model" model-name) ("choices" (list choice))
                              ("usage" usage) ("kontinuum" kont))))))))))
         (phase1
          (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
            (cond
              ((live-decision-head-runtime-closed? rt)
               (cons 'io
                     (lambda ()
                       (write-openai-error! resp Service-Unavailable
                         "DecisionHead runtime is shut down"
                         "server_error"
                         "decision_head_shut_down"))))
              ((or (live-decision-head-runtime-hibernated? rt)
                   (not (live-decision-head-runtime-sess rt)))
               (decision-head-runtime-record-rejection! rt)
               (cons 'io
                     (lambda ()
                       (write-openai-error! resp Service-Unavailable
                         "Aux DecisionHead track is hibernated under single-machine memory floor; failing closed"
                         "server_error"
                         "aux_track_hibernated"))))
              (else
               (let* ((_sync (decision-head-runtime-sync-policy-epoch! rt))
                      (sess (live-decision-head-runtime-sess rt))
                      (pcache  (and (string? sid-raw) (hash-get (live-decision-head-runtime-session-caches rt) sid-raw)))
                      (dc      (live-decision-head-runtime-collapse-slab rt))
                      (ep-chat? (and (not pcache) (eq? (json-get obj "epistemic_chat") #t) (list? msgs)))
                      (proj (and ep-chat?
                                 (delc-session-execute-chat-request!
                                   rt (live-decision-head-runtime-head rt) sess msgs obj)))
                      (cnl  (and (eq? (json-get obj "fast_audit_cnl") #t) (delc-turn-projection? proj)
                                 (delc-turn-projection-zero-gpu-cnl proj))))
                 (if (string? cnl)
                   (let ((emit-tail! (build-reply-io #f cnl 0 0 proj #t)))
                     (cons 'io
                           (lambda ()
                             (if stream?
                               (let ((writer (begin-sse-stream! resp)))
                                 (write-sse-chunk! writer req-id cnl model-name 0 is-chat?)
                                 (emit-tail! writer))
                               (emit-tail! #f)))))
                   (%with-dh-gpu-admission!
                     (lambda ()
                       (decision-head-runtime-record-rejection! rt)
                       (let ((bmb (memory-governor-budget-mb))
                             (plv (memory-governor-pressure-level)))
                         (cons 'io
                               (lambda ()
                                 (write-openai-error! resp Service-Unavailable
                                   "Unified memory budget critically saturated or aux model hibernated; failing closed"
                                   "server_error"
                                   "memory_budget_exceeded"
                                   #f
                                   `(("budget_mb" . ,bmb)
                                     ("pressure_level" . ,plv)))))))
                     (lambda ()
                       (let ((ptoks
                              (cond
                                (pcache
                                 (let ((wire (if (list? msgs) (%messages->wire msgs) (string-append "\x01;user\x02;" (or (json-get obj "prompt") "Hello")))))
                                   (let-values (((tot _sv) (decision-head-prefix-cache-continue-chat! pcache wire enable-thinking? (epistemic-decision-collapse-world-epoch dc) (epistemic-decision-collapse-policy-epoch dc))))
                                     tot)))
                                ((delc-turn-projection? proj)
                                 (model-session-begin-chat-ex! sess (%messages->wire (delc-turn-projection-frontier-msgs proj)) enable-thinking?))
                                (else
                                 (let ((wire (if (list? msgs) (%messages->wire msgs) (string-append "\x01;user\x02;" (or (json-get obj "prompt") "Hello")))))
                                   (model-session-begin-chat-ex! sess wire enable-thinking?))))))
                         (cons 'decode (vector ptoks proj))))))))))))
    (cond
      ((and (pair? phase1) (eq? (car phase1) 'io) (procedure? (cdr phase1)))
       ((cdr phase1)))
      ((and (pair? phase1) (eq? (car phase1) 'decode))
       (let* ((st      (cdr phase1))
              (ptoks   (vector-ref st 0))
              (proj    (vector-ref st 1))
              (out-u8  (make-u8vector 256 0))
              (meta4   (make-u32vector 4 0))
              (writer  (and stream? (begin-sse-stream! resp)))
              (vguard  (default-vsync-pre-wave-guard))
              (ch      (create-decoupled-sse-channel (fxmax 64 max-toks)))
              (parts   '())
              (n-gen   0))
         (let-values (((deecho-step! deecho-flush! _deecho-st) (make-sse-m19-deecho-filter (not enable-thinking?))))
           (execute-decoupled-step-stream!
             ch
             max-toks
             (lambda (channel cur-step)
               (let ((slice-t0 (now-s)))
                 (with-completion-fifo-gate (live-decision-head-runtime-mu rt)
                   (let ((live-sess (live-decision-head-runtime-sess rt)))
                     (if (or (live-decision-head-runtime-closed? rt)
                             (live-decision-head-runtime-hibernated? rt)
                             (not live-sess)
                             (not (memory-governor-admit-allowed?)))
                       (values #f #f 0)
                       (%with-dh-gpu-admission!
                         (lambda () (values #f #f 0))
                         (lambda ()
                           (let ((slice-lim (fxmin +dh-vsync-chat-check-stride+ (fx- max-toks cur-step))))
                             (let lp ((k 0) (cont? #t))
                               (if (or (not cont?) (fx>= k slice-lim))
                                 (let* ((now-t   (now-s))
                                        (elap-us (fxmax 1 (inexact->exact (flround (fl* (fl- now-t slice-t0) 1000000.0)))))
                                        (clamped (decision-head-clamp-vsync-chat-slice-us elap-us))
                                        (last-us (live-decision-head-runtime-last-chat-slice-us rt))
                                        (verdict (and (vsync-pre-wave-guard? vguard)
                                                      (vsync-pre-wave-admit! vguard clamped last-us #f)))
                                        (yield?  (or (fx> elap-us +dh-vsync-max-slice-us+)
                                                     (and verdict (not (eq? verdict 'admit))))))
                                   (decision-head-runtime-record-chat-slice! rt clamped yield?)
                                   (values cont? yield? k))
                                 (let ((plen (model-session-next-piece! live-sess 0.0 (fx+ 100 (fx+ cur-step k)) out-u8 meta4)))
                                   (if (and (fx>= plen 0) (fx= (u32vector-ref meta4 1) 0))
                                     (let ((clean (deecho-step! (if (fx> plen 0) (utf8->string (subu8vector out-u8 0 plen)) ""))))
                                       (set! n-gen (fx+ n-gen 1))
                                       (when (fx> (string-length clean) 0)
                                         (set! parts (cons clean parts))
                                         (decoupled-sse-enqueue-chunk! channel 'delta clean))
                                       (lp (fx+ k 1) #t))
                                     (lp k #f)))))))))))))
             (lambda (chunk)
               (let ((kind (decoupled-sse-chunk-kind chunk))
                     (pay  (decoupled-sse-chunk-payload chunk)))
                 (cond
                   ((and (eq? kind 'delta) (string? pay))
                    (when writer (write-sse-chunk! writer req-id pay model-name 0 is-chat?)))
                   ((eq? kind 'done)
                    (let ((tail (deecho-flush!)))
                      (when (fx> (string-length tail) 0)
                        (set! parts (cons tail parts))
                        (when writer (write-sse-chunk! writer req-id tail model-name 0 is-chat?))))
                    ((build-reply-io writer (apply string-append (reverse parts)) ptoks n-gen proj #f))))))
             (lambda (_final-step) #f))))))))
