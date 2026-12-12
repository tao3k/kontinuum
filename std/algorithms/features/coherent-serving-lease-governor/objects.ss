;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../coherent-serving-lease-governor.ss")

(export coherent-serving-lease-feature EnableCoherentServingLease)

(.def coherent-serving-lease-feature
  feature: 'coherent-serving-lease-governor
  implementation: 'single-still-slab-coherent-serving-lease-governor
  (CoherentServingLeaseEngine. := CoherentServingLeaseEngine.))

(def (EnableCoherentServingLease (inherited :~ object?))
  (.mix (.o coherent-serving-lease-governor: coherent-serving-lease-feature)
        inherited))
