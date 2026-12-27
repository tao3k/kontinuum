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
        "dtype-bridge"
        "execution-policy"
        "features/engine-state-index/interface"
        "features/engine-state-index/objects"
        "features/engine-state-index/types"
        "features/execution-policy/interface"
        "features/execution-policy/types"
        "features/execution-residency/interface"
        "features/execution-residency/types"
        "interface"
        "objects"
        "types"
        "device-evaluator"
        "model-objects"
        "plan-policy"
        "execution-engine-protos"
        "edvm-manifold-state"
        "edvm-forward-manifold"
        "edvm-ssm-algebra"
        "edvm-ssm-manifold"
        "forward-kernels"
        "model-formats"
        "execution-engine-batch"
        "execution-engine"
        "engine-runtime"
        "features/execution-policy/objects"
        "features/execution-residency/objects")))
