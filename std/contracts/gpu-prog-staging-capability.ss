;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP GPU Program Staging Capability Slice
;;; (`std/contracts/gpu-prog-staging-capability.ss`).
;;;
;;; Replaces the unsynchronized two-global `set!` DI hooks in
;;; `kernel/tile-pipeline/features/graph-ast/graph-amx-algebra.ss` with a single
;;; atomic, contract-validated `:clan/poo/mop` capability slice docked downward
;;; by `runtime/wavefront/device-program.ss`. Eliminates torn two-field writes,
;;; enforces `ProcedureType` contracts fail-closed, and supports actor-scoped
;;; `with-gpu-prog-staging-capability` overrides.
;;;
;;; Proven in `TransitiveClosureAndKernelDiMopSafety.lean` (Theorems 1, 3) and
;;; `transitive_closure_and_kernel_di_mop_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  GpuProgStagingContract
  GpuProgStagingCap.
  make-gpu-prog-staging-capability
  gpu-prog-staging-capability?
  register-gpu-prog-staging-capability!
  unregister-gpu-prog-staging-capability!
  active-gpu-prog-staging-capability
  with-gpu-prog-staging-capability
  gpu-prog-staging-load-library!
  gpu-prog-staging-register-amx-pso!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type GpuProgStagingContract
  (.mix (Record load-library!:     [ProcedureType]
                register-amx-pso!: [ProcedureType])
        CapabilitySliceContract))

(.def (GpuProgStagingCap. self [CapabilitySliceBase.])
  feature-name: 'gpu-prog-staging-capability
  slice-name:   'kernel.gpu-prog-staging
  .contract:    GpuProgStagingContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype GpuProgStagingCap.)))
      (qualifier policy-append)
      '(clos-mop-gpu-prog-staging
        atomic-single-slice-publication
        fail-closed-unregistered-guard))))

(def (make-gpu-prog-staging-capability (id : :symbol) %load-library! %register-amx-pso!)
  (let ((cap (.mix (.o provider-id:      id
                       registered?:      #t
                       load-library!:     %load-library!
                       register-amx-pso!: %register-amx-pso!)
                   GpuProgStagingCap.)))
    (.call cap .validate!)
    cap))

(def (gpu-prog-staging-capability? x) => :boolean
  (capability-slice-instance? x GpuProgStagingCap.))

(def (register-gpu-prog-staging-capability! cap)
  (unless (gpu-prog-staging-capability? cap)
    (error "register-gpu-prog-staging-capability!: expected GpuProgStagingCap." cap))
  (register-capability-slice! 'kernel.gpu-prog-staging cap))

(def (unregister-gpu-prog-staging-capability!)
  (unregister-capability-slice! 'kernel.gpu-prog-staging))

(def (active-gpu-prog-staging-capability)
  (active-capability-slice 'kernel.gpu-prog-staging))

(def (with-gpu-prog-staging-capability cap thunk)
  (unless (gpu-prog-staging-capability? cap)
    (error "with-gpu-prog-staging-capability: expected GpuProgStagingCap." cap))
  (with-capability-slice 'kernel.gpu-prog-staging cap thunk))

(def (%require-gpu-prog-staging-cap op-name)
  (or (active-capability-slice 'kernel.gpu-prog-staging)
      (error (string-append (symbol->string op-name)
                            ": GpuProgStagingCap. not registered (load runtime/wavefront/device-program)"))))

(def (gpu-prog-staging-load-library! graph slot src)
  ((.@ (%require-gpu-prog-staging-cap 'gpu-prog-staging-load-library!) load-library!)
   graph slot src))

(def (gpu-prog-staging-register-amx-pso! graph slot tt src fn-name)
  ((.@ (%require-gpu-prog-staging-cap 'gpu-prog-staging-register-amx-pso!) register-amx-pso!)
   graph slot tt src fn-name))
