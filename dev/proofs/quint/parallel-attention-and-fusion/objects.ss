;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export ParallelAttentionAndFusionDescriptor)

(.def ParallelAttentionAndFusionDescriptor
  model-id: 'parallel-attention-and-fusion
  spec-file: "dev/proofs/quint/parallel-attention-and-fusion/parallel_attention_and_fusion.qnt"
  adversarial-file: "dev/proofs/quint/parallel-attention-and-fusion/parallel_attention_and_fusion_adversarial.qnt"
  invariants: '(invCpuGqaWorkerAttDisjoint
                invCpuGqaZeroGpuScratchAndZeroChurn
                invMetalMlaAmxSramBounded
                invMetalMlaAmxTailSafeAndParity
                invCudaMultiProjFailClosedAlignment
                invCudaMoeCrossLayerCanonicalAndHoisted
                invCudaCrossLayerSmemBoundedAndParity))
