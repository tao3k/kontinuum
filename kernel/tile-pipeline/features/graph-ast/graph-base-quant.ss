;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure homoiconic c-ast facade for Metal 3 quant helpers & B=1 GEMV (ZERO raw MSL strings).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/quant-dequant
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/base-gemv)

(export emit-graph-quant-helpers-ast
        emit-graph-base-gemv-ast)

(def (emit-graph-quant-helpers-ast)
  (append (emit-quant-dequant-ast)))
(def (emit-graph-base-gemv-ast)
  (append (emit-base-gemv-ast)))
