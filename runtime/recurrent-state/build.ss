;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.RecurrentState`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("features/tier-block-pool/interface"
        "features/tier-block-pool/objects"
        "features/tier-block-pool/types"
        "interface"
        "types"
        "objects")))
