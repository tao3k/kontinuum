;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Substrate Residency & Offload Capability Ports
;;; (`std/contracts/substrate-residency-port-capability.ss`).
;;;
;;; Decouples `models/` and `server/` from direct imports of
;;; `runtime/substrate-actuators/{sparse-expert-residency,dispatch-residency-governor,
;;; slice-residency-governor,memory-floor-governor,hybrid-compute-offload-router}`
;;; by defining 5 orthogonal wait-free CLOS-MOP capability slices with
;;; pure-Scheme hermetic virtual defaults and full `with-*-capability` scoping:
;;;   (0) `substrate.sparse-expert-port`     (`SparseExpertResidencyPortCap.`)
;;;   (1) `substrate.dispatch-residency-port` (`DispatchResidencyPortCap.`)
;;;   (2) `substrate.slice-residency-port`    (`SliceResidencyPortCap.`)
;;;   (3) `substrate.memory-floor-port`       (`MemoryFloorGovernorPortCap.`)
;;;   (4) `substrate.hybrid-offload-port`     (`HybridOffloadRouterPortCap.`)
;;;
;;; Proven in `TotalSubstrateBoundaryDecouplingSafety.lean` (12 theorems) and
;;; `total_substrate_boundary_decoupling_negative_mutants.qnt` (5/5 NEG-CAUGHT).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  ;; 1. Sparse Expert Residency Port
  SparseExpertResidencyPortContract
  SparseExpertResidencyPortCap.
  make-sparse-expert-residency-port-capability
  make-hermetic-sparse-expert-residency-port
  sparse-expert-residency-port-capability?
  register-sparse-expert-residency-port-capability!
  unregister-sparse-expert-residency-port-capability!
  active-sparse-expert-residency-port-capability
  with-sparse-expert-residency-port-capability
  substrate-sparse-expert-create-controller
  substrate-sparse-expert-register-spine!
  substrate-sparse-expert-register!
  substrate-sparse-expert-partition-micro-waves
  ;; 2. Dispatch Residency Port
  DispatchResidencyPortContract
  DispatchResidencyPortCap.
  make-dispatch-residency-port-capability
  make-hermetic-dispatch-residency-port
  dispatch-residency-port-capability?
  register-dispatch-residency-port-capability!
  unregister-dispatch-residency-port-capability!
  active-dispatch-residency-port-capability
  with-dispatch-residency-port-capability
  substrate-dispatch-default-governor
  substrate-dispatch-fanout-admissible?
  substrate-dispatch-adaptive-spec-cap
  substrate-dispatch-cartridge-pin-admissible?
  substrate-dispatch-shield-ttl-ms
  ;; 3. Slice Residency Port
  SliceResidencyPortContract
  SliceResidencyPortCap.
  make-slice-residency-port-capability
  make-hermetic-slice-residency-port
  slice-residency-port-capability?
  register-slice-residency-port-capability!
  unregister-slice-residency-port-capability!
  active-slice-residency-port-capability
  with-slice-residency-port-capability
  substrate-slice-default-governor
  substrate-slice-residency-state
  substrate-slice-avoided-dram-bytes
  substrate-slice-distill-admissible?
  substrate-slice-spec-verify-cap
  substrate-slice-worker-fanout
  ;; 4. Memory Floor Governor Port
  MemoryFloorGovernorPortContract
  MemoryFloorGovernorPortCap.
  make-memory-floor-governor-port-capability
  make-hermetic-memory-floor-governor-port
  memory-floor-governor-port-capability?
  register-memory-floor-governor-port-capability!
  unregister-memory-floor-governor-port-capability!
  active-memory-floor-governor-port-capability
  with-memory-floor-governor-port-capability
  substrate-floor-gov?
  substrate-floor-gov-effective-floor-mib
  substrate-floor-model-spec?
  substrate-floor-model-spec-id
  substrate-floor-verdict-admitted?
  substrate-floor-verdict-reason
  substrate-floor-admit-model!
  substrate-floor-release-model!
  substrate-floor-register-model-actuator!
  substrate-floor-install-process-default!
  substrate-floor-bind-aux-track!
  substrate-floor-aux-track-binding
  substrate-floor-acquire-wave-borrow!
  substrate-floor-release-wave-borrow!
  substrate-floor-close!
  ;; 5. Hybrid Compute Offload Router Port
  HybridOffloadRouterPortContract
  HybridOffloadRouterPortCap.
  make-hybrid-offload-router-port-capability
  make-hermetic-hybrid-offload-router-port
  hybrid-offload-router-port-capability?
  register-hybrid-offload-router-port-capability!
  unregister-hybrid-offload-router-port-capability!
  active-hybrid-offload-router-port-capability
  with-hybrid-offload-router-port-capability
  substrate-hybrid-make-offload-router
  ;; 6. Sealed O(1) Slice Registry & Capability Predicates
  substrate-residency-port-slice-known?
  substrate-residency-port-slice-count
  substrate-residency-port-capability-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; Load-time immutable O(1) canonical residency slice set & pre-allocated hermetic verdict.
