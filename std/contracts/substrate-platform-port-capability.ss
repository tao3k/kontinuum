;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Substrate Platform, Catalog & Profile-Bundle Capability
;;; Ports + Composite 8-Slice Hermetic Substrate World Controller
;;; (`std/contracts/substrate-platform-port-capability.ss`).
;;;
;;; Re-exports `ExecutionPlatformPortCap.` and `PlatformCatalogPortCap.` from
;;; their dedicated Tier-1 SSOT modules, defines `ProfileBundlePortCap.`
;;; (`substrate.profile-bundle-port`), and provides the atomic 8-slice
;;; composite controller `with-hermetic-substrate-ports`.
;;;
;;; Proven in `TotalRuntimeSubstrateControllerDecouplingSafety.lean` (12 theorems)
;;; and `total_runtime_substrate_controller_decoupling_negative_mutants.qnt` (5/5 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Object)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss"
        "substrate-residency-port-capability.ss"
        "execution-platform-port-capability.ss"
        "platform-catalog-port-capability.ss")

(export
  ;; 6. Execution Platform Port (re-exported from Tier-1 SSOT)
  (import: "execution-platform-port-capability.ss")
  ;; 7. Platform Catalog Port (re-exported from Tier-1 SSOT)
  (import: "platform-catalog-port-capability.ss")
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
  substrate-ports-all-hermetic?
  substrate-port-slice-known?
  substrate-port-slice-count
  substrate-platform-port-capability-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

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

(def +empty-profile-bundle-state+ '#(0 0 0 0 0 0 0))

(def (make-hermetic-profile-bundle-port (id : :symbol := 'hermetic-profile-bundle-port))
  ;; Lock-free CAS-COW state: #(cur-dig cur-pol cur-gen prev-dig prev-pol prev-gen rollbacks)
  (let ((st-b (make-atomic-box +empty-profile-bundle-state+)))
    (make-profile-bundle-port-capability
      id
      (lambda () (atomic-box-set! st-b +empty-profile-bundle-state+ (memory-order release)) (void))
      (lambda (_kdt kr sram _pol pw r0 gen _wbt _plan _kd pol-dig bun-dig)
        (if (not (and (fixnum? kr) (fx> kr 0)
                      (fixnum? sram) (fx>= sram 0)
                      (fixnum? pw) (fx> pw 0)
                      (fixnum? r0) (or (fx= r0 0) (fx= r0 1))
                      (fixnum? gen) (fx> gen 0)))
          0
          (let lp ()
            (let* ((old (atomic-box-ref st-b (memory-order acquire)))
                   (nxt (vector bun-dig pol-dig gen
                                (vector-ref old 0) (vector-ref old 1) (vector-ref old 2)
                                (vector-ref old 6))))
              (if (eq? (atomic-box-compare-and-swap! st-b old nxt (memory-order acquire-release)) old) 1 (lp))))))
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

(def +substrate-port-slice-set+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) +substrate-port-slice-names+)
    ht))

(def (substrate-port-slice-known? sym) => :boolean
  (and (symbol? sym) (hash-ref +substrate-port-slice-set+ sym #f) #t))

(def (substrate-port-slice-count) => :fixnum
  (hash-length +substrate-port-slice-set+))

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
  (when (and se-cap (not (sparse-expert-residency-port-capability? se-cap)))
    (error "make-hermetic-substrate-ports: invalid sparse-expert-cap" se-cap))
  (when (and dr-cap (not (dispatch-residency-port-capability? dr-cap)))
    (error "make-hermetic-substrate-ports: invalid dispatch-cap" dr-cap))
  (when (and sr-cap (not (slice-residency-port-capability? sr-cap)))
    (error "make-hermetic-substrate-ports: invalid slice-cap" sr-cap))
  (when (and mf-cap (not (memory-floor-governor-port-capability? mf-cap)))
    (error "make-hermetic-substrate-ports: invalid memory-floor-cap" mf-cap))
  (when (and ho-cap (not (hybrid-offload-router-port-capability? ho-cap)))
    (error "make-hermetic-substrate-ports: invalid hybrid-offload-cap" ho-cap))
  (when (and ep-cap (not (execution-platform-port-capability? ep-cap)))
    (error "make-hermetic-substrate-ports: invalid exec-platform-cap" ep-cap))
  (when (and pc-cap (not (platform-catalog-port-capability? pc-cap)))
    (error "make-hermetic-substrate-ports: invalid catalog-cap" pc-cap))
  (when (and pb-cap (not (profile-bundle-port-capability? pb-cap)))
    (error "make-hermetic-substrate-ports: invalid profile-bundle-cap" pb-cap))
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

(def (%string-has-prefix? (s : :string) (pfx : :string)) => :boolean
  (let ((sn (string-length s))
        (pn (string-length pfx)))
    (if (fx< sn pn)
      #f
      (let lp ((i 0)) => :boolean
        (cond
          ((fx>= i pn) #t)
          ((char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
          (else #f))))))

(def (%hermetic-provider-id? pid) => :boolean
  (and (symbol? pid)
       (let ((s (symbol->string pid)))
         (or (%string-has-prefix? s "hermetic")
             (%string-has-prefix? s "default-hermetic")))))

(def (substrate-ports-audit-active-slices) => :list
  (map (lambda (slice)
         (let* ((cap (active-capability-slice slice))
                (pid (if cap (.@ cap provider-id) 'default-hermetic)))
           (list slice pid (%hermetic-provider-id? pid))))
       +substrate-port-slice-names+))

(def (substrate-ports-all-hermetic?) => :boolean
  (let lp ((xs +substrate-port-slice-names+)) => :boolean
    (if (null? xs)
      #t
      (let* ((cap (active-capability-slice (car xs)))
             (pid (if cap (.@ cap provider-id) 'default-hermetic)))
        (if (%hermetic-provider-id? pid) (lp (cdr xs)) #f)))))

(def (substrate-platform-port-capability-sealed?) => :boolean
  (and (fx= (substrate-port-slice-count) 8)
       (profile-bundle-port-capability? %default-hermetic-profile-bundle-port)
       (substrate-port-slice-known? 'substrate.profile-bundle-port)
       (substrate-port-slice-known? 'substrate.sparse-expert-port)))

(for-each materialize-capability-slice! (list ProfileBundlePortCap. HermeticSubstratePortsCap. %default-hermetic-profile-bundle-port))
