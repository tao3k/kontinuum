;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export idwr-mesh-module-test)

(def idwr-mesh-module-test
  (test-suite "Server.idwr-mesh"
    (test-case "explicit Server.idwr-mesh Yuanxu module exposes sparse-MoE +feature contract"
      (def im (.get Server idwr-mesh))
      (check (.@ im name) => 'idwr-mesh)
      (check (.@ im runtime-plane) => 'actor-plane)
      (check (.@ (.@ im sparse-pager) requirement-id) => "REQ-IDWR-19")
      (check (.@ (.@ im metal-amx) requirement-id) => "REQ-IDWR-23")
      (check (.@ (.@ im darwin-governor) requirement-id) => "REQ-IDWR-26")
      (check (.@ (.@ im epoch-burst) requirement-id) => "REQ-IDWR-28")
      (check (.@ (.@ im gguf-tokenizer) requirement-id) => "REQ-IDWR-34")
      (check (equal? (.get im __std-make-spec) (.@ im library-roots)) => #t))))
