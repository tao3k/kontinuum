;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../epistemic-frontier-kernels.ss")

(export epistemic-frontier-kernels-feature EnableEpistemicFrontierKernels)

(.def epistemic-frontier-kernels-feature
  feature: 'epistemic-frontier-kernels
  implementation: 'pure-gambit-zero-ffi-ceilings-7-to-15-kernels
  (EpistemicFrontierKernels. := EpistemicFrontierKernels.)
  (graph-diff-wave-admit := graph-diff-wave-admit)
  (cartridge-admission-decision := cartridge-admission-decision)
  (depth-adaptive-exit-safe? := depth-adaptive-exit-safe?)
  (unsat-core-clause-admissible? := unsat-core-clause-admissible?)
  (byzantine-packet-admit-decision := byzantine-packet-admit-decision)
  (verifier-tactic-admit-decision := verifier-tactic-admit-decision)
  (godelian-epoch-advance := godelian-epoch-advance)
  (silicon-tile-certified? := silicon-tile-certified?)
  (reversible-cone-store-create := reversible-cone-store-create)
  (reversible-apply-delta! := reversible-apply-delta!)
  (reversible-rewind-cone! := reversible-rewind-cone!)
  (semantic-residual-transport-admit? := semantic-residual-transport-admit?))

(def (EnableEpistemicFrontierKernels (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-frontier-kernels := epistemic-frontier-kernels-feature)))
