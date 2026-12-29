;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter:
;;;   Pressure-Resumable Resident Dual-Substrate Silicon Bank
;;;   (`server/http-plane/emmu-resumable-silicon-serving.ss`).
;;;
;;; Synchronized with `docs/40-49-specs/46.01-single-host-silicon-overlap-and-vsync-serving.org`
;;; and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.
;;;
;;; Exposes 4 composable IoC routes (routed via `emmu-unified-serving-plane.ss`
;;; and Island-2 of `server/http-plane/features/microkernel-gateway/microkernel-serving.ss`):
;;;   - `POST /v1/emmu/sessions/resumable-wave`
;;;   - `POST /v1/emmu/sessions/resumable-wave/resume`
;;;   - `POST /v1/emmu/sessions/silicon-bank/reap`
;;;   - `GET  /v1/emmu/sessions/silicon-bank/telemetry`

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .o force-object)
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/escape-residency-wave
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export dispatch-emmu-resumable-silicon-route
        reset-emmu-resumable-silicon-serving!
        current-emmu-resumable-silicon-bank
        current-emmu-resumable-wave-registry
        rsb-route-admitted?
        EmmuResumableSiliconServingContract.
        emmu-resumable-silicon-serving-sealed?)

;; O(1) immutable closed route-method table: unmatched requests exit before touching singleton state.
(def +rsb-routes-lut+
  (let ((t (make-hash-table)))
    (hash-put! t "/v1/emmu/sessions/silicon-bank/telemetry" "GET")
    (hash-put! t "/v1/emmu/sessions/silicon-bank/reap"      "POST")
    (hash-put! t "/v1/emmu/sessions/resumable-wave"         "POST")
    (hash-put! t "/v1/emmu/sessions/resumable-wave/resume"  "POST")
    t))

(def (rsb-route-admitted? method path)
  (and (string? method)
       (string? path)
       (let ((want (hash-get +rsb-routes-lut+ path)))
         (and want (string=? method want)))))

