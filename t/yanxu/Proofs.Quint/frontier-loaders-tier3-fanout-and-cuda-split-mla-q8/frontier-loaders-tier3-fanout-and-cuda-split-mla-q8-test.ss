;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export frontier-loaders-tier3-fanout-and-cuda-split-mla-q8-test)

(def frontier-loaders-tier3-fanout-and-cuda-split-mla-q8-test
  (test-suite "Proofs.Quint frontier-loaders-tier3-fanout-and-cuda-split-mla-q8 descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & 3 CBMC harnesses"
      (def mod (.get Proofs.Quint frontier-loaders-tier3-fanout-and-cuda-split-mla-q8))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'frontier-loaders-tier3-fanout-and-cuda-split-mla-q8)
      (check (.get desc spec-file)
             => "dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/frontier_loaders_tier3_fanout_and_cuda_split_mla_q8.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/frontier_loaders_tier3_fanout_and_cuda_split_mla_q8_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'frontier-loaders-tier3-fanout-and-cuda-split-mla-q8)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 6)
      (check ((.get ff matches-paths?) '("csrc/formats/safetensors_mxfp4.c")) => #t)
      (check ((.get ff matches-paths?) '("csrc/backends/cuda/cuda_splitk_mla.cuh")) => #t)
      (check ((.get ff matches-paths?) '("runtime/residency/features/kv-disk-store/store.ss")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
