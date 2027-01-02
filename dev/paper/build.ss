;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Dev.paper` (Pure Research Paper Catalog).
;;; Formal verification lives natively in Lean 4 / `csrc/ffi-proof-kernel.ss` /
;;; `profiles/` FFI oracles and `t/yanxu/` PBTs — NOT duplicated in `dev/paper`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec: '("types" "objects" "interface")))
