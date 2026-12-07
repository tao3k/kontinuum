;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative module-closure root for `Server.scheduler-plane` so Yuanxu
;;; automatically projects top-level `server/` scheduler & algebraic-effect roots
;;; via `(.get Server __std-make-spec)` without relocating active files.
(import :tao3k/kontinuum/server/scheduler-core
        :tao3k/kontinuum/server/spec-batch
        :tao3k/kontinuum/server/continuation-vm
        :tao3k/kontinuum/server/effect-handlers
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/causal-dispatch
        :tao3k/kontinuum/server/cadence-evolution-bootstrap
        :tao3k/kontinuum/server/smp-quant
        :tao3k/kontinuum/server/oopp-effect-handlers
        :tao3k/kontinuum/server/oopp-hybrid-wave-effects
        :tao3k/kontinuum/runtime/residency/emmu-slab-quant-codecs
        :tao3k/kontinuum/runtime/residency/emmu-slab-demotion-governor
        :tao3k/kontinuum/runtime/residency/delta-strata-fingerprint
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix
        :tao3k/kontinuum/runtime/residency/policy-spec-tree-bridge
        :tao3k/kontinuum/runtime/residency/policy-metal-async-bridge
        :tao3k/kontinuum/runtime/residency/policy-batched-tree-epistemic-bridge
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-q8-codec
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-hybrid-bundle
        :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/residency/q2-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/epistemic-microkernel-policy
        :tao3k/kontinuum/runtime/residency/microkernel-8d-async-policy
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/server/delta-strata-http-framing
        :tao3k/kontinuum/server/delta-strata-rest
        :tao3k/kontinuum/server/delta-strata-pressure-policy
        :tao3k/kontinuum/server/delta-strata-sse-bridge
        :tao3k/kontinuum/server/delta-strata-cartridge-plane
        :tao3k/kontinuum/server/delta-strata-subspace-wavefront
        :tao3k/kontinuum/server/delta-strata-trap-syscall
        :tao3k/kontinuum/server/delta-strata-lookahead-http
        :tao3k/kontinuum/server/delta-strata-lookahead-plane
        :tao3k/kontinuum/server/delta-strata-epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata-async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata-microkernel-serving
        :tao3k/kontinuum/server/delta-strata-dag-sealing
        :tao3k/kontinuum/server/delta-strata-timeline-binding
        :tao3k/kontinuum/server/delta-strata-dag-effects
        :tao3k/kontinuum/server/delta-strata-proof-audit
        :tao3k/kontinuum/server/delta-strata-incremental-witness
        :tao3k/kontinuum/server/emmu-unified-serving-plane)
(export)
