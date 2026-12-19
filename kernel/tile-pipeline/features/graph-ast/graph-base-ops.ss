;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure homoiconic c-ast facade for Metal 3 B=1 ops & SSM/HC/PLE/GDN (ZERO raw MSL strings).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/base-transformer-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/base-reduce-and-mtp-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/base-hc-ssm)

(export emit-graph-base-ops-ast
        emit-graph-base-ssm-ast)

(def (emit-graph-base-ops-ast)
  (append (emit-base-transformer-ops-ast) (emit-base-reduce-and-mtp-ops-ast)))
(def (emit-graph-base-ssm-ast)
  (append (emit-base-hc-ssm-ast)))
