;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FormatMmapParserSafetyProof)

(.def FormatMmapParserSafetyProof
  identity: 'format-mmap-parser-safety
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.format-mmap-parser-safety)
  core:
  (.o admissions: (.o)
      scope-contract: FormatMmapParserSafetyProofScopeType
      exports:
      (.o descriptor: impl.FormatMmapParserSafetyDescriptor
          funflow: impl.FormatMmapParserSafetyFunflow))
  features: (.o))
