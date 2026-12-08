;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core exports aggregator for `Std.Ops` (`std/ops/objects.ss`, ADR-0187).

(import "hash-ops.ss"
        "tensor-ops.ss")

(export HashOps.
        TensorOps.)
