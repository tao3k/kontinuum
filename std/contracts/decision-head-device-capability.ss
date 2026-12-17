;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Decision-Head Runtime Capability Slices
;;; (`std/contracts/decision-head-device-capability.ss`).
;;;
;;; Closes the final two upward imports in `reasoning/decision-head/` strictly
;;; below `{runtime, server}` (`REASONING_IMPORTS_RUNTIME=0`) via two orthogonal
;;; `:clan/poo/mop` capability slices docked downward by `runtime/decode/`:
;;;   1. `DecisionHeadGdnPoolCap.` (`decision-head.gdn-pool`, 6-procedure contract)
;;;      docked by `runtime/wavefront/gdn-lineage-pool.ss`.
;;;   2. `DecisionHeadDeviceProgramCap.` (`decision-head.device-program`,
;;;      7-procedure contract) docked by `runtime/wavefront/device-program.ss`.
;;;      - `dh-gpu-program?` fails closed to `#f` when unregistered, preserving
;;;        zero-runtime portable CPU mounts.
;;;      - All imperative device/pool calls fail closed when unregistered.
;;;
;;; Proven in `DecisionHeadClosureAndDiMopSafety.lean` (Theorems 1–3) and
;;; `decision_head_closure_and_di_mop_negative_mutants.qnt` (6/6 NEG-CAUGHT).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .call .mix .slot? force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  ;; Slice 1: GDN Lineage Pool Capability
  DecisionHeadGdnPoolContract
  DecisionHeadGdnPoolCap.
  make-decision-head-gdn-pool-capability
  decision-head-gdn-pool-capability?
  register-decision-head-gdn-pool-capability!
  unregister-decision-head-gdn-pool-capability!
  active-decision-head-gdn-pool-capability
  with-decision-head-gdn-pool-capability
  dh-gdn-pool-release-slot!
  dh-gdn-pool-slot-info
  dh-gdn-pool-soft-slot-limit
  dh-gdn-pool-restore-slot-async!
  dh-gdn-pool-drain-tickets!
  dh-gdn-pool-alloc-and-snapshot-async!
  ;; Slice 2: Blind Device-Program Capability
  DecisionHeadDeviceProgramContract
  DecisionHeadDeviceProgramCap.
  make-decision-head-device-program-capability
  decision-head-device-program-capability?
  register-decision-head-device-program-capability!
  unregister-decision-head-device-program-capability!
  active-decision-head-device-program-capability
  with-decision-head-device-program-capability
  dh-gpu-program?
  dh-gpu-prog-compile-pso!
  dh-gpu-prog-alloc-raw-buf!
  dh-gpu-prog-write-f32!
  dh-gpu-prog-submit-tape!
  dh-gpu-prog-wait-ticket!
  dh-gpu-prog-read-f32!
  ;; Introspection & Seal Guards
  +dh-gdn-pool-slice+
  +dh-device-program-slice+
  decision-head-gdn-pool-op-known?
  decision-head-gdn-pool-op-arity
  decision-head-device-program-op-known?
  decision-head-device-program-op-arity
  decision-head-device-capabilities-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def +dh-gdn-pool-slice+      'decision-head.gdn-pool)
