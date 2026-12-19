;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published Core POO Scope Object for independent `Runtime.wave-compiler` DI Module (`ADR-0097`).

(import (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability)

(export WaveCompilerExports.)

(def WaveCompilerExports.
  (.o (library := 'tao3k/kontinuum/runtime/wave-compiler/interface)
      (substrate-has-sdot? := substrate-has-sdot?)
      (substrate-has-i8mm? := substrate-has-i8mm?)
      (substrate-has-q4k-i8mm? := substrate-has-q4k-i8mm?)
      (substrate-has-fused-glu-i8mm? := substrate-has-fused-glu-i8mm?)
      (substrate-has-q6k-i8mm? := substrate-has-q6k-i8mm?)
      (substrate-has-mixed-layer-graph? := substrate-has-mixed-layer-graph?)
      (substrate-has-rmsnorm-q8-fused? := substrate-has-rmsnorm-q8-fused?)
      (substrate-has-stream-sparse-lmhead? := substrate-has-stream-sparse-lmhead?)
      (substrate-has-gdn-chunked-wy? := substrate-has-gdn-chunked-wy?)))
