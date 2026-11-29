;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        (only-in :tao3k/kontinuum/server/http-gateway/build Build server-smp-targets))
(export http-gateway-test)

(def http-gateway-test
  (test-suite "Server.http-gateway"
    (test-case "online joint cut policy switches between keep and replay by KV arena headroom and mode"
      (let* ((mod (.get Server http-gateway))
             (choose (.get mod choose-online-cut-policy)))
        ;; Roomy arena + contract -> keep
        (check (choose "auto" #t 1024 64 4) => 'keep)
        ;; Tight arena (free=4 < reserve=8) + contract -> replay to avoid starving sibling batch width
        (check (choose "auto" #t 100 96 4) => 'replay)
        ;; Non-contract traffic -> replay
        (check (choose "auto" #f 1024 64 1) => 'replay)
        ;; Explicit overrides
        (check (choose "always-replay" #t 1024 0 1) => 'replay)
        (check (choose "always-keep" #t 100 99 1) => 'keep)))

    (test-case "prefix-lineage packer coalesces mixed-family decode rows contiguously for Split-8 FlashGQA"
      (let* ((mod (.get Server http-gateway))
             (pack (.get mod pack-lineage-items))
             ;; Interleaved Family A (slab 10.11) and Family B (slab 20.21) + singleton C (slab 30.31)
             (interleaved '((a0 . (10 . 11))
                            (b0 . (20 . 21))
                            (c0 . (30 . 31))
                            (a1 . (10 . 11))
                            (b1 . (20 . 21))
                            (a2 . (10 . 11))))
             (res-on  (pack interleaved #t))
             (res-off (pack interleaved #f)))
        ;; Enabled: Family A (size 3) first, then Family B (size 2), then singleton C (size 1); 5 coalesced rows
        (check (car res-on) => '(a0 a1 a2 b0 b1 c0))
        (check (cdr res-on) => 5)
        ;; Disabled: preserves original arrival order with 0 coalesced rows
        (check (car res-off) => '(a0 b0 c0 a1 b1 a2))
        (check (cdr res-off) => 0)))

    (test-case "Yuanxu (.def Build) declares defbuild-script spec with (exe: \"main\" bin: \"kontinuum-serve\")"
      (let* ((mod (.get Server http-gateway))
             (bin-name ((.get mod executable-binary-name)))
             (build-spec (.ref (.ref Build 'defbuild-script) 'spec))
             (exe-entry (find (lambda (x) (and (pair? x) (eq? (car x) exe:))) server-smp-targets)))
        (check bin-name => "kontinuum-serve")
        (check (list? build-spec) => #t)
        (check (pair? exe-entry) => #t)
        (check (cadr exe-entry) => "main")
        (check (pgetq bin: (cddr exe-entry)) => "kontinuum-serve")))))
