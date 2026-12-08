;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel)
(export StdSphericalConeGumbelExports EnableStdSphericalConeGumbel)

(def StdSphericalConeGumbelExports
  (.o (feature := 'spherical-cone-gumbel-pruning)
      (implementation := 'cauchy-schwarz-spherical-cone-max-stable-gumbel-astar)
      (prototype := SphericalConeGumbelPruner.)
      (build-index := build-spherical-cone-index-from-rows)
      (upper-bounds := compute-cone-upper-bounds)
      (surviving-cones := select-surviving-cones-exact)
      (expand-cone := cone-expand-exact-gumbel-scores)))

(def (EnableStdSphericalConeGumbel (inherited :~ object?))
  (.o (:: self inherited)
      (spherical-cone-gumbel := StdSphericalConeGumbelExports)))
