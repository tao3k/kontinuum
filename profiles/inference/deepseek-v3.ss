;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profile for `deepseek-ai/DeepSeek-V3` (671B MLA +
;;; Sparse-MoE, zero C / Obj-C / Metal / kernel edits):
;;;   Adding or removing an open-source model family requires ONLY adding or
;;;   removing this declarative Scheme file under `profiles/inference/`.

(import (only-in :clan/poo/object .def .@ .call .has?)
        (only-in :tao3k/kontinuum/models/profile/binding-core
                 +global-weight-bindings+
                 +common-layer-weight-bindings+
                 +mla-weight-bindings+
                 +sparse-moe-weight-bindings+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss")

(export DeepSeekV3ModelProfile.
        DeepSeekV3Q4ModelProfile.
        DeepSeekV3Mxfp4ModelProfile.
        DeepSeekV3SpecProfile.
        deepseek-v3-profile-lowered
        deepseek-v3-spec-profile-lowered
        deepseek-v3-weight-binding-table
        deepseek-v3-plan-program)

;; Composable canonical DeepSeek-V3 weight bindings (Global + Common + MLA + Sparse-MoE).
(def +deepseek-v3-weight-bindings+
  (append +global-weight-bindings+
          +common-layer-weight-bindings+
          +mla-weight-bindings+
          +sparse-moe-weight-bindings+))

;; Canonical DeepSeek-V3 671B (`FP8_E4M3`) ModelProfile:
;;   61L MLA (`kv_lora_rank=512`, `qk_nope=128`, `qk_rope=64`) + Sparse-MoE
;;   (256 routed experts Top-8 + 1 shared expert, `d_exp=2048`), Sigmoid+Aux-Free
;;   routing bias, and 1L native MTP head.
(.def (DeepSeekV3ModelProfile. @ ModelProfile.)
  profile-id: 'deepseek-v3-671b-mla-moe
  family: 'deepseek-v3
  state-kind: 'mla-latent
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 65536
  n-layers: 61
  weight-dtype: 'fp8_e4m3
  attention-kind: 'mla
  ffn-kind: 'sparse-moe
  hidden-dim: 7168
  n-heads: 128
  n-kv-heads: 1
  head-dim: 128
  vocab-size: 129280
  kv-lora-rank: 512
  qk-nope-dim: 128
  qk-rope-dim: 64
  n-routed-experts: 256
  n-experts-per-tok: 8
  moe-ffn-dim: 2048
  shared-ffn-dim: 2048
  moe-routing-kind: 'sigmoid-bias
  has-mtp-head?: #t
  mtp-layers: 1
  default-spec-window: 4
  default-prefill-chunk: 512
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-only
  weight-bindings: +deepseek-v3-weight-bindings+)

;; Quantization variants via 2-line prototype inheritance:
(.def (DeepSeekV3Q4ModelProfile. @ DeepSeekV3ModelProfile.)
  profile-id: 'deepseek-v3-671b-mla-moe-q4
  weight-dtype: 'q4_0)

(.def (DeepSeekV3Mxfp4ModelProfile. @ DeepSeekV3ModelProfile.)
  profile-id: 'deepseek-v3-671b-mla-moe-mxfp4
  weight-dtype: 'mxfp4)

;; DeepSeek-V3 speculative policy profile (native 1L MTP + bounded unique-expert cap):
(.def (DeepSeekV3SpecProfile. @ GqaCodeEditSpecProfile.)
  profile-id: 'deepseek-v3-mtp-spec
  max-w: 4
  default-window: 4
  max-window: 4
  w-candidates: '(2 4)
  max-verify-rows: 64
  moe-unique-expert-cap: 32)

(def (deepseek-v3-profile-lowered (prof DeepSeekV3ModelProfile.))
  (.call prof .lower))

(def (deepseek-v3-spec-profile-lowered)
  (.call DeepSeekV3SpecProfile. .lower))

(def (deepseek-v3-weight-binding-table (prof DeepSeekV3ModelProfile.) (generation 1))
  (let ((entries (if (.has? prof weight-bindings)
                   (.@ prof weight-bindings)
                   +deepseek-v3-weight-bindings+))
        (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'mla))
        (fkind   (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
        (skind   (.@ prof state-kind))
        (mflags  (if (.has? prof wbt-meta-flags) (.@ prof wbt-meta-flags) 0)))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind skind entries mflags generation)))

(def (deepseek-v3-plan-program (prof DeepSeekV3ModelProfile.)
                               (n-layers #f)
                               (backend 'apple-metal)
                               (require-0ulp? #t)
                               (regime 'mixed)
                               (generation 1))
  (let* ((nl    (if (and (fixnum? n-layers) (fx> n-layers 0)) n-layers (.@ prof n-layers)))
         (akind (if (and (.has? prof attention-kind)
                         (eq? (.@ prof attention-kind) 'sparse-mla))
                  'mla-dsa-moe
                  'mla-moe)))
    (compile-plan-bytecode akind nl backend require-0ulp? regime generation #f)))
