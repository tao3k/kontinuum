;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +upward-compiler)` (ADR-0191).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)

(export EmmuUpwardCompilerExports
        EnableEmmuUpwardCompiler)

(def EmmuUpwardCompilerExports
  (.o (feature := 'upward-compiler)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/upward-compiler/interface)
      (compiler-mixin := UpwardCompilerMixin.)
      (probation-hits-required := +emmu-probation-hits-required+)
      (record-clean-hit! := gambit-emmu-slab-record-clean-hit!)
      (record-counterexample! := gambit-emmu-slab-record-counterexample!)))

(def (EnableEmmuUpwardCompiler (inherited :~ object?))
  (.o (:: self inherited)
      (upward-compiler := EmmuUpwardCompilerExports)))
