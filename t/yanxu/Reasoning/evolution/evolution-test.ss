;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification test for pure-Scheme `Reasoning.evolution` (zero C/FFI).
(import :std/test
        :tao3k/kontinuum/reasoning/evolution/objects
        :tao3k/kontinuum/reasoning/evidence/store)
(export evolution-test)

(def evolution-test
  (test-suite "Reasoning.evolution pure-Scheme epistemic evolution engine (zero C/FFI)"
    (test-case "admissible-evolution-routes and pure epistemic admission work without C/FFI"
      (check (admissible-evolution-routes 'managed-logic #t #t #t #t #f)
             => '(decline live-reuse-kv live-recompute-kv))
      (check (admissible-evolution-routes 'native-prod #f #t #t #t #t)
             => '(decline))
      (let* ((eng  (make-live-evolution-engine 16 4 (default-noop-evolution-hw-actuator)))
             (snap (evolution-engine-epoch-snapshot eng)))
        (check (hash-get snap "epoch_id") => 1)
        (check (hash-get snap "worker_healthy") => #t)
        (let ((res (evolution-engine-admit!
                     eng
                     (hash ("artifact_sha256" "sha256:reasoning-evo-pure-test")
                           ("trust_domain" "managed-logic")
                           ("certified" #t)
                           ("expected_epoch" 1)
                           ("extra_workspace_cells" 1)
                           ("producer_digest" (producer-digest->hash (make-producer-digest 1 0 1 16)))))))
          (check (hash-get res "status") => "published")
          (check (hash-get res "published_epoch") => 2))))))
