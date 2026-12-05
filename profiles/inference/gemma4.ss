;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profiles for Google `Gemma-4`
;;; (`Gemma-4-26B-A4B` MoE + `Gemma-4-31B` Dense, zero C / Obj-C / Metal edits).

(import (only-in :clan/poo/object .def .@ .call .has?)
        (only-in :tao3k/kontinuum/models/profile/binding-core
                 +global-weight-bindings+ +common-layer-weight-bindings+
                 +gqa-weight-bindings+ +dense-ffn-weight-bindings+
                 +sparse-moe-weight-bindings+ compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss")

(export Gemma4Moe26BModelProfile.
        Gemma4Moe26BMxfp4ModelProfile.
        Gemma4Moe26BPtq1ModelProfile.
        Gemma4Dense31BModelProfile.
        Gemma4Dense31BMxfp4ModelProfile.
        Gemma4SpecProfile.
        gemma4-profile-lowered
        gemma4-spec-profile-lowered
        gemma4-weight-binding-table
        gemma4-plan-program)

(def +gemma4-moe-weight-bindings+
  (append +global-weight-bindings+ +common-layer-weight-bindings+
          +gqa-weight-bindings+ +sparse-moe-weight-bindings+))

(def +gemma4-dense-weight-bindings+
  (append +global-weight-bindings+ +common-layer-weight-bindings+
          +gqa-weight-bindings+ +dense-ffn-weight-bindings+))

;; Google Gemma-4-26B-A4B (`Q4_0`): 30L Hybrid Sliding/Global GQA + 128E Top-8 MoE.
(.def (Gemma4Moe26BModelProfile. @ ModelProfile.)
  profile-id: 'gemma4-26b-a4b-moe
  family: 'gemma4-moe
  state-kind: 'paged-kv
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 131072
  n-layers: 30
  weight-dtype: 'q4_0
  attention-kind: 'gqa
  ffn-kind: 'sparse-moe
  hidden-dim: 2816
  n-heads: 16
  n-kv-heads: 8
  head-dim: 256
  global-head-dim: 512
  sliding-window: 1024
  global-every: 6
  attention-k-eq-v?: #t
  has-qk-norm?: #t
  vocab-size: 262144
  n-routed-experts: 128
  n-experts-per-tok: 8
  moe-ffn-dim: 704
  shared-ffn-dim: 2112
  has-mtp-head?: #f
  mtp-layers: 0
  default-spec-window: 6
  default-prefill-chunk: 512
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-only
  weight-bindings: +gemma4-moe-weight-bindings+)

(.def (Gemma4Moe26BMxfp4ModelProfile. @ Gemma4Moe26BModelProfile.)
  profile-id: 'gemma4-26b-a4b-moe-mxfp4
  weight-dtype: 'mxfp4)

;; Ultra-low-RAM PTQ1.0 variant (~5.7 GB total memory envelope):
(.def (Gemma4Moe26BPtq1ModelProfile. @ Gemma4Moe26BModelProfile.)
  profile-id: 'gemma4-26b-a4b-moe-ptq1
  weight-dtype: 'ptq1_0)

;; Google Gemma-4-31B (`Q4_0`): 60L Hybrid Sliding/Global GQA + Dense SwiGLU.
(.def (Gemma4Dense31BModelProfile. @ ModelProfile.)
  profile-id: 'gemma4-31b-dense
  family: 'gemma4-dense
  state-kind: 'paged-kv
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 131072
  n-layers: 60
  weight-dtype: 'q4_0
  attention-kind: 'gqa
  ffn-kind: 'dense-swiglu
  hidden-dim: 5376
  n-heads: 32
  n-kv-heads: 16
  head-dim: 256
  global-head-dim: 512
  sliding-window: 1024
  global-every: 6
  attention-k-eq-v?: #t
  has-qk-norm?: #t
  vocab-size: 262144
  ffn-dim: 21504
  has-mtp-head?: #f
  mtp-layers: 0
  default-spec-window: 6
  default-prefill-chunk: 512
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-only
  weight-bindings: +gemma4-dense-weight-bindings+)

(.def (Gemma4Dense31BMxfp4ModelProfile. @ Gemma4Dense31BModelProfile.)
  profile-id: 'gemma4-31b-dense-mxfp4
  weight-dtype: 'mxfp4)

(.def (Gemma4SpecProfile. @ GqaCodeEditSpecProfile.)
  profile-id: 'gemma4-spec
  max-w: 6
  default-window: 6
  max-window: 6
  w-candidates: '(2 4 6)
  max-verify-rows: 128
  moe-unique-expert-cap: 32)

(def (gemma4-profile-lowered (prof Gemma4Moe26BModelProfile.))
  (.call prof .lower))

(def (gemma4-spec-profile-lowered)
  (.call Gemma4SpecProfile. .lower))

(def (gemma4-weight-binding-table (prof Gemma4Moe26BModelProfile.) (generation 1))
  (let* ((fkind   (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
         (def-wb  (if (eq? fkind 'sparse-moe)
                    +gemma4-moe-weight-bindings+
                    +gemma4-dense-weight-bindings+))
         (entries (if (.has? prof weight-bindings) (.@ prof weight-bindings) def-wb))
         (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'gqa))
         (mflags  (if (.has? prof wbt-meta-flags) (.@ prof wbt-meta-flags) 0)))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind (.@ prof state-kind) entries mflags generation)))

(def (gemma4-plan-program (prof Gemma4Moe26BModelProfile.)
                          (n-layers #f)
                          (backend 'apple-metal)
                          (require-0ulp? #t)
                          (regime 'mixed)
                          (generation 1))
  (let* ((nl    (if (and (fixnum? n-layers) (fx> n-layers 0)) n-layers (.@ prof n-layers)))
         (fkind (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
         (arch  (if (eq? fkind 'sparse-moe) 'gqa-moe 'gqa-qknorm)))
    (compile-plan-bytecode arch nl backend require-0ulp? regime generation #t)))
