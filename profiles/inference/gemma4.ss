;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular Model Profiles for Google `Gemma-4`
;;; (`Gemma-4-26B-A4B` MoE + `Gemma-4-31B` Dense, zero C / Obj-C / Metal edits).

(import (only-in :clan/poo/object .def .@ .call .has?)
        (only-in :tao3k/kontinuum/models/profile/binding-core
                 weight-binding-entry
                 +wflag-required+ +wflag-optional+ +wflag-tie-embed+
                 +wflag-force-f32+ +wflag-vector+ +wflag-alias+
                 +wbt-meta-rope-neox+ +wbt-meta-explicit-rope+
                 +wbt-meta-ffn-geglu+ +wbt-meta-attn-k-eq-v+
                 +wbt-meta-embed-sqrt-h+
                 +dense-ffn-weight-bindings+
                 compile-weight-binding-table)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 compile-plan-bytecode)
        "configs.ss"
        "headroom-overclock.ss")

(export Gemma4Moe26BModelProfile.
        Gemma4Moe26BMxfp4ModelProfile.
        Gemma4Moe26BPtq1ModelProfile.
        Gemma4Dense31BModelProfile.
        Gemma4Dense31BMxfp4ModelProfile.
        Gemma4SpecProfile.
        Gemma4MoeOverclockPolicy.
        Gemma4DenseOverclockPolicy.
        gemma4-profile-lowered
        gemma4-spec-profile-lowered
        gemma4-weight-binding-table
        gemma4-plan-program)

(def (%g4-wbe role flt tr flags gp sp)
  (weight-binding-entry role flt tr flags gp sp))

;; Official HuggingFace Google Gemma-4 4-RMSNorm sandwich + QK/V-norm layout (built lazily).
(def (%gemma4-common-weight-bindings)
  (list
    ;; Global tensors
    (%g4-wbe 'tok-embed      'global 'identity +wflag-required+
             "token_embd.weight" "model.embed_tokens.weight")
    (%g4-wbe 'rms-final      'global 'identity (fxior +wflag-required+ +wflag-vector+)
             "output_norm.weight" "model.norm.weight")
    (%g4-wbe 'lm-head        'global 'identity (fxior +wflag-optional+ +wflag-tie-embed+)
             "output.weight" "lm_head.weight")
    ;; 4-RMSNorm sandwich & attention output projection
    (%g4-wbe 'rms-att        'all-layers 'identity (fxior +wflag-required+ +wflag-vector+)
             "blk.%u.attn_norm.weight" "model.layers.%u.input_layernorm.weight")
    (%g4-wbe 'post-attn-norm 'all-layers 'identity (fxior +wflag-optional+ +wflag-vector+)
             "blk.%u.post_attention_norm.weight" "model.layers.%u.post_attention_layernorm.weight")
    (%g4-wbe 'rms-ffn        'all-layers 'identity (fxior +wflag-required+ +wflag-vector+)
             "blk.%u.pre_ffw_norm.weight" "model.layers.%u.pre_feedforward_layernorm.weight")
    (%g4-wbe 'rms-ffn        'all-layers 'identity (fxior +wflag-optional+ +wflag-vector+ +wflag-alias+)
             "blk.%u.ffn_norm.weight" "")
    (%g4-wbe 'post-ffn-norm  'all-layers 'identity (fxior +wflag-optional+ +wflag-vector+)
             "blk.%u.post_ffw_norm.weight" "model.layers.%u.post_feedforward_layernorm.weight")
    (%g4-wbe 'attn-o         'all-layers 'identity +wflag-required+
             "blk.%u.attn_output.weight" "model.layers.%u.self_attn.o_proj.weight")
    ;; Attention projections (`attn-v` optional on Global `K=V` layers) + QK/V-RMSNorm
    (%g4-wbe 'attn-q         'gqa-only 'identity +wflag-required+
             "blk.%u.attn_q.weight" "model.layers.%u.self_attn.q_proj.weight")
    (%g4-wbe 'attn-k         'gqa-only 'identity +wflag-required+
             "blk.%u.attn_k.weight" "model.layers.%u.self_attn.k_proj.weight")
    (%g4-wbe 'attn-v         'gqa-only 'identity +wflag-optional+
             "blk.%u.attn_v.weight" "model.layers.%u.self_attn.v_proj.weight")
    (%g4-wbe 'attn-q-norm    'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
             "blk.%u.attn_q_norm.weight" "model.layers.%u.self_attn.q_norm.weight")
    (%g4-wbe 'attn-k-norm    'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
             "blk.%u.attn_k_norm.weight" "model.layers.%u.self_attn.k_norm.weight")
    (%g4-wbe 'attn-v-norm    'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
             "blk.%u.attn_v_norm.weight" "model.layers.%u.self_attn.v_norm.weight")))

