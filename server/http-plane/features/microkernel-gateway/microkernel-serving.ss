;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Unified Multi-Island Serving Plane & Live C11 ADR-0113 ARM64 I8MM
;;; Q6_K Sparse LM-Head Async-Wave Scorer (`ADR-0126`, `REQ-SERV-1..5`).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines (`C_METAL_CUDA_FILES_CHANGED=0`),
;;; zero edits to sibling directories (`runtime/emmu-kv/*`, `server/http-plane/features/cluster-gateway/*`,
;;; `server/http-plane/emmu-unified-serving-plane.ss`).
;;;
;;; Closes post-rebase audit findings (`498fa921`):
;;;   - `F12`: Fail-closed 64-bit-safe `u32` tenant seal (`[1, 2^32 - 1]`, HTTP
;;;            `403`, zero default fallback) enforced BEFORE any C11 `uint32_t`
;;;            boundary or delegation to `ADR-0114` / `REQ-IDWR-72..74`.
;;;   - `F13`: Strict `:std/encoding/json` (`tl-parse-json`) and exact / segment-
;;;            bounded prefix dispatch (blocks path-suffix smuggling).
;;;   - `F14`: Single canonical 3-value IoC HTTP/SSE gateway unifying Island 1
;;;            (`/v1/serving/*`, `/v1/microkernel/async/*`, `/v1/microkernel/*`,
;;;            `/v1/{cartridges,wavefront,traps,lookahead}/*`) and Island 2
;;;            (`/v1/emmu/unified-wave{,/stream}`), plus optional IoC hook for
;;;            Island 3 (`/health`, `/v1/models`, `/v1/8d/*`, `/v1/chat/completions`).
;;;   - `F15`: `make-adr0113-wavefront-scorer` wires REAL C11 ARM64 `I8MM Q6_K`
;;;            sparse `LM-Head` + optional CEGAR clean-freeze merge directly into
;;;            Stage 4 of `start-resumable-microkernel-wave!` / `resume-microkernel-wave!`.
;;;   - `F16`: `sanitize-sse-payload` catches non-finite Gambit float tokens
;;;            (`+nan.0`, `-nan.0`, `+inf.0`, `-inf.0`) before emitting SSE frames.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-verify
                 %has-prefix?)
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/server/wire/route-contract
        (except-in :tao3k/kontinuum/server/wire/features/route-dispatch/interface Feature)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane)

(export (struct-out unified-serving-gateway)
        make-adr0113-wavefront-scorer
        sanitize-sse-payload
        new-unified-serving-gateway
        unified-serving-gateway-telemetry
        dispatch-unified-microkernel-serving-route)

