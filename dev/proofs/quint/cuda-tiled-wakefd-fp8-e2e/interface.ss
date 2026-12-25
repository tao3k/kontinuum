;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export CudaTiledWakeFdFp8E2eProof)

(.def CudaTiledWakeFdFp8E2eProof
  identity: 'cuda-tiled-wakefd-fp8-e2e
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.cuda-tiled-wakefd-fp8-e2e)
  core:
  (.o admissions: (.o)
      scope-contract: CudaTiledWakeFdFp8E2eProofScopeType
      exports:
      (.o descriptor: impl.CudaTiledWakeFdFp8E2eDescriptor))
  features: (.o))
