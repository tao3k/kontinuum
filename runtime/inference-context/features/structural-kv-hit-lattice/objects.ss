;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Runtime.InferenceContext` Feature (`+structural-kv-hit-lattice`).

(import (only-in :clan/poo/object .def .o .mix)
        "./lattice.ss")

(export
  structural-kv-hit-lattice-feature
  EnableStructuralKvHitLattice)

(.def structural-kv-hit-lattice-feature
  feature: 'structural-kv-hit-lattice
  implementation: 'five-mode-non-prefix-structural-kv-lattice
  lattice: StructuralKvHitLattice.)

(def (EnableStructuralKvHitLattice scope)
  (.mix (.o structural-kv-hit-lattice: structural-kv-hit-lattice-feature)
        scope))
