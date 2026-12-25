;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export HybridSsmFp8CudaTimelineDescriptor)

(.def HybridSsmFp8CudaTimelineDescriptor
  model-id: 'hybrid-ssm-fp8-cuda-timeline
  spec-file: "dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline.qnt"
  adversarial-file: "dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline_adversarial.qnt"
  invariants: '(invGcdRefinementExact
                invSsmUsesSlotStream
                invTimelineWindowConservation
                invTimelineOverlapConservation
                invEventsAndStreamsConserved
                invSpecRingZeroDrift))
