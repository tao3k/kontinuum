;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   CausalIrServingExecutor
;;;
;;; Guarded prefix-anchored device micro-operators (Semantic Lifter, Quotient-
;;; Projected Residual Scorer, Counterfactual Abduction Ping-Pong, Hybrid
;;; Proof-First Renderer) and live OpenAI HTTP/SSE entrypoint converged
;;; directly onto native Gerbil `std/ops/completion-gate` (`with-completion-fifo-gate`)
;;; with fail-closed payload bounds validation and unwind-safe SSE streams.
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO raw `mutex-lock!` calls.

(import :std/format
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 with-completion-fifo-gate)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-floor-gov?
                 substrate-floor-aux-track-binding)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
                 residency-wave-guard-execute!
                 residency-wave-guard-circuit-breaker)
        (only-in :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
                 memory-governor-admit-allowed?
                 memory-governor-record-reject!
                 memory-governor-budget-mb
                 memory-governor-pressure-level)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/types
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/objects
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/http-plane/causal-abduction-bridge
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-codec
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-state
        :tao3k/kontinuum/server/http-plane/features/causal-operator/types
        :tao3k/kontinuum/server/http-plane/features/causal-operator/objects
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +cir-unified-root-sys+
  cir-begin-chat-root-slot-locked!
  cir-decode-short-locked!
  cir-lift-nl-prose-via-device!
  cir-run-device-residual-scorer!
  cir-render-proof-via-device!
  causal-ir-sse-done-fault-count
  reset-causal-ir-sse-done-fault-count!
  try-serve-causal-ir-request!)

(declare (block) (standard-bindings) (extended-bindings))

(def %cir-sse-done-faults-box (make-atomic-fxbox 0))

(def (causal-ir-sse-done-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %cir-sse-done-faults-box (memory-order acquire)) :fixnum))

(def (reset-causal-ir-sse-done-fault-count!) => :void
  (atomic-fxbox-set! %cir-sse-done-faults-box 0 (memory-order release))
  (void))

(def (%now-ms) (* (host-clock-now-s) 1000.0))