(def +dh-device-program-slice+ 'decision-head.device-program)

;; Load-time immutable O(1) eq? LUTs mapping capability op symbols -> expected arity.
(def +dh-gdn-pool-op-arity-lut+
  (let ((ht (make-hash-table-eq size: 16)))
    (hash-put! ht 'release-slot!             2)
    (hash-put! ht 'slot-info                 2)
    (hash-put! ht 'soft-slot-limit           1)
    (hash-put! ht 'restore-slot-async!       3)
    (hash-put! ht 'drain-tickets!            1)
    (hash-put! ht 'alloc-and-snapshot-async! 4)
    ht))

(def +dh-device-program-op-arity-lut+
  (let ((ht (make-hash-table-eq size: 16)))
    (hash-put! ht 'gpu-program?   1)
    (hash-put! ht 'compile-pso!   3)
    (hash-put! ht 'alloc-raw-buf! 3)
    (hash-put! ht 'write-f32!     5)
    (hash-put! ht 'submit-tape!   4)
    (hash-put! ht 'wait-ticket!   2)
    (hash-put! ht 'read-f32!      5)
    ht))

(def (decision-head-gdn-pool-op-known? op) => :boolean
  (and (symbol? op) (hash-key? +dh-gdn-pool-op-arity-lut+ op)))

(def (decision-head-gdn-pool-op-arity op)
  (and (symbol? op) (hash-get +dh-gdn-pool-op-arity-lut+ op)))

(def (decision-head-device-program-op-known? op) => :boolean
  (and (symbol? op) (hash-key? +dh-device-program-op-arity-lut+ op)))

(def (decision-head-device-program-op-arity op)
  (and (symbol? op) (hash-get +dh-device-program-op-arity-lut+ op)))

(def (%dh-nonempty-symbol? sym) => :boolean
  (and (symbol? sym) (fx> (string-length (symbol->string sym)) 0)))

;; ============================================================================
;; 1. DecisionHeadGdnPoolCap. (`decision-head.gdn-pool`)
;; ============================================================================

(define-type DecisionHeadGdnPoolContract
  (.mix (Record release-slot!:            [ProcedureType]
                slot-info:                [ProcedureType]
                soft-slot-limit:          [ProcedureType]
                restore-slot-async!:      [ProcedureType]
                drain-tickets!:           [ProcedureType]
                alloc-and-snapshot-async!:[ProcedureType])
        CapabilitySliceContract))

(.def (DecisionHeadGdnPoolCap. self [CapabilitySliceBase.])
  feature-name: 'decision-head-gdn-pool-capability
  slice-name:   'decision-head.gdn-pool
  .contract:    DecisionHeadGdnPoolContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype DecisionHeadGdnPoolCap.)))
      (qualifier policy-append)
      '(clos-mop-decision-head-gdn-pool
        fail-closed-unregistered-guard
        wait-free-capability-registry))))

(def (make-decision-head-gdn-pool-capability
       (id : :symbol)
       %release-slot! %slot-info %soft-slot-limit
       %restore-slot-async! %drain-tickets! %alloc-and-snapshot-async!)
  (unless (%dh-nonempty-symbol? id)
    (error "make-decision-head-gdn-pool-capability: expected non-empty symbol id" id))
  (let ((cap (.mix (.o provider-id:              id
                       registered?:              #t
                       release-slot!:            %release-slot!
                       slot-info:                %slot-info
                       soft-slot-limit:          %soft-slot-limit
                       restore-slot-async!:      %restore-slot-async!
                       drain-tickets!:           %drain-tickets!
                       alloc-and-snapshot-async!: %alloc-and-snapshot-async!)
                   DecisionHeadGdnPoolCap.)))
    (.call cap .validate!)
    (force-object cap)
    cap))

(def (decision-head-gdn-pool-capability? x) => :boolean
  (capability-slice-instance? x DecisionHeadGdnPoolCap.))

(def (register-decision-head-gdn-pool-capability! cap)
  (unless (decision-head-gdn-pool-capability? cap)
    (error "register-decision-head-gdn-pool-capability!: expected DecisionHeadGdnPoolCap." cap))
  (register-capability-slice! +dh-gdn-pool-slice+ cap))

(def (unregister-decision-head-gdn-pool-capability!)
  (unregister-capability-slice! +dh-gdn-pool-slice+))

(def (active-decision-head-gdn-pool-capability)
  (active-capability-slice +dh-gdn-pool-slice+))

(def (with-decision-head-gdn-pool-capability cap thunk)
  (unless (decision-head-gdn-pool-capability? cap)
    (error "with-decision-head-gdn-pool-capability: expected DecisionHeadGdnPoolCap." cap))
  (unless (procedure? thunk)
    (error "with-decision-head-gdn-pool-capability: expected procedure thunk" thunk))
  (with-capability-slice +dh-gdn-pool-slice+ cap thunk))

(def (dh-gdn-pool-release-slot! pool sid)
  (invoke-capability-slice +dh-gdn-pool-slice+ 'release-slot! pool sid))

(def (dh-gdn-pool-slot-info pool sid)
  (invoke-capability-slice +dh-gdn-pool-slice+ 'slot-info pool sid))

(def (dh-gdn-pool-soft-slot-limit pool)
  (invoke-capability-slice +dh-gdn-pool-slice+ 'soft-slot-limit pool))

(def (dh-gdn-pool-restore-slot-async! pool sid unified-floor)
  (invoke-capability-slice +dh-gdn-pool-slice+ 'restore-slot-async! pool sid unified-floor))

(def (dh-gdn-pool-drain-tickets! pool)
  (invoke-capability-slice +dh-gdn-pool-slice+ 'drain-tickets! pool))

(def (dh-gdn-pool-alloc-and-snapshot-async! pool parent-id next-tok pos)
  (unless (and (fixnum? pos) (fx>= pos 0))
    (error "dh-gdn-pool-alloc-and-snapshot-async!: expected non-negative fixnum pos" pos))
  (invoke-capability-slice +dh-gdn-pool-slice+ 'alloc-and-snapshot-async!
                           pool parent-id next-tok pos))

;; ============================================================================
;; 2. DecisionHeadDeviceProgramCap. (`decision-head.device-program`)
;; ============================================================================

(define-type DecisionHeadDeviceProgramContract
  (.mix (Record gpu-program?:   [ProcedureType]
                compile-pso!:   [ProcedureType]
                alloc-raw-buf!: [ProcedureType]
                write-f32!:     [ProcedureType]
                submit-tape!:   [ProcedureType]
                wait-ticket!:   [ProcedureType]
                read-f32!:      [ProcedureType])
        CapabilitySliceContract))

(.def (DecisionHeadDeviceProgramCap. self [CapabilitySliceBase.])
  feature-name: 'decision-head-device-program-capability
  slice-name:   'decision-head.device-program
  .contract:    DecisionHeadDeviceProgramContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype DecisionHeadDeviceProgramCap.)))
      (qualifier policy-append)
      '(clos-mop-decision-head-device-program
        fail-closed-unregistered-predicate
        wait-free-capability-registry))))

(def (make-decision-head-device-program-capability
       (id : :symbol)
       %gpu-program? %compile-pso! %alloc-raw-buf!
       %write-f32! %submit-tape! %wait-ticket! %read-f32!)
  (unless (%dh-nonempty-symbol? id)
    (error "make-decision-head-device-program-capability: expected non-empty symbol id" id))
  (let ((cap (.mix (.o provider-id:    id
                       registered?:    #t
                       gpu-program?:   %gpu-program?
                       compile-pso!:   %compile-pso!
                       alloc-raw-buf!: %alloc-raw-buf!
                       write-f32!:     %write-f32!
                       submit-tape!:   %submit-tape!
                       wait-ticket!:   %wait-ticket!
                       read-f32!:      %read-f32!)
                   DecisionHeadDeviceProgramCap.)))
    (.call cap .validate!)
    (force-object cap)
    cap))

(def (decision-head-device-program-capability? x) => :boolean
  (capability-slice-instance? x DecisionHeadDeviceProgramCap.))

(def (register-decision-head-device-program-capability! cap)
  (unless (decision-head-device-program-capability? cap)
    (error "register-decision-head-device-program-capability!: expected DecisionHeadDeviceProgramCap." cap))
  (register-capability-slice! +dh-device-program-slice+ cap))

(def (unregister-decision-head-device-program-capability!)
  (unregister-capability-slice! +dh-device-program-slice+))

(def (active-decision-head-device-program-capability)
  (active-capability-slice +dh-device-program-slice+))

(def (with-decision-head-device-program-capability cap thunk)
  (unless (decision-head-device-program-capability? cap)
    (error "with-decision-head-device-program-capability: expected DecisionHeadDeviceProgramCap." cap))
  (unless (procedure? thunk)
    (error "with-decision-head-device-program-capability: expected procedure thunk" thunk))
  (with-capability-slice +dh-device-program-slice+ cap thunk))

;; Strictly fail-closed `#f` when unregistered (enables portable CPU-only mount).
(def (dh-gpu-program? x) => :boolean
  (predicate-capability-slice? +dh-device-program-slice+ 'gpu-program? x))

(def (dh-gpu-prog-compile-pso! prog ksrc kname)
  (unless (and (string? ksrc) (string? kname) (fx> (string-length kname) 0))
    (error "dh-gpu-prog-compile-pso!: expected string ksrc and non-empty string kname" kname))
  (invoke-capability-slice +dh-device-program-slice+ 'compile-pso! prog ksrc kname))

(def (dh-gpu-prog-alloc-raw-buf! prog nbytes storage-kind)
  (unless (and (fixnum? nbytes) (fx> nbytes 0))
    (error "dh-gpu-prog-alloc-raw-buf!: expected positive fixnum nbytes" nbytes))
  (invoke-capability-slice +dh-device-program-slice+ 'alloc-raw-buf! prog nbytes storage-kind))

(def (dh-gpu-prog-write-f32! prog buf off f32v count)
  (unless (and (fixnum? off) (fx>= off 0) (fixnum? count) (fx> count 0))
    (error "dh-gpu-prog-write-f32!: expected non-negative off and positive count" off count))
  (invoke-capability-slice +dh-device-program-slice+ 'write-f32! prog buf off f32v count))

(def (dh-gpu-prog-submit-tape! prog tape n-disps flags)
  (unless (and (fixnum? n-disps) (fx>= n-disps 0) (fixnum? flags))
    (error "dh-gpu-prog-submit-tape!: expected non-negative n-disps and fixnum flags" n-disps flags))
  (invoke-capability-slice +dh-device-program-slice+ 'submit-tape! prog tape n-disps flags))

(def (dh-gpu-prog-wait-ticket! prog tk)
  (invoke-capability-slice +dh-device-program-slice+ 'wait-ticket! prog tk))

(def (dh-gpu-prog-read-f32! prog buf off out-f32v count)
  (unless (and (fixnum? off) (fx>= off 0) (fixnum? count) (fx> count 0))
    (error "dh-gpu-prog-read-f32!: expected non-negative off and positive count" off count))
  (invoke-capability-slice +dh-device-program-slice+ 'read-f32! prog buf off out-f32v count))

;; Eagerly materialize concrete capability prototypes at module load for multicore safety.
(force-object DecisionHeadGdnPoolCap.)
(force-object DecisionHeadDeviceProgramCap.)

(def (decision-head-device-capabilities-sealed?) => :boolean
  (and (if (.slot? DecisionHeadGdnPoolCap. 'slice-name) #t #f)
       (if (.slot? DecisionHeadDeviceProgramCap. 'slice-name) #t #f)
       (fx= (hash-length +dh-gdn-pool-op-arity-lut+) 6)
       (fx= (hash-length +dh-device-program-op-arity-lut+) 7)))
