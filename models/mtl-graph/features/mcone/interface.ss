;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/interface
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./draft.ss"
        "./scratch.ss"
        "./calibrator.ss"
        "./spine.ss"
        "./neural-spine.ss"
        "./func.ss"
        "./objects.ss"
        "./stream.ss")

(export Feature
        (import: "./types.ss")
        (import: "./draft.ss")
        (import: "./scratch.ss")
        (import: "./calibrator.ss")
        (import: "./spine.ss")
        (import: "./neural-spine.ss")
        (import: "./func.ss")
        (import: "./objects.ss")
        (import: "./stream.ss"))

(.def Feature
  identity: 'mcone
  contract: MconeFeatureContract
  apply:    EnableMconeFeature)
