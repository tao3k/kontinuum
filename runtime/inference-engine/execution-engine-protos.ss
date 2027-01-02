;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO Backend Execution-Engine Prototype Hierarchy & Tracked CLOS-MOP
;;; Capabilities / Multi-Dispatch (`runtime/inference-engine/execution-engine-protos.ss`,
;;; split from `execution-engine.ss` under Ceiling XXXVII / M36e modularity closure).
;;;
;;; Strictly `< 200L`, zero C/FFI imports, ADR-0203 `defmethod/tracked`.

(import :clan/poo/object
        (only-in :clan/poo/mop .defgeneric)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 AlgorithmEngineBase.
                 engine-capabilities engine-capabilities$clos-generic
                 engine-specialize   engine-specialize$clos-generic
                 ServingRegimeBase.
                 EpistemicServingRegime.
                 ColdNoveltyServingRegime.
                 RecurrentBarrierServingRegime.)
        (only-in :tao3k/kontinuum/std/protocols/syntax defmethod/tracked)
        (only-in :tao3k/kontinuum/std/protocols/objects clos-bump-epoch!)
        (only-in :tao3k/kontinuum/std/telemetry/objects TelemetryCollectorBase.)
        (only-in :tao3k/kontinuum/runtime/edvm/silicon-channel
                 SiliconChannelMixin.
                 AppleUmaChannelProto.
                 NvidiaHopperChannelProto.
                 AscendDavinciChannelProto.)
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
                 current-resident-gpu-target-cuda?)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator :std/sync/atomic)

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
        backend-available
        metal-available
        cuda-available
        ExecutionEngineTelemetryCollector. execution-engine-protos-fault-count reset-execution-engine-protos-fault-count!)
