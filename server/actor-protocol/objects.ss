;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'actor-protocol)
(def module-runtime-plane 'true-smp)
(def library-roots '("serve-ensemble" "cluster-router" "epistemic-mmu" "branch-steal-mesh" "silicon-concurrency" "adaptive-actor-plan" "adaptive-actor-supervisor" :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor "serving-convergence-actor"))
