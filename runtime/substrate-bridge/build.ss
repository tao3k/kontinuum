;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.SubstrateBridge`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("blind-gpu-device-adapter"
        "dispatch-residency-governor"
        "execution-residency-platforms"
        "host-os-probe"
        "hybrid-compute-offload-router"
        "interface"
        "memory-floor-governor"
        "memory-floor-reclaim"
        "moe-exfold-tripath"
        "objects"
        "platform-catalog"
        "profile-bundle"
        "residency-headroom"
        "shm-slab-engine"
        "simd-kernels"
        "slice-residency-governor"
        "substrate-bridge"
        "types"
        "sparse-expert-residency"
        "emmu-slab-storage"
        "execution-residency-governor"
        "emmu-slab-arena")))
