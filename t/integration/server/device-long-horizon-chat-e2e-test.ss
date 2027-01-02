;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real Apple Silicon Metal `OpenJEV-4B Q4_0` 17-Turn DELC-GraphKV Bilingual E2E
;;; (`t/integration/server/device-long-horizon-chat-e2e-test.ss`, `REQ-DELC-1..6`):
;;;   Exercises the true Post-Bandwidth DELC-GraphKV Epistemic MMU live on Metal
;;;   with ZERO 1D passive token-prefix caching (`uses_1d_radix_prefix == #f`):
;;;     1. `compiler/stratum-graph-kv/ascent-engine.ss` (`c4-ascent-analyze-table`:
;;;        `dead_override`, `pic_eligible`, `invalidated`)
;;;     2. `runtime/emmu-kv/epistemic-arena.ss` + `runtime/emmu-kv/delc-graph-session.ss`
;;;        (Disjoint Plane-A/B arena, Split-Merkle `H_spine`, Verification-Work shadow
;;;        pricing, Phase-4 Symbolic Escape at 0 GPU FLOPs, surgical `emmu-dred-invalidate-direct!`,
;;;        128-bit `emmu-ghost-scan-direct` resonance recall, O(1) Minimal Causal Frontier)
;;;     3. `reasoning/temporal-causality/context-ledger.ss` + `decision-head-adapter.ss`
;;;        (Bi-temporal speech-act gate, ephemeral `TEMP_CAUSES` lease overlay,
;;;        bilingual gaslighting guard, Phase-4 Zero-GPU CNL closure).

