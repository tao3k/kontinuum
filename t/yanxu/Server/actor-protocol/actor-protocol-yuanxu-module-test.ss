;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (only-in :clan/poo/type element?)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/interface ap.))
(export actor-protocol-yuanxu-module-test)

(def actor-protocol-yuanxu-module-test
  (test-suite "Server.ActorProtocol Yuanxu POO Contract & Feature Refinement"
    (test-case "ActorProtocolProto. inherits Shannon + EpistemicEnvelope and refines all 4 actor features"
      (check (ap.actor-protocol-admissible?) => #t)
      (check (element? ap.ActorProtocolScopeType (.@ (.@ ap.ActorProtocol core) exports)) => #t)
      (check (ap.actor-protocol-enabled-features) => '(epistemic-control bucket-zero-gossip staging-transport epistemic-federation))
      (check (object? (.@ ap.ActorProtocolWithFeatures. epistemic-control)) => #t)
      (check (object? (.@ ap.ActorProtocolWithFeatures. bucket-zero-gossip)) => #t)
      (check (object? (.@ ap.ActorProtocolWithFeatures. staging-transport)) => #t)
      (check (object? (.@ ap.ActorProtocolWithFeatures. epistemic-federation)) => #t)
      (check (ap.actor-quorum-reached? 2 3) => #t)
      (check (ap.actor-quorum-reached? 1 3) => #f))))
