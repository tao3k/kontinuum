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
        "epistemic-pipeline"
        "zerocopy-dense-router"
        "cegar-microslice-cbf"
        "bitplane-pager"
        "predictive-pager"
        "spectral-basis"
        "mesh-runtime"
        "mesh-emmu-cache"
        "mesh-emmu-feedback"
        "mesh-emmu-escape"
        "mesh-wormhole-attractor"
        "mesh-predictive-stress"
        "mesh-http-router"
        "universal-spectral-basis"
        "cross-model-emmu-transfer"
        "spectral-cluster-router"
        "paged-multiturn-bank"
        "multitenant-paged-stress"
        "online-compaction-stress"
        "packstore-integrity-guard"
        "packstore-ab-rotation"
        "packstore-restart-recovery"
        "packstore-daemon-lifecycle"
        "packstore-cloud-daemon"
        "packstore-observability-quota"
        "packstore-ratelimit-audit"
        "packstore-tenant-auth-policy"
        "standard-serving-protocol"
        "mesh-gateway"
        "idwr-mesh-serve")))