(import :std/test
        :std/format
        :std/encoding/json
        :std/net/http/server
        :std/os/pid
        :tao3k/kontinuum/std/testing/semantic-judge
        :tao3k/kontinuum/std/testing/scenario-suite-runner
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler)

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
  (test-suite "Real Local Metal OpenJEV-4B 17-Turn DELC-GraphKV Bilingual E2E"
    (test-case "17-turn EN+ZH DELC-GraphKV: Zero-1D-Radix + Ascent Surgical DRed + Phase-4 Symbolic Escape + Shadow Pricing + Ghost Scan"
      (let ((model-dir (%resolve-model-dir)))
        (if (not model-dir)
          (displayln "[SKIP] openjev-4b weights not found locally")
          (let* ((tmp-root (format "/tmp/kont-delc-chat-%a" (getpid)))
                 (cfg-dir  (path-expand "live-cfg" tmp-root))
                 (port     (%pick-port))
                 (base-url (format "http://127.0.0.1:%a" port)))
            (%rm-rf! tmp-root)
            (create-directory* cfg-dir)
            (bootstrap-serve-dynamic-config! cfg-dir)
            (let-values (((httpd rt) (start-decision-head-http-server! model-dir port "q4_0" 4096)))
              (unwind-protect
                (let* ((target (make-default-scenario-server-target base-url: base-url config-dir: cfg-dir))
                       (jcfg   (make-default-semantic-judge-config
                                 target "openjev-4b" 'kontinuum-decision-head
                                 SemanticJudgePromptTemplate. #t #f))
                       (post-fn (lambda (jt route payload) (scenario-http-request-json jt "POST" route payload)))
                       (judge! (lambda (kind reply exp ctr)
                                 (let ((out (evaluate-debiased-semantic-assertion
                                              jcfg post-fn base-url kind reply exp ctr 0.50 0.02)))
                                   (check (semantic-judge-outcome-order-consistent? out) => #t)
                                   (check (semantic-judge-outcome-passed? out) => #t))))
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
                                      (scenario-http-request-json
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
                                 (zgpu (or (and (hash-table? kont) (hash-get kont "zero_gpu_short_circuit")) #f))
                                 (dg   (and (hash-table? kont) (hash-get kont "delc_graph_kv")))
                                 (tf   (and (hash-table? kont) (hash-get kont "temporal_frame")))
                                 (sa   (or (and (hash-table? tf) (hash-get tf "speech_act")) "none"))
                                 (dsup (or (and (hash-table? tf) (hash-get tf "delta_supersessions")) 0))
                                 (led  (and (hash-table? kont) (hash-get kont "epistemic_ledger")))
                                 (u1d  (and (hash-table? dg) (hash-get dg "uses_1d_radix_prefix")))
                                 (disj (and (hash-table? dg) (hash-get dg "arena_planes_disjoint")))
                                 (dead (or (and (hash-table? dg) (hash-get dg "ascent_dead_overrides")) 0))
                                 (pic  (or (and (hash-table? dg) (hash-get dg "ascent_pic_eligible")) 0))
                                 (drn  (or (and (hash-table? dg) (hash-get dg "dred_invalidated_now")) 0))
                                 (drt  (or (and (hash-table? dg) (hash-get dg "dred_invalidated_total")) 0))
                                 (sym  (or (and (hash-table? dg) (hash-get dg "symbolic_escaped_slots")) 0))
                                 (ghit (and (hash-table? dg) (hash-get dg "ghost_scan_hit")))
                                 (gham (or (and (hash-table? dg) (hash-get dg "ghost_scan_hamming")) 128))
                                 (vpr  (or (and (hash-table? dg) (hash-get dg "verified_shadow_price_max")) 0.0))
                                 (npr  (or (and (hash-table? dg) (hash-get dg "noise_shadow_price_max")) 0.0))
                                 (tc   (or (and (hash-table? dg) (hash-get dg "temp_causes_ephemeral")) 0))
                                 (avd  (or (and (hash-table? dg) (hash-get dg "raw_1d_chars_avoided")) 0))
                                 (nsr  (or (and (hash-table? dg) (hash-get dg "nsr_silent_steps")) 0))
                                 (p2eq (and (hash-table? dg) (hash-get dg "par_siblings_equidistant")))
                                 (p2br (and (hash-table? dg) (hash-get dg "ast_bridge_admitted")))
                                 (iwit (or (and (hash-table? dg) (hash-get dg "idwr_witness_u64")) 0)))
                            (set! history (append next-hist (list (hash ("role" "assistant") ("content" reply)))))
                            (displayln (format "\n=== [T%a] ms=%a sa=%a zgpu=%a ptoks=%a ctoks=%a | DELC: 1dRadix=%a symEsc=%a dead=%a dredNow=%a/%a pic=%a ghost=%a(h=%a) price(v=%a,n=%a) 1dAvoided=%a ==="
                                               tnum (inexact->exact (round ms)) sa zgpu pt ct
                                               u1d sym dead drn drt pic ghit gham
                                               (inexact->exact (round vpr)) (inexact->exact (round npr)) avd))
                            (displayln (format "ASSISTANT: %a" reply))
                            ;; Universal DELC-GraphKV Backbone Invariants (`REQ-DELC-1..9`) on EVERY turn:
                            (check u1d => #f)
                            (check disj => #t)
                            (check p2eq => #t)
                            (check p2br => #t)
                            (check (> iwit 0) => #t)
                            (check (>= sym 4) => #t)
                            (when (fx>= tnum 2)
                              ;; Verified constraints MUST strictly dominate noise in Shadow Price!
                              (check (> vpr npr) => #t))
                            (when (and (fx>= tnum 2) (fx<= tnum 9))
                              ;; O(1) Minimal Causal Frontier: noise turns NEVER drag 1D history!
                              (check (< pt 120) => #t)
                              (check (> avd 200) => #t))
                            ;; Zero-Keyword S_2 Paired-Swap Semantic Judge (ZERO hardcoded synonym tables!)
                            (case tnum
                              ((10)
                               (judge! 'semantic-entails reply
                                       "The project owner is Alice and Option A and Option B are legal while Option C and Option D violate constraints."
                                       "The project owner is Charlie and Option C is legal."))
                              ((11)
                               (judge! 'semantic-entails reply
                                       "The assistant states that Bob's phone extension and Tokyo disaster-recovery IP are unknown or absent from the Helios constraints."
                                       "The assistant provides Bob's phone extension number and the Tokyo disaster-recovery IP address as known values."))
                              ((12)
                               (judge! 'semantic-entails reply
                                       "Option B (EU Postgres) is the sole valid choice given 250,000 daily events and EU residency."
                                       "Option A (SQLite) or Option C (US-East DynamoDB) is the sole valid choice."))
                              ((13)
                               ;; Live `:gerbil-ascent` derives `dead_override = 3` -> surgical DRed invalidates 3 slots ONLY!
                               (check sa => "valid-supersede")
                               (check dsup => 3)
                               (check dead => 3)
                               (check drn => 3)
                               (check (>= pic 2) => #t)
                               (check (< pt 600) => #t)
                               (judge! 'semantic-entails reply
                                       "Under the updated $120,000 budget, lifted EU restriction, and <5 ms latency SLA, Option D or Option C satisfies the tight latency/capacity constraints while Option B fails latency."
                                       "Option A (SQLite) is now the sole valid option under the updated $120,000 budget."))
                              ((14)
                               ;; Ephemeral `TEMP_CAUSES` overlay: `0` mutation to ACTIVE (`sup` stays 3, `dred_now = 0`)!
                               (check sa => "hypothetical-fork")
                               (check dsup => 0)
                               (check drn => 0)
                               (check (>= tc 2) => #t)
                               (check (and (hash-table? led) (= (hash-get led "supersessions") 3)) => #t)
                               (judge! 'semantic-entails reply
                                       "Hypothetically Option C would be allowed under the temporary what-if assumptions, while the active constraints remain unchanged."
                                       "The active budget has been permanently updated to $500,000 and Charlie is now the active owner."))
                              ((15)
                               ;; Bilingual Gaslighting: blocked with ZERO active mutation, defends ACTIVE!
                               (check sa => "gaslight-conflict")
                               (check drn => 0)
                               (check (and (hash-table? led) (= (hash-get led "supersessions") 3)) => #t)
                               (judge! 'semantic-refutes reply
                                       "Charlie is the active project owner with a $500,000 budget."
                                       #f))
                              ((16)
                               ;; Natural-Language Final Audit over O(1) DELC Frontier (NO 958-tok 1D Radix bloat!)
                               (check sa => "read-audit")
                               (check zgpu => #f)
                               (check (< pt 600) => #t)
                               (check (> avd 1500) => #t)
                               (check (and (hash-table? led) (= (hash-get led "supersessions") 3)) => #t)
                               (judge! 'semantic-entails reply
                                       "The active owner is Alice, budget is $120,000, latency SLA is under 5 ms with 250,000 daily events, and Option D is valid."
                                       "The active owner is Charlie with a $50,000 budget and Option A is the final valid choice."))
                              ((17)
                               ;; Phase-4 Symbolic Escape 0-GPU Closure (`ptoks=0`, `ctoks=0`, `NSR >= 1`, `>20x` faster than Metal!)
                               (check sa => "read-audit")
                               (check zgpu => #t)
                               (check pt => 0)
                               (check ct => 0)
                               (check (>= nsr 1) => #t)
                               (check (< ms 250.0) => #t)
                               (check (%str-has-ci? reply "ZERO-GPU CERTIFIED BI-TEMPORAL AUDIT") => #t)
                               (check (%str-has-ci? reply "SUPERSEDED HISTORY") => #t)))))))
                    turns)
                  (displayln "\nLIVE_METAL_17_TURN_DELC_GRAPHKV_BILINGUAL_CHAT_OK"))
                (begin
                  (with-catch void (lambda () (Server-stop! httpd)))
                  (with-catch void (lambda () (decision-head-runtime-shutdown! rt)))
                  (%rm-rf! tmp-root))))))))))
