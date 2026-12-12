;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/server/emmu-kv-tiering-plane/objects
;;; Feature:   ServerEmmuKvProjection
;;;
;;; Pure metadata publication for `Server.emmu-kv-tiering-plane` (EMMU-KV server projection).
;;; Kept free of heavy runtime imports so cold Yuanxu discovery stays fast;
;;; POO server prototypes reside in `:tao3k/kontinuum/server/emmu-kv-tiering-plane/emmu-kv-server-plane`.

(export module-name
        module-runtime-plane
        kv-authority
        emmu-kv-features
        library-roots)

(def module-name 'emmu-kv-tiering-plane)
(def module-runtime-plane 'true-smp)
(def kv-authority 'emmu-kv)
(def emmu-kv-features
  '(kv-planner
    strata-residency
    fabric-session
    mesh-serving-sync-governor
    dram-residency))
(def library-roots
  '("emmu-kv-server-plane"
    "kv-tiering"
    "kv-disk-store"
    :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy
    "memory-governor"
    :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
    :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
    "prompt-prefix-cache"))
