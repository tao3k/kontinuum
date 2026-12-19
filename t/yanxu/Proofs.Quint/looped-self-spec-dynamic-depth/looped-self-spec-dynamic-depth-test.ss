;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export looped-self-spec-dynamic-depth-test)

(def looped-self-spec-dynamic-depth-test
  (test-suite "Proofs.Quint looped-self-spec-dynamic-depth descriptor & FunFlow interface contract"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & CBMC"
      (def mod (.get Proofs.Quint looped-self-spec-dynamic-depth))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'looped-self-spec-dynamic-depth)
      (check (.get desc spec-file)
             => "dev/proofs/quint/looped-self-spec-dynamic-depth/looped_self_spec_dynamic_depth.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/looped-self-spec-dynamic-depth/looped_self_spec_dynamic_depth_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'looped-self-spec-dynamic-depth)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check (length ((.get ff node-specs))) => 4)
      (check ((.get ff matches-paths?) '("csrc/core/looped_self_spec.c")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))))
