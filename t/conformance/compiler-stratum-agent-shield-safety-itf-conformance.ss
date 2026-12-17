;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/stratum-graph-kv/agent-shield.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/stratum-graph-kv/agent-shield)

(include "conformance-funflow-runner.ss")

(.def (CompilerStratumAgentShieldSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-stratum-agent-shield-safety"
  source-path:          "compiler/stratum-graph-kv/agent-shield.ss"
  boundary-probe-id:    "compiler-stratum-agent-shield-safety:bounds"
  concurrency-probe-id: "compiler-stratum-agent-shield-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed volatile tag registry
    (cf-assert-true!  "as-sealed" (agent-shield-sealed?))
    (cf-assert-eq!    "tag-cnt"   (agent-shield-volatile-tag-count) 7)
    (cf-assert-true!  "tag-env"   (agent-shield-volatile-tag-known? "env"))
    (cf-assert-true!  "tag-git"   (agent-shield-volatile-tag-known? "git_status"))
    (cf-assert-true!  "tag-sr"    (agent-shield-volatile-tag-known? "system-reminder"))
    (cf-assert-false! "tag-unk"   (agent-shield-volatile-tag-known? "unknown"))
    (cf-assert-false! "tag-sym"   (agent-shield-volatile-tag-known? 'env))

    ;; 2. Activation detection & option bools
    (cf-assert-false! "act-nonht" (agent-shield-active-for-obj? 'not-ht #t))
    (cf-assert-true!  "act-exp-t" (agent-shield-active-for-obj? (hash ("c4_shield" #t)) #f))
    (cf-assert-false! "act-exp-f" (agent-shield-active-for-obj? (hash ("c4_shield" #f) ("kv_cartridge" (hash))) #t))
    (cf-assert-false! "act-as-f"  (agent-shield-active-for-obj? (hash ("agent_shield" (hash ("enabled" #f)))) #t))
    (cf-assert-true!  "act-as-ht" (agent-shield-active-for-obj? (hash ("agent_shield" (hash))) #f))
    (cf-assert-true!  "act-cart"  (agent-shield-active-for-obj? (hash ("kv_cartridge" (hash))) #f))
    (cf-assert-true!  "act-hint"  (agent-shield-active-for-obj? (hash ("messages" (list (hash ("role" "user") ("volatile" #t))))) #f))
    (cf-assert-true!  "opt-bool"  (agent-shield-option-bool (hash ("agent_shield" (hash ("relocate" #t)))) "relocate" #f))
    (cf-assert-false! "opt-def"   (agent-shield-option-bool (hash) "relocate" #f))

    ;; 3. Canonical tool sorting (Schwartzian key extraction)
    (let* ((t-z (hash ("type" "function") ("function" (hash ("name" "zeta")))))
           (t-a (hash ("type" "function") ("function" (hash ("name" "alpha")))))
           (t-m (hash ("type" "function") ("function" (hash ("name" "mid"))))))
      (let-values (((s1 r1) (agent-shield-canonicalize-tools (list t-z t-a t-m))))
        (cf-assert-true! "tl-reord" r1)
        (cf-assert-eq!   "tl-0"     (hash-ref (hash-ref (car s1) "function") "name") "alpha")
        (let-values (((s2 r2) (agent-shield-canonicalize-tools s1)))
          (cf-assert-false! "tl-idem" r2)
          (cf-assert-eq!    "tl-len"  (length s2) 3)))
      (let-values (((s0 r0) (agent-shield-canonicalize-tools (list t-a))))
        (cf-assert-false! "tl-one" r0)
        (cf-assert-eq!    "tl-1len" (length s0) 1)))

    ;; 4. Volatile block & header line partitioning + structured content + compaction
    (let-values (((st vols)
                  (agent-shield-partition-text
                    "Core system rules.\n<env>os=mac</env>\ncurrent_date: 2026-12-17\nStay deterministic.")))
      (cf-assert-true! "pt-st"   (and (string? st) (> (string-length st) 0)))
      (cf-assert-eq!   "pt-vcnt" (length vols) 2))
    (let-values (((st pin vols)
                  (agent-shield-partition-content
                    (list (hash ("text" "Pinned repo") ("cache_control" (hash ("type" "ephemeral"))))
                          (hash ("text" "Volatile note") ("volatile" #t))
                          "Normal <git_status>clean</git_status> text")
                    #t)))
      (cf-assert-eq! "pc-pin"  pin "Pinned repo")
      (cf-assert-eq! "pc-vcnt" (length vols) 2)
      (cf-assert-true! "pc-st" (> (string-length st) 0)))
    (cf-assert-false! "cmp-empty" (agent-shield-compaction-text? ""))
    (cf-assert-true!  "cmp-sum"   (agent-shield-compaction-text? "<summary>Prior turns</summary>"))
    (cf-assert-false! "cmp-plain" (agent-shield-compaction-text? "Hello world"))

    ;; 5. Full 4-stratum compile-chat + fail-closed receipt offset validation
    (let* ((msgs (list
                   (hash ("role" "developer") ("content" "Primary invariant.\n<env>ts=1</env>"))
                   (hash ("role" "user") ("content" "Repo spec") ("cache_control" (hash ("type" "ephemeral"))))
                   (hash ("role" "user") ("content" "Stable Q1"))
                   (hash ("role" "assistant")
                         ("content" "")
                         ("tool_calls" (list (hash ("function" (hash ("name" "read") ("arguments" "{}")))))))
                   (hash ("role" "tool") ("content" "file-ok"))
                   (hash ("role" "system") ("content" "Late reminder"))
                   (hash ("role" "user") ("content" "<summary>Compacted history</summary>"))
                   (hash ("role" "user") ("content" "Active question")))))
      (let-values (((full rcpt plan)
                    (agent-shield-compile-chat
                      msgs "tools: [alpha]" "scope-1" #t #t #t "cart-1" #t
                      "<bos>" "<|im_start|>" "\n" "<|im_end|>\n" "tool" "<tool_resp>" "</tool_resp>")))
        (cf-assert-true! "cc-full" (> (string-length full) 0))
        (cf-assert-eq!   "cc-mode" (hash-ref rcpt "mode") "agent-c4-shield")
        (cf-assert-true! "cc-sp"   (> (hash-ref rcpt "spine_char_len") 0))
        (cf-assert-true! "cc-shsh" (> (hash-ref rcpt "spine_hash") 0))
        (cf-assert-true! "cc-spfx" (>= (length (hash-ref rcpt "stratum_prefixes")) 2))
        (cf-assert-true! "cc-cmp"  (shield-plan-compaction-detected? plan))
        (cf-assert-eq!   "cc-lsys" (shield-plan-relocated-late-sys-count plan) 1)
        (cf-assert-true! "cc-vol"  (>= (shield-plan-relocated-volatile-count plan) 1))
        ;; Fail-closed receipt offset checks
        (let ((plen (string-length full)))
          (cf-assert-true! "rc-negs0" (cf-rejects-error? (lambda () (agent-shield-build-receipt full -1 10 20 10 "k" plan #f #f #f))))
          (cf-assert-true! "rc-inv01" (cf-rejects-error? (lambda () (agent-shield-build-receipt full 20 10 30 10 "k" plan #f #f #f))))
          (cf-assert-true! "rc-inv12" (cf-rejects-error? (lambda () (agent-shield-build-receipt full 10 30 20 10 "k" plan #f #f #f))))
          (cf-assert-true! "rc-oob2"  (cf-rejects-error? (lambda () (agent-shield-build-receipt full 10 20 (+ plen 1) 10 "k" plan #f #f #f))))
          (cf-assert-true! "rc-oobsp" (cf-rejects-error? (lambda () (agent-shield-build-receipt full 10 20 30 (+ plen 1) "k" plan #f #f #f))))))))

  concurrency-check!:
  (lambda ()
    (let ((msgs (list (hash ("role" "system") ("content" "Base <env>x=1</env>"))
                      (hash ("role" "user") ("content" "Run")))))
      (let ((ts (let lp ((i 0) (acc '()))
                  (if (>= i 8) acc
                      (lp (+ i 1)
                          (cons (spawn
                                  (lambda ()
                                    (let run ((j 0))
                                      (when (< j 40)
                                        (unless (agent-shield-sealed?)
                                          (error "concurrency: unsealed"))
                                        (let-values (((full rcpt _pl)
                                                      (agent-shield-compile-chat
                                                        msgs #f "s" #f #t #t #f #f "" "[" "]" "\n" "tool" "(" ")")))
                                          (unless (and (> (string-length full) 0)
                                                       (equal? (hash-ref rcpt "mode") "agent-c4-shield"))
                                            (error "concurrency: compile failed")))
                                        (run (+ j 1))))))
                                acc))))))
        (for-each thread-join! ts))))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "volatileTagCount"))
          (bad? (cf-state-bool st "oobOrNonMonoOffAdmitted"))
          (sld? (cf-state-bool st "agentShieldSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 7)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! CompilerStratumAgentShieldSafetySpec. args))
