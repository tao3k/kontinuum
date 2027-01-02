;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export models-gemma-test)

(def models-gemma-test
  (test-suite "Models.gemma unified family json-proto POO suite"
    (test-case "Gemma4Profile. inherits GemmaBase. and decodes gemma4.json cleanly"
      (let* ((gmod (.get Models gemma))
             (p4   (.get gmod Gemma4Profile.)))
        (check (.@ p4 family) => "gemma")
        (check (.@ p4 arch) => "gemma4")
        (check (.@ p4 attention-mode) => "swa-global")
        (check (.@ p4 ffn-mode) => "parallel-dense-moe-geglu")
        (check (.@ p4 tie-lm-head) => #t)
        (check (.@ p4 spm-clean) => #t)))))
