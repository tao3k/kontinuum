;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature Adapter: RuntimeGraphAdmin
;;; (`server/idwr-mesh/features/runtime-graph-admin/adapter.ss`).
;;;
;;; Owns ALL HTTP/JSON wire adaptation for `/v1/admin/config/runtime-graph/{status,plan,hot-reload-check}`:
;;;   - Maps pure domain `feature-module-plan` values into JSON wire payloads
;;;   - Maps pure domain `HotReloadVerdict` symbols into HTTP status lines (`200`/`422`/`503`)
;;;   - Mirrors remote worker `"runtime_graph"` telemetry on two-process `idwr-sse` coordinators
;;;   - Probes live host UMA telemetry for omitted planner inputs (strictly Adaptive-Only)
;;;
;;; Keeps pure HTTP server core (`mesh-gateway-routes.ss`) free of runtime domain imports and
;;; keeps `runtime/` free of HTTP status codes and wire serialization.

(export
  runtime-graph-plan->wire-hash
  runtime-graph-hot-reload-verdict->http
  coordinator-runtime-graph-status-response
  runtime-graph-admin-try-http-route!)

(import (only-in :clan/poo/object .@ .has? object?)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 eval-feature-module-graph
                 feature-module-plan
                 feature-module-plan?
                 feature-module-plan-assertions-ok?
                 feature-module-plan-enabled-ids
                 feature-module-plan-option
                 feature-module-plan-enabled?
                 feature-module-plan-error-reason)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
                 +idwr-cold-topology-options+
                 build-idwr-runtime-module-specs
                 adaptive-os-floor-mib
                 adaptive-emuu-cap-mib
                 adaptive-ratio-mib
                 four-stratum-use-inram?
                 active-idwr-runtime-module-plan
                 active-idwr-runtime-module-plan-gen
                 idwr-runtime-graph-hot-reload-check
                 idwr-plan-aux-drafter-kind
                 idwr-plan-prefill-chunk-cap
                 idwr-plan-warm-prime-batch
                 idwr-plan-effective-warm-prime-batch
                 idwr-plan-oopp-compile-only-prewarm?
                 idwr-plan-min-verify-gg-batch
                 idwr-plan-fisher-boundary-cap
                 idwr-plan-fisher-middle-cap
                 idwr-plan-warm-full-splitk?
                 idwr-plan-decouple-slab-cert-bridge?
                 idwr-plan-prewarm-oopp-compacted?
                 idwr-plan-legacy-slab-reconcile?
                 idwr-plan-stratum2-regime
                 idwr-plan-hot-core-mib
                 idwr-plan-staging-mib
                 idwr-plan-cbf-margin-mib)
        (only-in :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
                 http-json-parse))

(declare (block) (standard-bindings) (extended-bindings))

