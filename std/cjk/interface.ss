;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Declaration for `Std.Cjk` (`SB-34a`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Cjk
        (import: "types.ss")
        (import: "objects.ss"))

(.def Cjk
  identity: 'cjk
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.cjk-codec
          kontinuum.cap.multilingual-utf8)
  core:
  (.o admissions: (.o)
      scope-contract: StdCjkScopeType
      exports:
      (.o ideograph-codepoint?:    impl.cjk-ideograph-codepoint?
          punct-codepoint?:        impl.cjk-punct-codepoint?
          sentence-end-codepoint?: impl.cjk-sentence-end-codepoint?
          cjk-char?:               impl.cjk-char?
          cjk-punct-char?:         impl.cjk-punct-char?
          classify-utf8-token:     impl.cjk-classify-utf8-token
          token-flags-from-utf8:   impl.cjk-utf8-token-flags
          plan-shortlist-quota:    impl.cjk-plan-shortlist-quota
          codec:                   impl.CjkTextCodec.))
  features: (.o))
