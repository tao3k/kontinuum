;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Kernel.tile-schedule`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("ascend-davinci-ub-cube-router"
        "ordered-egraph-cps-mimo"
        "funcs"
        "online-solver"
        "tile-descriptor-catalog"
        "tile-dispatch-solver"
        "graph-dag-analyzer")))
