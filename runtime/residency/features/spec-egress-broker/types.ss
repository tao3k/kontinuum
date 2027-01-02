;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +spec-egress-broker)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpecEgressBrokerIface)
  ResidencySpecEgressBrokerFeatureContract)

(interface SpecEgressBrokerIface
  (stream-tail-count)
  (metrics)
  (discard-stream-tail! rid)
  (clear-stream-tails!))

(def ResidencySpecEgressBrokerFeatureContract
  (make-feature-scope-contract
    'residency/spec-egress-broker-feature
    'spec-egress-broker
    'residency-spec-egress-broker
    'concurrency-actor-post-token-egress-broker))