(def +residency-port-slice-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'substrate.sparse-expert-port #t)
    (hash-put! ht 'substrate.dispatch-residency-port #t)
    (hash-put! ht 'substrate.slice-residency-port #t)
    (hash-put! ht 'substrate.memory-floor-port #t)
    (hash-put! ht 'substrate.hybrid-offload-port #t)
    ht))

(def +hermetic-admitted-verdict+ (cons #t 'hermetic-admitted))

(def (substrate-residency-port-slice-known? sym) => :boolean
  (if (and (symbol? sym) (hash-ref +residency-port-slice-set+ sym #f)) #t #f))

(def (substrate-residency-port-slice-count) => :fixnum
  (hash-length +residency-port-slice-set+))

;;; =========================================================================
;;; 1. Sparse Expert Residency Port (`substrate.sparse-expert-port`)
;;; =========================================================================

(define-type SparseExpertResidencyPortContract
  (.mix (Record create-controller:     [ProcedureType]
                register-spine!:       [ProcedureType]
                register-expert!:      [ProcedureType]
                partition-micro-waves: [ProcedureType])
        CapabilitySliceContract))

(.def (SparseExpertResidencyPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-sparse-expert-port-capability
  slice-name:   'substrate.sparse-expert-port
  .contract:    SparseExpertResidencyPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype SparseExpertResidencyPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-sparse-expert-port hermetic-substrate-decoupling))))

(def (make-sparse-expert-residency-port-capability
       (id : :symbol) %create-ctrl %reg-spine! %reg-expert! %part-waves)
  (let ((cap (.mix (.o provider-id:           id
                       registered?:           #t
                       create-controller:     %create-ctrl
                       register-spine!:       %reg-spine!
                       register-expert!:      %reg-expert!
                       partition-micro-waves: %part-waves)
                   SparseExpertResidencyPortCap.)))
    (.call cap .validate!)
    cap))

(def (make-hermetic-sparse-expert-residency-port
       (id : :symbol := 'hermetic-sparse-expert-port))
  (make-sparse-expert-residency-port-capability
    id
    (lambda (%budget-bytes)
      (unless (and (fixnum? %budget-bytes) (fx>= %budget-bytes 0))
        (error "make-hermetic-sparse-expert-residency-port: budget-bytes must be non-negative fixnum" %budget-bytes))
      (.o budget-bytes: %budget-bytes spines-box: (make-atomic-box '()) experts-box: (make-atomic-box '())))
    (lambda (ctrl spine-id byte-size)
      (unless (and (fixnum? byte-size) (fx>= byte-size 0))
        (error "make-hermetic-sparse-expert-residency-port: spine byte-size must be non-negative fixnum" byte-size))
      (let ((b (.@ ctrl spines-box))
            (entry (cons spine-id byte-size)))
        (let lp ()
          (let* ((old (atomic-box-ref b (memory-order acquire)))
                 (nxt (cons entry old)))
            (if (eq? (atomic-box-compare-and-swap! b old nxt (memory-order acquire-release)) old)
              entry
              (lp))))))
    (lambda (ctrl layer-id expert-id byte-size)
      (unless (and (fixnum? layer-id) (fx>= layer-id 0)
                   (fixnum? expert-id) (fx>= expert-id 0)
                   (fixnum? byte-size) (fx>= byte-size 0))
        (error "make-hermetic-sparse-expert-residency-port: layer/expert/byte-size must be non-negative fixnums"
               layer-id expert-id byte-size))
      (let ((b (.@ ctrl experts-box))
            (entry (list layer-id expert-id byte-size)))
        (let lp ()
          (let* ((old (atomic-box-ref b (memory-order acquire)))
                 (nxt (cons entry old)))
            (if (eq? (atomic-box-compare-and-swap! b old nxt (memory-order acquire-release)) old)
              entry
              (lp))))))
    (lambda (budget items)
      (unless (and (fixnum? budget) (fx>= budget 0))
        (error "make-hermetic-sparse-expert-residency-port: partition budget must be non-negative fixnum" budget))
      (if (null? items) '() (list items)))))

(def %default-hermetic-sparse-expert-port
  (make-hermetic-sparse-expert-residency-port 'default-hermetic-sparse-expert-port))

(def (sparse-expert-residency-port-capability? x) => :boolean
  (capability-slice-instance? x SparseExpertResidencyPortCap.))
(def (register-sparse-expert-residency-port-capability! cap)
  (unless (sparse-expert-residency-port-capability? cap)
    (error "register-sparse-expert-residency-port-capability!: expected SparseExpertResidencyPortCap." cap))
  (register-capability-slice! 'substrate.sparse-expert-port cap))
(def (unregister-sparse-expert-residency-port-capability!)
  (unregister-capability-slice! 'substrate.sparse-expert-port))
(def (active-sparse-expert-residency-port-capability)
  (or (active-capability-slice 'substrate.sparse-expert-port) %default-hermetic-sparse-expert-port))
(def (with-sparse-expert-residency-port-capability cap thunk)
  (unless (sparse-expert-residency-port-capability? cap)
    (error "with-sparse-expert-residency-port-capability: expected SparseExpertResidencyPortCap." cap))
  (with-capability-slice 'substrate.sparse-expert-port cap thunk))

(def (substrate-sparse-expert-create-controller (budget-bytes : :fixnum))
  ((.@ (active-sparse-expert-residency-port-capability) create-controller) budget-bytes))
(def (substrate-sparse-expert-register-spine! ctrl (spine-id : :symbol) (byte-size : :fixnum))
  ((.@ (active-sparse-expert-residency-port-capability) register-spine!) ctrl spine-id byte-size))
(def (substrate-sparse-expert-register! ctrl (layer-id : :fixnum) (expert-id : :fixnum) (byte-size : :fixnum))
  ((.@ (active-sparse-expert-residency-port-capability) register-expert!) ctrl layer-id expert-id byte-size))
(def (substrate-sparse-expert-partition-micro-waves (budget : :fixnum) (items : :list))
  ((.@ (active-sparse-expert-residency-port-capability) partition-micro-waves) budget items))

;;; =========================================================================
;;; 2. Dispatch Residency Port (`substrate.dispatch-residency-port`)
;;; =========================================================================

(define-type DispatchResidencyPortContract
  (.mix (Record default-governor:          [ProcedureType]
                fanout-admissible?:        [ProcedureType]
                adaptive-spec-cap:         [ProcedureType]
                cartridge-pin-admissible?: [ProcedureType]
                shield-ttl-ms:             [ProcedureType])
        CapabilitySliceContract))

(.def (DispatchResidencyPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-dispatch-residency-port-capability
  slice-name:   'substrate.dispatch-residency-port
  .contract:    DispatchResidencyPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype DispatchResidencyPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-dispatch-residency-port hermetic-substrate-decoupling))))

(def (make-dispatch-residency-port-capability
       (id : :symbol) %def-gov %fanout-adm? %spec-cap %pin-adm? %ttl-ms)
  (let ((cap (.mix (.o provider-id:               id
                       registered?:               #t
                       default-governor:          %def-gov
                       fanout-admissible?:        %fanout-adm?
                       adaptive-spec-cap:         %spec-cap
                       cartridge-pin-admissible?: %pin-adm?
                       shield-ttl-ms:             %ttl-ms)
                   DispatchResidencyPortCap.)))
    (.call cap .validate!)
    cap))

(def (%make-hermetic-dispatch-gov-obj)
  (let ((fanout-denies (make-atomic-box 0))
        (spec-collapses (make-atomic-box 0))
        (pin-demotions (make-atomic-box 0))
        (ttl-clamps (make-atomic-box 0)))
    (def (inc! b)
      (let lp ()
        (let ((v (atomic-box-ref b (memory-order acquire))))
          (if (eq? (atomic-box-compare-and-swap! b v (fx+ v 1) (memory-order acquire-release)) v) (fx+ v 1) (lp)))))
    (.o record-fanout-deny!:        (lambda () (inc! fanout-denies))
        record-mode-spec-collapse!: (lambda () (inc! spec-collapses))
        record-shield-pin-demotion!: (lambda () (inc! pin-demotions))
        record-shield-ttl-clamp!:   (lambda () (inc! ttl-clamps))
        fanout-denies-count:        (lambda () (atomic-box-ref fanout-denies (memory-order acquire)))
        spec-collapses-count:       (lambda () (atomic-box-ref spec-collapses (memory-order acquire))))))

(def (make-hermetic-dispatch-residency-port
       (id : :symbol := 'hermetic-dispatch-residency-port))
  (let ((gov (%make-hermetic-dispatch-gov-obj)))
    (make-dispatch-residency-port-capability
      id
      (lambda () gov)
      (lambda (adm? plvl mem-ok? n) (and adm? mem-ok? (fx>= plvl 0) (fx< plvl 2) (fx> n 0)))
      (lambda (base-max-w adm? plvl) (if (and adm? (fx>= plvl 0) (fx< plvl 2) (fx> base-max-w 0)) base-max-w 0))
      (lambda (adm? plvl) (and adm? (fx= plvl 0)))
      (lambda (req-ttl cart-ttl _pin? adm? plvl)
        (let ((base (if (and (fixnum? req-ttl) (fx> req-ttl 0))
                      req-ttl
                      (if (and (fixnum? cart-ttl) (fx> cart-ttl 0)) cart-ttl 0))))
          (if (and adm? (fx>= plvl 0) (fx< plvl 2)) base 0))))))

(def %default-hermetic-dispatch-residency-port
  (make-hermetic-dispatch-residency-port 'default-hermetic-dispatch-residency-port))

(def (dispatch-residency-port-capability? x) => :boolean
  (capability-slice-instance? x DispatchResidencyPortCap.))
(def (register-dispatch-residency-port-capability! cap)
  (unless (dispatch-residency-port-capability? cap)
    (error "register-dispatch-residency-port-capability!: expected DispatchResidencyPortCap." cap))
  (register-capability-slice! 'substrate.dispatch-residency-port cap))
(def (unregister-dispatch-residency-port-capability!)
  (unregister-capability-slice! 'substrate.dispatch-residency-port))
(def (active-dispatch-residency-port-capability)
  (or (active-capability-slice 'substrate.dispatch-residency-port) %default-hermetic-dispatch-residency-port))
(def (with-dispatch-residency-port-capability cap thunk)
  (unless (dispatch-residency-port-capability? cap)
    (error "with-dispatch-residency-port-capability: expected DispatchResidencyPortCap." cap))
  (with-capability-slice 'substrate.dispatch-residency-port cap thunk))

(def (substrate-dispatch-default-governor)
  ((.@ (active-dispatch-residency-port-capability) default-governor)))
(def (substrate-dispatch-fanout-admissible? (admitted? : :boolean) (pressure-level : :fixnum)
                                            (mem-gov-ok? : :boolean) (n-choices : :fixnum)) => :boolean
  (and ((.@ (active-dispatch-residency-port-capability) fanout-admissible?)
        admitted? pressure-level mem-gov-ok? n-choices) #t))
(def (substrate-dispatch-adaptive-spec-cap (base-max-w : :fixnum) (admitted? : :boolean) (pressure-level : :fixnum)) => :fixnum
  (let ((r ((.@ (active-dispatch-residency-port-capability) adaptive-spec-cap) base-max-w admitted? pressure-level)))
    (if (fixnum? r) (:- r :fixnum) 0)))
(def (substrate-dispatch-cartridge-pin-admissible? (admitted? : :boolean) (pressure-level : :fixnum)) => :boolean
  (and ((.@ (active-dispatch-residency-port-capability) cartridge-pin-admissible?) admitted? pressure-level) #t))
(def (substrate-dispatch-shield-ttl-ms req-ttl cart-ttl (cart-pin? : :boolean) (admitted? : :boolean) (pressure-level : :fixnum)) => :fixnum
  (let ((r ((.@ (active-dispatch-residency-port-capability) shield-ttl-ms)
            req-ttl cart-ttl cart-pin? admitted? pressure-level)))
    (if (fixnum? r) (:- r :fixnum) 0)))

;;; =========================================================================
;;; 3. Slice Residency Port (`substrate.slice-residency-port`)
;;; =========================================================================

(define-type SliceResidencyPortContract
  (.mix (Record default-governor:   [ProcedureType]
                live-state:         [ProcedureType]
                avoided-dram-bytes: [ProcedureType]
                distill-admissible?: [ProcedureType]
                spec-verify-cap:    [ProcedureType]
                worker-fanout:      [ProcedureType])
        CapabilitySliceContract))

(.def (SliceResidencyPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-slice-residency-port-capability
  slice-name:   'substrate.slice-residency-port
  .contract:    SliceResidencyPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype SliceResidencyPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-slice-residency-port hermetic-substrate-decoupling))))

(def (make-slice-residency-port-capability
       (id : :symbol) %def-gov %live-state %avoided %distill? %verify-cap %fanout)
  (let ((cap (.mix (.o provider-id:        id
                       registered?:        #t
                       default-governor:   %def-gov
                       live-state:         %live-state
                       avoided-dram-bytes: %avoided
                       distill-admissible?: %distill?
                       spec-verify-cap:    %verify-cap
                       worker-fanout:      %fanout)
                   SliceResidencyPortCap.)))
    (.call cap .validate!)
    cap))

(def (%make-hermetic-slice-gov-obj)
  (let ((l0-hits (make-atomic-box 0))
        (distill-skips (make-atomic-box 0))
        (verify-denies (make-atomic-box 0)))
    (def (inc! b)
      (let lp ()
        (let ((v (atomic-box-ref b (memory-order acquire))))
          (if (eq? (atomic-box-compare-and-swap! b v (fx+ v 1) (memory-order acquire-release)) v) (fx+ v 1) (lp)))))
    (.o record-l0-relief-hit!:    (lambda () (inc! l0-hits))
        record-distill-skip!:     (lambda () (inc! distill-skips))
        record-spec-verify-deny!: (lambda () (inc! verify-denies))
        l0-relief-hits-count:     (lambda () (atomic-box-ref l0-hits (memory-order acquire))))))

(def (make-hermetic-slice-residency-port
       (id : :symbol := 'hermetic-slice-residency-port)
       (admit-gpu? : :boolean := #t)
       (pressure-level : :fixnum := 0)
       (mem-admit? : :boolean := #t))
  (unless (and (fx>= pressure-level 0) (fx<= pressure-level 3))
    (error "make-hermetic-slice-residency-port: pressure-level must be in [0, 3]" pressure-level))
  (let ((gov (%make-hermetic-slice-gov-obj)))
    (make-slice-residency-port-capability
      id
      (lambda () gov)
      (lambda () (values admit-gpu? pressure-level mem-admit?))
      (lambda (model-b prompt-b) (fx+ (fxmax 0 model-b) (fx* (fxmax 0 prompt-b) 256)))
      (lambda (adm? plvl madm?) (and adm? madm? (fx>= plvl 0) (fx< plvl 2)))
      (lambda (req-w adm? plvl madm?) (if (and adm? madm? (fx>= plvl 0) (fx< plvl 2) (fx> req-w 0)) req-w 0))
      (lambda (req-wrk adm? plvl madm?) (if (and adm? madm? (fx>= plvl 0) (fx< plvl 2)) (fxmax 1 req-wrk) 1)))))

(def %default-hermetic-slice-residency-port
  (make-hermetic-slice-residency-port 'default-hermetic-slice-residency-port))

(def (slice-residency-port-capability? x) => :boolean
  (capability-slice-instance? x SliceResidencyPortCap.))
(def (register-slice-residency-port-capability! cap)
  (unless (slice-residency-port-capability? cap)
    (error "register-slice-residency-port-capability!: expected SliceResidencyPortCap." cap))
  (register-capability-slice! 'substrate.slice-residency-port cap))
(def (unregister-slice-residency-port-capability!)
  (unregister-capability-slice! 'substrate.slice-residency-port))
(def (active-slice-residency-port-capability)
  (or (active-capability-slice 'substrate.slice-residency-port) %default-hermetic-slice-residency-port))
(def (with-slice-residency-port-capability cap thunk)
  (unless (slice-residency-port-capability? cap)
    (error "with-slice-residency-port-capability: expected SliceResidencyPortCap." cap))
  (with-capability-slice 'substrate.slice-residency-port cap thunk))

(def (substrate-slice-default-governor)
  ((.@ (active-slice-residency-port-capability) default-governor)))
(def (substrate-slice-residency-state)
  ((.@ (active-slice-residency-port-capability) live-state)))
(def (substrate-slice-avoided-dram-bytes (model-b : :fixnum) (prompt-b : :fixnum)) => :fixnum
  (let ((r ((.@ (active-slice-residency-port-capability) avoided-dram-bytes) model-b prompt-b)))
    (if (fixnum? r) (:- r :fixnum) 0)))
(def (substrate-slice-distill-admissible? (adm? : :boolean) (plvl : :fixnum) (madm? : :boolean)) => :boolean
  (and ((.@ (active-slice-residency-port-capability) distill-admissible?) adm? plvl madm?) #t))
(def (substrate-slice-spec-verify-cap (req-w : :fixnum) (adm? : :boolean) (plvl : :fixnum) (madm? : :boolean)) => :fixnum
  (let ((r ((.@ (active-slice-residency-port-capability) spec-verify-cap) req-w adm? plvl madm?)))
    (if (fixnum? r) (:- r :fixnum) 0)))
(def (substrate-slice-worker-fanout (req-wrk : :fixnum) (adm? : :boolean) (plvl : :fixnum) (madm? : :boolean)) => :fixnum
  (let ((r ((.@ (active-slice-residency-port-capability) worker-fanout) req-wrk adm? plvl madm?)))
    (if (fixnum? r) (:- r :fixnum) 1)))

;;; =========================================================================
;;; 4. Memory Floor Governor Port (`substrate.memory-floor-port`)
;;; =========================================================================

(define-type MemoryFloorGovernorPortContract
  (.mix (Record governor?:               [ProcedureType]
                effective-floor-mib:     [ProcedureType]
                model-spec?:             [ProcedureType]
                model-spec-id:           [ProcedureType]
                verdict-admitted?:       [ProcedureType]
                verdict-reason:          [ProcedureType]
                admit-model!:            [ProcedureType]
                release-model!:          [ProcedureType]
                register-model-actuator!: [ProcedureType]
                install-process-default!: [ProcedureType]
                bind-aux-track!:         [ProcedureType]
                aux-track-binding:       [ProcedureType]
                acquire-wave-borrow!:    [ProcedureType]
                release-wave-borrow!:    [ProcedureType]
                close!:                  [ProcedureType])
        CapabilitySliceContract))

(.def (MemoryFloorGovernorPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-memory-floor-port-capability
  slice-name:   'substrate.memory-floor-port
  .contract:    MemoryFloorGovernorPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype MemoryFloorGovernorPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-memory-floor-port hermetic-substrate-decoupling))))

(def (make-memory-floor-governor-port-capability
       (id : :symbol)
       %gov? %eff-mib %spec? %spec-id %verd-adm? %verd-rsn
       %admit! %release! %reg-act! %inst-def! %bind-aux! %aux-bind
       %acq-bor! %rel-bor! %close!)
  (let ((cap (.mix (.o provider-id:              id
                       registered?:              #t
                       governor?:                %gov?
                       effective-floor-mib:      %eff-mib
                       model-spec?:              %spec?
                       model-spec-id:            %spec-id
                       verdict-admitted?:        %verd-adm?
                       verdict-reason:           %verd-rsn
                       admit-model!:             %admit!
                       release-model!:           %release!
                       register-model-actuator!: %reg-act!
                       install-process-default!: %inst-def!
                       bind-aux-track!:          %bind-aux!
                       aux-track-binding:        %aux-bind
                       acquire-wave-borrow!:     %acq-bor!
                       release-wave-borrow!:     %rel-bor!
                       close!:                   %close!)
                   MemoryFloorGovernorPortCap.)))
    (.call cap .validate!)
    cap))

(def (make-hermetic-memory-floor-governor-port
       (id : :symbol := 'hermetic-memory-floor-port)
       (floor-mib : :fixnum := 8192))
  (unless (fx> floor-mib 0)
    (error "make-hermetic-memory-floor-governor-port: floor-mib must be positive" floor-mib))
  (let ((proc-def-b (make-atomic-box #f))
        (aux-bind-b (make-atomic-box #f)))
    (make-memory-floor-governor-port-capability
      id
      (lambda (x) (and (pair? x) (eq? (car x) 'hermetic-floor-gov)))
      (lambda (_g) floor-mib)
      (lambda (x) (and (pair? x) (eq? (car x) 'hermetic-floor-spec)))
      (lambda (s) (if (pair? s) (cdr s) 'unknown))
      (lambda (v) (and (pair? v) (car v) #t))
      (lambda (v) (if (pair? v) (cdr v) 'hermetic-admitted))
      (lambda (_g _s) +hermetic-admitted-verdict+)
      (lambda (_g _mid) #t)
      (lambda (_g _mid _h _r _e) #t)
      (lambda (fg) (atomic-box-set! proc-def-b fg (memory-order release)) #t)
      (lambda (fg mid)
        (atomic-box-set! aux-bind-b (if fg (cons fg mid) #f) (memory-order release))
        (void))
      (lambda () (atomic-box-ref aux-bind-b (memory-order acquire)))
      (lambda (_g _k _id) #t)
      (lambda (_g _k _id) #t)
      (lambda (_g) 0))))

(def %default-hermetic-memory-floor-port
  (make-hermetic-memory-floor-governor-port 'default-hermetic-memory-floor-port))

(def (memory-floor-governor-port-capability? x) => :boolean
  (capability-slice-instance? x MemoryFloorGovernorPortCap.))
(def (register-memory-floor-governor-port-capability! cap)
  (unless (memory-floor-governor-port-capability? cap)
    (error "register-memory-floor-governor-port-capability!: expected MemoryFloorGovernorPortCap." cap))
  (register-capability-slice! 'substrate.memory-floor-port cap))
(def (unregister-memory-floor-governor-port-capability!)
  (unregister-capability-slice! 'substrate.memory-floor-port))
(def (active-memory-floor-governor-port-capability)
  (or (active-capability-slice 'substrate.memory-floor-port) %default-hermetic-memory-floor-port))
(def (with-memory-floor-governor-port-capability cap thunk)
  (unless (memory-floor-governor-port-capability? cap)
    (error "with-memory-floor-governor-port-capability: expected MemoryFloorGovernorPortCap." cap))
  (with-capability-slice 'substrate.memory-floor-port cap thunk))

(def (substrate-floor-gov? x) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) governor?) x) #t))
(def (substrate-floor-gov-effective-floor-mib fg) => :fixnum
  (let ((r ((.@ (active-memory-floor-governor-port-capability) effective-floor-mib) fg)))
    (if (fixnum? r) (:- r :fixnum) 0)))
(def (substrate-floor-model-spec? x) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) model-spec?) x) #t))
(def (substrate-floor-model-spec-id spec)
  ((.@ (active-memory-floor-governor-port-capability) model-spec-id) spec))
(def (substrate-floor-verdict-admitted? v) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) verdict-admitted?) v) #t))
(def (substrate-floor-verdict-reason v)
  ((.@ (active-memory-floor-governor-port-capability) verdict-reason) v))
(def (substrate-floor-admit-model! fg spec)
  ((.@ (active-memory-floor-governor-port-capability) admit-model!) fg spec))
(def (substrate-floor-release-model! fg (model-id : :symbol)) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) release-model!) fg model-id) #t))
(def (substrate-floor-register-model-actuator! fg (model-id : :symbol)
                                               hibernate-fn: (hfn #f)
                                               rehydrate-fn: (rfn #f)
                                               evict-slices-fn: (efn #f)) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) register-model-actuator!)
        fg model-id hfn rfn efn) #t))
(def (substrate-floor-install-process-default! fg) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) install-process-default!) fg) #t))
(def (substrate-floor-bind-aux-track! fg (model-id : :symbol := 'aux-decision)) => :void
  ((.@ (active-memory-floor-governor-port-capability) bind-aux-track!) fg model-id)
  (void))
(def (substrate-floor-aux-track-binding)
  ((.@ (active-memory-floor-governor-port-capability) aux-track-binding)))
(def (substrate-floor-acquire-wave-borrow! fg (target-kind : :symbol) (target-id : :symbol)) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) acquire-wave-borrow!) fg target-kind target-id) #t))
(def (substrate-floor-release-wave-borrow! fg (target-kind : :symbol) (target-id : :symbol)) => :boolean
  (and ((.@ (active-memory-floor-governor-port-capability) release-wave-borrow!) fg target-kind target-id) #t))
(def (substrate-floor-close! fg) => :fixnum
  (let ((r ((.@ (active-memory-floor-governor-port-capability) close!) fg)))
    (if (fixnum? r) (:- r :fixnum) 0)))

;;; =========================================================================
;;; 5. Hybrid Compute Offload Router Port (`substrate.hybrid-offload-port`)
;;; =========================================================================

(define-type HybridOffloadRouterPortContract
  (.mix (Record make-router: [ProcedureType])
        CapabilitySliceContract))

(.def (HybridOffloadRouterPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-hybrid-offload-port-capability
  slice-name:   'substrate.hybrid-offload-port
  .contract:    HybridOffloadRouterPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype HybridOffloadRouterPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-hybrid-offload-port hermetic-substrate-decoupling))))

(def (make-hybrid-offload-router-port-capability (id : :symbol) %make-router)
  (let ((cap (.mix (.o provider-id: id
                       registered?: #t
                       make-router: %make-router)
                   HybridOffloadRouterPortCap.)))
    (.call cap .validate!)
    cap))

(def (make-hermetic-hybrid-offload-router-port
       (id : :symbol := 'hermetic-hybrid-offload-port))
  (make-hybrid-offload-router-port-capability
    id
    (lambda (%nl %ne %p0b %p1b %budget-b)
      (unless (and (fixnum? %nl) (fx> %nl 0)
                   (fixnum? %ne) (fx> %ne 0)
                   (integer? %p0b) (>= %p0b 0)
                   (integer? %p1b) (>= %p1b 0)
                   (integer? %budget-b) (>= %budget-b 0))
        (error "make-hermetic-hybrid-offload-router-port: invalid offload geometry or negative bytes"
               %nl %ne %p0b %p1b %budget-b))
      (.o n-layers: %nl n-experts: %ne p0-bytes: %p0b p1-bytes: %p1b budget-bytes: %budget-b))))

(def %default-hermetic-hybrid-offload-port
  (make-hermetic-hybrid-offload-router-port 'default-hermetic-hybrid-offload-port))

(def (hybrid-offload-router-port-capability? x) => :boolean
  (capability-slice-instance? x HybridOffloadRouterPortCap.))
(def (register-hybrid-offload-router-port-capability! cap)
  (unless (hybrid-offload-router-port-capability? cap)
    (error "register-hybrid-offload-router-port-capability!: expected HybridOffloadRouterPortCap." cap))
  (register-capability-slice! 'substrate.hybrid-offload-port cap))
(def (unregister-hybrid-offload-router-port-capability!)
  (unregister-capability-slice! 'substrate.hybrid-offload-port))
(def (active-hybrid-offload-router-port-capability)
  (or (active-capability-slice 'substrate.hybrid-offload-port) %default-hermetic-hybrid-offload-port))
(def (with-hybrid-offload-router-port-capability cap thunk)
  (unless (hybrid-offload-router-port-capability? cap)
    (error "with-hybrid-offload-router-port-capability: expected HybridOffloadRouterPortCap." cap))
  (with-capability-slice 'substrate.hybrid-offload-port cap thunk))

(def (substrate-hybrid-make-offload-router
       (nl : :fixnum) (ne : :fixnum) (p0b : :integer) (p1b : :integer) (budget-b : :integer))
  ((.@ (active-hybrid-offload-router-port-capability) make-router) nl ne p0b p1b budget-b))

(def (substrate-residency-port-capability-sealed?) => :boolean
  (and (fx= (substrate-residency-port-slice-count) 5)
       (sparse-expert-residency-port-capability? %default-hermetic-sparse-expert-port)
       (dispatch-residency-port-capability? %default-hermetic-dispatch-residency-port)
       (slice-residency-port-capability? %default-hermetic-slice-residency-port)
       (memory-floor-governor-port-capability? %default-hermetic-memory-floor-port)
       (hybrid-offload-router-port-capability? %default-hermetic-hybrid-offload-port)
       #t))

(materialize-capability-slice! SparseExpertResidencyPortCap.)
(materialize-capability-slice! DispatchResidencyPortCap.)
(materialize-capability-slice! SliceResidencyPortCap.)
(materialize-capability-slice! MemoryFloorGovernorPortCap.)
(materialize-capability-slice! HybridOffloadRouterPortCap.)
(materialize-capability-slice! %default-hermetic-sparse-expert-port)
(materialize-capability-slice! %default-hermetic-dispatch-residency-port)
(materialize-capability-slice! %default-hermetic-slice-residency-port)
(materialize-capability-slice! %default-hermetic-memory-floor-port)
(materialize-capability-slice! %default-hermetic-hybrid-offload-port)
