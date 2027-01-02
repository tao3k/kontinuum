;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/serve-runtime-boot
;;; Module:    Server.HttpPlane — Unified Runtime Boot Preflight, Residency
;;;            Bootstrap, Scheduler Execution, and Graceful Teardown (`< 340 LOC`).

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/substrate-platform-port-capability
                 substrate-probe-model-format-kind substrate-resolve-linear-det-flag)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-wake-pipe-open host-wake-pipe-close!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get host-signal-install-handler! host-process-exit!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-vm-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-server-start! host-http-server-stop!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-displayln host-console-flush-stdout!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/policy
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/evolution/device-eval-adapter
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/scheduler-plane/cadence-evolution-bootstrap
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/server/http-plane/jepa-cluster-session-eviction
        :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler
        :tao3k/kontinuum/server/http-plane/features/residency-bootstrap/bootstrap
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.)
        (prefix-in "./serve-request-dispatch.ss" disp.))

(export
  serve-shutdown-fault-count
  reset-serve-shutdown-fault-count!
  run-kontinuum-serve-main!)

(declare (block) (standard-bindings) (extended-bindings))

(def %serve-shutdown-faults-box (make-atomic-fxbox 0))
(def (serve-shutdown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %serve-shutdown-faults-box (memory-order acquire)) :fixnum))
(def (reset-serve-shutdown-fault-count!) => :void
  (atomic-fxbox-set! %serve-shutdown-faults-box 0 (memory-order release)) (void))
(def (%serve-shutdown-step! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e) (atomic-fxbox-fetch-add! %serve-shutdown-faults-box 1 (memory-order relaxed)) (void))
    (lambda () (thunk) (void))))

