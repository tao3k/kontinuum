;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Streaming Adapter for ADR-0119:
;;;   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
;;;   (`server/http-plane/emmu-streaming-silicon-serving.ss`).
;;;
;;; Exposes 4 composable IoC routes (routed via `emmu-unified-serving-plane.ss`,
;;; Island-2 of `server/delta-strata/microkernel-serving.ss`, and live loopback
;;; TCP/HTTP1.1 + strict JSON-string-aware SSE `unified-http-listener.ss`):
;;;   - `POST /v1/emmu/sessions/resumable-wave/stream`
;;;   - `POST /v1/emmu/sessions/resumable-wave/resume/stream`
;;;   - `POST /v1/emmu/sessions/streaming-fabric/reap`
;;;   - `GET  /v1/emmu/sessions/streaming-fabric/telemetry`

(import :tao3k/kontinuum/runtime/emmu/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu/streaming-silicon-fabric
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export dispatch-emmu-streaming-silicon-route
        reset-emmu-streaming-silicon-serving!
        current-emmu-streaming-silicon-registry)

(def *ssf-serving-mu* (make-mutex 'ssf-serving-state))
(def *ssf-serving-reg* #f)

(def (%ensure-ssf-registry!)
  (mutex-lock! *ssf-serving-mu*)
  (with-catch
    (lambda (e) (mutex-unlock! *ssf-serving-mu*) (raise e))
    (lambda ()
      (unless *ssf-serving-reg*
        (set! *ssf-serving-reg*
          (make-streaming-silicon-fabric-registry
            max-sessions: +ssf-default-max-sessions+
            static-cap-bytes: +ssf-default-static-cap-bytes+
            headroom-bps: +ssf-default-headroom-bps+
            min-reserve-bytes: +ssf-default-min-reserve-bytes+
            fallback-bytes: +ssf-default-fallback-bytes+)))
      (let ((r *ssf-serving-reg*))
        (mutex-unlock! *ssf-serving-mu*)
        r))))

(def (current-emmu-streaming-silicon-registry)
  (%ensure-ssf-registry!))

(def (reset-emmu-streaming-silicon-serving! registry: (custom-reg #f))
  (mutex-lock! *ssf-serving-mu*)
  (with-catch
    (lambda (e) (mutex-unlock! *ssf-serving-mu*) (raise e))
    (lambda ()
      (set! *ssf-serving-reg*
        (or custom-reg
            (make-streaming-silicon-fabric-registry
              max-sessions: +ssf-default-max-sessions+
              static-cap-bytes: +ssf-default-static-cap-bytes+
              headroom-bps: +ssf-default-headroom-bps+
              min-reserve-bytes: +ssf-default-min-reserve-bytes+
              fallback-bytes: +ssf-default-fallback-bytes+)))
      (mutex-unlock! *ssf-serving-mu*))))

(def +ssf-max-force-evict+ 1024)
(def +ssf-max-u32+ #xffffffff)
(def +ssf-max-ts-ms+ #xfffffffffffffff)

;; Fail-closed exact integer extractor for JSON request fields (`F19`, ADR-0161).
;; Returns `'invalid` when `key` is present with a non-exact-integer or out-of-range value.
(def (%ssf-opt-int j key default min-v max-v)
  (if (not (hash-key? j key))
    default
    (let ((v (hash-get j key)))
      (if (and (integer? v) (exact? v) (>= v min-v) (<= v max-v))
        v
        'invalid))))

(def (%ssf-any-invalid? xs)
  (ormap (lambda (v) (eq? v 'invalid)) xs))

(def (%ssf-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%ssf-tel->hash tel)
  (hash ("hardware_ssf_caps" (cdr (assq 'hardware-ssf-caps tel)))
        ("max_sessions" (cdr (assq 'max-sessions tel)))
        ("static_cap_bytes" (cdr (assq 'static-cap-bytes tel)))
        ("headroom_bps" (cdr (assq 'headroom-bps tel)))
        ("min_reserve_bytes" (cdr (assq 'min-reserve-bytes tel)))
        ("fallback_bytes" (cdr (assq 'fallback-bytes tel)))
        ("parked_sessions" (cdr (assq 'parked-sessions tel)))
        ("active_sessions" (cdr (assq 'active-sessions tel)))
        ("completed_sessions" (cdr (assq 'completed-sessions tel)))
        ("expired_sessions" (cdr (assq 'expired-sessions tel)))
        ("streams_started" (cdr (assq 'streams-started tel)))
        ("streams_parked" (cdr (assq 'streams-parked tel)))
        ("streams_resumed" (cdr (assq 'streams-resumed tel)))
        ("streams_completed" (cdr (assq 'streams-completed tel)))
        ("emitted_tokens_total" (cdr (assq 'emitted-tokens-total tel)))
        ("replay_rejected_total" (cdr (assq 'replay-rejected-total tel)))
        ("ahead_rejected_total" (cdr (assq 'ahead-rejected-total tel)))
        ("tenant_rejected_total" (cdr (assq 'tenant-rejected-total tel)))
        ("expired_rejected_total" (cdr (assq 'expired-rejected-total tel)))
        ("quarantine_downgrades_total" (cdr (assq 'quarantine-downgrades-total tel)))))

(def (%ssf-bank-tel->hash btel)
  (hash ("max_slots" (cdr (assq 'max-slots btel)))
        ("active_slots" (cdr (assq 'active-slots btel)))
        ("opening_slots" (cdr (assq 'opening-slots btel)))
        ("idle_slots" (cdr (assq 'idle-slots btel)))
        ("empty_slots" (cdr (assq 'empty-slots btel)))
        ("opened_total" (cdr (assq 'opened-total btel)))
        ("closed_total" (cdr (assq 'closed-total btel)))
        ("conservation_ok" (cdr (assq 'conservation-ok? btel)))
        ("hits" (cdr (assq 'hits btel)))
        ("misses" (cdr (assq 'misses btel)))
        ("pressure_evictions" (cdr (assq 'pressure-evictions btel)))))

(def (dispatch-emmu-streaming-silicon-route method path body
                                            firewall-quarantined?-fn: (fw-q-fn #f)
                                            bank: (opt-bank #f)
                                            registry: (opt-reg #f)
                                            segment-exec-fn: (seg-exec-fn #f))
  (let ((bk (or opt-bank (current-emmu-resumable-silicon-bank)))
        (reg (or opt-reg (%ensure-ssf-registry!))))
    (cond
     ;; GET /v1/emmu/sessions/streaming-fabric/telemetry
     ((and (equal? method "GET")
           (string=? path "/v1/emmu/sessions/streaming-fabric/telemetry"))
      (let* ((btel (dual-silicon-bank-telemetry bk))
             (stel (streaming-silicon-fabric-telemetry reg))
             (probe (plan-streaming-segment-start 1
                      idle-slots: (cdr (assq 'idle-slots btel))
                      static-cap-bytes: (cdr (assq 'static-cap-bytes stel))
                      headroom-bps: (cdr (assq 'headroom-bps stel))
                      min-reserve-bytes: (cdr (assq 'min-reserve-bytes stel))
                      fallback-bytes: (cdr (assq 'fallback-bytes stel)))))
        (%ssf-json #t 200
          (hash ("hardware_ssf_caps" (streaming-silicon-fabric-caps))
                ("live_avail_mib" (cdr (assq 'live-avail-mib probe)))
                ("live_pressure_level" (cdr (assq 'live-pressure-level probe)))
                ("live_probe_ok" (cdr (assq 'live-probe-ok? probe)))
                ("effective_byte_budget" (cdr (assq 'effective-byte-budget probe)))
                ("bank" (%ssf-bank-tel->hash btel))
                ("streaming" (%ssf-tel->hash stel))))))

     ;; POST /v1/emmu/sessions/streaming-fabric/reap (`F19` fail-closed exact integer validation)
     ((and (equal? method "POST")
           (string=? path "/v1/emmu/sessions/streaming-fabric/reap"))
      (let ((j (if (= (string-length body) 0) (hash) (tl-parse-json body))))
        (if (not (hash-table? j))
            (%ssf-json #f 400 (hash ("error" "invalid-json-body")))
            (let* ((ov-uma?  (if (hash-get j "override_uma") #t #f))
                   (ov-avail (%ssf-opt-int j "override_avail_mib" 16384 0 +ssf-max-u32+))
                   (ov-press (%ssf-opt-int j "override_pressure_level" 0 0 16))
                   (ov-pok?  (if (hash-key? j "override_probe_ok") (if (hash-get j "override_probe_ok") #t #f) #t))
                   (now-ms   (%ssf-opt-int j "now_ms" #f 0 +ssf-max-ts-ms+))
                   (req-ev   (%ssf-opt-int j "force_evict_count" #f 0 +ssf-max-force-evict+)))
              (cond
               ((eq? req-ev 'invalid)
                (%ssf-json #f 400 (hash ("error" "invalid-force-evict-count"))))
               ((%ssf-any-invalid? (list ov-avail ov-press now-ms))
                (%ssf-json #f 400 (hash ("error" "invalid-reap-parameter"))))
               (else
                (let* ((btel     (dual-silicon-bank-telemetry bk))
                       (idle-now (cdr (assq 'idle-slots btel)))
                       (plan     (plan-streaming-segment-start 1
                                   override-uma?: ov-uma?
                                   override-avail-mib: ov-avail
                                   override-pressure-level: ov-press
                                   override-probe-ok?: ov-pok?
                                   idle-slots: idle-now))
                       (ev-want  (or req-ev (cdr (assq 'evict-idle-slots-target plan))))
                       (ev-now   (if (and (integer? ev-want) (> ev-want 0))
                                     (dual-silicon-bank-evict-under-pressure! bk ev-want)
                                     0))
                       (reaped   (reap-streaming-silicon-sessions! reg now-ms: now-ms)))
                  (%ssf-json #t 200
                    (hash ("evicted_idle_slots" ev-now)
                          ("reaped_expired_sessions" reaped)
                          ("effective_byte_budget" (cdr (assq 'effective-byte-budget plan)))
                          ("live_avail_mib" (cdr (assq 'live-avail-mib plan)))
                          ("live_pressure_level" (cdr (assq 'live-pressure-level plan)))
                          ("bank" (%ssf-bank-tel->hash (dual-silicon-bank-telemetry bk)))
                          ("streaming" (%ssf-tel->hash (streaming-silicon-fabric-telemetry reg))))))))))))

     ;; POST /v1/emmu/sessions/resumable-wave/stream
     ((and (equal? method "POST")
           (string=? path "/v1/emmu/sessions/resumable-wave/stream"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
            (%ssf-json #f 400 (hash ("error" "invalid-json-body")))
            (let ((tenant (or (hash-get j "tenant_domain") 0)))
              (if (not (rsb-valid-tenant-domain? tenant))
                  (%ssf-json #f 403 (hash ("error" "forbidden-invalid-tenant-domain")))
                  (let* ((fw-q? (or (and (procedure? fw-q-fn) (fw-q-fn tenant))
                                    (if (hash-get j "firewall_quarantined") #t #f)))
                         (audit? (if (hash-get j "audit_exact") #t #f))
                         (auto-tier? (if (hash-key? j "auto_tier_requested") (if (hash-get j "auto_tier_requested") #t #f) #t))
                         (ov-uma? (if (hash-get j "override_uma") #t #f))
                         (ov-avail (or (hash-get j "override_avail_mib") 16384))
                         (ov-press (or (hash-get j "override_pressure_level") 0))
                         (ov-pok? (if (hash-key? j "override_probe_ok") (if (hash-get j "override_probe_ok") #t #f) #t))
                         (min-fl (or (hash-get j "min_avail_floor_mib") 4096))
                         (trig (or (hash-get j "tier_trigger_avail_mib") 10240))
                         (tot-toks (or (hash-get j "total_tokens") 64))
                         (chunk-toks (or (hash-get j "chunk_tokens") 16))
                         (n-layers (or (hash-get j "n_layers") 16))
                         (n-experts (or (hash-get j "n_experts") 64))
                         (hdim (or (hash-get j "hidden_dim") 512))
                         (sffn (or (hash-get j "sffn") 256))
                         (shffn (or (hash-get j "shffn") 256))
                         (b-log (or (hash-get j "b_logical") 64))
                         (top-k (or (hash-get j "top_k") 4))
                         (vocab (or (hash-get j "vocab_size") 4096))
                         (n-reqs (or (hash-get j "n_reqs") 4))
                         (cands (or (hash-get j "cand_count") 256))
                         (c-think (or (hash-get j "candidate_think_elide") 160))
                         (c-jump (or (hash-get j "candidate_jump_fwd") 48))
                         (draft-w (or (hash-get j "draft_window") 16))
                         (raw-tps (or (hash-get j "raw_neural_tok_s") 1000000))
                         (ttl-ms (or (hash-get j "ttl_ms") +rsb-default-ttl-ms+))
                         (now-ms (hash-get j "now_ms")))
                    (let-values (((ok? code ctype body-or-err _meta)
                                  (start-streaming-silicon-wave!
                                    bk reg tenant
                                    total-tokens: tot-toks
                                    chunk-tokens: chunk-toks
                                    n-layers: n-layers
                                    n-experts: n-experts
                                    hidden-dim: hdim
                                    sffn: sffn
                                    shffn: shffn
                                    b-logical: b-log
                                    top-k: top-k
                                    vocab-size: vocab
                                    n-reqs: n-reqs
                                    cand-count: cands
                                    audit-exact?: audit?
                                    firewall-quarantined?: fw-q?
                                    auto-tier-requested?: auto-tier?
                                    override-uma?: ov-uma?
                                    override-avail-mib: ov-avail
                                    override-pressure-level: ov-press
                                    override-probe-ok?: ov-pok?
                                    min-avail-floor-mib: min-fl
                                    tier-trigger-avail-mib: trig
                                    cand-think-elide: c-think
                                    cand-jump-fwd: c-jump
                                    draft-window: draft-w
                                    raw-neural-tok-s: raw-tps
                                    ttl-ms: ttl-ms
                                    now-ms: now-ms
                                    segment-exec-fn: seg-exec-fn)))
                      (if ok?
                          (values code ctype body-or-err)
                          (%ssf-json #f code (hash ("error" body-or-err)))))))))))

     ;; POST /v1/emmu/sessions/resumable-wave/resume/stream
     ((and (equal? method "POST")
           (string=? path "/v1/emmu/sessions/resumable-wave/resume/stream"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
            (%ssf-json #f 400 (hash ("error" "invalid-json-body")))
            (let ((tenant (or (hash-get j "tenant_domain") 0))
                  (cid (hash-get j "checkpoint_id"))
                  (cursor (hash-get j "resume_cursor")))
              (cond
               ((not (rsb-valid-tenant-domain? tenant))
                (%ssf-json #f 403 (hash ("error" "forbidden-invalid-tenant-domain"))))
               ((not (and (string? cid) (> (string-length cid) 0)))
                (%ssf-json #f 400 (hash ("error" "missing-checkpoint-id"))))
               ((not (and (integer? cursor) (exact? cursor) (>= cursor 0)))
                (%ssf-json #f 400 (hash ("error" "missing-or-invalid-resume-cursor"))))
               (else
                (let* ((fw-q? (or (and (procedure? fw-q-fn) (fw-q-fn tenant))
                                  (if (hash-get j "firewall_quarantined") #t #f)))
                       (ov-uma? (if (hash-get j "override_uma") #t #f))
                       (ov-avail (or (hash-get j "override_avail_mib") 16384))
                       (ov-press (or (hash-get j "override_pressure_level") 0))
                       (ov-pok? (if (hash-key? j "override_probe_ok") (if (hash-get j "override_probe_ok") #t #f) #t))
                       (min-fl (or (hash-get j "min_avail_floor_mib") 4096))
                       (trig (or (hash-get j "tier_trigger_avail_mib") 10240))
                       (chunk-toks (hash-get j "chunk_tokens"))
                       (now-ms (hash-get j "now_ms")))
                  (let-values (((ok? code ctype body-or-err _meta)
                                (resume-streaming-silicon-wave!
                                  bk reg cid tenant cursor
                                  chunk-tokens: chunk-toks
                                  live-firewall-quarantined?: fw-q?
                                  override-uma?: ov-uma?
                                  override-avail-mib: ov-avail
                                  override-pressure-level: ov-press
                                  override-probe-ok?: ov-pok?
                                  min-avail-floor-mib: min-fl
                                  tier-trigger-avail-mib: trig
                                  now-ms: now-ms
                                  segment-exec-fn: seg-exec-fn)))
                    (if ok?
                        (values code ctype body-or-err)
                        (%ssf-json #f code (hash ("error" body-or-err))))))))))))
     (else #f))))
