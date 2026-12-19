;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +pareto-kdt-governor)`.

(import (only-in :clan/poo/object .o object?)
        "./governor.ss")

(export ResidencyParetoKdtGovernorExports
        EnableResidencyParetoKdtGovernor)

(def ResidencyParetoKdtGovernorExports
  (.o (feature := 'residency-pareto-kdt-governor)
      (implementation := 'residency-lockfree-pareto-kdt-segment-and-custody-governor)
      (library := 'tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/interface)
      (pareto-kdt-governor-iface := (make-pareto-kdt-governor-iface))
      (kdt-pack-gen-word := kdt-pack-gen-word)
      (kdt-word-custody := kdt-word-custody)
      (kdt-word-segs := kdt-word-segs)
      (kdt-word-gen := kdt-word-gen)
      (create-kdt-segment := create-kdt-segment)
      (create-pareto-kdt-table := create-pareto-kdt-table)
      (pareto-kdt-table-gen-word := pareto-kdt-table-gen-word)
      (pareto-kdt-table-active-segment := pareto-kdt-table-active-segment)
      (pareto-kdt-admit-candidate! := pareto-kdt-admit-candidate!)
      (pareto-kdt-switch-custody! := pareto-kdt-switch-custody!)
      (governor-snapshot := governor-snapshot)))

(def (EnableResidencyParetoKdtGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (pareto-kdt-governor := ResidencyParetoKdtGovernorExports)))
