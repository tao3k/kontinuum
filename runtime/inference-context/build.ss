;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.InferenceContext`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "objects"
        "lifecycle"
        "interface"
        "features/dynamic-parser-plugins/plugins"
        "features/dynamic-parser-plugins/types"
        "features/dynamic-parser-plugins/objects"
        "features/dynamic-parser-plugins/interface"
        "features/structural-kv-hit-lattice/lattice"
        "features/structural-kv-hit-lattice/types"
        "features/structural-kv-hit-lattice/objects"
        "features/structural-kv-hit-lattice/interface"
        "features/org-gql-jump-materializer/materializer"
        "features/org-gql-jump-materializer/types"
        "features/org-gql-jump-materializer/objects"
        "features/org-gql-jump-materializer/interface"
        "features/silicon-pyramidal-bridge/types"
        "features/silicon-pyramidal-bridge/hit-lattice"
        "features/silicon-pyramidal-bridge/subspace-bounds"
        "features/silicon-pyramidal-bridge/pyramidal-index"
        "features/silicon-pyramidal-bridge/residency-resonance"
        "features/silicon-pyramidal-bridge/silicon-bridge"
        "features/silicon-pyramidal-bridge/parser-plugin-bridge"
        "features/silicon-pyramidal-bridge/causal-mvcc-ascent"
        "features/silicon-pyramidal-bridge/org-gql-jump"
        "features/silicon-pyramidal-bridge/objects"
        "features/silicon-pyramidal-bridge/interface")))
