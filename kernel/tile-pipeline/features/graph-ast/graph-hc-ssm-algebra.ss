;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure homoiconic c-ast facade for Metal 3 Batched HC/PLE & FP32 AMX Chunkwise WY GDN (ZERO raw MSL strings).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-pre
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-gdn-wy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-gdn-ser
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-mrow-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q2-eora-elastic-moe-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/latent-loop-bellman-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/vocab-quotient-lmhead-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sgpt-plasticity-tiles)

(export emit-graph-hc-ssm-ast)

(def (emit-graph-hc-ssm-ast (_hc-down-bn 16) (gdn-mode "chunkwise-wy"))
  (append (emit-hc-ssm-pre-ast)
          (if (string=? gdn-mode "chunkwise-wy")
            (emit-hc-ssm-gdn-wy-ast)
            (emit-hc-ssm-gdn-ser-ast))
          (emit-per-expert-sliced-moe-split-ind-tiles-ast)
          (emit-per-expert-sliced-moe-split-ind-mrow-tiles-ast)
          (emit-q2-eora-elastic-moe-tiles-ast)
          (emit-latent-loop-bellman-tiles-ast)
          (emit-vocab-quotient-lmhead-tiles-ast)
          (emit-sgpt-plasticity-tiles-ast)))
