;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published Core POO Scope Object for `Runtime.substrate-actuators` DI Module (ADR-0097).

(import (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        (only-in "./blind-proof-kernel-adapter.ss"
                 dock-formal-proof-kernel-capability!
                 proof-kernel-native-leanpoo-loaded?))

(export SubstrateActuatorsExports.)

(def SubstrateActuatorsExports.
  (.o (library := 'tao3k/kontinuum/runtime/substrate-actuators/interface)
      (substrate-caps-valid? := substrate-caps-valid?)
      (active-substrate-caps := active-substrate-caps)
      (substrate-framework-boundary-admissible? := substrate-framework-boundary-admissible?)
      (substrate-has-i8mm? := substrate-has-i8mm?)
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
      (substrate-has-emmu-metal-async-ffn? := substrate-has-emmu-metal-async-ffn?)
      (dock-formal-proof-kernel-capability! := dock-formal-proof-kernel-capability!)
      (proof-kernel-native-leanpoo-loaded? := proof-kernel-native-leanpoo-loaded?)))
