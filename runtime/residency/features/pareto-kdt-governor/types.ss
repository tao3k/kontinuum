;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +pareto-kdt-governor)`
;;; (`runtime/residency/features/pareto-kdt-governor/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ParetoKdtGovernorIface)
  ResidencyParetoKdtGovernorFeatureContract)

(interface ParetoKdtGovernorIface
  (pack-gen-word custody segs gen)
  (word-custody w)
  (word-segs w)
  (word-gen w)
  (create-segment slot-id sram-bytes zero-ulp-ok? lat-us)
  (create-table backend init-segments require-audit?)
  (gen-word tbl)
  (active-segment tbl bucket)
  (admit-candidate! tbl bucket slot-id sram-bytes zero-ulp-ok? lat-us)
  (switch-custody! tbl require-audit?)
  (snapshot tbl))

(def ResidencyParetoKdtGovernorFeatureContract
  (make-feature-scope-contract
    'residency/pareto-kdt-governor-feature
    'pareto-kdt-governor
    'residency-pareto-kdt-governor
    'residency-lockfree-pareto-kdt-segment-and-custody-governor
    required-export-slot: 'pareto-kdt-governor-iface))
