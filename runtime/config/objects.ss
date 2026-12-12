;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Clean object-layer facade for `Runtime.config`.
;;; Re-exports the single-authority governed dynamic configuration runtime,
;;; path/cold-slot guards, case-adaptive evolution driver, tear-free serving
;;; CLI bridge, and tracked CLOS-MOP governance coordinator.

(import "./config-guard.ss"
        "./dynamic-config.ss"
        "./config-evolution.ss"
        "./cli-bridge.ss"
        "./governed-reload.ss")

(export (import: "./config-guard.ss")
        (import: "./dynamic-config.ss")
        (import: "./config-evolution.ss")
        (import: "./cli-bridge.ss")
        (import: "./governed-reload.ss"))
