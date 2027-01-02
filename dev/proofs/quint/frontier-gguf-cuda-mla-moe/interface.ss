;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FrontierGgufCudaMlaMoeProof)

(.def FrontierGgufCudaMlaMoeProof
  identity: 'frontier-gguf-cuda-mla-moe
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.frontier-gguf-cuda-mla-moe)
  core:
  (.o admissions: (.o)
      scope-contract: FrontierGgufCudaMlaMoeProofScopeType
      exports:
      (.o descriptor: impl.FrontierGgufCudaMlaMoeDescriptor))
  features: (.o))
