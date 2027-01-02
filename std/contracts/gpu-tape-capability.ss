;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Blind GPU Crucible Capability & Scoped RAII Buffer
;;; Tracker (`std/contracts/gpu-tape-capability.ss`).
;;;
;;; Built natively on `:tao3k/kontinuum/std/contracts/capability-mop`:
;;;   - `GpuCrucibleCap.` inherits `CapabilitySliceBase.` (`ContractProtocolMixin.`)
;;;     with checked `:clan/poo/type` `Record` `ProcedureType` contract via CLOS
;;;     `contract-and` (`Lean 4 Theorems 53, 54 & 65`).
;;;   - `UnregisteredGpuCrucibleCap.` specializes CLOS multi-dispatch
;;;     `(capability-invoke (cap (prototype UnregisteredGpuCrucibleCap.)) (op (eql ...)) args)`
;;;     directly to return exact fail-closed numeric sentinel codes (`0`, `-2`, `-1`).
;;;   - `with-gpu-cap-buf-scope` guarantees zero device buffer leaks on both
;;;     normal completion and exception unwind.
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype eql)
        "types.ss"
        "capability-mop.ss")

(export
  GpuCrucibleContract
  GpuCrucibleCap.
  UnregisteredGpuCrucibleCap.
  make-gpu-crucible-capability
  gpu-crucible-capability?
  gpu-crucible-capability-id
  (struct-out gpu-cap-buf-scope)
  register-gpu-crucible-capability!
  unregister-gpu-crucible-capability!
  active-gpu-crucible-capability
  with-gpu-crucible-capability
  current-gpu-cap-buf-scope
  make-gpu-cap-buf-scope
  gpu-cap-scope-track!
  gpu-cap-scope-live-count
  gpu-cap-scope-free-all!
  with-gpu-cap-buf-scope
  gpu-cap-is-healthy
  gpu-cap-healthy?
  gpu-cap-compile-pso!
  gpu-cap-buf-alloc!
  gpu-cap-buf-free!
  gpu-cap-buf-xfer!
  gpu-cap-cb-dispatch-batch!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Typed POO Record Contract, Prototype & CLOS Multi-Dispatch Sentinels ─

(define-type GpuCrucibleContract
  (.mix (Record is-healthy:     [ProcedureType]
                compile-pso!:   [ProcedureType]
                buf-alloc!:     [ProcedureType]
                buf-free!:      [ProcedureType]
                buf-xfer!:      [ProcedureType]
                dispatch-batch!: [ProcedureType])
        CapabilitySliceContract))

(.def (GpuCrucibleCap. self [CapabilitySliceBase.])
  feature-name: 'gpu-crucible-capability
  slice-name:   'gpu.crucible
  .contract:    GpuCrucibleContract)

(.def (UnregisteredGpuCrucibleCap. self [UnregisteredCapabilitySlice.])
  slice-name: 'gpu.crucible)

;; Authentic CLOS-MOP 2-arg multi-dispatch: exact fail-closed sentinel codes
;; when no runtime GPU crucible provider is registered (Lean 4 Theorem 53).
(without-observation
  (lambda ()
    (.defmethod (capability-invoke (cap (prototype UnregisteredGpuCrucibleCap.)) (op (eql 'is-healthy)) _args) 0)
    (.defmethod (capability-invoke (cap (prototype UnregisteredGpuCrucibleCap.)) (op (eql 'compile-pso!)) _args) -2)
    (.defmethod (capability-invoke (cap (prototype UnregisteredGpuCrucibleCap.)) (op (eql 'buf-alloc!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredGpuCrucibleCap.)) (op (eql 'buf-free!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredGpuCrucibleCap.)) (op (eql 'buf-xfer!)) _args) -1)
    (.defmethod (capability-invoke (cap (prototype UnregisteredGpuCrucibleCap.)) (op (eql 'dispatch-batch!)) _args) 0)))

(def (make-gpu-crucible-capability
       (id : :symbol) %is-healthy %compile-pso! %buf-alloc! %buf-free! %buf-xfer! %dispatch-batch!)
  (when (or (fx= (string-length (symbol->string id)) 0)
            (eq? id 'unregistered))
    (error "make-gpu-crucible-capability: invalid provider id" id))
  (unless (and (procedure? %is-healthy)
               (procedure? %compile-pso!)
               (procedure? %buf-alloc!)
               (procedure? %buf-free!)
               (procedure? %buf-xfer!)
               (procedure? %dispatch-batch!))
    (error "make-gpu-crucible-capability: all 6 capability handlers must be procedures" id))
  (.mix (.o provider-id:     id
            registered?:     #t
            is-healthy:      %is-healthy
            compile-pso!:    %compile-pso!
            buf-alloc!:      %buf-alloc!
            buf-free!:       %buf-free!
            buf-xfer!:       %buf-xfer!
            dispatch-batch!: %dispatch-batch!)
        GpuCrucibleCap.))

(def (gpu-crucible-capability? x) => :boolean
  (capability-slice-instance? x GpuCrucibleCap.))

(def (gpu-crucible-capability-id cap) => :symbol
  (let ((id (.@ cap provider-id)))
    (if (symbol? id) id 'unregistered)))

(def (register-gpu-crucible-capability! cap)
  (register-capability-slice! 'gpu.crucible cap))
(def (unregister-gpu-crucible-capability!)
  (unregister-capability-slice! 'gpu.crucible))
(def (active-gpu-crucible-capability)
  (active-capability-slice 'gpu.crucible))
(def (with-gpu-crucible-capability cap thunk)
  (with-capability-slice 'gpu.crucible cap thunk))

;; ── 2. Scoped LIFO RAII Buffer Tracker (Lean 4 Theorem 54) ─────────────────

(defstruct gpu-cap-buf-scope
  ((ids-box : :t))
  transparent: #t
  final: #t)

(def current-gpu-cap-buf-scope (make-parameter #f))

(def (new-gpu-cap-buf-scope) => gpu-cap-buf-scope
  (make-gpu-cap-buf-scope (make-atomic-box '())))

(def (gpu-cap-scope-track! (scope : gpu-cap-buf-scope) (buf-id : :fixnum)) => :fixnum
  (when (fx>= buf-id 0)
    (let ((bx (gpu-cap-buf-scope-ids-box scope)))
      (let lp ()
        (let ((old (atomic-box-ref bx (memory-order acquire))))
          (unless (and (list? old) (memv buf-id old))
            (unless (eq? (atomic-box-compare-and-swap! bx old (cons buf-id old) (memory-order acquire-release)) old)
              (lp)))))))
  buf-id)

(def (gpu-cap-scope-live-count (scope : gpu-cap-buf-scope)) => :fixnum
  (let ((ids (atomic-box-ref (gpu-cap-buf-scope-ids-box scope) (memory-order acquire))))
    (if (list? ids) (length ids) 0)))

(def (gpu-cap-buf-free! (buf-id : :fixnum)) => :fixnum
  (if (fx>= buf-id 0)
    (let ((r (invoke-capability-slice/fallback 'gpu.crucible UnregisteredGpuCrucibleCap. 'buf-free! buf-id)))
      (if (fixnum? r) r -1))
    -1))

(def (gpu-cap-scope-free-all! (scope : gpu-cap-buf-scope)) => :fixnum
  (let ((ids (atomic-box-swap! (gpu-cap-buf-scope-ids-box scope) '() (memory-order acquire-release))))
    (let lp ((xs (if (list? ids) ids '())) (freed 0))
      (if (null? xs)
        freed
        (let ((rc (gpu-cap-buf-free! (car xs))))
          (lp (cdr xs) (if (fx= rc 0) (fx+ freed 1) freed)))))))

(def (with-gpu-cap-buf-scope thunk)
  (unless (procedure? thunk)
    (error "with-gpu-cap-buf-scope: thunk must be a procedure" thunk))
  (let ((scope (new-gpu-cap-buf-scope)))
    (unwind-protect
      (parameterize ((current-gpu-cap-buf-scope scope))
        (thunk))
      (gpu-cap-scope-free-all! scope))))

;; ── 3. CLOS-MOP Blind GPU Operations ───────────────────────────────────────

(def (gpu-cap-is-healthy) => :fixnum
  (let ((r (invoke-capability-slice/fallback 'gpu.crucible UnregisteredGpuCrucibleCap. 'is-healthy)))
    (if (and (fixnum? r) (fx= r 1)) 1 0)))

(def (gpu-cap-healthy?) => :boolean
  (fx= (gpu-cap-is-healthy) 1))

(def (gpu-cap-compile-pso! (msl-src : :string) (fn-name : :string)) => :fixnum
  (if (or (fx= (string-length msl-src) 0)
          (fx= (string-length fn-name) 0))
    -2
    (let ((r (invoke-capability-slice/fallback 'gpu.crucible UnregisteredGpuCrucibleCap. 'compile-pso! msl-src fn-name)))
      (if (fixnum? r) r -2))))

(def (gpu-cap-buf-alloc! (byte-len : :integer)) => :fixnum
  (if (> byte-len 0)
    (let ((bid (invoke-capability-slice/fallback 'gpu.crucible UnregisteredGpuCrucibleCap. 'buf-alloc! byte-len)))
      (if (fixnum? bid)
        (begin
          (when (fx>= bid 0)
            (let ((sc (current-gpu-cap-buf-scope)))
              (when (gpu-cap-buf-scope? sc)
                (gpu-cap-scope-track! sc bid))))
          bid)
        -1))
    -1))

(def (gpu-cap-buf-xfer! (buf-id : :fixnum) (byte-off : :integer) vec (byte-len : :integer) (is-write : :fixnum)) => :fixnum
  (if (or (fx< buf-id 0)
          (< byte-off 0)
          (<= byte-len 0)
          (not (or (fx= is-write 0) (fx= is-write 1))))
    -1
    (let ((r (invoke-capability-slice/fallback 'gpu.crucible UnregisteredGpuCrucibleCap. 'buf-xfer!
                                               buf-id byte-off vec byte-len is-write)))
      (if (fixnum? r) r -1))))

(def (gpu-cap-cb-dispatch-batch! (ops-u32 : :u32vector) (n-ops : :fixnum) (iters : :fixnum)) => :integer
  (if (or (fx<= n-ops 0)
          (fx<= iters 0)
          (fx< (u32vector-length ops-u32) (fx* n-ops 32)))
    0
    (let ((r (invoke-capability-slice/fallback 'gpu.crucible UnregisteredGpuCrucibleCap. 'dispatch-batch!
                                               ops-u32 n-ops iters)))
      (if (integer? r) r 0))))

(for-each materialize-capability-slice! (list GpuCrucibleCap. UnregisteredGpuCrucibleCap.))
