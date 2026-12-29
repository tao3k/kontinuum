;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Formal Proof Kernel Capability Slice
;;; (`std/contracts/formal-proof-kernel-capability.ss`).
;;;
;;; Exposes Kontinuum's in-process zero-serialization formal proof microkernel
;;; capability (`FormalProofKernelCap.`) across all pure-Scheme planes
;;; (docked by `:tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter`).
;;;
;;; Fast-Dispatch Symbiosis:
;;;   - Validates every registered capability against `:clan/poo`
;;;     `FormalProofKernelContract` (`(.call cap .validate!)`) at publication time;
;;;   - Pre-extracts the validated closures into a sealed `final: #t` flat
;;;     `%pk-fast-vtable` published via `SRFI-230` `atomic-box` (`0` `:clan/poo`
;;;     `.@` prototype reflection and `0` persistent-map lookups on the steady-state
;;;     per-wave hotpath, while preserving `with-formal-proof-kernel-capability`
;;;     scoped dynamic overrides!).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`,
;;; and ZERO ASCII digits in exported `Std.Contracts` symbols.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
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
  formal-proof-kernel-obligation-affected?
  formal-proof-kernel-pending-mask
  formal-proof-kernel-close-pending-mask
  formal-proof-kernel-linearize-inheritance
  formal-proof-kernel-impacted-nodes
  formal-proof-kernel-attest-digest)

(declare (block) (standard-bindings) (extended-bindings))

(define-type FormalProofKernelContract
  (.mix (Record abi-version-fn:           [ProcedureType]
                obl-affected-fn:          [ProcedureType]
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

(defstruct %pk-fast-vtable
  ((cap      : :t)
   (abi-fn   : :procedure)
   (obl-fn   : :procedure)
   (pend-fn  : :procedure)
   (close-fn : :procedure)
   (lin-fn   : :procedure)
   (imp-fn   : :procedure)
   (dig-fn   : :procedure))
  final: #t)

(def %global-pk-vtable-box (make-atomic-box #f))
(def %pk-override-depth-af (make-atomic-fxbox 0))

(def (%default-obl-affected? (dep : :integer) (touched : :integer)) => :boolean
  (if (and (fixnum? dep) (fixnum? touched))
    (not (fx= 0 (fxand dep touched)))
    (not (= 0 (bitwise-and dep touched)))))

(def (%extract-pk-vtable cap) => %pk-fast-vtable
  (make-%pk-fast-vtable
    cap
    (.@ cap abi-version-fn)
    (.@ cap obl-affected-fn)
    (.@ cap pending-mask-fn)
    (.@ cap close-pending-mask-fn)
    (.@ cap linearize-inheritance-fn)
    (.@ cap impacted-nodes-fn)
    (.@ cap attest-digest-fn)))

(def (make-formal-proof-kernel-capability
       (id : :symbol)
       abi-version-fn:           (abi-fn : :procedure)
       obl-affected-fn:          (obl-fn : :procedure := %default-obl-affected?)
       pending-mask-fn:          (pend-fn : :procedure)
       close-pending-mask-fn:    (close-fn : :procedure)
       linearize-inheritance-fn: (lin-fn : :procedure)
       impacted-nodes-fn:        (imp-fn : :procedure)
       attest-digest-fn:         (dig-fn : :procedure))
  (let ((cap (.mix (.o provider-id:              id
                       registered?:              #t
                       abi-version-fn:           abi-fn
                       obl-affected-fn:          obl-fn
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
  (let ((vt (%extract-pk-vtable cap))
        (res (register-capability-slice! 'formal.leanpoo-kernel cap)))
    (atomic-box-set! %global-pk-vtable-box vt (memory-order release))
    res))

(def (unregister-formal-proof-kernel-capability!) => :void
  (atomic-box-set! %global-pk-vtable-box #f (memory-order release))
  (unregister-capability-slice! 'formal.leanpoo-kernel))

(def (active-formal-proof-kernel-capability)
  (if (fx= 0 (atomic-fxbox-ref %pk-override-depth-af (memory-order acquire)))
    (let ((vt (atomic-box-ref %global-pk-vtable-box (memory-order acquire))))
      (if vt (%pk-fast-vtable-cap vt) (active-capability-slice 'formal.leanpoo-kernel)))
    (active-capability-slice 'formal.leanpoo-kernel)))

(def (with-formal-proof-kernel-capability cap thunk)
  (unless (formal-proof-kernel-capability? cap)
    (error "with-formal-proof-kernel-capability: expected FormalProofKernelCap." cap))
  (dynamic-wind
    (lambda () (atomic-fxbox-fetch-add! %pk-override-depth-af 1 (memory-order acquire-release)))
    (lambda () (with-capability-slice 'formal.leanpoo-kernel cap thunk))
    (lambda () (atomic-fxbox-fetch-add! %pk-override-depth-af -1 (memory-order acquire-release)))))

(def (%resolve-pk-vtable-slow caller) => %pk-fast-vtable
  (let ((cap (active-capability-slice 'formal.leanpoo-kernel)))
    (unless cap
      (error "FormalProofKernelCap. not registered" caller))
    (%extract-pk-vtable cap)))

(def (%require-pk-vtable caller)
  (if (fx= 0 (atomic-fxbox-ref %pk-override-depth-af (memory-order relaxed)))
    (or (atomic-box-ref %global-pk-vtable-box (memory-order acquire))
        (%resolve-pk-vtable-slow caller))
    (%resolve-pk-vtable-slow caller)))

(def (formal-proof-kernel-abi-version)
  (let ((vt (%require-pk-vtable 'formal-proof-kernel-abi-version)))
    (using (v vt :- %pk-fast-vtable)
      (v.abi-fn))))

(def (formal-proof-kernel-obligation-affected? (dep-mask : :integer) (touched-mask : :integer))
  (let ((vt (%require-pk-vtable 'formal-proof-kernel-obligation-affected?)))
    (using (v vt :- %pk-fast-vtable)
      (v.obl-fn dep-mask touched-mask))))

(def (formal-proof-kernel-pending-mask dep-masks-or-handle (touched-mask : :integer))
  (let ((vt (%require-pk-vtable 'formal-proof-kernel-pending-mask)))
    (using (v vt :- %pk-fast-vtable)
      (v.pend-fn dep-masks-or-handle touched-mask))))

(def (formal-proof-kernel-close-pending-mask
       (prev-cert-mask : :integer)
       (full-mask : :integer)
       (pending-mask : :integer)
       (discharged-mask : :integer))
  (let ((vt (%require-pk-vtable 'formal-proof-kernel-close-pending-mask)))
    (using (v vt :- %pk-fast-vtable)
      (v.close-fn prev-cert-mask full-mask pending-mask discharged-mask))))

(def (formal-proof-kernel-linearize-inheritance root graph)
  (let ((vt (%require-pk-vtable 'formal-proof-kernel-linearize-inheritance)))
    (using (v vt :- %pk-fast-vtable)
      (v.lin-fn root graph))))

(def (formal-proof-kernel-impacted-nodes (changed : :list) graph)
  (let ((vt (%require-pk-vtable 'formal-proof-kernel-impacted-nodes)))
    (using (v vt :- %pk-fast-vtable)
      (v.imp-fn changed graph))))

(def (formal-proof-kernel-attest-digest payload)
  (let ((vt (%require-pk-vtable 'formal-proof-kernel-attest-digest)))
    (using (v vt :- %pk-fast-vtable)
      (v.dig-fn payload))))
