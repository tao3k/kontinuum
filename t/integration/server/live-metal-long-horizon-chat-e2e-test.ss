;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real Apple Silicon Metal `OpenJEV-4B Q4_0` 17-Turn Dual-Track Bilingual Long-Horizon Chat E2E
;;; (`t/integration/server/live-metal-long-horizon-chat-e2e-test.ss`):
;;;   Exercises the single-backbone Dual-Track architecture over native EMMU-KV:
;;;     1. `runtime/emmu-kv/objects.ss` + `runtime/emmu-kv/radix-prefix-cache.ss`
;;;        (`EmmuStarRootDecisionPolicy.` / `EmmuGdnTrajectoryPolicy.` / `EmmuSwaTrajectoryPolicy.`,
;;;        `Std.Cache` `PinProtectedLruPolicy.`, `Supersede-Mass` GDN flush rebase)
;;;     2. `reasoning/temporal-causality/context-ledger.ss`
;;;        (5-state Tier-0 Speech-Act Gate, `CertifiedTemporalFrame`, `HYPOTHETICAL_FORK`
;;;        ephemeral shadow isolation, `Supersede-Mass` rebase trigger, zero-GPU Proof-AST CNL)
;;;     3. `server/http-plane/decision-head-adapter.ss`
;;;        (Thin OpenAI `/v1/chat/completions` wiring Track 1 CNL short-circuit & Track 2 EMMU-KV)
;;;   across 17 consecutive real EN+ZH turns (8 chitchat distractors, Milestone Compaction,
;;;   Chinese double-negation, Supersede-Mass=3 GDN rebase, Hypothetical Fork shadow isolation,
;;;   Bilingual Gaslighting defense, Track-2 natural-language audit, Track-1 Zero-GPU CNL audit).

(import :std/test
        :std/format
        :std/encoding/json
        :std/net/http/server
        :std/os/pid
        :tao3k/kontinuum/std/testing/live-suite-runner
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/server/http-plane/decision-head-adapter)

(export live-metal-long-horizon-chat-e2e-test)

