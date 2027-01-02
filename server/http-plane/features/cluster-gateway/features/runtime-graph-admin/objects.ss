;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: RuntimeGraphAdmin
;;; (`server/http-plane/features/cluster-gateway/features/runtime-graph-admin/objects.ss`).
;;;
;;; Canonical Yuanxu Feature owning ALL HTTP/JSON wire adaptation for
;;; `/v1/admin/config/runtime-graph/{status,plan,apply,rollback,hot-reload-check}`
;;; and `/v1/idwr/module-graph/{status,plan,apply,rollback}` directly inside the
;;; Feature triad (ZERO redundant `adapter.ss` wrapper stacking).
;;;
;;; Keeps pure HTTP server cores free of runtime domain imports and keeps
;;; `runtime/` free of HTTP status codes and wire serialization.

(export
  (struct-out idwr-runtime-graph-wire-snapshot)
  make-idwr-runtime-graph-wire-snapshot/checked
  runtime-graph-plan->wire-snapshot
  runtime-graph-plan->wire-hash
  runtime-graph-hot-reload-verdict->http
  runtime-graph-apply-verdict->http
  runtime-graph-rollback-verdict->http
  coordinator-runtime-graph-status-response
  runtime-graph-admin-try-http-route!
  FeatureExports
  EnableFeature)

(import (only-in :clan/poo/object .def .o .@ .has? object?)
        :std/sync/atomic
        :std/list/walist
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 defprotocol-snapshot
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
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
                 +idwr-cold-topology-options+
                 build-idwr-runtime-module-specs
                 adaptive-os-floor-mib
                 adaptive-emuu-cap-mib
                 adaptive-ratio-mib
                 thermodynamic-stratum-use-inram?
                 elastic-vmm-optimal-concurrency
                 active-idwr-runtime-module-plan
                 active-idwr-runtime-module-plan-gen
                 active-idwr-runtime-module-plan-history-depth
                 idwr-runtime-graph-hot-reload-check
                 idwr-runtime-graph-apply!
                 idwr-runtime-graph-rollback!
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
                 idwr-plan-stratum2-regime
                 idwr-plan-elastic-vmm-pool?
                 idwr-plan-vmm-lend-free-kv?
                 idwr-plan-bpat-cold-miss-prune?
                 idwr-plan-cold-tail-simd-max-load
                 idwr-plan-online-gamma-fit?
                 idwr-plan-cbf-min-os-headroom-mib
                 idwr-plan-hot-core-mib
                 idwr-plan-staging-mib
                 idwr-plan-cbf-margin-mib
                 idwr-plan-bpat-wave-solver?
                 idwr-plan-bpat-max-observer-bps
                 idwr-bpat-wave-solver-stats)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
                 http-json-parse))

(declare (block) (standard-bindings) (extended-bindings))

(defprotocol-snapshot idwr-runtime-graph-wire-snapshot
  ((ok?                         "ok"                           boolean?)
   (enabled-modules             "enabled_modules"              list?)
   (aux-drafter-kind            "aux_drafter_kind"             symbol?)
   (prefill-chunk-cap           "prefill_chunk_cap"            fixnum?)
   (warm-prime-batch            "warm_prime_batch"             fixnum?)
   (effective-warm-prime-batch  "effective_warm_prime_batch"   fixnum?)
   (oopp-compile-only-prewarm?  "oopp_compile_only_prewarm"    boolean?)
   (min-verify-gg-batch         "min_verify_gg_batch"          fixnum?)
   (fisher-boundary-cap         "fisher_boundary_cap"          fixnum?)
   (fisher-middle-cap           "fisher_middle_cap"            fixnum?)
   (warm-full-splitk?           "warm_full_splitk"             boolean?)
   (decouple-slab-cert-bridge?  "decouple_slab_cert_bridge"    boolean?)
   (prewarm-oopp-compacted?     "prewarm_oopp_compacted"       boolean?)
   (stratum2-regime             "stratum2_regime"              symbol?)
   (elastic-vmm-pool?           "elastic_vmm_pool"             boolean?)
   (vmm-lend-free-kv?           "vmm_lend_free_kv"             boolean?)
   (bpat-cold-miss-prune?       "bpat_cold_miss_prune"         boolean?)
   (cold-tail-simd-max-load     "cold_tail_host_simd_max_load" fixnum?)
   (online-gamma-fit?           "online_gamma_concurrency_fit" boolean?)
   (cbf-min-os-headroom-mib     "cbf_min_os_headroom_mib"      fixnum?)
   (stratum2-hot-core-mib       "stratum2_hot_core_mib"        fixnum?)
   (stratum2-staging-mib        "stratum2_staging_mib"         fixnum?)
   (engram-resident-mib         "engram_resident_mib"          fixnum?)
   (emuu-cap-mib                "emuu_cap_mib"                 fixnum?)
   (cbf-margin-mib              "cbf_margin_mib"               fixnum?)
   (bpat-wave-solver?           "bpat_wave_solver"             boolean?)
   (bpat-max-observer-bps       "bpat_max_observer_bps"        fixnum?)
   (elastic-concurrency-cap     "elastic_concurrency_cap"      fixnum?)
   (history-depth               "history_depth"                fixnum?)
   (cold-topology-options       "cold_topology_options"        list?))
  invariant: (lambda (s)
               (and (fx>= (idwr-runtime-graph-wire-snapshot-engram-resident-mib s) 0)
                    (fx>= (idwr-runtime-graph-wire-snapshot-cold-tail-simd-max-load s) 0)
                    (fx>= (idwr-runtime-graph-wire-snapshot-cbf-margin-mib s) 0)
                    (fx<= (idwr-runtime-graph-wire-snapshot-bpat-max-observer-bps s) 900)
                    (fx>= (idwr-runtime-graph-wire-snapshot-history-depth s) 0))))

