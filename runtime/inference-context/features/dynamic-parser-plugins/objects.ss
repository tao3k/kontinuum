;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Runtime.InferenceContext` Feature (`+dynamic-parser-plugins`).

(import (only-in :clan/poo/object .def .o .mix)
        "./plugins.ss")

(export
  dynamic-parser-plugins-feature
  EnableDynamicParserPlugins)

(.def dynamic-parser-plugins-feature
  feature: 'dynamic-parser-plugins
  implementation: 'open-poo-dynamic-structural-parsers
  engine: DynamicParserPluginEngine.)

(def (EnableDynamicParserPlugins scope)
  (.mix (.o dynamic-parser-plugins: dynamic-parser-plugins-feature)
        scope))
