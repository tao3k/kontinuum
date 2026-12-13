;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.emmu-kv-tiering-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("emmu-kv-server-plane"
        "features/emmu-kv-projection/types"
        "types"
        "features/emmu-kv-projection/objects"
        "objects"
        "features/emmu-kv-projection/interface"
        "interface")))
