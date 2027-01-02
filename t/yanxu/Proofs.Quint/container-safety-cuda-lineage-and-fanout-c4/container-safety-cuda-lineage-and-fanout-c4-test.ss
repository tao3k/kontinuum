;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export container-safety-cuda-lineage-and-fanout-c4-test)

(def container-safety-cuda-lineage-and-fanout-c4-test
  (test-suite "Proofs.Quint container-safety-cuda-lineage-and-fanout-c4 descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & 3 CBMC harnesses"
      (def mod (.get Proofs.Quint container-safety-cuda-lineage-and-fanout-c4))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'container-safety-cuda-lineage-and-fanout-c4)
      (check (.get desc spec-file)
             => "dev/proofs/quint/container-safety-cuda-lineage-and-fanout-c4/container_safety_cuda_lineage_and_fanout_c4.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/container-safety-cuda-lineage-and-fanout-c4/container_safety_cuda_lineage_and_fanout_c4_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'container-safety-cuda-lineage-and-fanout-c4)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 6)
      (check ((.get ff matches-paths?) '("csrc/formats/safetensors.c")) => #t)
      (check ((.get ff matches-paths?) '("csrc/backends/cuda/cuda_lineage_gqa.cuh")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
