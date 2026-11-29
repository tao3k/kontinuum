;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SingleFlightCoalescedPrefillProof)

(.def SingleFlightCoalescedPrefillProof
  identity: 'single-flight-coalesced-prefill
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.single-flight-coalesced-prefill)
  core:
  (.o admissions: (.o)
      scope-contract: SingleFlightCoalescedPrefillProofScopeType
      exports:
      (.o descriptor: impl.SingleFlightCoalescedPrefillDescriptor))
  features: (.o))
