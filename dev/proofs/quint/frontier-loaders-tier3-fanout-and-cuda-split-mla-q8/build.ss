;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec: '("types" "objects" "interface")))
