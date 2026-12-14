;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Substrate Platform, Catalog & Profile-Bundle Capability
;;; Ports + Composite 8-Slice Hermetic Substrate World Controller
;;; (`std/contracts/substrate-platform-port-capability.ss`).
;;;
;;; Decouples `server/` from direct imports of
;;; `runtime/substrate-bridge/{execution-residency-platforms,platform-catalog,
;;; profile-bundle}` via 3 orthogonal wait-free CLOS-MOP capability slices:
;;;   (5) `substrate.execution-platform-port` (`ExecutionPlatformPortCap.`)
;;;   (6) `substrate.platform-catalog-port`   (`PlatformCatalogPortCap.`)
;;;   (7) `substrate.profile-bundle-port`     (`ProfileBundlePortCap.`)
;;; and provides the atomic 8-slice composite controller
;;; `with-hermetic-substrate-ports` that binds and LIFO-unwinds all 8 Tier-1
;;; substrate-control ports in one operation.
;;;
;;; Proven in `TotalSubstrateBoundaryDecouplingSafety.lean` (12 theorems) and
;;; `total_substrate_boundary_decoupling_negative_mutants.qnt` (5/5 NEG-CAUGHT).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Object)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss"
        "substrate-residency-port-capability.ss")

(export
  ;; 6. Execution Platform Port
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
  ;; 7. Platform Catalog Port
  PlatformCatalogPortContract
  PlatformCatalogPortCap.
  make-platform-catalog-port-capability
  make-hermetic-platform-catalog-port
  platform-catalog-port-capability?
  register-platform-catalog-port-capability!
  unregister-platform-catalog-port-capability!
  active-platform-catalog-port-capability
  with-platform-catalog-port-capability
  substrate-probe-model-format-kind
  substrate-resolve-linear-det-flag
  ;; 8. Profile Bundle Port
  ProfileBundlePortContract
  ProfileBundlePortCap.
  make-profile-bundle-port-capability
  make-hermetic-profile-bundle-port
  profile-bundle-port-capability?
  register-profile-bundle-port-capability!
  unregister-profile-bundle-port-capability!
  active-profile-bundle-port-capability
  with-profile-bundle-port-capability
  substrate-profile-bundle-reset!
  substrate-profile-bundle-install-atomic-u32!
  substrate-profile-bundle-active-digest
  substrate-profile-bundle-active-policy-digest
  substrate-profile-bundle-active-generation
  substrate-profile-bundle-rollback!
  substrate-profile-bundle-rollback-count
  ;; Composite 8-Slice Hermetic Substrate Ports World
  +substrate-port-slice-names+
  HermeticSubstratePortsContract
  HermeticSubstratePortsCap.
  make-hermetic-substrate-ports
  hermetic-substrate-ports?
  with-hermetic-substrate-ports
  substrate-ports-audit-active-slices
  substrate-ports-all-hermetic?)

(declare (block) (standard-bindings) (extended-bindings))

;;; =========================================================================
;;; 6. Execution Platform Port (`substrate.execution-platform-port`)
;;; =========================================================================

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
                  (.o platform-id: "hermetic-virtual-platform"
                      backend-name: "hermetic"
                      unified-memory?: #t))))
    (make-execution-platform-port-capability id (lambda () plat))))