(def (%srv-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

;;; =========================================================================
;;; 1. Finite-Float SSE Payload Sanitizer (`F16` / `ADR-0127` JSON-Aware Guard)
;;; =========================================================================

;; Delegates to Plane-2 JSON-string-aware lexer (`sanitize-json-aware-sse-payload`):
;; replaces ONLY bare unquoted Gambit non-finite float tokens (`+nan.0`, `-nan.0`,
;; `+inf.0`, `-inf.0`) at JSON value boundaries with `null`, keeping quoted JSON
;; string literals bit-exact. Returns `(values clean? sanitized-str replaced-count)`.
(def (sanitize-sse-payload (sse-body : :string))
  (let-values (((clean? san bare-cnt _q-cnt) (sanitize-json-aware-sse-payload sse-body)))
    (values clean? san bare-cnt)))

;;; =========================================================================
;;; 2. Live C11 ADR-0113 ARM64 I8MM Q6_K Stage-4 Wavefront Scorer (`REQ-SERV-4`)
;;; =========================================================================

(def (%embed-hidden-f32 (src : :f32vector) (hidden-dim : :fixnum))
  (let ((sn (f32vector-length src))
        (dst (make-f32vector hidden-dim 0.0)))
    (if (fx= sn 0)
      (values #f dst)
      (let lp ((i 0))
        (if (fx>= i hidden-dim)
          (values #t dst)
          (let ((v (f32vector-ref src (fxmodulo i sn))))
            (if (not (finite? v))
              (values #f dst)
              (begin
                (f32vector-set! dst i v)
                (lp (fx+ i 1))))))))))

(def (%u32vec-all-below? (v : :u32vector) (limit : :fixnum))
  (let ((n (u32vector-length v)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) #t)
       ((>= (u32vector-ref v i) limit) #f)
       (else (lp (fx+ i 1)))))))

(def (%u32vec-rank (v : :u32vector) (tid : :integer))
  (let ((n (u32vector-length v)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) n)
       ((= (u32vector-ref v i) tid) i)
       (else (lp (fx+ i 1)))))))

;; Builds a cached, Actor-Fanout-safe Stage-4 `(score-fn tid staged-h)` backed by
;; REAL C11 `ADR-0113` `run-adr0113-sparse-q6k-cegar-step!` (`I8MM Q6_K` sparse
;; `LM-Head` + optional CEGAR clean-freeze merge).
;; Returns `(values #t 200 score-fn stats-fn)` or `(values #f code error-reason)`.
(def (make-adr0113-wavefront-scorer
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       (cand-ids-u32 : :u32vector)
       tenant-u32
       k-top: (k-top 2)
       margin-tau-milli: (marg-tau 250)
       softcap: (softcap 0.0)
       audit-exact?: (audit-exact? #f)
       verify-ids-u32: (ver-ids #f)
       verify-scores-f32: (ver-s #f))
  (let-values (((tok? tc tmsg) (validate-u32-tenant-domain tenant-u32)))
    (let ((cc (u32vector-length cand-ids-u32)))
      (cond
       ((not tok?) (values #f tc tmsg))
       ((or (fx<= vocab-size 0) (fx> vocab-size 262144)
            (fx< hidden-dim 256) (not (fx= (fxand hidden-dim 255) 0))
            (fx<= cc 0) (fx> cc 4096) (fx> cc vocab-size)
            (not (%u32vec-all-below? cand-ids-u32 vocab-size)))
        (values #f 400 "invalid-adr0113-scorer-params"))
       (else
        (let* ((eff-k   (fxmax 1 (fxmin k-top cc)))
               (mu      (make-completion-fifo-gate 'adr0113-wavefront-scorer))
               (doms    (u32vector tenant-u32))
               (cached  (make-atomic-box #f))
               (c11-cnt (make-atomic-fxbox 0))
               (tok-cnt (make-atomic-fxbox 0))
               (last-err (make-atomic-box #f)))
          (def (%ensure-eval! (staged-h : :f32vector))
            (or (atomic-box-ref cached (memory-order acquire))
                (with-completion-fifo-gate mu
                  (or (atomic-box-ref cached (memory-order acquire))
                      (let-values (((eok? y-f32) (%embed-hidden-f32 staged-h hidden-dim)))
                        (if (not eok?)
                          (begin
                            (atomic-box-set! last-err "non-finite-or-empty-staged-hidden" (memory-order release))
                            #f)
                          (let-values (((ok? code rep)
                                        (run-adr0113-sparse-q6k-cegar-step!
                                          vocab-size hidden-dim y-f32 doms cand-ids-u32
                                          1 1 tenant-u32
                                          k-top: eff-k
                                          margin-tau-milli: marg-tau
                                          softcap: softcap
                                          audit-exact?: audit-exact?
                                          verify-ids-u32: ver-ids
                                          verify-scores-f32: ver-s)))
                            (atomic-fxbox-fetch-add! c11-cnt 1 (memory-order relaxed))
                            (if (not ok?)
                              (begin
                                (atomic-box-set! last-err (list code rep) (memory-order release))
                                #f)
                              (let* ((t1-id  (u32vector-ref (hash-get rep "top1_ids_u32") 0))
                                     (t1-sc  (f32vector-ref (hash-get rep "top1_scores_f32") 0))
                                     (t2-sc  (f32vector-ref (hash-get rep "top2_scores_f32") 0))
                                     (mg     (hash-get rep "cegar_merge"))
                                     (mg-ok? (and (hash-table? mg) (= (hash-get mg "merge_rc") 0)))
                                     (fin-id (if mg-ok? (u32vector-ref (hash-get mg "out_ids_u32") 0) t1-id))
                                     (fin-sc (if mg-ok? (f32vector-ref (hash-get mg "out_scores_f32") 0) t1-sc))
                                     (base2  (if (finite? t2-sc) (min t2-sc (- fin-sc 0.01)) (- fin-sc 0.05)))
                                     (snap   (hash ("ok" #t)
                                                   ("c11_top1_id" t1-id)
                                                   ("c11_top1_score" t1-sc)
                                                   ("c11_top2_score" t2-sc)
                                                   ("final_top1_id" fin-id)
                                                   ("final_top1_score" fin-sc)
                                                   ("base_runner_up" base2)
                                                   ("dirty_count" (hash-get rep "dirty_count"))
                                                   ("clean_count" (hash-get rep "clean_count"))
                                                   ("nan_count" (hash-get rep "nan_count"))
                                                   ("isa_mode" (hash-get rep "isa_mode"))
                                                   ("lmhead_ms" (hash-get rep "lmhead_ms"))
                                                   ("bw_cut_x" (hash-get rep "bw_cut_x"))
                                                   ("saved_dram_mib" (hash-get rep "saved_dram_mib"))
                                                   ("audit_exact" (hash-get rep "audit_exact"))
                                                   ("cegar_replaced_dirty"
                                                    (if mg-ok? (hash-get mg "replaced_dirty") 0))
                                                   ("tenant_u32" tenant-u32)
                                                   ("cand_count" cc)
                                                   ("vocab_size" vocab-size)
                                                   ("hidden_dim" hidden-dim))))
                                (atomic-box-set! cached snap (memory-order release))
                                snap)))))))))
          (def (score-fn tid staged-h)
            (let ((snap (%ensure-eval! staged-h)))
              (atomic-fxbox-fetch-add! tok-cnt 1 (memory-order relaxed))
              (if (not snap)
                (error "adr0113-wavefront-scorer-failed"
                       (atomic-box-ref last-err (memory-order acquire)))
                (let ((fid (hash-get snap "final_top1_id"))
                      (fsc (hash-get snap "final_top1_score"))
                      (b2  (hash-get snap "base_runner_up")))
                  (if (= tid fid)
                    (if (finite? fsc) fsc 0.0)
                    (let* ((rk (%u32vec-rank cand-ids-u32 tid))
                           (sc (- b2 (* 0.001 (+ rk 1)))))
                      (if (finite? sc) sc -1.0)))))))
          (def (stats-fn)
            (let ((snap (atomic-box-ref cached (memory-order acquire))))
              (hash ("c11_calls"     (atomic-fxbox-ref c11-cnt (memory-order acquire)))
                    ("tokens_scored" (atomic-fxbox-ref tok-cnt (memory-order acquire)))
                    ("evaluated"     (and snap #t))
                    ("last_error"    (atomic-box-ref last-err (memory-order acquire)))
                    ("snapshot"      snap))))
          (values #t 200 score-fn stats-fn)))))))

;;; =========================================================================
;;; 3. Multi-Island Unified IoC HTTP/SSE Serving Gateway (`REQ-SERV-5`)
;;; =========================================================================

(defstruct unified-serving-gateway
  (mu wave-table emmu-dispatcher idwr-dispatcher
   total-requests serving-hits micro-async-hits micro-core-hits
   emmu-hits idwr-hits auth-403-blocked sse-sanitized-tokens)
  final: #t)

(def (%with-gw-lock (gw : unified-serving-gateway) thunk)
  (with-completion-fifo-gate gw.mu (thunk)))

(def (new-unified-serving-gateway (wt : async-microkernel-wave-table)
                                  emmu-dispatcher: (emmu-disp #f)
                                  idwr-dispatcher: (idwr-disp #f))
  (make-unified-serving-gateway
    (make-completion-fifo-gate 'unified-serving-gateway)
    wt emmu-disp idwr-disp
    0 0 0 0 0 0 0 0))

(def (unified-serving-gateway-telemetry (gw : unified-serving-gateway))
  (let ((wt-tel (async-wave-table-telemetry gw.wave-table))
        (disj   (verify-route-islands-disjoint)))
    (%with-gw-lock gw
      (lambda ()
        (hash ("total_requests" gw.total-requests)
              ("serving_hits" gw.serving-hits)
              ("micro_async_hits" gw.micro-async-hits)
              ("micro_core_hits" gw.micro-core-hits)
              ("emmu_hits" gw.emmu-hits)
              ("idwr_hits" gw.idwr-hits)
              ("auth_403_blocked" gw.auth-403-blocked)
              ("sse_sanitized_tokens" gw.sse-sanitized-tokens)
              ("route_islands_disjoint" (hash-get disj "disjoint"))
              ("async_before_micro" (hash-get disj "async_before_micro"))
              ("async_wave_telemetry" wt-tel))))))

(def (%bump! (gw : unified-serving-gateway) slot)
  (%with-gw-lock gw
    (lambda ()
      (set! gw.total-requests (fx+ gw.total-requests 1))
      (case slot
        ((serving)     (set! gw.serving-hits (fx+ gw.serving-hits 1)))
        ((micro-async) (set! gw.micro-async-hits (fx+ gw.micro-async-hits 1)))
        ((micro-core)  (set! gw.micro-core-hits (fx+ gw.micro-core-hits 1)))
        ((emmu)        (set! gw.emmu-hits (fx+ gw.emmu-hits 1)))
        ((idwr)        (set! gw.idwr-hits (fx+ gw.idwr-hits 1)))
        ((auth-403)    (set! gw.auth-403-blocked (fx+ gw.auth-403-blocked 1)))))))

;; Invoke `disp` and sanitize `text/event-stream` payloads when `san-sse?` is `#t`.
(def (%invoke-and-maybe-sanitize-sse (gw : unified-serving-gateway) disp method path body san-sse?)
  (let ((vals (call-with-values (lambda () (disp method path body)) list)))
    (if (and san-sse?
             (fx= (length vals) 3)
             (string=? (cadr vals) "text/event-stream")
             (string? (caddr vals)))
      (let-values (((_clean? san cnt) (sanitize-sse-payload (caddr vals))))
        (when (fx> cnt 0)
          (%with-gw-lock gw
            (lambda () (set! gw.sse-sanitized-tokens (fx+ gw.sse-sanitized-tokens cnt)))))
        (values (car vals) "text/event-stream" san))
      (apply values vals))))

;; Canonical 3-value IoC HTTP/SSE gateway unifying all serving islands:
;;   - Returns `#f` for unmatched paths (incl. path-suffix smuggling attempts!).
;;   - Returns `(values status "application/json" json)` with guaranteed `"ok"`
;;     for JSON routes, or `(values 200 "text/event-stream" sanitized-sse)` for SSE.
(def (dispatch-unified-microkernel-serving-route (gw : unified-serving-gateway)
                                                 (method : :string)
                                                 (path : :string)
                                                 (body : :string := "")
                                                 slab-pool: (slab-pool #f)
                                                 live-emmu-executor: (live-exec #f)
                                                 sanitize-sse?: (san-sse? #t))
  (cond
   ;; --- New `/v1/serving/*` exact routes ---
   ((and (string=? method "GET") (string=? path "/v1/serving/telemetry"))
    (%bump! gw 'serving)
    (%srv-json #t 200 (unified-serving-gateway-telemetry gw)))

   ((and (string=? method "GET") (string=? path "/v1/serving/route-manifest"))
    (%bump! gw 'serving)
    (%srv-json #t 200
      (hash ("manifest" (serving-route-manifest))
            ("verification" (verify-route-islands-disjoint))
            ("caps" (probe-serving-plane-caps)))))

   ((and (string=? method "GET") (string=? path "/v1/serving/protos"))
    (%bump! gw 'serving)
    (%srv-json #t 200 (serving-manifest-protos-json)))

   ((and (string=? method "POST") (string=? path "/v1/serving/head-plan"))
    (%bump! gw 'serving)
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%srv-json #f 400 (hash ("error" "invalid-json-body")))
        (let-values (((tok? tc tmsg) (validate-u32-tenant-domain (hash-get j "tenant_domain"))))
          (if (not tok?)
            (begin
              (when (fx= tc 403)
                (%with-gw-lock gw (lambda () (set! gw.auth-403-blocked (fx+ gw.auth-403-blocked 1)))))
              (%srv-json #f tc (hash ("error" tmsg))))
            (let ((gpu-us   (rc-opt-exact-int j "gpu_wave_us" 3910 (- +rc-max-ts-ms+) +rc-max-ts-ms+))
                  (lmh-us   (rc-opt-exact-int j "est_lmhead_us" 150 (- +rc-max-ts-ms+) +rc-max-ts-ms+))
                  (spawn-us (rc-opt-exact-int j "spawn_overhead_us" +serving-default-spawn-overhead-us+ (- +rc-max-ts-ms+) +rc-max-ts-ms+))
                  (n-reqs   (rc-opt-exact-int j "n_reqs" 32 (- +rc-max-u32+) +rc-max-u32+))
                  (dirty    (rc-opt-exact-int j "dirty_count" 0 (- +rc-max-u32+) +rc-max-u32+))
                  (ctx-toks (rc-opt-exact-int j "ctx_tokens" 4096 (- +rc-max-u32+) +rc-max-u32+))
                  (avail-mb (rc-opt-exact-int j "live_avail_mib" 8192 (- +rc-max-u32+) +rc-max-u32+))
                  (ret-bps  (rc-opt-exact-int j "retention_bps" 9000 (- +rc-max-u32+) +rc-max-u32+))
                  (mass-bps (rc-opt-exact-int j "router_mass_bps" 9000 (- +rc-max-u32+) +rc-max-u32+))
                  (plvl     (rc-opt-exact-int j "os_pressure_level" 0 (- +rc-max-u32+) +rc-max-u32+))
                  (audit?   (rc-opt-bool j "audit_exact" #f)))
              (if (rc-any-invalid? (list gpu-us lmh-us spawn-us n-reqs dirty ctx-toks
                                         avail-mb ret-bps mass-bps plvl audit?))
                (%srv-json #f 400 (hash ("error" "invalid-head-plan-params")))
                (let-values (((ok? code res)
                              (plan-unified-serving-head-dispatch
                                (hash-get j "tenant_domain")
                                gpu-wave-us: gpu-us
                                est-lmhead-us: lmh-us
                                spawn-overhead-us: spawn-us
                                n-reqs: n-reqs
                                dirty-count: dirty
                                ctx-tokens: ctx-toks
                                live-avail-mib: avail-mb
                                retention-bps: ret-bps
                                router-mass-bps: mass-bps
                                os-pressure-level: plvl
                                audit-exact?: audit?)))
                  (when (fx= code 403)
                    (%with-gw-lock gw (lambda () (set! gw.auth-403-blocked (fx+ gw.auth-403-blocked 1)))))
                  (if ok? (%srv-json #t code res) (%srv-json #f code (hash ("error" res))))))))))))

   ((and (string=? method "POST") (string=? path "/v1/serving/cache-gate"))
    (%bump! gw 'serving)
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%srv-json #f 400 (hash ("error" "invalid-json-body")))
        (let-values (((aok? ac amsg) (authorize-u32-tenant-match
                                       (hash-get j "owner_tenant")
                                       (hash-get j "req_tenant"))))
          (if (not aok?)
            (begin
              (when (fx= ac 403)
                (%with-gw-lock gw (lambda () (set! gw.auth-403-blocked (fx+ gw.auth-403-blocked 1)))))
              (%srv-json #f ac (hash ("error" amsg))))
            (let ((native?  (rc-opt-bool j "native_only" #t))
                  (disj?    (rc-opt-bool j "planes_disjoint" #t))
                  (pack-sys (rc-opt-exact-int j "pack_restore_syscalls" 0 (- +rc-max-u32+) +rc-max-u32+))
                  (rb-sys   (rc-opt-exact-int j "rollback_restore_syscalls" 0 (- +rc-max-u32+) +rc-max-u32+))
                  (reloads  (rc-opt-exact-int j "model_reload_count" 0 (- +rc-max-u32+) +rc-max-u32+))
                  (aux-mb   (rc-opt-exact-int j "aux_router_ram_mb" 0 (- +rc-max-u32+) +rc-max-u32+))
                  (phys-mb  (rc-opt-exact-int j "peak_phys_mb" 320 (- +rc-max-u32+) +rc-max-u32+))
                  (mtl-mb   (rc-opt-exact-int j "peak_mtl_mb" 280 (- +rc-max-u32+) +rc-max-u32+))
                  (darw-mb  (rc-opt-exact-int j "darwin_headroom_mb" 8192 (- +rc-max-u32+) +rc-max-u32+))
                  (retract  (rc-opt-exact-int j "pack_retracted_after" 0 (- +rc-max-u32+) +rc-max-u32+))
                  (nan-inf  (rc-opt-exact-int j "total_nan_inf" 0 (- +rc-max-u32+) +rc-max-u32+)))
              (if (rc-any-invalid? (list native? disj? pack-sys rb-sys reloads aux-mb
                                         phys-mb mtl-mb darw-mb retract nan-inf))
                (%srv-json #f 400 (hash ("error" "invalid-cache-gate-params")))
                (let-values (((ok? code res)
                              (evaluate-emmu-cache-feedback-gate
                                (hash-get j "owner_tenant")
                                (hash-get j "req_tenant")
                                native-only?: native?
                                planes-disjoint?: disj?
                                pack-restore-syscalls: pack-sys
                                rollback-restore-syscalls: rb-sys
                                model-reload-count: reloads
                                aux-router-ram-mb: aux-mb
                                peak-phys-mb: phys-mb
                                peak-mtl-mb: mtl-mb
                                darwin-headroom-mb: darw-mb
                                pack-retracted-after: retract
                                total-nan-inf: nan-inf)))
                  (when (fx= code 403)
                    (%with-gw-lock gw (lambda () (set! gw.auth-403-blocked (fx+ gw.auth-403-blocked 1)))))
                  (if ok? (%srv-json #t code res) (%srv-json #f code (hash ("error" res))))))))))))

   ;; --- Island 1a: `/v1/microkernel/async/*` STRICTLY BEFORE `/v1/microkernel/*` ---
   ((%has-prefix? "/v1/microkernel/async/" path)
    (let ((vals (call-with-values
                  (lambda () (dispatch-async-microkernel-route gw.wave-table method path body))
                  list)))
      (if (and (pair? vals) (eq? (car vals) #f) (null? (cdr vals)))
        #f
        (begin (%bump! gw 'micro-async) (apply values vals)))))

   ;; --- Island 1b: `/v1/microkernel/*` & `/v1/{cartridges,wavefront,traps,lookahead}/*` ---
   ((or (%has-prefix? "/v1/microkernel/" path)
        (%has-prefix? "/v1/cartridges/" path)
        (%has-prefix? "/v1/wavefront/" path)
        (%has-prefix? "/v1/traps/" path)
        (%has-prefix? "/v1/lookahead/" path))
    (let* ((env  (async-microkernel-wave-table-env gw.wave-table))
           (vals (call-with-values
                   (lambda () (dispatch-epistemic-microkernel-route env method path body slab-pool: slab-pool))
                   list)))
      (if (and (pair? vals) (eq? (car vals) #f) (null? (cdr vals)))
        #f
        (begin (%bump! gw 'micro-core) (apply values vals)))))

   ;; --- Island 2: Table-driven L1 `json-proto` EMMU dispatch (`ADR-0114..0119`, `ADR-0132..0134`, `ADR-0136`, `ADR-0137`) ---
   ((proto-island-two-route-lookup method path)
    => (lambda (i2-kind)
         (let ((disp (or gw.emmu-dispatcher
                         (lambda (m p b)
                           (dispatch-emmu-unified-wave-route m p b live-executor: live-exec)))))
           (case i2-kind
             ((get-exact reaper-post)
              (%bump! gw 'emmu)
              (disp method path body))
             ((get-query)
              (%bump! gw 'emmu)
              (let ((vals (call-with-values (lambda () (disp method path body)) list)))
                (when (and (pair? vals) (fixnum? (car vals)) (fx= (car vals) 403))
                  (%bump! gw 'auth-403))
                (apply values vals)))
             ((tenant-post)
              (let ((j (tl-parse-json body)))
                (if (not (hash-table? j))
                  (begin (%bump! gw 'emmu) (%srv-json #f 400 (hash ("error" "invalid-json-body"))))
                  (let-values (((tok? tc tmsg) (validate-u32-tenant-domain (hash-get j "tenant_domain"))))
                    (if (not tok?)
                      (begin
                        (%bump! gw 'auth-403)
                        (%srv-json #f tc (hash ("error" tmsg) ("guard" "adr-0126-f12-u32-seal"))))
                      (let ((vals (call-with-values
                                    (lambda () (%invoke-and-maybe-sanitize-sse gw disp method path body san-sse?))
                                    list)))
                        (%bump! gw 'emmu)
                        (when (and (pair? vals) (fixnum? (car vals)) (fx= (car vals) 403))
                          (%with-gw-lock gw
                            (lambda () (set! gw.auth-403-blocked (fx+ gw.auth-403-blocked 1)))))
                        (apply values vals)))))))
             (else #f)))))

   ;; --- Island 2 Table-Driven L1 `json-proto` Distributed Protocol Bridge,
   ;; Multi-Node Handoff Mesh, Quorum Failover, Federated Reconciler &
   ;; Topology Governor & Bloom Inventory (`ADR-0139`, `ADR-0141..0155`): all 24
   ;; primary routes (base + quorum + reconcile + topology + inventory 5-hop child
   ;; overlays) execute unconditionally on Island 2 (`required-u32` on POST);
   ;; 3 fallback routes execute when `gw.idwr-dispatcher` is absent (single zero-alloc O(1) probe) ---
   ((proto-protocol-bridge-route-lookup method path (procedure? gw.idwr-dispatcher))
    => (lambda (bridge-seal)
         (let ((disp (or gw.emmu-dispatcher
                         (lambda (m p b)
                           (dispatch-emmu-unified-wave-route m p b live-executor: live-exec)))))
           (if (eq? bridge-seal 'required-u32)
             (let ((j (tl-parse-json body)))
               (if (not (hash-table? j))
                 (begin (%bump! gw 'emmu) (%srv-json #f 400 (hash ("error" "invalid-json-body"))))
                 (let-values (((tok? tc tmsg) (validate-u32-tenant-domain (hash-get j "tenant_domain"))))
                   (if (not tok?)
                     (begin
                       (%bump! gw 'auth-403)
                       (%srv-json #f tc (hash ("error" tmsg) ("guard" "adr-0126-f12-u32-seal"))))
                     (let ((vals (call-with-values
                                   (lambda () (%invoke-and-maybe-sanitize-sse gw disp method path body san-sse?))
                                   list)))
                       (%bump! gw 'emmu)
                       (when (and (pair? vals) (fixnum? (car vals)) (fx= (car vals) 403))
                         (%with-gw-lock gw
                           (lambda () (set! gw.auth-403-blocked (fx+ gw.auth-403-blocked 1)))))
                       (apply values vals))))))
             (begin
               (%bump! gw 'emmu)
               (disp method path body))))))

   ;; --- Island 3: Table-driven L1 `json-proto` Mesh / OpenAI / vLLM / SGLang / GIE dispatch (`REQ-IDWR-72..94`, `ADR-0137`) ---
   ((and (procedure? gw.idwr-dispatcher)
         (proto-island-three-route-lookup method path))
    => (lambda (seal-mode)
         (cond
          ((eq? seal-mode 'required-u32)
           (let ((j (tl-parse-json body)))
             (if (not (hash-table? j))
               (begin (%bump! gw 'idwr) (%srv-json #f 400 (hash ("error" "invalid-json-body"))))
               (let-values (((tok? tc tmsg) (validate-u32-tenant-domain (hash-get j "tenant_domain"))))
                 (if (not tok?)
                   (begin
                     (%bump! gw 'auth-403)
                     (%srv-json #f tc (hash ("error" tmsg) ("guard" "adr-0126-f12-no-default-1001"))))
                   (begin
                     (%bump! gw 'idwr)
                     (%invoke-and-maybe-sanitize-sse gw gw.idwr-dispatcher method path body san-sse?)))))))
          ;; Audit F22 (`ADR-0137`): omitted `tenant_domain` passes cleanly for
          ;; standard OpenAI `/v1/responses` & SGLang cache-affinity callers;
          ;; an explicitly supplied `tenant_domain` MUST satisfy strict `u32`
          ;; `[1, 2^32 - 1]`, blocking implicit `1001` fallback.
          ((eq? seal-mode 'optional-u32)
           (let ((j (tl-parse-json body)))
             (if (not (hash-table? j))
               (begin (%bump! gw 'idwr) (%srv-json #f 400 (hash ("error" "invalid-json-body"))))
               (if (hash-key? j "tenant_domain")
                 (let-values (((tok? tc tmsg) (validate-u32-tenant-domain (hash-get j "tenant_domain"))))
                   (if (not tok?)
                     (begin
                       (%bump! gw 'auth-403)
                       (%srv-json #f tc (hash ("error" tmsg) ("guard" "adr-0137-f22-optional-u32-seal"))))
                     (begin
                       (%bump! gw 'idwr)
                       (%invoke-and-maybe-sanitize-sse gw gw.idwr-dispatcher method path body san-sse?))))
                 (begin
                   (%bump! gw 'idwr)
                   (%invoke-and-maybe-sanitize-sse gw gw.idwr-dispatcher method path body san-sse?))))))
          (else
           (if (and (string=? method "POST") (canonical-client-route? path))
             (let* ((j (if (fx> (string-length body) +DEFAULT-MAX-HTTP-BODY-BYTES+) #f (tl-parse-json body)))
                    (v (unified-validate-canonical-chat-ingress method path body j)))
               (if (not (route-ingress-verdict-admitted? v))
                 (begin
                   (%bump! gw 'idwr)
                   (%srv-json #f (route-ingress-verdict-http-status v)
                              (hash ("error" (route-ingress-verdict-error-code v))
                                    ("message" (route-ingress-verdict-reason v)))))
                 (begin
                   (%bump! gw 'idwr)
                   (%invoke-and-maybe-sanitize-sse gw gw.idwr-dispatcher method path body san-sse?))))
             (begin
               (%bump! gw 'idwr)
               (%invoke-and-maybe-sanitize-sse gw gw.idwr-dispatcher method path body san-sse?)))))))

   (else #f)))
