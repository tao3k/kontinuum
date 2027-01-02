;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/types
;;; Feature:   `(http-plane +l0-morphism-gateway)` — Types & POO prototype for
;;;            dual-epoch (`DRed` x `SI-Plasticity`) fenced `L0` Epistemic Morphism
;;;            TLB pre-interceptor on canonical OpenAI `/v1/chat/completions`.

(import (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.
                 ThermodynamicContinuumMixin.))

(export
  L0MorphismGatewayProto.
  (struct-out l0-morphism-gateway))

(declare (block) (standard-bindings) (extended-bindings))

(.def (L0MorphismGatewayProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:           'http-plane-l0-morphism-gateway
  implementation-name:    'dual-epoch-fenced-l0-epistemic-morphism-tlb
  zero-ulp-exact?:        #t
  substrate-id:           'host-l0-symbolic-morphism-tlb
  tau-cert-mnats-ceiling: 105
  max-tlb-entries:        2048)

(force-object L0MorphismGatewayProto.)

(defstruct l0-morphism-gateway
  (distiller
   live-dred-epoch-box
   live-plasticity-epoch-box
   tlb-entries
   hits-box
   cache-hits-box
   fresh-distills-box
   gpu-dispatches-box
   epoch-fenced-box
   last-hit-ns-box
   attached-peer-box
   fed-promoted-box
   fed-rejected-box
   fed-hits-box
   (max-entries : :fixnum)
   (tau-cert-mnats : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/server/http-plane#l0-morphism-gateway)
