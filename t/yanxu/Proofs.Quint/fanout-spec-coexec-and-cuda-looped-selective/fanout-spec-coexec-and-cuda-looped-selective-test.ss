;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export fanout-spec-coexec-and-cuda-looped-selective-test)

(def fanout-spec-coexec-and-cuda-looped-selective-test
  (test-suite "Proofs.Quint fanout-spec-coexec-and-cuda-looped-selective descriptor contract"
    (test-case "descriptor exposes fanout-spec-coexec-and-cuda-looped-selective spec files and 7 invariants"
      (def desc (.get (.get Proofs.Quint fanout-spec-coexec-and-cuda-looped-selective) descriptor))
      (check (.get desc model-id) => 'fanout-spec-coexec-and-cuda-looped-selective)
      (check (.get desc spec-file)
             => "dev/proofs/quint/fanout-spec-coexec-and-cuda-looped-selective/fanout_spec_coexec_and_cuda_looped_selective.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/fanout-spec-coexec-and-cuda-looped-selective/fanout_spec_coexec_and_cuda_looped_selective_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
