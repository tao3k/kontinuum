;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Base Gerbil-POO Model Profile Config (`ModelProfile.`) + Contract-Checked
;;; Derivation & Zero-POO Lowering (`models/profile/objects.ss`).
;;;
;;; Concrete model configs (such as `models/qwen35/`) simply inherit
;;; `ModelProfile.` (and any existing `ModelSpec.` mixin), override only their
;;; differing config slots, satisfy `ModelProfileContract`, and lower straight
;;; to C11 `kont_weight_binding_table_t`.

(import (only-in :clan/poo/object .def .@ .mix object<-alist)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/types/object-contract diagnose)
        "../spec/objects.ss"
        "binding-core.ss"
        "types.ss")

(export ModelProfile.
        derive-model-profile
        lower-model-profile)

;; Base declarative POO config prototype: mixes cleanly with any `ModelSpec.`
;; (`LlamaSpec.`, `Qwen2Spec.`, `Qwen3Spec.`, `HybridDeltaNetGQASpec.`, `SparseMLAMoESpec.`),
;; and satisfies both `ModelProfileContract` and `ModelRuntimeConfigContract`.
(.def (ModelProfile. @ TransformerSpec.)
  profile-id: 'default
  ffn-kind: 'dense-swiglu
  weight-dtype: 'q4_0
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 294912
  prefix-publish-policy: 'block-aligned
  tier3-cartridge-mode: 'kslab-only
  default-spec-window: 4
  default-prefill-chunk: 512
  default-rope-neox?: #f
  ssm-q-scale-inv-sqrt?: #f
  force-q-gate?: #f
  explicit-rope-policy?: #f
  explicit-ssm-q-scale?: #f
  weight-bindings: +universal-default-weight-bindings+)

(def (model-profile-meta-flags cfg) => :fixnum
  (fxior
    (if (.@ cfg default-rope-neox?) +wbt-meta-rope-neox+ 0)
    (if (.@ cfg ssm-q-scale-inv-sqrt?) +wbt-meta-ssm-q-inv-sqrt+ 0)
    (if (.@ cfg force-q-gate?) +wbt-meta-force-q-gate+ 0)
    (if (.@ cfg explicit-rope-policy?) +wbt-meta-explicit-rope+ 0)
    (if (.@ cfg explicit-ssm-q-scale?) +wbt-meta-explicit-ssm-qs+ 0)))

;; Dynamic immutable config extension (for operators or self-tuning agents):
;; mixes `patch-alist` onto `base-cfg` and enforces `ModelProfileContract`.
(def (derive-model-profile base-cfg (patch-alist : :list))
  (unless (element? ModelProfileContract base-cfg)
    (error "Invalid base ModelProfile config" (diagnose ModelProfileContract base-cfg)))
  (let ((derived (.mix (object<-alist patch-alist) base-cfg)))
    (unless (element? ModelProfileContract derived)
      (error "Derived ModelProfile config violated contract" (diagnose ModelProfileContract derived)))
    derived))

;; Lower any `ModelProfileContract`-conforming POO config to zero-POO C11 wire table.
(def (lower-model-profile cfg (generation : :fixnum)) => compiled-weight-binding-table
  (unless (element? ModelProfileContract cfg)
    (error "Invalid ModelProfile config" (diagnose ModelProfileContract cfg)))
  (compile-weight-binding-table
    (.@ cfg profile-id)
    (.@ cfg attention-kind)
    (.@ cfg ffn-kind)
    (.@ cfg state-kind)
    (.@ cfg weight-bindings)
    (model-profile-meta-flags cfg)
    generation))