(def *rsb-serving-cell* (create-serving-singleton-cell 'rsb-serving-state 0))

(def (%default-sim-open-pair _nl _ne _hd _sf _sh _ml _tk _v _mr _mc)
  ;; Lightweight non-allocating pair handles for pure HTTP planning/routing when
  ;; no custom live silicon bank is injected; callers needing live Metal 3 + I8MM
  ;; pass `bank:` built with default live `c-kont-czw-open`/`c-kont-e2e-head-open`.
  (values 101 202))

(def (%default-sim-close-pair _rh _hh) (void))

(def (%rsb-pair? v)
  (and (pair? v) (car v) (cdr v) #t))

(def (%make-default-rsb-pair)
  (cons (make-dual-silicon-bank
          max-slots: +rsb-default-max-slots+
          open-pair-fn: %default-sim-open-pair
          close-pair-fn: %default-sim-close-pair)
        (make-resumable-wave-registry max-parked: +rsb-default-max-parked+)))

(def (%ensure-serving-state!)
  (serving-cell-get-or-init! *rsb-serving-cell* %make-default-rsb-pair valid?: %rsb-pair?))

(def (current-emmu-resumable-silicon-bank)
  (car (%ensure-serving-state!)))

(def (current-emmu-resumable-wave-registry)
  (cdr (%ensure-serving-state!)))

(def (reset-emmu-resumable-silicon-serving! bank: (custom-bank #f)
                                            registry: (custom-reg #f))
  (let* ((new-bank
          (or custom-bank
              (make-dual-silicon-bank
                max-slots: +rsb-default-max-slots+
                open-pair-fn: %default-sim-open-pair
                close-pair-fn: %default-sim-close-pair)))
         (new-reg
          (or custom-reg
              (make-resumable-wave-registry max-parked: +rsb-default-max-parked+)))
         (new-pair (cons new-bank new-reg)))
    (serving-cell-swap!
      *rsb-serving-cell*
      new-pair
      valid?: %rsb-pair?
      dispose-fn: (lambda (old-pair)
                    (let ((old-bank (car old-pair)))
                      (when (and old-bank (not (eq? old-bank new-bank)))
                        (dual-silicon-bank-drain! old-bank)))))
    (void)))

;; Zero-copy JSON envelope helper: callers pass freshly allocated response hashes.
(def (%rsb-json (ok? : :boolean) (code : :fixnum) ht)
  (hash-put! ht "ok" ok?)
  (values code "application/json" (tl-to-json ht)))

(def (%rsb-bank-tel->hash tel)
  (hash ("max_slots" (cdr (assq 'max-slots tel)))
        ("active_slots" (cdr (assq 'active-slots tel)))
        ("opening_slots" (cdr (assq 'opening-slots tel)))
        ("idle_slots" (cdr (assq 'idle-slots tel)))
        ("empty_slots" (cdr (assq 'empty-slots tel)))
        ("opened_total" (cdr (assq 'opened-total tel)))
        ("closed_total" (cdr (assq 'closed-total tel)))
        ("conservation_ok" (cdr (assq 'conservation-ok? tel)))
        ("hits" (cdr (assq 'hits tel)))
        ("misses" (cdr (assq 'misses tel)))
        ("evictions" (cdr (assq 'evictions tel)))
        ("pressure_evictions" (cdr (assq 'pressure-evictions tel)))
        ("reject_tenant" (cdr (assq 'reject-tenant tel)))
        ("reject_capacity" (cdr (assq 'reject-capacity tel)))
        ("draining" (cdr (assq 'draining? tel)))))

(def (%rsb-reg-tel->hash rtel)
  (hash ("max_parked" (cdr (assq 'max-parked rtel)))
        ("active_parked" (cdr (assq 'active-parked rtel)))
        ("parked_total" (cdr (assq 'parked-total rtel)))
        ("resumed_total" (cdr (assq 'resumed-total rtel)))
        ("expired_total" (cdr (assq 'expired-total rtel)))
        ("rejected_tenant" (cdr (assq 'rejected-tenant rtel)))
        ("rejected_capacity" (cdr (assq 'rejected-capacity rtel)))
        ("rejected_state" (cdr (assq 'rejected-state rtel)))))

(def (dispatch-emmu-resumable-silicon-route method path body
                                            firewall-quarantined?-fn: (fw-q-fn #f)
                                            bank: (opt-bank #f)
                                            registry: (opt-reg #f))
  (if (not (rsb-route-admitted? method path))
    #f
    (let* ((st (if (and opt-bank opt-reg) #f (%ensure-serving-state!)))
           (bk (or opt-bank (car st)))
           (reg (or opt-reg (cdr st))))
      (cond
       ;; GET /v1/emmu/sessions/silicon-bank/telemetry
       ((string=? path "/v1/emmu/sessions/silicon-bank/telemetry")
        (let* ((btel (dual-silicon-bank-telemetry bk))
               (rtel (resumable-wave-registry-telemetry reg))
               (probe (plan-wave-lifecycle 1 idle-slots: (cdr (assq 'idle-slots btel)))))
          (%rsb-json #t 200
            (hash ("hardware_rsb_caps" (resumable-silicon-bank-caps))
                  ("live_avail_mib" (cdr (assq 'live-avail-mib probe)))
                  ("live_pressure_level" (cdr (assq 'live-pressure-level probe)))
                  ("live_probe_ok" (cdr (assq 'live-probe-ok? probe)))
                  ("bank" (%rsb-bank-tel->hash btel))
                  ("registry" (%rsb-reg-tel->hash rtel))))))

       ;; POST /v1/emmu/sessions/silicon-bank/reap
       ((string=? path "/v1/emmu/sessions/silicon-bank/reap")
        (let ((j (cond ((not (string? body)) #f)
                       ((fx= (string-length body) 0) (hash))
                       (else (tl-parse-json body)))))
          (if (not (hash-table? j))
              (%rsb-json #f 400 (hash ("error" "invalid-json-body")))
            (let* ((ov-uma?  (if (hash-get j "override_uma") #t #f))
                   (ov-avail (rc-opt-exact-int j "override_avail_mib" 16384 0 +rc-max-u32+))
                   (ov-press (rc-opt-exact-int j "override_pressure_level" 0 0 16))
                   (min-fl   (rc-opt-exact-int j "min_avail_floor_mib" 4096 0 +rc-max-u32+))
                   (trig     (rc-opt-exact-int j "tier_trigger_avail_mib" 10240 0 +rc-max-u32+))
                   (now-ms   (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+))
                   (req-ev   (rc-opt-exact-int j "force_evict_count" #f 0 1024)))
              (if (rc-any-invalid? (list ov-avail ov-press min-fl trig now-ms req-ev))
                  (%rsb-json #f 400 (hash ("error" "invalid-reap-parameter")))
                  (let* ((btel (dual-silicon-bank-telemetry bk))
                         (idle-now (cdr (assq 'idle-slots btel)))
                         (plan (plan-wave-lifecycle 1
                                 override-uma?: ov-uma?
                                 override-avail-mib: ov-avail
                                 override-pressure-level: ov-press
                                 min-avail-floor-mib: min-fl
                                 tier-trigger-avail-mib: trig
                                 idle-slots: idle-now))
                         (ev-want (or req-ev (cdr (assq 'evict-idle-target plan))))
                         (ev-now (dual-silicon-bank-evict-under-pressure! bk ev-want))
                         (reaped (reap-expired-checkpoints! reg now-ms: now-ms)))
                    (%rsb-json #t 200
                      (hash ("evicted_idle_slots" ev-now)
                            ("reaped_expired_checkpoints" reaped)
                            ("live_avail_mib" (cdr (assq 'live-avail-mib plan)))
                            ("live_pressure_level" (cdr (assq 'live-pressure-level plan)))
                            ("bank" (%rsb-bank-tel->hash (dual-silicon-bank-telemetry bk)))
                            ("registry" (%rsb-reg-tel->hash (resumable-wave-registry-telemetry reg)))))))))))

     ;; POST /v1/emmu/sessions/resumable-wave
     ((string=? path "/v1/emmu/sessions/resumable-wave")
      (let ((j (and (string? body) (tl-parse-json body))))
        (if (not (hash-table? j))
            (%rsb-json #f 400 (hash ("error" "invalid-json-body")))
            (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 1 +rc-max-u32+)))
              (if (or (eq? tenant 'invalid) (not (rsb-valid-tenant-domain? tenant)))
                  (%rsb-json #f 403 (hash ("error" "forbidden-invalid-tenant-domain")))
                  (let* ((fw-q? (or (and (procedure? fw-q-fn) (fw-q-fn tenant))
                                    (if (hash-get j "firewall_quarantined") #t #f)))
                         (audit? (if (hash-get j "audit_exact") #t #f))
                         (auto-tier? (let ((v (hash-get j "auto_tier_requested"))) (if (eq? v #f) #f #t)))
                         (ov-uma?   (if (hash-get j "override_uma") #t #f))
                         (ov-avail  (rc-opt-exact-int j "override_avail_mib" 16384 0 +rc-max-u32+))
                         (ov-press  (rc-opt-exact-int j "override_pressure_level" 0 0 16))
                         (min-fl    (rc-opt-exact-int j "min_avail_floor_mib" 4096 0 +rc-max-u32+))
                         (trig      (rc-opt-exact-int j "tier_trigger_avail_mib" 10240 0 +rc-max-u32+))
                         (n-layers  (rc-opt-exact-int j "n_layers" 16 1 1024))
                         (n-experts (rc-opt-exact-int j "n_experts" 64 1 65536))
                         (hdim      (rc-opt-exact-int j "hidden_dim" 512 1 1048576))
                         (sffn      (rc-opt-exact-int j "sffn" 256 1 1048576))
                         (shffn     (rc-opt-exact-int j "shffn" 256 1 1048576))
                         (b-log     (rc-opt-exact-int j "b_logical" 64 1 65536))
                         (top-k     (rc-opt-exact-int j "top_k" 4 1 65536))
                         (vocab     (rc-opt-exact-int j "vocab_size" 4096 1 16777216))
                         (n-reqs    (rc-opt-exact-int j "n_reqs" 4 1 65536))
                         (cands     (rc-opt-exact-int j "cand_count" 256 1 1048576))
                         (tot-toks  (rc-opt-exact-int j "total_task_tokens" 256 1 +rc-max-u32+))
                         (c-think   (rc-opt-exact-int j "candidate_think_elide" 160 0 1048576))
                         (c-jump    (rc-opt-exact-int j "candidate_jump_fwd" 48 0 1048576))
                         (draft-w   (rc-opt-exact-int j "draft_window" 16 1 65536))
                         (raw-tps   (rc-opt-exact-int j "raw_neural_tok_s" 1000000 1 +rc-max-ts-ms+))
                         (ttl-ms    (rc-opt-exact-int j "ttl_ms" +rsb-default-ttl-ms+ 1 +rc-max-ts-ms+))
                         (now-ms    (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+)))
                    (if (rc-any-invalid?
                          (list ov-avail ov-press min-fl trig n-layers n-experts hdim sffn shffn
                                b-log top-k vocab n-reqs cands tot-toks c-think c-jump
                                draft-w raw-tps ttl-ms now-ms))
                        (%rsb-json #f 400 (hash ("error" "invalid-resumable-wave-parameter")))
                        (let* ((btel (dual-silicon-bank-telemetry bk))
                               (rtel (resumable-wave-registry-telemetry reg))
                               (plan (plan-wave-lifecycle tenant
                                       audit-exact?: audit?
                                       firewall-quarantined?: fw-q?
                                       override-uma?: ov-uma?
                                       override-avail-mib: ov-avail
                                       override-pressure-level: ov-press
                                       min-avail-floor-mib: min-fl
                                       tier-trigger-avail-mib: trig
                                       auto-tier-requested?: auto-tier?
                                       n-experts: n-experts
                                       idle-slots: (cdr (assq 'idle-slots btel))
                                       parked-count: (cdr (assq 'active-parked rtel))
                                       max-parked: (cdr (assq 'max-parked rtel))))
                               (wact (cdr (assq 'wave-action plan)))
                               (ev-want (cdr (assq 'evict-idle-target plan)))
                               (ev-now (if (> ev-want 0)
                                           (dual-silicon-bank-evict-under-pressure! bk ev-want)
                                           0)))
                          (cond
                           ((eq? wact 'reject-capacity)
                            (%rsb-json #f 503
                              (hash ("error" "resumable-wave-registry-full")
                                    ("wave_action" "reject-capacity")
                                    ("pinned_leases" 0)
                                    ("evicted_idle_slots" ev-now))))
                           ((eq? wact 'park-pressure)
                            (let ((pay (list (cons 'n-layers n-layers) (cons 'n-experts n-experts)
                                             (cons 'hidden-dim hdim) (cons 'sffn sffn) (cons 'shffn shffn)
                                             (cons 'b-logical b-log) (cons 'top-k top-k)
                                             (cons 'vocab-size vocab) (cons 'n-reqs n-reqs)
                                             (cons 'cand-count cands) (cons 'audit-exact? audit?)
                                             (cons 'auto-tier-requested? auto-tier?)
                                             (cons 'total-task-tokens tot-toks)
                                             (cons 'cand-think-elide c-think)
                                             (cons 'cand-jump-fwd c-jump)
                                             (cons 'draft-window draft-w)
                                             (cons 'raw-neural-tok-s raw-tps))))
                              (let-values (((pok? pcode cp-or-err)
                                            (park-pressure-wave! reg tenant pay ttl-ms: ttl-ms now-ms: now-ms)))
                                (if (not pok?)
                                    (%rsb-json #f pcode
                                      (hash ("error" cp-or-err)
                                            ("pinned_leases" 0)
                                            ("evicted_idle_slots" ev-now)))
                                    (%rsb-json #t 202
                                      (hash ("tenant_domain" tenant)
                                            ("wave_action" "park-pressure")
                                            ("residency_action" "suspend-host")
                                            ("checkpoint_id" (ResumableWaveCheckpoint-checkpoint-id cp-or-err))
                                            ("pinned_leases" 0)
                                            ("evicted_idle_slots" ev-now)
                                            ("live_avail_mib" (cdr (assq 'live-avail-mib plan)))
                                            ("live_pressure_level" (cdr (assq 'live-pressure-level plan)))
                                            ("bank" (%rsb-bank-tel->hash (dual-silicon-bank-telemetry bk)))))))))
                           (else
                            (let-values (((aok? acode lease-or-err)
                                          (dual-silicon-bank-acquire!
                                            bk tenant n-layers n-experts hdim sffn shffn
                                            b-log top-k vocab n-reqs cands)))
                              (if (not aok?)
                                  (%rsb-json #f acode
                                    (hash ("error" lease-or-err)
                                          ("evicted_idle_slots" ev-now)))
                                  (dynamic-wind
                                    void
                                    (lambda ()
                                      (let* ((eff-audit? (cdr (assq 'effective-audit-exact? plan)))
                                             (esc (plan-escape-compaction
                                                    tenant tot-toks c-think c-jump #t #t #t #t
                                                    draft-w audit? fw-q?))
                                             (resid (cdr (assq 'residual-tokens esc)))
                                             (eff-tps (compute-effective-task-tok-s raw-tps tot-toks resid)))
                                        (%rsb-json #t 200
                                          (hash ("tenant_domain" tenant)
                                                ("wave_action" (symbol->string wact))
                                                ("residency_action" (symbol->string (cdr (assq 'residency-action plan))))
                                                ("cache_hit" (DualSiliconLease-cache-hit? lease-or-err))
                                                ("slot_id" (DualSiliconLease-slot-id lease-or-err))
                                                ("effective_audit_exact" eff-audit?)
                                                ("firewall_quarantined" fw-q?)
                                                ("residual_tokens" resid)
                                                ("escape_gain_bps" (cdr (assq 'escape-gain-bps esc)))
                                                ("raw_neural_tok_s" raw-tps)
                                                ("effective_task_tok_s" eff-tps)
                                                ("evicted_idle_slots" ev-now)
                                                ("live_avail_mib" (cdr (assq 'live-avail-mib plan)))
                                                ("live_pressure_level" (cdr (assq 'live-pressure-level plan)))
                                                ("bank" (%rsb-bank-tel->hash (dual-silicon-bank-telemetry bk)))))))
                                    (lambda () (dual-silicon-bank-release! bk lease-or-err)))))))))))))))

     ;; POST /v1/emmu/sessions/resumable-wave/resume
     ((string=? path "/v1/emmu/sessions/resumable-wave/resume")
      (let ((j (and (string? body) (tl-parse-json body))))
        (if (not (hash-table? j))
            (%rsb-json #f 400 (hash ("error" "invalid-json-body")))
            (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 1 +rc-max-u32+))
                  (cid (hash-get j "checkpoint_id")))
              (cond
               ((or (eq? tenant 'invalid) (not (rsb-valid-tenant-domain? tenant)))
                (%rsb-json #f 403 (hash ("error" "forbidden-invalid-tenant-domain"))))
               ((not (and (string? cid) (fx> (string-length cid) 0)))
                (%rsb-json #f 400 (hash ("error" "missing-checkpoint-id"))))
               (else
                (let* ((fw-q? (or (and (procedure? fw-q-fn) (fw-q-fn tenant))
                                  (if (hash-get j "firewall_quarantined") #t #f)))
                       (ov-uma?  (if (hash-get j "override_uma") #t #f))
                       (ov-avail (rc-opt-exact-int j "override_avail_mib" 16384 0 +rc-max-u32+))
                       (ov-press (rc-opt-exact-int j "override_pressure_level" 0 0 16))
                       (raw-now  (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+))
                       (now-ms   (if (eq? raw-now #f)
                                   (inexact->exact (floor (* (host-clock-now-s) 1000.0)))
                                   raw-now)))
                  (if (rc-any-invalid? (list ov-avail ov-press now-ms))
                      (%rsb-json #f 400 (hash ("error" "invalid-resume-parameter")))
                      (let* ((btel (dual-silicon-bank-telemetry bk))
                             (idle-now (cdr (assq 'idle-slots btel)))
                             (lookup
                              (resumable-wave-registry-try-resume!
                                reg cid tenant idle-now
                                live-firewall-quarantined?: fw-q?
                                override-uma?: ov-uma?
                                override-avail-mib: ov-avail
                                override-pressure-level: ov-press
                                now-ms: now-ms)))
                        (case (car lookup)
                          ((missing)
                           (%rsb-json #f 404 (hash ("error" "checkpoint-not-found"))))
                          ((reject)
                           (%rsb-json #f (list-ref lookup 1)
                             (hash ("error" (symbol->string (list-ref lookup 2)))
                                   ("resume_decision" (symbol->string (list-ref lookup 2))))))
                          ((stay)
                           (let* ((rplan (list-ref lookup 3))
                                  (ev-want (cdr (assq 'evict-idle-target rplan)))
                                  (ev-now (if (> ev-want 0)
                                              (dual-silicon-bank-evict-under-pressure! bk ev-want)
                                              0)))
                             (%rsb-json #t 202
                               (hash ("checkpoint_id" cid)
                                     ("resume_decision" "stay-parked-pressure")
                                     ("pinned_leases" 0)
                                     ("evicted_idle_slots" ev-now)))))
                          ((exec)
                           (let* ((dec (list-ref lookup 1))
                                  (rplan (list-ref lookup 2))
                                  (pay (list-ref lookup 3))
                                  (ev-want (cdr (assq 'evict-idle-target rplan)))
                                  (ev-now (if (> ev-want 0)
                                              (dual-silicon-bank-evict-under-pressure! bk ev-want)
                                              0)))
                             (let-values (((aok? acode lease-or-err)
                                           (dual-silicon-bank-acquire!
                                             bk tenant
                                             (cdr (assq 'n-layers pay))
                                             (cdr (assq 'n-experts pay))
                                             (cdr (assq 'hidden-dim pay))
                                             (cdr (assq 'sffn pay))
                                             (cdr (assq 'shffn pay))
                                             (cdr (assq 'b-logical pay))
                                             (cdr (assq 'top-k pay))
                                             (cdr (assq 'vocab-size pay))
                                             (cdr (assq 'n-reqs pay))
                                             (cdr (assq 'cand-count pay)))))
                               (if (not aok?)
                                   (%rsb-json #f acode (hash ("error" lease-or-err)))
                                   (dynamic-wind
                                     void
                                     (lambda ()
                                       (let* ((tot-toks (cdr (assq 'total-task-tokens pay)))
                                              (raw-tps (cdr (assq 'raw-neural-tok-s pay)))
                                              (esc (plan-escape-compaction
                                                     tenant tot-toks
                                                     (cdr (assq 'cand-think-elide pay))
                                                     (cdr (assq 'cand-jump-fwd pay))
                                                     #t #t #t #t
                                                     (cdr (assq 'draft-window pay))
                                                     (cdr (assq 'audit-exact? pay))
                                                     fw-q?))
                                              (resid (cdr (assq 'residual-tokens esc)))
                                              (eff-tps (compute-effective-task-tok-s raw-tps tot-toks resid)))
                                         (%rsb-json #t 200
                                           (hash ("tenant_domain" tenant)
                                                 ("checkpoint_id" cid)
                                                 ("resume_decision" (symbol->string dec))
                                                 ("residency_action" (symbol->string (cdr (assq 'residency-action rplan))))
                                                 ("effective_audit_exact" (cdr (assq 'effective-audit-exact? rplan)))
                                                 ("allow_escape_compaction" (cdr (assq 'allow-escape-compaction? rplan)))
                                                 ("firewall_quarantined" fw-q?)
                                                 ("cache_hit" (DualSiliconLease-cache-hit? lease-or-err))
                                                 ("slot_id" (DualSiliconLease-slot-id lease-or-err))
                                                 ("residual_tokens" resid)
                                                 ("escape_gain_bps" (cdr (assq 'escape-gain-bps esc)))
                                                 ("raw_neural_tok_s" raw-tps)
                                                 ("effective_task_tok_s" eff-tps)
                                                 ("evicted_idle_slots" ev-now)
                                                 ("bank" (%rsb-bank-tel->hash (dual-silicon-bank-telemetry bk)))))))
                                     (lambda () (dual-silicon-bank-release! bk lease-or-err)))))))))))))))))
     (else #f)))))

(def EmmuResumableSiliconServingContract.
  (.o module: 'server/http-plane/emmu-resumable-silicon-serving
      zero-ffi?: #t
      zero-singleton-touch-on-miss?: #t
      zero-copy-json-envelope?: #t
      route-count: 4
      route-admitted?: rsb-route-admitted?
      dispatch: dispatch-emmu-resumable-silicon-route))

(def *emmu-resumable-silicon-serving-sealed?*
  (begin
    (force-object EmmuResumableSiliconServingContract.)
    #t))

(def (emmu-resumable-silicon-serving-sealed?)
  *emmu-resumable-silicon-serving-sealed?*)
