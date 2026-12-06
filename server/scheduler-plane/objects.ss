;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'scheduler-plane)
(def module-runtime-plane 'true-smp)
(def library-roots '("scheduler-core" "spec-batch" "continuation-vm" "effect-handlers" "http-json" "causal-dispatch"))
