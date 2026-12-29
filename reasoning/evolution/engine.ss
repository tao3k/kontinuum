;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Reasoning.evolution` (`reasoning/evolution/engine.ss`)
;;;
;;; Pure-Scheme Epistemic Four-Plane Live Evolution Engine (ZERO C/FFI, ZERO HTTP):
;;;   - Atomic `evolution-epoch-handle` & `evolution-engine`
;;;   - Closed Dusa admissible route solver (`admissible-evolution-routes`)
;;;   - Fail-closed `CandidateEnvelope` admission & Anti-Hallucination Calibration
;;;   - Injectable `evolution-hw-actuator` hook docked by `Runtime.evolution`
;;;     (`runtime/evolution/device-eval-adapter.ss`) for Apple Metal 0-ULP evaluation.
;;;
;;; Formally aligned with:
;;;   - `dev/proofs/lean/EvolutionChoiceSafety.lean`
;;;   - `dev/proofs/lean/EvolutionActorHandoffSafety.lean`
;;;   - `dev/proofs/lean/ReasoningDomainAndFactoredOptionWaveSafety.lean`

(import :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/contracts/evolution-hw-capability
        (only-in :clan/poo/object .@ .call .ref)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/evidence/calibration
                 agentic-ai-lab-evidence-calibration-spec
                 agentic-ai-lab-evidence-calibrate)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/reasoning/evidence/store)

(export ;; Authentic `:clan/poo/mop` Hardware Actuator Capability Protocol
        (import: :tao3k/kontinuum/std/contracts/evolution-hw-capability)
        ;; Compatible actuator constructors & accessors backed by `EvolutionHwActuatorCap.`
        make-evolution-hw-actuator
        evolution-hw-actuator?
        evolution-hw-actuator-metal-available-fn
        evolution-hw-actuator-eval-candidate-fn
        evolution-hw-actuator-promote-pso-fn
        evolution-hw-actuator-rollback-reset-fn
        evolution-hw-actuator-pso-generation-fn
        (struct-out evolution-epoch-handle)
        (struct-out evolution-engine)
        default-noop-evolution-hw-actuator
        current-evolution-hw-actuator
        evolution-trust-domain-valid?
        evolution-engine-config-valid?
        evolution-engine-budget-valid?
        evolution-select-best-route
        create-evolution-engine
        admissible-evolution-routes
        evolution-engine-epoch-snapshot
        evolution-engine-reset-worker!
        evolution-engine-admit!)

(def (%as-fx v (d : :fixnum)) => :fixnum (if (fixnum? v) v d))
(def (%as-bool v (d : :boolean)) => :boolean (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))
(def (%as-str v (d : :string)) => :string (if (string? v) v d))
(def (%as-sym v (d : :symbol)) => :symbol (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else d)))
(def (%hget obj key) (and (hash-table? obj) (hash-get obj key)))

(def (%hget-bool obj key (d : :boolean))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))
    d))

(def (%producer-digest->key (pd : producer-digest))
  => :string
  (string-append
    (number->string (producer-digest-weights-id pd)) ":"
    (number->string (producer-digest-prefix-layer pd)) ":"
    (number->string (producer-digest-numeric-mode pd)) ":"
    (number->string (producer-digest-kv-layout pd))))

;; Authentic `:clan/poo/mop` hardware actuator wrappers backed by
;; `EvolutionHwActuatorCap.` (`std/contracts/evolution-hw-capability.ss`).
(def (make-evolution-hw-actuator metal-available-fn
                                 eval-candidate-fn
                                 promote-pso-fn
                                 rollback-reset-fn
                                 pso-generation-fn
                                 (provider-id : :symbol := 'custom-evolution-hw))
  (make-evolution-hw-actuator-capability
    provider-id
    metal-available-fn
    eval-candidate-fn
    promote-pso-fn
    rollback-reset-fn
    pso-generation-fn))

(def (evolution-hw-actuator? x) => :boolean
  (evolution-hw-actuator-capability? x))

(def (evolution-hw-actuator-metal-available-fn hw) (.@ hw metal-available?))
(def (evolution-hw-actuator-eval-candidate-fn hw)  (.@ hw eval-candidate))
(def (evolution-hw-actuator-promote-pso-fn hw)     (.@ hw promote-pso!))
(def (evolution-hw-actuator-rollback-reset-fn hw)  (.@ hw rollback-reset!))
(def (evolution-hw-actuator-pso-generation-fn hw)  (.@ hw pso-generation))

(def (default-noop-evolution-hw-actuator)
  DefaultNoopEvolutionHwActuator.)

(def current-evolution-hw-actuator
  (make-parameter #f
    (lambda (v)
      (when v
        (unless (evolution-hw-actuator-capability? v)
          (error "current-evolution-hw-actuator: expected EvolutionHwActuatorCap." v))
        (.call v .validate!))
      v)))

(def (%run-evolution-calibration obj
                                 (sha : :string)
                                 (prod-key : :string)
                                 (cur-ep : :fixnum)
                                 (live-hw-ok? : :boolean))
  (let* ((cal-obj     (let ((c (%hget obj "calibration"))) (if (hash-table? c) c obj)))
         (eff-sha     (if (fx> (string-length sha) 0) sha (string-append "cand-ep-" (number->string cur-ep))))
         (rec-sha-raw (%hget cal-obj "receipt_artifact_sha256"))
         (rec-sha     (if (and (string? rec-sha-raw) (fx> (string-length rec-sha-raw) 0))
                        rec-sha-raw
                        eff-sha))
         (rec-pd-raw  (%hget cal-obj "receipt_producer_digest"))
         (rec-prod    (cond
                        ((and (string? rec-pd-raw) (fx> (string-length rec-pd-raw) 0)) rec-pd-raw)
                        ((hash-table? rec-pd-raw) (%producer-digest->key (hash->producer-digest rec-pd-raw)))
                        (else prod-key)))
         (cmd-ok?     (%hget-bool cal-obj "command_receipt_verified" #t))
         (hw-in-ok?   (%hget-bool cal-obj "hardware_receipt_verified" #t))
         (hw-ok?      (and hw-in-ok? live-hw-ok?))
         (spec-ok?    (%hget-bool cal-obj "specification_verified" #t))
         (bt-ok?      (%hget-bool cal-obj "bitemporal_cone_clean" #t))
         (taint-ok?   (%hget-bool cal-obj "taint_clean" #t))
         (llm-claim?  (or (%hget-bool cal-obj "llm_claimed_pass" #f)
                          (%hget-bool obj "llm_claimed_pass" #f)))
         (raw-score   (fxmax 0 (%as-fx (%hget cal-obj "raw_score") 100)))
         (cid         (string-append "evo:" eff-sha ":e" (number->string cur-ep)))
         (spec        (agentic-ai-lab-evidence-calibration-spec
                        (string-append "spec:" cid) cid
                        eff-sha rec-sha prod-key rec-prod
                        cmd-ok? hw-ok? spec-ok? bt-ok? taint-ok?))
         (rcpt        (agentic-ai-lab-evidence-calibrate
                        (string-append "cal:" cid) spec llm-claim? raw-score))
         (verdict     (.ref rcpt 'verdict))
         (admissible  (.ref rcpt 'admissible-verdicts))
         (halluc?     (if (.ref rcpt 'hallucination-caught?) #t #f))
         (edges       (.ref rcpt 'broken-edges))
         (eff-score   (.ref rcpt 'effective-score))
         (prov        (.ref rcpt 'dusa-provenance))
         (audit       (.ref rcpt 'lineage-audit))
         (audit-dig   (.ref audit 'semantic-digest))
         (cal-dig     (.ref rcpt 'semantic-digest)))
    (values
      verdict
      halluc?
      (hash ("verdict" (symbol->string verdict))
            ("admissible_verdicts" (map symbol->string admissible))
            ("hallucination_caught" halluc?)
            ("broken_edges" (map symbol->string edges))
            ("effective_score" eff-score)
            ("dusa_provenance_steps" (if (list? prov) (length prov) 0))
            ("lineage_audit_digest" audit-dig)
            ("calibration_digest" cal-dig)
            ("llm_claimed_pass" llm-claim?)))))

(defstruct evolution-epoch-handle
  ((epoch-id        : :fixnum)
   (revision-digest : :string)
   (parser-rev      : :fixnum)
   (producer        : producer-digest)
   (trust-domain    : :symbol)
   (certified?      : :boolean)
   (workspace-cells : :fixnum))
  final: #t)

(defstruct evolution-engine
  ((epoch-counter   : :t)
   (health-flag     : :t)
   (peer-b-reserve  : :fixnum)
   (free-cells      : :fixnum)
   (current-handle  : evolution-epoch-handle)
   (eval-active-sha : :t)
   (publish-mutex   : :t)
   (hw-actuator     : :t))
  final: #t)

;; Load-time immutable O(1) eq? whitelist for evolution trust domains.
(def +evolution-valid-trust-domains+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'managed-logic #t)
    (hash-put! ht 'native-prod #t)
    (hash-put! ht 'native-eval #t)
    ht))

;; Pre-interned immutable route lists for zero-allocation O(1) dispatch.
(def +routes-decline+                '(decline))
(def +routes-isolated-eval+          '(decline isolated-eval))
(def +routes-live-recompute+         '(decline live-recompute-kv))
(def +routes-live-reuse-recompute+   '(decline live-reuse-kv live-recompute-kv))
(def +routes-quiescent-reuse+        '(decline quiescent-reuse-kv))
(def +routes-all-managed+            '(decline live-reuse-kv live-recompute-kv quiescent-reuse-kv))

(def (evolution-trust-domain-valid? domain) => :boolean
  (and (symbol? domain)
       (if (hash-get +evolution-valid-trust-domains+ domain) #t #f)))

(def (evolution-engine-config-valid? total-cells peer-b-reserve) => :boolean
  (and (fixnum? total-cells)
       (fixnum? peer-b-reserve)
       (fx> total-cells 0)
       (fx>= peer-b-reserve 0)
       (fx<= peer-b-reserve (fx- total-cells 1))))

(def (evolution-engine-budget-valid? (free-cells : :fixnum)
                                     (extra-ws : :fixnum)
                                     (peer-b-reserve : :fixnum)
                                     (peer-prot? : :boolean))
  => :boolean
  (and (fx>= extra-ws 0)
       (fx>= (fx- free-cells extra-ws)
             (if peer-prot? peer-b-reserve 0))))

;;; Exact zero-allocation mirror of `Kontinuum.LiveEvolutionChoice.admissibleActions`.
(def (admissible-evolution-routes (domain : :symbol)
                                  (certified? : :boolean)
                                  (worker-healthy? : :boolean)
                                  (kv-ok? : :boolean)
                                  (budget-ok? : :boolean)
                                  (quiescent? : :boolean))
  => :list
  (cond
    ((not worker-healthy?) +routes-decline+)
    ((eq? domain 'native-eval) +routes-isolated-eval+)
    ((and (eq? domain 'native-prod) (not certified?)) +routes-decline+)
    ((or (eq? domain 'managed-logic) (and (eq? domain 'native-prod) certified?))
     (if budget-ok?
       (if kv-ok?
         (if quiescent? +routes-all-managed+ +routes-live-reuse-recompute+)
         +routes-live-recompute+)
       (if (and quiescent? kv-ok?)
         +routes-quiescent-reuse+
         +routes-decline+)))
    (else +routes-decline+)))

;; Zero-allocation O(1) route priority selector matching `admissible-evolution-routes`.
(def (evolution-select-best-route (domain : :symbol)
                                  (certified? : :boolean)
                                  (worker-healthy? : :boolean)
                                  (kv-ok? : :boolean)
                                  (budget-ok? : :boolean)
                                  (quiescent? : :boolean))
  => :symbol
  (cond
    ((not worker-healthy?) 'decline)
    ((eq? domain 'native-eval) 'isolated-eval)
    ((or (eq? domain 'managed-logic) (and (eq? domain 'native-prod) certified?))
     (cond
       ((and quiescent? kv-ok?) 'quiescent-reuse-kv)
       ((and budget-ok? kv-ok?) 'live-reuse-kv)
       (budget-ok?              'live-recompute-kv)
       (else                    'decline)))
    (else 'decline)))

(def (create-evolution-engine (total-cells : :fixnum := 16)
                                 (peer-b-reserve : :fixnum := 4)
                                 (hw-actuator (or (current-evolution-hw-actuator)
                                                  (resolve-evolution-hw-actuator))))
  => evolution-engine
  (unless (evolution-engine-config-valid? total-cells peer-b-reserve)
    (error "create-evolution-engine: invalid total-cells or peer-b-reserve"
           total-cells peer-b-reserve))
  (unless (evolution-hw-actuator-capability? hw-actuator)
    (error "create-evolution-engine: expected EvolutionHwActuatorCap." hw-actuator))
  (.call hw-actuator .validate!)
  (let* ((init-prod (make-producer-digest 1 0 1 16))
         (init-h    (make-evolution-epoch-handle
                      1 "epoch-0-genesis" 1 init-prod 'managed-logic #t 1)))
    (make-evolution-engine
      (make-fx-counter 1)
      (make-fx-counter 1)
      peer-b-reserve
      (fx- total-cells 1)
      init-h
      #f
      (make-completion-fifo-gate 'kont-evolution-engine)
      hw-actuator)))

(def (evolution-engine-epoch-snapshot (eng : evolution-engine))
  (using (s eng :- evolution-engine)
    (let* ((_ep (fx-counter-ref s.epoch-counter))
           (h   s.current-handle)
           (p   (evolution-epoch-handle-producer h))
           (hw  s.hw-actuator))
      (hash ("epoch_id" (evolution-epoch-handle-epoch-id h))
            ("revision_digest" (evolution-epoch-handle-revision-digest h))
            ("parser_rev" (evolution-epoch-handle-parser-rev h))
            ("trust_domain" (symbol->string (evolution-epoch-handle-trust-domain h)))
            ("certified" (evolution-epoch-handle-certified? h))
            ("workspace_cells" (evolution-epoch-handle-workspace-cells h))
            ("worker_healthy" (fx= (fx-counter-ref s.health-flag) 1))
            ("metal_pso_generation" (evolution-hw-pso-generation hw))
            ("producer_digest" (producer-digest->hash p))))))

(def (evolution-engine-reset-worker! (eng : evolution-engine))
  (using (s eng :- evolution-engine)
    (let ((hw s.hw-actuator))
      (with-completion-fifo-gate s.publish-mutex
        (set! s.eval-active-sha #f)
        (evolution-hw-rollback-reset! hw)
        (fx-counter-cas! s.health-flag 0 1))
      (hash ("worker_healthy" (fx= (fx-counter-ref s.health-flag) 1))
            ("metal_pso_generation" (evolution-hw-pso-generation hw))
            ("status" "reset-ok")))))

(def (evolution-engine-admit! (eng : evolution-engine) obj)
  (unless (hash-table? obj)
    (error "evolution-engine-admit!: expected hash-table candidate envelope" obj))
  (using (s eng :- evolution-engine)
    (let* ((hw          s.hw-actuator)
           (sha         (%as-str (%hget obj "artifact_sha256") ""))
           (domain      (%as-sym (%hget obj "trust_domain") 'native-eval))
           (cert?       (%as-bool (%hget obj "certified") #f))
           (parser-rev  (%as-fx (%hget obj "parser_rev") 1))
           (extra-ws    (%as-fx (%hget obj "extra_workspace_cells") 0))
           (prod        (hash->producer-digest (%hget obj "producer_digest")))
           (root-obj    (%hget obj "kv_root"))
           (root-prod   (if (hash-table? root-obj)
                          (hash->producer-digest (%hget root-obj "producer_digest"))
                          prod))
           (root-toks   (if (hash-table? root-obj) (%as-fx (%hget root-obj "token_count") 4096) 4096))
           (root-read?  (if (hash-table? root-obj) (%as-bool (%hget root-obj "readable") #t) #t))
           (peer-prot?  (%as-bool (%hget obj "peer_b_protected") #t))
           (quiescent?  (%as-bool (%hget obj "quiescent") #f))
           (msl-src     (%hget obj "msl_source"))
           (msl-fn      (%hget obj "msl_fn_name"))
           (eval-op     (%as-str (%hget obj "eval_op") "rmsnorm_f32"))
           (eval-dim    (%as-fx (%hget obj "eval_dim") 512))
           (eval-bs     (%as-fx (%hget obj "eval_batch") 8))
           (timeout-s   (%as-fx (%hget obj "eval_timeout_s") 5))
           (has-msl?    (and (string? msl-src) (string? msl-fn)
                             (evolution-hw-metal-available? hw)))
           (pre-mq      (if (and (eq? domain 'native-prod) cert? has-msl?
                                 (fx= (fx-counter-ref s.health-flag) 1))
                          (evolution-hw-eval-candidate hw
                           eval-op msl-src msl-fn eval-dim eval-bs timeout-s)
                          #f))
           (pre-unhealthy? (and (hash-table? pre-mq) (not (eq? (%hget pre-mq "worker_healthy") #t)))))
      (when pre-unhealthy?
        (fx-counter-cas! s.health-flag 1 0))
      (let-values (((chosen routes final-ep kv-ok? budget-ok? pso-promoted? cal-receipt status-sym)
                    (with-completion-fifo-gate s.publish-mutex
                      (let* ((cur-ep      (fx-counter-ref s.epoch-counter))
                             (expected-ep (%as-fx (%hget obj "expected_epoch") cur-ep))
                             (healthy?    (fx= (fx-counter-ref s.health-flag) 1))
                             (budget-ok?  (evolution-engine-budget-valid?
                                            s.free-cells extra-ws s.peer-b-reserve peer-prot?))
                             (kv-ok?      (and root-read? (fx> root-toks 0) (producer-digest-equal? root-prod prod)))
                             (pre-hw-ok?  (if (and (eq? domain 'native-prod) has-msl?)
                                            (and (hash-table? pre-mq)
                                                 (eq? (%hget pre-mq "exact_0ulp") #t)
                                                 (eq? (%hget pre-mq "weight_intact") #t)
                                                 (eq? (%hget pre-mq "worker_healthy") #t))
                                            #t))
                             (prod-key    (%producer-digest->key prod))
                             (routes      (admissible-evolution-routes domain cert? healthy? kv-ok? budget-ok? quiescent?))
                             (chosen      (evolution-select-best-route domain cert? healthy? kv-ok? budget-ok? quiescent?))
                             (final-ep    cur-ep)
                             (status-sym  'declined)
                             (pso-promoted? #f))
                        (let-values (((cal-verdict cal-halluc? cal-receipt)
                                      (%run-evolution-calibration obj sha prod-key cur-ep pre-hw-ok?)))
                          (cond
                            ((or (not (fx= cur-ep expected-ep)) (eq? chosen 'decline))
                             (set! chosen 'decline)
                             (set! status-sym 'declined))
                            ((eq? chosen 'isolated-eval)
                             (set! s.eval-active-sha sha)
                             (set! status-sym 'sandboxed))
                            ((not (eq? cal-verdict 'promote))
                             (set! chosen 'decline)
                             (set! status-sym (if cal-halluc? 'calibrated-rejected 'declined)))
                            (else
                             (let ((gpu-ok?
                                    (if (and (eq? domain 'native-prod) has-msl?)
                                      (and pre-hw-ok?
                                           (let ((prc (evolution-hw-promote-pso! hw
                                                       eval-op msl-src msl-fn eval-dim eval-bs)))
                                             (if (fx= prc 1)
                                               (begin (set! pso-promoted? #t) #t)
                                               (begin
                                                 (when (or (fx= prc -2) (fx= prc -3) (fx= prc -4))
                                                   (fx-counter-cas! s.health-flag 1 0))
                                                 #f))))
                                      #t)))
                               (if (not gpu-ok?)
                                 (begin
                                   (set! chosen 'decline)
                                   (set! status-sym 'declined))
                                 (let* ((next-ep (fx+ cur-ep 1))
                                        (next-ws (fx+ (evolution-epoch-handle-workspace-cells s.current-handle) extra-ws))
                                        (next-h  (make-evolution-epoch-handle next-ep sha parser-rev prod domain cert? next-ws))
                                        (prev    (fx-counter-cas! s.epoch-counter cur-ep next-ep)))
                                   (when (fx= prev cur-ep)
                                     (set! s.free-cells (fx- s.free-cells extra-ws))
                                     (set! s.current-handle next-h)
                                     (set! final-ep next-ep)
                                     (set! status-sym 'published)))))))
                          (values chosen routes final-ep kv-ok? budget-ok? pso-promoted? cal-receipt status-sym))))))
        (let ((res (hash ("artifact_sha256" sha)
                         ("selected_route" (symbol->string chosen))
                         ("admissible_routes" (map symbol->string routes))
                         ("published_epoch" final-ep)
                         ("kv_reusable" kv-ok?)
                         ("peer_budget_ok" budget-ok?)
                         ("worker_healthy" (fx= (fx-counter-ref s.health-flag) 1))
                         ("metal_pso_promoted" pso-promoted?)
                         ("metal_pso_generation" (evolution-hw-pso-generation hw))
                         ("evidence_calibration" cal-receipt)
                         ("status" (symbol->string status-sym)))))
          (when pre-mq
            (hash-put! res "metal_qualification" pre-mq))
          (when (and (eq? chosen 'isolated-eval) has-msl?)
            (let* ((mq    (evolution-hw-eval-candidate hw
                           eval-op msl-src msl-fn eval-dim eval-bs timeout-s))
                   (m-ok? (eq? (%hget mq "worker_healthy") #t)))
              (unless m-ok?
                (fx-counter-cas! s.health-flag 1 0)
                (hash-put! res "worker_healthy" #f))
              (hash-put! res "metal_qualification" mq)))
          res)))))
