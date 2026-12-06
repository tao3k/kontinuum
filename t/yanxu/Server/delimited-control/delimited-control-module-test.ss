;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export delimited-control-module-test)

(def delimited-control-module-test
  (test-suite "Server.delimited-control"
    (test-case "explicit Server.delimited-control Yuanxu module exposes delimited-continuation contract"
      (def dc (.get Server delimited-control))
      (check (.@ dc name) => 'delimited-control)
      (check (.@ dc runtime-plane) => 'true-smp)
      (check (.@ dc control-substrate) => 'std-control-native-prompts)
      (check (not (not (member 'worker-sigkill-crash-recovery (.@ dc capabilities)))) => #t)
      (check (not (not (member 'entropy-gated-branch-pruning (.@ dc capabilities)))) => #t)
      (check (.@ (.@ dc preemption) requirement-id) => "REQ-IDWR-29")
      (check (.@ (.@ dc tool-park) requirement-id) => "REQ-IDWR-30")
      (check (.@ (.@ dc epistemic-fork) requirement-id) => "REQ-IDWR-30")
      (check (.@ (.@ dc crash-recovery) requirement-id) => "REQ-IDWR-31")
      (check (.@ (.@ dc entropy-prune) requirement-id) => "REQ-IDWR-31")
      (check (.@ (.@ dc continuation-checkpoint) requirement-id) => "REQ-IDWR-32")
      (check (.@ (.@ dc streaming-emit) requirement-id) => "REQ-IDWR-34")
      (check (.@ (.@ dc http-sse) requirement-id) => "REQ-IDWR-35")
      (check (not (not (member '(exe: "cli" bin: "kontinuum")
                               (.get dc __std-make-spec)))) => #t))))