(def (runtime-graph-plan->wire-snapshot (plan : feature-module-plan)) => idwr-runtime-graph-wire-snapshot
  (make-idwr-runtime-graph-wire-snapshot/checked
    (feature-module-plan-assertions-ok? plan)
    (map symbol->string (feature-module-plan-enabled-ids plan))
    (idwr-plan-aux-drafter-kind plan)
    (idwr-plan-prefill-chunk-cap plan)
    (idwr-plan-warm-prime-batch plan)
    (idwr-plan-effective-warm-prime-batch plan)
    (idwr-plan-oopp-compile-only-prewarm? plan)
    (idwr-plan-min-verify-gg-batch plan)
    (idwr-plan-fisher-boundary-cap plan)
    (idwr-plan-fisher-middle-cap plan)
    (idwr-plan-warm-full-splitk? plan #f)
    (idwr-plan-decouple-slab-cert-bridge? plan #f 0)
    (idwr-plan-prewarm-oopp-compacted? plan)
    (idwr-plan-stratum2-regime plan)
    (idwr-plan-elastic-vmm-pool? plan)
    (idwr-plan-vmm-lend-free-kv? plan)
    (idwr-plan-bpat-cold-miss-prune? plan)
    (idwr-plan-cold-tail-simd-max-load plan)
    (idwr-plan-online-gamma-fit? plan)
    (idwr-plan-cbf-min-os-headroom-mib plan)
    (idwr-plan-hot-core-mib plan)
    (idwr-plan-staging-mib plan)
    (:- (feature-module-plan-option plan 'engram-resident-mib 0) :fixnum)
    (:- (feature-module-plan-option plan 'emuu-cap-mib 0) :fixnum)
    (idwr-plan-cbf-margin-mib plan)
    (idwr-plan-bpat-wave-solver? plan)
    (idwr-plan-bpat-max-observer-bps plan)
    (elastic-vmm-optimal-concurrency
      (fx+ (idwr-plan-hot-core-mib plan) (idwr-plan-cbf-margin-mib plan))
      (fxmax 1 (:- (feature-module-plan-option plan 'emuu-cap-mib 1) :fixnum))
      64)
    (active-idwr-runtime-module-plan-history-depth)
    (map symbol->string +idwr-cold-topology-options+)))

(def (runtime-graph-plan->wire-hash (plan : feature-module-plan))
  (let ((snap (runtime-graph-plan->wire-snapshot plan)))
    (list->hash-table (walist->list {:json snap}))))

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

(def (runtime-graph-apply-verdict->http
       (verdict : :symbol) (active-gen : :fixnum) payload (tainted-keys : :list))
  (case verdict
    ((applied)
     (let ((h (runtime-graph-plan->wire-hash payload)))
       (hash-put! h "applied" #t)
       (hash-put! h "active_gen" active-gen)
       (cons "200 OK" h)))
    ((gen-conflict)
     (cons "409 Conflict"
           (list->hash-table
             `(("ok" . #f)
               ("applied" . #f)
               ("active_gen" . ,active-gen)
               ("error" . "expected_gen_conflict")))))
    ((no-active-plan)
     (cons "503 Service Unavailable"
           (list->hash-table
             '(("ok" . #f) ("applied" . #f) ("error" . "no_active_runtime_plan")))))
    ((candidate-rejected)
     (cons "422 Unprocessable Entity"
           (list->hash-table
             `(("ok" . #f)
               ("applied" . #f)
               ("active_gen" . ,active-gen)
               ("error" . "runtime_module_graph_rejected")
               ("detail" . ,(with-output-to-string (lambda () (write payload))))))))
    (else
     (cons "422 Unprocessable Entity"
           (list->hash-table
             `(("ok" . #f)
               ("applied" . #f)
               ("active_gen" . ,active-gen)
               ("error" . "cold_option_tainted")
               ("cold_option_tainted" . ,(map symbol->string tainted-keys))))))))

(def (runtime-graph-rollback-verdict->http (verdict : :symbol) (active-gen : :fixnum) payload)
  (if (eq? verdict 'rolled-back)
    (let ((h (runtime-graph-plan->wire-hash payload)))
      (hash-put! h "rolled_back" #t)
      (hash-put! h "active_gen" active-gen)
      (cons "200 OK" h))
    (cons "409 Conflict"
          (list->hash-table
            `(("ok" . #f)
              ("rolled_back" . #f)
              ("active_gen" . ,active-gen)
              ("error" . "no_rollback_history"))))))

(def (%alist-key->wire-str k)
  (let* ((raw (cond ((symbol? k) (symbol->string k))
                    ((string? k) k)
                    (else (object->string k))))
         (len (string-length raw))
         (trim (if (and (fx> len 0) (char=? (string-ref raw (fx- len 1)) #\?))
                 (substring raw 0 (fx- len 1))
                 raw)))
    (string-map (lambda (c) (if (char=? c #\-) #\_ c)) trim)))

(def (%alist->wire-hash al)
  (let ((h (make-hash-table)))
    (for-each
      (lambda (kv)
        (when (pair? kv)
          (let ((k (%alist-key->wire-str (car kv)))
                (v (cdr kv)))
            (hash-put! h k (if (and (pair? v) (pair? (car v))) (%alist->wire-hash v) v)))))
      al)
    h))

(def (%bpat-solver-stats->wire-hash)
  (%alist->wire-hash (idwr-bpat-wave-solver-stats)))

(def (coordinator-runtime-graph-status-response cur-plan (active-gen : :fixnum) remote-mirror-ht)
  (cond
    ((feature-module-plan? cur-plan)
     (let ((h (runtime-graph-plan->wire-hash cur-plan)))
       (hash-put! h "has_active_plan" #t)
       (hash-put! h "active_gen" active-gen)
       (hash-put! h "bpat_solver" (%bpat-solver-stats->wire-hash))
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

(def (runtime-graph-admin-try-http-route! gw (method : :string) (path : :string) body)
  (cond
    ((and (string=? method "GET")
          (or (string=? path "/v1/admin/config/runtime-graph/status")
              (string=? path "/v1/idwr/module-graph/status")))
     (let* ((cur (active-idwr-runtime-module-plan))
            (gen (active-idwr-runtime-module-plan-gen))
            (rem (and (not (feature-module-plan? cur))
                      (object? gw)
                      (.has? gw last-accel-telem-atomic)
                      (let ((ac (atomic-box-ref (.@ gw last-accel-telem-atomic) (memory-order acquire))))
                        (and (hash-table? ac) (hash-get ac "runtime_graph"))))))
       (coordinator-runtime-graph-status-response cur gen rem)))
    ((and (string=? method "POST")
          (or (string=? path "/v1/admin/config/runtime-graph/rollback")
              (string=? path "/v1/idwr/module-graph/rollback")))
     (let-values (((verdict gen payload) (idwr-runtime-graph-rollback!)))
       (runtime-graph-rollback-verdict->http verdict gen payload)))
    ((and (string=? method "POST")
          (or (string=? path "/v1/admin/config/runtime-graph/plan")
              (string=? path "/v1/admin/config/runtime-graph/apply")
              (string=? path "/v1/admin/config/runtime-graph/hot-reload-check")
              (string=? path "/v1/idwr/module-graph/plan")
              (string=? path "/v1/idwr/module-graph/apply")))
     (let* ((hr?      (string=? path "/v1/admin/config/runtime-graph/hot-reload-check"))
            (apply?   (or (string=? path "/v1/admin/config/runtime-graph/apply")
                          (string=? path "/v1/idwr/module-graph/apply")))
            (cur      (and (or hr? apply?) (active-idwr-runtime-module-plan)))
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
            (live-av  (fxmax 0 (host-memory-telemetry-effective-avail-mib tel)))
            (live-gc  (fxmax 0 (host-memory-telemetry-gpu-working-set-cap-mib tel)))
            (uma-mib  (gfix "uma_ceiling_mib" (cur-opt 'uma-ceiling-mib live-uma)))
            (avail-mb (gfix "avail_ram_mib"   live-av))
            (d-swaps  (gfix "delta_swapouts"  0))
            (os-fl    (gfix "os_floor_mib"    (cur-opt 'os-floor-mib (adaptive-os-floor-mib uma-mib live-gc))))
            (cbf-os   (gfix "cbf_min_os_headroom_mib" 0))
            (ct-max   (gfix "cold_tail_host_simd_max_load" 0))
            (sp-mib   (gfix "spine_mib"       (cur-opt 'spine-mib (adaptive-ratio-mib uma-mib 800))))
            (em-mib   (gfix "emuu_cap_mib"    (cur-opt 'emuu-cap-mib (adaptive-emuu-cap-mib uma-mib))))
            (rt-mib   (gfix "routed_full_mib" (cur-opt 'routed-full-mib (adaptive-ratio-mib uma-mib 5000))))
            (en-mib   (gfix "engram_disk_mib" (cur-opt 'engram-disk-mib 0)))
            (n-lays   (gfix "n_layers"        40))
            (n-exps   (gfix "n_experts"       128))
            (top-k    (gfix "top_k"           8))
            (auto-ir? (thermodynamic-stratum-use-inram? uma-mib os-fl sp-mib em-mib rt-mib))
            (ir?      (gbool "inram_strided" auto-ir?))
            (el?      (gbool "elastic_vmm_pool" (cur-en? 'elastic-overram-vmm-pool #f)))
            (specs    (build-idwr-runtime-module-specs
                        inram-strided?: ir?
                        elastic-vmm-pool?: el?
                        oopp-enabled?: (gbool "oopp_enabled" (cur-en? 'oopp-prefill #t))
                        prewarm-enabled?: (gbool "prewarm_enabled" (cur-en? 'idwr-tape-prewarm #t))
                        ics-enabled?: (gbool "ics_enabled" (cur-en? 'idwr-context-folding #t))
                        jacobi-enabled?: (gbool "jacobi_enabled" (cur-en? 'jacobi-lookahead #t))
                        has-nextn-mtp?: (gbool "has_nextn_mtp" (cur-en? 'native-blk40-mtp #f))
                        has-dflash-ckpt?: (gbool "has_dflash_ckpt" (cur-en? 'dflash-speculation #f))
                        abliterated?: (gbool "abliterated" (cur-en? 'dynamical-stability #f))
                        avail-ram-mib: avail-mb
                        delta-swapouts: d-swaps
                        uma-ceiling-mib: uma-mib
                        os-floor-mib: os-fl
                        cbf-min-os-headroom-mib: (if (fx> cbf-os 0) cbf-os #f)
                        cold-tail-host-simd-max-load: ct-max
                        spine-mib: sp-mib
                        emuu-cap-mib: em-mib
                        routed-full-mib: rt-mib
                        engram-disk-mib: en-mib
                        n-layers: n-lays
                        n-experts: n-exps
                        top-k: top-k)))
       (cond
         (apply?
          (let ((exp-gen (gfix "expected_gen" 0))
                (allow-c (gbool "allow_cold_switch" #f)))
            (let-values (((verdict gen payload tainted) (idwr-runtime-graph-apply! specs exp-gen allow-c)))
              (runtime-graph-apply-verdict->http verdict gen payload tainted))))
         (hr?
          (let-values (((verdict gen payload tainted) (idwr-runtime-graph-hot-reload-check specs)))
            (runtime-graph-hot-reload-verdict->http verdict gen payload tainted)))
         (else
          (let-values (((ok? plan) (eval-feature-module-graph specs)))
            (if ok?
              (cons "200 OK" (runtime-graph-plan->wire-hash plan))
              (cons "422 Unprocessable Entity"
                    (list->hash-table
                      `(("ok" . #f)
                        ("error" . "runtime_module_graph_rejected")
                        ("detail" . ,(with-output-to-string
                                       (lambda () (write (feature-module-plan-error-reason plan))))))))))))))
    (else #f)))

(def FeatureExports
  (.o (feature := 'runtime-graph-admin)
      (owner-module := 'idwr-mesh)
      (summary := "Adaptive Four-Stratum runtime module graph HTTP admin feature (status, dry-run plan, apply, rollback, hot-reload-check, remote-worker mirror)")
      (try-http-route! := runtime-graph-admin-try-http-route!)
      (status-response := coordinator-runtime-graph-status-response)
      (verdict->http := runtime-graph-hot-reload-verdict->http)
      (plan->wire-hash := runtime-graph-plan->wire-hash)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (runtime-graph-admin := FeatureExports)))
