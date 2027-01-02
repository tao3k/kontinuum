;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export hybrid-ssm-fp8-cuda-timeline-test)

(def hybrid-ssm-fp8-cuda-timeline-test
  (test-suite "Proofs.Quint hybrid-ssm-fp8-cuda-timeline descriptor contract"
    (test-case "descriptor exposes ADR-0029 Quint Spec #37 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint hybrid-ssm-fp8-cuda-timeline) descriptor))
      (check (.get desc model-id) => 'hybrid-ssm-fp8-cuda-timeline)
      (check (.get desc spec-file)
             => "dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
