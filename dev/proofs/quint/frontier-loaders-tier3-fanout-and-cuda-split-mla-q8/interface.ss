;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Proof)

(.def FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Proof
  identity: 'frontier-loaders-tier3-fanout-and-cuda-split-mla-q8
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.frontier-loaders-tier3-fanout-and-cuda-split-mla-q8)
  core:
  (.o admissions: (.o)
      scope-contract: FrontierLoadersTier3FanoutAndCudaSplitMlaQ8ProofScopeType
      exports:
      (.o descriptor: impl.FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Descriptor
          funflow: impl.FrontierLoadersTier3FanoutAndCudaSplitMlaQ8Funflow))
  features: (.o))
