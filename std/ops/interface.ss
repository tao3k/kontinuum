;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Ops` (ADR-0187).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Ops)

(.def Ops
  identity: 'ops
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.hash-ops
          kontinuum.cap.tensor-ops)
  core:
  (.o admissions: (.o)
      scope-contract: StdOpsScopeType
      exports:
      (.o prototypes: (.o hash-ops: impl.HashOps.
                          tensor-ops: impl.TensorOps.)))
  features: (.o))
