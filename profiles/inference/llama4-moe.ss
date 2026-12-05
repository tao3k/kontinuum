;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profile for `meta-llama/Llama-4-Scout-17B-16E`
;;; (GQA + QK-Norm + Sparse-MoE, zero C / Obj-C / Metal / kernel edits):
;;;   Adding or removing an open-source model family requires ONLY adding or
;;;   removing this declarative Scheme file under `profiles/inference/`.

(import (only-in :clan/poo/object .def .@ .call .has?)
        (only-in :tao3k/kontinuum/models/profile/binding-core
                 +global-weight-bindings+
                 +common-layer-weight-bindings+
                 +gqa-weight-bindings+
                 +sparse-moe-weight-bindings+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss")

(export Llama4MoeModelProfile.
        Llama4MoeF16ModelProfile.
        Llama4MoeMxfp4ModelProfile.
        Llama4MoeSpecProfile.
        llama4-moe-profile-lowered
        llama4-moe-spec-profile-lowered
        llama4-moe-weight-binding-table
        llama4-moe-plan-program)

;; Composable canonical Llama-4-Scout weight bindings (Global + Common + GQA + Sparse-MoE).
(def +llama4-moe-weight-bindings+
  (append +global-weight-bindings+
          +common-layer-weight-bindings+
          +gqa-weight-bindings+
          +sparse-moe-weight-bindings+))

;; Canonical Llama-4-Scout-17B-16E (`Q4_0`) ModelProfile:
;;   48L GQA (`40Q / 8KV`, `d=128`, `H=5120`, `V=202048`) + Sparse-MoE
;;   (16 routed experts Top-1 + 1 shared expert, `d_exp=8192`).
(.def (Llama4MoeModelProfile. @ ModelProfile.)
  profile-id: 'llama4-scout-17b-16e
  family: 'llama4-moe
  state-kind: 'paged-kv
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 131072
  n-layers: 48
  weight-dtype: 'q4_0
  attention-kind: 'gqa
  ffn-kind: 'sparse-moe
  hidden-dim: 5120
  n-heads: 40
  n-kv-heads: 8
  head-dim: 128
  vocab-size: 202048
  has-qk-norm?: #t
  n-routed-experts: 16
  n-experts-per-tok: 1
  moe-ffn-dim: 8192
  shared-ffn-dim: 8192
  has-mtp-head?: #f
  mtp-layers: 0
  default-spec-window: 6
  default-prefill-chunk: 512
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-only
  weight-bindings: +llama4-moe-weight-bindings+)

;; Quantization variants via 2-line prototype inheritance:
(.def (Llama4MoeF16ModelProfile. @ Llama4MoeModelProfile.)
  profile-id: 'llama4-scout-17b-16e-f16
  weight-dtype: 'f16)

(.def (Llama4MoeMxfp4ModelProfile. @ Llama4MoeModelProfile.)
  profile-id: 'llama4-scout-17b-16e-mxfp4
  weight-dtype: 'mxfp4)

;; Llama-4-Scout speculative policy profile (GQA Paged-KV COW + bounded expert budget):
(.def (Llama4MoeSpecProfile. @ GqaCodeEditSpecProfile.)
  profile-id: 'llama4-scout-spec
  max-w: 6
  default-window: 6
  max-window: 6
  w-candidates: '(2 4 6)
  max-verify-rows: 128
  moe-unique-expert-cap: 16)

(def (llama4-moe-profile-lowered (prof Llama4MoeModelProfile.))
  (.call prof .lower))

(def (llama4-moe-spec-profile-lowered)
  (.call Llama4MoeSpecProfile. .lower))

(def (llama4-moe-weight-binding-table (prof Llama4MoeModelProfile.) (generation 1))
  (let ((entries (if (.has? prof weight-bindings)
                   (.@ prof weight-bindings)
                   +llama4-moe-weight-bindings+))
        (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'gqa))
        (fkind   (if (.has? prof ffn-kind) (.@ prof ffn-kind) 'sparse-moe))
        (skind   (.@ prof state-kind))
        (mflags  (if (.has? prof wbt-meta-flags) (.@ prof wbt-meta-flags) 0)))
    (compile-weight-binding-table
      (.@ prof profile-id) akind fkind skind entries mflags generation)))

(def (llama4-moe-plan-program (prof Llama4MoeModelProfile.)
                              (n-layers #f)
                              (backend 'apple-metal)
                              (require-0ulp? #t)
                              (regime 'mixed)
                              (generation 1)
                              (qk-norm? 'from-profile))
  (let* ((nl  (if (and (fixnum? n-layers) (fx> n-layers 0)) n-layers (.@ prof n-layers)))
         (qk? (if (eq? qk-norm? 'from-profile)
                (if (.has? prof has-qk-norm?) (.@ prof has-qk-norm?) #t)
                (not (not qk-norm?)))))
    (compile-plan-bytecode 'gqa-moe nl backend require-0ulp? regime generation qk?)))
