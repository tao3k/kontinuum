;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export RadixTtlLruEvictionProof)

(.def RadixTtlLruEvictionProof
  identity: 'radix-ttl-lru-eviction
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.radix-ttl-lru-eviction)
  core:
  (.o admissions: (.o)
      scope-contract: RadixTtlLruEvictionProofScopeType
      exports:
      (.o descriptor: impl.RadixTtlLruEvictionDescriptor
          funflow: impl.RadixTtlLruEvictionFunflow))
  features: (.o))
