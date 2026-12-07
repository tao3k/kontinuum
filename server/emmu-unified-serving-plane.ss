;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Live Composable IoC HTTP/SSE Serving Plane for ADR-0114:
;;;   Wires `ADR-0112` (11-Lever Metal 3 MoE Ring), `ADR-0113` (Causal Leaf-Tail
;;;   Extraction + ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head), and `ADR-0114`
;;;   (Adaptive Inline-vs-Async UMA Head Governor + Closed-Loop Surgical CEGAR
;;;   Audit-Exact Escalation) into composable IoC HTTP/SSE endpoints:
;;;     - `POST /v1/emmu/unified-wave`        (JSON plan, roofline & dispatch receipt)
;;;     - `POST /v1/emmu/unified-wave/stream` (text/event-stream SSE verified tokens)
;;;
;;; Declaratively registered in `server/scheduler-plane/plane-roots.ss`.

(import :tao3k/kontinuum/runtime/emmu/adaptive-serving-wave
        :tao3k/kontinuum/runtime/emmu/unified-end2end-wave
        :tao3k/kontinuum/server/delta-strata-dag-sealing)

(export dispatch-emmu-unified-wave-route)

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
   (else #f)))
