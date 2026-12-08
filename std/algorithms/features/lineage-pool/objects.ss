;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/lineage-pool)
(export StdLineagePoolExports EnableStdLineagePool)

(def StdLineagePoolExports
  (.o (feature := 'lineage-pool)
      (implementation := 'ascent-calibrated-zero-ffi-lineage-pool-drafter)
      (prototype := LineagePoolDrafter.)
      (create := lineage-pool-create)
      (make-scratch := lineage-pool-make-scratch)
      (clear-all! := lineage-pool-clear-all!)
      (evict! := lineage-pool-evict!)
      (append! := lineage-pool-append!)
      (propose-ex! := lineage-pool-propose-ex!)
      (propose-ngram! := lineage-pool-propose-ngram!)
      (propose-tree! := lineage-pool-propose-tree!)
      (propose-tree-scratch! := lineage-pool-propose-tree-scratch!)
      (propose-vsync! := lineage-pool-propose-vsync!)
      (hits := lineage-pool-hits)
      (appends := lineage-pool-appends)
      (active-lineages := lineage-pool-active-lineages)
      (link-parent! := lineage-pool-link-parent!)
      (quarantine! := lineage-pool-quarantine!)
      (quarantined? := lineage-pool-quarantined?)
      (ancestors := lineage-pool-ancestors)
      (ascent-facts := lineage-pool-ascent-facts)
      (spec-propose-ngram! := spec-propose-ngram!)
      (spec-propose-tree! := spec-propose-tree!)))

(def (EnableStdLineagePool (inherited :~ object?))
  (.o (:: self inherited)
      (lineage-pool := StdLineagePoolExports)))
