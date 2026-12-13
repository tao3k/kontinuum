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
;;;      docked by `runtime/decode/gdn-lineage-pool.ss`.
;;;   2. `DecisionHeadDeviceProgramCap.` (`decision-head.device-program`,
;;;      7-procedure contract) docked by `runtime/decode/device-program.ss`.
;;;      - `dh-gpu-program?` fails closed to `#f` when unregistered, preserving
;;;        zero-runtime portable CPU mounts.
;;;      - All imperative device/pool calls fail closed when unregistered.
;;;
;;; Proven in `DecisionHeadClosureAndDiMopSafety.lean` (Theorems 1–3) and
;;; `decision_head_closure_and_di_mop_negative_mutants.qnt` (6/6 NEG-CAUGHT).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .call .mix)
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
  dh-gpu-prog-read-f32!)

(declare (block) (standard-bindings) (extended-bindings))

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
    cap))

(def (decision-head-gdn-pool-capability? x) => :boolean
  (capability-slice-instance? x DecisionHeadGdnPoolCap.))

(def (register-decision-head-gdn-pool-capability! cap)
  (unless (decision-head-gdn-pool-capability? cap)
    (error "register-decision-head-gdn-pool-capability!: expected DecisionHeadGdnPoolCap." cap))
  (register-capability-slice! 'decision-head.gdn-pool cap))

(def (unregister-decision-head-gdn-pool-capability!)
  (unregister-capability-slice! 'decision-head.gdn-pool))

(def (active-decision-head-gdn-pool-capability)
  (active-capability-slice 'decision-head.gdn-pool))

(def (with-decision-head-gdn-pool-capability cap thunk)
  (unless (decision-head-gdn-pool-capability? cap)
    (error "with-decision-head-gdn-pool-capability: expected DecisionHeadGdnPoolCap." cap))
  (with-capability-slice 'decision-head.gdn-pool cap thunk))

(def (dh-gdn-pool-release-slot! pool sid)
  (invoke-capability-slice 'decision-head.gdn-pool 'release-slot! pool sid))

(def (dh-gdn-pool-slot-info pool sid)
  (invoke-capability-slice 'decision-head.gdn-pool 'slot-info pool sid))

(def (dh-gdn-pool-soft-slot-limit pool)
  (invoke-capability-slice 'decision-head.gdn-pool 'soft-slot-limit pool))

(def (dh-gdn-pool-restore-slot-async! pool sid unified-floor)
  (invoke-capability-slice 'decision-head.gdn-pool 'restore-slot-async! pool sid unified-floor))

(def (dh-gdn-pool-drain-tickets! pool)
  (invoke-capability-slice 'decision-head.gdn-pool 'drain-tickets! pool))

(def (dh-gdn-pool-alloc-and-snapshot-async! pool parent-id next-tok pos)
  (invoke-capability-slice 'decision-head.gdn-pool 'alloc-and-snapshot-async!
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
    cap))

(def (decision-head-device-program-capability? x) => :boolean
  (capability-slice-instance? x DecisionHeadDeviceProgramCap.))

(def (register-decision-head-device-program-capability! cap)
  (unless (decision-head-device-program-capability? cap)
    (error "register-decision-head-device-program-capability!: expected DecisionHeadDeviceProgramCap." cap))
  (register-capability-slice! 'decision-head.device-program cap))

(def (unregister-decision-head-device-program-capability!)
  (unregister-capability-slice! 'decision-head.device-program))

(def (active-decision-head-device-program-capability)
  (active-capability-slice 'decision-head.device-program))

(def (with-decision-head-device-program-capability cap thunk)
  (unless (decision-head-device-program-capability? cap)
    (error "with-decision-head-device-program-capability: expected DecisionHeadDeviceProgramCap." cap))
  (with-capability-slice 'decision-head.device-program cap thunk))

;; Strictly fail-closed `#f` when unregistered (enables portable CPU-only mount).
(def (dh-gpu-program? x) => :boolean
  (predicate-capability-slice? 'decision-head.device-program 'gpu-program? x))

(def (dh-gpu-prog-compile-pso! prog ksrc kname)
  (invoke-capability-slice 'decision-head.device-program 'compile-pso! prog ksrc kname))

(def (dh-gpu-prog-alloc-raw-buf! prog nbytes storage-kind)
  (invoke-capability-slice 'decision-head.device-program 'alloc-raw-buf! prog nbytes storage-kind))

(def (dh-gpu-prog-write-f32! prog buf off f32v count)
  (invoke-capability-slice 'decision-head.device-program 'write-f32! prog buf off f32v count))

(def (dh-gpu-prog-submit-tape! prog tape n-disps flags)
  (invoke-capability-slice 'decision-head.device-program 'submit-tape! prog tape n-disps flags))

(def (dh-gpu-prog-wait-ticket! prog tk)
  (invoke-capability-slice 'decision-head.device-program 'wait-ticket! prog tk))

(def (dh-gpu-prog-read-f32! prog buf off out-f32v count)
  (invoke-capability-slice 'decision-head.device-program 'read-f32! prog buf off out-f32v count))