;; Guard every Causal-IR device operator (Lifter, Abductor, Residual Scorer,
;; Hybrid Renderer) behind `memory-governor-admit-allowed?` and
;; `residency-wave-guard-execute!` (concave circuit-breaker fencing +
;; `MemoryFloorGovernor` wave-borrow + Dekker track-switcher fence).
;; Pure symbolic Tier-0 / Proof-AST CNL paths remain 100% 0-GPU.
(def (%with-cir-gpu-admission! (on-deny : :procedure) (thunk : :procedure))
  (if (not (memory-governor-admit-allowed?))
    (begin
      (memory-governor-record-reject!)
      (on-deny))
    (let* ((bind (substrate-floor-aux-track-binding))
           (fg   (and (pair? bind) (substrate-floor-gov? (car bind)) (car bind)))
           (mid  (and fg (symbol? (cdr bind)) (cdr bind)))
           (cb   (residency-wave-guard-circuit-breaker)))
      (if (or fg cb)
        (residency-wave-guard-execute!
          thunk
          (lambda (_reason)
            (memory-governor-record-reject!)
            (on-deny))
          fg
          (or mid 'aux-decision))
        (thunk)))))

;; Dynamically compiled fallback root system prompt from `DeclarativeCausalOperator`
;; (ZERO hardcoded domain strings in executor!).
(def +cir-unified-root-sys+
  (schema-compile-system-prompt (causal-ir-compat-incident-schema)))

;; Content-addressed Star-Root prefix restore/seed (`REQ-DELC-60`).
;; Delegates strictly to `star-root-pool-begin-chat-locked!` (keyed by `schema-digest`,
;; using official `model-session-last-prompt-ids` & `model-session-next-input-tok` —
;; ZERO raw `(vector-ref sess ...)` indexing!).
(def (cir-begin-chat-root-slot-locked! sess (mc : cir-device-cache) full-wire
                                       (schema #f))
  (let* ((eff-schema (if (declarative-operator-schema? schema)
                       schema
                       (causal-ir-compat-incident-schema)))
         (sr-pool    (cir-device-cache-star-root-pool mc))
         (root-sys   (schema-compile-system-prompt eff-schema))
         (digest     (declarative-operator-schema-schema-digest eff-schema)))
    (let-values (((tot saved)
                  (star-root-pool-begin-chat-locked!
                    sess sr-pool (cir-device-cache-active? mc) digest root-sys full-wire)))
      (when (fx> saved 0)
        (cir-device-cache-record-root-hit! mc saved))
      (values tot saved))))

;; Bounded short decode loop with de-echo filter and optional early-stop predicate.
(def (cir-decode-short-locked! sess max-toks (stop-pred #f) (writer #f) (req-id "") (model-name "") (is-chat? #t))
  (let ((out-u8 (make-u8vector 256 0))
        (meta4  (make-u32vector 4 0))
        (parts  '())
        (acc    "")
        (n-gen  0))
    (let-values (((deecho-step! deecho-flush! _st) (make-sse-m19-deecho-filter #t)))
      (let lp ((step 0))
        (when (fx< step max-toks)
          (let ((plen (model-session-next-piece! sess 0.0 (fx+ 300 step) out-u8 meta4)))
            (when (fx>= plen 0)
              (let* ((is-eos? (not (fx= (u32vector-ref meta4 1) 0)))
                     (raw-s   (if (fx> plen 0) (utf8->string (subu8vector out-u8 0 plen)) "")))
                (unless is-eos?
                  (let ((clean (deecho-step! raw-s)))
                    (set! n-gen (fx+ n-gen 1))
                    (when (fx> (string-length clean) 0)
                      (set! parts (cons clean parts))
                      (set! acc (string-append acc clean))
                      (when writer
                        (write-sse-chunk! writer req-id clean model-name 0 is-chat?)))
                    (unless (and (procedure? stop-pred) (stop-pred acc))
                      (lp (fx+ step 1))))))))))
      (let ((tail (deecho-flush!)))
        (when (fx> (string-length tail) 0)
          (set! parts (cons tail parts))
          (set! acc (string-append acc tail))
          (when writer
            (write-sse-chunk! writer req-id tail model-name 0 is-chat?))))
      (values acc n-gen))))

;; Declarative schema-driven, injection-resistant, ambiguity-preserving device
;; semantic lifter (`REQ-DELC-60`). Zero hardcoded domain vocabulary!
(def (cir-lift-nl-prose-via-device! sess mu (mc : cir-device-cache) (prose : :string)
                                    (w : causal-world) (vt : :fixnum) (schema #f))
  (let* ((t0         (%now-ms))
         (eff-schema (if (declarative-operator-schema? schema)
                       schema
                       (causal-ir-compat-incident-schema)))
         (root-sys   (schema-compile-system-prompt eff-schema))
         (wire       (format "%a\x01;user\x02;MODE=LIFT\n<incident>%a</incident>\nTelemetry:"
                             root-sys prose))
         (stop-fn    (schema-compile-lift-stop-predicate eff-schema)))
    (let-values (((raw ptoks saved gtoks)
                  (with-completion-fifo-gate mu
                    (let-values (((tot sv) (cir-begin-chat-root-slot-locked! sess mc wire eff-schema)))
                      (let-values (((txt ng) (cir-decode-short-locked! sess 24 stop-fn)))
                        (values txt tot sv ng))))))
      (let* ((outcome    (schema-parse-structured-lift-line eff-schema raw vt))
             (res-spoofs 0))
        (for-each
          (lambda (rp)
            (when (eq? (causal-world-set-resource! w (car rp) (cdr rp) 'nl-lifter-hypothesis)
                       'authority-conflict-blocked)
              (set! res-spoofs (fx+ res-spoofs 1))))
          (declarative-lifter-outcome-resources outcome))
        (let* ((sfloor (let ((sf (declarative-operator-schema-safety-floor eff-schema)))
                         (if (pair? sf) sf +cir-default-safety-floor+)))
               (rep    (causal-world-apply-lifter-patch!
                         w (list (cons 'constraints sfloor)
                                 (cons 'facts (declarative-lifter-outcome-facts outcome))
                                 (cons 'assumptions (declarative-lifter-outcome-assumptions outcome)))))
               (rep-ex (cons (cons 'ambiguous-belief-branches
                                   (declarative-lifter-outcome-belief-branches outcome))
                             rep)))
          (values raw rep-ex res-spoofs ptoks saved gtoks (- (%now-ms) t0)))))))

;; Prefix-anchored quotient-projected device residual scorer protected by
;; native `:std/sync/mutex-guard`.
(def (cir-run-device-residual-scorer! head sess mu (mc : cir-device-cache) (w : causal-world) (actions : :list)
                                      (vt : :fixnum) (egress-cap : :real)
                                      state-arg (question-txt : :string))
  (let ((head-ms 0.0)
        (gpu-ms  0.0)
        (probs-out '())
        (pcache (cir-device-cache-residual-pcache mc)))
    (let ((sel
           (causal-project-residual-oracle
             w actions vt
             (lambda (_w feas)
               (if (fx< (length feas) 2)
                 0
                 (let ((opt-labels (map causal-action-label feas)))
                   (with-completion-fifo-gate mu
                     (let-values (((best-idx probs _logits hms tms)
                                   (decision-head-score-session!
                                     head sess state-arg question-txt opt-labels pcache
                                     (causal-world-epoch w) 1)))
                       (set! head-ms hms)
                       (set! gpu-ms tms)
                       (set! probs-out (f64vector->list probs))
                       best-idx)))))
             egress-cap)))
      (let* ((pstats (and (decision-head-prefix-cache? pcache) (decision-head-prefix-cache-stats pcache)))
             (phits  (if pstats (cdr (assq 'hits pstats)) 0))
             (psaved (if pstats (cdr (assq 'tokens-saved pstats)) 0)))
        (values sel head-ms gpu-ms probs-out phits psaved)))))

;; Proof-first hybrid SSE + schema-keyed Star-Root compact device renderer with
;; Proof-AST invariant post-verification (`REQ-DELC-60`).
;; Decodes into memory under `mu`, verifies no pruned action is endorsed, and
;; flushes SSE network writes strictly outside `mu` (falling back fail-closed to
;; 0-GPU `causal-plan-render-cnl` on any invariant violation).
(def (cir-render-proof-via-device! sess mu (mc : cir-device-cache) (plan : causal-dag-plan)
                                   (max-toks : :fixnum) (writer #f) (req-id "") (model-name "")
                                   (is-chat? #t) (schema #f))
  (let* ((t0         (%now-ms))
         (eff-schema (if (declarative-operator-schema? schema)
                       schema
                       (causal-ir-compat-incident-schema)))
         (root-sys   (schema-compile-system-prompt eff-schema))
         (hdr        (cir-certified-sse-header plan))
         (_          (when writer (write-sse-chunk! writer req-id hdr model-name 0 is-chat?)))
         (ttft-ms    (- (%now-ms) t0))
         (digest     (cir-compact-proof-digest plan))
         (wire       (format "%a\x01;user\x02;MODE=RENDER\n%a" root-sys digest))
         (lim        (cir-clamp-render-tokens max-toks))
         (stop-fn    (lambda (acc)
                       (or (cir-str-contains-ci? acc "\n")
                           (and (fx> (string-length acc) 40)
                                (char=? (string-ref acc (fx- (string-length acc) 1)) #\.))))))
    (let-values (((raw-body ptoks saved gtoks)
                  (with-completion-fifo-gate mu
                    (let-values (((tot sv) (cir-begin-chat-root-slot-locked! sess mc wire eff-schema)))
                      (let-values (((b ng) (cir-decode-short-locked! sess lim stop-fn #f "" "" is-chat?)))
                        (values b tot sv ng))))))
      (let* ((verdict (schema-verify-rendered-text-invariants plan raw-body))
             (body    (if (render-invariant-verdict-valid? verdict)
                        raw-body
                        (causal-plan-render-cnl plan #f #f))))
        (when (and writer (fx> (string-length body) 0))
          (write-sse-chunk! writer req-id body model-name 0 is-chat?))
        (values (string-append hdr body) ptoks saved gtoks ttft-ms (- (%now-ms) t0))))))

;; Sealed live HTTP/SSE entrypoint for `/v1/chat/completions` & `/v1/completions`.
(def (try-serve-causal-ir-request! resp
                                   (is-chat? : :boolean)
                                   (stream? : :boolean)
                                   (req-id : :string)
                                   (model-name : :string)
                                   obj
                                   rt
                                   (head-fn : :procedure)
                                   (sess-fn : :procedure)
                                   (mu-fn : :procedure)) => :boolean
  (let ((cir (and (hash-table? obj) (json-get obj "causal_ir"))))
    (if (not (hash-table? cir))
      #f
      (let ((user-prose (cir-extract-user-prose obj)))
        (let-values (((bounds-ok? reject-reason) (causal-ir-validate-request-bounds cir user-prose)))
          (if (not bounds-ok?)
            (begin
              (causal-ir-record-payload-reject!)
              (write-openai-error! resp Bad-Request
                                   (or reject-reason "causal_ir payload violates safety bounds")
                                   "invalid_request_error"
                                   "causal_ir_payload_bounds_violation")
              #t)
            (let* ((t0 (%now-ms))
                   (w  (if (eq? (json-get cir "reset_world") #t)
                         (causal-ir-reset-world-for-runtime! rt)
                         (causal-ir-world-for-runtime rt)))
                   (vt         (cir-int (json-get cir "vt") 1000))
                   (egress-cap (cir-finite-nonneg-real (json-get cir "egress_cap") 10.0))
                   (nl-auto?   (eq? (json-get cir "nl_auto_loop") #t))
                   (active-schema (or (parse-domain-schema-json (json-get cir "domain_schema"))
                                      (causal-ir-compat-incident-schema)))
                   (active-root-sys (schema-compile-system-prompt active-schema))
                   ;; Default to 0-GPU Proof-AST CNL rendering even when `nl_auto_loop: true`;
                   ;; neural prose rendering is strictly opt-in via `render_mode` or `render_nl: true`.
                   (render-mode (cir-sym (json-get cir "render_mode")
                                         (if (eq? (json-get cir "render_nl") #t) 'device-hybrid 'proof-ast)))
                   (abduct-mode (cir-sym (json-get cir "abduction_mode") 'none))
                   (res-mode   (cir-sym (json-get cir "residual_mode") 'none))
                   (max-toks   (let ((m (or (json-get obj "max_completion_tokens") (json-get obj "max_tokens"))))
                                 (if (and (integer? m) (exact? m) (fx> m 0)) (fxmin m 256) 32)))
                   (head       (head-fn rt))
                   (mu         (mu-fn rt))
                   (gpu-used?  #f) (gpu-denied? #f) (ptoks 0) (gtoks 0)
                   (lifter-raw #f) (lifter-ms 0.0) (lifter-saved 0) (lifter-sc? #f) (lifter-bws '())
                   (render-ms 0.0) (render-saved 0) (ttft-ms 0.0)
                   (residual-ms 0.0) (residual-sel #f) (residual-probs '()) (residual-phits 0) (residual-psaved 0)
                   (belief-rep #f) (abduct-rep #f) (abduct-raw '()) (abduct-ms 0.0) (abduct-saved 0))
              (let-values (((lifter-rep distill-st lattice-steps res-spoofs) (cir-apply-world-mutations! w cir)))
                (when (and nl-auto? (fx> (string-length user-prose) 0))
                  (if (and (not (eq? (json-get cir "force_lifter") #t))
                           (causal-ir-telemetry-slots-grounded? w vt active-schema))
                    (begin
                      (set! lifter-sc? #t)
                      (causal-ir-record-lifter-short-circuit!))
                    (when (sess-fn rt)
                      (%with-cir-gpu-admission!
                        (lambda () (set! gpu-denied? #t))
                        (lambda ()
                          (let ((live-s (sess-fn rt)))
                            (if (not live-s)
                              (set! gpu-denied? #t)
                              (let ((live-mc (causal-ir-device-cache-for-runtime rt live-s)))
                                (set! gpu-used? #t)
                                (let-values (((raw lrep rspoof lp lsv lg lms)
                                              (cir-lift-nl-prose-via-device!
                                                live-s mu live-mc user-prose w vt active-schema)))
                                  (set! lifter-raw raw) (set! lifter-rep lrep)
                                  (let ((abw (and (pair? lrep) (assq 'ambiguous-belief-branches lrep))))
                                    (when (and (pair? abw) (list? (cdr abw)))
                                      (set! lifter-bws (cdr abw))))
                                  (set! res-spoofs (fx+ res-spoofs rspoof))
                                  (set! lifter-ms lms) (set! lifter-saved lsv)
                                  (set! ptoks (fx+ ptoks lp)) (set! gtoks (fx+ gtoks lg)))))))))))
                (if gpu-denied?
                  (begin
                    (write-openai-error! resp Service-Unavailable
                      "Unified memory budget saturated or aux decision track hibernated; failing closed before device Lifter"
                      "server_error"
                      "memory_budget_exceeded"
                      #f
                      `(("budget_mb" . ,(memory-governor-budget-mb))
                        ("pressure_level" . ,(memory-governor-pressure-level))))
                    #t)
                  (let* ((raw-acts (json-get cir "actions"))
                         (actions  (if (list? raw-acts) (filter causal-action? (map cir-parse-action raw-acts)) '()))
                         (bws      (append (causal-ir-parse-belief-worlds (json-get cir "belief_worlds"))
                                           lifter-bws))
                         (t-ir0    (%now-ms))
                         (plan     (causal-plan-action-dag w actions vt egress-cap))
                         (_bw      (when (pair? bws)
                                     (set! belief-rep (causal-solve-belief-worlds w bws actions vt egress-cap))))
                         (ir-ms    (- (%now-ms) t-ir0)))
                    (when (and (memq abduct-mode '(device metal)) (sess-fn rt) (pair? (causal-dag-plan-conflict-set plan)))
                      (%with-cir-gpu-admission!
                        (lambda () (set! gpu-denied? #t))
                        (lambda ()
                          (let ((live-s (sess-fn rt)))
                            (if (not live-s)
                              (set! gpu-denied? #t)
                              (let ((live-mc (causal-ir-device-cache-for-runtime rt live-s))
                                    (pending-wire #f))
                                (set! gpu-used? #t)
                                ;; Minimal device lock scope: acquire `mu` ONLY around each round's
                                ;; device prefill+decode; release `mu` during Tier-0/PCC verification!
                                (let-values (((arep araw ap asv ag ams)
                                              (causal-run-metal-abduction-ping-pong!
                                                w plan actions vt egress-cap active-root-sys
                                                (lambda (wire)
                                                  (set! pending-wire wire)
                                                  (values 0 0))
                                                (lambda (lim sp)
                                                  (with-completion-fifo-gate mu
                                                    (let ((cur-s (sess-fn rt)))
                                                      (if (not cur-s)
                                                        (values "" 0)
                                                        (let-values (((_tot _sv)
                                                                      (cir-begin-chat-root-slot-locked!
                                                                        cur-s live-mc (or pending-wire "") active-schema)))
                                                          (cir-decode-short-locked! cur-s lim sp))))))
                                                2
                                                active-schema)))
                                  (set! abduct-rep arep) (set! abduct-raw araw)
                                  (set! abduct-ms ams) (set! abduct-saved asv)
                                  (set! ptoks (fx+ ptoks ap)) (set! gtoks (fx+ gtoks ag)))))))))
                    (when (and (not gpu-denied?) (eq? res-mode 'decision-head) head (sess-fn rt) (pair? actions))
                      (let-values (((feas _confs) (causal-feasible-quotient w actions vt egress-cap)))
                        (when (fx>= (length feas) 2)
                          (%with-cir-gpu-admission!
                            (lambda () (set! gpu-denied? #t))
                            (lambda ()
                              (let ((live-s (sess-fn rt)))
                                (if (not live-s)
                                  (set! gpu-denied? #t)
                                  (let* ((live-mc (causal-ir-device-cache-for-runtime rt live-s))
                                         (r-anc (json-get cir "residual_anchor"))
                                         (r-del (json-get cir "residual_delta"))
                                         (r-st  (if (and (string? r-anc) (string? r-del))
                                                  (cons r-anc r-del)
                                                  (or (and (string? (json-get cir "residual_state")) (json-get cir "residual_state"))
                                                      (cir-compact-proof-digest plan))))
                                         (r-q   (or (and (string? (json-get cir "residual_question")) (json-get cir "residual_question"))
                                                    user-prose)))
                                    (set! gpu-used? #t)
                                    (let-values (((sel _hms gms probs ph ps)
                                                  (cir-run-device-residual-scorer!
                                                    head live-s mu live-mc w actions vt egress-cap r-st r-q)))
                                      (set! residual-sel sel) (set! residual-ms gms)
                                      (set! residual-probs probs) (set! residual-phits ph) (set! residual-psaved ps))))))))))
                    (if gpu-denied?
                      (begin
                        (write-openai-error! resp Service-Unavailable
                          "Unified memory budget saturated or aux decision track hibernated; failing closed before device operator"
                          "server_error"
                          "memory_budget_exceeded"
                          #f
                          `(("budget_mb" . ,(memory-governor-budget-mb))
                            ("pressure_level" . ,(memory-governor-pressure-level))))
                        #t)
                      (let* ((writer (and stream? (begin-sse-stream! resp)))
                             (sse-finished? #f)
                             (fallback-cnl!
                               (lambda ()
                                 (let* ((tr0 (%now-ms))
                                        (cnl (causal-plan-render-cnl plan belief-rep abduct-rep)))
                                   (when writer (write-sse-chunk! writer req-id cnl model-name 0 is-chat?))
                                   (set! render-ms (- (%now-ms) tr0))
                                   (set! ttft-ms (- (%now-ms) t0))
                                   cnl))))
                        (unwind-protect
                          (let* ((out-text
                                  (if (and (memq render-mode '(device-hybrid metal-hybrid)) (sess-fn rt))
                                    (%with-cir-gpu-admission!
                                      fallback-cnl!
                                      (lambda ()
                                        (let ((live-s (sess-fn rt)))
                                          (if (not live-s)
                                            (fallback-cnl!)
                                            (let ((live-mc (causal-ir-device-cache-for-runtime rt live-s)))
                                              (set! gpu-used? #t)
                                              (let-values (((rtxt rp rsv rg rttft rms)
                                                            (cir-render-proof-via-device!
                                                              live-s mu live-mc plan max-toks writer req-id model-name is-chat? active-schema)))
                                                (set! render-ms rms) (set! render-saved rsv) (set! ttft-ms rttft)
                                                (set! ptoks (fx+ ptoks rp)) (set! gtoks (fx+ gtoks rg))
                                                rtxt))))))
                                    (fallback-cnl!)))
                             (total-ms (- (%now-ms) t0))
                             (cir-meta
                              (hash ("engine" "bitemporal-causal-ir")
                                    ("schema_id" (symbol->string (declarative-operator-schema-schema-id active-schema)))
                                    ("schema_digest" (declarative-operator-schema-schema-digest active-schema))
                                    ("plan_status" (symbol->string (causal-dag-plan-status plan)))
                                    ("bound_world_epoch" (causal-dag-plan-bound-world-epoch plan))
                                    ("vt" vt)
                                    ("waves" (map (lambda (wv) (map symbol->string wv)) (causal-dag-plan-waves plan)))
                                    ("cones" (map (lambda (cn) (map symbol->string cn)) (causal-dag-plan-cones plan)))
                                    ("pruned_unsat_count" (length (causal-dag-plan-conflict-set plan)))
                                    ("gpu_invoked" gpu-used?)
                                    ("nl_auto_loop" nl-auto?)
                                    ("causal_ir_ms" ir-ms)
                                    ("lifter_ms" lifter-ms)
                                    ("lifter_prefix_saved" lifter-saved)
                                    ("residual_ms" residual-ms)
                                    ("residual_prefix_hits" residual-phits)
                                    ("residual_prefix_tokens_saved" residual-psaved)
                                    ("render_ms" render-ms)
                                    ("render_prefix_saved" render-saved)
                                    ("ttft_ms" ttft-ms)
                                    ("total_ms" total-ms)
                                    ("lattice_steps" lattice-steps)
                                    ("resource_spoofs_blocked" res-spoofs)
                                    ("world" (causal-ir-world-telemetry-hash w)))))
                        (causal-ir-record-request-served!)
                        (when gpu-used? (causal-ir-record-gpu-invocation!))
                        (causal-ir-record-resource-spoofs! res-spoofs)
                        (when lifter-raw
                          (hash-put! cir-meta "lifter_extracted" lifter-raw))
                        (when (pair? lifter-rep)
                          (hash-put! cir-meta "lifter_omissions_blocked" (cdr (assq 'omissions-blocked lifter-rep)))
                          (hash-put! cir-meta "lifter_authority_conflicts_blocked"
                                     (cdr (assq 'authority-conflicts-blocked lifter-rep))))
                        (when distill-st
                          (hash-put! cir-meta "distill_status" (symbol->string distill-st)))
                        (when (residual-selection? residual-sel)
                          (hash-put! cir-meta "residual_status" (symbol->string (residual-selection-status residual-sel)))
                          (hash-put! cir-meta "residual_feasible" (map symbol->string (residual-selection-feasible residual-sel)))
                          (hash-put! cir-meta "residual_winner"
                                     (if (causal-action? (residual-selection-action residual-sel))
                                       (symbol->string (causal-action-id (residual-selection-action residual-sel)))
                                       ""))
                          (hash-put! cir-meta "residual_probs" residual-probs))
                        (causal-ir-attach-lt2-meta! cir-meta lifter-sc? render-mode belief-rep abduct-rep abduct-raw abduct-ms abduct-saved)
                        (causal-ir-attach-quality-certification!
                          cir-meta w plan actions vt egress-cap
                          (and (residual-selection? residual-sel)
                               (causal-action? (residual-selection-action residual-sel))
                               (causal-action-id (residual-selection-action residual-sel)))
                          model-name
                          rt)
                        (let ((kont (hash ("causal_ir" cir-meta)))
                              (usage (hash ("prompt_tokens" ptoks)
                                           ("completion_tokens" gtoks)
                                           ("total_tokens" (fx+ ptoks gtoks)))))
                          (if writer
                            (begin
                              (write-sse-meta-chunk! writer req-id 'stop kont model-name usage 0 is-chat?)
                              (write-sse-done! writer)
                              (set! sse-finished? #t))
                            (let ((choice (if is-chat?
                                            (hash ("index" 0)
                                                  ("message" (hash ("role" "assistant") ("content" out-text)))
                                                  ("finish_reason" "stop"))
                                            (hash ("index" 0)
                                                  ("text" out-text)
                                                  ("finish_reason" "stop")))))
                              (write-json-response! resp OK
                                (hash ("id" req-id)
                                      ("object" (if is-chat? "chat.completion" "text_completion"))
                                      ("created" (now-epoch-s))
                                      ("model" model-name)
                                      ("choices" (list choice))
                                      ("usage" usage)
                                      ("kontinuum" kont)))))
                          #t))
                      (when (and writer (not sse-finished?))
                        (with-catch
                          (lambda (_e)
                            (atomic-fxbox-fetch-add! %cir-sse-done-faults-box 1 (memory-order relaxed))
                            (void))
                          (lambda () (write-sse-done! writer)))))))))))))))))
