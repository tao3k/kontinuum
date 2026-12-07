;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Live Composable IoC HTTP/SSE Serving Plane for ADR-0114 & ADR-0115:
;;;   Wires `ADR-0112` (11-Lever Metal 3 MoE Ring), `ADR-0113` (Causal Leaf-Tail
;;;   Extraction + ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head), `ADR-0114`
;;;   (Adaptive Inline-vs-Async UMA Head Governor + Closed-Loop Surgical CEGAR
;;;   Audit-Exact Escalation), and `ADR-0115` (13-Lever Graded-K + K64 Block-Sparse
;;;   DN + Online Fixed-Point Integer EMA Self-Calibrating Multi-Session Telemetry)
;;;   into composable IoC HTTP/SSE endpoints:
;;;     - `POST /v1/emmu/unified-wave`        (JSON plan, roofline & dispatch receipt)
;;;     - `POST /v1/emmu/unified-wave/stream` (text/event-stream SSE verified tokens)
;;;     - `POST /v1/emmu/sessions/wave`       (13-Lever calibrated multi-session wave)
;;;     - `GET  /v1/emmu/sessions/telemetry`  (per-tenant calibrated EMA + CEGAR state)
;;;
;;; Declaratively registered in `server/scheduler-plane/plane-roots.ss`.

(import :tao3k/kontinuum/runtime/emmu/adaptive-serving-wave
        :tao3k/kontinuum/runtime/emmu/unified-end2end-wave
        :tao3k/kontinuum/runtime/emmu/graded-sparse-serving
        :tao3k/kontinuum/server/delta-strata-dag-sealing)

(export dispatch-emmu-unified-wave-route
        reset-emmu-session-telemetry!)

