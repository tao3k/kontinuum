;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Profiles.Platforms`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("platform-profile"
        "platform-spec-contracts"
        "cuda-nvidia"
        "macos-apple-silicon"
        "tile-prototypes"
        "types"
        "funcs"
        "universal"
        "apple-silicon-pro"
        "cuda-tensor"
        "ascend-cube"
        "objects"
        "interface")))
