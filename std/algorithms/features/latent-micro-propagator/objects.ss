;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator)
(export StdLatentMicroPropagatorExports EnableStdLatentMicroPropagator)

(def StdLatentMicroPropagatorExports
  (.o (feature := 'latent-micro-propagator)
      (implementation := 'embedding-free-rls-bigram-propagator-with-persistent-actor-overlap)
      (prototype := LatentMicroPropagatorBase.)
      (create := make-latent-propagator-core)
      (reset! := latent-propagator-reset!)
      (observe! := latent-propagator-observe-verified!)
      (propose-into! := latent-propagator-propose-into!)
      (propose := latent-propagator-propose)
      (select-spine := latent-propagator-select-prefix-spine)
      (launch-overlap! := latent-propagator-launch-overlap!)
      (join-overlap! := latent-propagator-join-overlap!)
      (close-overlap! := latent-propagator-close-overlap!)))

(def (EnableStdLatentMicroPropagator (inherited :~ object?))
  (.o (:: self inherited)
      (latent-micro-propagator := StdLatentMicroPropagatorExports)))
