;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain Facade Re-Exporting `Std.Lease` Interfaces, Sealed Records,
;;; Conserved Resource Lease Ledger, Open CLOS-MOP Policies & Telemetry
;;; (`std/lease/objects.ss`).
;;;
;;; Strictly ZERO C/FFI imports; ZERO unsafe `Any`.

(import "types.ss"
        "ledger.ss")

(export
  (import: "types.ss")
  (import: "ledger.ss"))
