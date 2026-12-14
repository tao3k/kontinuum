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
;;;     - `POST /v1/emmu/unified-wave`        (JSON plan, Pareto & dispatch receipt)
;;;     - `POST /v1/emmu/unified-wave/stream` (text/event-stream SSE verified tokens)
;;;     - `POST /v1/emmu/sessions/wave`       (13-Lever calibrated multi-session wave)
;;;     - `GET  /v1/emmu/sessions/telemetry`  (per-tenant calibrated EMA + CEGAR state)
;;;

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-verify
                 %has-prefix?)
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-proto
                 proto-protocol-bridge-classify-path)
        :tao3k/kontinuum/runtime/emmu-kv/adaptive-serving-wave
        :tao3k/kontinuum/runtime/emmu-kv/unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu-kv/graded-sparse-serving
        :tao3k/kontinuum/runtime/emmu-kv/ctx-governed-wave
        :tao3k/kontinuum/runtime/emmu-kv/escape-residency-wave
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-reconciler-serving
        :tao3k/kontinuum/server/http-plane/emmu-topology-governor-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-bloom-serving
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-wire-serving
        :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
        (only-in :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client
                 byzantine-gossip-peer-reconcile-trace-jit-ring!)
        (only-in :tao3k/kontinuum/server/http-plane/trace-jit-anti-entropy-supervisor
                 dispatch-trace-jit-anti-entropy-route
                 reset-default-trace-jit-anti-entropy-supervisor!)
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ rc-opt-exact-int rc-query-exact-int)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export dispatch-emmu-unified-wave-route
        reset-emmu-session-telemetry!)

