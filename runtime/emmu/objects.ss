;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published Core POO Scope Object for independent `Runtime.emmu` DI Module (`ADR-0097`).

(import (only-in :clan/poo/object .o)
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/emmu/wave-executor)

(export EmmuExports.)

(def EmmuExports.
  (.o (library := 'tao3k/kontinuum/runtime/emmu/interface)
      (tier-cow-parent := +emmu-tier-cow-parent+)
      (tier-fast-elided := +emmu-tier-fast-elided+)
      (tier-fast-q4 := +emmu-tier-fast-q4+)
      (tier-mid-q8 := +emmu-tier-mid-q8+)
      (tier-slow-fp16 := +emmu-tier-slow-fp16+)
      (substrate-has-emmu-super32-attn? := substrate-has-emmu-super32-attn?)
      (substrate-has-emmu-strat-gdn-wy? := substrate-has-emmu-strat-gdn-wy?)
      (substrate-has-emmu-batched-super32? := substrate-has-emmu-batched-super32?)
      (substrate-has-emmu-neon-strat-codec? := substrate-has-emmu-neon-strat-codec?)
      (substrate-has-emmu-fused-pipeline? := substrate-has-emmu-fused-pipeline?)
      (substrate-has-emmu-fp16-kv-2d? := substrate-has-emmu-fp16-kv-2d?)
      (substrate-has-emmu-int8-i8mm-kv? := substrate-has-emmu-int8-i8mm-kv?)
      (substrate-has-emmu-mixed-kv-1024x? := substrate-has-emmu-mixed-kv-1024x?)
      (substrate-has-emmu-tier-migrate-overlap? := substrate-has-emmu-tier-migrate-overlap?)
      (substrate-has-emmu-merkle-hybrid? := substrate-has-emmu-merkle-hybrid?)
      (substrate-has-emmu-spec-tree-i8mm-gdn? := substrate-has-emmu-spec-tree-i8mm-gdn?)
      (substrate-has-emmu-metal-async-ffn? := substrate-has-emmu-metal-async-ffn?)))
