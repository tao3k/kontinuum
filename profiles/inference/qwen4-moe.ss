;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Modular POO Profile for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`,
;;; HF SHA 849378c8, ADR-0073):
;;;   Adding or removing a model family requires ONLY adding or removing this
;;;   one declarative Scheme file (`qwen4-moe.ss`, zero extra Yuanxu subdomains).

(import (only-in :clan/poo/object .def .@ .call)
        "configs.ss")

(export Qwen4MoeModelProfile.
        Qwen4MoeMxfp4ModelProfile.
        Qwen4MoePtq1ModelProfile.
        Qwen4MoeSpecProfile.
        qwen4-moe-profile-lowered
        qwen4-moe-spec-profile-lowered)

;; Canonical Qwen/Qwen4-35B-A3B (`Q4_0`) POO ModelProfile:
;;   40L = 10 x (3 GDN + 1 QSA), H=2048, 16Q/2KV (d=256), 256 routed experts
;;   (Top-8, d_exp=512) + 1 shared expert, 4-stream HC (lr=256), single-layer
;;   `layers.1` PLE cold-strata (<= 256 MiB Zipf hot cap), 1L native MTP.
(.def (Qwen4MoeModelProfile. @ ModelProfile.)
  profile-id: 'qwen4-35b-a3b-moe
  family: 'qwen4-moe
  state-kind: 'ssm-snapshot
  decoupled-ssm?: #t
  ssm-slot-bytes: 11534336
  kv-block-bytes: 131072
  n-layers: 40
  weight-dtype: 'q4_0
  prefix-publish-policy: 'exact-boundary
  tier3-cartridge-mode: 'kslab-plus-kssm
  default-spec-window: 6
  default-prefill-chunk: 512
  ;; Modular Qwen4-MoE capability slots (delegated via `ModelRuntimeConfigContract`):
  hidden-dim: 2048
  n-heads: 16
  n-kv-heads: 2
  head-dim: 256
  vocab-size: 248320
  hc-count: 4
  hc-lowrank: 256
  zero-centered-rmsnorm?: #t
  ple-layer-ids: '(1)
  ple-head-dim: 128
  ple-seed: 1234
  ple-hot-cap-mb: 256
  qsa-compress-ratio: 4
  qsa-indexer-heads: 4
  qsa-indexer-dim: 128
  qsa-block-budget: 512
  qsa-sink-blocks: 4
  qsa-local-blocks: 32
  n-routed-experts: 256
  n-experts-per-tok: 8
  moe-ffn-dim: 512
  shared-ffn-dim: 512
  has-mtp-head?: #t
  mtp-layers: 1)

;; Quantization variants via 2-line POO prototype inheritance:
(.def (Qwen4MoeMxfp4ModelProfile. @ Qwen4MoeModelProfile.)
  profile-id: 'qwen4-35b-a3b-moe-mxfp4
  weight-dtype: 'mxfp4)

(.def (Qwen4MoePtq1ModelProfile. @ Qwen4MoeModelProfile.)
  profile-id: 'qwen4-35b-a3b-moe-ptq1
  weight-dtype: 'ptq1_0)

;; C1-hardened Qwen4-MoE speculative policy profile (dynamic W* <= 6 bounded by
;; unique-expert DRAM break-even + PLE prefetch burst queue cap):
(.def (Qwen4MoeSpecProfile. @ HybridSsmSpecProfile.)
  profile-id: 'qwen4-moe-mtp-spec
  max-w: 6
  default-window: 6
  max-window: 6
  ssm-ring-max-mib: 256
  w-candidates: '(2 4 6)
  max-verify-rows: 64
  ple-prefetch-q-cap: 16
  moe-unique-expert-cap: 24)

(def (qwen4-moe-profile-lowered (prof Qwen4MoeModelProfile.))
  (.call prof .lower))

(def (qwen4-moe-spec-profile-lowered)
  (.call Qwen4MoeSpecProfile. .lower))
