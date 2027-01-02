;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export CheckpointMoeCudaSsmDescriptor)

(.def CheckpointMoeCudaSsmDescriptor
  model-id: 'checkpoint-moe-cuda-ssm
  spec-file: "dev/proofs/quint/checkpoint-moe-cuda-ssm/checkpoint_moe_cuda_ssm.qnt"
  adversarial-file: "dev/proofs/quint/checkpoint-moe-cuda-ssm/checkpoint_moe_cuda_ssm_adversarial.qnt"
  invariants: '(invNoCrossStateKindRestore
                invKeepPolicyRequiresLiveSeq
                invOutputNeverRetracted
                invCowSlabExactConservation
                invFusedMoeRmsNormZeroUlp
                invCudaSsmBoundedSmemAndWarpAligned
                invCudaSsmColumnRaceFreeAndBatchInvariant))
