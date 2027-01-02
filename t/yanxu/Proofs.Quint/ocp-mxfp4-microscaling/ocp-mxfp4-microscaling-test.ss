;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export ocp-mxfp4-microscaling-test)

(def ocp-mxfp4-microscaling-test
  (test-suite "Proofs.Quint ocp-mxfp4-microscaling descriptor contract"
    (test-case "descriptor exposes ADR-0031 Quint Spec #39 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint ocp-mxfp4-microscaling) descriptor))
      (check (.get desc model-id) => 'ocp-mxfp4-microscaling)
      (check (.get desc spec-file)
             => "dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
