;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +spine-migration)`.

(import (only-in :clan/poo/object .o object?)
        "./migration.ss")

(export DecodeSpineMigrationExports
        EnableDecodeSpineMigration)

(def DecodeSpineMigrationExports
  (.o (feature := 'decode-spine-migration)
      (implementation := 'decode-ascent-hot-spine-migration-engine)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/spine-migration/interface)
      (spine-migration-iface := (make-spine-migration-iface))
      (AscentSpineMigrator. := AscentSpineMigrator.)
      (make-migrator := make-ascent-spine-migrator)
      (evaluate-and-migrate! := ascent-spine-evaluate-and-migrate!)
      (contract-admitted? := idwr-ascent-spine-migration-admitted?)))

(def (EnableDecodeSpineMigration (inherited :~ object?))
  (.o (:: self inherited)
      (spine-migration := DecodeSpineMigrationExports)))
