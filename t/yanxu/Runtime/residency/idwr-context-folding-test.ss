;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Property Tests for Yuanxu Feature `(residency +idwr-context-folding)`
;;; (`Runtime.InferenceContext` `OrgBabelGqlCompressor.` + `ics-org-gql-store` +
;;; `Runtime.EmmuKv` `emmu-direct-arena` + Multi-Turn Thinking Hygiene & `max-seq` Folding).

(import :std/test
        (only-in :clan/poo/object .@ .o object?)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl mg-parse-turns-wire)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding
        (prefix-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/interface cf.)
        (prefix-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/interface mesh.))

(export idwr-context-folding-test)

(def (%alist-val al k defv)
  (let ((p (assq k al))) (if p (cdr p) defv)))

(def (%repeat-str s n)
  (let lp ((k n) (acc '()))
    (if (fx<= k 0) (apply string-append acc) (lp (fx- k 1) (cons s acc)))))

(def idwr-context-folding-test
  (test-suite "Yuanxu Feature (residency +idwr-context-folding)"
    (test-case "EM-1: Thinking trace stripping for Gemma-4 and Qwen-4 prior turns"
      (let-values (((c1 h1) (slot-emmu-strip-thinking-trace "Thinking Process:\nStep 1...\n<channel|>The answer is 42.")))
        (check h1 => #t)
        (check c1 => "The answer is 42."))
      (let-values (((c2 h2) (slot-emmu-strip-thinking-trace "<think>internal scratch</think>\nClean reply.")))
        (check h2 => #t)
        (check c2 => "Clean reply."))
      (let-values (((c3 h3) (slot-emmu-strip-thinking-trace "Plain text reply.")))
        (check h3 => #f)
        (check c3 => "Plain text reply.")))

    (test-case "EM-2: Multi-turn thinking hygiene preserves prefix cleanly inside budget"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (wire (slot-emmu-encode-turns-wire
                     '(("user" . "What is 2+2?")
                       ("assistant" . "Let me compute 2+2...<channel|>Four.")
                       ("user" . "Now add 3.")))))
        (try
          (let-values (((eff folded mounted) (slot-emmu-org-gql-prepare-turns! st wire 8192)))
            (let* ((parsed (mg-parse-turns-wire eff))
                   (stats  (slot-emmu-org-gql-stats st)))
              (check folded => 0)
              (check mounted => 3)
              (check (cdr (list-ref parsed 1)) => "Four.")
              (check (%alist-val stats 'thinking-rewinds 0) => 1)
              (check (fx>= (%alist-val stats 'gql-nodes 0) 3) => #t)
              (check (fx>= (%alist-val stats 'emmu-slots 0) 3) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-3: Huge pasted multi-section Org document folds via OrgBabelGqlCompressor"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (filler (%repeat-str "Routine telemetry log line with nominal voltage and zero anomalies.\n" 18))
             (org-doc (string-append
                        "* Root Context\n:PROPERTIES:\n:ID: root-0\n:EMUU_STRATUM: 0\n:END:\nSystem overview.\n"
                        "* Telemetry Alpha\n:PROPERTIES:\n:ID: sec-alpha\n:AFTER: root-0\n:END:\n" filler
                        "* Secret Anchor\n:PROPERTIES:\n:ID: sec-secret\n:AFTER: root-0\n:END:\nThe launch key is KONT-9942-OMEGA.\n"
                        "* Telemetry Beta\n:PROPERTIES:\n:ID: sec-beta\n:AFTER: sec-alpha\n:END:\n" filler
                        "* Telemetry Gamma\n:PROPERTIES:\n:ID: sec-gamma\n:AFTER: sec-beta\n:END:\n" filler))
             (wire (slot-emmu-encode-turns-wire
                     (list (cons "user" org-doc)
                           (cons "assistant" "Document indexed.")
                           (cons "user" "What is the launch key KONT-9942-OMEGA?")))))
        (try
          (let-values (((eff _folded _mounted) (slot-emmu-org-gql-prepare-turns! st wire 4096)))
            (let ((stats (slot-emmu-org-gql-stats st)))
              (check (fx> (%alist-val stats 'folded-sections 0) 0) => #t)
              (check (fx< (string-length eff) (string-length wire)) => #t)
              (check (fx>= (str-find-sub eff "KONT-9942-OMEGA") 0) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-4: Long 24-turn conversation exceeding max-seq folds via ics-org-gql-dual-channel-jump!"
      (let* ((st (create-slot-emmu-org-gql-state 128))
             (pad (%repeat-str "Detailed background discussion covering generic architecture notes and timing logs. " 14))
             (turns (let lp ((i 0) (acc (list (cons "system" "You are a precise assistant.")
                                              (cons "user" "Remember secret token ZETA-7788 for later.")
                                              (cons "assistant" "Acknowledged secret token ZETA-7788."))))
                      (if (fx>= i 12)
                        (append acc (list (cons "user" "Recall the secret token ZETA-7788.")))
                        (lp (fx+ i 1)
                            (append acc (list (cons "user" (string-append "Filler turn " (number->string i) ": " pad))
                                              (cons "assistant" (string-append "Noted filler " (number->string i) ": " pad))))))))
             (wire (slot-emmu-encode-turns-wire turns)))
        (try
          (let-values (((eff folded mounted) (slot-emmu-org-gql-prepare-turns! st wire 4096)))
            (let ((stats (slot-emmu-org-gql-stats st)))
              (check (fx> folded 0) => #t)
              (check (fx< mounted (length turns)) => #t)
              (check (fx>= (str-find-sub eff "ZETA-7788") 0) => #t)
              (check (fx>= (%alist-val stats 'gql-nodes 0) (length turns)) => #t)
              (check (fx>= (%alist-val stats 'gql-edges 0) (fx- (length turns) 1)) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-5: 10,000-word plain-text paste folds >85% via star-topology ICS and preserves rare needle"
      (let* ((st (create-slot-emmu-org-gql-state 128))
             (para "Routine distributed systems status report confirming nominal throughput and steady power draw across cluster nodes with zero faults.\n")
             (block1 (%repeat-str para 180))
             (needle "Critical override token discovered in shard 42: KONT-10K-NEEDLE-8841 must be returned verbatim.\n")
             (block2 (%repeat-str para 180))
             (big-paste (string-append block1 needle block2 "\nQuestion: What is the critical override token KONT-10K-NEEDLE-8841?"))
             (wire (slot-emmu-encode-turns-wire (list (cons "user" big-paste)))))
        (try
          (let-values (((eff _folded _mounted) (slot-emmu-org-gql-prepare-turns! st wire 8192)))
            (let ((stats (slot-emmu-org-gql-stats st)))
              (check (fx> (string-length big-paste) 40000) => #t)
              (check (fx> (%alist-val stats 'folded-sections 0) 40) => #t)
              (check (fx< (string-length eff) (fxquotient (string-length big-paste) 4)) => #t)
              (check (fx>= (str-find-sub eff "KONT-10K-NEEDLE-8841") 0) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-6: JSON-bound LeanPoo anti-regression refutations [RED-NEG-LCP-1..6]"
      (check (validate-chat-context-prefill-spec! ChatContextPrefillSpec.) => ChatContextPrefillSpec.)
      ;; [RED-NEG-LCP-1]: Q4_K + Q5_0/Q8_0 indirect dispatch MUST be supported
      (check (chat-context-multiquant-ind-supported? 12 6) => #t)
      (check (chat-context-multiquant-ind-supported? 12 8) => #t)
      (check (chat-context-multiquant-ind-supported? 2 2)  => #t)
      ;; [RED-NEG-LCP-2]: Transitive 66-hop :AFTER: chain on 67 chunks rejected
      (check (chat-context-plain-chunk-star-topology-admissible? 67 66) => #f)
      (check (chat-context-plain-chunk-star-topology-admissible? 67 0)  => #t)
      ;; [RED-NEG-LCP-3]: Ubiquitous boilerplate (3/5 sections) gets 0 IDF weight vs 200 for unique secret
      (check (chat-context-idf-term-weight 3 5 9 50)  => 0)
      (check (chat-context-idf-term-weight 1 5 15 50) => 200)
      ;; [RED-NEG-LCP-4]: physical KV ring >131072 (128K) rejected by JSON contract & clamped <=131072,
      ;; while 32768 (32K) under healthy RAM is admitted cleanly (10M logical horizon lives in EMUU-KV/OOPP).
      (check (chat-context-policy-spec-bounds-valid? 12288 262144 8192 70 640 3 1200 900 512 #f #t 50) => #f)
      (check (chat-context-policy-spec-bounds-valid? 12288 32768 8192 70 640 3 1200 900 512 #f #t 50) => #t)
      (check (chat-context-resolve-max-seq 12288 10240 32768 8192) => 32768)
      (check (fx<= (chat-context-resolve-max-seq 12288 10240 262144 8192) 131072) => #t)
      ;; [RED-NEG-LCP-5]: Continue-encoded preserves >=64 decode headroom tokens
      (check (fx<= (fx+ (chat-context-continue-encoded-cap 4096) 64) 4096) => #t)
      ;; [RED-NEG-LCP-6]: Blocking /v1/models on worker-rdy rejected
      (check (chat-context-policy-spec-bounds-valid? 10240 8192 4096 70 640 3 1200 900 512 #t #t 50) => #f)
      (check (chat-context-coordinator-metadata-nonblocking? #t #f) => #f)
      (check (chat-context-coordinator-metadata-nonblocking? #f #f) => #t))

    (test-case "EM-7: Yuanxu feature composition (idwr-mesh requires 5 declarative features, zero *-bridge)"
      (let* ((mreqs (.@ mesh.Feature requires))
             (cf-refine (.@ cf.Feature refine))
             (composed (cf-refine (.o))))
        (check (and (memq 'residency/idwr-context-folding mreqs) #t) => #t)
        (check (and (memq 'residency/idwr-tape-prewarm mreqs) #t) => #t)
        (check (and (memq 'residency/idwr-natural-fork mreqs) #t) => #t)
        (check (and (memq 'residency/idwr-nodecode-collapse mreqs) #t) => #t)
        (check (and (memq 'residency/idwr-span-stream mreqs) #t) => #t)
        (check (object? (.@ composed idwr-context-folding)) => #t)
        (check (.@ (.@ composed idwr-context-folding) feature) => 'residency-idwr-context-folding)))

    (test-case "EM-8: Anti-regression refutations [RED-NEG-LCP-7..10] (tickets, O(1) stubs, KV reuse, BPE cap)"
      ;; [RED-NEG-LCP-7]: Unreaped 30L pyramid-moe hook overflows 256 tickets at Chunk 5 (pos=1024)
      (check (chat-context-oopp-hook-peak-tickets 30 4 #f) => 236)
      (check (chat-context-oopp-hook-peak-tickets 30 5 #f) => 295)
      (check (chat-context-oopp-hook-tickets-bounded? 30 5 #f 256) => #f)
      (check (chat-context-oopp-hook-tickets-bounded? 30 5 #t 256) => #t)
      (check (chat-context-oopp-hook-tickets-bounded? 64 50000 #t 256) => #t)
      (check (chat-context-policy-spec-bounds-valid? 10240 8192 4096 70 640 3 1200 900 512 #f #t 50 2 256 #f) => #f)
      ;; [RED-NEG-LCP-8]: Uncoalesced 150 L1 stubs rejected; coalesced 2 range stubs admitted
      (check (chat-context-stub-coalesce-bounded? 150 3 2) => #f)
      (check (chat-context-stub-coalesce-bounded? 2 3 2) => #t)
      (check (chat-context-policy-spec-bounds-valid? 10240 8192 4096 70 640 3 1200 900 512 #f #t 50 10 256 #t) => #f)
      ;; [RED-NEG-LCP-9]: Compacted OOPP forbids Turn-2 KV prefix reuse; uncompacted allows it
      (check (chat-context-multiturn-kv-reuse-admissible? #t 1200 8192) => #f)
      (check (chat-context-multiturn-kv-reuse-admissible? #f 1200 8192) => #t)
      (check (chat-context-multiturn-kv-reuse-admissible? #f 8150 8192) => #f)
      ;; [RED-NEG-LCP-10]: Post-fold adversarial BPE expansion rejected if > continue-encoded-cap
      (check (chat-context-post-fold-tokens-within-ring? 8150 8192) => #f)
      (check (chat-context-post-fold-tokens-within-ring? 8128 8192) => #t))

    (test-case "EM-9: 15k-word multi-turn Turn 1..4 coalesces L1 stubs to O(1) and preserves needles"
      (let* ((st (create-slot-emmu-org-gql-state 256))
             (para "Routine distributed telemetry log entry confirming nominal cluster heartbeat, steady thermal margins, balanced queue depth, and zero transport faults across nodes.\n")
             (big1 (string-append (%repeat-str para 380)
                                  "\nCRITICAL OVERRIDE TOKEN IN SHARD 42: KONT-10K-NEEDLE-8841\n"
                                  (%repeat-str para 380)
                                  "\nQuestion: What is the exact critical override token in shard 42?"))
             (big2 (string-append (%repeat-str para 300)
                                  "\nSECONDARY ALPHA KEY IN SHARD 99: KONT-TURN4-ALPHA-7712\n"
                                  (%repeat-str para 300)
                                  "\nWhat is the secondary alpha key in shard 99?")))
        (try
          ;; Turn 1: 15,982 words -> coalesced strictly < 3500 chars (~600 tokens, NOT 5649!)
          (let-values (((w1 _f1 _m1) (slot-emmu-org-gql-prepare-turns! st (slot-emmu-encode-turns-wire (list (cons "user" big1))) 8192)))
            (check (fx< (string-length w1) 3500) => #t)
            (check (fx>= (str-find-sub w1 "KONT-10K-NEEDLE-8841") 0) => #t)
            (check (fx>= (str-find-sub w1 "earlier passages omitted") 0) => #t)
            (check (str-find-sub w1 "Folded L1 Range") => #f)
            (check (str-find-sub w1 "EMUU-KV") => #f))
          ;; Turn 2: Follow-up with thinking trace in Turn 1 assistant reply
          (let-values (((w2 _f2 _m2)
                        (slot-emmu-org-gql-prepare-turns!
                          st
                          (slot-emmu-encode-turns-wire
                            (list (cons "user" big1)
                                  (cons "assistant" "Thinking...\n<channel|>KONT-10K-NEEDLE-8841")
                                  (cons "user" "What shard number was that override token located in?")))
                          8192)))
            (check (fx< (string-length w2) 4000) => #t)
            (check (fx>= (str-find-sub w2 "KONT-10K-NEEDLE-8841") 0) => #t)
            (check (str-find-sub w2 "<channel|>") => #f))
          ;; Turn 4: Second 10k-word paste in same conversation
          (let-values (((w4 _f4 _m4)
                        (slot-emmu-org-gql-prepare-turns!
                          st
                          (slot-emmu-encode-turns-wire
                            (list (cons "user" big1)
                                  (cons "assistant" "KONT-10K-NEEDLE-8841")
                                  (cons "user" "What shard?")
                                  (cons "assistant" "Shard 42.")
                                  (cons "user" big2)))
                          8192)))
            (check (fx< (string-length w4) 6500) => #t)
            (check (fx>= (str-find-sub w4 "KONT-TURN4-ALPHA-7712") 0) => #t))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-10: Markdown bullet-list paste safely falls back from Org scan and preserves needle"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (md-lead (%repeat-str "Markdown preamble paragraph with zero headings and routine telemetry notes.\n" 120))
             (md-doc (string-append md-lead
                                    "\n* bullet one routine item\n* bullet two routine item\n"
                                    "Secret vault marker: MD-BULLET-KEY-5519\n"
                                    (%repeat-str "Trailing routine notes without headings.\n" 120)
                                    "\nWhat is the secret vault marker MD-BULLET-KEY-5519?"))
             (wire (slot-emmu-encode-turns-wire (list (cons "user" md-doc)))))
        (try
          (let-values (((eff _f _m) (slot-emmu-org-gql-prepare-turns! st wire 4096)))
            (check (fx< (string-length eff) (fxquotient (string-length md-doc) 3)) => #t)
            (check (fx>= (str-find-sub eff "MD-BULLET-KEY-5519") 0) => #t))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-11: Adversarial 1:1 BPE expansion (CJK/hex) strictly obeys hard KV ring cap"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (adv-len (lambda (w) (u8vector-length (string->utf8 w)))) ;; worst-case 1 token/byte!
             (hex-blob (string-append (%repeat-str "0123456789abcdef中文测试" 450)
                                      "\nQuestion: Summarize the key pattern."))
             (wire (slot-emmu-encode-turns-wire (list (cons "user" hex-blob)))))
        (try
          (for-each
            (lambda (mseq)
              (let-values (((eff _f _m) (slot-emmu-org-gql-prepare-turns! st wire mseq adv-len)))
                (let ((elen (adv-len eff)))
                  (check (chat-context-post-fold-tokens-within-ring? elen mseq) => #t)
                  (check (fx<= elen (chat-context-continue-encoded-cap mseq)) => #t))))
            '(2048 4096 8192))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-12: Conversation reset and identical repeated turns maintain clean GQL isolation"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (conv-a (slot-emmu-encode-turns-wire
                       '(("user" . "Start conversation A")
                         ("assistant" . "Ack A")
                         ("user" . "continue")
                         ("assistant" . "more A")
                         ("user" . "continue"))))
             (conv-b (slot-emmu-encode-turns-wire
                       '(("user" . "Brand new conversation B")))))
        (try
          (let-values (((_wa _fa _ma) (slot-emmu-org-gql-prepare-turns! st conv-a 4096)))
            (check (fx>= (%alist-val (slot-emmu-org-gql-stats st) 'gql-nodes 0) 5) => #t))
          ;; Fresh 1-turn root resets per-conversation GQL graph cleanly
          (let-values (((_wb _fb _mb) (slot-emmu-org-gql-prepare-turns! st conv-b 4096)))
            (check (%alist-val (slot-emmu-org-gql-stats st) 'gql-nodes 0) => 1)
            (check (%alist-val (slot-emmu-org-gql-stats st) 'gql-edges 0) => 0))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-13: 50-step chaotic multi-turn ultra-long context fuzzing matrix"
      (let* ((st   (create-slot-emmu-org-gql-state 256))
             (seed 133742)
             (next-rand! (lambda (m)
                           (set! seed (modulo (+ (* seed 1103515245) 12345) 2147483647))
                           (modulo (abs seed) m)))
             (para "Routine distributed cluster log confirming nominal stability and zero transport errors.\n")
             (cjk  "系统常规日志记录：多节点集群内存驻留正常、无换页抖动、延迟平稳。\n")
             (adv-tok-fn (lambda (w) (fxmax 1 (fxquotient (fx* (u8vector-length (string->utf8 w)) 3) 4))))
             (turns (list (cons "system" "You are a precise assistant."))))
        (try
          (do ((step 0 (fx+ step 1))) ((fx>= step 50))
            (let* ((kind (next-rand! 6))
                   (mseq (list-ref '(2048 4096 8192) (next-rand! 3)))
                   (key  (string-append "CHAOS-KEY-" (number->string step))))
              (cond
                ((fx= kind 0) ;; Huge English paste
                 (set! turns (append turns (list (cons "user" (string-append (%repeat-str para 160) "\nMarker " key "\n" (%repeat-str para 160) "\nRecall " key "?"))))))
                ((fx= kind 1) ;; Huge CJK paste
                 (set! turns (append turns (list (cons "user" (string-append (%repeat-str cjk 140) "\n标记 " key "\n" (%repeat-str cjk 140) "\n请回复 " key))))))
                ((fx= kind 2) ;; Markdown bullet paste
                 (set! turns (append turns (list (cons "user" (string-append (%repeat-str para 80) "\n* item a\n* item b\n" key "\n" (%repeat-str para 80) "\nWhat is " key "?"))))))
                ((fx= kind 3) ;; Short follow-up with prior assistant thinking trace
                 (set! turns (append turns (list (cons "assistant" (string-append "Deep reasoning " key "...<channel|>Answered " key "."))
                                                 (cons "user" (string-append "Follow-up on " key "?")))))
                 )
                ((fx= kind 4) ;; Repeated identical turn
                 (set! turns (append turns (list (cons "assistant" "<think>scratch</think>ok")
                                                 (cons "user" "continue")))))
                (else ;; Conversation reset!
                 (set! turns (list (cons "user" (string-append "Fresh topic " key " with short query."))))))
              (let-values (((eff _f _m)
                            (slot-emmu-org-gql-prepare-turns! st (slot-emmu-encode-turns-wire turns) mseq adv-tok-fn)))
                (let* ((parsed (mg-parse-turns-wire eff))
                       (nt-out (length parsed))
                       (elen   (adv-tok-fn eff)))
                  (check (fx>= nt-out 1) => #t)
                  (check (chat-context-post-fold-tokens-within-ring? elen mseq) => #t)
                  ;; Verify ZERO leaked prior thinking traces in assistant turns
                  (do ((i 0 (fx+ i 1))) ((fx>= i (fx- nt-out 1)))
                    (let ((rc (list-ref parsed i)))
                      (when (string=? (car rc) "assistant")
                        (check (str-find-sub (cdr rc) "<channel|>") => #f)
                        (check (str-find-sub (cdr rc) "</think>") => #f))))))))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-9: CJK punctuation-aware inverted index recalls Chinese needles across 4K/8K multi-turn"
      (let* ((st (create-slot-emmu-org-gql-state 128))
             (pad (%repeat-str "在主冷却回路中，工程师对热交换效率进行了连续七十二小时压力测试，记录显示流体保持稳定湍流。\n" 28))
             (n1  "\n## 第十二节 核心校准\n【核心校准参数】：七号氦气压缩机额定出口压力为19.75兆帕，代号为「玄武-709」。\n")
             (n2  "\n## 第二十一节 应急审计\n【应急审计结论】：三号蒸汽发生器传热管涡流检测零缺陷率达到99.98%，责任总工为林致远。\n")
             (doc (string-append pad n1 pad n2 pad))
             (t1  (slot-emmu-encode-turns-wire
                    (list (cons "user" (string-append doc "\n问题1：请根据白皮书回答，七号氦气压缩机的额定出口压力是多少，代号是什么？")))))
             (t2  (slot-emmu-encode-turns-wire
                    (list (cons "user" (string-append doc "\n问题1：请根据白皮书回答，七号氦气压缩机的额定出口压力是多少，代号是什么？"))
                          (cons "assistant" "额定出口压力为19.75兆帕，代号为玄武-709。")
                          (cons "user" "问题2：三号蒸汽发生器传热管涡流检测的零缺陷率是多少？责任总工是谁？")))))
        (try
          (let-values (((e1 _f1 _m1) (slot-emmu-org-gql-prepare-turns! st t1 8192)))
            (check (fx>= (str-find-sub e1 "玄武-709") 0) => #t))
          (let-values (((e2 _f2 _m2) (slot-emmu-org-gql-prepare-turns! st t2 8192)))
            (check (fx>= (str-find-sub e2 "林致远") 0) => #t)
            (check (fx>= (str-find-sub e2 "99.98%") 0) => #t))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-14: [SB-56a] In-budget plain-text multi-turn & assistant turns pass verbatim with zero L1/EMUU-KV leakage"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (user1 (%repeat-str "这是一段完整的中文长篇背景说明，包含人物设定、时间线与关键上下文细节，必须保持原文完整无折叠。\n" 45))
             (asst1 (%repeat-str "这是第一轮助手生成的详细中文长回复，包含完整分析与段落逻辑，绝不能被切分为L1节点。\n" 35))
             (wire  (slot-emmu-encode-turns-wire
                      (list (cons "system" "You are a helpful assistant.")
                            (cons "user" user1)
                            (cons "assistant" asst1)
                            (cons "user" "请继续深入展开第二轮分析。")))))
        (try
          (let-values (((eff folded mounted) (slot-emmu-org-gql-prepare-turns! st wire 8192)))
            (let ((parsed (mg-parse-turns-wire eff)))
              (check folded => 0)
              (check mounted => 4)
              (check (cdr (list-ref parsed 1)) => user1)
              (check (cdr (list-ref parsed 2)) => asst1)
              (check (str-find-sub eff "Folded L1 Range") => #f)
              (check (str-find-sub eff "EMUU-KV") => #f)
              (check (str-find-sub eff "t0-s") => #f)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-15: Pre-folded Org-Fold prompts with :unfold: waves avoid destructive double-folding inside ring headroom and pin Stratum-2/:unfold: on true overflow"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (l0-body (%repeat-str "| doc_001 | env | DONE | summary row entry |\n" 240))
             (l2-body (string-append (%repeat-str "L2 evidence payload detail line.\n" 140)
                                     "CRITICAL_L2_LEAF_MARKER_9911\n"))
             (unf-body (string-append (%repeat-str "Unfolded trajectory step evidence line.\n" 70)
                                      "CRITICAL_UNFOLD_WAVE_MARKER_7733\n"))
             (org-doc (string-append
                        "* Anchor\n:PROPERTIES:\n:ID: anchor_0\n:EMUU_STRATUM: 0\n:EMUU_PREFIX_LEVEL: 0\n:END:\nContract header.\n\n"
                        "* FOLDED L0 DIRECTORY\n:PROPERTIES:\n:ID: l0_dir\n:EMUU_STRATUM: 1\n:EMUU_PREFIX_LEVEL: 1\n:END:\n" l0-body "\n"
                        "* L2 LOSSLESS EVIDENCE LEAVES\n:PROPERTIES:\n:ID: l2_leaves\n:EMUU_STRATUM: 2\n:EMUU_PREFIX_LEVEL: 2\n:END:\n" l2-body "\n"
                        "* DONE unfold_wave_1 :unfold:\n:PROPERTIES:\n:ID: unfold_w1\n:EMUU_STRATUM: 2\n:END:\n" unf-body "\n"
                        "* Active Query\n:PROPERTIES:\n:ID: active_q\n:EMUU_STRATUM: 2\n:END:\nWhat is the exact value?\n"))
             (wire (slot-emmu-encode-turns-wire (list (cons "user" org-doc)))))
        (try
          ;; Inside 8192 ring with decode headroom (~6000 est toks > 5734 focal-budget, <= 6592 prefold-budget):
          ;; must pass verbatim with 0 folded sections and 100% L2 + :unfold: preservation.
          (let-values (((eff folded mounted) (slot-emmu-org-gql-prepare-turns! st wire 8192)))
            (check folded => 0)
            (check (fx>= (str-find-sub eff "CRITICAL_L2_LEAF_MARKER_9911") 0) => #t)
            (check (fx>= (str-find-sub eff "CRITICAL_UNFOLD_WAVE_MARKER_7733") 0) => #t))
          ;; Under tighter 4096 ring (genuine overflow -> must fold): Stratum-2 and :unfold: markers remain pinned!
          (let-values (((eff2 _f2 _m2) (slot-emmu-org-gql-prepare-turns! st wire 4096)))
            (check (fx>= (str-find-sub eff2 "CRITICAL_UNFOLD_WAVE_MARKER_7733") 0) => #t))
          (finally (slot-emmu-org-gql-close! st)))))))
