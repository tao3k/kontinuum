;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Runtime Certified S-Tile-Lang Super-Wave & Persistent Layer
;;; Dispatch Planner (`kernel/tile-schedule/superwave-dispatch-planner.ss`,
;;; `runtime/wavefront/graph-dispatch-spec.ss`, `server/scheduler-plane/scheduler-core.ss`,
;;; `server/http-plane/tile-crucible-serving.ss`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export runtime-superwave-dispatch-scheduler-pbt-test)

(def runtime-superwave-dispatch-scheduler-pbt-test
  (test-suite "Runtime Certified S-Tile-Lang Super-Wave & Scheduler Dispatch PBT"

    (test-case "Theorem 1 & 5: Generation-checked O(1) cache hit, dyadic regrid coverage, and flush invalidation"
      (let ((g0 (flush-superwave-dispatch-cache!)))
        (check (fx= (superwave-dispatch-cache-generation) g0) => #t)
        (let* ((st0 (superwave-dispatch-cache-stats))
               (p1  (solve-persistent-layer-dispatch-plan 'ascend-910c 'hybrid-gdn-moe 'q4_0 5 128 256))
               (st1 (superwave-dispatch-cache-stats))
               ;; Same dyadic bucket (B=7 -> bucket 8) must hit O(1) cache and regrid cleanly!
               (p2  (solve-persistent-layer-dispatch-plan 'ascend-910c 'hybrid-gdn-moe 'q4_0 7 128 256))
               (st2 (superwave-dispatch-cache-stats)))
          (check (certified-layer-wave-dispatch-plan-admitted? p1) => #t)
          (check (certified-layer-wave-dispatch-plan-admitted? p2) => #t)
          (check (fx= (certified-layer-wave-dispatch-plan-generation p1) g0) => #t)
          (check (fx= (certified-layer-wave-dispatch-plan-generation p2) g0) => #t)
          (check (fx= (certified-layer-wave-dispatch-plan-m-dim p2) 7) => #t)
          (check (fx>= (fx* (certified-layer-wave-dispatch-plan-grid-y p2) 16) 7) => #t)
          (check (fx= (hash-get st1 "misses") (fx+ (hash-get st0 "misses") 1)) => #t)
          (check (fx= (hash-get st2 "hits")   (fx+ (hash-get st1 "hits") 1)) => #t)
          ;; Quiescent catalog flush (`flush-graph-dispatch-spec-cache!`) bumps generation atomically
          (flush-graph-dispatch-spec-cache!)
          (let ((g1 (superwave-dispatch-cache-generation)))
            (check (fx> g1 g0) => #t)
            (check (fx= (hash-get (superwave-dispatch-cache-stats) "layer_entries") 0) => #t)))))

    (test-case "Theorem 2: Fail-closed zero cache pollution on invalid super-wave or layer specs"
      (flush-superwave-dispatch-cache!)
      (let* ((st0 (superwave-dispatch-cache-stats))
             (bad-op (solve-certified-superwave-dispatch-plan 'ascend-910c 'gdn-chunk-wy 'q4_0 0 128 256))
             (bad-ly (solve-persistent-layer-dispatch-plan 'ascend-910c 'hybrid-gdn-moe 'q4_0 -4 128 256))
             (st1 (superwave-dispatch-cache-stats)))
        (check (certified-superwave-dispatch-plan-admitted? bad-op) => #f)
        (check (certified-layer-wave-dispatch-plan-admitted? bad-ly) => #f)
        (check (fx= (hash-get st1 "op_entries") 0) => #t)
        (check (fx= (hash-get st1 "layer_entries") 0) => #t)
        (check (fx>= (hash-get st1 "rejections") (fx+ (hash-get st0 "rejections") 2)) => #t)))

    (test-case "Theorem 3 & 4: VSync micro-quantum persistent-layer admission & multi-layer launch/HBM conservation"
      (for-each
        (lambda (arch)
          (let* ((dec (spec-vsync-persistent-layer-plan arch 'q4_0 8 128 256 n-layers: 32 requested-slice-us: 1200))
                 (lp  (vsync-persistent-layer-decision-layer-plan dec)))
            (check (vsync-persistent-layer-decision-admitted? dec) => #t)
            (check (certified-layer-wave-dispatch-plan-admitted? lp) => #t)
            (check (fx= (fx+ (vsync-persistent-layer-decision-model-persistent-launches dec)
                             (vsync-persistent-layer-decision-model-eliminated-launches dec))
                        (vsync-persistent-layer-decision-model-unfused-launches dec))
                   => #t)
            (check (fx= (vsync-persistent-layer-decision-model-eliminated-launches dec) 64) => #t)
            (check (> (vsync-persistent-layer-decision-model-eliminated-hbm-bytes dec) 0) => #t)
            (check (fl> (certified-layer-wave-dispatch-plan-layer-speedup-x lp) 1.0) => #t)
            (check (fl> (certified-layer-wave-dispatch-plan-sram-compression-x lp) 1.0) => #t)))
        '(hybrid-gdn-moe deepseek-mla-moe dense-gqa-swiglu)))

    (test-case "All 5 backends produce typed 7-planner CLOS-MOP operator bundles"
      (for-each
        (lambda (tgt)
          (let ((mb (spec-stile-mop-operator-bundle 'q4_0 8 1024 1024 profile: tgt)))
            (check (stile-mop-operator-bundle? mb) => #t)
            (check (tile-linear-dispatch-plan?    (stile-mop-operator-bundle-linear-plan mb)) => #t)
            (check (tile-glu-dispatch-plan?       (stile-mop-operator-bundle-glu-plan mb)) => #t)
            (check (tile-attn-dispatch-plan?      (stile-mop-operator-bundle-attn-plan mb)) => #t)
            (check (tile-lmhead-dispatch-plan?    (stile-mop-operator-bundle-lmhead-plan mb)) => #t)
            (check (tile-recurrent-dispatch-plan? (stile-mop-operator-bundle-recurrent-plan mb)) => #t)
            (check (tile-norm-rope-dispatch-plan? (stile-mop-operator-bundle-norm-rope-plan mb)) => #t)
            (check (tile-moe-route-dispatch-plan? (stile-mop-operator-bundle-moe-route-plan mb)) => #t)))
        '(apple-metal cuda-hopper rocm-cdna vulkan ascend-910c)))

    (test-case "Server SchedulerCoreEngine, SchedulerDispatchPipeline, and HTTP verify-boundary integration"
      (let* ((dec  (scheduler-plan-persistent-layer-wave 'deepseek-mla-moe 'q4_0 4 128 256 n-layers: 48))
             (out  (.call SchedulerDispatchPipeline. run '((wlen . 4) (layer-arch . hybrid-gdn-moe) (quant-dtype . q4_0))))
             (ctx  (pipeline-outcome-value out))
             (pdec (cdr (assq 'persistent-layer-decision ctx)))
             (snap (scheduler-core-telemetry-snapshot)))
        (check (pipeline-outcome-status out) => 'completed)
        (check (vsync-persistent-layer-decision-admitted? dec) => #t)
        (check (vsync-persistent-layer-decision-admitted? pdec) => #t)
        (check (hash-table? (hash-get snap "superwave_dispatch_cache")) => #t)
        (check (and (memq 'certified-persistent-superwave-dispatch (engine-capabilities SchedulerCoreEngine.)) #t) => #t))
      ;; HTTP POST /v1/tile-crucible/verify-boundary with persistent_layer_wave + GET telemetry
      (let-values (((code _ct body)
                    (dispatch-tile-crucible-http-route
                      "POST" "/v1/tile-crucible/verify-boundary"
                      (json->string
                        (hash ("schema" +wave-boundary-spec-schema-id+)
                              ("boundary_edges"
                               (list (hash ("sync_mode" "aic-aiv-workspace-pingpong")
                                           ("prod_tier" "cold-bitplane")
                                           ("cons_tier" "hot-gpu")
                                           ("residency_migration" "emmu/npu-simd-bitplane-unpack")
                                           ("sufficient_stat" "full-tile")
                                           ("prod_cow" #f) ("cons_cow" #f)
                                           ("raw_bytes" 4096) ("projected_bytes" 4096)
                                           ("epistemic_min_bytes" 256) ("preserved_epistemic_bytes" 256)
                                           ("num_tiles" 4) ("per_tile_us" 4.0) ("sm_contention_us" 0.0))))
                              ("persistent_layer_wave"
                               (hash ("target" "ascend-910c")
                                     ("layer_arch" "hybrid-gdn-moe")
                                     ("quant_dtype" "q4_0")
                                     ("m_dim" 8) ("n_dim" 128) ("k_dim" 256)
                                     ("n_layers" 32) ("slice_us" 1200))))))))
        (let* ((j   (string->json body (JSONReadOptions key-as-symbol: #f object-as-hash: #t)))
               (plw (hash-get j "persistent_layer_wave")))
          (check code => 200)
          (check (hash-get j "ok") => #t)
          (check (hash-table? plw) => #t)
          (check (hash-get plw "admitted") => #t)
          (check (hash-get plw "model_eliminated_launches") => 64)))
      (let-values (((code _ct body)
                    (dispatch-tile-crucible-http-route "GET" "/v1/tile-crucible/telemetry" "")))
        (let ((j (string->json body (JSONReadOptions key-as-symbol: #f object-as-hash: #t))))
          (check code => 200)
          (check (hash-table? (hash-get j "superwave_dispatch_cache")) => #t))))))
