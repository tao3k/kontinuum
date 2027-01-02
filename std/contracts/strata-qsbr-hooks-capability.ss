;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP EMMU-KV Strata Tri-Domain QSBR Hooks Capability Slice
;;; (`std/contracts/strata-qsbr-hooks-capability.ss`).
;;;
;;; Replaces the blocking `*strata-hook-mu*` FIFO gate and 3 bare `set!`
;;; globals (`*strata-parked-cont-reg*`, `*strata-current-reg-probe*`,
;;; `*strata-actor-ep-probe*`) in `runtime/emmu-kv/moe-strata-engine.ss` with
;;; Kontinuum's native `:clan/poo/mop` capability protocol:
;;;   - Algebraic slot contracts `(OrFalse StructRecordType)` and
;;;     `(OrFalse ProcedureType)` (ZERO `Any`).
;;;   - Wait-free single-`acquire` snapshot reads on the hot QSBR reclamation path.
;;;   - Lock-free orthogonal CAS updates via `update-capability-slice!` so
;;;     concurrent attachments of registry vs. actor-epoch probes never clobber
;;;     each other.
;;;   - Actor-scoped `parameterize` overrides via `with-strata-qsbr-hooks-capability`.
;;;
;;; Proven in `AtomicSnapshotConvergenceSafety.lean` (Theorems 1 & 2) and
;;; `atomic_snapshot_convergence_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record OrFalse)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  StrataQsbrHooksContract
  StrataQsbrHooksCap.
  make-strata-qsbr-hooks-capability
  strata-qsbr-hooks-capability?
  register-strata-qsbr-hooks-capability!
  unregister-strata-qsbr-hooks-capability!
  active-strata-qsbr-hooks-capability
  with-strata-qsbr-hooks-capability
  update-strata-qsbr-hooks-slot!
  active-strata-qsbr-hooks-values)

(declare (block) (standard-bindings) (extended-bindings))

(define-type StrataQsbrHooksContract
  (.mix (Record continuation-registry:  [(OrFalse StructRecordType)]
                current-registry-probe: [(OrFalse ProcedureType)]
                actor-min-epoch-probe:  [(OrFalse ProcedureType)])
        CapabilitySliceContract))

(.def (StrataQsbrHooksCap. self [CapabilitySliceBase.])
  feature-name:           'strata-qsbr-hooks-capability
  slice-name:             'emmu-kv.strata-qsbr-hooks
  continuation-registry:  #f
  current-registry-probe: #f
  actor-min-epoch-probe:  #f
  .contract:              StrataQsbrHooksContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype StrataQsbrHooksCap.)))
      (qualifier policy-append)
      '(clos-mop-strata-qsbr-hooks
        lock-free-cas-orthogonal-updates
        wait-free-qsbr-snapshot-read))))

(def (make-strata-qsbr-hooks-capability (id : :symbol)
                                        (cont-reg #f)
                                        (cur-probe #f)
                                        (fib-probe #f))
  (let ((cap (.mix (.o provider-id:            id
                       registered?:            #t
                       continuation-registry:  cont-reg
                       current-registry-probe: cur-probe
                       actor-min-epoch-probe:  fib-probe)
                   StrataQsbrHooksCap.)))
    (.call cap .validate!)
    cap))

(def (strata-qsbr-hooks-capability? x) => :boolean
  (if (capability-slice-instance? x StrataQsbrHooksCap.) #t #f))

(def (register-strata-qsbr-hooks-capability! cap)
  (unless (strata-qsbr-hooks-capability? cap)
    (error "register-strata-qsbr-hooks-capability!: expected StrataQsbrHooksCap." cap))
  (register-capability-slice! 'emmu-kv.strata-qsbr-hooks cap))

(def (unregister-strata-qsbr-hooks-capability!) => :void
  (unregister-capability-slice! 'emmu-kv.strata-qsbr-hooks))

(def (active-strata-qsbr-hooks-capability)
  (active-capability-slice 'emmu-kv.strata-qsbr-hooks))

(def (with-strata-qsbr-hooks-capability cap thunk)
  (unless (strata-qsbr-hooks-capability? cap)
    (error "with-strata-qsbr-hooks-capability: expected StrataQsbrHooksCap." cap))
  (with-capability-slice 'emmu-kv.strata-qsbr-hooks cap thunk))

(def (update-strata-qsbr-hooks-slot! (slot-key : :symbol) val)
  (update-capability-slice!
    'emmu-kv.strata-qsbr-hooks
    (lambda (cur)
      (let ((cur-reg (and cur (.@ cur continuation-registry)))
            (cur-cur (and cur (.@ cur current-registry-probe)))
            (cur-fib (and cur (.@ cur actor-min-epoch-probe))))
        (case slot-key
          ((continuation-registry)
           (make-strata-qsbr-hooks-capability 'emmu-kv-strata-qsbr-hooks val cur-cur cur-fib))
          ((current-registry-probe)
           (make-strata-qsbr-hooks-capability 'emmu-kv-strata-qsbr-hooks cur-reg val cur-fib))
          ((actor-min-epoch-probe)
           (make-strata-qsbr-hooks-capability 'emmu-kv-strata-qsbr-hooks cur-reg cur-cur val))
          (else
           (error "update-strata-qsbr-hooks-slot!: unknown slot" slot-key)))))))

(def (active-strata-qsbr-hooks-values)
  (let ((cap (active-capability-slice 'emmu-kv.strata-qsbr-hooks)))
    (if cap
      (values (.@ cap continuation-registry)
              (.@ cap current-registry-probe)
              (.@ cap actor-min-epoch-probe))
      (values #f #f #f))))
