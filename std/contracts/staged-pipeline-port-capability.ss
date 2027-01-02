;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Staged Parallel-Prepare || Exclusive-Device Pipeline
;;; Capability Slice (`std/contracts/staged-pipeline-port-capability.ss`).
;;;
;;; Decouples Layer-6 (`Reasoning.Evolution`) operator synthesis loops from
;;; Layer-7 (`Runtime.Concurrency`) Chase-Lev `WSDeque` actors so Six-Layer
;;; topological purity holds strictly (`REASONING_IMPORTS_RUNTIME == 0`).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`,
;;; and ZERO ASCII digits in exported `Std.Contracts` symbols.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  (struct-out staged-pipeline-receipt)
  StagedPipelinePortContract
  StagedPipelinePortCap.
  make-staged-pipeline-port-capability
  register-staged-pipeline-port-capability!
  active-staged-pipeline-port-capability
  staged-pipeline-run-dual-stage!
  staged-pipeline-run-parallel-items!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct staged-pipeline-receipt
  ((count                 : :fixnum)
   (workers-used          : :fixnum)
   (execution-mode        : :symbol)
   (wall-ms               : :flonum)
   (sum-prepare-ms        : :flonum)
   (sum-execute-ms        : :flonum)
   (parallel-speedup      : :flonum)
   (max-concurrent-device : :fixnum)
   (results               : :vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#staged-pipeline-receipt)

(define-type StagedPipelinePortContract
  (.mix (Record dual-stage-fn:     [ProcedureType]
                parallel-items-fn: [ProcedureType])
        CapabilitySliceContract))

(.def (StagedPipelinePortCap. self [CapabilitySliceBase.])
  feature-name: 'staged-pipeline-port-capability
  slice-name:   'concurrency.staged-device-pipeline
  .contract:    StagedPipelinePortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype StagedPipelinePortCap.)))
      (qualifier (policy-append))
      '(dual-stage-parallel-prepare-exclusive-device
        deterministic-canonical-order-receipt))))

(def %staged-pipeline-cap-box (make-atomic-box #f))

(def (%seq-vec items) => :vector
  (:- (cond ((vector? items) items)
            ((list? items)   (list->vector items))
            (else            (error "staged-pipeline-port: expected list or vector" items)))
      :vector))

(def (%fallback-dual-stage! items prepare-fn execute-fn (max-workers 1)) => staged-pipeline-receipt
  (let* ((vec (%seq-vec items))
         (n   (vector-length vec))
         (out (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((it      (vector-ref vec i))
               (payload (prepare-fn it i)))
          (vector-set! out i (execute-fn it i 'ok payload)))
        (lp (fx+ i 1))))
    (make-staged-pipeline-receipt n (fxmax 1 (fxmin 1 max-workers)) 'sequential-fallback
                                  0.0 0.0 0.0 1.0 1 out)))

(def (%fallback-parallel-items! items work-fn (max-workers 1)) => staged-pipeline-receipt
  (let* ((vec (%seq-vec items))
         (n   (vector-length vec))
         (out (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (vector-set! out i (work-fn (vector-ref vec i) i))
        (lp (fx+ i 1))))
    (make-staged-pipeline-receipt n (fxmax 1 (fxmin 1 max-workers)) 'sequential-fallback
                                  0.0 0.0 0.0 1.0 0 out)))

(def (make-staged-pipeline-port-capability
       (id : :symbol)
       dual-stage-fn:     (ds-fn : :procedure)
       parallel-items-fn: (pi-fn : :procedure))
  (.mix (.o provider-id:       id
            registered?:       #t
            dual-stage-fn:     ds-fn
            parallel-items-fn: pi-fn)
        StagedPipelinePortCap.))

(def (register-staged-pipeline-port-capability! cap)
  (atomic-box-set! %staged-pipeline-cap-box cap (memory-order release))
  cap)

(def (active-staged-pipeline-port-capability)
  (atomic-box-ref %staged-pipeline-cap-box (memory-order acquire)))

(def (staged-pipeline-run-dual-stage!
       items (prepare-fn : :procedure) (execute-fn : :procedure)
       max-workers: (max-workers : :fixnum := 4)) => staged-pipeline-receipt
  (let ((cap (active-staged-pipeline-port-capability)))
    (if cap
      (:- ((.@ cap dual-stage-fn) items prepare-fn execute-fn max-workers) staged-pipeline-receipt)
      (%fallback-dual-stage! items prepare-fn execute-fn max-workers))))

(def (staged-pipeline-run-parallel-items!
       items (work-fn : :procedure)
       max-workers: (max-workers : :fixnum := 4)) => staged-pipeline-receipt
  (let ((cap (active-staged-pipeline-port-capability)))
    (if cap
      (:- ((.@ cap parallel-items-fn) items work-fn max-workers) staged-pipeline-receipt)
      (%fallback-parallel-items! items work-fn max-workers))))