(def (%gemma4-moe-ffn-weight-bindings)
  (list
    (%g4-wbe 'moe-router     'moe-only 'identity (fxior +wflag-required+ +wflag-force-f32+)
             "blk.%u.ffn_gate_inp.weight" "model.layers.%u.mlp.gate.weight")
    (%g4-wbe 'moe-router     'moe-only 'identity (fxior +wflag-optional+ +wflag-force-f32+ +wflag-alias+)
             "" "model.layers.%u.router.proj.weight")
    (%g4-wbe 'moe-gate       'moe-only 'expert-3d-or-per-exp +wflag-required+
             "blk.%u.ffn_gate_exps.weight" "model.layers.%u.mlp.experts.gate_proj.weight")
    (%g4-wbe 'moe-gate       'moe-only 'expert-3d-or-per-exp (fxior +wflag-optional+ +wflag-alias+)
             "" "model.layers.%u.mlp.experts.%u.gate_proj.weight")
    (%g4-wbe 'moe-up         'moe-only 'expert-3d-or-per-exp +wflag-required+
             "blk.%u.ffn_up_exps.weight" "model.layers.%u.mlp.experts.up_proj.weight")
    (%g4-wbe 'moe-up         'moe-only 'expert-3d-or-per-exp (fxior +wflag-optional+ +wflag-alias+)
             "" "model.layers.%u.mlp.experts.%u.up_proj.weight")
    (%g4-wbe 'moe-gate-up    'moe-only 'expert-3d-or-per-exp +wflag-optional+
             "blk.%u.ffn_gate_up_exps.weight" "model.layers.%u.mlp.experts.gate_up_proj.weight")
    (%g4-wbe 'moe-down       'moe-only 'expert-3d-or-per-exp +wflag-required+
             "blk.%u.ffn_down_exps.weight" "model.layers.%u.mlp.experts.down_proj.weight")
    (%g4-wbe 'moe-down       'moe-only 'expert-3d-or-per-exp (fxior +wflag-optional+ +wflag-alias+)
             "" "model.layers.%u.mlp.experts.%u.down_proj.weight")
    (%g4-wbe 'moe-sh-gate    'moe-only 'identity +wflag-optional+
             "blk.%u.ffn_gate_shexp.weight" "model.layers.%u.mlp.gate_proj.weight")
    (%g4-wbe 'moe-sh-gate    'moe-only 'identity (fxior +wflag-optional+ +wflag-alias+)
             "blk.%u.ffn_gate.weight" "model.layers.%u.mlp.shared_experts.gate_proj.weight")
    (%g4-wbe 'moe-sh-up      'moe-only 'identity +wflag-optional+
             "blk.%u.ffn_up_shexp.weight" "model.layers.%u.mlp.up_proj.weight")
    (%g4-wbe 'moe-sh-up      'moe-only 'identity (fxior +wflag-optional+ +wflag-alias+)
             "blk.%u.ffn_up.weight" "model.layers.%u.mlp.shared_experts.up_proj.weight")
    (%g4-wbe 'moe-sh-down    'moe-only 'identity +wflag-optional+
             "blk.%u.ffn_down_shexp.weight" "model.layers.%u.mlp.down_proj.weight")
    (%g4-wbe 'moe-sh-down    'moe-only 'identity (fxior +wflag-optional+ +wflag-alias+)
             "blk.%u.ffn_down.weight" "model.layers.%u.mlp.shared_experts.down_proj.weight")))

(def (%gemma4-moe-weight-bindings)
  (append (%gemma4-common-weight-bindings) (%gemma4-moe-ffn-weight-bindings)))

(def (%gemma4-dense-weight-bindings)
  (append (%gemma4-common-weight-bindings) +dense-ffn-weight-bindings+))

(def +gemma4-wbt-meta-flags+
  (bitwise-ior +wbt-meta-rope-neox+
               +wbt-meta-explicit-rope+
               +wbt-meta-ffn-geglu+
               +wbt-meta-attn-k-eq-v+
               +wbt-meta-embed-sqrt-h+))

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
  resident-floor-mib: 5120
  has-mtp-head?: #f
  mtp-layers: 0
  default-spec-window: 6
  default-prefill-chunk: 512
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-only)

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
  resident-floor-mib: 5120
  rolling-cold-layers: 12
  has-mtp-head?: #f
  mtp-layers: 0
  default-spec-window: 6
  default-prefill-chunk: 512
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-only)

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

;; Model-level dynamic extensions of the hardware-blind `HeadroomOverclockEngine.`:
(.def (Gemma4MoeOverclockPolicy. @ MoeHeadroomOverclockPolicy.)
  profile-id: 'gemma4-26b-a4b-overclock-policy)

(.def (Gemma4DenseOverclockPolicy. @ DenseRollingFloorPolicy.)
  profile-id: 'gemma4-31b-dense-overclock-policy)

(def (gemma4-profile-lowered (prof Gemma4Moe26BModelProfile.))
  (.call prof .lower))

(def (gemma4-spec-profile-lowered)
  (.call Gemma4SpecProfile. .lower))

(def (gemma4-weight-binding-table (prof Gemma4Moe26BModelProfile.) (generation 1))
  (let* ((n-exp   (if (.has? prof n-routed-experts) (.@ prof n-routed-experts) 0))
         (fkind   (if (.has? prof ffn-kind)
                    (.@ prof ffn-kind)
                    (if (fx> n-exp 0) 'sparse-moe 'dense-swiglu)))
         (is-moe? (or (eq? fkind 'sparse-moe) (fx> n-exp 0)))
         (def-wb  (if is-moe?
                    (%gemma4-moe-weight-bindings)
                    (%gemma4-dense-weight-bindings)))
         (entries (if (.has? prof weight-bindings) (.@ prof weight-bindings) def-wb))
         (akind   (if (.has? prof attention-kind) (.@ prof attention-kind) 'gqa))
         (mflags  (if (.has? prof wbt-meta-flags)
                    (.@ prof wbt-meta-flags)
                    +gemma4-wbt-meta-flags+)))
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
