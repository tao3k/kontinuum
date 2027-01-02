;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.Evolution`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("device-eval-adapter"
        "features/probationary-distiller/distiller"
        "features/probationary-distiller/interface"
        "features/probationary-distiller/objects"
        "features/probationary-distiller/types"
        "interface"
        "objects"
        "quiescent-catalog-swap"
        "types")))