(def (runtime-graph-plan->wire-hash (plan : feature-module-plan))
  (list->hash-table
    `(("ok"                       . ,(feature-module-plan-assertions-ok? plan))
      ("enabled_modules"          . ,(map symbol->string (feature-module-plan-enabled-ids plan)))
      ("aux_drafter_kind"         . ,(symbol->string (idwr-plan-aux-drafter-kind plan)))
      ("prefill_chunk_cap"        . ,(idwr-plan-prefill-chunk-cap plan))
      ("warm_prime_batch"         . ,(idwr-plan-warm-prime-batch plan))
      ("effective_warm_prime_batch" . ,(idwr-plan-effective-warm-prime-batch plan))
      ("oopp_compile_only_prewarm"  . ,(idwr-plan-oopp-compile-only-prewarm? plan))
      ("min_verify_gg_batch"        . ,(idwr-plan-min-verify-gg-batch plan))
      ("fisher_boundary_cap"        . ,(idwr-plan-fisher-boundary-cap plan))
      ("fisher_middle_cap"          . ,(idwr-plan-fisher-middle-cap plan))
      ("warm_full_splitk"         . ,(idwr-plan-warm-full-splitk? plan #f))
      ("decouple_slab_cert_bridge" . ,(idwr-plan-decouple-slab-cert-bridge? plan #f 0))
      ("prewarm_oopp_compacted"   . ,(idwr-plan-prewarm-oopp-compacted? plan))
      ("legacy_slab_reconcile"    . ,(idwr-plan-legacy-slab-reconcile? plan))
      ("stratum2_regime"          . ,(symbol->string (idwr-plan-stratum2-regime plan)))
      ("stratum2_hot_core_mib"    . ,(idwr-plan-hot-core-mib plan))
      ("stratum2_staging_mib"     . ,(idwr-plan-staging-mib plan))
      ("engram_resident_mib"      . ,(:- (feature-module-plan-option plan 'engram-resident-mib 0) :fixnum))
      ("emuu_cap_mib"             . ,(:- (feature-module-plan-option plan 'emuu-cap-mib 0) :fixnum))
      ("cbf_margin_mib"           . ,(idwr-plan-cbf-margin-mib plan))
      ("cold_topology_options"    . ,(map symbol->string +idwr-cold-topology-options+)))))

;; Total Lean-bound domain-verdict -> HTTP wire response mapping (`server_purity_and_adapter_isolation_sound`):
;; owns all HTTP status lines (`200`/`422`/`503`) strictly in the server feature adapter layer.
(def (runtime-graph-hot-reload-verdict->http
       (verdict : :symbol) (active-gen : :fixnum) payload (tainted-keys : :list))
  (case verdict
    ((hot-reload-safe)
     (let ((h (runtime-graph-plan->wire-hash payload)))
       (hash-put! h "active_gen" active-gen)
       (hash-put! h "hot_reload_safe" #t)
       (hash-put! h "cold_option_tainted" '())
       (cons "200 OK" h)))
    ((no-active-plan)
     (cons "503 Service Unavailable"
           (list->hash-table
             '(("ok" . #f)
               ("error" . "no_active_runtime_plan")
               ("hot_reload_safe" . #f)))))
    ((candidate-rejected)
     (cons "422 Unprocessable Entity"
           (list->hash-table
             `(("ok" . #f)
               ("hot_reload_safe" . #f)
               ("active_gen" . ,active-gen)
               ("error" . "runtime_module_graph_rejected")
               ("detail" . ,(with-output-to-string (lambda () (write payload))))))))
    (else
     (cons "422 Unprocessable Entity"
           (list->hash-table
             `(("ok" . #f)
               ("hot_reload_safe" . #f)
               ("active_gen" . ,active-gen)
               ("error" . "cold_option_tainted")
               ("cold_option_tainted" . ,(map symbol->string tainted-keys))))))))

;; Pure Lean-bound two-process coordinator `runtime-graph/status` response builder
;; (`dflash_pure_verify_tau_and_coordinator_mirror_sound`):
;; serves `200 OK` from in-process active plan OR mirrored remote worker `"runtime_graph"`
;; telemetry (zero duplicate silos, zero `runtime -> server` reverse deps), and fails
;; closed `503 Service Unavailable` when neither is published.
(def (coordinator-runtime-graph-status-response cur-plan (active-gen : :fixnum) remote-mirror-ht)
  (cond
    ((feature-module-plan? cur-plan)
     (let ((h (runtime-graph-plan->wire-hash cur-plan)))
       (hash-put! h "has_active_plan" #t)
       (hash-put! h "active_gen" active-gen)
       (hash-put! h "source" "in-process")
       (cons "200 OK" h)))
    ((hash-table? remote-mirror-ht)
     (let ((h (make-hash-table)))
       (hash-for-each (lambda (k v) (hash-put! h k v)) remote-mirror-ht)
       (hash-put! h "ok" #t)
       (hash-put! h "has_active_plan" #t)
       (hash-put! h "source" "remote-worker")
       (cons "200 OK" h)))
    (else
     (cons "503 Service Unavailable"
           (list->hash-table
             '(("ok" . #f) ("error" . "no_active_runtime_plan") ("has_active_plan" . #f)))))))

;; Shared HTTP adapter for `/v1/admin/config/runtime-graph/{status,plan,hot-reload-check}`.
;; Caller is responsible for admin authorization prior to invocation; returns `(status-line . wire-hash)` or `#f`.
(def (runtime-graph-admin-try-http-route! gw (method : :string) (path : :string) body)
  (cond
    ((and (string=? method "GET")
          (string=? path "/v1/admin/config/runtime-graph/status"))
     (let* ((cur (active-idwr-runtime-module-plan))
            (gen (active-idwr-runtime-module-plan-gen))
            (rem (and (not (feature-module-plan? cur))
                      (object? gw)
                      (.has? gw last-accel-telem-atomic)
                      (let ((ac (atomic-box-ref (.@ gw last-accel-telem-atomic) (memory-order acquire))))
                        (and (hash-table? ac) (hash-get ac "runtime_graph"))))))
       (coordinator-runtime-graph-status-response cur gen rem)))
    ((and (string=? method "POST")
          (or (string=? path "/v1/admin/config/runtime-graph/plan")
              (string=? path "/v1/admin/config/runtime-graph/hot-reload-check")))
     (let* ((hr?      (string=? path "/v1/admin/config/runtime-graph/hot-reload-check"))
            (cur      (and hr? (active-idwr-runtime-module-plan)))
            (obj      (if (and (string? body) (fx> (string-length body) 0))
                        (with-catch (lambda (_e) (make-hash-table)) (lambda () (http-json-parse body)))
                        (make-hash-table)))
            (gfix     (lambda (k d)
                        (let ((v (and (hash-table? obj) (hash-get obj k))))
                          (if (fixnum? v) (:- v :fixnum) d))))
            (gbool    (lambda (k d)
                        (if (and (hash-table? obj) (hash-key? obj k))
                          (let ((v (hash-get obj k)))
                            (if (boolean? v) v d))
                          d)))
            (cur-opt  (lambda (sym d)
                        (if (feature-module-plan? cur)
                          (let ((v (feature-module-plan-option cur sym d)))
                            (if (fixnum? v) (:- v :fixnum) d))
                          d)))
            (cur-en?  (lambda (sym d)
                        (if (feature-module-plan? cur)
                          (feature-module-plan-enabled? cur sym)
                          d)))
            (tel      (host-os-detailed-memory-telemetry))
            (live-uma (fxmax 2048 (host-memory-telemetry-total-ram-mib tel)))
            (live-gc  (fxmax 0 (host-memory-telemetry-gpu-working-set-cap-mib tel)))
            (uma-mib  (gfix "uma_ceiling_mib" (cur-opt 'uma-ceiling-mib live-uma)))
            (os-fl    (gfix "os_floor_mib"    (cur-opt 'os-floor-mib (adaptive-os-floor-mib uma-mib live-gc))))
            (sp-mib   (gfix "spine_mib"       (cur-opt 'spine-mib (adaptive-ratio-mib uma-mib 800))))
            (em-mib   (gfix "emuu_cap_mib"    (cur-opt 'emuu-cap-mib (adaptive-emuu-cap-mib uma-mib))))
            (rt-mib   (gfix "routed_full_mib" (cur-opt 'routed-full-mib (adaptive-ratio-mib uma-mib 5000))))
            (en-mib   (gfix "engram_disk_mib" (cur-opt 'engram-disk-mib 0)))
            (n-lays   (gfix "n_layers"        40))
            (n-exps   (gfix "n_experts"       128))
            (top-k    (gfix "top_k"           8))
            (auto-ir? (four-stratum-use-inram? uma-mib os-fl sp-mib em-mib rt-mib))
            (ir?      (gbool "inram_strided" auto-ir?))
            (specs    (build-idwr-runtime-module-specs
                        inram-strided?: ir?
                        oopp-enabled?: (gbool "oopp_enabled" (cur-en? 'oopp-prefill #t))
                        prewarm-enabled?: (gbool "prewarm_enabled" (cur-en? 'idwr-tape-prewarm #t))
                        ics-enabled?: (gbool "ics_enabled" (cur-en? 'idwr-context-folding #t))
                        jacobi-enabled?: (gbool "jacobi_enabled" (cur-en? 'jacobi-lookahead #t))
                        has-nextn-mtp?: (gbool "has_nextn_mtp" (cur-en? 'native-blk40-mtp #f))
                        has-dflash-ckpt?: (gbool "has_dflash_ckpt" (cur-en? 'dflash-speculation #f))
                        abliterated?: (gbool "abliterated" (cur-en? 'dynamical-stability #f))
                        uma-ceiling-mib: uma-mib
                        os-floor-mib: os-fl
                        spine-mib: sp-mib
                        emuu-cap-mib: em-mib
                        routed-full-mib: rt-mib
                        engram-disk-mib: en-mib
                        n-layers: n-lays
                        n-experts: n-exps
                        top-k: top-k)))
       (if hr?
         (let-values (((verdict gen payload tainted) (idwr-runtime-graph-hot-reload-check specs)))
           (runtime-graph-hot-reload-verdict->http verdict gen payload tainted))
         (let-values (((ok? plan) (eval-feature-module-graph specs)))
           (if ok?
             (cons "200 OK" (runtime-graph-plan->wire-hash plan))
             (cons "422 Unprocessable Entity"
                   (list->hash-table
                     `(("ok" . #f)
                       ("error" . "runtime_module_graph_rejected")
                       ("detail" . ,(with-output-to-string
                                      (lambda () (write (feature-module-plan-error-reason plan)))))))))))))
    (else #f)))
