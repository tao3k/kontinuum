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

(import (only-in :std/sync/atomic
                 make-atomic-box atomic-box-ref atomic-box-set! memory-order)
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        :tao3k/kontinuum/runtime/emmu/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu/streaming-silicon-fabric
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export dispatch-emmu-streaming-silicon-route
        reset-emmu-streaming-silicon-serving!
        current-emmu-streaming-silicon-registry)

(def *ssf-serving-mu* (make-mutex 'ssf-serving-state))
(def *ssf-serving-reg-box* (make-atomic-box #f))

(def (%ensure-ssf-registry!)
  (or (atomic-box-ref *ssf-serving-reg-box* (memory-order acquire))
      (with-owned-mutex-wait *ssf-serving-mu*
        (or (atomic-box-ref *ssf-serving-reg-box* (memory-order acquire))
            (let ((r (make-streaming-silicon-fabric-registry
                       max-sessions: +ssf-default-max-sessions+
                       static-cap-bytes: +ssf-default-static-cap-bytes+
                       headroom-bps: +ssf-default-headroom-bps+
                       min-reserve-bytes: +ssf-default-min-reserve-bytes+
                       fallback-bytes: +ssf-default-fallback-bytes+)))
              (atomic-box-set! *ssf-serving-reg-box* r (memory-order release))
              r)))))

(def (current-emmu-streaming-silicon-registry)
  (%ensure-ssf-registry!))

(def (reset-emmu-streaming-silicon-serving! registry: (custom-reg #f))
  (with-owned-mutex-wait *ssf-serving-mu*
    (let ((r (or custom-reg
                 (make-streaming-silicon-fabric-registry
                   max-sessions: +ssf-default-max-sessions+
                   static-cap-bytes: +ssf-default-static-cap-bytes+
                   headroom-bps: +ssf-default-headroom-bps+
                   min-reserve-bytes: +ssf-default-min-reserve-bytes+
                   fallback-bytes: +ssf-default-fallback-bytes+))))
      (atomic-box-set! *ssf-serving-reg-box* r (memory-order release))
      (void))))

(def +ssf-max-force-evict+ 1024)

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
                   (ov-avail (rc-opt-exact-int j "override_avail_mib" 16384 0 +rc-max-u32+))
                   (ov-press (rc-opt-exact-int j "override_pressure_level" 0 0 16))
                   (ov-pok?  (if (hash-key? j "override_probe_ok") (if (hash-get j "override_probe_ok") #t #f) #t))
                   (now-ms   (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+))
                   (req-ev   (rc-opt-exact-int j "force_evict_count" #f 0 +ssf-max-force-evict+)))
              (cond
               ((eq? req-ev 'invalid)
                (%ssf-json #f 400 (hash ("error" "invalid-force-evict-count"))))
               ((rc-any-invalid? (list ov-avail ov-press now-ms))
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

     ;; POST /v1/emmu/sessions/resumable-wave/stream (`F19` complete fail-closed int validation)
     ((and (equal? method "POST")
           (string=? path "/v1/emmu/sessions/resumable-wave/stream"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
            (%ssf-json #f 400 (hash ("error" "invalid-json-body")))
            (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 1 +rc-max-u32+)))
              (if (or (eq? tenant 'invalid) (not (rsb-valid-tenant-domain? tenant)))
                  (%ssf-json #f 403 (hash ("error" "forbidden-invalid-tenant-domain")))
                  (let* ((fw-q? (or (and (procedure? fw-q-fn) (fw-q-fn tenant))
                                    (if (hash-get j "firewall_quarantined") #t #f)))
                         (audit? (if (hash-get j "audit_exact") #t #f))
                         (auto-tier? (if (hash-key? j "auto_tier_requested") (if (hash-get j "auto_tier_requested") #t #f) #t))
                         (ov-uma? (if (hash-get j "override_uma") #t #f))
                         (ov-avail   (rc-opt-exact-int j "override_avail_mib" 16384 0 +rc-max-u32+))
                         (ov-press   (rc-opt-exact-int j "override_pressure_level" 0 0 16))
                         (ov-pok?    (if (hash-key? j "override_probe_ok") (if (hash-get j "override_probe_ok") #t #f) #t))
                         (min-fl     (rc-opt-exact-int j "min_avail_floor_mib" 4096 0 +rc-max-u32+))
                         (trig       (rc-opt-exact-int j "tier_trigger_avail_mib" 10240 0 +rc-max-u32+))
                         (tot-toks   (rc-opt-exact-int j "total_tokens" 64 1 +rc-max-u32+))
                         (chunk-toks (rc-opt-exact-int j "chunk_tokens" 16 1 +rc-max-u32+))
                         (n-layers   (rc-opt-exact-int j "n_layers" 16 1 1024))
                         (n-experts  (rc-opt-exact-int j "n_experts" 64 1 65536))
                         (hdim       (rc-opt-exact-int j "hidden_dim" 512 1 1048576))
                         (sffn       (rc-opt-exact-int j "sffn" 256 1 1048576))
                         (shffn      (rc-opt-exact-int j "shffn" 256 1 1048576))
                         (b-log      (rc-opt-exact-int j "b_logical" 64 1 65536))
                         (top-k      (rc-opt-exact-int j "top_k" 4 1 65536))
                         (vocab      (rc-opt-exact-int j "vocab_size" 4096 1 16777216))
                         (n-reqs     (rc-opt-exact-int j "n_reqs" 4 1 65536))
                         (cands      (rc-opt-exact-int j "cand_count" 256 1 1048576))
                         (c-think    (rc-opt-exact-int j "candidate_think_elide" 160 0 1048576))
                         (c-jump     (rc-opt-exact-int j "candidate_jump_fwd" 48 0 1048576))
                         (draft-w    (rc-opt-exact-int j "draft_window" 16 1 65536))
                         (raw-tps    (rc-opt-exact-int j "raw_neural_tok_s" 1000000 1 +rc-max-ts-ms+))
                         (ttl-ms     (rc-opt-exact-int j "ttl_ms" +rsb-default-ttl-ms+ 1 +rc-max-ts-ms+))
                         (now-ms     (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+)))
                    (if (rc-any-invalid?
                          (list ov-avail ov-press min-fl trig tot-toks chunk-toks n-layers n-experts
                                hdim sffn shffn b-log top-k vocab n-reqs cands c-think c-jump
                                draft-w raw-tps ttl-ms now-ms))
                        (%ssf-json #f 400 (hash ("error" "invalid-streaming-parameter")))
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
                              (%ssf-json #f code (hash ("error" body-or-err))))))))))))

     ;; POST /v1/emmu/sessions/resumable-wave/resume/stream (`F19` complete fail-closed int validation)
     ((and (equal? method "POST")
           (string=? path "/v1/emmu/sessions/resumable-wave/resume/stream"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
            (%ssf-json #f 400 (hash ("error" "invalid-json-body")))
            (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 1 +rc-max-u32+))
                  (cid (hash-get j "checkpoint_id"))
                  (cursor (hash-get j "resume_cursor")))
              (cond
               ((or (eq? tenant 'invalid) (not (rsb-valid-tenant-domain? tenant)))
                (%ssf-json #f 403 (hash ("error" "forbidden-invalid-tenant-domain"))))
               ((not (and (string? cid) (> (string-length cid) 0)))
                (%ssf-json #f 400 (hash ("error" "missing-checkpoint-id"))))
               ((not (and (integer? cursor) (exact? cursor) (>= cursor 0)))
                (%ssf-json #f 400 (hash ("error" "missing-or-invalid-resume-cursor"))))
               (else
                (let* ((fw-q? (or (and (procedure? fw-q-fn) (fw-q-fn tenant))
                                  (if (hash-get j "firewall_quarantined") #t #f)))
                       (ov-uma?    (if (hash-get j "override_uma") #t #f))
                       (ov-avail   (rc-opt-exact-int j "override_avail_mib" 16384 0 +rc-max-u32+))
                       (ov-press   (rc-opt-exact-int j "override_pressure_level" 0 0 16))
                       (ov-pok?    (if (hash-key? j "override_probe_ok") (if (hash-get j "override_probe_ok") #t #f) #t))
                       (min-fl     (rc-opt-exact-int j "min_avail_floor_mib" 4096 0 +rc-max-u32+))
                       (trig       (rc-opt-exact-int j "tier_trigger_avail_mib" 10240 0 +rc-max-u32+))
                       (chunk-toks (rc-opt-exact-int j "chunk_tokens" #f 1 +rc-max-u32+))
                       (now-ms     (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+)))
                  (if (rc-any-invalid? (list ov-avail ov-press min-fl trig chunk-toks now-ms))
                      (%ssf-json #f 400 (hash ("error" "invalid-streaming-parameter")))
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
                            (%ssf-json #f code (hash ("error" body-or-err)))))))))))))
     (else #f))))
