;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Objects for `Runtime.InferenceContext` Feature (`+dynamic-parser-plugins`).

(import (only-in :clan/poo/object .def .o .mix)
        "./plugins.ss"
        "./parser-plugin-bridge.ss")

(export
  DynamicParserPluginBridge.
  dynamic-parser-plugins-feature
  EnableDynamicParserPlugins)

(.def DynamicParserPluginBridge.
  zero-hardcoded-format-whitelist?: #t
  lossless-byte-span-bijection?: #t
  bpe-seam-merge-free-certified?: #t
  create-registry: create-ics-plugin-registry
  register-plugin!: ics-register-parser-plugin!
  lookup-plugin: ics-lookup-parser-plugin
  list-plugins: ics-list-parser-plugins
  verify-contiguous-spans: ics-verify-contiguous-byte-spans
  certify-bpe-seam: ics-certify-bpe-seam
  discourse-coref-preserved?: ics-discourse-coref-preserved?
  make-org-subtree-plugin: ics-make-org-subtree-plugin
  make-discourse-prose-plugin: ics-make-discourse-prose-plugin
  make-antlr4-grammar-plugin: ics-make-antlr4-grammar-plugin
  make-iso-bnf-grammar-plugin: ics-make-iso-bnf-grammar-plugin
  run-plugin-to-c4-atoms: ics-run-plugin-to-c4-atoms
  poo-engine: DynamicParserPluginEngine.)

(.def dynamic-parser-plugins-feature
  feature: 'dynamic-parser-plugins
  implementation: 'open-poo-dynamic-structural-parsers
  engine: DynamicParserPluginBridge.)

(def (EnableDynamicParserPlugins scope)
  (.mix (.o dynamic-parser-plugins: dynamic-parser-plugins-feature)
        scope))
