;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'continuation-plane)
(def module-runtime-plane 'true-smp)
(def library-roots '("continuation-vm" "effect-handlers" "serving-effects" "hole-dag-effects" "bitplane-fastweight-effects" "oopp-effect-handlers" "oopp-hybrid-wave-effects" "layer-stream-coherency" "rollback-engine"))
