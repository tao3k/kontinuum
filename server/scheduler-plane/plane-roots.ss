;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative runtime-residency module-closure root for `Server.scheduler-plane`.
;;; All server logic modules now live directly inside their own Yuanxu subpackages
;;; (`delta-strata`, `scheduler-plane`, `emmu-kv-tiering-plane`, `continuation-plane`,
;;; `speculative-plane`, `smp-plane`, `epistemic-plane`, `http-plane`).
(import :tao3k/kontinuum/runtime/residency/emmu-slab-quant-codecs
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/residency/delta-strata-fingerprint
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix
        :tao3k/kontinuum/runtime/residency/policy-spec-tree-bridge
        :tao3k/kontinuum/runtime/residency/policy-device-async-bridge
        :tao3k/kontinuum/runtime/residency/policy-batched-tree-epistemic-bridge
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-hybrid-bundle
        :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/epistemic-microkernel-policy
        :tao3k/kontinuum/runtime/residency/microkernel-cogov-async-policy
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy)
(export)
