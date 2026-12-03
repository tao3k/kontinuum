;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/models/profile/binding-core)
(export models-qwen35-test)

(def models-qwen35-test
  (test-suite "Models.qwen35"
    (test-case "Qwen35Profile. satisfies ModelProfileContract + lowers deterministic binding table"
      (let* ((qmod  (.get Models qwen35))
             (prof  (.get qmod Qwen35Profile.))
             (tbl   ((.get qmod qwen35-weight-binding-table)))
             (packed (pack-weight-binding-entries-u8 (compiled-weight-binding-table-entries tbl))))
        (check (.@ prof profile-id) => 'qwen35-27b-ptq1)
        (check (.@ prof n-layers) => 64)
        (check (.@ prof hidden-dim) => 5120)
        (check (.@ prof ssm-slot-bytes) => 44826624)
        (check (.@ prof default-rope-neox?) => #t)
        (check (.@ prof ssm-q-scale-inv-sqrt?) => #t)
        (check (validate-compiled-weight-binding-table tbl) => '())
        (check (u8vector-length packed) => (* (length (compiled-weight-binding-table-entries tbl))
                                              +wbt-wire-entry-size+))))))
