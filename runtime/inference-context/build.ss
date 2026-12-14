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
        "features/org-gql-jump-materializer/interface")))
