;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Codec` (ADR-0202 Wave-15).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Codec
        (import: "types.ss")
        (import: "objects.ss"))

(.def Codec
  identity: 'codec
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.staged-json-codec
          kontinuum.cap.zero-alloc-wire)
  core:
  (.o admissions: (.o)
      scope-contract: StdCodecScopeType
      exports:
      (.o prototypes: (.o staged-json-codec-base: impl.StagedJsonCodecBase.)
          classes: (.o staged-json-codec: impl.StagedJsonCodecClass)
          generics: (.o encode-wire-frame: impl.encode-wire-frame)
          compiler: (.o make-still-scratch-u8: impl.make-still-wire-scratch-u8
                        compile-json-plan: impl.compile-staged-json-plan
                        compile-sse-plan: impl.compile-staged-sse-plan
                        encode-into!: impl.staged-plan-encode-into!
                        encode-u8: impl.staged-plan-encode-u8)
          types: (.o staged-codec-record: StagedCodecRecordType
                     staged-codec-sealed: StagedCodecSealedRecordType
                     staged-codec-contract: StagedCodecContract)))
  features: (.o))
