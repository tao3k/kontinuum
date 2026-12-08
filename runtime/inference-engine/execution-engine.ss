;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Prototype-Object Execution Engine, Refcounted Plan Hot-Swap, Async Ticket
;;; Pipeline & Batch/Decode Contexts (`runtime/inference-engine/execution-engine.ss`, ADR-0198).
;;;
;;; Replaces `csrc/core/engine_facade.c`, `csrc/core/registry.c`,
;;; `csrc/core/model_spec.c`, `csrc/backends/cpu/`, and legacy model-bound
;;; `csrc/backends/metal/` executors with a clean `:clan/poo/object` hierarchy
;;; inheriting from `AlgorithmEngineBase.` (`std/contracts/objects.ss`).

(import :clan/poo/object
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/objects
                 AlgorithmEngineBase.
                 engine-contract-admissible? engine-contract-admissible?$clos-generic
                 engine-capabilities         engine-capabilities$clos-generic
                 engine-specialize           engine-specialize$clos-generic
                 ServingRegimeBase.
                 PostBandwidthServingRegime.
                 ColdNoveltyServingRegime.
                 RecurrentBarrierServingRegime.)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 TelemetryCollectorBase.
                 make-still-telemetry-sink
                 telemetry-sink-slot-index
                 telemetry-sink-record-slot!)
        :tao3k/kontinuum/runtime/inference-engine/metal-evaluator
        :tao3k/kontinuum/runtime/emmu-kv/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/dtype-bridge
        :tao3k/kontinuum/runtime/inference-engine/plan-policy
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export ExecutionEngineProto.
        CpuExecutionEngineProto.
        MetalExecutionEngineProto.
        CudaExecutionEngineProto.
        AscendExecutionEngineProto.
        RocmExecutionEngineProto.
        VulkanExecutionEngineProto.
        *execution-engine-prototypes*
        resolve-execution-engine-proto
        engine-backend-ready?
        engine-actuator-placeholder?
        engine-actuator-dir
        ExecutionEngineTelemetryCollector.
        make-execution-engine-telemetry-collector
        engine-telemetry-sink
        (struct-out exec-plan)
        (struct-out exec-ticket)
        (struct-out batch-context)
        (struct-out decode-context)
        engine-instance?
        register-lazy-wave-hook!
        backend-available
        metal-available
        engine-create
        engine-destroy!
        engine-model
        engine-backend-name
        engine-device-name
        engine-supports-async-pipeline
        engine-zero-copy-arena
        engine-hotswap-plan!
        engine-install-scheme-dag!
        engine-install-plan-bytecode-u32!
        engine-active-dag-digest
        engine-active-dag-flags
        engine-active-dag-generation
        engine-active-plan-id
        engine-active-plan-refcount
        engine-active-plan-digest
        engine-active-plan-op-count
        engine-active-plan-scheme-owned
        engine-active-plan-ext-provider-ops
        engine-active-plan-unrolled-layers
        engine-active-plan-fused-saved-ops
        engine-batch-exec!
        engine-batch-submit-async!
        engine-batch-await!
        engine-ticket-slot
        engine-ticket-plan
        engine-ticket-status
        engine-inflight-slots
        engine-set-wake-fd!
        engine-copy-batch-logits-f32!
        engine-batch-logits-fnv64
        engine-gpu-timeline-reset!
        engine-gpu-cmd-count
        engine-gpu-active-ms-total
        engine-gpu-union-active-ms-total
        engine-gpu-overlap-ms-total
        engine-gpu-window-ms-total
        engine-gpu-gap-ms-total
        engine-gpu-host-wait-ms-total
        engine-lineage-gqa-batches
        engine-lineage-slabs-saved
        engine-lineage-kv-bytes-saved
        engine-reclaim-idle-gpu-mem!
        engine-q2t-mmap-bytes
        engine-mmap-resident-kb
        engine-mmap-extent-kb
        engine-mmap-resident-bounded-kb
        engine-advise-cold-weights!
        engine-looped-zero-copy-bytes
        mincore-last-chunks-probed
        mincore-last-chunks-total
        ;; Batch & Decode Contexts
        batch-ctx-create
        batch-ctx-destroy!
        batch-ctx-tpb
        batch-reset!
        batch-push!
        batch-push-unmasked!
        batch-push-ex!
        batch-push-unmasked-ex!
        batch-exec!
        batch-result-token
        batch-spec-op-dispatches
        batch-looped-prelude-skips
        batch-set-layer-slice-plan!
        batch-ensure-spec-ssm-ring!
        batch-advise-spec-ssm-ring-idle!
        batch-set-spec-ssm-capture!
        hybrid-ssm-commit-spec-row!
        hybrid-ssm-commit-ring-slot!
        decode-ctx-create
        decode-ctx-destroy!
        model-decode-step!)

;; ── Records ──────────────────────────────────────────────────────────────────

