;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'speculative-plane)
(def module-runtime-plane 'true-smp)
(def library-roots '("spec-egress-broker" "spec-prefix-admission" "spec-decode-step" "spec-batch" "self-spec" "spec-pipeline" :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors "spec-wave-cascade"))
