;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.oopp` (`(oopp +prefill +block-isolated-attention)`).
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "objects"
        "features/prefill/types"
        "features/prefill/prefill"
        "features/prefill/objects"
        "features/prefill/interface"
        "features/block-isolated-attention/types"
        "features/block-isolated-attention/attention"
        "features/block-isolated-attention/objects"
        "features/block-isolated-attention/interface"
        "interface")))
