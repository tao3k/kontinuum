;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Runtime.oopp` (`runtime/oopp/interface.ss`).
;;; `prefill` (`+prefill`) and `block-isolated-attention` (`+block-isolated-attention`)
;;; are composable features underneath `Oopp`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Oopp)

(.def Oopp
  identity: 'oopp
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.oopp
          kontinuum.cap.oopp-modular-features)
  core:
  (.o admissions: (.o)
      scope-contract: OoppScopeType
      exports:
      (export-impl-slots impl.
        OoppProto.
        oopp-engine-admissible?
        oopp-supported-features))
  features: '(prefill
              block-isolated-attention))