(def *execution-engine-protos-fault-count* (make-atomic-fxbox 0)) (def (execution-engine-protos-fault-count) => :fixnum (atomic-fxbox-ref *execution-engine-protos-fault-count* (memory-order acquire))) (def (reset-execution-engine-protos-fault-count!) => :void (atomic-fxbox-set! *execution-engine-protos-fault-count* 0 (memory-order release)) (void)) (def (%execution-engine-protos-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *execution-engine-protos-fault-count* 1 (memory-order relaxed)) #f)

;; ── Backend Hardware Availability & POO/MOP Prototype Hierarchy ──────────────

(def (%metal-hw-available?)
  (with-catch %execution-engine-protos-record-fault-false!
    (lambda ()
      (and (not (current-resident-gpu-target-cuda?))
           (fx= (metal-eval-is-healthy) 1)))))

(def (%cuda-hw-available?)
  (with-catch %execution-engine-protos-record-fault-false!
    (lambda ()
      (and (current-resident-gpu-target-cuda?)
           (fx= (metal-eval-is-healthy) 1)))))

(.defgeneric (engine-backend-ready-fn self) slot: .ready-check)
(.defgeneric (engine-actuator-placeholder? self) slot: .placeholder?)
(.defgeneric (engine-actuator-dir self) slot: .actuator-dir)

(def (engine-backend-ready? proto)
  (and proto ((engine-backend-ready-fn proto))))

(.def (ExecutionEngineProto. self [AlgorithmEngineBase. SiliconChannelMixin.])
  feature-name: 'execution-engine
  implementation-name: 'scheme-poo-execution-engine
  zero-ulp-exact?: #t
  engine-tag: 'kont-engine
  backend-name: "cpu"
  device-name: "Scheme-Fanout-CPU"
  profile-name: "cpu-simd"
  actuator-dir: #f
  dispatch-tape-bytes: 256
  supports-async-pipeline: 0
  zero-copy-arena: 1
  .ready-check: (lambda () #f)
  .placeholder?: #f
  .actuator-dir: (.@ self actuator-dir))

(.def (CpuExecutionEngineProto. self [ExecutionEngineProto. AppleUmaChannelProto.])
  implementation-name: 'scheme-fanout-cpu-engine
  backend-name: "cpu"
  device-name: "Scheme-Fanout-CPU"
  profile-name: "cpu-simd"
  supports-async-pipeline: 0
  zero-copy-arena: 1
  .ready-check: (lambda () #t))

(.def (MetalExecutionEngineProto. self [ExecutionEngineProto. AppleUmaChannelProto.])
  implementation-name: 'apple-silicon-metal-blind-engine
  backend-name: "metal"
  device-name: "Apple-Silicon-Metal-Blind-Actuator"
  profile-name: "unified-amx"
  actuator-dir: "csrc/backends/metal"
  supports-async-pipeline: 1
  zero-copy-arena: 1
  .ready-check: %metal-hw-available?)

(.def (CudaExecutionEngineProto. self [ExecutionEngineProto. NvidiaHopperChannelProto.])
  implementation-name: 'nvidia-cuda-blind-engine
  backend-name: "cuda"
  device-name: "NVIDIA-CUDA-Blind-Actuator"
  profile-name: "discrete-tensor"
  actuator-dir: "csrc/backends/cuda"
  supports-async-pipeline: 1
  zero-copy-arena: 0
  .ready-check: %cuda-hw-available?
  .placeholder?: #f)

(.def (AscendExecutionEngineProto. self [ExecutionEngineProto. AscendDavinciChannelProto.])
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
         (cond
           ((engine-backend-ready? MetalExecutionEngineProto.) MetalExecutionEngineProto.)
           ((engine-backend-ready? CudaExecutionEngineProto.)  CudaExecutionEngineProto.)
           (else CpuExecutionEngineProto.))
         (hash-get *execution-engine-prototypes* name))))

(def (backend-available name)
  (let ((proto (resolve-execution-engine-proto name)))
    (if (and proto (engine-backend-ready? proto)) 1 0)))

(def (metal-available)
  (backend-available "metal"))

(def (cuda-available)
  (backend-available "cuda"))

;; Open CLOS-MOP protocol methods upgraded to ADR-0203 `defmethod/tracked`.
(defmethod/tracked (engine-capabilities (eng (prototype ExecutionEngineProto.)))
  (qualifier policy-append)
  '(pure-scheme-poo-engine refcounted-plan-hotswap pin-once-cas-ticket-lifecycle))

(defmethod/tracked (engine-capabilities (eng (prototype CpuExecutionEngineProto.)))
  (qualifier policy-append)
  '(fanout-cpu-evaluator))

(defmethod/tracked (engine-capabilities (eng (prototype MetalExecutionEngineProto.)))
  (qualifier policy-append)
  '(metal-blind-actuator async-ticket-pipeline zero-copy-uma))

(defmethod/tracked (engine-capabilities (eng (prototype CudaExecutionEngineProto.)))
  (qualifier policy-append)
  '(cuda-blind-actuator nvrtc-ptx-jit async-ticket-pipeline dynamic-shannon-register-probe))

;; 2-Arg CLOS-MOP Multi-Dispatch over `(ExecutionEngineProto., ServingRegimeBase.)`.
(defmethod/tracked (engine-specialize (eng (prototype CpuExecutionEngineProto.))
                                      (r (prototype EpistemicServingRegime.)))
  (list (cons 'backend 'cpu)
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'forced-first-cpu-deterministic)
        (cons 'dram-bypass? #t)))

(defmethod/tracked (engine-specialize (eng (prototype MetalExecutionEngineProto.))
                                      (r (prototype EpistemicServingRegime.)))
  (list (cons 'backend 'metal)
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'forced-first-metal-blind-actuator)
        (cons 'async-pipeline? #t)
        (cons 'dram-bypass? #t)))

(defmethod/tracked (engine-specialize (eng (prototype CudaExecutionEngineProto.))
                                      (r (prototype EpistemicServingRegime.)))
  (list (cons 'backend 'cuda)
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'forced-first-cuda-blind-actuator)
        (cons 'async-pipeline? #t)
        (cons 'dram-bypass? #t)))

(defmethod/tracked (engine-specialize (eng (prototype ExecutionEngineProto.))
                                      (r (prototype ColdNoveltyServingRegime.)))
  (list (cons 'backend (string->symbol (.@ eng backend-name)))
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'cold-novelty-direct-forward)
        (cons 'dram-bypass? #f)))

(defmethod/tracked (engine-specialize (eng (prototype ExecutionEngineProto.))
                                      (r (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'backend (string->symbol (.@ eng backend-name)))
        (cons 'regime (.@ r regime-name))
        (cons 'dispatch 'recurrent-barrier-synchronized)
        (cons 'recurrent-sync? #t)))

(.def (ExecutionEngineTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'execution-engine-telemetry
  implementation-name: 'still-slab-execution-engine-collector
  telemetry-sink: #f)

(for-each force-object
  (list ExecutionEngineProto.
        CpuExecutionEngineProto.
        MetalExecutionEngineProto.
        CudaExecutionEngineProto.
        AscendExecutionEngineProto.
        RocmExecutionEngineProto.
        VulkanExecutionEngineProto.
        ExecutionEngineTelemetryCollector.))
