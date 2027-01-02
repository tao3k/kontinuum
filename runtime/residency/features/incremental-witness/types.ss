;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +incremental-witness)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out IncrementalWitnessIface)
  ResidencyIncrementalWitnessFeatureContract)

(interface IncrementalWitnessIface
  (make-audit-cache max-entries)
  (audit-cache-stats cache)
  (audit-cache-clear! cache)
  (patch-dirty-cone audit-pre seed-keys digest-updater verify-against-rebuild?)
  (diff-snapshots src-left src-right domain-tag audit-cache))

(def ResidencyIncrementalWitnessFeatureContract
  (make-feature-scope-contract
    'residency/incremental-witness-feature
    'incremental-witness
    'residency-incremental-witness
    'residency-incremental-witness-dirty-cone-and-snapshot-diff-engine))