(def *emmu-session-ema-mutex* (make-mutex 'emmu-session-ema))
(def *emmu-session-ema-table* (make-hash-table))

(def (reset-emmu-session-telemetry!)
  (dynamic-wind
    (lambda () (mutex-lock! *emmu-session-ema-mutex*))
    (lambda () (set! *emmu-session-ema-table* (make-hash-table)))
    (lambda () (mutex-unlock! *emmu-session-ema-mutex*))))

(def (%get-or-init-tenant-ema! (tenant : :fixnum))
  (or (hash-get *emmu-session-ema-table* tenant)
      (let ((st (make-online-ema-telemetry-state)))
        (hash-put! *emmu-session-ema-table* tenant st)
        st)))

(def (%extract-query-tenant-domain (path : :string))
  (let ((n (string-length path))
        (needle "tenant_domain="))
    (let lp ((i 0))
      (cond
       ((> (+ i (string-length needle)) n) #f)
       ((string=? (substring path i (+ i (string-length needle))) needle)
        (let* ((start (+ i (string-length needle)))
               (end (let lp2 ((j start))
                      (if (or (>= j n) (char=? (string-ref path j) #\&)) j (lp2 (+ j 1)))))
               (v (string->number (substring path start end))))
          (and (fixnum? v) (>= v 0) v)))
       (else (lp (+ i 1)))))))

(def (%asg-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

(def (%parse-positive-int j key default-val)
  (let ((v (hash-get j key)))
    (cond ((not v) default-val)
          ((and (fixnum? v) (> v 0)) v)
          (else #f))))

(def (%parse-nonneg-int j key default-val)
  (let ((v (hash-get j key)))
    (cond ((not v) default-val)
          ((and (fixnum? v) (>= v 0)) v)
          (else #f))))

;; Composable IoC HTTP/SSE router for the unified whole-layer EMMU serving plane.
;; Returns `(values status content-type body)` for handled routes or `#f` otherwise.
(def (dispatch-emmu-unified-wave-route (method : :string) (path : :string) (body : :string)
                                       live-executor: (live-executor #f))
  (cond
   ((and (equal? method "POST")
         (or (equal? path "/v1/emmu/unified-wave")
             (equal? path "/v1/emmu/unified-wave/stream")))
    (let ((j (tl-parse-json body)))
      (if (not j)
          (%asg-json-resp #f 400 (hash ("error" "invalid-json-body")))
          (let* ((tenant   (%parse-nonneg-int j "tenant_domain" 0))
                 (n-reqs   (%parse-positive-int j "n_reqs" 32))
                 (seq-len  (%parse-positive-int j "seq_len" 128))
                 (vocab    (%parse-positive-int j "vocab_size" 16384))
                 (hdim     (%parse-positive-int j "hidden_dim" 512))
                 (gpu-us   (%parse-positive-int j "gpu_wave_us" 3910))
                 (lmh-us   (%parse-nonneg-int j "est_lmhead_us" 150))
                 (spawn-us (%parse-nonneg-int j "spawn_overhead_us" 1500))
                 (avail-mb (%parse-nonneg-int j "live_avail_mib" 8192))
                 (plvl     (%parse-nonneg-int j "os_pressure_level" 0))
                 (dirty    (%parse-nonneg-int j "dirty_count" 0))
                 (audit?   (if (hash-get j "audit_exact") #t #f))
                 (cands-in (hash-get j "req_cand_lists")))
            (cond
             ((or (not tenant) (= tenant 0))
              (%asg-json-resp #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((or (not n-reqs) (not seq-len) (not vocab) (not hdim)
                  (not gpu-us) (not lmh-us) (not spawn-us)
                  (not avail-mb) (not plvl) (not dirty)
                  (< hdim 256) (not (= (modulo hdim 256) 0)))
              (%asg-json-resp #f 400 (hash ("error" "invalid-wave-geometry-or-params"))))
             ((or (not (list? cands-in)) (null? cands-in))
              (%asg-json-resp #f 422 (hash ("error" "empty-active-subspace-0-rows-loaded"))))
             (else
              (with-catch
                (lambda (e)
                  (%asg-json-resp #f 422 (hash ("error" "subspace-or-contract-rejected"))))
                (lambda ()
                  (let* ((union-u32 (coalesce-active-subspace-union cands-in vocab))
                         (cand-cnt  (u32vector-length union-u32))
                         (asg-pol   (make-adaptive-serving-governor-policy
                                     spawn-overhead-us: spawn-us
                                     max-surgical-rounds: 1
                                     min-headroom-mib: 1024
                                     audit-exact?: audit?))
                         (e2e-pol   (make-unified-e2e-wave-policy
                                     vocab-size: vocab hidden-dim: hdim
                                     max-reqs: n-reqs max-cands: (max cand-cnt 1)
                                     k-top: (min 4 cand-cnt) audit-exact?: audit?)))
                    (if (not (admit-adaptive-serving-wave?
                              asg-pol tenant n-reqs seq-len vocab cand-cnt avail-mb plvl))
                        (%asg-json-resp #f 429 (hash ("error" "serving-wave-admission-denied")))
                        (let* ((dplan (select-adaptive-head-dispatch-mode asg-pol gpu-us lmh-us))
                               (cplan (plan-cegar-surgical-escalation asg-pol n-reqs (min dirty n-reqs)))
                               (eplan (plan-unified-e2e-wave e2e-pol n-reqs seq-len cand-cnt tenant))
                               (mode  (cdr (assq 'dispatch-mode dplan))))
                          (if (equal? path "/v1/emmu/unified-wave/stream")
                              (let* ((exec-res (and (procedure? live-executor)
                                                    (live-executor asg-pol e2e-pol union-u32 dplan cplan)))
                                     (fids (if exec-res
                                               (cdr (assq 'final-ids exec-res))
                                               (let ((v (make-u32vector n-reqs (u32vector-ref union-u32 0)))) v)))
                                     (fsc  (if exec-res
                                               (cdr (assq 'final-scores exec-res))
                                               (make-f32vector n-reqs 1.0)))
                                     (up   (if exec-res
                                               (cdr (assq 'upgraded-count exec-res))
                                               (cdr (assq 'eff-dirty-count cplan)))))
                                (values 200 "text/event-stream"
                                        (format-unified-wave-sse-frames fids fsc mode up)))
                              (%asg-json-resp
                               #t 200
                               (hash ("dispatch_mode" (symbol->string mode))
                                     ("inline_cost_us" (cdr (assq 'inline-cost-us dplan)))
                                     ("async_cost_us" (cdr (assq 'async-cost-us dplan)))
                                     ("chosen_cost_us" (cdr (assq 'chosen-cost-us dplan)))
                                     ("union_cand_count" cand-cnt)
                                     ("leaf_tail_cut_x" (cdr (assq 'leaf-tail-cut-x eplan)))
                                     ("vocab_subspace_cut_x" (cdr (assq 'vocab-subspace-cut-x eplan)))
                                     ("compound_lmhead_cut_x" (cdr (assq 'compound-lmhead-cut-x eplan)))
                                     ("cegar_surgical_rounds" (cdr (assq 'surgical-rounds cplan)))
                                     ("cegar_dirty_count" (cdr (assq 'eff-dirty-count cplan)))
                                     ("cegar_clean_frozen" (cdr (assq 'eff-clean-frozen cplan)))
                                     ("require_q4k_lock" (cdr (assq 'require-q4k-lock cplan)))
                                     ("audit_exact" audit?)))))))))))))))
   ;; ADR-0115: 13-Lever Graded-K + K64 Block-Sparse DN + Self-Calibrating EMA Session Wave
   ((and (equal? method "POST")
         (equal? path "/v1/emmu/sessions/wave"))
    (let ((j (tl-parse-json body)))
      (if (not j)
          (%asg-json-resp #f 400 (hash ("error" "invalid-json-body")))
          (let* ((tenant   (%parse-nonneg-int j "tenant_domain" 0))
                 (n-reqs   (%parse-positive-int j "n_reqs" 32))
                 (seq-len  (%parse-positive-int j "seq_len" 128))
                 (vocab    (%parse-positive-int j "vocab_size" 16384))
                 (top-k    (%parse-positive-int j "top_k" 4))
                 (ffn-dim  (%parse-positive-int j "sparse_ffn_dim" 512))
                 (obs-gpu  (%parse-positive-int j "obs_gpu_us" 3200))
                 (obs-lmh  (%parse-nonneg-int j "obs_lmhead_us" 150))
                 (obs-spn  (%parse-nonneg-int j "obs_spawn_us" 1500))
                 (avail-mb (%parse-nonneg-int j "live_avail_mib" 8192))
                 (plvl     (%parse-nonneg-int j "os_pressure_level" 0))
                 (dirty    (%parse-nonneg-int j "dirty_count" 0))
                 (ctau     (%parse-nonneg-int j "conv_skip_tau_bps" 2000))
                 (gceil    (%parse-nonneg-int j "graded_k_ceil_bps" 6500))
                 (gfloor   (%parse-nonneg-int j "graded_k_floor" 2))
                 (dmass    (%parse-nonneg-int j "dn_block_energy_mass_bps" 9000))
                 (dmin     (%parse-positive-int j "dn_min_active_blocks" 2))
                 (audit?   (if (hash-get j "audit_exact") #t #f))
                 (cands-in (hash-get j "req_cand_lists")))
            (cond
             ((or (not tenant) (= tenant 0))
              (%asg-json-resp #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((or (not n-reqs) (not seq-len) (not vocab) (not top-k) (not ffn-dim)
                  (not obs-gpu) (not obs-lmh) (not obs-spn) (not avail-mb)
                  (not plvl) (not dirty) (not ctau) (not gceil) (not gfloor)
                  (not dmass) (not dmin))
              (%asg-json-resp #f 400 (hash ("error" "invalid-session-wave-params"))))
             ((or (not (list? cands-in)) (null? cands-in))
              (%asg-json-resp #f 422 (hash ("error" "empty-active-subspace-0-rows-loaded"))))
             (else
              (with-catch
                (lambda (e)
                  (%asg-json-resp #f 422 (hash ("error" "13lever-contract-rejected"))))
                (lambda ()
                  (let* ((union-u32 (coalesce-active-subspace-union cands-in vocab))
                         (cand-cnt  (u32vector-length union-u32))
                         (asg-pol   (make-adaptive-serving-governor-policy
                                      spawn-overhead-us: obs-spn
                                      max-surgical-rounds: 1
                                      min-headroom-mib: 1024
                                      audit-exact?: audit?))
                         (gss-pol   (make-graded-sparse-serving-policy
                                      conv-skip-tau-bps: ctau
                                      graded-k-ceil-bps: gceil
                                      graded-k-floor: gfloor
                                      dn-block-energy-mass-bps: dmass
                                      dn-min-active-blocks: dmin
                                      audit-exact?: audit?)))
                    (if (not (admit-adaptive-serving-wave?
                              asg-pol tenant n-reqs seq-len vocab cand-cnt avail-mb plvl))
                        (%asg-json-resp #f 429 (hash ("error" "serving-wave-admission-denied")))
                        (let* ((p13 (plan-13lever-graded-sparse-wave gss-pol top-k ffn-dim))
                               (eff-dirty (min dirty n-reqs))
                               (snap
                                (dynamic-wind
                                  (lambda () (mutex-lock! *emmu-session-ema-mutex*))
                                  (lambda ()
                                    (let* ((st (if (= tenant 0) #f (%get-or-init-tenant-ema! tenant)))
                                           (em (update-online-ema-telemetry! st obs-gpu obs-lmh obs-spn))
                                           (dp (select-calibrated-ema-dispatch gss-pol st))
                                           (mg (adapt-cegar-margin! gss-pol st n-reqs eff-dirty)))
                                      (list em dp mg)))
                                  (lambda () (mutex-unlock! *emmu-session-ema-mutex*))))
                               (em (car snap))
                               (dp (cadr snap))
                               (mg (caddr snap)))
                          (%asg-json-resp
                           #t 200
                           (hash ("tenant_domain" tenant)
                                 ("hardware_13lever_caps" (graded-sparse-serving-caps))
                                 ("dispatch_mode" (symbol->string (cdr (assq 'dispatch-mode dp))))
                                 ("chosen_cost_us" (cdr (assq 'chosen-cost-us dp)))
                                 ("ema_gpu_us" (cdr (assq 'ema-gpu-us em)))
                                 ("ema_lmhead_us" (cdr (assq 'ema-lmhead-us em)))
                                 ("ema_spawn_us" (cdr (assq 'ema-spawn-us em)))
                                 ("waves_observed" (cdr (assq 'waves-observed em)))
                                 ("eff_conv_tau_bps" (cdr (assq 'eff-conv-tau-bps p13)))
                                 ("eff_graded_ceil_bps" (cdr (assq 'eff-graded-ceil-bps p13)))
                                 ("eff_graded_floor" (cdr (assq 'eff-graded-floor p13)))
                                 ("eff_dn_mass_bps" (cdr (assq 'eff-dn-mass-bps p13)))
                                 ("use_graded_k" (cdr (assq 'use-graded-k? p13)))
                                 ("use_blk_sparse_dn" (cdr (assq 'use-blk-sparse-dn? p13)))
                                 ("cegar_next_margin_milli" (cdr (assq 'next-margin-milli mg)))
                                 ("cegar_margin_action" (symbol->string (cdr (assq 'action mg))))
                                 ("cegar_dirty_rate_bps" (cdr (assq 'dirty-rate-bps mg)))
                                 ("union_cand_count" cand-cnt)
                                 ("audit_exact" audit?))))))))))))))
   ;; ADR-0115: Per-Tenant Online Calibrated EMA + CEGAR Telemetry Inspection
   ((and (equal? method "GET")
         (>= (string-length path) 27)
         (string=? (substring path 0 27) "/v1/emmu/sessions/telemetry"))
    (let* ((q-ten (%extract-query-tenant-domain path))
           (j     (and (not q-ten) (> (string-length body) 0) (tl-parse-json body)))
           (tenant (or q-ten (and j (%parse-nonneg-int j "tenant_domain" 0)) 0)))
      (if (or (not (fixnum? tenant)) (= tenant 0))
          (%asg-json-resp #f 403 (hash ("error" "forbidden-zero-tenant-domain")))
          (let ((snap
                 (dynamic-wind
                   (lambda () (mutex-lock! *emmu-session-ema-mutex*))
                   (lambda ()
                     (let ((st (hash-get *emmu-session-ema-table* tenant)))
                       (and st
                            (list (OnlineEmaTelemetryState-ema-gpu-us st)
                                  (OnlineEmaTelemetryState-ema-lmhead-us st)
                                  (OnlineEmaTelemetryState-ema-spawn-us st)
                                  (OnlineEmaTelemetryState-waves-observed st)
                                  (OnlineEmaTelemetryState-cur-margin-milli st)
                                  (OnlineEmaTelemetryState-clean-streak st)))))
                   (lambda () (mutex-unlock! *emmu-session-ema-mutex*)))))
            (if (not snap)
                (%asg-json-resp #t 200
                                (hash ("tenant_domain" tenant)
                                      ("initialized" #f)
                                      ("waves_observed" 0)
                                      ("hardware_13lever_caps" (graded-sparse-serving-caps))))
                (%asg-json-resp #t 200
                                (hash ("tenant_domain" tenant)
                                      ("initialized" #t)
                                      ("ema_gpu_us" (list-ref snap 0))
                                      ("ema_lmhead_us" (list-ref snap 1))
                                      ("ema_spawn_us" (list-ref snap 2))
                                      ("waves_observed" (list-ref snap 3))
                                      ("cur_margin_milli" (list-ref snap 4))
                                      ("clean_streak" (list-ref snap 5))
                                      ("hardware_13lever_caps" (graded-sparse-serving-caps)))))))))
   (else #f)))
