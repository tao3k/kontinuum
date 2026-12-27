;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Formal Proof Kernel Capability Slice
;;; (`std/contracts/formal-proof-kernel-capability.ss`).
;;;
;;; Exposes an in-process zero-JSON formal proof microkernel capability
;;; (`FormalProofKernelCap.`) across Kontinuum's pure-Scheme control plane
;;; (powering millisecond-level quiescent `closePending` selective obligation
;;; re-certification, `C3` inheritance resolution, reverse-impact invalidation,
;;; and `CodeSubject` attestation via `:tao3k/kontinuum/dev/leanpoo-ffi`) while
;;; keeping all eight production Scheme planes 100% free of direct C/FFI imports.
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`,
;;; and ZERO ASCII digits in exported `Std.Contracts` symbols.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  FormalProofKernelContract
  FormalProofKernelCap.
  make-formal-proof-kernel-capability
  formal-proof-kernel-capability?
  register-formal-proof-kernel-capability!
  unregister-formal-proof-kernel-capability!
  active-formal-proof-kernel-capability
  with-formal-proof-kernel-capability
  formal-proof-kernel-abi-version
  formal-proof-kernel-pending-mask
  formal-proof-kernel-close-pending-mask
  formal-proof-kernel-linearize-inheritance
  formal-proof-kernel-impacted-nodes
  formal-proof-kernel-attest-digest)

(declare (block) (standard-bindings) (extended-bindings))

(define-type FormalProofKernelContract
  (.mix (Record abi-version-fn:           [ProcedureType]
                pending-mask-fn:          [ProcedureType]
                close-pending-mask-fn:    [ProcedureType]
                linearize-inheritance-fn: [ProcedureType]
                impacted-nodes-fn:        [ProcedureType]
                attest-digest-fn:         [ProcedureType])
        CapabilitySliceContract))

(.def (FormalProofKernelCap. self [CapabilitySliceBase.])
  feature-name: 'formal-proof-kernel-capability
  slice-name:   'formal.leanpoo-kernel
  .contract:    FormalProofKernelContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype FormalProofKernelCap.)))
      (qualifier (policy-append))
      '(zero-json-formal-proof-microkernel
        selective-obligation-close-pending
        certified-inheritance-linearization
        atomic-release-acquire-publication))))

(def (make-formal-proof-kernel-capability
       (id : :symbol)
       abi-version-fn:           (abi-fn : :procedure)
       pending-mask-fn:          (pend-fn : :procedure)
       close-pending-mask-fn:    (close-fn : :procedure)
       linearize-inheritance-fn: (lin-fn : :procedure)
       impacted-nodes-fn:        (imp-fn : :procedure)
       attest-digest-fn:         (dig-fn : :procedure))
  (let ((cap (.mix (.o provider-id:              id
                       registered?:              #t
                       abi-version-fn:           abi-fn
                       pending-mask-fn:          pend-fn
                       close-pending-mask-fn:    close-fn
                       linearize-inheritance-fn: lin-fn
                       impacted-nodes-fn:        imp-fn
                       attest-digest-fn:         dig-fn)
                   FormalProofKernelCap.)))
    (.call cap .validate!)
    cap))

(def (formal-proof-kernel-capability? x) => :boolean
  (if (capability-slice-instance? x FormalProofKernelCap.) #t #f))

(def (register-formal-proof-kernel-capability! cap)
  (unless (formal-proof-kernel-capability? cap)
    (error "register-formal-proof-kernel-capability!: expected FormalProofKernelCap." cap))
  (register-capability-slice! 'formal.leanpoo-kernel cap))

(def (unregister-formal-proof-kernel-capability!) => :void
  (unregister-capability-slice! 'formal.leanpoo-kernel))

(def (active-formal-proof-kernel-capability)
  (active-capability-slice 'formal.leanpoo-kernel))

(def (with-formal-proof-kernel-capability cap thunk)
  (unless (formal-proof-kernel-capability? cap)
    (error "with-formal-proof-kernel-capability: expected FormalProofKernelCap." cap))
  (with-capability-slice 'formal.leanpoo-kernel cap thunk))

(def (%require-formal-proof-kernel-cap caller)
  (or (active-capability-slice 'formal.leanpoo-kernel)
      (error "FormalProofKernelCap. not registered" caller)))

(def (formal-proof-kernel-abi-version)
  (let ((cap (%require-formal-proof-kernel-cap 'formal-proof-kernel-abi-version)))
    ((.@ cap abi-version-fn))))

(def (formal-proof-kernel-pending-mask dep-masks-or-handle (touched-mask : :integer))
  (let ((cap (%require-formal-proof-kernel-cap 'formal-proof-kernel-pending-mask)))
    ((.@ cap pending-mask-fn) dep-masks-or-handle touched-mask)))

(def (formal-proof-kernel-close-pending-mask
       (prev-cert-mask : :integer)
       (full-mask : :integer)
       (pending-mask : :integer)
       (discharged-mask : :integer))
  (let ((cap (%require-formal-proof-kernel-cap 'formal-proof-kernel-close-pending-mask)))
    ((.@ cap close-pending-mask-fn) prev-cert-mask full-mask pending-mask discharged-mask)))

(def (formal-proof-kernel-linearize-inheritance root graph)
  (let ((cap (%require-formal-proof-kernel-cap 'formal-proof-kernel-linearize-inheritance)))
    ((.@ cap linearize-inheritance-fn) root graph)))

(def (formal-proof-kernel-impacted-nodes (changed : :list) graph)
  (let ((cap (%require-formal-proof-kernel-cap 'formal-proof-kernel-impacted-nodes)))
    ((.@ cap impacted-nodes-fn) changed graph)))

(def (formal-proof-kernel-attest-digest payload)
  (let ((cap (%require-formal-proof-kernel-cap 'formal-proof-kernel-attest-digest)))
    ((.@ cap attest-digest-fn) payload)))
