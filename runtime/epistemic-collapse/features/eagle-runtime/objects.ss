;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Silicon Runtime POO Feature for EAGLE-3 / EAGLE-4 (`(epistemic-collapse +eagle-runtime)`).
;;; Composes pure `Std.Decoding` (`Eagle3DecodingProto.`, `Eagle4DecodingProto.`) with
;;; the silicon device/safetensors/KEG3 runtime adapter (`eagle-tree-draft-engine`).

(import (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 Eagle3DecodingProto.
                 Eagle4DecodingProto.
                 eagle-adaptive-tree-width)
        "../../eagle-tree-draft-engine.ss")

(export eagle-runtime-feature EnableEagleRuntime)

(.def eagle-runtime-feature
  feature: 'epistemic-collapse-eagle-runtime
  implementation: 'silicon-eagle3-eagle4-tree-draft-runtime-adapter
  (Eagle3DecodingProto. := Eagle3DecodingProto.)
  (Eagle4DecodingProto. := Eagle4DecodingProto.)
  (Eagle3FrSpecTreeEngine. := Eagle3FrSpecTreeEngine.)
  (select-width := eagle-adaptive-tree-width)
  (create-engine := eagle-engine-create)
  (engine? := eagle-tree-draft-engine?)
  (propose-tree! := eagle-engine-propose-tree!)
  (commit-wave! := eagle-engine-commit-wave!)
  (stats := eagle-engine-stats))

(def (EnableEagleRuntime (inherited :~ object?))
  (.o (:: self inherited)
      (eagle-runtime := eagle-runtime-feature)))
