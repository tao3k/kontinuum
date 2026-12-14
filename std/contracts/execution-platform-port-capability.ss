;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Execution Platform Capability Port & Multi-Platform
;;; Hardware Capability Prototypes (`std/contracts/execution-platform-port-capability.ss`).
;;;
;;; Single Source of Truth for:
;;;   - Generic lock-free COW `atomic-box` association registry
;;;   - Multi-platform `:clan/poo` execution hardware capability prototypes
;;;     (`ExecutionPlatformBase.`, `MetalAppleSiliconPlatform.`,
;;;      `CudaHopperBlackwellPlatform.`, `RocmCdnaPlatform.`,
;;;      `VulkanPortablePlatform.`, `AscendNpuPlatform.`, `CpuSimdPlatform.`)
;;;   - Tier-1 `ExecutionPlatformPortCap.` (`substrate.execution-platform-port`)
;;;     so `active-execution-platform` and all `platform-max-*` queries are
;;;     100% interceptable by `with-execution-platform-port-capability` and
;;;     `with-total-hermetic-world` across all 8 production planes.
;;;
;;; Proven in `TotalRuntimeSubstrateControllerDecouplingSafety.lean` (12 theorems)
;;; and `total_runtime_substrate_controller_decoupling_negative_mutants.qnt` (5/5 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .+ .o .call .mix object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  ;; Tier-1 Execution Platform Port Capability Slice
  ExecutionPlatformPortContract
  ExecutionPlatformPortCap.
  make-execution-platform-port-capability
  make-hermetic-execution-platform-port
  execution-platform-port-capability?
  register-execution-platform-port-capability!
  unregister-execution-platform-port-capability!
  active-execution-platform-port-capability
  with-execution-platform-port-capability
  substrate-active-execution-platform
  ;; Multi-platform POO prototypes
  ExecutionPlatformBase.
  MetalAppleSiliconPlatform.
  CudaHopperBlackwellPlatform.
  RocmCdnaPlatform.
  VulkanPortablePlatform.
  AscendNpuPlatform.
  CpuSimdPlatform.
  ;; Lock-free COW multi-platform registry & active selector
  default-active-execution-platform
  register-execution-platform!
  resolve-execution-platform
  registered-execution-platforms
  active-execution-platform
  set-active-execution-platform!
  reset-active-execution-platform!
  ;; Dynamic platform capability readers (zero hardcoded ceilings)
  platform-max-batch-cap
  platform-max-gamma-cap
  platform-max-device-bufs
  platform-max-weight-bindings
  platform-max-dyn-psos
  platform-max-parallel-holes
  platform-reclaim-waterline-pct
  ;; Generic lock-free COW `atomic-box` association registry
  make-cow-registry
  cow-registry-get
  cow-registry-put!
  cow-registry-keys)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Generic Lock-Free COW `atomic-box` Association Registry
;; ============================================================================

(def (make-cow-registry (initial-alist : :list := '()))
  (make-atomic-box initial-alist))

(def (%alist-assoc-equal key xs)
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((equal? (caar cur) key) (car cur))
      (else (lp (cdr cur))))))

