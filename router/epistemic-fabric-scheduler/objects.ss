;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Re-export facade for `Router.epistemic-fabric-scheduler`.

(import "./types.ss"
        "./fabric-scheduler-ops.ss")

(export
  (import: "./types.ss")
  (import: "./fabric-scheduler-ops.ss"))
