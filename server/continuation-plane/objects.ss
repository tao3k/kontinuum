;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'continuation-plane)
(def module-runtime-plane 'actor-plane)
(def library-roots '("prefill-coalescer" "continuation-vm" "device-span-wave-actuator" "device-graph-span-bridge" "rollback-engine"))
