;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FrontierLoadersTier3SmpAndCudaSplitMlaQ8Proof)

(.def FrontierLoadersTier3SmpAndCudaSplitMlaQ8Proof
  identity: 'frontier-loaders-tier3-smp-and-cuda-split-mla-q8
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.frontier-loaders-tier3-smp-and-cuda-split-mla-q8)
  core:
  (.o admissions: (.o)
      scope-contract: FrontierLoadersTier3SmpAndCudaSplitMlaQ8ProofScopeType
      exports:
      (.o descriptor: impl.FrontierLoadersTier3SmpAndCudaSplitMlaQ8Descriptor
          funflow: impl.FrontierLoadersTier3SmpAndCudaSplitMlaQ8Funflow))
  features: (.o))
