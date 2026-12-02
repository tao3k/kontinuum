;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Compute DAG Compiler & Atomic Engine Installer (`server/dag-compiler.ss`):
;;;   Bridges `compiler/graph-ir/dag-lowerer.ss` with `kontinuum-serve` startup
;;;   and online regime repair. Derives the model's Compute DAG from loaded
;;;   metadata, fuses it in compiled Gerbil Scheme, installs the 64-byte lowered
;;;   `kont_dag_desc_t` atomically onto the active engine via direct `c-lambda`,
;;;   and publishes live DAG telemetry for `/health` and `/metrics`.

(import :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/hw-calibration)

(export model->dag-arch-kind
        install-lowered-dag-on-engine!
        install-server-dag!
        hotswap-server-dag!
        current-server-lowered-dag
        scheme-dag-health-payload)

(def *active-server-dag* #f)

(def (current-server-lowered-dag)
  *active-server-dag*)

;;; Derive canonical Compute DAG architecture kind from loaded native model metadata.
(def (model->dag-arch-kind model)
  => :symbol
  (let ((sk (c-kont-model-state-kind model))
        (ne (c-kont-model-n-routed-experts model)))
    (cond
      ((fx= sk 2) 'hybrid-ssm-moe)
      ((fx= sk 1) 'mla-moe)
      ((fx> ne 0) 'gqa-moe)
      (else 'gqa-dense))))

;;; Atomically install a validated Scheme `lowered-dag` onto a native `kont_engine_t*`.
;;; Fails closed if either Scheme validation or the C11 FNV-64/custody gate rejects.
(def (install-lowered-dag-on-engine! engine (dag : lowered-dag))
  => :boolean
  (using (d dag :- lowered-dag)
    (let ((req0? d.audit-0ulp?))
      (if (not (eq? (validate-lowered-dag d req0?) 'ok))
        #f
        (let ((rc (c-kont-engine-install-scheme-dag
                    engine
                    (dag-regime->code d.regime)
                    (if req0? 1 0)
                    d.digest
                    d.flags
                    d.cpu-gqa-min-ops
                    d.cpu-mla-min-ops
                    d.cpu-ssm-min-ops
                    d.metal-moe-4sg-min-batch
                    d.metal-moe-4sg-min-dim
                    d.metal-moe-rms-min-batch
                    d.metal-fused-swiglu-max-b
                    d.metal-multi-proj-max-b
                    d.cuda-graph-max-batch
                    d.generation)))
          (and (fx= rc 1)
               (= (c-kont-engine-active-dag-digest engine) d.digest)))))))

;;; Startup installation called right after `calibrate-hardware-wave-curve!` in
;;; `kontinuum-serve`. Reads operator env overrides ONCE inside Scheme.
(def (install-server-dag! (st : server-state) (regime : :symbol := 'mixed))
  => lowered-dag
  (using (s st :- server-state)
    (let* ((backend    (c-kont-engine-backend-name s.engine))
           (audit?     (fx= s.deterministic-gemm 1))
           (b-ridge    (hw-b-ridge))
           (arch-kind  (model->dag-arch-kind s.model))
           (n-layers   (c-kont-model-n-layers s.model))
           (prev       *active-server-dag*)
           (gen        (if (lowered-dag? prev)
                         (fx+ (lowered-dag-generation prev) 1)
                         1))
           (dag        (compile-scheme-dag backend audit? b-ridge gen regime
                                           arch-kind n-layers #t '())))
      (unless (install-lowered-dag-on-engine! s.engine dag)
        (error "Fail-closed rejection installing Scheme Compute DAG onto engine"
               backend arch-kind audit?))
      (set! *active-server-dag* dag)
      dag)))

;;; Incremental online DAG hot-swap under regime or calibration change.
(def (hotswap-server-dag! (st : server-state)
                          (new-regime : :symbol := 'mixed)
                          (new-b-ridge : :fixnum := 0)
                          (overrides : :list := '()))
  => lowered-dag
  (using (s st :- server-state)
    (let* ((prev    *active-server-dag*)
           (b-ridge (if (fx> new-b-ridge 0) new-b-ridge (hw-b-ridge)))
           (audit?  (fx= s.deterministic-gemm 1))
           (nlayers (c-kont-model-n-layers s.model))
           (next    (if (lowered-dag? prev)
                      (repair-scheme-dag prev new-regime b-ridge audit? nlayers #f overrides)
                      (compile-scheme-dag (c-kont-engine-backend-name s.engine)
                                          audit? b-ridge 1 new-regime
                                          (model->dag-arch-kind s.model)
                                          nlayers #f overrides))))
      (unless (install-lowered-dag-on-engine! s.engine next)
        (error "Fail-closed rejection during incremental Scheme DAG hot-swap"
               new-regime b-ridge))
      (set! *active-server-dag* next)
      next)))

;;; JSON-ready telemetry object for `/health` and `/metrics`.
(def (scheme-dag-health-payload engine)
  (let* ((cur        *active-server-dag*)
         (eng-digest (c-kont-engine-active-dag-digest engine))
         (eng-flags  (c-kont-engine-active-dag-flags engine))
         (eng-gen    (c-kont-engine-active-dag-generation engine))
         (owned?     (not (= (bitwise-and eng-flags +dag-scheme-owned+) 0))))
    (if (lowered-dag? cur)
      (using (d cur :- lowered-dag)
        (hash ("owner" "gerbil-scheme")
              ("scheme_owned" owned?)
              ("dag_digest_fnv64" (number->string eng-digest 16))
              ("flags" eng-flags)
              ("generation" eng-gen)
              ("backend" (symbol->string d.backend))
              ("arch_kind" (symbol->string d.arch-kind))
              ("regime" (symbol->string d.regime))
              ("require_0ulp" d.audit-0ulp?)
              ("unfused_nodes" d.unfused-nodes)
              ("fused_nodes" d.fused-nodes)
              ("saved_dispatches" d.saved-dispatches)
              ("hot_loop_env_scans" 0)
              ("cpu_gqa_min_ops" d.cpu-gqa-min-ops)
              ("cpu_mla_min_ops" d.cpu-mla-min-ops)
              ("cpu_ssm_min_ops" d.cpu-ssm-min-ops)
              ("metal_moe_4sg_min_batch" d.metal-moe-4sg-min-batch)
              ("metal_moe_4sg_min_dim" d.metal-moe-4sg-min-dim)
              ("metal_moe_rms_min_batch" d.metal-moe-rms-min-batch)
              ("metal_fused_swiglu_max_b" d.metal-fused-swiglu-max-b)
              ("metal_multi_proj_max_b" d.metal-multi-proj-max-b)
              ("cuda_graph_max_batch" d.cuda-graph-max-batch)))
      (hash ("owner" (if owned? "gerbil-scheme" "default-c11-fallback"))
            ("scheme_owned" owned?)
            ("dag_digest_fnv64" (number->string eng-digest 16))
            ("flags" eng-flags)
            ("generation" eng-gen)
            ("hot_loop_env_scans" 0)))))
