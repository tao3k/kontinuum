;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Causal Expert Analyzer Capability Slice
;;; (`std/contracts/causal-expert-analyzer-capability.ss`).
;;;
;;; Replaces the unsynchronized mutable `*causal-expert-analyzer-hook*` global
;;; in `runtime/wavefront/causal-spec.ss` with Kontinuum's native `:clan/poo/mop`
;;; capability protocol docked by `runtime/wavefront/expert-trigger.ss`.
;;;
;;; Proven in `RuntimeDiMopAndBuildSpecSafety.lean` (Theorems 1, 4) and
;;; `runtime_di_mop_and_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  CausalExpertAnalyzerContract
  CausalExpertAnalyzerCap.
  make-causal-expert-analyzer-capability
  causal-expert-analyzer-capability?
  register-causal-expert-analyzer-capability!
  unregister-causal-expert-analyzer-capability!
  active-causal-expert-analyzer-capability
  with-causal-expert-analyzer-capability
  invoke-causal-expert-analyzer-cap!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type CausalExpertAnalyzerContract
  (.mix (Record analyze-causal-experts: [ProcedureType])
        CapabilitySliceContract))

(.def (CausalExpertAnalyzerCap. self [CapabilitySliceBase.])
  feature-name: 'causal-expert-analyzer-capability
  slice-name:   'runtime.causal-expert-analyzer
  .contract:    CausalExpertAnalyzerContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype CausalExpertAnalyzerCap.)))
      (qualifier policy-append)
      '(clos-mop-causal-expert-analyzer
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-causal-expert-analyzer-capability (id : :symbol) %analyze-causal-experts)
  (let ((cap (.mix (.o provider-id:            id
                       registered?:            #t
                       analyze-causal-experts: %analyze-causal-experts)
                   CausalExpertAnalyzerCap.)))
    (.call cap .validate!)
    cap))

(def (causal-expert-analyzer-capability? x) => :boolean
  (capability-slice-instance? x CausalExpertAnalyzerCap.))

(def (register-causal-expert-analyzer-capability! cap)
  (unless (causal-expert-analyzer-capability? cap)
    (error "register-causal-expert-analyzer-capability!: expected CausalExpertAnalyzerCap." cap))
  (register-capability-slice! 'runtime.causal-expert-analyzer cap))

(def (unregister-causal-expert-analyzer-capability!)
  (unregister-capability-slice! 'runtime.causal-expert-analyzer))

(def (active-causal-expert-analyzer-capability)
  (active-capability-slice 'runtime.causal-expert-analyzer))

(def (with-causal-expert-analyzer-capability cap thunk)
  (unless (causal-expert-analyzer-capability? cap)
    (error "with-causal-expert-analyzer-capability: expected CausalExpertAnalyzerCap." cap))
  (with-capability-slice 'runtime.causal-expert-analyzer cap thunk))

(def (invoke-causal-expert-analyzer-cap! all-experts floor-experts pinned-experts
                                         causal-edges active-seeds retracted-seeds
                                         hot-stable fallback-fn)
  (let ((cap (active-capability-slice 'runtime.causal-expert-analyzer)))
    (if cap
      ((.@ cap analyze-causal-experts)
       all-experts floor-experts pinned-experts
       causal-edges active-seeds retracted-seeds hot-stable)
      (fallback-fn
        all-experts floor-experts pinned-experts
        causal-edges active-seeds retracted-seeds hot-stable))))
