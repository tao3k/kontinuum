;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/models/profile/binding-core
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode)
(export models-qwen35-test)

(def models-qwen35-test
  (test-suite "Models.qwen35"
    (test-case "Qwen35Profile. satisfies ModelProfileContract + lowers binding table & 64L unrolled Plan Bytecode"
      (let* ((qmod  (.get Models qwen35))
             (pmod  (.get Models profile))
             (prof  (.get qmod Qwen35Profile.))
             (tbl   ((.get qmod qwen35-weight-binding-table)))
             (lplan (.get pmod lower-model-plan))
             (plan  (lplan prof 64 'apple-metal #t 'mixed 1))
             (packed (pack-weight-binding-entries-u8 (compiled-weight-binding-table-entries tbl))))
        (check (.@ prof profile-id) => 'qwen35-27b-ptq1)
        (check (.@ prof n-layers) => 64)
        (check (.@ prof hidden-dim) => 5120)
        (check (.@ prof ssm-slot-bytes) => 44826624)
        (check (.@ prof default-rope-neox?) => #t)
        (check (.@ prof ssm-q-scale-inv-sqrt?) => #t)
        (check (validate-compiled-weight-binding-table tbl) => '())
        (check (u8vector-length packed) => (* (length (compiled-weight-binding-table-entries tbl))
                                              +wbt-wire-entry-size+))
        ;; P3: ONE Qwen35Profile. config lowers 64L unrolled Hybrid-SSM+GQA Plan Bytecode!
        (check (compiled-plan-n-layers plan) => 64)
        (check (compiled-plan-unrolled? plan) => #t)
        (check (compiled-plan-audit-0ulp? plan) => #t)
        (check (> (compiled-plan-fused-saved-ops plan) 0) => #t)
        (check (> (compiled-plan-op-count plan) 300) => #t)))))
