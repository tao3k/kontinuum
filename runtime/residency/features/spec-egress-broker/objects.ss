;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +spec-egress-broker)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./broker.ss")

(export make-spec-egress-broker-iface
        ResidencySpecEgressBrokerExports
        EnableResidencySpecEgressBroker)

(defstruct spec-egress-broker-adapter () final: #t)
(defmethod {stream-tail-count spec-egress-broker-adapter} (lambda (_self) (fanout-post-stream-tail-count)))
(defmethod {metrics spec-egress-broker-adapter} (lambda (_self) (fanout-post-egress-metrics)))
(defmethod {discard-stream-tail! spec-egress-broker-adapter} (lambda (_self rid) (fanout-post-discard-stream-tail! rid)))
(defmethod {clear-stream-tails! spec-egress-broker-adapter} (lambda (_self) (fanout-post-clear-stream-tails!)))

(def (make-spec-egress-broker-iface)
  (SpecEgressBrokerIface (make-spec-egress-broker-adapter)))

(def ResidencySpecEgressBrokerExports
  (.o (feature := 'residency-spec-egress-broker)
      (implementation := 'concurrency-actor-post-token-egress-broker)
      (library := 'tao3k/kontinuum/runtime/residency/features/spec-egress-broker/interface)
      (spec-egress-broker-iface := (make-spec-egress-broker-iface))
      (fanout-post-egress-metrics := fanout-post-egress-metrics)
      (start-fanout-post-worker! := start-fanout-post-worker!)
      (stop-fanout-post-worker! := stop-fanout-post-worker!)))

(def (EnableResidencySpecEgressBroker (inherited :~ object?))
  (.o (:: self inherited)
      (spec-egress-broker := ResidencySpecEgressBrokerExports)))
