;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.WaveCompiler`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("dynamic-pipeline"
        "features/dynamic-pipeline/interface"
        "features/dynamic-pipeline/types"
        "features/gdn-chunk/interface"
        "features/gdn-chunk/types"
        "features/heterogeneous-glu/interface"
        "features/heterogeneous-glu/types"
        "features/int-matmul/interface"
        "features/int-matmul/types"
        "features/mixed-quant/interface"
        "features/mixed-quant/types"
        "features/vocab-head/interface"
        "features/vocab-head/types"
        "interface"
        "objects"
        "types"
        "features/dynamic-pipeline/objects"
        "gdn-chunk-wave-compiler"
        "wave-plan-compiler"
        "features/gdn-chunk/objects"
        "features/int-matmul/objects"
        "heterogeneous-wave-graph"
        "vocab-wave-compiler"
        "features/heterogeneous-glu/objects"
        "mixed-quant-layer-graph"
        "features/vocab-head/objects"
        "features/mixed-quant/objects")))
