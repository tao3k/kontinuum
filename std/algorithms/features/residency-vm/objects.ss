;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/residency-vm)
(export StdResidencyVmExports EnableStdResidencyVm)

(def StdResidencyVmExports
  (.o (feature := 'residency-vm)
      (implementation := 'demand-paged-qsbr-lfu-lru-residency-governor)
      (prototype := DemandPagedResidencyGovernor.)
      (create := residency-vm-create)
      (close! := residency-vm-close!)
      (attach-shard! := residency-vm-attach-shard!)
      (register-slot! := residency-vm-register-slot!)
      (admit-slot! := residency-vm-admit-slot!)
      (reclaim-cold! := residency-vm-reclaim-cold!)
      (set-budget! := residency-vm-set-budget!)
      (slot-resident-bytes := residency-vm-slot-resident-bytes)
      (stats! := residency-vm-stats!)))

(def (EnableStdResidencyVm (inherited :~ object?))
  (.o (:: self inherited)
      (residency-vm := StdResidencyVmExports)))
