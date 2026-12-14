;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compute DAG Compiler & Atomic Engine Installer
;;; (`runtime/decode/features/compute-dag-installer/installer.ss`).
;;;
;;; Bridges `compiler/graph-ir/dag-lowerer.ss` and `plan-bytecode.ss` with
;;; engine startup and closed-loop online regime repair. Derives the model's
;;; Compute DAG from loaded metadata, fuses it in compiled Gerbil Scheme,
;;; installs the 64-byte lowered `kont_dag_desc_t` atomically onto the active
;;; engine via direct `c-lambda`, and publishes DAG health telemetry.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        "./types.ss")

(export model->dag-arch-kind
        model-memory-dag-overrides
        install-lowered-dag-on-engine!
        install-compiled-plan-on-engine!
        install-private-engine-dag!
        compile-and-install-model-plan!
        install-engine-dag!
        hotswap-engine-dag!
        sync-engine-dag-regime!
        reset-server-dag-controller!
        server-dag-hotswap-count
        current-server-lowered-dag
        current-server-compiled-plan
        scheme-dag-health-payload
        make-compute-dag-installer-iface)

;; Sealed immutable Compute DAG controller snapshot published via lock-free CAS
;; so `/health` observers never witness torn `(active-dag, active-plan)` or
;; hysteresis `(pending-regime, pending-streak, last-b-ridge)` transitions.
(defstruct dag-controller-state
  (active-dag active-plan pending-regime pending-streak last-b-ridge)
  final: #t)

(def %dag-ctrl-box
  (make-atomic-box (make-dag-controller-state #f #f #f 0 0)))
(def *dag-hotswap-count* (make-fx-counter 0))
(def *dag-o1-repair-count* (make-fx-counter 0))

(def (%current-dag-ctrl) => dag-controller-state
  (:- (atomic-box-ref %dag-ctrl-box (memory-order acquire)) dag-controller-state))

(def (%update-dag-ctrl! (fn : :procedure)) => dag-controller-state
  (let lp ()
    (let* ((cur (%current-dag-ctrl))
           (nxt (:- (fn cur) dag-controller-state)))
      (if (eq? (atomic-box-compare-and-swap! %dag-ctrl-box cur nxt (memory-order acquire-release)) cur)
        nxt
        (lp)))))

(def (current-server-lowered-dag)
  (dag-controller-state-active-dag (%current-dag-ctrl)))

(def (current-server-compiled-plan)
  (dag-controller-state-active-plan (%current-dag-ctrl)))

(def (server-dag-hotswap-count) => :fixnum
  (fx-counter-ref *dag-hotswap-count*))

(def (reset-server-dag-controller!) => :void
  (%update-dag-ctrl!
    (lambda (st)
      (make-dag-controller-state (dag-controller-state-active-dag st) #f #f 0 0)))
  (fx-counter-set! *dag-hotswap-count* 0)
  (fx-counter-set! *dag-o1-repair-count* 0)
  (void))

;;; Derive canonical Compute DAG architecture kind from loaded native model metadata.
;;; `KONT_DTYPE_PTQ1_0 = 11` on a dense Hybrid-SSM model maps to `'looped-qwen35-ptq1`.
(def (model->dag-arch-kind model)
  => :symbol
  (let ((sk  (c-kont-model-state-kind model))
        (ne  (c-kont-model-n-routed-experts model))
        (wdt (c-kont-model-weight-dtype model)))
    (cond
      ((and (fx= sk 2) (fx= ne 0) (fx= wdt 11)) 'looped-qwen35-ptq1)
      ((fx= sk 2) 'hybrid-ssm-moe)
      ((fx= sk 1) 'mla-moe)
      ((fx> ne 0) 'gqa-moe)
      (else 'gqa-dense))))

;;; Atomically install a validated Scheme `lowered-dag` onto a native `kont_engine_t*`.
;;; Fails closed if either Scheme validation or the FNV-64/custody gate rejects.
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

;;; Atomically install a validated Scheme-compiled unbounded Plan Bytecode program
;;; (`compiled-plan`) onto a native `kont_engine_t*` via zero-copy `u32vector` FFI.
(def (install-compiled-plan-on-engine! engine (plan : compiled-plan))
  => :boolean
  (using (p plan :- compiled-plan)
    (let ((rc (c-kont-engine-install-plan-bytecode-u32
                engine
                (dag-regime->code p.regime)
                (if p.audit-0ulp? 1 0)
                p.u32-words
                p.op-count
                p.n-layers
                p.generation
                p.fused-saved-ops
                p.digest)))
      (and (fx= rc 1)
           (= (c-kont-engine-active-plan-digest engine) p.digest)))))

;;; Extract heterogeneous per-layer kind list (`'ssm` / `'gqa`) for Hybrid-SSM models.
(def (%model->plan-layer-kinds model (n-layers : :fixnum)) => :list
  (if (not (fx= (c-kont-model-state-kind model) 2))
    '()
    (let lp ((l 0) (acc '()))
      (if (fx>= l n-layers)
        (reverse acc)
        (let ((lk (if (fx= (c-kont-model-layer-kind model l) 1) 'ssm 'gqa)))
          (lp (fx+ l 1) (cons lk acc)))))))

(def (%compile-and-install-model-plan-raw! engine model (regime : :symbol) (audit? : :boolean) (gen : :fixnum))
  => compiled-plan
  (let* ((nlayers (c-kont-model-n-layers model))
         (sk      (c-kont-model-state-kind model))
         (qk?     (not (fx= (c-kont-model-has-qk-norm model) 0)))
         (dsa?    (and (fx= sk 1) (fx>= (c-kont-model-mla-sparse-topk-blocks model) 2)))
         (base-ak (model->dag-arch-kind model))
         (plan-ak (cond
                    (dsa? 'mla-dsa-moe)
                    ((and (eq? base-ak 'gqa-dense) qk?) 'gqa-qknorm)
                    (else base-ak)))
         (backend (normalize-dag-backend (c-kont-engine-backend-name engine)))
         (lkinds  (%model->plan-layer-kinds model nlayers))
         (plan    (compile-plan-bytecode plan-ak nlayers backend audit? regime gen qk? lkinds)))
    (unless (install-compiled-plan-on-engine! engine plan)
      (error "Fail-closed rejection installing Scheme Plan Bytecode onto engine"
             backend plan-ak audit? nlayers))
    plan))

;;; Compile and install the declarative Scheme Plan Bytecode for `model` onto `engine`.
(def (compile-and-install-model-plan! engine model (regime : :symbol) (audit? : :boolean) (gen : :fixnum))
  => compiled-plan
  (let ((plan (%compile-and-install-model-plan-raw! engine model regime audit? gen)))
    (%update-dag-ctrl!
      (lambda (st)
        (make-dag-controller-state
          (dag-controller-state-active-dag st)
          plan
          (dag-controller-state-pending-regime st)
          (dag-controller-state-pending-streak st)
          (dag-controller-state-last-b-ridge st))))
    plan))

;;; Derive model-driven memory/state DAG overrides so `/health` and device hot loops
;;; stay synchronized with `weight_mem_mode` and `ssm_state_mode` across repairs.
(def (model-memory-dag-overrides model (audit? : :boolean))
  => :list
  (let ((wmode (c-kont-model-weight-mem-mode model))
        (smode (c-kont-model-ssm-state-mode model))
        (ov '()))
    (when (fx= wmode 1)
      (set! ov (cons (cons 'metal-mmap-weights? #t)
                     (cons (cons 'metal-ptq1-q2t? #f) ov))))
    (when (fx= wmode 2)
      (set! ov (cons (cons 'metal-mmap-weights? #f) ov)))
    (when (fx= wmode 3)
      (set! ov (cons (cons 'metal-mmap-weights? #t)
                     (cons (cons 'metal-ptq1-q2t? #t) ov))))
    (when (and (not audit?) (fx= smode 2))
      (set! ov (cons (cons 'metal-gdn-state-q8? #t)
                     (cons (cons 'cuda-gdn-state-q8? #t) ov))))
    ov))

;;; Install a private Compute DAG + Plan Bytecode onto an auxiliary engine
;;; (e.g. `ExternalTinyDraft`) without mutating global server DAG telemetry.
(def (install-private-engine-dag! engine model (audit? : :boolean)
                                  (regime : :symbol := 'decode)
                                  (b-ridge : :fixnum := 16))
  => :boolean
  (let* ((backend (c-kont-engine-backend-name engine))
         (nlayers (c-kont-model-n-layers model))
         (eff-r   (if (fx> b-ridge 0) b-ridge 16))
         (ov      (model-memory-dag-overrides model audit?))
         (dag     (compile-scheme-dag backend audit? eff-r 1 regime
                                      (model->dag-arch-kind model)
                                      nlayers #f ov)))
    (if (not (install-lowered-dag-on-engine! engine dag))
      #f
      (let* ((sk      (c-kont-model-state-kind model))
             (qk?     (not (fx= (c-kont-model-has-qk-norm model) 0)))
             (dsa?    (and (fx= sk 1) (fx>= (c-kont-model-mla-sparse-topk-blocks model) 2)))
             (base-ak (model->dag-arch-kind model))
             (plan-ak (cond (dsa? 'mla-dsa-moe)
                            ((and (eq? base-ak 'gqa-dense) qk?) 'gqa-qknorm)
                            (else base-ak)))
             (norm-be (normalize-dag-backend backend))
             (lkinds  (%model->plan-layer-kinds model nlayers))
             (plan    (compile-plan-bytecode plan-ak nlayers norm-be audit? regime 1 qk? lkinds)))
        (install-compiled-plan-on-engine! engine plan)))))

;;; Startup installation on `(engine model audit? b-ridge regime)`.
;;; Reads operator env overrides ONCE inside Scheme.
(def (install-engine-dag! engine model (audit? : :boolean)
                          (b-ridge : :fixnum)
                          (regime : :symbol := 'mixed))
  => lowered-dag
  (let* ((backend   (c-kont-engine-backend-name engine))
         (arch-kind (model->dag-arch-kind model))
         (n-layers  (c-kont-model-n-layers model))
         (prev      (current-server-lowered-dag))
         (gen       (if (lowered-dag? prev)
                      (fx+ (lowered-dag-generation prev) 1)
                      1))
         (ov        (model-memory-dag-overrides model audit?))
         (dag       (compile-scheme-dag backend audit? b-ridge gen regime
                                        arch-kind n-layers #t ov)))
    (unless (install-lowered-dag-on-engine! engine dag)
      (error "Fail-closed rejection installing Scheme Compute DAG onto engine"
             backend arch-kind audit?))
    (let ((plan (%compile-and-install-model-plan-raw! engine model regime audit? gen)))
      (atomic-box-set! %dag-ctrl-box
        (make-dag-controller-state dag plan #f 0 b-ridge)
        (memory-order release)))
    dag))

;;; Incremental online DAG hot-swap under regime or calibration change.
(def (hotswap-engine-dag! engine model (audit? : :boolean)
                          (b-ridge : :fixnum)
                          (new-regime : :symbol := 'mixed)
                          (overrides : :list := '()))
  => lowered-dag
  (let* ((prev      (current-server-lowered-dag))
         (nlayers   (c-kont-model-n-layers model))
         (eff-ov    (if (pair? overrides) overrides (model-memory-dag-overrides model audit?)))
         (was-prev? (lowered-dag? prev))
         (next      (if was-prev?
                      (repair-scheme-dag prev new-regime b-ridge audit? nlayers #f eff-ov)
                      (compile-scheme-dag (c-kont-engine-backend-name engine)
                                          audit? b-ridge 1 new-regime
                                          (model->dag-arch-kind model)
                                          nlayers #f eff-ov))))
    (unless (install-lowered-dag-on-engine! engine next)
      (error "Fail-closed rejection during incremental Scheme DAG hot-swap"
             new-regime b-ridge))
    (let ((plan (%compile-and-install-model-plan-raw! engine model new-regime audit? (lowered-dag-generation next))))
      (atomic-box-set! %dag-ctrl-box
        (make-dag-controller-state next plan #f 0 b-ridge)
        (memory-order release)))
    (fx-counter-add! *dag-hotswap-count* 1)
    (when (and was-prev?
               (eq? (lowered-dag-nodes prev) (lowered-dag-nodes next)))
      (fx-counter-add! *dag-o1-repair-count* 1))
    next))

;;; Closed-loop hysteresis-guarded Compute DAG regime synchronizer on any
;;; `(engine model audit? observed-regime b-ridge hold-waves)`. Steady-state
;;; waves pay 1 symbol check (0 allocations); a new regime must persist for
;;; `hold-waves` consecutive waves (default 2) or `b-ridge` must change before
;;; triggering O(1) topology-reusing `repair-scheme-dag` + atomic hot-swap.
;;; Returns `#t` iff an atomic Compute DAG hot-swap was installed.
(def (sync-engine-dag-regime! engine
                              model
                              (audit? : :boolean)
                              (observed-regime : :symbol)
                              (b-ridge : :fixnum := 16)
                              (hold-waves : :fixnum := 2))
  => :boolean
  (let* ((st        (%current-dag-ctrl))
         (cur       (dag-controller-state-active-dag st))
         (eff-ridge (if (fx> b-ridge 0) b-ridge 16))
         (eff-hold  (if (fx> hold-waves 0) hold-waves 1))
         (nlayers   (c-kont-model-n-layers model))
         (do-swap!
          (lambda ()
            (let* ((was-prev? (lowered-dag? cur))
                   (ov (model-memory-dag-overrides model audit?))
                   (next (if was-prev?
                           (repair-scheme-dag cur observed-regime eff-ridge audit? nlayers #f ov)
                           (compile-scheme-dag (c-kont-engine-backend-name engine)
                                               audit? eff-ridge 1 observed-regime
                                               (model->dag-arch-kind model)
                                               nlayers #f ov))))
              (unless (install-lowered-dag-on-engine! engine next)
                (error "Fail-closed rejection during closed-loop Scheme DAG hot-swap"
                       observed-regime eff-ridge))
              (let ((plan (%compile-and-install-model-plan-raw! engine model observed-regime audit? (lowered-dag-generation next))))
                (atomic-box-set! %dag-ctrl-box
                  (make-dag-controller-state next plan #f 0 eff-ridge)
                  (memory-order release)))
              (fx-counter-add! *dag-hotswap-count* 1)
              (when (and was-prev?
                         (eq? (lowered-dag-nodes cur) (lowered-dag-nodes next)))
                (fx-counter-add! *dag-o1-repair-count* 1))
              #t))))
    (if (not (lowered-dag? cur))
      (do-swap!)
      (using (d cur :- lowered-dag)
        (let ((ridge-changed? (not (fx= eff-ridge (dag-controller-state-last-b-ridge st)))))
          (cond
            ((and (eq? d.regime observed-regime) (not ridge-changed?))
             (when (or (dag-controller-state-pending-regime st)
                       (fx> (dag-controller-state-pending-streak st) 0))
               (%update-dag-ctrl!
                 (lambda (s)
                   (make-dag-controller-state
                     (dag-controller-state-active-dag s)
                     (dag-controller-state-active-plan s)
                     #f 0
                     (dag-controller-state-last-b-ridge s)))))
             #f)
            (ridge-changed?
             (do-swap!))
            ((eq? (dag-controller-state-pending-regime st) observed-regime)
             (let* ((nxt-st (%update-dag-ctrl!
                              (lambda (s)
                                (let ((ns (if (eq? (dag-controller-state-pending-regime s) observed-regime)
                                            (fx+ (dag-controller-state-pending-streak s) 1)
                                            1)))
                                  (make-dag-controller-state
                                    (dag-controller-state-active-dag s)
                                    (dag-controller-state-active-plan s)
                                    observed-regime ns
                                    (dag-controller-state-last-b-ridge s)))))))
               (if (fx>= (dag-controller-state-pending-streak nxt-st) eff-hold)
                 (do-swap!)
                 #f)))
            (else
             (%update-dag-ctrl!
               (lambda (s)
                 (make-dag-controller-state
                   (dag-controller-state-active-dag s)
                   (dag-controller-state-active-plan s)
                   observed-regime 1
                   (dag-controller-state-last-b-ridge s))))
             (if (fx<= eff-hold 1)
               (do-swap!)
               #f))))))))

;;; JSON-ready telemetry object for `/health` and `/metrics`.
(def (scheme-dag-health-payload engine)
  (let* ((cur        (current-server-lowered-dag))
         (eng-digest (c-kont-engine-active-dag-digest engine))
         (eng-flags  (c-kont-engine-active-dag-flags engine))
         (eng-gen    (c-kont-engine-active-dag-generation engine))
         (owned?     (not (= (bitwise-and eng-flags +dag-scheme-owned+) 0)))
         (splitk?    (not (= (bitwise-and eng-flags +dag-cuda-splitk-gqa+) 0)))
         (ptq1-alg?  (not (= (bitwise-and eng-flags +dag-cuda-ptq1-alg-collapse+) 0)))
         (sel-lg?    (not (= (bitwise-and eng-flags +dag-cuda-selective-logits+) 0)))
         (looped?    (not (= (bitwise-and eng-flags +dag-cuda-looped-depth+) 0)))
         (cu-q2t?    (not (= (bitwise-and eng-flags +dag-cuda-ptq1-q2t+) 0)))
         (cu-gdn16?  (not (= (bitwise-and eng-flags +dag-cuda-gdn-state-f16+) 0)))
         (cu-lin?    (not (= (bitwise-and eng-flags +dag-cuda-lineage-gqa+) 0)))
         (cu-smla?   (not (= (bitwise-and eng-flags +dag-cuda-splitk-mla+) 0)))
         (cu-gdnq8?  (not (= (bitwise-and eng-flags +dag-cuda-gdn-state-q8+) 0)))
         (cu-lmla?   (not (= (bitwise-and eng-flags +dag-cuda-lineage-mla+) 0)))
         (hotswaps   (fx-counter-ref *dag-hotswap-count*))
         (o1-repairs (fx-counter-ref *dag-o1-repair-count*))
         (p-dig      (c-kont-engine-active-plan-digest engine))
         (p-ops      (c-kont-engine-active-plan-op-count engine))
         (p-owned?   (fx= (c-kont-engine-active-plan-scheme-owned engine) 1))
         (p-unroll?  (fx= (c-kont-engine-active-plan-unrolled-layers engine) 1))
         (p-ext-ops  (c-kont-engine-active-plan-ext-provider-ops engine))
         (p-saved    (c-kont-engine-active-plan-fused-saved-ops engine))
         (bname      (c-kont-engine-backend-name engine))
         (attn-prov  (c-kont-attn-active-provider-name
                       bname
                       (if (and (lowered-dag? cur) (lowered-dag-audit-0ulp? cur)) "audit" "fast")
                       1 1)))
    (if (lowered-dag? cur)
      (using (d cur :- lowered-dag)
        (hash ("owner" "gerbil-scheme")
              ("scheme_owned" owned?)
              ("dag_digest_fnv64" (number->string eng-digest 16))
              ("plan_bytecode_scheme_owned" p-owned?)
              ("plan_bytecode_digest_fnv64" (number->string p-dig 16))
              ("plan_bytecode_op_count" p-ops)
              ("plan_bytecode_unrolled_layers" p-unroll?)
              ("plan_bytecode_ext_provider_ops" p-ext-ops)
              ("plan_bytecode_fused_saved_ops" p-saved)
              ("attn_provider" attn-prov)
              ("flags" eng-flags)
              ("generation" eng-gen)
              ("hotswaps" hotswaps)
              ("o1_repairs" o1-repairs)
              ("cuda_splitk_gqa" splitk?)
              ("cuda_ptq1_alg_collapse" ptq1-alg?)
              ("cuda_selective_logits" sel-lg?)
              ("cuda_looped_depth" looped?)
              ("cuda_ptq1_q2t" cu-q2t?)
              ("cuda_gdn_state_f16" cu-gdn16?)
              ("cuda_lineage_gqa" cu-lin?)
              ("cuda_splitk_mla" cu-smla?)
              ("cuda_gdn_state_q8" cu-gdnq8?)
              ("cuda_lineage_mla" cu-lmla?)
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
              ("cuda_graph_max_batch" d.cuda-graph-max-batch)
              ("metal_ptq1_q2t" (not (= (bitwise-and eng-flags +dag-metal-ptq1-q2t+) 0)))
              ("metal_gdn_state_f16" (not (= (bitwise-and eng-flags +dag-metal-gdn-state-f16+) 0)))
              ("metal_ptq1_amx_prefill" (not (= (bitwise-and eng-flags +dag-metal-ptq1-amx-prefill+) 0)))
              ("metal_mmap_weights" (not (= (bitwise-and eng-flags +dag-metal-mmap-weights+) 0)))
              ("metal_gdn_state_q8" (not (= (bitwise-and eng-flags +dag-metal-gdn-state-q8+) 0)))))
      (hash ("owner" (if owned? "gerbil-scheme" "default-c11-fallback"))
            ("scheme_owned" owned?)
            ("dag_digest_fnv64" (number->string eng-digest 16))
            ("flags" eng-flags)
            ("generation" eng-gen)
            ("hot_loop_env_scans" 0)))))

;; Concrete `:std/interface` implementation for `ComputeDagInstallerIface`.
(defstruct compute-dag-installer-adapter () final: #t)

(defmethod {model-arch-kind compute-dag-installer-adapter}
  (lambda (_self model)
    (model->dag-arch-kind model)))

(defmethod {install-dag! compute-dag-installer-adapter}
  (lambda (_self engine (dag : lowered-dag))
    (install-lowered-dag-on-engine! engine dag)))

(defmethod {install-plan! compute-dag-installer-adapter}
  (lambda (_self engine (plan : compiled-plan))
    (install-compiled-plan-on-engine! engine plan)))

(defmethod {sync-regime! compute-dag-installer-adapter}
  (lambda (_self engine model (audit? : :boolean) (observed-regime : :symbol)
                 (b-ridge : :fixnum) (hold-waves : :fixnum))
    (sync-engine-dag-regime! engine model audit? observed-regime b-ridge hold-waves)))

(defmethod {reset-controller! compute-dag-installer-adapter}
  (lambda (_self)
    (reset-server-dag-controller!)))

(defmethod {hotswap-count compute-dag-installer-adapter}
  (lambda (_self)
    (server-dag-hotswap-count)))

(defmethod {current-dag compute-dag-installer-adapter}
  (lambda (_self)
    (current-server-lowered-dag)))

(defmethod {current-plan compute-dag-installer-adapter}
  (lambda (_self)
    (current-server-compiled-plan)))

(defmethod {health-payload compute-dag-installer-adapter}
  (lambda (_self engine)
    (scheme-dag-health-payload engine)))

(def (make-compute-dag-installer-iface)
  (ComputeDagInstallerIface (make-compute-dag-installer-adapter)))
