;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compatibility Re-Export Facade (`runtime/config/cli-bridge.ss`).
;;;
;;; New code should import:
;;;   - `:tao3k/kontinuum/runtime/config/active-snapshot` (lock-free atomic hot snapshots)
;;;   - `:tao3k/kontinuum/runtime/config/dynamic-config-cli` (`:std/cli/getopt` CLI handler)

(import "active-snapshot.ss"
        "dynamic-config-cli.ss")

(export
  (import: "active-snapshot.ss")
  (import: "dynamic-config-cli.ss"))
