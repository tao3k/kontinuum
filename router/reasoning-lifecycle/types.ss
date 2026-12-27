;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/reasoning-lifecycle/types
;;; Module:    Router.reasoning-lifecycle (Top-Level Substrate-Native Router Plane)
;;;
;;; Typed Receipts & Sealed Scope Contract for Deliberative Speech-Act Residency
;;; Freeze, Counterfactual Clause Forking, and `<think>` Causal Subgoal Lifecycle (< 400 LOC).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        :tao3k/kontinuum/router/endogenous-substrate/types)

(export
  (struct-out reasoning-router-turn-receipt)
  (struct-out reasoning-subgoal-lookahead-receipt)
  ReasoningLifecycleRouterScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct reasoning-router-turn-receipt
  ((enforced-speech-act     : :symbol)
   (failed-closed-gate?     : :boolean)
   (residency-frozen?       : :boolean)
   (spectral-hologram-hit?  : :boolean)
   (spectral-hamming-dist   : :fixnum)
   (cjk-clause-detected?    : :boolean)
   (visual-tiles-fused      : :fixnum)
   (inferred-experts-by-lyr : :vector)
   (hot-reloaded-experts    : :fixnum)
   (evicted-task-experts    : :fixnum)
   (prepacked-sidecars      : :fixnum)
   (external-router-waves   : :fixnum)
   (speculative-gpu-bytes   : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/router#reasoning-router-turn-receipt)

(defstruct reasoning-subgoal-lookahead-receipt
  ((launched?               : :boolean)
   (selected-subgoal-id     : :string)
   (target-clause-id        : :fixnum)
   (reloaded-experts        : :fixnum)
   (inferred-experts-by-lyr : :vector)
   (speculative-gpu-bytes   : :fixnum)
   (reason                  : :symbol))
  transparent: #t final: #t id: tao3k/kontinuum/router#reasoning-subgoal-lookahead-receipt)

(define-type ReasoningLifecycleRouterScopeType
  (.cc (Record ReasoningLifecycleRouterProto.:             [RouterProtoType]
               reasoning-lifecycle-router-metrics:         [RouterProcedureType]
               reset-reasoning-lifecycle-router-metrics!:  [RouterProcedureType]
               router-route-utterance-turn!:               [RouterProcedureType]
               router-plan-and-prestage-think-subgoal!:    [RouterProcedureType]
               router-unload-think-clause-causal!:         [RouterProcedureType]
               router-make-ascent-think-effect-cap:        [RouterProcedureType]
               router-recertify-reasoning-lifecycle-policy!: [RouterProcedureType])
       identity: 'router/reasoning-lifecycle/scope
       sealed: #t))
