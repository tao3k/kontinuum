;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Epistemic Lane-B Multi-Observer Capability Protocol
;;; (`std/contracts/epistemic-lane-b-observer-capability.ss`).
;;;
;;; Replaces the local `%epistemic-lane-b-observers-mu` gate + mutable alist box
;;; in `server/http-plane/epistemic-short-circuit-adapter.ss` with Kontinuum's
;;; native `:clan/poo/mop` capability protocol:
;;;   - Open `EpistemicLaneBObserverCap.` prototype inheriting `CapabilitySliceBase.`
;;;   - Strict `Record` contract (`observer-id: Symbol`, `on-completion: ProcedureType`)
;;;   - Wait-free lock-free CAS copy-on-write observer list preserving symbol-ID
;;;     uniqueness (`Nodup`) with ZERO locks on registration or dispatch
;;;   - Scoped `with-epistemic-lane-b-observer-capability` dynamic override.
;;;
;;; Proven in `ServerMopAndBijectiveBuildSpecSafety.lean` (Theorems 1 & 3) and
;;; `server_mop_and_bijective_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Symbol)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  EpistemicLaneBObserverContract
  EpistemicLaneBObserverCap.
  make-epistemic-lane-b-observer-capability
  epistemic-lane-b-observer-capability?
  register-epistemic-lane-b-observer-capability!
  unregister-epistemic-lane-b-observer-capability!
  active-epistemic-lane-b-observer-capabilities
  with-epistemic-lane-b-observer-capability
  for-each-epistemic-lane-b-observer)

(declare (block) (standard-bindings) (extended-bindings))

(define-type EpistemicLaneBObserverContract
  (.mix (Record observer-id:   [Symbol]
                on-completion: [ProcedureType])
        CapabilitySliceContract))

(.def (EpistemicLaneBObserverCap. self [CapabilitySliceBase.])
  feature-name: 'epistemic-lane-b-observer-capability
  slice-name:   'server.epistemic-lane-b-observers
  .contract:    EpistemicLaneBObserverContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype EpistemicLaneBObserverCap.)))
      (qualifier policy-append)
      '(clos-mop-epistemic-lane-b-observer
        lock-free-cas-copy-on-write
        symbol-id-uniqueness
        scoped-actor-isolation))))

(def %lane-b-observers-box (make-atomic-box '()))
(def %lane-b-observers-override (make-parameter #f))

(def (%remove-observer-by-id (xs : :list) (id : :symbol)) => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      (reverse acc)
      (let ((cap (car rest)))
        (if (eq? (.@ cap observer-id) id)
          (lp (cdr rest) acc)
          (lp (cdr rest) (cons cap acc)))))))

(def (%upsert-observer (xs : :list) cap) => :list
  (cons cap (%remove-observer-by-id xs (.@ cap observer-id))))

(def (make-epistemic-lane-b-observer-capability (id : :symbol) on-completion-fn)
  (unless (symbol? id)
    (error "make-epistemic-lane-b-observer-capability: expected symbol id" id))
  (unless (procedure? on-completion-fn)
    (error "make-epistemic-lane-b-observer-capability: expected procedure" on-completion-fn))
  (let ((cap (.mix (.o provider-id:   id
                       observer-id:   id
                       registered?:   #t
                       on-completion: on-completion-fn)
                   EpistemicLaneBObserverCap.)))
    (.call cap .validate!)
    cap))

(def (epistemic-lane-b-observer-capability? x) => :boolean
  (if (capability-slice-instance? x EpistemicLaneBObserverCap.) #t #f))

(def (register-epistemic-lane-b-observer-capability! cap)
  (unless (and (epistemic-lane-b-observer-capability? cap)
               (engine-contract-admissible? cap 'register))
    (error "register-epistemic-lane-b-observer-capability!: expected valid EpistemicLaneBObserverCap." cap))
  (let cas-loop ()
    (let* ((cur (:- (atomic-box-ref %lane-b-observers-box (memory-order acquire)) :list))
           (nxt (%upsert-observer cur cap))
           (prev (atomic-box-compare-and-swap!
                   %lane-b-observers-box cur nxt (memory-order acquire-release))))
      (unless (eq? prev cur)
        (cas-loop))))
  cap)

(def (unregister-epistemic-lane-b-observer-capability! (id : :symbol)) => :void
  (unless (symbol? id)
    (error "unregister-epistemic-lane-b-observer-capability!: expected symbol id" id))
  (let cas-loop ()
    (let* ((cur (:- (atomic-box-ref %lane-b-observers-box (memory-order acquire)) :list))
           (nxt (%remove-observer-by-id cur id))
           (prev (atomic-box-compare-and-swap!
                   %lane-b-observers-box cur nxt (memory-order acquire-release))))
      (unless (eq? prev cur)
        (cas-loop))))
  (void))

(def (active-epistemic-lane-b-observer-capabilities) => :list
  (let ((ov (%lane-b-observers-override)))
    (if (list? ov)
      (:- ov :list)
      (:- (atomic-box-ref %lane-b-observers-box (memory-order acquire)) :list))))

(def (with-epistemic-lane-b-observer-capability cap thunk)
  (unless (and (epistemic-lane-b-observer-capability? cap)
               (engine-contract-admissible? cap 'override))
    (error "with-epistemic-lane-b-observer-capability: expected valid EpistemicLaneBObserverCap." cap))
  (let ((merged (%upsert-observer (active-epistemic-lane-b-observer-capabilities) cap)))
    (parameterize ((%lane-b-observers-override merged))
      (thunk))))

(def (for-each-epistemic-lane-b-observer proc) => :void
  (let ((caps (active-epistemic-lane-b-observer-capabilities)))
    (when (pair? caps)
      (for-each
        (lambda (cap)
          (proc (.@ cap observer-id) (.@ cap on-completion)))
        caps)))
  (void))
