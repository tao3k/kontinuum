;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure homoiconic c-ast facade for Metal 3 MoE coalescer, Vec4 c_small & Dual-sB AMX MoE (ZERO raw MSL strings).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-buckets-and-small
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-amx-and-lmhead)

(export emit-graph-moe-ast)

(def (emit-graph-moe-ast (csmall-cutoff 4) (amx-bm 16))
  (append (emit-moe-buckets-and-small-ast csmall-cutoff amx-bm) (emit-moe-amx-and-lmhead-ast)))
