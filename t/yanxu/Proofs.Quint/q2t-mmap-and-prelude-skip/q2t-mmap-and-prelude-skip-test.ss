;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export q2t-mmap-and-prelude-skip-test)

(def q2t-mmap-and-prelude-skip-test
  (test-suite "Proofs.Quint q2t-mmap-and-prelude-skip descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & CBMC"
      (def mod (.get Proofs.Quint q2t-mmap-and-prelude-skip))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'q2t-mmap-and-prelude-skip)
      (check (.get desc spec-file)
             => "dev/proofs/quint/q2t-mmap-and-prelude-skip/q2t_mmap_and_prelude_skip.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/q2t-mmap-and-prelude-skip/q2t_mmap_and_prelude_skip_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'q2t-mmap-and-prelude-skip)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/backends/metal/metal_q2t_mmap.m")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
