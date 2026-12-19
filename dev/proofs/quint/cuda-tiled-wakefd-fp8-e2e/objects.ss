;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export CudaTiledWakeFdFp8E2eDescriptor)

(.def CudaTiledWakeFdFp8E2eDescriptor
  model-id: 'cuda-tiled-wakefd-fp8-e2e
  spec-file: "dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e.qnt"
  adversarial-file: "dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e_adversarial.qnt"
  invariants: '(invTileSmemBounded
                invTiledMatchesMatvec0Ulp
                invWakeBytesMatchSubmits
                invTimelineMonotoneAndResettable
                invDualEventsLeakFree
                invZeroServerEditsAndDrain))
