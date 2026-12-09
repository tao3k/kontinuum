;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../byzantine-epistemic-mesh.ss")

(export byzantine-epistemic-mesh-feature EnableByzantineEpistemicMesh)

(def %mesh-engine ByzantineEpistemicMeshEngine.)

(.def byzantine-epistemic-mesh-feature
  feature: 'byzantine-epistemic-mesh
  implementation: 'super-byzantine-still-bitset-crdt-seqlock-mesh
  ByzantineEpistemicMeshEngine.: %mesh-engine)

(def (EnableByzantineEpistemicMesh (inherited :~ object?))
  (.mix (.o byzantine-epistemic-mesh: byzantine-epistemic-mesh-feature)
        inherited))
