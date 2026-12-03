;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Qwen3.5 / Qwen3.8-27B Hybrid Gated DeltaNet POO Config
;;; (`models/qwen35/objects.ss`). One single POO config object satisfies:
;;;   - `ModelSpecContract` (`Models.spec`)
;;;   - `ModelProfileContract` (`Models.profile` -> C11 `kont_weight_binding_table_t`)
;;;   - `ModelRuntimeConfigContract` (`Profiles.inference-profiles` -> `ProfileBundle.`)
(import (only-in :clan/poo/object .def)
        "../hybrid-ssm/objects.ss"
        "../profile/binding-core.ss"
        "../profile/objects.ss")
(export Qwen35Profile.
        qwen35-weight-binding-table)

(.def (Qwen35Profile. @ [HybridDeltaNetGQASpec. ModelProfile.])
  profile-id: 'qwen35-27b-ptq1
  name: "Qwen3.5/3.8-27B-Hybrid-GDN"
  n-layers: 64
  hidden-dim: 5120
  n-heads: 24
  n-kv-heads: 4
  ffn-dim: 17408
  vocab-size: 248320
  weight-dtype: 'ptq1_0
  decoupled-ssm?: #t
  ssm-slot-bytes: 44826624
  kv-block-bytes: 2228224
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-plus-kssm
  default-rope-neox?: #t
  ssm-q-scale-inv-sqrt?: #t
  explicit-rope-policy?: #t
  explicit-ssm-q-scale?: #t)

(def (qwen35-weight-binding-table) => compiled-weight-binding-table
  (lower-model-profile Qwen35Profile. 1))
