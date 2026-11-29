;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification test for `Runtime.evolution`.
(import :std/test
        "../../../../runtime/evolution/engine.ss")
(export evolution-test)

(def evolution-test
  (test-suite "Runtime.evolution four-plane engine admission"
    (test-case "admits certified managed-logic, blocks unverified native-prod, isolates native-eval"
      (let* ((eng (make-live-evolution-engine 16 4))
             (p1 (hash ("weights_id" 1) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16)))
             (r-ok (evolution-engine-admit!
                     eng
                     (hash ("artifact_sha256" "sha-policy-1")
                           ("trust_domain" "managed-logic")
                           ("certified" #t)
                           ("producer_digest" p1)
                           ("kv_root" (hash ("producer_digest" p1) ("token_count" 2048) ("readable" #t))))))
             (r-bad (evolution-engine-admit!
                      eng
                      (hash ("artifact_sha256" "sha-unverified-gpu")
                            ("trust_domain" "native-prod")
                            ("certified" #f)
                            ("producer_digest" p1))))
             (r-eval (evolution-engine-admit!
                       eng
                       (hash ("artifact_sha256" "sha-sandbox-gpu")
                             ("trust_domain" "native-eval")
                             ("certified" #f)
                             ("producer_digest" p1)))))
        (check (hash-get r-ok "status") => "published")
        (check (hash-get r-ok "selected_route") => "live-reuse-kv")
        (check (hash-get r-ok "published_epoch") => 2)
        (check (hash-get r-bad "status") => "declined")
        (check (hash-get r-bad "selected_route") => "decline")
        (check (hash-get r-eval "status") => "sandboxed")
        (check (hash-get r-eval "selected_route") => "isolated-eval")))))
