;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu POO Root Prototype & Declarative Feature Assembly for `Server.ActorProtocol`
;;; (`server/actor-protocol/objects.ss`, `< 100 LOC`, pure `:clan/poo` + `Std.Contracts`).

(import (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.
                 EpistemicEnvelopeContractMixin.
                 engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly
                 feature-assembly-enabled-list
                 feature-assembly-enabled?)
        (prefix-in "./features/epistemic-control/objects.ss" ec.)
        (prefix-in "./features/bucket-zero-gossip/objects.ss" bzg.)
        (prefix-in "./features/staging-transport/objects.ss" st.)
        (prefix-in "./features/epistemic-federation/objects.ss" ef.)
        "./func.ss")

(export
  ActorProtocolProto.
  ActorProtocolWithFeatures.
  actor-protocol-admissible?
  actor-protocol-enabled-features
  actor-protocol-feature-enabled?
  (import: "./func.ss"))

(declare (block) (standard-bindings) (extended-bindings))

(.def (ActorProtocolProto. self
        [ShannonSourceChannelContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'server-actor-federation-protocol
  implementation-name: 'poo-two-sort-staging-actor-protocol
  zero-ulp-exact?:     #t
  substrate-id:        'universal-staging-ring-actor-mesh)

(def-feature-assembly ActorProtocolWithFeatures.
  base: ActorProtocolProto.
  enable:
    ((epistemic-control    (.o (refine := ec.EnableEpistemicControl))    #t)
     (bucket-zero-gossip   (.o (refine := bzg.EnableBucketZeroGossip))   #t)
     (staging-transport    (.o (refine := st.EnableStagingTransport))    #t)
     (epistemic-federation (.o (refine := ef.EnableEpistemicFederation)) #t)))

(def (actor-protocol-enabled-features) => :list
  (feature-assembly-enabled-list ActorProtocolWithFeatures.))

(def (actor-protocol-feature-enabled? (slot-name : :symbol)) => :boolean
  (feature-assembly-enabled? ActorProtocolWithFeatures. slot-name))

(def (actor-protocol-admissible?) => :boolean
  (and (engine-contract-admissible? ActorProtocolProto. #f)
       (actor-protocol-feature-enabled? 'epistemic-control)
       (actor-protocol-feature-enabled? 'bucket-zero-gossip)
       (actor-protocol-feature-enabled? 'staging-transport)
       (actor-protocol-feature-enabled? 'epistemic-federation)
       (object? ActorProtocolWithFeatures.)
       #t))
