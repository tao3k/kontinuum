;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +spine-migration)`
;;; (`runtime/wavefront/features/spine-migration/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpineMigrationIface)
  DecodeSpineMigrationFeatureContract)

(interface SpineMigrationIface
  (make-migrator sw layers slots initial-spine-vec cooldown stability)
  (evaluate-and-migrate! mig active-per-layer retracted-per-layer
                         floor-per-layer pinned-per-layer emergency?)
  (contract-admitted? anon-bytes copy-bytes peak-mtl-mb lean-thm-ok hyst-skips
                      mig-applied post-spine-hit-pct post-superblock-cbs max-ab nan-inf))

(def DecodeSpineMigrationFeatureContract
  (make-feature-scope-contract
    'decode/spine-migration-feature
    'spine-migration
    'decode-spine-migration
    'decode-ascent-hot-spine-migration-engine
    required-export-slot: 'spine-migration-iface))