(def (run-kontinuum-serve-main! . _args)
  (let-values (((boot-ok? boot-plan boot-rt)
                (resolve-serve-boot-plan strict-doctor?: #t dry-run?: #f)))
    (unless boot-ok?
      (error "Fail-closed unified POO boot preflight rejected server startup"
             (hash-get boot-plan "error") (hash-get boot-plan "doctor")))
    (install-active-serve-boot-runtime! boot-rt (hash-get boot-plan "preset"))
    (let* ((bp              (lambda (k d) (serve-boot-plan-param boot-plan k d)))
           (port-num        (bp "port" 8080))
           (model-dir       (bp "model_dir" (.@ ServeBootConfigBase. model-dir)))
           (backend-req     (bp "backend" "auto"))
           (linear-mode-req (bp "linear_mode" "audit"))
           (format-req      (bp "format" "auto"))
           (dtype-req       (bp "dtype" "q4_0"))
           (kv-dtype-req    (bp "kv_dtype" "auto"))
           (max-seq-len     (bp "max_seq_len" 4096))
           (max-batch       (bp "max_batch" 16))
           (tpb             (bp "tokens_per_block" 16))
           (max-mem-mb      (bp "max_mem_mb" 0))
           (loop-overlay    (bp "loop_overlay" #f))
           (self-spec-req   (bp "self_spec" "off"))
           (prefill-chunk   (bp "prefill_chunk" 64))
           (gpu-batch       (bp "gpu_batch" 256))
           (tok-path        (or (bp "tokenizer_path_env" #f)
                                (if (= (substrate-probe-model-format-kind model-dir) 2)
                                  model-dir (string-append model-dir "/tokenizer.json")))))
      (unless (= (c-kont-backend-available backend-req) 1)
        (error "Requested inference backend unavailable" backend-req))
      (host-console-displayln "=== Kontinuum Actor-Fanout Inference Server ===")
      (host-console-displayln (format-serve-boot-banner boot-plan))
      (host-console-flush-stdout!)
      (let* ((t0 (now-s))
             (tok (c-kont-tok-load tok-path))
             (_ (unless tok (error "Failed to load tokenizer (for weight-only GGUF set KONTINUUM_TOKENIZER_PATH)" tok-path)))
             (model (c-kont-model-load model-dir format-req dtype-req tpb))
             (_ (unless model (error "Failed to load model" model-dir format-req dtype-req)))
             (_ (when (and (string? loop-overlay) (fx> (string-length loop-overlay) 0))
                  (unless (fx= (c-kont-model-load-looped-adapter
                                 model loop-overlay (bp "loop_core_start" 24) (bp "loop_core_end" 40)
                                 (bp "loop_max_passes" 3) (bp "loop_passes" 3) (bp "loop_lora_alpha" 32.0)
                                 (bp "loop_coda_layers" 12) (bp "loop_omega" 0.5)) 1)
                    (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                    (error "Failed to attach KONTINUUM_LOOP_OVERLAY" loop-overlay))))
             (_ (let ((dd-m (bp "dynamic_depth_margin" 1.5)) (dd-p (bp "dynamic_depth_prob" 0.70))
                      (ssw  (bp "self_spec_window" 1)))
                  (cond
                   ((or (string=? self-spec-req "off") (string=? self-spec-req "auto"))
                    (configure-self-spec! "off" dd-m dd-p ssw 1))
                   ((or (string=? self-spec-req "looped") (string=? self-spec-req "dynamic") (string=? self-spec-req "tree"))
                    (when (and (not (string=? self-spec-req "tree")) (not (fx> (c-kont-model-loop-max-passes model) 1)))
                      (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                      (error "Fail-closed KONTINUUM_SELF_SPEC requires KONTINUUM_LOOP_OVERLAY with max_passes > 1" self-spec-req))
                    (configure-self-spec! self-spec-req dd-m dd-p ssw (c-kont-model-loop-passes model)))
                   (else (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                         (error "Unknown KONTINUUM_SELF_SPEC mode (expected off|looped|dynamic|tree)" self-spec-req)))))
             (model-name (resolve-model-identity model))
             (w-dtype (c-kont-model-weight-dtype model))
             (backend-canon (if (string=? backend-req "auto")
                              (cond ((= (c-kont-backend-available "metal") 1) "metal")
                                    ((= (c-kont-backend-available "cuda") 1) "cuda") (else "cpu"))
                              backend-req))
             (det-flag (substrate-resolve-linear-det-flag backend-canon linear-mode-req w-dtype))
             (_ (when (fx< det-flag 0)
                  (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                  (error "Fail-closed KONTINUUM_LINEAR_MODE custody violation" linear-mode-req backend-canon (dtype-name w-dtype))))
             (wmem-mode (resolve-serve-weight-mem-mode (bp "weight_mem" "auto") (c-kont-model-mmap-bytes model) w-dtype))
             (_ (when (fx> wmem-mode 0)
                  (unless (fx= (c-kont-model-set-weight-mem-mode model wmem-mode) 0)
                    (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                    (error "Unsupported KONTINUUM_WEIGHT_MEM for model" (bp "weight_mem" "auto")))))
             (is-hybrid-ssm? (fx= (c-kont-model-state-kind model) 2))
             (ssm-pair (let-values (((dec sm) (resolve-serve-ssm-policy is-hybrid-ssm? (bp "ssm_decoupled" "auto")
                                                (bp "ssm_state" "auto") det-flag (c-kont-model-ssm-snapshot-bytes model)
                                                (c-kont-model-ssm-head-k-dim model)))) (cons dec sm)))
             (ssm-decoupled (car ssm-pair)) (ssm-state-mode (cdr ssm-pair))
             (_ (when (and is-hybrid-ssm? (fx= det-flag 1) (fx> ssm-state-mode 0))
                  (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                  (error "Fail-closed KONTINUUM_SSM_STATE shrunk F16/Q8_0 slab disallowed in Audit0ULP mode" (bp "ssm_state" "auto"))))
             (_ (when is-hybrid-ssm?
                  (unless (fx= (c-kont-model-set-ssm-pool-config model ssm-state-mode ssm-decoupled) 0)
                    (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                    (error "Unsupported KONTINUUM_SSM_STATE / KONTINUUM_SSM_DECOUPLED for model" (bp "ssm_state" "auto") ssm-decoupled))))
             (_ (if (string=? kv-dtype-req "auto")
                  (when (and is-hybrid-ssm? (fx= ssm-decoupled 1) (fx= det-flag 0))
                    (let ((q8-id (dtype-parse "q8_0"))) (when (fx>= q8-id 0) (c-kont-model-set-kv-dtype model q8-id))))
                  (let ((kv-dt-id (dtype-parse kv-dtype-req)))
                    (when (or (fx< kv-dt-id 0) (not (fx= (c-kont-model-set-kv-dtype model kv-dt-id) 0)))
                      (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                      (error "Unsupported or incompatible KONTINUUM_KV_DTYPE for model" kv-dtype-req)))))
             (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
             (kv-bytes (c-kont-model-kv-block-bytes model))
             (ssm-slot-bytes (c-kont-model-ssm-pool-slot-bytes model))
             (sizing (let-values (((ab ss mc) (resolve-serve-arena-sizing max-seq-len tpb max-batch max-mem-mb
                                                ssm-decoupled kv-bytes ssm-slot-bytes
                                                (bp "arena_blocks_env" #f) (bp "ssm_slots_env" #f)
                                                compute-budgeted-pool-caps))) (vector ab ss mc)))
             (arena-blocks (vector-ref sizing 0)) (ssm-slots (vector-ref sizing 1)) (min-commit-mb (vector-ref sizing 2))
             (_ (when (and (fx> max-mem-mb 0) (> min-commit-mb max-mem-mb))
                  (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                  (error "Fail-closed KONTINUUM_MAX_MEM_MB budget exceeded before arena creation" min-commit-mb max-mem-mb)))
             (arena (emmu-arena-create arena-blocks kv-bytes))
             (_ (when (and (fx= ssm-decoupled 1) (fx> ssm-slots 0) (fx> ssm-slot-bytes 0))
                  (unless (fx= (emmu-arena-attach-ssm-pool! arena ssm-slots ssm-slot-bytes) 0)
                    (emmu-arena-destroy! arena) (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                    (error "Failed to attach decoupled SSM pool" ssm-slots ssm-slot-bytes))))
             (eff-gpu-batch (if is-hybrid-ssm? gpu-batch (fxmax gpu-batch (bp "spec_verify_rows" 384))))
             (engine (c-kont-engine-create backend-req model arena eff-gpu-batch max-seq-len))
             (rss-after-init-mb (quotient (host-process-rss-kb) 1024))
             (_ (when (and (fx> max-mem-mb 0) (> rss-after-init-mb max-mem-mb))
                  (c-kont-engine-destroy engine) (emmu-arena-destroy! arena)
                  (c-kont-model-destroy model) (c-kont-tok-destroy tok)
                  (error "Fail-closed KONTINUUM_MAX_MEM_MB physical footprint budget exceeded" rss-after-init-mb max-mem-mb)))
             (active-backend (c-kont-engine-backend-name engine))
             (linear-mode-canon (if (fx= det-flag 1) "audit" "fast"))
             (_ (when (and (string=? linear-mode-canon "fast") (string=? active-backend "metal")
                           (or (fx= w-dtype 0) (fx= w-dtype 1)))
                  (c-kont-linear-mps-register-external)))
             (linear-provider (c-kont-linear-active-provider-name active-backend linear-mode-canon w-dtype))
             (linear-0ulp? (fx= (c-kont-linear-active-is-0ulp active-backend linear-mode-canon w-dtype) 1))
             (wake-pair (if (fx= (c-kont-engine-supports-async-pipeline engine) 1)
                          (let-values (((idev ofd) (host-wake-pipe-open)))
                            (c-kont-engine-set-wake-fd engine ofd) (cons idev ofd))
                          (cons #f -1)))
             (bctx (c-kont-batch-ctx-create model eff-gpu-batch max-seq-len))
             (bctx-pf (c-kont-batch-ctx-create model eff-gpu-batch max-seq-len))
             (radix (radix-create arena 256))
             (st (make-server-state
                   model-name model tok digit-tbl arena engine bctx bctx-pf radix
                   max-batch max-seq-len arena-blocks kv-bytes tpb prefill-chunk
                   (make-hash-table) (make-hash-table) (create-fact-store) (create-graph-kv-store) #f
                   (make-completion-fifo-gate 'kont-q) #f '()
                   (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   linear-mode-canon linear-provider linear-0ulp? det-flag '() '() (make-atomic-fxbox 0)
                   (car wake-pair) (cdr wake-pair) #f
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
             (_ (configure-memory-governor! max-mem-mb))
             (residency-bind
              (bootstrap-single-machine-residency!
                (c-kont-model-mmap-bytes model) (fxmax 128 min-commit-mb) (c-kont-model-n-layers model)
                (memory-governor-rolling-cold-layers) max-mem-mb
                (lambda (take-mib)
                  (let* ((m1 (moe-strata-shed-and-evict! take-mib))
                         (ev-b (c-kont-engine-advise-cold-weights engine 2))
                         (m2 (if (> ev-b 0) (quotient ev-b 1024) 0)))
                    (fxmin take-mib (fx+ m1 m2))))))
             (_ (start-fanout-post-worker! st))
             (_ (configure-kv-dram-pool! st))
             (_ (let ((disk-dir (host-env-get "KONTINUUM_KV_DISK_DIR" #f))
                      (disk-mb  (env-int "KONTINUUM_KV_DISK_MAX_MB" 1024))
                      (disk-fs  (fx> (env-int "KONTINUUM_KV_DISK_FSYNC" 0) 0)))
                  (when (and (string? disk-dir) (fx> (string-length disk-dir) 0))
                    (unless (configure-kv-disk-store! st disk-dir disk-mb disk-fs)
                      (error "Failed to initialize KONTINUUM_KV_DISK_DIR" disk-dir)))))
             (_ (set-server-gpu-batch-cap! eff-gpu-batch))
             (_ (install-server-runtime-profile! st))
             (_ (start-kv-prefetch-worker!))
             (_ (install-server-dag! st))
             (evo-engine (create-evolution-engine 16 4))
             (staged-info (stage-server-kernels! st evo-engine))
             (_ (install-pareto-kdt-governor! active-backend (fx= det-flag 1)))
             (_ (set-ascent-think-effect-dispatcher! try-perform!))
             (_ (install-ascent-think-coprocessor!))
             (decision-head (decision-head-load-dir model-dir))
             (dh-live-rt (let-values (((rt _ad _rsn) (admit-and-install-aux-decision-track!
                                                       residency-bind model-dir decision-head dtype-req max-seq-len))) rt))
             (_ (ensure-default-dual-slot-pipeline!))
             (moe-lazy-hdl (attach-primary-moe-lazy-residency! residency-bind model (memory-governor-rolling-cold-layers)))
             (_ (ensure-default-moe-strata! model (memory-governor-budget-mb)
                  (single-machine-residency-binding-floor-gov residency-bind) moe-lazy-hdl))
             (_ (calibrate-hardware-wave-curve! st))
             (_ (unless (fx= (hw-b-ridge) 16) (hotswap-server-dag! st 'mixed (hw-b-ridge))))
             (_ (init-online-cut-solver! st))
             (ens-hdl (start-serve-ensemble-listener! st))
             (_ (start-server-cadence-evolution! st ens-hdl))
             (_fed-peer (l0gw.boot-and-attach-live-federation-peer!
                          vocab-digest: (c-kont-model-vocab-size model)
                          recv-margin-fn:
                            (l0gw.make-daemon-guarded-tier1-margin-fn
                              shutting-down-fn: server-shutting-down?
                              vm-pressure-fn:   (lambda () (:- (host-hw-vm-pressure-level) :fixnum))
                              active-reqs-fn:   (lambda ()
                                                  (using (s st :- server-state)
                                                    (:- (atomic-fxbox-ref s.active-reqs (memory-order acquire)) :fixnum)))
                              inflight-gpu-fn:  (lambda () (:- (c-kont-engine-inflight-slots engine) :fixnum)))))
             (_ (reset-server-shutdown!))
             (_ (host-signal-install-handler! 'sigint (lambda () (request-server-shutdown! st))))
             (_ (host-signal-install-handler! 'sigterm (lambda () (request-server-shutdown! st))))
             (httpd (host-http-server-start!
                      mux: (disp.make-http-router st evo-engine)
                      log: (make-quiet-http-log-sink)
                      listen: (list (string-append "inet4:" (host-default-loopback-address) ":" (number->string port-num)))
                      max-connections: 512 request-timeout-s: 30 response-timeout-s: 300)))
        (host-console-displayln
          (format-serve-ready-banner
            (hash ("port" port-num) ("model" model-name)
                  ("backend" (c-kont-engine-backend-name engine)) ("device" (c-kont-engine-device-name engine))
                  ("dtype" (dtype-name (c-kont-model-weight-dtype model))) ("kv_dtype" (dtype-name (c-kont-model-kv-dtype model)))
                  ("plan_id" (c-kont-engine-active-plan-id engine)) ("plan_ops" (c-kont-engine-active-plan-op-count engine))
                  ("dag_hex" (number->string (c-kont-engine-active-dag-digest engine) 16))
                  ("staged_promoted" (or (hash-get staged-info "promoted") 0)) ("pso_gen" (c-kont-metal-pso-generation))
                  ("rss_mb" (quotient (host-process-rss-kb) 1024))
                  ("mmap_res_mb" (quotient (c-kont-engine-mmap-resident-kb engine) 1024))
                  ("mmap_total_mb" (quotient (c-kont-model-mmap-bytes model) (* 1024 1024)))
                  ("max_mem_mb" max-mem-mb) ("self_spec" (self-spec-mode)) ("preset" (hash-get boot-plan "preset"))
                  ("floor_admitted" (single-machine-residency-binding-primary-admitted? residency-bind))
                  ("load_ms" (inexact->exact (round (* (- (now-s) t0) 1000.0))))
                  ("decoupled_ssm"
                   (and (fx= (c-kont-model-ssm-decoupled model) 1)
                        (string-append (cond ((fx= (c-kont-model-ssm-state-mode model) 2) "q8_0")
                                             ((fx= (c-kont-model-ssm-state-mode model) 1) "f16") (else "f32"))
                                       "x" (number->string (emmu-arena-ssm-capacity arena)))))
                  ("decision_head"
                   (and (decision-head? decision-head)
                        (string-append (if (decision-head-runtime? dh-live-rt) "mounted"
                                         (symbol->string (single-machine-residency-binding-aux-reason residency-bind)))
                                       " (mode=" (symbol->string (active-serve-fact-projection-mode 'dfa-constrained)) ")")))
                  ("ensemble"
                   (and (serve-ensemble-handle? ens-hdl)
                        (string-append (serve-ensemble-handle-did ens-hdl) " @ " (serve-ensemble-handle-listen-addr ens-hdl)))))))
        (host-console-flush-stdout!)
        (scheduler-loop! st)
        (for-each (lambda (f) (f))
                  (list (lambda () (%serve-shutdown-step! (lambda () (host-http-server-stop! httpd))))
                        (lambda () (%serve-shutdown-step! (lambda () (destroy-http-jepa-cluster-session-arenas! default-http-jepa-cluster-session-registry))))
                        (lambda () (stop-serve-ensemble-listener! ens-hdl))
                        (lambda () (%serve-shutdown-step! (lambda () (l0gw.detach-and-close-live-federation-peer!))))
                        shutdown-server-cadence-evolution!
                        (lambda () (shutdown-default-moe-strata! model))
                        shutdown-default-dual-slot-pipeline! shutdown-ascent-think-coprocessor!
                        shutdown-decision-head-runtime!
                        (lambda () (shutdown-single-machine-residency! residency-bind))
                        shutdown-pareto-kdt-governor! shutdown-spec-actor-pool! actor-exec-shutdown!
                        (lambda () (sweep-expired-sessions! st #t))
                        (lambda () (c-kont-engine-reclaim-idle-gpu-mem engine))
                        (lambda () (emmu-arena-dram-trim-pool! arena))
                        shutdown-kv-disk-store! clear-lineage-pool!))
        (let ((live-hbm (emmu-arena-live-blocks arena))
              (live-ssm (emmu-arena-ssm-live-slots arena))
              (live-dram (emmu-arena-dram-live-blocks arena)))
          (host-console-displayln "  SHUTDOWN_OK live_cow_slabs=" live-hbm " ssm_live_slots=" live-ssm " dram_live_slabs=" live-dram)
          (host-console-flush-stdout!)
          (c-kont-engine-set-wake-fd engine -1)
          (when (car wake-pair) (%serve-shutdown-step! (lambda () (host-wake-pipe-close! (car wake-pair)))))
          (radix-destroy! radix) (c-kont-batch-ctx-destroy bctx-pf) (c-kont-batch-ctx-destroy bctx)
          (c-kont-engine-destroy engine) (emmu-arena-destroy! arena)
          (c-kont-model-destroy model) (c-kont-tok-destroy tok)
          (when (or (fx> live-hbm 0) (fx> live-ssm 0) (fx> live-dram 0)) (host-process-exit! 2)))
        (void)))))
