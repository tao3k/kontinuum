;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.idwr-mesh`.
(.def Build
  defbuild-script:
  (.o spec:
      '("epoch-burst-decoder"
        "remote-moe-worker"
        "desktop-session"
        "gguf-tokenizer"
        "zerocopy-file-moe"
        "elastic-wavefront-moe"
        "spine-lda-wavefront"
        "ascent-spine-migration"
        "depth-width-wavefront"
        "zerocopy-head-and-breath"
        "epistemic-4d-pipeline"
        "zerocopy-dense-router"
        "cegar-microslice-cbf"
        "bitplane-pager"
        "predictive-pager"
        "spectral-basis"
        "unified-8d-runtime"
        "unified-8d-emmu-cache"
        "unified-8d-emmu-feedback"
        "unified-8d-emmu-escape"
        "unified-8d-wormhole-attractor"
        "unified-8d-predictive-stress"
        "mesh-http-router"
        "universal-spectral-basis"
        "unified-8d-gateway"
        "idwr-mesh-serve")))
