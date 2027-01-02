;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export OcpMxfp4MicroscalingProof)

(.def OcpMxfp4MicroscalingProof
  identity: 'ocp-mxfp4-microscaling
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.ocp-mxfp4-microscaling)
  core:
  (.o admissions: (.o)
      scope-contract: OcpMxfp4MicroscalingProofScopeType
      exports:
      (.o descriptor: impl.OcpMxfp4MicroscalingDescriptor))
  features: (.o))
