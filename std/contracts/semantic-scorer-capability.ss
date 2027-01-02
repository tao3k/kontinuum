;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Semantic Decision-Head Scorer Capability
;;; (`std/contracts/semantic-scorer-capability.ss`).
;;;
;;; Replaces hand-rolled `atomic-box` DI hooks in `reasoning/evidence` with
;;; Kontinuum's native `:clan/poo/mop` capability protocol (`CapabilitySliceBase.`,
;;; checked `:clan/poo/type` `Record` `ProcedureType` contract via CLOS
;;; `contract-and`, wait-free `CapabilityRegistry.`, and fail-closed rejection
;;; when unregistered; proven in `ReasoningClosureAndMopCapabilitiesSafety.lean`
;;; Theorem 4).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  SemanticScorerContract
  SemanticScorerCap.
  make-semantic-scorer-capability
  semantic-scorer-capability?
  register-semantic-scorer-capability!
  unregister-semantic-scorer-capability!
  active-semantic-scorer-capability
  with-semantic-scorer-capability
  semantic-scorer-cap-score-session!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type SemanticScorerContract
  (.mix (Record score-session!: [ProcedureType])
        CapabilitySliceContract))

(.def (SemanticScorerCap. self [CapabilitySliceBase.])
  feature-name: 'reasoning-semantic-scorer-capability
  slice-name:   'reasoning.semantic-scorer
  .contract:    SemanticScorerContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype SemanticScorerCap.)))
      (qualifier policy-append)
      '(clos-mop-semantic-scorer
        fail-closed-unregistered-guard
        wait-free-capability-registry))))

(def (make-semantic-scorer-capability (id : :symbol) %score-session!)
  (let ((cap (.mix (.o provider-id:    id
                       registered?:    #t
                       score-session!: %score-session!)
                   SemanticScorerCap.)))
    (.call cap .validate!)
    cap))

(def (semantic-scorer-capability? x) => :boolean
  (capability-slice-instance? x SemanticScorerCap.))

(def (register-semantic-scorer-capability! cap)
  (unless (semantic-scorer-capability? cap)
    (error "register-semantic-scorer-capability!: expected SemanticScorerCap." cap))
  (register-capability-slice! 'reasoning.semantic-scorer cap))

(def (unregister-semantic-scorer-capability!)
  (unregister-capability-slice! 'reasoning.semantic-scorer))

(def (active-semantic-scorer-capability)
  (active-capability-slice 'reasoning.semantic-scorer))

(def (with-semantic-scorer-capability cap thunk)
  (unless (semantic-scorer-capability? cap)
    (error "with-semantic-scorer-capability: expected SemanticScorerCap." cap))
  (with-capability-slice 'reasoning.semantic-scorer cap thunk))

(def (semantic-scorer-cap-score-session! head sess state-s quest-s opts prefix-cache max-toks temp)
  (invoke-capability-slice 'reasoning.semantic-scorer 'score-session!
                           head sess state-s quest-s opts prefix-cache max-toks temp))
