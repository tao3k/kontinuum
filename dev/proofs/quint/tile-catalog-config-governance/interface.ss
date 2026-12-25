;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export TileCatalogConfigGovernanceProof)

(.def TileCatalogConfigGovernanceProof
  identity: 'tile-catalog-config-governance
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.tile-catalog-config-governance
          kontinuum.cap.homogeneous-silicon-federated-gossip
          kontinuum.cap.quiescent-catalog-coherency)
  core:
  (.o admissions: (.o)
      scope-contract: TileCatalogConfigGovernanceProofScopeType
      exports:
      (.o descriptor: impl.TileCatalogConfigGovernanceDescriptor
          funflow: impl.TileCatalogConfigGovernanceFunflow))
  features: (.o))
