;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export recurrent-state-test)

(def recurrent-state-test
  (test-suite "Runtime.recurrent-state"
    (test-case "POO RecurrentState COW fork and reclaim across Paged/MLA/SSM"
      (let* ((mod (.get Runtime recurrent-state))
             (protos (.get mod prototypes))
             (pool ((.get mod create-kv-pool) 32))
             (mk (.get mod make-initial-state))
             (append-tok (.get mod state-append-token))
             (fork-st (.get mod state-fork))
             (reclaim! (.get mod state-reclaim!))
             (stats-of (.get mod kv-pool-stats))
             (root (append-tok (append-tok (mk pool (.get protos mla-latent)) "tok-a") "tok-b"))
             (child1 (append-tok (fork-st root) "tok-c1"))
             (child2 (append-tok (fork-st root) "tok-c2"))
             (ssm (append-tok (mk pool (.get protos hybrid-ssm)) "ssm-1")))
        (check (.@ root kind) => 'mla-latent)
        (check (.@ ssm kind) => 'hybrid-ssm)
        (check (cdr (assq 'cow-forks (stats-of pool))) => 2)
        (check (reclaim! child1) => 1)
        (check (reclaim! child2) => 1)
        (check (reclaim! root) => 2)
        (check (reclaim! ssm) => 1)
        (check (cdr (assq 'live-blocks (stats-of pool))) => 0)))))
