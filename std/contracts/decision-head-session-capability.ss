;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Decision-Head Model-Session Capability Slice
;;; (`std/contracts/decision-head-session-capability.ss`).
;;;
;;; Closes the final transitive upward import from `reasoning/decision-head/`
;;; into `models/mtl-graph/dsl` (which itself depends on `runtime/`) via an
;;; authentic `:clan/poo/mop` 10-procedure capability slice docked downward by
;;; `models/mtl-graph/dsl.ss` at module load time (`REASONING_IMPORTS_MTL_GRAPH=0`).
;;;
;;; Proven in `TransitiveClosureAndKernelDiMopSafety.lean` (Theorems 1, 2, 5)
;;; and `transitive_closure_and_kernel_di_mop_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  DecisionHeadModelSessionContract
  DecisionHeadModelSessionCap.
  make-decision-head-model-session-capability
  decision-head-model-session-capability?
  register-decision-head-model-session-capability!
  unregister-decision-head-model-session-capability!
  active-decision-head-model-session-capability
  with-decision-head-model-session-capability
  dh-session-tok-encode-list
  dh-session-encode-chat-tokens
  dh-session-begin-chat-ex!
  dh-session-begin-chat-with-prefix!
  dh-session-forward-hidden!
  dh-session-read-hidden-f32!
  dh-session-blit-hidden-to-buf-async!
  dh-session-hidden-size
  dh-session-gdn-pool
  dh-session-reset!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type DecisionHeadModelSessionContract
  (.mix (Record tok-encode-list:             [ProcedureType]
                encode-chat-tokens:          [ProcedureType]
                begin-chat-ex!:              [ProcedureType]
                begin-chat-with-prefix!:     [ProcedureType]
                forward-hidden!:             [ProcedureType]
                read-hidden-f32!:            [ProcedureType]
                blit-hidden-to-buf-async!:   [ProcedureType]
                hidden-size:                 [ProcedureType]
                gdn-pool:                    [ProcedureType]
                reset!:                      [ProcedureType])
        CapabilitySliceContract))

(.def (DecisionHeadModelSessionCap. self [CapabilitySliceBase.])
  feature-name: 'decision-head-model-session-capability
  slice-name:   'decision-head.model-session
  .contract:    DecisionHeadModelSessionContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype DecisionHeadModelSessionCap.)))
      (qualifier policy-append)
      '(clos-mop-decision-head-model-session
        fail-closed-unregistered-guard
        wait-free-capability-registry))))

(def (make-decision-head-model-session-capability
       (id : :symbol)
       %tok-encode-list
       %encode-chat-tokens
       %begin-chat-ex!
       %begin-chat-with-prefix!
       %forward-hidden!
       %read-hidden-f32!
       %blit-hidden-to-buf-async!
       %hidden-size
       %gdn-pool
       %reset!)
  (let ((cap (.mix (.o provider-id:             id
                       registered?:             #t
                       tok-encode-list:         %tok-encode-list
                       encode-chat-tokens:      %encode-chat-tokens
                       begin-chat-ex!:          %begin-chat-ex!
                       begin-chat-with-prefix!: %begin-chat-with-prefix!
                       forward-hidden!:         %forward-hidden!
                       read-hidden-f32!:        %read-hidden-f32!
                       blit-hidden-to-buf-async!: %blit-hidden-to-buf-async!
                       hidden-size:             %hidden-size
                       gdn-pool:                %gdn-pool
                       reset!:                  %reset!)
                   DecisionHeadModelSessionCap.)))
    (.call cap .validate!)
    cap))

(def (decision-head-model-session-capability? x) => :boolean
  (capability-slice-instance? x DecisionHeadModelSessionCap.))

(def (register-decision-head-model-session-capability! cap)
  (unless (decision-head-model-session-capability? cap)
    (error "register-decision-head-model-session-capability!: expected DecisionHeadModelSessionCap." cap))
  (register-capability-slice! 'decision-head.model-session cap))

(def (unregister-decision-head-model-session-capability!)
  (unregister-capability-slice! 'decision-head.model-session))

(def (active-decision-head-model-session-capability)
  (active-capability-slice 'decision-head.model-session))

(def (with-decision-head-model-session-capability cap thunk)
  (unless (decision-head-model-session-capability? cap)
    (error "with-decision-head-model-session-capability: expected DecisionHeadModelSessionCap." cap))
  (with-capability-slice 'decision-head.model-session cap thunk))

(def (%require-dh-session-cap op-name)
  (or (active-capability-slice 'decision-head.model-session)
      (error (string-append (symbol->string op-name)
                            ": DecisionHeadModelSessionCap. not registered (load models/mtl-graph/dsl)"))))

(def (dh-session-tok-encode-list tok text)
  ((.@ (%require-dh-session-cap 'dh-session-tok-encode-list) tok-encode-list) tok text))

(def (dh-session-encode-chat-tokens sess wire-text (enable-thinking? #t))
  ((.@ (%require-dh-session-cap 'dh-session-encode-chat-tokens) encode-chat-tokens)
   sess wire-text enable-thinking?))

(def (dh-session-begin-chat-ex! sess wire-text (enable-thinking? #t))
  ((.@ (%require-dh-session-cap 'dh-session-begin-chat-ex!) begin-chat-ex!)
   sess wire-text enable-thinking?))

(def (dh-session-begin-chat-with-prefix! sess prefix-toks wire-text (enable-thinking? #t))
  ((.@ (%require-dh-session-cap 'dh-session-begin-chat-with-prefix!) begin-chat-with-prefix!)
   sess prefix-toks wire-text enable-thinking?))

(def (dh-session-forward-hidden! sess toks)
  ((.@ (%require-dh-session-cap 'dh-session-forward-hidden!) forward-hidden!) sess toks))

(def (dh-session-read-hidden-f32! sess out-f32 row)
  ((.@ (%require-dh-session-cap 'dh-session-read-hidden-f32!) read-hidden-f32!) sess out-f32 row))

(def (dh-session-blit-hidden-to-buf-async! sess row dst-buf dst-byte-off)
  ((.@ (%require-dh-session-cap 'dh-session-blit-hidden-to-buf-async!) blit-hidden-to-buf-async!)
   sess row dst-buf dst-byte-off))

(def (dh-session-hidden-size sess)
  ((.@ (%require-dh-session-cap 'dh-session-hidden-size) hidden-size) sess))

(def (dh-session-gdn-pool sess)
  ((.@ (%require-dh-session-cap 'dh-session-gdn-pool) gdn-pool) sess))

(def (dh-session-reset! sess)
  ((.@ (%require-dh-session-cap 'dh-session-reset!) reset!) sess))