(def (%alist-upsert-equal key val xs)
  (let lp ((cur xs) (acc '()) (found? #f))
    (cond
      ((null? cur)
       (if found?
         (reverse acc)
         (cons (cons key val) (reverse acc))))
      ((equal? (caar cur) key)
       (lp (cdr cur) (cons (cons key val) acc) #t))
      (else
       (lp (cdr cur) (cons (car cur) acc) found?)))))

(def (cow-registry-get reg key (default #f))
  (let ((hit (%alist-assoc-equal key (atomic-box-ref reg (memory-order acquire)))))
    (if hit (cdr hit) default)))

(def (cow-registry-put! reg key val)
  (let lp ()
    (let* ((old (atomic-box-ref reg (memory-order acquire)))
           (nxt (%alist-upsert-equal key val old)))
      (if (eq? (atomic-box-compare-and-swap! reg old nxt (memory-order acquire-release)) old)
        val
        (lp)))))

(def (cow-registry-keys reg)
  (map car (atomic-box-ref reg (memory-order acquire))))

;; ============================================================================
;; 2. Multi-Platform `:clan/poo` Execution Capability Hierarchy
;; ============================================================================

(.def ExecutionPlatformBase.
  platform-id:                  'generic
  backend-name:                 "generic"
  unified-memory?:              #f
  max-batch:                    64
  max-gamma:                    15
  max-device-bufs:              2048
  max-weight-bindings:          4096
  max-dyn-psos:                 512
  max-parallel-holes-recurrent: 8
  max-parallel-holes-attn:      16
  prefer-async-copy?:           #t
  reclaim-waterline-pct:        85)

(.def (MetalAppleSiliconPlatform. @ [ExecutionPlatformBase.])
  platform-id:                  'metal
  backend-name:                 "metal"
  unified-memory?:              #t
  max-batch:                    128
  max-gamma:                    31
  max-device-bufs:              2048
  max-weight-bindings:          4096
  max-dyn-psos:                 512
  max-parallel-holes-recurrent: 8
  max-parallel-holes-attn:      16
  prefer-async-copy?:           #t
  reclaim-waterline-pct:        82)

(.def (CudaHopperBlackwellPlatform. @ [ExecutionPlatformBase.])
  platform-id:                  'cuda
  backend-name:                 "cuda"
  unified-memory?:              #f
  max-batch:                    256
  max-gamma:                    31
  max-device-bufs:              8192
  max-weight-bindings:          16384
  max-dyn-psos:                 2048
  max-parallel-holes-recurrent: 8
  max-parallel-holes-attn:      32
  prefer-async-copy?:           #t
  reclaim-waterline-pct:        88)

(.def (RocmCdnaPlatform. @ [ExecutionPlatformBase.])
  platform-id:                  'rocm
  backend-name:                 "rocm"
  unified-memory?:              #f
  max-batch:                    256
  max-gamma:                    31
  max-device-bufs:              8192
  max-weight-bindings:          16384
  max-dyn-psos:                 2048
  max-parallel-holes-recurrent: 8
  max-parallel-holes-attn:      32
  prefer-async-copy?:           #t
  reclaim-waterline-pct:        88)

(.def (VulkanPortablePlatform. @ [ExecutionPlatformBase.])
  platform-id:                  'vulkan
  backend-name:                 "vulkan"
  unified-memory?:              #f
  max-batch:                    128
  max-gamma:                    15
  max-device-bufs:              4096
  max-weight-bindings:          8192
  max-dyn-psos:                 1024
  max-parallel-holes-recurrent: 8
  max-parallel-holes-attn:      16
  prefer-async-copy?:           #t
  reclaim-waterline-pct:        85)

(.def (AscendNpuPlatform. @ [ExecutionPlatformBase.])
  platform-id:                  'ascend
  backend-name:                 "ascend"
  unified-memory?:              #f
  max-batch:                    256
  max-gamma:                    31
  max-device-bufs:              8192
  max-weight-bindings:          16384
  max-dyn-psos:                 2048
  max-parallel-holes-recurrent: 8
  max-parallel-holes-attn:      32
  prefer-async-copy?:           #t
  reclaim-waterline-pct:        85)

(.def (CpuSimdPlatform. @ [ExecutionPlatformBase.])
  platform-id:                  'cpu
  backend-name:                 "cpu"
  unified-memory?:              #t
  max-batch:                    64
  max-gamma:                    15
  max-device-bufs:              1024
  max-weight-bindings:          2048
  max-dyn-psos:                 256
  max-parallel-holes-recurrent: 4
  max-parallel-holes-attn:      8
  prefer-async-copy?:           #f
  reclaim-waterline-pct:        80)

;; ============================================================================
;; 3. Lock-Free COW Platform Registry & Tier-1 CLOS-MOP Capability Port
;; ============================================================================

(def *execution-platform-registry*
  (make-cow-registry
    (list (cons 'generic ExecutionPlatformBase.)
          (cons 'metal   MetalAppleSiliconPlatform.)
          (cons 'cuda    CudaHopperBlackwellPlatform.)
          (cons 'rocm    RocmCdnaPlatform.)
          (cons 'vulkan  VulkanPortablePlatform.)
          (cons 'ascend  AscendNpuPlatform.)
          (cons 'cpu     CpuSimdPlatform.))))

(def *active-execution-platform-b*
  (make-atomic-box MetalAppleSiliconPlatform.))

(def (default-active-execution-platform)
  (atomic-box-ref *active-execution-platform-b* (memory-order acquire)))

(define-type ExecutionPlatformPortContract
  (.mix (Record active-platform: [ProcedureType])
        CapabilitySliceContract))

(.def (ExecutionPlatformPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-execution-platform-port-capability
  slice-name:   'substrate.execution-platform-port
  .contract:    ExecutionPlatformPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ExecutionPlatformPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-execution-platform-port hermetic-substrate-decoupling))))

(def (make-execution-platform-port-capability (id : :symbol) %active-plat)
  (let ((cap (.mix (.o provider-id:     id
                       registered?:     #t
                       active-platform: %active-plat)
                   ExecutionPlatformPortCap.)))
    (.call cap .validate!)
    cap))

(def (make-hermetic-execution-platform-port
       (id : :symbol := 'hermetic-execution-platform-port)
       (platform-obj #f))
  (let ((plat (or platform-obj
                  (.mix (.o platform-id:     "hermetic-virtual-platform"
                            backend-name:    "hermetic"
                            unified-memory?: #t)
                        ExecutionPlatformBase.))))
    (make-execution-platform-port-capability id (lambda () plat))))

(def %default-hermetic-execution-platform-port
  (make-execution-platform-port-capability
    'default-hermetic-execution-platform-port
    default-active-execution-platform))

(def (execution-platform-port-capability? x) => :boolean
  (capability-slice-instance? x ExecutionPlatformPortCap.))

(def (register-execution-platform-port-capability! cap)
  (unless (execution-platform-port-capability? cap)
    (error "register-execution-platform-port-capability!: expected ExecutionPlatformPortCap." cap))
  (register-capability-slice! 'substrate.execution-platform-port cap))

(def (unregister-execution-platform-port-capability!)
  (unregister-capability-slice! 'substrate.execution-platform-port))

(def (active-execution-platform-port-capability)
  (or (active-capability-slice 'substrate.execution-platform-port)
      %default-hermetic-execution-platform-port))

(def (with-execution-platform-port-capability cap thunk)
  (unless (execution-platform-port-capability? cap)
    (error "with-execution-platform-port-capability: expected ExecutionPlatformPortCap." cap))
  (with-capability-slice 'substrate.execution-platform-port cap thunk))

;; ============================================================================
;; 4. Public Platform Operations & Dynamic Capability Readers
;; ============================================================================

(def (register-execution-platform! (id : :symbol) proto)
  (unless (object? proto)
    (error "register-execution-platform!: expected POO prototype object" id))
  (let ((mb (:- (.@ proto max-batch) :fixnum))
        (mg (:- (.@ proto max-gamma) :fixnum)))
    (when (or (fx< mb 1) (fx< mg 0) (fx>= mg mb))
      (error "register-execution-platform!: invalid (max-batch, max-gamma)" id mb mg)))
  (cow-registry-put! *execution-platform-registry* id proto))

(def (resolve-execution-platform (id : :symbol))
  (or (cow-registry-get *execution-platform-registry* id #f)
      ExecutionPlatformBase.))

(def (registered-execution-platforms)
  (cow-registry-keys *execution-platform-registry*))

(def (substrate-active-execution-platform)
  ((.@ (active-execution-platform-port-capability) active-platform)))

(def (active-execution-platform)
  (substrate-active-execution-platform))

(def (set-active-execution-platform! plat-or-id)
  (let ((p (cond
             ((symbol? plat-or-id) (resolve-execution-platform plat-or-id))
             ((object? plat-or-id) plat-or-id)
             (else (error "set-active-execution-platform!: expected symbol or POO prototype" plat-or-id)))))
    (atomic-box-set! *active-execution-platform-b* p (memory-order release))
    p))

(def (reset-active-execution-platform!)
  (atomic-box-set! *active-execution-platform-b* MetalAppleSiliconPlatform. (memory-order release))
  MetalAppleSiliconPlatform.)

(def (platform-max-batch-cap (plat #f)) => :fixnum
  (let ((p (or plat (active-execution-platform))))
    (fxmax 1 (:- (.@ p max-batch) :fixnum))))

(def (platform-max-gamma-cap (plat #f)) => :fixnum
  (let* ((p  (or plat (active-execution-platform)))
         (mb (platform-max-batch-cap p))
         (mg (:- (.@ p max-gamma) :fixnum)))
    (fxmin (fxmax 0 mg) (fx- mb 1))))

(def (platform-max-device-bufs (plat #f)) => :fixnum
  (let ((p (or plat (active-execution-platform))))
    (fxmax 1 (:- (.@ p max-device-bufs) :fixnum))))

(def (platform-max-weight-bindings (plat #f)) => :fixnum
  (let ((p (or plat (active-execution-platform))))
    (fxmax 1 (:- (.@ p max-weight-bindings) :fixnum))))

(def (platform-max-dyn-psos (plat #f)) => :fixnum
  (let ((p (or plat (active-execution-platform))))
    (fxmax 1 (:- (.@ p max-dyn-psos) :fixnum))))

(def (platform-max-parallel-holes (recurrent? : :boolean) (plat #f)) => :fixnum
  (let ((p (or plat (active-execution-platform))))
    (fxmax 1 (:- (if recurrent?
                   (.@ p max-parallel-holes-recurrent)
                   (.@ p max-parallel-holes-attn))
                 :fixnum))))

(def (platform-reclaim-waterline-pct (plat #f)) => :fixnum
  (let ((p (or plat (active-execution-platform))))
    (fxmin 99 (fxmax 50 (:- (.@ p reclaim-waterline-pct) :fixnum)))))

(for-each materialize-capability-slice! (list MetalAppleSiliconPlatform. CudaHopperBlackwellPlatform. RocmCdnaPlatform. VulkanPortablePlatform. AscendNpuPlatform. CpuSimdPlatform. ExecutionPlatformPortCap. %default-hermetic-execution-platform-port))
