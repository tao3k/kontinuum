;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu `objects` role for `Runtime.config` (dynamic config + config evolution).
(import "dynamic-config.ss"
        "config-evolution.ss")
(export (import: "dynamic-config.ss")
        (import: "config-evolution.ss"))
