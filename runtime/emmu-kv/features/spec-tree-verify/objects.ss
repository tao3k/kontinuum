;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +spec-tree-verify)` (ADR-0106).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/spec-tree-verify)

(export EmmuSpecTreeVerifyExports
        EnableEmmuSpecTreeVerify)

(def EmmuSpecTreeVerifyExports
  (.o (feature := 'spec-tree-verify)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/spec-tree-verify/interface)
      (max-tree-k := +emmu-spec-max-tree-k+)
      (make-linear-spec-tree-topology := make-linear-spec-tree-topology)
      (make-spec-tree-topology-from-parents := make-spec-tree-topology-from-parents)
      (verify-emmu-spec-tree-prefix! := verify-emmu-spec-tree-prefix!)
      (quantize-emmu-gdn-q8-state! := quantize-emmu-gdn-q8-state!)
      (compile-emmu-gdn-q8-spec-plan := compile-emmu-gdn-q8-spec-plan)
      (execute-emmu-gdn-q8-spec-tree-fanout! := execute-emmu-gdn-q8-spec-tree-fanout!)))

(def (EnableEmmuSpecTreeVerify (inherited :~ object?))
  (.o (:: self inherited)
      (spec-tree-verify := EmmuSpecTreeVerifyExports)))
