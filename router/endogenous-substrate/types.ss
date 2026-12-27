;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/endogenous-substrate/types
;;; Module:    Router.endogenous-substrate (Top-Level Substrate-Native Router Plane)
;;;
;;; Typed Records & Sealed Scope Contract for Zero-Hardcoding Multilingual &
;;; Multimodal Continuous Hidden Probing and 256-Bit Centered Spectral Holograms (< 400 LOC).

(import (only-in :clan/poo/object .cc object?)
        (only-in :clan/poo/type define-type Type. Record)
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency)

(export
  (struct-out spectral-expert-hologram)
  (struct-out endogenous-substrate-router)
  RouterProtoType
  RouterProcedureType
  EndogenousSubstrateRouterScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct spectral-expert-hologram
  ((sig-u64       : :u64vector)
   (layer-experts : :vector)
   (utility-x100  : :fixnum)
   (last-gen      : :fixnum)
   (cjk-observed? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/router#spectral-expert-hologram)

(defstruct endogenous-substrate-router
  ((proto              : :t)
   (moe-bank           : intent-moe-bank)
   (slab-store         : :t)
   (probe-layers       : :fixnum)
   (ring-cap           : :fixnum)
   (match-ratio-pct    : :fixnum)
   (d-base-ema         : :fixnum)
   (d-base-floor       : :fixnum)
   (aging-half-life    : :fixnum)
   (min-margin-bp      : :fixnum)
   (generation         : :fixnum)
   (holograms          : :vector)
   (holo-count         : :fixnum)
   (holo-head          : :fixnum)
   (last-sig256        : :u64vector)
   (active-subgoal-map : :t)
   (turns-routed       : :fixnum)
   (hologram-recalls   : :fixnum)
   (freeze-protections : :fixnum)
   (causal-unloads     : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/router#endogenous-substrate-router)

(define-type (RouterProtoType @ Type.) .element?: object?)
(define-type (RouterProcedureType @ Type.) .element?: procedure?)

(define-type EndogenousSubstrateRouterScopeType
  (.cc (Record EndogenousSubstrateRouterProto.:          [RouterProtoType]
               endogenous-substrate-router-metrics:      [RouterProcedureType]
               reset-endogenous-substrate-router-metrics!: [RouterProcedureType]
               create-endogenous-substrate-router:       [RouterProcedureType]
               router-compute-centered-spectral-sig256:  [RouterProcedureType]
               router-spectral-sig256-hamming:           [RouterProcedureType]
               router-spectral-neighborhood-match?:      [RouterProcedureType]
               router-age-expert-utility-x100:           [RouterProcedureType]
               router-probe-shallow-multimodal-hidden!:  [RouterProcedureType]
               router-infer-endogenous-experts:          [RouterProcedureType]
               router-record-deep-coactivation!:         [RouterProcedureType]
               router-recertify-endogenous-policy!:      [RouterProcedureType])
       identity: 'router/endogenous-substrate/scope
       sealed: #t))