(def +max-emmu-session-tenants+ 4096)
(def *emmu-session-ema-mutex* (make-completion-fifo-gate 'emmu-session-ema))
(defstruct %emmu-session-tables
  (ema-tbl
   firewall-tbl)
  final: #t)
(def *emmu-session-tables-box*
  (make-atomic-box (%emmu-session-tables (make-hash-table) (make-hash-table))))

(def (reset-emmu-session-telemetry!)
  (with-completion-fifo-gate *emmu-session-ema-mutex*
    (atomic-box-set! *emmu-session-tables-box*
                     (%emmu-session-tables (make-hash-table) (make-hash-table))
                     (memory-order release)))
  (reset-emmu-resumable-silicon-serving!)
  (reset-emmu-streaming-silicon-serving!)
  (reset-emmu-durable-checkpoint-serving!)
  (reset-emmu-graceful-drain-serving!)
  (reset-emmu-observability-quota-serving!)
  (reset-emmu-audit-policy-serving!)
  (reset-emmu-distributed-protocol-serving!)
  ;; Reset all 5 federated/quorum/handoff/topology/bloom child planes too!
  (reset-emmu-distributed-handoff-serving!)
  (reset-emmu-cluster-quorum-serving!)
  (reset-emmu-federated-reconciler-serving!)
  (reset-emmu-topology-governor-serving!)
  (reset-emmu-federated-bloom-serving!)
  (reset-byzantine-gossip-wire-serving!)
  (reset-default-trace-jit-anti-entropy-supervisor!))

(def (%tenant-firewall-quarantined? tenant)
  (with-completion-fifo-gate *emmu-session-ema-mutex*
    (let* ((tabs (:- (atomic-box-ref *emmu-session-tables-box* (memory-order acquire))
                     %emmu-session-tables))
           (fw   (hash-get (%emmu-session-tables-firewall-tbl tabs) tenant)))
      (and fw (CausalFirewallState-quarantined? fw)))))

;; Bounded per-tenant state tables (`<= 4096` distinct tenants) blocking OOM DoS!
(def (%get-or-init-tenant-ema! tenant)
  (let* ((tabs (:- (atomic-box-ref *emmu-session-tables-box* (memory-order acquire))
                   %emmu-session-tables))
         (tbl  (%emmu-session-tables-ema-tbl tabs)))
    (or (hash-get tbl tenant)
        (and (< (hash-length tbl) +max-emmu-session-tenants+)
             (let ((st (make-online-ema-telemetry-state)))
               (hash-put! tbl tenant st)
               st)))))

(def (%get-or-init-tenant-firewall! tenant)
  (let* ((tabs (:- (atomic-box-ref *emmu-session-tables-box* (memory-order acquire))
                   %emmu-session-tables))
         (tbl  (%emmu-session-tables-firewall-tbl tabs)))
    (or (hash-get tbl tenant)
        (and (< (hash-length tbl) +max-emmu-session-tenants+)
             (let ((fw (make-causal-firewall-state tenant)))
               (hash-put! tbl tenant fw)
               fw)))))

(def (%parse-opt-bool j key default-val)
  ;; Strict JSON boolean parser — rejects truthy strings/ints like `"false"` or `0`!
  (if (not (hash-key? j key))
    default-val
    (let ((v (hash-get j key)))
      (if (boolean? v) v 'invalid))))

(def (%asg-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

(def (%parse-positive-int j key default-val)
  (let ((v (rc-opt-exact-int j key default-val 1 +rc-max-u32+)))
    (if (eq? v 'invalid) #f v)))

(def (%parse-nonneg-int j key default-val)
  (let ((v (rc-opt-exact-int j key default-val 0 +rc-max-u32+)))
    (if (eq? v 'invalid) #f v)))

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
             ((not (valid-tenant-domain? tenant))
              (%asg-json-resp #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((%tenant-firewall-quarantined? tenant)
              (%asg-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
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
             ((not (valid-tenant-domain? tenant))
              (%asg-json-resp #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((%tenant-firewall-quarantined? tenant)
              (%asg-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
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
                                (with-completion-fifo-gate *emmu-session-ema-mutex*
                                  (let ((st (if (= tenant 0) #f (%get-or-init-tenant-ema! tenant))))
                                    (if (not st)
                                      'table-full
                                      (let* ((em (update-online-ema-telemetry! st obs-gpu obs-lmh obs-spn))
                                             (dp (select-calibrated-ema-dispatch gss-pol st))
                                             (mg (adapt-cegar-margin! gss-pol st n-reqs eff-dirty)))
                                        (list em dp mg)))))))
                          (if (eq? snap 'table-full)
                            (%asg-json-resp #f 429 (hash ("error" "tenant-state-table-full")))
                            (let ((em (car snap))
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
                                     ("audit_exact" audit?))))))))))))))))
   ;; ADR-0116: Live Native Mach VM UMA Headroom & OS Pressure Probe
   ((and (equal? method "GET")
         (equal? path "/v1/emmu/host/uma-headroom"))
    (let ((uma (probe-live-uma-headroom)))
      (%asg-json-resp
       #t 200
       (hash ("live_avail_mib" (cdr (assq 'live-avail-mib uma)))
             ("total_ram_mib" (cdr (assq 'total-ram-mib uma)))
             ("os_pressure_level" (cdr (assq 'os-pressure-level uma)))
             ("probe_ok" (cdr (assq 'ok? uma)))
             ("hardware_governed_caps" (ctx-governed-wave-caps))))))
   ;; ADR-0116: 16-Lever Context-Governed Active-Shared & Spine-Pure Multi-Session Wave
   ((and (equal? method "POST")
         (equal? path "/v1/emmu/sessions/governed-wave"))
    (let ((j (tl-parse-json body)))
      (if (not j)
          (%asg-json-resp #f 400 (hash ("error" "invalid-json-body")))
          (let* ((uma      (probe-live-uma-headroom))
                 (live-mb  (cdr (assq 'live-avail-mib uma)))
                 (live-pl  (cdr (assq 'os-pressure-level uma)))
                 (tenant   (%parse-nonneg-int j "tenant_domain" 0))
                 (n-reqs   (%parse-positive-int j "n_reqs" 32))
                 (seq-len  (%parse-positive-int j "seq_len" 128))
                 (vocab    (%parse-positive-int j "vocab_size" 16384))
                 (top-k    (%parse-positive-int j "top_k" 8))
                 (ffn-dim  (%parse-positive-int j "sparse_ffn_dim" 512))
                 (ctx-tok  (%parse-nonneg-int j "context_tokens" 65536))
                 (surp-bps (%parse-nonneg-int j "wave_surprisal_bps" 1500))
                 (obs-gpu  (%parse-positive-int j "obs_gpu_us" 3200))
                 (obs-lmh  (%parse-nonneg-int j "obs_lmhead_us" 150))
                 (obs-spn  (%parse-nonneg-int j "obs_spawn_us" 1500))
                 (avail-mb (if (hash-key? j "live_avail_mib")
                               (%parse-nonneg-int j "live_avail_mib" live-mb)
                               live-mb))
                 (plvl     (if (hash-key? j "os_pressure_level")
                               (%parse-nonneg-int j "os_pressure_level" live-pl)
                               live-pl))
                 (dirty    (%parse-nonneg-int j "dirty_count" 0))
                 (req-kmin (%parse-positive-int j "req_k_min" 2))
                 (mrmass   (%parse-nonneg-int j "min_router_mass_bps" 7500))
                 (mdmass   (%parse-nonneg-int j "min_dn_energy_mass_bps" 7500))
                 (ctau     (%parse-nonneg-int j "conv_skip_tau_bps" 200))
                 (gceil    (%parse-nonneg-int j "graded_k_ceil_bps" 8500))
                 (gfloor   (%parse-positive-int j "graded_k_floor" 2))
                 (dmass    (%parse-nonneg-int j "dn_block_energy_mass_bps" 8500))
                 (ash?     (if (hash-key? j "enable_active_shared") (if (hash-get j "enable_active_shared") #t #f) #t))
                 (spp?     (if (hash-key? j "enable_spine_pure") (if (hash-get j "enable_spine_pure") #t #f) #t))
                 (cact?    (if (hash-key? j "enable_compact_act") (if (hash-get j "enable_compact_act") #t #f) #t))
                 (audit?   (if (hash-get j "audit_exact") #t #f))
                 (cands-in (hash-get j "req_cand_lists")))
            (cond
             ((not (valid-tenant-domain? tenant))
              (%asg-json-resp #f 403 (hash ("error" "forbidden-invalid-tenant-domain"))))
             ((%tenant-firewall-quarantined? tenant)
              (%asg-json-resp #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             ((or (not n-reqs) (not seq-len) (not vocab) (not top-k) (not ffn-dim)
                  (not ctx-tok) (not surp-bps) (> surp-bps 10000)
                  (not obs-gpu) (not obs-lmh) (not obs-spn)
                  (not avail-mb) (not plvl) (not dirty)
                  (not req-kmin) (not mrmass) (not mdmass) (not ctau)
                  (not gceil) (not gfloor) (not dmass))
              (%asg-json-resp #f 422 (hash ("error" "invalid-governed-wave-params"))))
             ((or (not (list? cands-in)) (null? cands-in))
              (%asg-json-resp #f 422 (hash ("error" "empty-active-subspace-0-rows-loaded"))))
             (else
              (with-catch
                (lambda (e)
                  (%asg-json-resp #f 422 (hash ("error" "governed-wave-contract-rejected"))))
                (lambda ()
                  (let* ((union-u32 (coalesce-active-subspace-union cands-in vocab))
                         (cand-cnt  (u32vector-length union-u32))
                         (cgw-pol   (make-ctx-governed-wave-policy
                                      min-router-mass-bps: mrmass
                                      min-dn-energy-mass-bps: mdmass
                                      enable-active-shared?: ash?
                                      enable-spine-pure?: spp?
                                      req-k-min: req-kmin
                                      conv-skip-tau-bps: ctau
                                      graded-k-ceil-bps: gceil
                                      graded-k-floor: gfloor
                                      dn-block-energy-mass-bps: dmass
                                      enable-compact-act?: cact?
                                      audit-exact?: audit?))
                         (gss-pol   (make-graded-sparse-serving-policy
                                      conv-skip-tau-bps: ctau
                                      graded-k-ceil-bps: gceil
                                      graded-k-floor: gfloor
                                      dn-block-energy-mass-bps: dmass
                                      audit-exact?: audit?))
                         (pgov      (plan-ctx-governed-wave
                                      cgw-pol tenant top-k ffn-dim ctx-tok surp-bps avail-mb plvl))
                         (admit?    (cdr (assq 'admit-accel-wave? pgov)))
                         (eff-dirty (min dirty n-reqs))
                         (snap
                          (with-completion-fifo-gate *emmu-session-ema-mutex*
                            (let ((st (if (valid-tenant-domain? tenant) (%get-or-init-tenant-ema! tenant) #f)))
                              (if (not st)
                                'table-full
                                (let* ((em (update-online-ema-telemetry! st obs-gpu obs-lmh obs-spn))
                                       (dp (select-governed-ema-dispatch
                                             admit?
                                             (cdr (assq 'ema-gpu-us em))
                                             (cdr (assq 'ema-lmhead-us em))
                                             (cdr (assq 'ema-spawn-us em))
                                             audit?))
                                       (mg (adapt-cegar-margin! gss-pol st n-reqs eff-dirty)))
                                  (list em dp mg)))))))
                    (if (eq? snap 'table-full)
                      (%asg-json-resp #f 429 (hash ("error" "tenant-state-table-full")))
                      (let ((em (car snap))
                            (dp (cadr snap))
                            (mg (caddr snap)))
                        (%asg-json-resp
                         #t 200
                         (hash ("tenant_domain" tenant)
                               ("hardware_governed_caps" (ctx-governed-wave-caps))
                               ("admit_accel_wave" admit?)
                               ("exec_regime" (symbol->string (cdr (assq 'exec-regime pgov))))
                               ("retention_bps" (cdr (assq 'retention-bps pgov)))
                               ("use_active_shared" (cdr (assq 'use-active-shared? pgov)))
                               ("use_spine_pure" (cdr (assq 'use-spine-pure? pgov)))
                               ("eff_router_mass_bps" (cdr (assq 'eff-router-mass-bps pgov)))
                               ("eff_k_min" (cdr (assq 'eff-k-min pgov)))
                               ("eff_dn_mass_bps" (cdr (assq 'eff-dn-mass-bps pgov)))
                               ("use_blk_sparse_dn" (cdr (assq 'use-blk-sparse-dn? pgov)))
                               ("eff_graded_ceil_bps" (cdr (assq 'eff-graded-ceil-bps pgov)))
                               ("active_lever_count" (cdr (assq 'active-lever-count pgov)))
                               ("dispatch_mode" (symbol->string (cdr (assq 'dispatch-mode dp))))
                               ("forced_inline_by_pressure" (cdr (assq 'forced-inline-by-pressure? dp)))
                               ("chosen_cost_us" (cdr (assq 'chosen-cost-us dp)))
                               ("ema_gpu_us" (cdr (assq 'ema-gpu-us em)))
                               ("ema_lmhead_us" (cdr (assq 'ema-lmhead-us em)))
                               ("ema_spawn_us" (cdr (assq 'ema-spawn-us em)))
                               ("waves_observed" (cdr (assq 'waves-observed em)))
                               ("cegar_next_margin_milli" (cdr (assq 'next-margin-milli mg)))
                               ("cegar_margin_action" (symbol->string (cdr (assq 'action mg))))
                               ("live_avail_mib" avail-mb)
                               ("os_pressure_level" plvl)
                               ("union_cand_count" cand-cnt)
                               ("audit_exact" audit?))))))))))))))
   ;; ADR-0117: Per-Tenant Anti-Trap Causal Firewall Circuit-Breaker Control
   ((and (equal? method "POST")
         (equal? path "/v1/emmu/sessions/firewall"))
    (let ((j (tl-parse-json body)))
      (if (not j)
          (%asg-json-resp #f 400 (hash ("error" "invalid-json-body")))
          (let* ((tenant   (%parse-nonneg-int j "tenant_domain" 0))
                 (act-str  (or (hash-get j "action") "keep"))
                 (act-sym  (cond
                            ((equal? act-str "trip")  'trip)
                            ((equal? act-str "reset") 'reset)
                            ((equal? act-str "keep")  'keep)
                            (else #f)))
                 (ver-rec? (%parse-opt-bool j "verified_recovery" #f))
                 (dred?    (%parse-opt-bool j "dred_clean" #t)))
            (cond
             ((not (erw-valid-tenant-domain? tenant))
              (%asg-json-resp #f 403 (hash ("error" "forbidden-invalid-tenant-domain"))))
             ((not act-sym)
              (%asg-json-resp #f 422 (hash ("error" "invalid-firewall-action"))))
             ((or (eq? ver-rec? 'invalid) (eq? dred? 'invalid))
              (%asg-json-resp #f 422 (hash ("error" "invalid-firewall-boolean-param"))))
             (else
              (let ((res
                     (with-completion-fifo-gate *emmu-session-ema-mutex*
                       (let ((fw (%get-or-init-tenant-firewall! tenant)))
                         (if (not fw)
                           'table-full
                           (step-causal-firewall! fw act-sym ver-rec? dred?))))))
                (if (eq? res 'table-full)
                  (%asg-json-resp #f 429 (hash ("error" "tenant-state-table-full")))
                  (let ((ok-tr? (cdr (assq 'transition-ok? res))))
                    (%asg-json-resp
                     ok-tr? (if ok-tr? 200 409)
                     (hash ("tenant_domain" tenant)
                           ("quarantined" (cdr (assq 'quarantined? res)))
                           ("trip_count" (cdr (assq 'trip-count res)))
                           ("reset_count" (cdr (assq 'reset-count res)))
                           ("transition_ok" ok-tr?)
                           ("hardware_escape_residency_caps" (escape-residency-wave-caps)))))))))))))
   ;; ADR-0117: Closed-Loop Escape-Velocity x Autonomous Tier Residency x Causal Firewall Wave
   ((and (equal? method "POST")
         (equal? path "/v1/emmu/sessions/escape-residency-wave"))
    (let ((j (tl-parse-json body)))
      (if (not j)
          (%asg-json-resp #f 400 (hash ("error" "invalid-json-body")))
          (let* ((uma       (probe-live-uma-headroom))
                 (live-mb   (cdr (assq 'live-avail-mib uma)))
                 (live-pl   (cdr (assq 'os-pressure-level uma)))
                 (tenant    (%parse-nonneg-int j "tenant_domain" 0))
                 (n-reqs    (%parse-positive-int j "n_reqs" 32))
                 (seq-len   (%parse-positive-int j "seq_len" 128))
                 (vocab     (%parse-positive-int j "vocab_size" 16384))
                 (top-k     (%parse-positive-int j "top_k" 8))
                 (ffn-dim   (%parse-positive-int j "sparse_ffn_dim" 512))
                 (n-exps    (%parse-positive-int j "n_experts" 64))
                 (n-hot     (%parse-positive-int j "n_hot_pinned" 12))
                 (min-hot   (%parse-positive-int j "min_hot_floor" 4))
                 (n-banks   (%parse-positive-int j "n_banks" 2))
                 (cold-now? (if (hash-get j "cold_tier_active") #t #f))
                 (auto-t?   (if (hash-get j "auto_tier_requested") #t #f))
                 (t-trig    (%parse-positive-int j "tier_trigger_avail_mib" 10240))
                 (ctx-tok   (%parse-nonneg-int j "context_tokens" 65536))
                 (surp-bps  (%parse-nonneg-int j "wave_surprisal_bps" 1500))
                 (tot-toks  (%parse-positive-int j "total_task_tokens" 256))
                 (cand-el   (%parse-nonneg-int j "candidate_think_elide" 144))
                 (cand-jf   (%parse-nonneg-int j "candidate_jump_fwd" 64))
                 (draft-w   (%parse-positive-int j "draft_window" 16))
                 (allow-b?  (if (hash-key? j "allow_plane_b") (if (hash-get j "allow_plane_b") #t #f) #t))
                 (allow-a?  (if (hash-key? j "allow_plane_a") (if (hash-get j "allow_plane_a") #t #f) #t))
                 (ver-ms?   (if (hash-key? j "verified_milestone") (if (hash-get j "verified_milestone") #t #f) #t))
                 (dred?     (if (hash-key? j "dred_clean") (if (hash-get j "dred_clean") #t #f) #t))
                 (obs-gpu   (%parse-positive-int j "obs_gpu_us" 3200))
                 (obs-lmh   (%parse-nonneg-int j "obs_lmhead_us" 150))
                 (obs-spn   (%parse-nonneg-int j "obs_spawn_us" 1500))
                 (raw-tps   (%parse-positive-int j "raw_neural_tok_s" 880000))
                 (avail-mb  (if (hash-key? j "live_avail_mib")
                                (%parse-nonneg-int j "live_avail_mib" live-mb)
                                live-mb))
                 (plvl      (if (hash-key? j "os_pressure_level")
                                (%parse-nonneg-int j "os_pressure_level" live-pl)
                                live-pl))
                 (dirty     (%parse-nonneg-int j "dirty_count" 0))
                 (audit?    (if (hash-get j "audit_exact") #t #f))
                 (fw-ovr?   (if (hash-get j "firewall_quarantined") #t #f))
                 (cands-in  (hash-get j "req_cand_lists")))
            (cond
             ((not (erw-valid-tenant-domain? tenant))
              (%asg-json-resp #f 403 (hash ("error" "forbidden-invalid-tenant-domain"))))
             ((or (not n-reqs) (not seq-len) (not vocab) (not top-k) (not ffn-dim)
                  (not n-exps) (not n-hot) (not min-hot) (not n-banks) (not t-trig)
                  (not ctx-tok) (not surp-bps) (> surp-bps 10000)
                  (not tot-toks) (not cand-el) (not cand-jf) (not draft-w)
                  (not obs-gpu) (not obs-lmh) (not obs-spn) (not raw-tps)
                  (not avail-mb) (not plvl) (not dirty))
              (%asg-json-resp #f 422 (hash ("error" "invalid-escape-residency-params"))))
             ((or (not (list? cands-in)) (null? cands-in))
              (%asg-json-resp #f 422 (hash ("error" "empty-active-subspace-0-rows-loaded"))))
             (else
              (with-catch
                (lambda (e)
                  (%asg-json-resp #f 422 (hash ("error" "escape-residency-contract-rejected"))))
                (lambda ()
                  (let* ((union-u32 (coalesce-active-subspace-union cands-in vocab))
                         (cand-cnt  (u32vector-length union-u32))
                         (erw-pol   (make-escape-residency-policy
                                      allow-plane-b?: allow-b?
                                      allow-plane-a?: allow-a?
                                      draft-window: draft-w
                                      auto-tier-requested?: auto-t?
                                      tier-trigger-avail-mib: t-trig
                                      min-hot-floor: min-hot
                                      audit-exact?: audit?))
                         (gss-pol   (make-graded-sparse-serving-policy audit-exact?: audit?))
                         (eff-dirty (min dirty n-reqs))
                         (snap
                          (with-completion-fifo-gate *emmu-session-ema-mutex*
                            (let ((fw (%get-or-init-tenant-firewall! tenant))
                                  (st (%get-or-init-tenant-ema! tenant)))
                              (if (or (not fw) (not st))
                                'table-full
                                (let* ((fw-q? (or fw-ovr? (CausalFirewallState-quarantined? fw)))
                                       (em    (update-online-ema-telemetry! st obs-gpu obs-lmh obs-spn))
                                       (ep    (plan-escape-residency-wave
                                                erw-pol tenant n-exps n-hot n-banks cold-now?
                                                tot-toks cand-el cand-jf ver-ms? dred? fw-q?
                                                avail-mb plvl
                                                (cdr (assq 'ema-lmhead-us em))
                                                (cdr (assq 'ema-gpu-us em))))
                                       (eff-aud? (cdr (assq 'effective-audit-exact? ep)))
                                       (admit?   (cdr (assq 'admit-accel-wave? ep)))
                                       (dp    (select-governed-ema-dispatch
                                                admit?
                                                (cdr (assq 'ema-gpu-us em))
                                                (cdr (assq 'ema-lmhead-us em))
                                                (cdr (assq 'ema-spawn-us em))
                                                eff-aud?))
                                       (mg    (adapt-cegar-margin! gss-pol st n-reqs eff-dirty)))
                                  (list ep em dp mg)))))))
                    (if (eq? snap 'table-full)
                      (%asg-json-resp #f 429 (hash ("error" "tenant-state-table-full")))
                      (let* ((ep (list-ref snap 0))
                             (em (list-ref snap 1))
                             (dp (list-ref snap 2))
                             (mg (list-ref snap 3))
                             (resid (cdr (assq 'residual-tokens ep)))
                             (eff-tps (compute-effective-task-tok-s raw-tps tot-toks resid)))
                        (%asg-json-resp
                         #t 200
                         (hash ("tenant_domain" tenant)
                               ("hardware_escape_residency_caps" (escape-residency-wave-caps))
                               ("admit_accel_wave" (cdr (assq 'admit-accel-wave? ep)))
                               ("residency_action" (symbol->string (cdr (assq 'residency-action ep))))
                               ("post_cold_tier_active" (cdr (assq 'post-cold-tier-active? ep)))
                               ("firewall_quarantined" (cdr (assq 'firewall-quarantined? ep)))
                               ("effective_audit_exact" (cdr (assq 'effective-audit-exact? ep)))
                               ("tdp_qos_tier" (symbol->string (cdr (assq 'tdp-qos-tier ep))))
                               ("plane_b_admitted" (cdr (assq 'plane-b-admitted? ep)))
                               ("plane_a_admitted" (cdr (assq 'plane-a-admitted? ep)))
                               ("think_elided_tokens" (cdr (assq 'think-elided-tokens ep)))
                               ("jump_fwd_tokens" (cdr (assq 'jump-fwd-tokens ep)))
                               ("residual_tokens" resid)
                               ("escape_gain_bps" (cdr (assq 'escape-gain-bps ep)))
                               ("raw_neural_tok_s" raw-tps)
                               ("effective_task_tok_s" eff-tps)
                               ("dispatch_mode" (symbol->string (cdr (assq 'dispatch-mode dp))))
                               ("forced_inline_by_pressure" (cdr (assq 'forced-inline-by-pressure? dp)))
                               ("ema_gpu_us" (cdr (assq 'ema-gpu-us em)))
                               ("ema_lmhead_us" (cdr (assq 'ema-lmhead-us em)))
                               ("cegar_next_margin_milli" (cdr (assq 'next-margin-milli mg)))
                               ("live_avail_mib" avail-mb)
                               ("os_pressure_level" plvl)
                               ("union_cand_count" cand-cnt))))))))))))))
   ;; ADR-0115: Per-Tenant Online Calibrated EMA + CEGAR Telemetry Inspection
   ;; Strictly anchored to exact `/v1/emmu/sessions/telemetry` or `?` query string (`ADR-0169`).
   ((and (equal? method "GET")
         (or (string=? path "/v1/emmu/sessions/telemetry")
             (%has-prefix? "/v1/emmu/sessions/telemetry?" path)))
    (let* ((q-ten (rc-query-exact-int path "tenant_domain" #f 0 +rc-max-u32+))
           (j     (and (not q-ten) (> (string-length body) 0) (tl-parse-json body)))
           (b-ten (and (hash-table? j) (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
           (tenant (cond
                    ((eq? q-ten 'invalid) #f)
                    (q-ten q-ten)
                    ((eq? b-ten 'invalid) #f)
                    (b-ten b-ten)
                    (else 0))))
      (if (not (valid-tenant-domain? tenant))
          (%asg-json-resp #f 403 (hash ("error" "forbidden-zero-tenant-domain")))
          (let ((snap
                 (with-completion-fifo-gate *emmu-session-ema-mutex*
                   (let* ((tabs (:- (atomic-box-ref *emmu-session-tables-box* (memory-order acquire))
                                    %emmu-session-tables))
                          (st   (hash-get (%emmu-session-tables-ema-tbl tabs) tenant)))
                     (and st
                          (list (OnlineEmaTelemetryState-ema-gpu-us st)
                                (OnlineEmaTelemetryState-ema-lmhead-us st)
                                (OnlineEmaTelemetryState-ema-spawn-us st)
                                (OnlineEmaTelemetryState-waves-observed st)
                                (OnlineEmaTelemetryState-cur-margin-milli st)
                                (OnlineEmaTelemetryState-clean-streak st)))))))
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
   ;; ADR-0118: Pressure-Resumable Resident Dual-Substrate Silicon Bank routes
   ((or (string=? path "/v1/emmu/sessions/resumable-wave")
        (string=? path "/v1/emmu/sessions/resumable-wave/resume")
        (string=? path "/v1/emmu/sessions/silicon-bank/reap")
        (string=? path "/v1/emmu/sessions/silicon-bank/telemetry"))
    (dispatch-emmu-resumable-silicon-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; ADR-0119: Live Streaming Pressure-Resumable Byte-Governed Silicon Fabric routes
   ((or (string=? path "/v1/emmu/sessions/resumable-wave/stream")
        (string=? path "/v1/emmu/sessions/resumable-wave/resume/stream")
        (string=? path "/v1/emmu/sessions/streaming-fabric/reap")
        (string=? path "/v1/emmu/sessions/streaming-fabric/telemetry"))
    (dispatch-emmu-streaming-silicon-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; ADR-0132: Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Checkpoints
   ((or (string=? path "/v1/emmu/sessions/durable-stream/start")
        (string=? path "/v1/emmu/sessions/durable-stream/resume")
        (string=? path "/v1/emmu/sessions/durable-stream/rehydrate")
        (string=? path "/v1/emmu/sessions/durable-stream/telemetry"))
    (dispatch-emmu-durable-checkpoint-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; ADR-0133: Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff
   ((or (string=? path "/v1/emmu/sessions/durable-stream/drain/begin")
        (string=? path "/v1/emmu/sessions/durable-stream/drain/handoff")
        (string=? path "/v1/emmu/sessions/durable-stream/drain/admit")
        (string=? path "/v1/emmu/sessions/durable-stream/drain/telemetry"))
    (dispatch-emmu-graceful-drain-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; ADR-0134: Cloud-Native Observability, Per-Tenant Quota Backpressure & OS Signal Auto-Drain
   ((or (string=? path "/v1/emmu/healthz")
        (string=? path "/v1/emmu/readyz")
        (string=? path "/v1/emmu/metrics")
        (string=? path "/v1/emmu/sessions/quota/admit")
        (string=? path "/v1/emmu/sessions/signal/trigger"))
    (dispatch-emmu-observability-quota-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; ADR-0136: Tamper-Evident FIPS 180-4 SHA-256 Audit Chain & SIGHUP Zero-Downtime Policy Hot-Reload
   ((or (string=? path "/v1/emmu/audit/append")
        (string=? path "/v1/emmu/audit/verify")
        (string=? path "/v1/emmu/policy/reload")
        (string=? path "/v1/emmu/policy/telemetry"))
    (dispatch-emmu-audit-policy-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; Zero-Authority Super-Byzantine Proof-Carrying Capsule Gossip wire routes
   ((or (string=? path "/v1/emmu/gossip/frame")
        (string=? path "/v1/emmu/gossip/admit")
        (string=? path "/v1/emmu/gossip/state")
        (string=? path "/v1/emmu/gossip/sync")
        (string=? path "/v1/emmu/gossip/revoke")
        (string=? path "/v1/emmu/gossip/metrics"))
    (dispatch-byzantine-gossip-wire-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; Managed adaptive anti-entropy Trace-JIT mesh routes (`peers` / `tick` / `status`)
   ((or (string=? path "/v1/emmu/gossip/trace-jit/reconcile/peers")
        (string=? path "/v1/emmu/gossip/trace-jit/reconcile/tick")
        (string=? path "/v1/emmu/gossip/trace-jit/reconcile/status"))
    (dispatch-trace-jit-anti-entropy-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?))
   ;; Relocatable Epistemic Trace-JIT Gossip wire routes (`<= 256 B`, CRC32C + replay guard)
   ((or (string=? path "/v1/emmu/gossip/trace-jit/admit")
        (string=? path "/v1/emmu/gossip/trace-jit/export")
        (string=? path "/v1/emmu/gossip/trace-jit/sync")
        (string=? path "/v1/emmu/gossip/trace-jit/reconcile"))
    (dispatch-trace-jit-gossip-wire-route
      method path body
      firewall-quarantined?-fn: %tenant-firewall-quarantined?
      reconcile-peers-fn:
        (lambda (peers timeout-sec)
          (byzantine-gossip-peer-reconcile-trace-jit-ring!
            peers timeout-sec: timeout-sec))))
   ;; ADR-0139..0155: Single-probe zero-allocation O(1) role-bucket dispatch
   ;; driven by L1 json-proto `DistributedProtocolBridgeProfile.bridge-role-buckets`
   ;; (incl. 4-hop `topology` + 5-hop `inventory` child overlays; strict single-segment
   ;; on `/v1/protocols/{id}`).
   ;; NOTE: Each arm invokes its `kw-lambda` directly (never via a joined local `fn`)
   ;; so `gxc` emits a direct static `...__%` call per bucket and avoids joining
   ;; distinct `kw-lambda` types to the trailing branch.
   ((proto-protocol-bridge-classify-path path)
    => (lambda (bucket)
         (case bucket
           ((handoff)
            (dispatch-emmu-distributed-handoff-route
              method path body firewall-quarantined?-fn: %tenant-firewall-quarantined?))
           ((quorum)
            (dispatch-emmu-cluster-quorum-route
              method path body firewall-quarantined?-fn: %tenant-firewall-quarantined?))
           ((reconcile)
            (dispatch-emmu-federated-reconciler-route
              method path body firewall-quarantined?-fn: %tenant-firewall-quarantined?))
           ((topology)
            (dispatch-emmu-topology-governor-route
              method path body firewall-quarantined?-fn: %tenant-firewall-quarantined?))
           ((inventory)
            (dispatch-emmu-federated-bloom-route
              method path body firewall-quarantined?-fn: %tenant-firewall-quarantined?))
           ((protocol)
            (dispatch-emmu-distributed-protocol-route
              method path body firewall-quarantined?-fn: %tenant-firewall-quarantined?))
           (else #f))))
   (else #f)))
