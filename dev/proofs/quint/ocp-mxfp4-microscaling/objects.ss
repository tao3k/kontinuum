;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export OcpMxfp4MicroscalingDescriptor)

(.def OcpMxfp4MicroscalingDescriptor
  model-id: 'ocp-mxfp4-microscaling
  spec-file: "dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling.qnt"
  adversarial-file: "dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling_adversarial.qnt"
  invariants: '(invBlockBytesExact
                invE8M0NanFailClosed
                invRepackBijectionPreserved
                invNineDtypeTotalDispatch
                invCrossBackendBitParity
                invZeroSlabLeak))
