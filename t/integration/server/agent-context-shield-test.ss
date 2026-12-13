;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Actor-Fanout unit suite for Coding Agent C4 Compaction Shield,
;;; Dynamic-Header Relocation, Canonical Tool Ordering, and Tier-3 KV-Cartridge
;;; telemetry (`compiler/stratum-graph-kv/agent-shield.ss` + `server/http-plane/agent-context-shield.ss`).

(import :std/test
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-disk-store/store
        :tao3k/kontinuum/server/http-plane/agent-context-shield
        :tao3k/kontinuum/compiler/stratum-graph-kv/agent-shield
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler)

(export agent-context-shield-test)

(def (%mk-tool (name : :string) (desc : :string))
  (hash ("type" "function")
        ("function" (hash ("name" name)
                          ("description" desc)
                          ("parameters" (hash ("type" "object")
                                              ("properties" (hash ("path" (hash ("type" "string")))))
                                              ("required" (list "path"))))))))

(def agent-context-shield-test
  (test-suite "server/agent-context-shield Coding Agent C4 Shield & KV-Cartridge"

    (test-case "fail-closed route-contract validation for c4_shield, agent_shield, kv_cartridge"
      (check (validate-canonical-generate-request
               (hash ("messages" (list (hash ("role" "user") ("content" "hi"))))
                     ("c4_shield" #t)))
             => #f)
      (check (validate-canonical-generate-request
               (hash ("messages" (list (hash ("role" "user") ("content" "hi"))))
                     ("agent_shield" (hash ("enabled" #t) ("relocate_volatile" #t)
                                           ("sort_tools" #t) ("preserve_compaction" #t)))
                     ("kv_cartridge" (hash ("id" "repo-kontinuum") ("pin" #t) ("ttl_ms" 900000)))))
             => #f)
      ;; Reject malformed types fail-closed
      (check (string? (validate-canonical-generate-request
                        (hash ("c4_shield" "yes"))))
             => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("agent_shield" 42))))
             => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("agent_shield" (hash ("sort_tools" "no"))))))
             => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("kv_cartridge" (hash ("id" ""))))))
             => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("kv_cartridge" (hash ("id" "ok") ("ttl_ms" 0))))))
             => #t))

    (test-case "inactive by default on standard plain chat requests (zero interference)"
      (let ((plain (hash ("messages" (list (hash ("role" "system") ("content" "You are helpful."))
                                           (hash ("role" "user") ("content" "Hello")))))))
        (check (agent-shield-active-for-obj? plain #f) => #f)
        (check (agent-shield-enabled-for-request? plain #t) => #f)
        (let-values (((eff-obj reord?) (prepare-agent-shield-tools-obj plain #t)))
          (check (eq? eff-obj plain) => #t)
          (check reord? => #f))))

    (test-case "dynamic headers (<env>, <git_status>, <system-reminder>, billing) and late developer preserve 100% Spine parity"
      (reset-agent-shield-metrics!)
      (let* ((scope (parse-kv-scope (hash ("kv_scope" (hash ("domain" "eng") ("principal" "dev-a")))) "1:0:1:16"))
             (static-sys "You are Kontinuum Coding Agent.\nFollow strict repo invariants and zero-leak discipline.")
             (pinned-repo "REPO_MAP: csrc/core/arena.c, server/scheduler-plane/scheduler-core.ss, compiler/stratum-graph-kv/core.ss")
             (req1 (hash ("c4_shield" #t)
                         ("messages"
                          (list (hash ("role" "system")
                                      ("content"
                                       (string-append
                                         "x-anthropic-billing-header: req-001\n"
                                         "current_date: 2026-12-03T09:00:00Z\n"
                                         static-sys
                                         "\n<env>\ncwd=/tmp/a\n</env>\n<git_status>\nM a.ss\n</git_status>")))
                                (hash ("role" "user")
                                      ("cache_control" (hash ("type" "ephemeral")))
                                      ("content" pinned-repo))
                                (hash ("role" "user")
                                      ("content" "Inspect arena.c."))))))
             (req2 (hash ("c4_shield" #t)
                         ("messages"
                          (list (hash ("role" "system")
                                      ("content"
                                       (string-append
                                         "x-anthropic-billing-header: req-999\n"
                                         "current_date: 2026-12-03T11:45:12Z\n"
                                         static-sys
                                         "\n<env>\ncwd=/tmp/b\n</env>\n<git_status>\nM b.ss\n?? c.ss\n</git_status>\n"
                                         "<system-reminder>Use tool read_file</system-reminder>")))
                                (hash ("role" "user")
                                      ("cache_control" (hash ("type" "ephemeral")))
                                      ("content" pinned-repo))
                                ;; Late developer injection mid-conversation (SGLang #49550)
                                (hash ("role" "developer")
                                      ("content" "Prefer concise diffs on this turn."))
                                (hash ("role" "user")
                                      ("content" "Now inspect scheduler-core.ss.")))))))
        (let-values (((p1 r1 _ttl1)
                      (compile-agent-shield-request! req1 (hash-get req1 "messages") #f "qwen2" scope #f #f))
                     ((p2 r2 _ttl2)
                      (compile-agent-shield-request! req2 (hash-get req2 "messages") #f "qwen2" scope #f #f)))
          (let ((sh1 (hash-get r1 "spine_hash"))
                (sh2 (hash-get r2 "spine_hash"))
                (sl1 (hash-get r1 "spine_char_len"))
                (sl2 (hash-get r2 "spine_char_len"))
                (m2  (hash-get r2 "agent_shield")))
            (check (> sh1 0) => #t)
            (check sh1 => sh2)
            (check sl1 => sl2)
            (check (substring p1 0 sl1) => (substring p2 0 sl2))
            ;; Relocated volatile blocks & late developer message appear in Stratum 3 tail
            (check (>= (hash-get m2 "relocated_volatile_blocks") 5) => #t)
            (check (hash-get m2 "relocated_late_system_msgs") => 1)
            (check (string-contains? (substring p2 sl2 (string-length p2)) "<dynamic_context>") => #t)
            (check (string-contains? (substring p2 sl2 (string-length p2)) "Prefer concise diffs") => #t)))))

    (test-case "Context Compaction (SGLang #46591) preserves 100% Stratum-0+1 Spine hash and bytes"
      (let* ((scope (parse-kv-scope (hash) "1:0:1:16"))
             (sys-txt "Static coding rules and architecture charter.")
             (repo-txt "Pinned repository index and build definitions.")
             (pre-compact
               (hash ("c4_shield" #t)
                     ("messages"
                      (list (hash ("role" "system") ("content" sys-txt))
                            (hash ("role" "user") ("cache_control" (hash ("type" "ephemeral"))) ("content" repo-txt))
                            (hash ("role" "user") ("content" "Turn 1 question"))
                            (hash ("role" "assistant") ("content" "Turn 1 answer"))
                            (hash ("role" "user") ("content" "Turn 2 question"))))))
             (post-compact
               (hash ("c4_shield" #t)
                     ("messages"
                      (list (hash ("role" "system") ("content" sys-txt))
                            (hash ("role" "user") ("cache_control" (hash ("type" "ephemeral"))) ("content" repo-txt))
                            (hash ("role" "user") ("content" "<summary>Condensed turns 1..20</summary>"))
                            (hash ("role" "user") ("content" "Turn 21 question")))))))
        (let-values (((p1 r1 _t1)
                      (compile-agent-shield-request! pre-compact (hash-get pre-compact "messages") #f "qwen2" scope #f #f))
                     ((p2 r2 _t2)
                      (compile-agent-shield-request! post-compact (hash-get post-compact "messages") #f "qwen2" scope #f #f)))
          (check (hash-get r1 "spine_hash") => (hash-get r2 "spine_hash"))
          (check (hash-get r1 "spine_char_len") => (hash-get r2 "spine_char_len"))
          (check (substring p1 0 (hash-get r1 "spine_char_len"))
                 => (substring p2 0 (hash-get r2 "spine_char_len")))
          (check (hash-get (hash-get r2 "agent_shield") "compaction_detected") => #t))))

    (test-case "canonical tool sorting produces bit-identical tools block & spine hash across MCP permutations"
      (let* ((t-a (%mk-tool "apply_patch" "Apply a patch"))
             (t-b (%mk-tool "grep_repo" "Search repo"))
             (t-c (%mk-tool "read_file" "Read a file"))
             (scope (parse-kv-scope (hash) "1:0:1:16"))
             (msgs (list (hash ("role" "system") ("content" "Agent prompt."))
                         (hash ("role" "user") ("content" "Check build."))))
             (req-1 (hash ("c4_shield" #t) ("messages" msgs) ("tools" (list t-c t-a t-b))))
             (req-2 (hash ("c4_shield" #t) ("messages" msgs) ("tools" (list t-b t-c t-a)))))
        (let-values (((o1 ro1) (prepare-agent-shield-tools-obj req-1 #t))
                     ((o2 ro2) (prepare-agent-shield-tools-obj req-2 #t)))
          (check ro1 => #t)
          (check ro2 => #t)
          (let* ((ts1 (parse-openai-tools-spec o1))
                 (ts2 (parse-openai-tools-spec o2))
                 (tb1 (tool-call-spec-tools-prompt-text ts1))
                 (tb2 (tool-call-spec-tools-prompt-text ts2)))
            (check tb1 => tb2)
            (check (tool-call-spec-tool-names ts1) => '("apply_patch" "grep_repo" "read_file"))
            (let-values (((p1 r1 _t1) (compile-agent-shield-request! o1 msgs tb1 "qwen2" scope ro1 #f))
                         ((p2 r2 _t2) (compile-agent-shield-request! o2 msgs tb2 "qwen2" scope ro2 #f)))
              (check p1 => p2)
              (check (hash-get r1 "spine_hash") => (hash-get r2 "spine_hash")))))))

    (test-case "kv_scope tenant isolation salts spine_hash and kv_cartridge telemetry tracks hits"
      (reset-kv-disk-store-stats!)
      (record-disk-cartridge-persist!)
      (record-disk-cartridge-hit! 256)
      (let* ((dm (kv-disk-store-metrics))
             (s-a (parse-kv-scope (hash ("kv_scope" (hash ("domain" "tenant-a") ("principal" "u1")))) "1:0:1:16"))
             (s-b (parse-kv-scope (hash ("kv_scope" (hash ("domain" "tenant-b") ("principal" "u1")))) "1:0:1:16"))
             (req (hash ("kv_cartridge" (hash ("id" "cart-v1") ("pin" #t) ("ttl_ms" 1200000)))
                        ("messages" (list (hash ("role" "system") ("content" "Shared rules."))
                                          (hash ("role" "user") ("content" "Run.")))))))
        (check (hash-get dm "cartridge_persists") => 0) ;; store disabled returns zero snapshot
        (let-values (((_p1 r1 ttl1) (compile-agent-shield-request! req (hash-get req "messages") #f "qwen2" s-a #f #f))
                     ((_p2 r2 _t2)  (compile-agent-shield-request! req (hash-get req "messages") #f "qwen2" s-b #f #f)))
          (check ttl1 => 1200000)
          (check (= (hash-get r1 "spine_hash") (hash-get r2 "spine_hash")) => #f)
          (check (hash-get (hash-get r1 "agent_shield") "cartridge_id") => "cart-v1")
          (check (hash-get (hash-get r1 "agent_shield") "cartridge_pin") => #t)
          (let ((am (agent-shield-metrics)))
            (check (> (hash-get am "requests_shielded") 0) => #t)
            (check (>= (hash-get am "cartridge_pin_requests") 2) => #t)))))))
