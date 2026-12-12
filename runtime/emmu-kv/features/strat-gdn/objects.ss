;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +strat-gdn)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor)

(export EmmuStratGdnExports
        EnableEmmuStratGdn)

(def EmmuStratGdnExports
  (.o (feature := 'strat-gdn)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/strat-gdn/interface)
      (emmu-tier-serialized-bytes := emmu-tier-serialized-bytes)
      (compile-emmu-strat-gdn-plan := compile-emmu-strat-gdn-plan)
      (execute-emmu-strat-gdn-wy-fanout! := execute-emmu-strat-gdn-wy-fanout!)))

(def (EnableEmmuStratGdn (inherited :~ object?))
  (.o (:: self inherited)
      (strat-gdn := EmmuStratGdnExports)))
