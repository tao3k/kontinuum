;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.delta-strata`.
(.def Build
  defbuild-script:
  (.o spec:
      '("cartridge-plane"
        "incremental-witness"
        "lookahead-http"
        "lookahead-plane"
        "proof-audit"
        "rest"
        "subspace-wavefront"
        "timeline-binding"
        "trap-syscall"
        "epistemic-microkernel"
        "async-wave-frame"
        "async-microkernel-wave"
        "microkernel-serving"
        "unified-http-listener"
        "types"
        "objects"
        "interface")))
