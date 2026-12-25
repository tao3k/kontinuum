;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'host-os-governor)
      (owner-module := 'idwr-mesh)
      (requirement-id := "REQ-IDWR-26")
      (summary := "Live Darwin host_statistics64/sysctl governor & mmap/munmap reclaim")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (host-os-governor := FeatureExports)))
