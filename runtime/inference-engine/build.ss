;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.InferenceEngine`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("bpe-snapshot-cache"
        "bpe-table-loader"
        "bpe-tokenizer"
        "tensor-wire-codec"
        "features/engine-state-index/types"
        "features/engine-state-index/objects"
        "features/engine-state-index/interface"
        "device-evaluator"
        "model-objects"
        "plan-policy"
        "execution-engine-protos"
        "block-isolated-kv-attention"
        "virtual-prefix-cot-align"
        "forward-row-scratch"
        "forward-kernels"
        "ssm-cot-clean-checkpoint"
        "model-formats"
        "metal-resident-kernels-ast"
        "metal-resident-attention-ast"
        "metal-resident-fp16-weights-ast"
        "metal-resident-moe-ast"
        "metal-resident-executor"
        "metal-resident-moe-pack"
        "metal-resident-superblocks"
        "batch-smp-pool"
        "metal-resident-tape-cache"
        "metal-resident-kv-mirror"
        "metal-resident-whole-model"
        "tiled-online-attention"
        "tiled-causal-gqa-chunk"
        "batch-causal-prefill"
        "batch-causal-ssm"
        "batch-gqa-attention"
        "batch-moe-row-shard"
        "batch-layer-major"
        "execution-engine-batch"
        "execution-engine"
        "execution-policy"
        "engine-runtime"
        "features/execution-policy/types"
        "features/execution-policy/objects"
        "features/execution-policy/interface"
        "features/execution-residency/types"
        "features/execution-residency/objects"
        "features/execution-residency/interface"
        "types"
        "objects"
        "interface")))