(def %default-hermetic-execution-platform-port
  (make-hermetic-execution-platform-port 'default-hermetic-execution-platform-port))

(def (execution-platform-port-capability? x) => :boolean
  (capability-slice-instance? x ExecutionPlatformPortCap.))
(def (register-execution-platform-port-capability! cap)
  (unless (execution-platform-port-capability? cap)
    (error "register-execution-platform-port-capability!: expected ExecutionPlatformPortCap." cap))
  (register-capability-slice! 'substrate.execution-platform-port cap))
(def (unregister-execution-platform-port-capability!)
  (unregister-capability-slice! 'substrate.execution-platform-port))
(def (active-execution-platform-port-capability)
  (or (active-capability-slice 'substrate.execution-platform-port) %default-hermetic-execution-platform-port))
(def (with-execution-platform-port-capability cap thunk)
  (unless (execution-platform-port-capability? cap)
    (error "with-execution-platform-port-capability: expected ExecutionPlatformPortCap." cap))
  (with-capability-slice 'substrate.execution-platform-port cap thunk))

(def (substrate-active-execution-platform)
  ((.@ (active-execution-platform-port-capability) active-platform)))

;;; =========================================================================
;;; 7. Platform Catalog Port (`substrate.platform-catalog-port`)
;;; =========================================================================

(define-type PlatformCatalogPortContract
  (.mix (Record probe-model-format-kind: [ProcedureType]
                resolve-linear-det-flag: [ProcedureType])
        CapabilitySliceContract))

(.def (PlatformCatalogPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-platform-catalog-port-capability
  slice-name:   'substrate.platform-catalog-port
  .contract:    PlatformCatalogPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype PlatformCatalogPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-platform-catalog-port hermetic-substrate-decoupling))))

(def (make-platform-catalog-port-capability (id : :symbol) %probe-fmt %resolve-det)
  (let ((cap (.mix (.o provider-id:             id
                       registered?:             #t
                       probe-model-format-kind: %probe-fmt
                       resolve-linear-det-flag: %resolve-det)
                   PlatformCatalogPortCap.)))
    (.call cap .validate!)
    cap))

(def (make-hermetic-platform-catalog-port
       (id : :symbol := 'hermetic-platform-catalog-port)
       (format-kind : :fixnum := 0)
       (det-flag : :fixnum := 0))
  (make-platform-catalog-port-capability
    id
    (lambda (_path) format-kind)
    (lambda (_backend _mode _dtype) det-flag)))

(def %default-hermetic-platform-catalog-port
  (make-hermetic-platform-catalog-port 'default-hermetic-platform-catalog-port))

(def (platform-catalog-port-capability? x) => :boolean
  (capability-slice-instance? x PlatformCatalogPortCap.))
(def (register-platform-catalog-port-capability! cap)
  (unless (platform-catalog-port-capability? cap)
    (error "register-platform-catalog-port-capability!: expected PlatformCatalogPortCap." cap))
  (register-capability-slice! 'substrate.platform-catalog-port cap))
(def (unregister-platform-catalog-port-capability!)
  (unregister-capability-slice! 'substrate.platform-catalog-port))
(def (active-platform-catalog-port-capability)
  (or (active-capability-slice 'substrate.platform-catalog-port) %default-hermetic-platform-catalog-port))
(def (with-platform-catalog-port-capability cap thunk)
  (unless (platform-catalog-port-capability? cap)
    (error "with-platform-catalog-port-capability: expected PlatformCatalogPortCap." cap))
  (with-capability-slice 'substrate.platform-catalog-port cap thunk))

(def (substrate-probe-model-format-kind (path : :string)) => :fixnum
  (let ((r ((.@ (active-platform-catalog-port-capability) probe-model-format-kind) path)))
    (if (fixnum? r) (:- r :fixnum) 0)))
(def (substrate-resolve-linear-det-flag (backend-name : :string) (mode-str : :string) (weight-dtype : :fixnum)) => :fixnum
  (let ((r ((.@ (active-platform-catalog-port-capability) resolve-linear-det-flag) backend-name mode-str weight-dtype)))
    (if (fixnum? r) (:- r :fixnum) 0)))

;;; =========================================================================
;;; 8. Profile Bundle Port (`substrate.profile-bundle-port`)
;;; =========================================================================

(define-type ProfileBundlePortContract
  (.mix (Record reset!:               [ProcedureType]
                install-atomic-u32!:  [ProcedureType]
                active-digest:        [ProcedureType]
                active-policy-digest: [ProcedureType]
                active-generation:    [ProcedureType]
                rollback!:            [ProcedureType]
                rollback-count:       [ProcedureType])
        CapabilitySliceContract))

(.def (ProfileBundlePortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-profile-bundle-port-capability
  slice-name:   'substrate.profile-bundle-port
  .contract:    ProfileBundlePortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ProfileBundlePortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-profile-bundle-port hermetic-substrate-decoupling))))

(def (make-profile-bundle-port-capability
       (id : :symbol) %reset! %install! %digest %pol-digest %gen %rollback! %rb-count)
  (let ((cap (.mix (.o provider-id:          id
                       registered?:          #t
                       reset!:               %reset!
                       install-atomic-u32!:  %install!
                       active-digest:        %digest
                       active-policy-digest: %pol-digest
                       active-generation:    %gen
                       rollback!:            %rollback!
                       rollback-count:       %rb-count)
                   ProfileBundlePortCap.)))
    (.call cap .validate!)
    cap))

(def (make-hermetic-profile-bundle-port (id : :symbol := 'hermetic-profile-bundle-port))
  ;; Lock-free CAS-COW state: #(cur-dig cur-pol cur-gen prev-dig prev-pol prev-gen rollbacks)
  (let ((st-b (make-atomic-box (vector 0 0 0 0 0 0 0))))
    (make-profile-bundle-port-capability
      id
      (lambda () (atomic-box-set! st-b (vector 0 0 0 0 0 0 0) (memory-order release)) (void))
      (lambda (_kdt _kr _sram _pol _pw _r0 gen _wbt _plan _kd pol-dig bun-dig)
        (let lp ()
          (let* ((old (atomic-box-ref st-b (memory-order acquire)))
                 (nxt (vector bun-dig pol-dig gen
                              (vector-ref old 0) (vector-ref old 1) (vector-ref old 2)
                              (vector-ref old 6))))
            (if (eq? (atomic-box-compare-and-swap! st-b old nxt (memory-order acquire-release)) old) 1 (lp)))))
      (lambda () (vector-ref (atomic-box-ref st-b (memory-order acquire)) 0))
      (lambda () (vector-ref (atomic-box-ref st-b (memory-order acquire)) 1))
      (lambda () (vector-ref (atomic-box-ref st-b (memory-order acquire)) 2))
      (lambda ()
        (let lp ()
          (let* ((old (atomic-box-ref st-b (memory-order acquire)))
                 (pgen (vector-ref old 5)))
            (if (fx<= pgen 0)
              0
              (let ((nxt (vector (vector-ref old 3) (vector-ref old 4) pgen
                                 0 0 0 (fx+ (vector-ref old 6) 1))))
                (if (eq? (atomic-box-compare-and-swap! st-b old nxt (memory-order acquire-release)) old) 1 (lp)))))))
      (lambda () (vector-ref (atomic-box-ref st-b (memory-order acquire)) 6)))))

(def %default-hermetic-profile-bundle-port
  (make-hermetic-profile-bundle-port 'default-hermetic-profile-bundle-port))

(def (profile-bundle-port-capability? x) => :boolean
  (capability-slice-instance? x ProfileBundlePortCap.))
(def (register-profile-bundle-port-capability! cap)
  (unless (profile-bundle-port-capability? cap)
    (error "register-profile-bundle-port-capability!: expected ProfileBundlePortCap." cap))
  (register-capability-slice! 'substrate.profile-bundle-port cap))
(def (unregister-profile-bundle-port-capability!)
  (unregister-capability-slice! 'substrate.profile-bundle-port))
(def (active-profile-bundle-port-capability)
  (or (active-capability-slice 'substrate.profile-bundle-port) %default-hermetic-profile-bundle-port))
(def (with-profile-bundle-port-capability cap thunk)
  (unless (profile-bundle-port-capability? cap)
    (error "with-profile-bundle-port-capability: expected ProfileBundlePortCap." cap))
  (with-capability-slice 'substrate.profile-bundle-port cap thunk))

(def (substrate-profile-bundle-reset!)
  ((.@ (active-profile-bundle-port-capability) reset!)))
(def (substrate-profile-bundle-install-atomic-u32!
       kdt-u32 (kdt-rule-count : :fixnum) (max-sram-bytes : :fixnum)
       pol-u32 (pol-word-count : :fixnum) (require-0ulp : :fixnum)
       (generation : :fixnum) wbt-digest plan-digest kdt-digest pol-digest bun-digest)
  ((.@ (active-profile-bundle-port-capability) install-atomic-u32!)
   kdt-u32 kdt-rule-count max-sram-bytes pol-u32 pol-word-count require-0ulp
   generation wbt-digest plan-digest kdt-digest pol-digest bun-digest))
(def (substrate-profile-bundle-active-digest)
  ((.@ (active-profile-bundle-port-capability) active-digest)))
(def (substrate-profile-bundle-active-policy-digest)
  ((.@ (active-profile-bundle-port-capability) active-policy-digest)))
(def (substrate-profile-bundle-active-generation)
  ((.@ (active-profile-bundle-port-capability) active-generation)))
(def (substrate-profile-bundle-rollback!)
  ((.@ (active-profile-bundle-port-capability) rollback!)))
(def (substrate-profile-bundle-rollback-count)
  ((.@ (active-profile-bundle-port-capability) rollback-count)))

;;; =========================================================================
;;; 9. Composite 8-Slice Hermetic Substrate Ports World
;;; =========================================================================

(def +substrate-port-slice-names+
  '(substrate.sparse-expert-port
    substrate.dispatch-residency-port
    substrate.slice-residency-port
    substrate.memory-floor-port
    substrate.hybrid-offload-port
    substrate.execution-platform-port
    substrate.platform-catalog-port
    substrate.profile-bundle-port))

(define-type HermeticSubstratePortsContract
  (.mix (Record sparse-expert-cap:      [Object]
                dispatch-residency-cap: [Object]
                slice-residency-cap:    [Object]
                memory-floor-cap:       [Object]
                hybrid-offload-cap:     [Object]
                execution-platform-cap: [Object]
                platform-catalog-cap:   [Object]
                profile-bundle-cap:     [Object])
        CapabilitySliceContract))

(.def (HermeticSubstratePortsCap. self [CapabilitySliceBase.])
  feature-name: 'hermetic-substrate-ports-world-capability
  slice-name:   'substrate.hermetic-ports-world
  .contract:    HermeticSubstratePortsContract)

(def (make-hermetic-substrate-ports
       id:                 (id : :symbol := 'hermetic-substrate-ports)
       sparse-expert-cap:  (se-cap #f)
       dispatch-cap:       (dr-cap #f)
       slice-cap:          (sr-cap #f)
       memory-floor-cap:   (mf-cap #f)
       hybrid-offload-cap: (ho-cap #f)
       exec-platform-cap:  (ep-cap #f)
       catalog-cap:        (pc-cap #f)
       profile-bundle-cap: (pb-cap #f))
  (let* ((se (or se-cap (make-hermetic-sparse-expert-residency-port)))
         (dr (or dr-cap (make-hermetic-dispatch-residency-port)))
         (sr (or sr-cap (make-hermetic-slice-residency-port)))
         (mf (or mf-cap (make-hermetic-memory-floor-governor-port)))
         (ho (or ho-cap (make-hermetic-hybrid-offload-router-port)))
         (ep (or ep-cap (make-hermetic-execution-platform-port)))
         (pc (or pc-cap (make-hermetic-platform-catalog-port)))
         (pb (or pb-cap (make-hermetic-profile-bundle-port)))
         (w  (.mix (.o provider-id:            id
                       registered?:            #t
                       sparse-expert-cap:      se
                       dispatch-residency-cap: dr
                       slice-residency-cap:    sr
                       memory-floor-cap:       mf
                       hybrid-offload-cap:     ho
                       execution-platform-cap: ep
                       platform-catalog-cap:   pc
                       profile-bundle-cap:     pb)
                   HermeticSubstratePortsCap.)))
    (.call w .validate!)
    w))

(def (hermetic-substrate-ports? x) => :boolean
  (capability-slice-instance? x HermeticSubstratePortsCap.))

(def (with-hermetic-substrate-ports world thunk)
  (unless (hermetic-substrate-ports? world)
    (error "with-hermetic-substrate-ports: expected HermeticSubstratePortsCap." world))
  (with-sparse-expert-residency-port-capability (.@ world sparse-expert-cap)
    (lambda ()
      (with-dispatch-residency-port-capability (.@ world dispatch-residency-cap)
        (lambda ()
          (with-slice-residency-port-capability (.@ world slice-residency-cap)
            (lambda ()
              (with-memory-floor-governor-port-capability (.@ world memory-floor-cap)
                (lambda ()
                  (with-hybrid-offload-router-port-capability (.@ world hybrid-offload-cap)
                    (lambda ()
                      (with-execution-platform-port-capability (.@ world execution-platform-cap)
                        (lambda ()
                          (with-platform-catalog-port-capability (.@ world platform-catalog-cap)
                            (lambda ()
                              (with-profile-bundle-port-capability (.@ world profile-bundle-cap)
                                thunk))))))))))))))))

(def (%hermetic-provider-id? pid) => :boolean
  (and (symbol? pid)
       (let ((s (symbol->string pid)))
         (or (and (fx>= (string-length s) 8) (string=? (substring s 0 8) "hermetic"))
             (and (fx>= (string-length s) 16) (string=? (substring s 0 16) "default-hermetic"))))))

(def (substrate-ports-audit-active-slices) => :list
  (map (lambda (slice)
         (let* ((cap (active-capability-slice slice))
                (pid (if cap (.@ cap provider-id) 'default-hermetic)))
           (list slice pid (%hermetic-provider-id? pid))))
       +substrate-port-slice-names+))

(def (substrate-ports-all-hermetic?) => :boolean
  (if (let lp ((xs (substrate-ports-audit-active-slices)))
        (cond
          ((null? xs) #t)
          ((caddr (car xs)) (lp (cdr xs)))
          (else #f)))
    #t
    #f))
