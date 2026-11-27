;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/kernel/tile-schedule/objects)
(export tile-schedule-test)

(def tile-schedule-test
  (test-suite "Kernel.tile-schedule"
    (test-case "synthesizes transitive Persistent Megakernel barriers, DAG acyclicity, and wave depths"
      (let* ((mod (.get Kernel tile-schedule))
             (tasks (list RMSNormTile. QKVProjectionTile. TreeAttentionTile. SSMStepTile.))
             (plan ((.get mod synthesize-megakernel-schedule) tasks)))
        (check (.@ plan backend-tier) => 'tier2-persistent-megakernel)
        (check (.@ plan deterministic-reduction?) => #t)
        (check (.@ plan acyclic?) => #t)
        (check (.@ plan task-count) => 4)
        (check (length (.@ plan barrier-edges)) => 4)
        (check (length (.@ plan execution-waves)) => 4)))))