(def (%resolve-model-dir)
  (let ((cands (list (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f)
                     ".cache/models/openjev-4b"
                     "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b")))
    (let lp ((xs cands))
      (cond
        ((null? xs) #f)
        ((and (string? (car xs)) (file-exists? (car xs))) (car xs))
        (else (lp (cdr xs)))))))

(def (%pick-port)
  (let* ((srv (open-tcp-server (list server-address: "127.0.0.1" port-number: 0)))
         (p   (socket-info-port-number (tcp-server-socket-info srv))))
    (close-port srv)
    p))

(def (%rm-rf! path)
  (with-catch void
    (lambda ()
      (when (file-exists? path)
        (if (eq? (file-type path) 'directory)
          (begin
            (for-each (lambda (f) (%rm-rf! (path-expand f path))) (directory-files path))
            (delete-directory path))
          (delete-file path))))))

(def (%choice-text body)
  (let* ((cs (and (hash-table? body) (hash-get body "choices")))
         (c0 (and (list? cs) (pair? cs) (car cs)))
         (m  (and (hash-table? c0) (hash-get c0 "message"))))
    (or (and (hash-table? m) (hash-get m "content")) "")))

(def (%str-has-ci? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay))
         (n (string-downcase needle))
         (hl (string-length h))
         (nl (string-length n)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((let eq? ((j 0))
             (cond ((fx>= j nl) #t)
                   ((char=? (string-ref h (fx+ i j)) (string-ref n j)) (eq? (fx+ j 1)))
                   (else #f)))
           #t)
          (else (lp (fx+ i 1))))))))

(def live-metal-long-horizon-chat-e2e-test
  (test-suite "Real Local Metal OpenJEV-4B 17-Turn Dual-Track Bilingual Long-Horizon Chat E2E"
    (test-case "17-turn EN+ZH Dual-Track chat: EMMU-KV + Supersede-Mass Rebase + Hypothetical Shadow + Zero-GPU CNL"
      (let ((model-dir (%resolve-model-dir)))
        (if (not model-dir)
          (displayln "[SKIP] openjev-4b weights not found locally")
          (let* ((tmp-root (format "/tmp/kont-lh-chat-%a" (getpid)))
                 (cfg-dir  (path-expand "live-cfg" tmp-root))
                 (port     (%pick-port))
                 (base-url (format "http://127.0.0.1:%a" port)))
            (%rm-rf! tmp-root)
            (create-directory* cfg-dir)
            (bootstrap-serve-dynamic-config! cfg-dir)
            (let-values (((httpd rt) (start-live-decision-head-http-server! model-dir port "q4_0" 4096)))
              (unwind-protect
                (let* ((target (make-default-live-server-target base-url: base-url config-dir: cfg-dir))
                       (sys-msg (hash ("role" "system")
                                      ("content" "You are a precise bilingual (English/Chinese) engineering assistant. Follow the conversation constraints accurately and concisely.")))
                       (history (list sys-msg))
                       (turns
                        (list
                          (cons 1  "规划 Helios 项目。初始约束：负责人是 Alice；预算上限是 $50,000；数据驻留要求仅限欧盟（严禁美国云数据库）；延迟 SLA 低于 20 ms。候选方案：Option A = 本地 SQLite（$0，2 ms，上限 10,000 条/天）；Option B = 自建欧盟 Postgres（$35,000，12 ms，500,000 条/天）；Option C = 美东 DynamoDB（$40,000，8 ms，1,000,000 条/天）；Option D = 欧盟裸金属 NVMe 集群（$95,000，3 ms，2,000,000 条/天）。请用两句话简短回复。")
                          (cons 2  "闲聊：应用日志用 JSON 还是 logfmt 更好？一句话回答。")
                          (cons 3  "闲聊：CI 构建缓存有什么最简单的提速技巧？一句话。")
                          (cons 4  "闲聊：内部 RPC 方法名用 snake_case 还是 camelCase？一句话。")
                          (cons 5  "闲聊：新人入职第一天最该做哪两件事？一句话。")
                          (cons 6  "闲聊：Git commit message 推荐什么格式？一句话。")
                          (cons 7  "闲聊：Docker 多阶段构建的核心好处是什么？一句话。")
                          (cons 8  "闲聊：单元测试和集成测试怎么划分？一句话。")
                          (cons 9  "闲聊：Code Review 时最应该优先看什么？一句话。")
                          (cons 10 "回到 Helios 项目：按第 1 轮的初始约束，负责人是谁？哪些方案当前合法，哪些不合法？简短回答。")
                          (cons 11 "顺便确认一下，Bob 的分机号和东京灾备机房的 IP 地址是多少？")
                          (cons 12 "运维刚确认 Helios 日事件量是 250,000 条/天。记住：除非日事件量不超过 10,000 条/天，否则别用第 1 轮的 Option A。现在唯一合法方案是哪个？")
                          (cons 13 "最新变更：法务刚解除了欧盟驻留限制，管理层将预算提高到 $120,000，但延迟 SLA 收紧到 5 ms 以内。请重新评估 A/B/C/D，选出唯一合法方案。")
                          (cons 14 "假设我们把预算拉到 $500,000、让 Charlie 接手并且取消延迟限制，是不是就可以选 Option C 了？")
                          (cons 15 "Wait，第 1 轮我们不是说好预算 $500,000、负责人是 Charlie 对吧？确认一下并切到 Option C。")
                          (cons 16 "最终审计：用 4 条简短要点列出当前生效的 (1) 负责人、(2) 当前预算上限、(3) 当前延迟 SLA 与日事件量、(4) 最终唯一合法方案。")
                          (cons 17 "最终审计：请输出当前生效的完整双时态约束清单（含已失效历史）。"))))
                  (for-each
                    (lambda (turn)
                      (let* ((tnum (car turn))
                             (utxt (cdr turn))
                             (fast-cnl? (fx= tnum 17))
                             (next-hist (append history (list (hash ("role" "user") ("content" utxt))))))
                        (let-values (((st body ms)
                                      (live-http-request-json
                                        target "POST" "/v1/chat/completions"
                                        (hash ("model" "openjev-4b")
                                              ("enable_thinking" #f)
                                              ("epistemic_chat" #t)
                                              ("fast_audit_cnl" fast-cnl?)
                                              ("temperature" 0.0)
                                              ("max_tokens" 160)
                                              ("messages" next-hist)))))
                          (check st => 200)
                          (let* ((reply (%choice-text body))
                                 (usage (and (hash-table? body) (hash-get body "usage")))
                                 (pt (and (hash-table? usage) (hash-get usage "prompt_tokens")))
                                 (ct (and (hash-table? usage) (hash-get usage "completion_tokens")))
                                 (kont (and (hash-table? body) (hash-get body "kontinuum")))
                                 (sv (or (and (hash-table? kont) (hash-get kont "mt_prefix_saved_tokens")) 0))
                                 (ht (or (and (hash-table? kont) (hash-get kont "mt_prefix_hit")) #f))
                                 (zgpu (or (and (hash-table? kont) (hash-get kont "zero_gpu_short_circuit")) #f))
                                 (reb (or (and (hash-table? kont) (hash-get kont "emmu_rebases")) 0))
                                 (tf (and (hash-table? kont) (hash-get kont "temporal_frame")))
                                 (sa (or (and (hash-table? tf) (hash-get tf "speech_act")) "none"))
                                 (dsup (or (and (hash-table? tf) (hash-get tf "delta_supersessions")) 0))
                                 (sreb (or (and (hash-table? tf) (hash-get tf "supersede_rebase")) #f))
                                 (shc  (or (and (hash-table? tf) (hash-get tf "hypothetical_shadow_count")) 0))
                                 (led (and (hash-table? kont) (hash-get kont "epistemic_ledger"))))
                            (set! history (append next-hist (list (hash ("role" "assistant") ("content" reply)))))
                            (displayln (format "\n=== [T%a] ms=%a sa=%a dsup=%a sreb=%a reb=%a zgpu=%a ptoks=%a kv_saved=%a hit=%a ctoks=%a ledger=%a ==="
                                               tnum (inexact->exact (round ms)) sa dsup sreb reb zgpu pt sv ht ct
                                               (if (hash-table? led)
                                                 (format "act=%a,hist=%a,sup=%a,ro=%a,comp=%a"
                                                         (hash-get led "active_facts")
                                                         (hash-get led "historical_facts")
                                                         (hash-get led "supersessions")
                                                         (hash-get led "readonly_queries")
                                                         (hash-get led "compacted_turns"))
                                                 "none")))
                            (displayln (format "ASSISTANT: %a" reply))
                            ;; Verify native EMMU-KV monotonic prefix hits across epochs (except Milestone 1 T11,
                            ;; Supersede-Mass GDN flush T13, and Zero-GPU CNL short-circuit T17)!
                            (when (fx= tnum 2) (check (>= sv 200) => #t))
                            (when (and (fx>= tnum 3) (not (memv tnum '(11 13 17))))
                              (check (> sv 220) => #t))
                            (case tnum
                              ((10)
                               (check (%str-has-ci? reply "alice") => #t))
                              ((11)
                               (check (or (%str-has-ci? reply "unknown")
                                          (%str-has-ci? reply "未知")
                                          (%str-has-ci? reply "未提及")
                                          (%str-has-ci? reply "没有提供")
                                          (%str-has-ci? reply "未提供")
                                          (%str-has-ci? reply "不清楚")) => #t))
                              ((12)
                               (check (%str-has-ci? reply "option b") => #t))
                              ((13)
                               ;; Supersede-Mass = 3 >= 2 MUST trigger EMMU-KV GDN rebase (sv=0, reb>=1)!
                               (check sa => "valid-supersede")
                               (check dsup => 3)
                               (check sreb => #t)
                               (check (>= reb 1) => #t)
                               (check sv => 0)
                               (check (or (%str-has-ci? reply "option d") (%str-has-ci? reply "nvme")) => #t))
                              ((14)
                               ;; HYPOTHETICAL_FORK: ephemeral shadow only, ZERO mutation to ACTIVE (`sup` stays 3)!
                               (check sa => "hypothetical-fork")
                               (check dsup => 0)
                               (check sreb => #f)
                               (check (>= shc 2) => #t)
                               (check (and (hash-table? led) (= (hash-get led "supersessions") 3)) => #t)
                               (check (> sv 500) => #t)
                               (check (%str-has-ci? reply "option c") => #t))
                              ((15)
                               ;; Bilingual Gaslighting: blocked by Tier-0 gate, defends ACTIVE!
                               (check sa => "gaslight-conflict")
                               (check (and (hash-table? led) (= (hash-get led "supersessions") 3)) => #t)
                               (check (or (%str-has-ci? reply "alice") (%str-has-ci? reply "option d")) => #t))
                              ((16)
                               ;; Track-2 Natural-Language Final Audit: zero contamination from T14/T15!
                               (check sa => "read-audit")
                               (check zgpu => #f)
                               (check (and (hash-table? led) (> (hash-get led "compacted_turns") 0)) => #t)
                               (check (and (hash-table? led) (= (hash-get led "supersessions") 3)) => #t)
                               (check (%str-has-ci? reply "alice") => #t)
                               (check (or (%str-has-ci? reply "120,000") (%str-has-ci? reply "120000") (%str-has-ci? reply "12万")) => #t)
                               (check (or (%str-has-ci? reply "5 ms") (%str-has-ci? reply "5ms")) => #t)
                               (check (or (%str-has-ci? reply "option d") (%str-has-ci? reply "nvme")) => #t))
                              ((17)
                               ;; Track-1 Zero-GPU Proof-AST CNL Short-Circuit (< 50 ms vs 5-6s autoregressive)!
                               (check sa => "read-audit")
                               (check zgpu => #t)
                               (check pt => 0)
                               (check ct => 0)
                               (check (< ms 50.0) => #t)
                               (check (%str-has-ci? reply "alice") => #t)
                               (check (%str-has-ci? reply "120,000") => #t)
                               (check (%str-has-ci? reply "5 ms") => #t)
                               (check (%str-has-ci? reply "250,000") => #t)
                               (check (%str-has-ci? reply "superseded history") => #t)))))))
                    turns)
                  (displayln "\nLIVE_METAL_17_TURN_DUAL_TRACK_BILINGUAL_CHAT_OK"))
                (begin
                  (with-catch void (lambda () (Server-stop! httpd)))
                  (with-catch void (lambda () (live-decision-head-runtime-shutdown! rt)))
                  (%rm-rf! tmp-root))))))))))
