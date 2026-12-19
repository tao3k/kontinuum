;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export KvTierDramHbmAbaProof)

(.def KvTierDramHbmAbaProof
  identity: 'kv-tier-dram-hbm-aba
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.kv-tier-dram-hbm-aba)
  core:
  (.o admissions: (.o)
      scope-contract: KvTierDramHbmAbaProofScopeType
      exports:
      (.o descriptor: impl.KvTierDramHbmAbaDescriptor
          funflow: impl.KvTierDramHbmAbaFunflow))
  features: (.o))