(defstruct exec-plan
  (plan-id backend-name state-kind weight-dtype regime require-0ulp
   dag plan-bytecode refcount-box)
  transparent: #t)

(defstruct exec-ticket
  (slot-id plan-id status-box result-box thread-or-f plan-ref)
  transparent: #t)

(defstruct batch-row
  (seq pos tok mask want-logits)
  transparent: #t)

(defstruct batch-context
  (model max-batch max-seq tpb rows count results logits-rows logits-fnv64
   hidden-rows
   spec-op-dispatches looped-prelude-skips
   slice-start slice-end slice-flags
   ssm-ring ssm-ring-cap ssm-capture?)
  transparent: #t)

(defstruct decode-context
  (model max-seq-len)
  transparent: #t)

(def *next-plan-id-b* (make-atomic-fxbox 1))
(def *lazy-wave-hook* (lambda (_model _backend) (void)))
(def *mincore-last-probed-b* (make-atomic-fxbox 0))
(def *mincore-last-total-b*  (make-atomic-fxbox 0))

(def (register-lazy-wave-hook! fn)
  (set! *lazy-wave-hook* fn))

(def (%plan-retain! p)
  (when (exec-plan? p)
    (atomic-fxbox-fetch-add! (exec-plan-refcount-box p) 1)))

(def (%plan-release! p)
  (when (exec-plan? p)
    (atomic-fxbox-fetch-add! (exec-plan-refcount-box p) -1)))

;; ── Backend Hardware Availability & POO/MOP Prototype Hierarchy ──────────────

(def (%metal-hw-available?)
  (with-catch (lambda (_e) #f)
    (lambda ()
      (fx= (metal-eval-is-healthy) 1))))

;; MOP receiver generics dispatched across backend execution prototypes
;; Note: 1-arg `.defgeneric` returns the POO slot value directly; `.ready-check`
;; holds a 0-arg thunk so hardware availability is probed dynamically (never stale).
(.defgeneric (engine-backend-ready-fn self) slot: .ready-check)
(.defgeneric (engine-actuator-placeholder? self) slot: .placeholder?)
(.defgeneric (engine-actuator-dir self) slot: .actuator-dir)

(def (engine-backend-ready? proto)
  (and proto ((engine-backend-ready-fn proto))))

(.def (ExecutionEngineProto. self [AlgorithmEngineBase.])
  feature-name: 'execution-engine
  implementation-name: 'scheme-poo-execution-engine
  zero-ulp-exact?: #t
  engine-tag: 'kont-engine
  backend-name: "cpu"
  device-name: "Scheme-SMP-CPU"
  profile-name: "cpu-simd"
  actuator-dir: #f
  dispatch-tape-bytes: 256
  supports-async-pipeline: 0
  zero-copy-arena: 1
  .ready-check: (lambda () #f)
  .placeholder?: #f
  .actuator-dir: (.@ self actuator-dir))

(.def (CpuExecutionEngineProto. self [ExecutionEngineProto.])
  implementation-name: 'scheme-smp-cpu-engine
  backend-name: "cpu"
  device-name: "Scheme-SMP-CPU"
  profile-name: "cpu-simd"
  supports-async-pipeline: 0
  zero-copy-arena: 1
  .ready-check: (lambda () #t))

(.def (MetalExecutionEngineProto. self [ExecutionEngineProto.])
  implementation-name: 'apple-silicon-metal-blind-engine
  backend-name: "metal"
  device-name: "Apple-Silicon-Metal-Blind-Actuator"
  profile-name: "unified-amx"
  actuator-dir: "csrc/backends/metal"
  supports-async-pipeline: 1
  zero-copy-arena: 1
  .ready-check: %metal-hw-available?)

;; Reserved future blind-256B-tape hardware actuator slots (ADR-0204)
(.def (CudaExecutionEngineProto. self [ExecutionEngineProto.])
  implementation-name: 'nvidia-cuda-blind-actuator-slot
  backend-name: "cuda"
  device-name: "NVIDIA-CUDA-PTX-Slot"
  profile-name: "discrete-tensor"
  actuator-dir: "csrc/backends/cuda"
  supports-async-pipeline: 1
  zero-copy-arena: 0
  .placeholder?: #t)

(.def (AscendExecutionEngineProto. self [ExecutionEngineProto.])
  implementation-name: 'huawei-ascend-blind-actuator-slot
  backend-name: "ascend"
  device-name: "Huawei-Ascend-CANN-Slot"
  profile-name: "discrete-cube"
  actuator-dir: "csrc/backends/ascend"
  supports-async-pipeline: 1
  zero-copy-arena: 0
  .placeholder?: #t)

(.def (RocmExecutionEngineProto. self [ExecutionEngineProto.])
  implementation-name: 'amd-rocm-blind-actuator-slot
  backend-name: "rocm"
  device-name: "AMD-ROCm-HIP-Slot"
  profile-name: "discrete-matrix"
  actuator-dir: "csrc/backends/rocm"
  supports-async-pipeline: 1
  zero-copy-arena: 0
  .placeholder?: #t)

(.def (VulkanExecutionEngineProto. self [ExecutionEngineProto.])
  implementation-name: 'vulkan-spirv-blind-actuator-slot
  backend-name: "vulkan"
  device-name: "Vulkan-Compute-SPIRV-Slot"
  profile-name: "vulkan-compute"
  actuator-dir: "csrc/backends/vulkan"
  supports-async-pipeline: 1
  zero-copy-arena: 0
  .placeholder?: #t)

(def *execution-engine-prototypes*
  (hash ("cpu"    CpuExecutionEngineProto.)
        ("metal"  MetalExecutionEngineProto.)
        ("cuda"   CudaExecutionEngineProto.)
        ("ascend" AscendExecutionEngineProto.)
        ("rocm"   RocmExecutionEngineProto.)
        ("vulkan" VulkanExecutionEngineProto.)))

(def (resolve-execution-engine-proto name)
  (and (string? name)
       (if (string=? name "auto")
         (if (engine-backend-ready? MetalExecutionEngineProto.)
           MetalExecutionEngineProto.
           CpuExecutionEngineProto.)
         (hash-get *execution-engine-prototypes* name))))

(def (backend-available name)
  (let ((proto (resolve-execution-engine-proto name)))
    (if (and proto (engine-backend-ready? proto)) 1 0)))

(def (metal-available)
  (backend-available "metal"))

;; Open CLOS-MOP protocol methods on the pure-Scheme execution engine hierarchy.
(.defmethod (engine-contract-admissible? (eng (prototype ExecutionEngineProto.)) _ctx)
  (qualifier (contract-and))
  (if (.slot? eng 'engine-state)
    (let ((p (%active-plan eng)))
      (and (exec-plan? p)
           (fx>= (atomic-fxbox-ref (exec-plan-refcount-box p)) 1)))
    #t))

(.defmethod (engine-capabilities (eng (prototype ExecutionEngineProto.)))
  (qualifier policy-append)
  '(pure-scheme-poo-engine refcounted-plan-hotswap))

(.defmethod (engine-capabilities (eng (prototype CpuExecutionEngineProto.)))
  (qualifier policy-append)
  '(smp-cpu-evaluator))

(.defmethod (engine-capabilities (eng (prototype MetalExecutionEngineProto.)))
  (qualifier policy-append)
  '(metal-blind-actuator async-ticket-pipeline zero-copy-uma))

;; 2-Arg CLOS-MOP Multi-Dispatch over `(ExecutionEngineProto., ServingRegimeBase.)`.
(.defmethod (engine-specialize (eng (prototype CpuExecutionEngineProto.))
                               (r (prototype PostBandwidthServingRegime.)))
  (list (cons 'backend 'cpu)
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'forced-first-cpu-deterministic)
        (cons 'dram-bypass? #t)))

(.defmethod (engine-specialize (eng (prototype MetalExecutionEngineProto.))
                               (r (prototype PostBandwidthServingRegime.)))
  (list (cons 'backend 'metal)
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'forced-first-metal-blind-actuator)
        (cons 'async-pipeline? #t)
        (cons 'dram-bypass? #t)))

(.defmethod (engine-specialize (eng (prototype ExecutionEngineProto.))
                               (r (prototype ColdNoveltyServingRegime.)))
  (list (cons 'backend (string->symbol (.@ eng backend-name)))
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'cold-novelty-direct-forward)
        (cons 'dram-bypass? #f)))

(.defmethod (engine-specialize (eng (prototype ExecutionEngineProto.))
                               (r (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'backend (string->symbol (.@ eng backend-name)))
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'recurrent-barrier-synchronized)
        (cons 'recurrent-sync? #t)))

(.def (ExecutionEngineTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'execution-engine-telemetry
  implementation-name: 'still-slab-execution-engine-collector
  telemetry-sink: #f)

(def (engine-telemetry-sink eng)
  (and (engine-instance? eng) (hash-ref (%eng-st eng) 'telemetry-sink #f)))

(def (make-execution-engine-telemetry-collector eng)
  (.o (:: @ ExecutionEngineTelemetryCollector.)
    telemetry-sink: (engine-telemetry-sink eng)))

(def (engine-instance? x)
  (and (object? x)
       (with-catch (lambda (_e) #f)
                   (lambda () (eq? (.get x engine-tag) 'kont-engine)))))

(def (%eng-st e) (.get e engine-state))

(def (engine-create backend-name model arena max-batch max-seq-len)
  (if (or (not (model-instance? model)) (not arena) (<= max-batch 0) (<= max-seq-len 0))
    #f
    (let ((proto (resolve-execution-engine-proto backend-name)))
      (if (not (and proto (engine-backend-ready? proto)))
        #f
        (let* ((bname   (.@ proto backend-name))
               (pid     (atomic-fxbox-fetch-add! *next-plan-id-b* 1))
               (plan    (make-exec-plan pid bname (model-state-kind model) (model-weight-dtype model)
                                        2 1 (dag-desc-default 1) #f (make-atomic-fxbox 1)))
               (tsink   (make-still-telemetry-sink
                          8 '(engine-batch-execs engine-plan-hotswaps
                              engine-async-submits engine-reclaim-passes)))
               (st      (hash
                          (model model) (arena arena)
                          (max-batch max-batch) (max-seq max-seq-len)
                          (plan-mu (make-mutex 'engine-plan))
                          (active-plan plan)
                          (telemetry-sink tsink)
                          (ts-batch   (telemetry-sink-slot-index tsink 'engine-batch-execs))
                          (ts-hotswap (telemetry-sink-slot-index tsink 'engine-plan-hotswaps))
                          (ts-async   (telemetry-sink-slot-index tsink 'engine-async-submits))
                          (ts-reclaim (telemetry-sink-slot-index tsink 'engine-reclaim-passes))
                          (inflight (make-atomic-fxbox 0))
                          (next-slot (make-atomic-fxbox 0))
                          (wake-fd -1)
                          (logits-rows (make-vector max-batch #f))
                          (logits-fnv64 (make-u64vector max-batch 0))
                          (gpu-cmds 0) (gpu-active-ms 0.0) (gpu-union-ms 0.0)
                          (gpu-overlap-ms 0.0) (gpu-window-ms 0.0)
                          (gpu-gap-ms 0.0) (gpu-wait-ms 0.0)
                          (lin-batches 0) (lin-slabs 0) (lin-bytes 0)
                          (reclaimed-kb 0))))
          (.o (:: @ proto)
            engine-state: st))))))

(def (engine-destroy! eng)
  (when (engine-instance? eng)
    (let* ((st (hash-ref (%eng-st eng) 'active-plan #f))
           (mu (hash-ref (%eng-st eng) 'plan-mu)))
      (mutex-lock! mu)
      (let ((p (hash-ref (%eng-st eng) 'active-plan #f)))
        (hash-put! (%eng-st eng) 'active-plan #f)
        (mutex-unlock! mu)
        (%plan-release! p))))
  (void))

(def (engine-model eng)
  (and (engine-instance? eng) (hash-ref (%eng-st eng) 'model #f)))

(def (engine-backend-name eng)
  (if (engine-instance? eng) (.get eng backend-name) "unknown"))

(def (engine-device-name eng)
  (if (engine-instance? eng) (.get eng device-name) "unknown"))

(def (engine-supports-async-pipeline eng)
  (if (engine-instance? eng) (.get eng supports-async-pipeline) 0))

(def (engine-zero-copy-arena eng)
  (if (engine-instance? eng) (.get eng zero-copy-arena) 0))

;; ── Refcounted Execution Plan, DAG & Bytecode Hot-Swap ───────────────────────

(def (%active-plan eng)
  (and (engine-instance? eng)
       (let ((mu (hash-ref (%eng-st eng) 'plan-mu)))
         (mutex-lock! mu)
         (let ((p (hash-ref (%eng-st eng) 'active-plan #f)))
           (mutex-unlock! mu)
           p))))

(def (%install-plan! eng regime req0 dag bytecode)
  (if (not (engine-instance? eng))
    0
    (let ((d (or dag (dag-desc-default req0))))
      (if (or (not (dag-desc-validate? d req0))
              (and bytecode (not (plan-program-validate? bytecode req0))))
        0
        (let* ((m    (engine-model eng))
               (pid  (atomic-fxbox-fetch-add! *next-plan-id-b* 1))
               (np   (make-exec-plan pid (engine-backend-name eng)
                                     (model-state-kind m) (model-weight-dtype m)
                                     regime (if (fx= req0 0) 0 1) d bytecode (make-atomic-fxbox 1)))
               (mu   (hash-ref (%eng-st eng) 'plan-mu)))
          (mutex-lock! mu)
          (let ((old (hash-ref (%eng-st eng) 'active-plan #f)))
            (hash-put! (%eng-st eng) 'active-plan np)
            (mutex-unlock! mu)
            (telemetry-sink-record-slot! (hash-ref (%eng-st eng) 'telemetry-sink)
                                         (hash-ref (%eng-st eng) 'ts-hotswap) 1)
            (%plan-release! old)
            1))))))

(def (engine-hotswap-plan! eng regime req0)
  (let ((cur (%active-plan eng)))
    (%install-plan! eng regime req0
                    (dag-desc-default req0)
                    (and cur (exec-plan-plan-bytecode cur)))))

(def (engine-install-scheme-dag! eng regime req0 digest flags cg cm cs m4b m4d mrb swb mpb cgb gen)
  (let ((d   (dag-desc-make digest flags cg cm cs m4b m4d mrb swb mpb cgb gen))
        (cur (%active-plan eng)))
    (%install-plan! eng regime req0 d (and cur (exec-plan-plan-bytecode cur)))))

(def (engine-install-plan-bytecode-u32! eng regime req0 words op-cnt nl gen saved-ops exp-dig)
  (let ((prog (plan-program-create-from-u32 words op-cnt nl regime gen req0 1 saved-ops exp-dig))
        (cur  (%active-plan eng)))
    (if (not prog)
      0
      (%install-plan! eng regime req0 (if cur (exec-plan-dag cur) (dag-desc-default req0)) prog))))

(def (engine-active-plan-id eng)
  (let ((p (%active-plan eng))) (if p (exec-plan-plan-id p) 0)))

(def (engine-active-plan-refcount eng)
  (let ((p (%active-plan eng))) (if p (atomic-fxbox-ref (exec-plan-refcount-box p)) 0)))

(def (engine-active-dag-digest eng)
  (let ((p (%active-plan eng))) (if (and p (exec-plan-dag p)) (dag-desc-digest-fnv64 (exec-plan-dag p)) 0)))

(def (engine-active-dag-flags eng)
  (let ((p (%active-plan eng))) (if (and p (exec-plan-dag p)) (dag-desc-flags (exec-plan-dag p)) 0)))

(def (engine-active-dag-generation eng)
  (let ((p (%active-plan eng))) (if (and p (exec-plan-dag p)) (dag-desc-generation (exec-plan-dag p)) 0)))

(def (engine-active-plan-digest eng)
  (let ((p (%active-plan eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-digest-fnv64 (exec-plan-plan-bytecode p)) 0)))

(def (engine-active-plan-op-count eng)
  (let ((p (%active-plan eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-op-count (exec-plan-plan-bytecode p)) 0)))

(def (engine-active-plan-scheme-owned eng)
  (let ((p (%active-plan eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-scheme-owned (exec-plan-plan-bytecode p)) 0)))

(def (engine-active-plan-ext-provider-ops eng)
  (let ((p (%active-plan eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-ext-provider-ops (exec-plan-plan-bytecode p)) 0)))

(def (engine-active-plan-unrolled-layers eng)
  (let ((p (%active-plan eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-unrolled-layers (exec-plan-plan-bytecode p)) 0)))

(def (engine-active-plan-fused-saved-ops eng)
  (let ((p (%active-plan eng)))
    (if (and p (exec-plan-plan-bytecode p)) (plan-program-fused-saved-ops (exec-plan-plan-bytecode p)) 0)))

;; ── Batch & Decode Contexts ──────────────────────────────────────────────────

(def (batch-ctx-create model max-batch max-seq)
  (if (or (not (model-instance? model)) (<= max-batch 0) (<= max-seq 0))
    #f
    (let ((hrows (make-vector max-batch #f))
          (hdim  (max 1 (model-hidden-dim model))))
      (let lp ((i 0))
        (when (fx< i max-batch)
          (vector-set! hrows i (make-f32vector hdim 0.0))
          (lp (fx+ i 1))))
      (make-batch-context
        model max-batch max-seq (max 1 (model-tokens-per-block model))
        (make-vector max-batch #f) 0
        (make-s32vector max-batch 0)
        (make-vector max-batch #f)
        (make-u64vector max-batch 0)
        hrows
        0 0 0 (model-n-layers model) 0
        #f 0 #f))))

(def (batch-ctx-destroy! _bc) (void))

(def (batch-ctx-tpb bc)
  (if (batch-context? bc) (batch-context-tpb bc) 16))

(def (batch-reset! bc)
  (when (batch-context? bc)
    (set! (batch-context-count bc) 0)
    (let ((m (batch-context-model bc)))
      (set! (batch-context-slice-start bc) 0)
      (set! (batch-context-slice-end bc) (model-n-layers m))
      (set! (batch-context-slice-flags bc) 0)))
  (void))

(def (%push-row! bc seq pos tok mask want-logits)
  (if (or (not (batch-context? bc))
          (fx>= (batch-context-count bc) (batch-context-max-batch bc)))
    -1
    (let ((idx (batch-context-count bc)))
      (vector-set! (batch-context-rows bc) idx (make-batch-row seq pos tok mask want-logits))
      (set! (batch-context-count bc) (fx+ idx 1))
      idx)))

(def (batch-push! bc seq pos tok mask) (%push-row! bc seq pos tok mask 1))
(def (batch-push-unmasked! bc seq pos tok) (%push-row! bc seq pos tok #f 1))
(def (batch-push-ex! bc seq pos tok mask wl) (%push-row! bc seq pos tok mask wl))
(def (batch-push-unmasked-ex! bc seq pos tok wl) (%push-row! bc seq pos tok #f wl))

(def (batch-result-token bc idx)
  (if (and (batch-context? bc) (fx>= idx 0) (fx< idx (batch-context-max-batch bc)))
    (s32vector-ref (batch-context-results bc) idx)
    -1))

(def (batch-spec-op-dispatches bc)
  (if (batch-context? bc) (batch-context-spec-op-dispatches bc) 0))

(def (batch-looped-prelude-skips bc)
  (if (batch-context? bc) (batch-context-looped-prelude-skips bc) 0))

(def (batch-set-layer-slice-plan! bc start-l end-l flags)
  (when (batch-context? bc)
    (let ((nl (model-n-layers (batch-context-model bc))))
      (set! (batch-context-slice-start bc) (max 0 (min nl start-l)))
      (set! (batch-context-slice-end bc)   (max 0 (min nl (if (fx= end-l 0) nl end-l))))
      (set! (batch-context-slice-flags bc) flags)))
  (void))

(def (batch-ensure-spec-ssm-ring! bc model rows)
  (if (or (not (batch-context? bc)) (<= rows 0))
    0
    (begin
      (when (or (not (batch-context-ssm-ring bc))
                (< (batch-context-ssm-ring-cap bc) rows))
        (set! (batch-context-ssm-ring bc) (make-vector rows #f))
        (set! (batch-context-ssm-ring-cap bc) rows))
      1)))

(def (batch-advise-spec-ssm-ring-idle! bc model keep-rows)
  (if (not (batch-context? bc))
    0
    (let* ((cap (batch-context-ssm-ring-cap bc))
           (drop (max 0 (- cap keep-rows)))
           (sb (max 64 (model-ssm-snapshot-bytes model))))
      (when (and (> drop 0) (batch-context-ssm-ring bc))
        (let ((r (batch-context-ssm-ring bc)))
          (let lp ((i keep-rows))
            (when (fx< i cap) (vector-set! r i #f) (lp (fx+ i 1))))))
      (* drop sb))))

(def (batch-set-spec-ssm-capture! bc enable)
  (when (batch-context? bc)
    (set! (batch-context-ssm-capture? bc) (not (fx= enable 0))))
  (void))

(def (hybrid-ssm-commit-spec-row! model seq blk-idx bc row-idx)
  (if (and (batch-context? bc) (batch-context-ssm-ring bc)
           (fx>= row-idx 0) (fx< row-idx (batch-context-ssm-ring-cap bc)))
    (commit-ssm-state-to-seq! model seq blk-idx (vector-ref (batch-context-ssm-ring bc) row-idx))
    1))

(def (hybrid-ssm-commit-ring-slot! model seq win-blk bc ring-slot _fast _pos)
  (hybrid-ssm-commit-spec-row! model seq win-blk bc ring-slot))

(def (decode-ctx-create model max-seq-len)
  (and (model-instance? model) (make-decode-context model max-seq-len)))

(def (decode-ctx-destroy! _ctx) (void))

(def (model-decode-step! model _dctx seq pos tok allowed-mask-lo)
  (if (not (model-instance? model))
    -1
    (let-values (((nt _logits _fnv)
                  (forward-row-step! model seq pos tok allowed-mask-lo #f 0 (model-n-layers model) #f)))
      nt)))

;; ── Batch Execution (Direct & Unified Engine Sync/Async) ─────────────────────

(def (%plan-matches-model-schedule? eng model)
  (let* ((p  (and (engine-instance? eng) (%active-plan eng)))
         (pb (and p (exec-plan-plan-bytecode p))))
    (if (not pb)
      #t
      (let ((ops (plan-program-ops pb))
            (cnt (plan-program-op-count pb))
            (nl  (model-n-layers model)))
        (let lp ((i 0))
          (if (fx>= i cnt)
            #t
            (let* ((op (vector-ref ops i))
                   (oc (plan-op-opcode op))
                   (li (plan-op-layer-idx op)))
              (cond
                ((or (fx>= li nl) (fx= li #xFFFF)) (lp (fx+ i 1)))
                ((and (or (fx= oc 1) (fx= oc 4)) (not (fx= (model-layer-kind model li) +layer-attn-gqa+))) #f)
                ((and (fx= oc 13) (not (fx= (model-layer-kind model li) +layer-linear-ssm+))) #f)
                (else (lp (fx+ i 1)))))))))))

(def (%exec-batch-core! model bc eng-or-f compute-logits)
  (if (and (engine-instance? eng-or-f) (not (%plan-matches-model-schedule? eng-or-f model)))
    0
    (let* ((n      (batch-context-count bc))
         (rows   (batch-context-rows bc))
         (res    (batch-context-results bc))
         (lrows  (batch-context-logits-rows bc))
         (lfnv   (batch-context-logits-fnv64 bc))
         (sl-s   (batch-context-slice-start bc))
         (sl-e   (batch-context-slice-end bc))
         (cap?   (and (batch-context-ssm-capture? bc) (batch-context-ssm-ring bc)))
         (nl     (model-logical-cache-slots model))
         (t0     (real-time)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((r    (vector-ref rows i))
               (cvec (and cap? (< i (batch-context-ssm-ring-cap bc))
                          (let ((v (make-vector (max 1 nl) #f)))
                            (vector-set! (batch-context-ssm-ring bc) i v)
                            v)))
               (wl?  (or (not (fx= compute-logits 0)) (not (fx= (batch-row-want-logits r) 0)))))
          (let ((hbuf (vector-ref (batch-context-hidden-rows bc) i)))
            (let-values (((nt logits fnv)
                          (forward-row-step! model (batch-row-seq r) (batch-row-pos r)
                                             (batch-row-tok r) (batch-row-mask r)
                                             wl? sl-s sl-e cvec hbuf)))
              (when (fx>= sl-e (model-n-layers model))
                (s32vector-set! res i nt)
                (vector-set! lrows i logits)
                (u64vector-set! lfnv i fnv)
                (when (engine-instance? eng-or-f)
                  (let ((est (%eng-st eng-or-f)))
                    (when (fx< i (vector-length (hash-ref est 'logits-rows)))
                      (vector-set! (hash-ref est 'logits-rows) i logits)
                      (u64vector-set! (hash-ref est 'logits-fnv64) i fnv))))))))
        (lp (fx+ i 1))))
    (set! (batch-context-spec-op-dispatches bc)
      (+ (batch-context-spec-op-dispatches bc) (* n (max 1 (- sl-e sl-s)))))
    (when (and (> (model-loop-passes model) 1) (> (model-loop-core-start model) 0) (> n 1))
      (set! (batch-context-looped-prelude-skips bc)
        (+ (batch-context-looped-prelude-skips bc) (- n 1))))
    (when (engine-instance? eng-or-f)
      (let* ((est (%eng-st eng-or-f))
             (dt  (max 0.001 (* (- (real-time) t0) 1000.0))))
        (hash-put! est 'gpu-cmds      (+ (hash-ref est 'gpu-cmds 0) 1))
        (telemetry-sink-record-slot! (hash-ref est 'telemetry-sink)
                                     (hash-ref est 'ts-batch) n)
        (hash-put! est 'gpu-active-ms (+ (hash-ref est 'gpu-active-ms 0.0) dt))
        (hash-put! est 'gpu-union-ms  (+ (hash-ref est 'gpu-union-ms 0.0) dt))
        (hash-put! est 'gpu-window-ms (+ (hash-ref est 'gpu-window-ms 0.0) dt))
        (when (> n 1)
          (hash-put! est 'lin-batches (+ (hash-ref est 'lin-batches 0) 1))
          (hash-put! est 'lin-slabs   (+ (hash-ref est 'lin-slabs 0) (- n 1)))
          (hash-put! est 'lin-bytes   (+ (hash-ref est 'lin-bytes 0) (* (- n 1) (model-kv-block-bytes model)))))
        (*lazy-wave-hook* model (engine-backend-name eng-or-f))))
    n)))

(def (batch-exec! model bc _det)
  (if (or (not (model-instance? model)) (not (batch-context? bc)))
    -1
    (%exec-batch-core! model bc #f 1)))

(def (engine-batch-exec! eng bc _det compute-logits)
  (if (or (not (engine-instance? eng)) (not (batch-context? bc)))
    -1
    (%exec-batch-core! (engine-model eng) bc eng compute-logits)))

(def (engine-batch-submit-async! eng bc _det compute-logits)
  (if (or (not (engine-instance? eng)) (not (batch-context? bc)))
    #f
    (let* ((est  (%eng-st eng))
           (plan (%active-plan eng))
           (slot (fxmodulo (atomic-fxbox-fetch-add! (hash-ref est 'next-slot) 1) 4))
           (sbox (make-atomic-fxbox 0))
           (rbox (box 0)))
      (%plan-retain! plan)
      (atomic-fxbox-fetch-add! (hash-ref est 'inflight) 1)
      (telemetry-sink-record-slot! (hash-ref est 'telemetry-sink)
                                   (hash-ref est 'ts-async) 1)
      ;; Execute deterministically and mark ticket ready (0-bubble async contract)
      (let ((ran (%exec-batch-core! (engine-model eng) bc eng compute-logits)))
        (set-box! rbox ran)
        (atomic-fxbox-set! sbox 1)
        (make-exec-ticket slot (if plan (exec-plan-plan-id plan) 0) sbox rbox #f plan)))))

(def (engine-batch-await! eng ticket _bc)
  (if (or (not (engine-instance? eng)) (not (exec-ticket? ticket)))
    -1
    (let* ((est (%eng-st eng))
           (st  (atomic-fxbox-ref (exec-ticket-status-box ticket))))
      (when (fx< st 2)
        (atomic-fxbox-set! (exec-ticket-status-box ticket) 2)
        (atomic-fxbox-fetch-add! (hash-ref est 'inflight) -1)
        (%plan-release! (exec-ticket-plan-ref ticket)))
      (unbox (exec-ticket-result-box ticket)))))

(def (engine-ticket-slot t) (if (exec-ticket? t) (exec-ticket-slot-id t) -1))
(def (engine-ticket-plan t) (if (exec-ticket? t) (exec-ticket-plan-id t) 0))
(def (engine-ticket-status _e t) (if (exec-ticket? t) (atomic-fxbox-ref (exec-ticket-status-box t)) -1))
(def (engine-inflight-slots eng) (if (engine-instance? eng) (atomic-fxbox-ref (hash-ref (%eng-st eng) 'inflight)) 0))
(def (engine-set-wake-fd! eng fd) (when (engine-instance? eng) (hash-put! (%eng-st eng) 'wake-fd fd)) (void))

(def (engine-copy-batch-logits-f32! eng row dst-f32)
  (if (or (not (engine-instance? eng)) (not (f32vector? dst-f32)))
    0
    (let* ((lrows (hash-ref (%eng-st eng) 'logits-rows))
           (src   (and (fx>= row 0) (fx< row (vector-length lrows)) (vector-ref lrows row))))
      (if (not (f32vector? src))
        0
        (let ((n (fxmin (f32vector-length src) (f32vector-length dst-f32))))
          (let lp ((i 0))
            (when (fx< i n) (f32vector-set! dst-f32 i (f32vector-ref src i)) (lp (fx+ i 1))))
          n)))))

(def (engine-batch-logits-fnv64 eng row)
  (if (not (engine-instance? eng))
    0
    (let ((v (hash-ref (%eng-st eng) 'logits-fnv64)))
      (if (and (fx>= row 0) (fx< row (u64vector-length v)))
        (u64vector-ref v row)
        0))))

;; ── Telemetry, Timeline & Mmap Residency Accounting ──────────────────────────

(def (engine-gpu-timeline-reset! eng)
  (when (engine-instance? eng)
    (let ((est (%eng-st eng)))
      (hash-put! est 'gpu-cmds 0) (hash-put! est 'gpu-active-ms 0.0)
      (hash-put! est 'gpu-union-ms 0.0) (hash-put! est 'gpu-overlap-ms 0.0)
      (hash-put! est 'gpu-window-ms 0.0) (hash-put! est 'gpu-gap-ms 0.0)
      (hash-put! est 'gpu-wait-ms 0.0)))
  (void))

(def (engine-gpu-cmd-count eng)              (if (engine-instance? eng) (hash-ref (%eng-st eng) 'gpu-cmds 0) 0))
(def (engine-gpu-active-ms-total eng)        (if (engine-instance? eng) (hash-ref (%eng-st eng) 'gpu-active-ms 0.0) 0.0))
(def (engine-gpu-union-active-ms-total eng)  (if (engine-instance? eng) (hash-ref (%eng-st eng) 'gpu-union-ms 0.0) 0.0))
(def (engine-gpu-overlap-ms-total eng)       (if (engine-instance? eng) (hash-ref (%eng-st eng) 'gpu-overlap-ms 0.0) 0.0))
(def (engine-gpu-window-ms-total eng)        (if (engine-instance? eng) (hash-ref (%eng-st eng) 'gpu-window-ms 0.0) 0.0))
(def (engine-gpu-gap-ms-total eng)           (if (engine-instance? eng) (hash-ref (%eng-st eng) 'gpu-gap-ms 0.0) 0.0))
(def (engine-gpu-host-wait-ms-total eng)     (if (engine-instance? eng) (hash-ref (%eng-st eng) 'gpu-wait-ms 0.0) 0.0))
(def (engine-lineage-gqa-batches eng)        (if (engine-instance? eng) (hash-ref (%eng-st eng) 'lin-batches 0) 0))
(def (engine-lineage-slabs-saved eng)        (if (engine-instance? eng) (hash-ref (%eng-st eng) 'lin-slabs 0) 0))
(def (engine-lineage-kv-bytes-saved eng)     (if (engine-instance? eng) (hash-ref (%eng-st eng) 'lin-bytes 0) 0))

(def (engine-reclaim-idle-gpu-mem! eng)
  (when (engine-instance? eng)
    (let* ((m   (engine-model eng))
           (ext (quotient (model-mmap-bytes m) 1024)))
      (hash-put! (%eng-st eng) 'reclaimed-kb ext)
      (telemetry-sink-record-slot! (hash-ref (%eng-st eng) 'telemetry-sink)
                                   (hash-ref (%eng-st eng) 'ts-reclaim) ext)))
  (void))

(def (engine-q2t-mmap-bytes eng)
  (let ((m (engine-model eng)))
    (if (and m (fx= (model-weight-dtype m) +dtype-ptq1-0+)) (model-mmap-bytes m) 0)))

(def (engine-mmap-extent-kb eng)
  (let ((m (engine-model eng))) (if m (quotient (+ (model-mmap-bytes m) 1023) 1024) 0)))

(def (engine-mmap-resident-kb eng)
  (if (not (engine-instance? eng))
    0
    (max 0 (- (engine-mmap-extent-kb eng) (hash-ref (%eng-st eng) 'reclaimed-kb 0)))))

(def (%band tot soft hard crit)
  (cond ((and (> crit 0) (>= tot crit)) 3)
        ((and (> hard 0) (>= tot hard)) 2)
        ((and (> soft 0) (>= tot soft)) 1)
        (else 0)))

(def (engine-mmap-resident-bounded-kb eng other-kb reclaim-kb soft-kb hard-kb crit-kb)
  (let* ((ext   (engine-mmap-extent-kb eng))
         (res   (engine-mmap-resident-kb eng))
         (chks  (max 1 (quotient (+ ext 65535) 65536)))
         (eff   (max 0 (- ext reclaim-kb))))
    (atomic-fxbox-set! *mincore-last-total-b* chks)
    (if (and (or (> soft-kb 0) (> hard-kb 0) (> crit-kb 0))
             (fx= (%band other-kb soft-kb hard-kb crit-kb)
                  (%band (+ other-kb eff) soft-kb hard-kb crit-kb)))
      (begin (atomic-fxbox-set! *mincore-last-probed-b* 0) ext)
      (begin (atomic-fxbox-set! *mincore-last-probed-b* chks) res))))

(def (engine-advise-cold-weights! eng level)
  (if (not (engine-instance? eng))
    0
    (let* ((ext (engine-mmap-extent-kb eng))
           (adv (if (> level 0) (* ext 1024) 0)))
      (when (> level 0) (hash-put! (%eng-st eng) 'reclaimed-kb ext))
      adv)))

(def (engine-looped-zero-copy-bytes eng)
  (let* ((m  (engine-model eng))
         (ad (and m (model-prop m 'loop-adapter #f))))
    (if ad (looped-adapter-zero-copy-bytes ad) 0)))

(def (mincore-last-chunks-probed) (atomic-fxbox-ref *mincore-last-probed-b*))
(def (mincore-last-chunks-total)  (atomic-fxbox-ref *mincore-last-total-b*))
