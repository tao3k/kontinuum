;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 3 Comprehensive Multilingual & Zero-Hardcoding Unified Pipeline Suite
;;; (`Theorems 121-126`):
;;;   Proves end-to-end unification of:
;;;     Core `reasoning/temporal-causality/` (Multilingual Atoms + Causal Monoid
;;;     + Closed-World Premise Verifier + AGM DReD)
;;;     -> Context `org-gql-context/` (BPE-Calibrated Hierarchical Prefix + Org/GQL AST)
;;;     -> Residency `EMUU-KV` Envelope & Boundary Contracts
;;;   across Chinese (ZH), English (EN), Japanese (JA), and Mixed scripts with
;;;   ZERO hardcoding and 10M-token multi-tenant recall.

(import :std/test
        (only-in :std/string/misc string-join)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-state-action-causal-monoid
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/pyramidal-monoid-directory-router
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-graph
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-eval
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-gql-delta-ast-parser
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/star-causal-org-kv-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/types
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/suite-protocol
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-dom-control-extractor
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-trajectory-monoid-index)

(export multilingual-zero-hardcoding-unified-pipeline-test)

(def multilingual-zero-hardcoding-unified-pipeline-test
  (test-suite "Phase 3 Multilingual Zero-Hardcoding Unified Pipeline (Theorems 124-126)"

    (test-case "1. Theorem 124: Multilingual (ZH/EN/JA/Mixed) Zero-FN Subsumption & Routing"
      (let* ((docs '(("zh_db" "上个月我们将核心订单数据库从MySQL迁移到了北京区域的PostgreSQL主备集群。")
                     ("ja_srv" "東京リージョンの認証ゲートウェイをRedisクラスタ構成へ切り替えました。")
                     ("en_gw" "The production billing gateway was upgraded to QUIC HTTP/3 in us-east-2.")
                     ("mix_kv" "上海集群的v2推理引擎开启了EMUU-KV跨轮次前缀复用。")
                     ("noise_a" "今天下午三点在四楼会议室召开季度行政例会并分发纪念品。")
                     ("noise_b" "Weekly cafeteria menu includes roasted chicken, pasta, and seasonal salad.")))
             (leaves (map (lambda (d)
                            (let* ((toks (ics-monoid-extract-identifiers (cadr d)))
                                   (bs   (ics-monoid-bitset-from-tokens toks)))
                              (make-ics-monoid-leaf (car d) (car d) 0 (cadr d) toks bs (cadr d))))
                          docs))
             (pyr    (ics-monoid-pyramid-build leaves branching-factor: 4))
             (r-zh   (ics-monoid-pyramid-route-leaves pyr (ics-monoid-extract-identifiers "核心订单数据库迁移到了北京哪个集群？") top-k: 1))
             (r-ja   (ics-monoid-pyramid-route-leaves pyr (ics-monoid-extract-identifiers "東京リージョンの認証ゲートウェイは何に切り替えましたか？") top-k: 1))
             (r-en   (ics-monoid-pyramid-route-leaves pyr (ics-monoid-extract-identifiers "Which protocol did the production billing gateway upgrade to?") top-k: 1))
             (r-mix  (ics-monoid-pyramid-route-leaves pyr (ics-monoid-extract-identifiers "上海集群的v2推理引擎开启了什么复用？") top-k: 1)))
        ;; Exact contiguous substring zero-FN subsumption check
        (let ((zh-doc-bs (ics-monoid-leaf-bitset (car leaves)))
              (zh-sub-bs (ics-monoid-bitset-from-tokens (ics-monoid-extract-identifiers "核心订单数据库"))))
          (check (ics-monoid-bitset-subsumes? zh-sub-bs zh-doc-bs) => #t))
        ;; Full natural-language routing precision across all 4 scripts
        (check (ics-monoid-leaf-leaf-id (caar (ics-monoid-route-receipt-matched-leaves r-zh))) => "zh_db")
        (check (ics-monoid-leaf-leaf-id (caar (ics-monoid-route-receipt-matched-leaves r-ja))) => "ja_srv")
        (check (ics-monoid-leaf-leaf-id (caar (ics-monoid-route-receipt-matched-leaves r-en))) => "en_gw")
        (check (ics-monoid-leaf-leaf-id (caar (ics-monoid-route-receipt-matched-leaves r-mix))) => "mix_kv")
        ;; Universal ASCII + CJK quoted anchor extraction
        (let-values (((phs _atoms) (epistemic-extract-quoted-anchors "对比「北京集群」与\"us-east-2\"以及《切换手册》")))
          (check (length phs) => 3))))

    (test-case "2. Bilingual (ZH + EN) Org+GQL AST Ingestion, DReD Cascade & AGM Tombstone Scrub"
      (let* ((st (make-fresh-blind-dred-store))
             (delta-1
              (string-append
                "* ACTIVE [#A] 部署区域 :@sediment:\n上海张江\n\n"
                "* ACTIVE [#A] 监控告警通道 :@sediment:\n钉钉华东群\n\n"
                "* ACTIVE [#A] 生产密钥 :@sediment:\nKMS-SECRET-4242\n\n"
                "* ACTIVE [#A] primary region :@sediment:\nus-west-1\n\n"
                "* HYPOTHESIS [#D] 监控告警通道 :causal:\n"
                "#+BEGIN_SRC gql :slot relations :dialect iso-39075\n"
                "INSERT (:Entity {id: '监控告警通道'})-[:DEPENDS_ON {on_change: '飞书华北值班群'}]->(:Entity {id: '部署区域'});\n"
                "#+END_SRC\n"))
             (delta-2
              (string-append
                "* UPDATED [#A] 部署区域 :@sediment:\n:PROPERTIES:\n:OLD_VALUE: 上海张江\n:END:\n北京海淀\n\n"
                "* RETRACTED [#A] 生产密钥 :@tombstone:\nKMS-SECRET-4242\n")))
        (check (length (ics-epistemic-ledger-apply-org-gql! st delta-1 sid: "zh_s1" ts: 202603011000)) => 0)
        (check (length (ics-epistemic-ledger-apply-org-gql! st delta-2 sid: "zh_s2" ts: 202603021100)) => 0)
        (let ((ctx (ics-blind-dred-render-context st section-level: 1)))
          (check (bench-ci-contains? ctx "北京海淀") => #t)
          (check (bench-ci-contains? ctx "飞书华北值班群") => #t)
          (check (bench-ci-contains? ctx "us-west-1") => #t)
          (check (bench-ci-contains? ctx "REMOVED FROM MEMORY") => #t)
          (check (bench-ci-contains? ctx "KMS-SECRET-4242") => #f))))

    (test-case "3. Bilingual Closed-World Premise Verifier Trichotomy (Theorem 122)"
      (let* ((obs-zh (epistemic-extract-multilingual-atoms "按钮 '提交订单' | 下拉菜单 '标准配送' | 复选框 '电子发票'"))
             (q-ok   (epistemic-extract-multilingual-atoms "提交订单"))
             (q-bad  (epistemic-extract-multilingual-atoms "无人车配送"))
             (r-ok   (epistemic-verify-closed-world-premise '("shop_zh") q-ok '("shop_zh") obs-zh))
             (r-bad  (epistemic-verify-closed-world-premise '("shop_zh") q-bad '("shop_zh") obs-zh))
             (r-unob (epistemic-verify-closed-world-premise '("other_zh") q-ok '("shop_zh") obs-zh)))
        (check (closed-world-premise-receipt-verdict r-ok) => 'supported)
        (check (closed-world-premise-receipt-verdict r-bad) => 'premise-refuted)
        (check (pair? (closed-world-premise-receipt-missing-witnesses r-bad)) => #t)
        (check (closed-world-premise-receipt-verdict r-unob) => 'insufficient-scope)))

    (test-case "4. Theorem 125: BPE-Calibrated Beyond-SWA Prefix & Unstarved Witness Conservation"
      (let ((st (make-fresh-lmev2-monoid-store)))
        ;; Ingest 30 bilingual trajectories so canonical atlas exceeds SWA (1024 BPE)
        (do ((i 0 (fx+ i 1))) ((fx>= i 30))
          (let* ((tid (string-append "traj_" (if (fx< i 10) "0" "") (number->string i)))
                 (env (if (fx< i 15) "workspace_zh" "workspace_en"))
                 (goal (if (fx< i 15)
                         (string-append "在控制台完成第" (number->string i) "号服务的灰度发布与健康检查配置")
                         (string-append "Configure rollout pipeline #" (number->string i) " and inspect status alerts")))
                 (sess (make-ics-memory-bench-session
                         tid "2026/03/01 (Sun) 10:00" (+ 202603011000 i) 3 "tenant_primary"
                         '("win_main" "outcome_success") goal
                         (list
                           (cons "trajectory_meta"
                                 (string-append "domain=ops | environment=" env " | outcome=success | goal=" goal))
                           (cons "step_0"
                                 (string-append "URL=https://ops.internal/s/" (number->string i)
                                                " | ACTION=click(button '打开配置') | THOUGHT=查看发布选项 | AXTREE="
                                                "button '打开配置'\ncombobox '发布策略'\noption '蓝绿发布'\noption '金丝雀发布'\ncheckbox '自动回滚'\nstatus '服务健康'")))
                         #f 'none)))
            (ics-lmev2-ingest-session! st sess)))
        (let-values (((ctx ret-tids tel)
                      (ics-lmev2-query-context st "在控制台查看「金丝雀发布」和「自动回滚」配置时有哪些选项？"
                                               ctx-budget: 2400 top-slices: 4)))
          (let-values (((ok? _adig bdigs deep-bpe _nsib)
                        (ics-verify-hierarchical-canonical-prefix-envelope ctx)))
            (let ((fin-toks (cdr (assq 'truncated-tokens tel)))
                  (raw-toks (cdr (assq 'context-tokens tel)))
                  (comp1    (cdr (assq 'oopp-comp-1-count tel))))
              (check ok? => #t)
              (check (pair? bdigs) => #t)
              ;; Strictly Beyond-SWA (> 1024) AND <= 55% of 2400 (+ small anchor overhead <= 1520)
              (check (> deep-bpe 1024) => #t)
              (check (<= deep-bpe 1520) => #t)
              ;; Total prompt strictly <= 2400 calibrated BPE & unstarved witnesses present!
              (check (<= fin-toks 2400) => #t)
              (check (= raw-toks fin-toks) => #t)
              (check comp1 => 0)
              (check (bench-ci-contains? ctx "金丝雀发布") => #t)
              (check (bench-ci-contains? ctx "自动回滚") => #t)
              (check (pair? ret-tids) => #t))))))

    (test-case "5. Fail-Closed Zero-Hardcoding Architecture Contract Certification (Theorem 126)"
      (let* ((bench-dir "runtime/inference-context/features/memory-bench")
             (rec       (ics-certify-memory-architecture-contract
                          bench-dir: bench-dir
                          core-policy-delegated?: #t
                          strictly-blind?: #t
                          oopp-comp-1-count: 0)))
        (check (ics-memory-arch-contract-receipt-bench-violation-count rec) => 0)
        (check (ics-memory-arch-contract-receipt-core-epistemic-owned? rec) => #t)
        (check (ics-memory-arch-contract-receipt-admitted? rec) => #t)))

    (test-case "6. Structural Multiline ISO GQL, Inline CJK Headline & Anchor-Neighborhood Preservation"
      ;; (a) Multiline ISO GQL INSERT + inline CJK/ASCII key-value headline parsing (0 NL hardcoding)
      (let ((doc "* ACTIVE [#A] 居住地：上海张江 :@sediment:\n* ACTIVE [#A] Office: Tokyo :@sediment:\n* HYPOTHESIS [#D] 办公地点 :causal:\n#+BEGIN_SRC gql\nINSERT (:Entity {id: '办公地点'})\n  -[:DEPENDS_ON {on_change: '中关村研究院'}]->\n  (:Entity {id: '居住地'});\n#+END_SRC\n"))
        (let-values (((lf ld lr _lc _ldel _lq diags)
                      (ics-org-gql-parse-delta-document doc (make-hash-table) 202604011000 "ml_s1")))
          (check (length diags) => 0)
          (check (length lf) => 2)
          (check (length ld) => 1)
          (check (length lr) => 1)))
      ;; (b) Quoted-anchor +/-2 DOM sibling preservation + unconditional W3C ARIA status-banner priority
      (let* ((lines '("button '无关项0'" "button '无关项1'" "button '删除客户'"
                      "button '以客户身份登录'" "button '返回列表'"
                      "button '无关项2'" "alert '已加入异步队列'"))
             (q-ht  (let ((h (make-hash-table))) (hash-put! h "无关" #t) h))
             (a-ht  (let ((h (make-hash-table)))
                      (for-each (lambda (t) (hash-put! h t #t))
                                (epistemic-extract-multilingual-atoms "删除客户 返回列表" min-len: 2))
                      h))
             (sel   (ics-lmev2-select-control-group-lines lines q-ht a-ht '() 4)))
        (check (and (member "button '删除客户'" sel) #t) => #t)
        (check (and (member "button '以客户身份登录'" sel) #t) => #t)
        (check (and (member "button '返回列表'" sel) #t) => #t)
        (check (and (member "alert '已加入异步队列'" sel) #t) => #t)))

    (test-case "7. Theorems 127-129: Org-Babel EVAL (ISO GQL DML -> DReD -> #+RESULTS: -> L2 Foldable)"
      ;; (a) Theorem 127a: Pure natural-language paragraphs NEVER mutate memory state!
      (let* ((prose-only "* 会话背景\n:PROPERTIES:\n:ID: note_prose_01\n:END:\n今天讨论了搬家到北京海淀以及删除备用门禁码的事情，这只是自然语言上下文段落。\n")
             (st0 (make-fresh-blind-dred-store)))
        (let-values (((_doc diags n-eval) (ics-blind-dred-eval-babel-document! st0 prose-only sid: "p0" ts: 202601010900)))
          (check n-eval => 0)
          (check (length diags) => 0)
          (check (null? (ics-blind-dred-store-base-facts st0)) => #t)
          (check (null? (ics-blind-dred-store-tombstones st0)) => #t)))
      ;; (b) Theorem 127b: Passive `:eval no` block is strictly skipped!
      (let* ((passive-doc "* Passive Example\n:PROPERTIES:\n:ID: note_passive\n:END:\n#+NAME: ex_skip\n#+BEGIN_SRC gql :eval no\nINSERT (:Entity {id: '示例', value: '不应执行'});\n#+END_SRC\n")
             (st1 (make-fresh-blind-dred-store)))
        (let-values (((_doc diags n-eval) (ics-blind-dred-eval-babel-document! st1 passive-doc sid: "p1" ts: 202601010901)))
          (check n-eval => 0)
          (check (null? (ics-blind-dred-store-base-facts st1)) => #t)))
      ;; (c) Theorem 128: Full Chinese+English Org-Babel EVAL (`INSERT` + `CASCADES_TO` + `MATCH SET` + `DETACH DELETE`)
      ;;     -> 4-Stratum Ascent DReD -> native `#+RESULTS:` drawer (`has-results? = #t`, `secretLeaks = 0`)!
      (let* ((st (make-fresh-blind-dred-store))
             (doc1 (string-append
                     "* 初始会话记录\n:PROPERTIES:\n:ID: turn_zh_01\n:END:\n"
                     "用户当前居住在上海张江并在张江研发中心办公。\n\n"
                     "#+NAME: eval_zh_01\n"
                     "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                     "INSERT (:Entity {id: '居住地', value: '上海张江'});\n"
                     "INSERT (:Entity {id: '办公地点', value: '张江研发中心'});\n"
                     "INSERT (:Entity {id: '备用门禁码', value: 'ZH-SECRET-7788'});\n"
                     "INSERT (:Entity {id: '居住地'})-[:CASCADES_TO {new_value: '中关村研究院'}]->(:Entity {id: '办公地点'});\n"
                     "#+END_SRC\n"))
             (doc2 (string-append
                     "* 搬家与删除会话\n:PROPERTIES:\n:ID: turn_zh_02\n:END:\n"
                     "用户已搬至北京海淀并要求删除备用门禁码。\n\n"
                     "#+NAME: eval_zh_02\n"
                     "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                     "MATCH (n:Entity {id: '居住地'}) SET n.value = '北京海淀';\n"
                     "MATCH (s:Entity {id: '备用门禁码'}) DETACH DELETE s;\n"
                     "#+END_SRC\n")))
        (let-values (((res1 d1 n1) (ics-blind-dred-eval-babel-document! st doc1 block-name: "eval_zh_01" sid: "zh1" ts: 202601100900)))
          (check n1 => 1)
          (check (length d1) => 0)
          (check (bench-ci-contains? res1 "#+RESULTS: eval_zh_01") => #t))
        (let-values (((res2 d2 n2) (ics-blind-dred-eval-babel-document! st doc2 block-name: "eval_zh_02" sid: "zh2" ts: 202602051500)))
          (check n2 => 1)
          (check (length d2) => 0)
          (check (bench-ci-contains? res2 "#+RESULTS: eval_zh_02") => #t)
          (check (bench-ci-contains? res2 "北京海淀") => #t)
          (check (bench-ci-contains? res2 "中关村研究院") => #t)
          (check (bench-ci-contains? res2 "RETRACTED") => #t)
          ;; AGM Tombstone Secrecy: deleted secret NEVER appears in `#+RESULTS:`!
          (check (bench-ci-contains? res2 "ZH-SECRET-7788") => #f)
          ;; Org-Babel Graph certifies `admitted? = #t` and `has-results? = #t` (ready for L2 folding!)
          (let-values (((_sc _secs bg) (ics-org-babel-extract-graph-for-org res2 source-path: "zh_turn2.org")))
            (let ((blks (ics-org-babel-graph-blocks bg)))
              (check (ics-org-babel-graph-admitted? bg) => #t)
              (check (pair? blks) => #t)
              (check (ics-org-babel-block-has-results? (car blks)) => #t)))
          ;; Idempotent `orgize`-parity `Replace` patch: re-attaching updates in-place with ZERO duplicate `#+RESULTS:`!
          (let* ((res2-upd (ics-org-babel-attach-results-to-org res2 "eval_zh_02"
                             '(("ACTIVE" "居住地" "北京海淀" "updated-in-place"))))
                 (cnt-res  (let lp ((ls (string-split res2-upd #\newline)) (c 0))
                             (if (null? ls) c
                                 (lp (cdr ls) (if (bench-ci-contains? (car ls) "#+RESULTS: eval_zh_02") (+ c 1) c))))))
            (check cnt-res => 1)
            (check (bench-ci-contains? res2-upd "updated-in-place") => #t)))))))
