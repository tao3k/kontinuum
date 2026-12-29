;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage II Live Server Dataplane PBT (`prefill-and-thinking-throughput-serving-pbt-test.ss`):
;;;   S2T-1: Gemma-4-26B (`gemma4`) chat & thinking dialect registry, `<|channel>thought\n...<channel|>`
;;;          natural & budget-forced closure, BPE-split close detection via O(1) rolling tail,
;;;          and exact close-ID encoding (`<channel|>\n` on Gemma-4 vs `</think>\n` on Qwen3.5).
;;;   S2T-2: Zero-wave greedy top-2 margin entropy (`lp-entry = #f`, `greedy-ent-mbits >= 0`) drives
;;;          default auto-convergence stagnation collapse on runaway CoT while explicit `exact-lossless`
;;;          remains an impenetrable 0-ULP firewall.
;;;   S2T-3: Speculative Thinking Channel Firewall: `select-wave-plan!` NEVER stages body DFA drafts
;;;          while `r.in-thinking? == #t` (preventing 100% body-DFA spec poisoning during `<think>`),
;;;          and enables DFA jump-forward cleanly once `in-thinking?` closes.

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/inference-engine/engine-runtime
                 c-kont-tok-load c-kont-tok-vocab-size)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects encode-to-vector)
        :tao3k/kontinuum/server/wire/spec-prefix-admission
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector)

(export prefill-and-thinking-throughput-serving-pbt-test)

(def (%make-test-server name m tok eng akv bpb tpb)
  (let ((rad (radix-create akv 32)))
    (make-server-state
      name m tok (vector) akv eng #f #f rad
      16 256 64 bpb tpb 32
      (make-hash-table) (make-hash-table)
      (create-fact-store) (create-graph-kv-store) #f
      (make-completion-fifo-gate 's2t-q) #f '()
      (make-atomic-fxbox 0) (make-atomic-fxbox 1)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      "audit" "pure-scheme" #t 1
      '() '() (make-atomic-fxbox 0) #f -1 #f
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def prefill-and-thinking-throughput-serving-pbt-test
  (test-suite "prefill-and-thinking-throughput-serving-pbt-test"

    (test-case "S2T-1: Gemma-4-26B dialect & thinking channel closes cleanly on <channel|> and forces <channel|>\n"
      (let* ((d-g4   (resolve-chat-dialect "gemma-4-26b-a4b"))
             (d-q35  (resolve-chat-dialect "qwen35"))
             (tc-g4  (resolve-thinking-channel-spec "gemma-4-26b-a4b"))
             (tc-q35 (resolve-thinking-channel-spec "qwen35"))
             (p-g4   (format-chat-prompt (list (hash ("role" "user") ("content" "hi"))) #f "gemma-4-26b-a4b")))
        (check (chat-dialect-name d-g4) => "gemma4")
        (check (chat-dialect-name d-q35) => "qwen35")
        (check (thinking-channel-spec-open-prefix tc-g4) => "<|channel>thought\n")
        (check (thinking-channel-spec-close-tag tc-g4) => "<channel|>")
        (check (thinking-channel-spec-close-force tc-g4) => "<channel|>\n")
        (check (thinking-channel-spec-close-tag tc-q35) => "</think>")
        (check (string-contains? p-g4 "<start_of_turn>user\nhi<end_of_turn>\n") => #t)
        (check (string-suffix? p-g4 "<|channel>thought\n<channel|>") => #t))
      ;; Live `req-thinking-channel-on-token!` on Gemma-4 arch model with BPE-split `<channel|>`
      (let* ((tok   (tok-create-synthetic-bpe))
             (vsz   (tok-vocab-size tok))
             (m     (model-create-gqa-moe 2 64 4 2 1 4 2 32 16 vsz 8 3003))
             (_arch (model-set-prop! m 'arch-name "gemma4"))
             (bpb   (model-kv-block-bytes m))
             (arena (emmu-arena-create 16 bpb))
             (eng   (engine-create "cpu" m arena 16 128))
             (st    (%make-test-server "gemma4-26b" m tok eng arena bpb 8))
             (rid   "s2t-gemma4-nat")
             (exp-c (encode-to-vector tok "<channel|>\n")))
        (let-values (((r _plen)
                      (build-gen-req st rid "hello " 32 #f #f #f #f #f #f #f "1:0:1:8"
                                     0 1 0 #f #f #f #f '() #f 0 #f #f
                                     enable-thinking?: #t thinking-budget: 32)))
          (using (req r :- gen-req)
            ;; Close IDs MUST target Gemma-4 `<channel|>\n`, NOT Qwen `</think>\n`!
            (check req.think-close-ids => exp-c)
            (check req.in-thinking? => #t)
            (attach-req-thinking-governance! rid (resolve-req-thinking-governance (hash) #t 32) #f)
            ;; Stream thought tokens + multi-token `<channel|>` piece by piece!
            (let ((stream-ids (encode-to-vector tok "step one done<channel|>")))
              (let lp ((i 0))
                (when (fx< i (vector-length stream-ids))
                  (req-thinking-channel-on-token! st req (vector-ref stream-ids i) #f 600)
                  (lp (fx+ i 1)))))
            (check req.in-thinking? => #f)
            (let ((rcpt (req-thinking-governance-receipt-alist rid)))
              (check (cdr (assq 'thinking-convergence-reason rcpt)) => "natural-close"))
            (detach-req-thinking-governance! rid #f)))
        (engine-destroy! eng)))

    (test-case "S2T-2: Zero-wave greedy entropy collapses default runaway CoT while exact-lossless firewall blocks"
      (let* ((tok   (tok-create-synthetic-bpe))
             (vsz   (tok-vocab-size tok))
             (m     (model-create-gqa-moe 2 64 4 2 1 4 2 32 16 vsz 8 3004))
             (_arch (model-set-prop! m 'arch-name "qwen35"))
             (bpb   (model-kv-block-bytes m))
             (arena (emmu-arena-create 16 bpb))
             (eng   (engine-create "cpu" m arena 16 128))
             (st    (%make-test-server "qwen35-35b" m tok eng arena bpb 8))
             (rid-d "s2t-default-auto")
             (rid-l "s2t-explicit-lossless")
             (loop-toks (encode-to-vector tok "Wait, let me recheck again. ")))
        (let-values (((r-def _p1)
                      (build-gen-req st rid-d "Check." 128 #f #f #f #f #f #f #f "1:0:1:8"
                                     0 1 0 #f #f #f #f '() #f 0 #f #f
                                     enable-thinking?: #t thinking-budget: 256))
                     ((r-los _p2)
                      (build-gen-req st rid-l "Check." 128 #f #f #f #f #f #f #f "1:0:1:8"
                                     0 1 0 #f #f #f #f '() #f 0 #f #f
                                     enable-thinking?: #t thinking-budget: 256)))
          ;; Default request (NO proprietary thinking_mode field!) vs explicit exact-lossless
          (attach-req-thinking-governance!
            rid-d (resolve-req-thinking-governance (hash) #t 256) #f)
          (attach-req-thinking-governance!
            rid-l (resolve-req-thinking-governance (hash ("thinking_mode" "exact-lossless")) #t 256) #f)
          ;; Feed 80 greedy (`lp-entry = #f`) low-entropy (`greedy-ent-mbits = 12`) repetitive tokens
          (let ((llen (vector-length loop-toks)))
            (let lp ((k 0))
              (when (fx< k 80)
                (let ((tid (vector-ref loop-toks (fxmodulo k llen))))
                  (req-thinking-channel-on-token! st r-def tid #f 12)
                  (req-thinking-channel-on-token! st r-los tid #f 12))
                (lp (fx+ k 1)))))
          ;; Default auto-guard MUST trigger early closure; explicit exact-lossless MUST NOT!
          (check (req-thinking-governance-should-force-now? rid-d) => #t)
          (check (req-thinking-governance-should-force-now? rid-l) => #f)
          ;; Step bitset on default auto-guard forces `</think>\n`, while lossless stays unforced!
          (let ((bs-def (req-thinking-channel-step-bitset! st r-def #f))
                (bs-los (req-thinking-channel-step-bitset! st r-los #f)))
            (check (and bs-def #t) => #t)
            (check bs-los => #f))
          (detach-req-thinking-governance! rid-d #f)
          (detach-req-thinking-governance! rid-l #f))
        (engine-destroy! eng)))

    (test-case "S2T-3: Speculative Thinking Channel Firewall prevents body-DFA draft poisoning during <think>"
      (let* ((tok-path (string-append "/tmp/kont-s2t3-tok-"
                                      (number->string (inexact->exact (floor (* (##current-time-point) 1000.0))))
                                      ".json"))
             (_ (call-with-output-file tok-path
                  (lambda (op)
                    (display
                      (string-append
                        "{\"version\":\"1.0\",\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
                        "\"model\":{\"type\":\"BPE\",\"vocab\":{"
                        "\"<|im_end|>\":0,\"{\":1,\"}\":2,\"a\":3,\"b\":4,\"k\":5,\"o\":6,\":\":7,\"x\":8,\"y\":9"
                        "},\"merges\":[]}}")
                      op))))
             (tok   (c-kont-tok-load tok-path))
             (_rm   (when (file-exists? tok-path) (delete-file tok-path)))
             (vsz   (c-kont-tok-vocab-size tok))
             (m     (model-create-gqa-moe 2 64 4 2 1 4 2 32 16 vsz 8 3005))
             (_arch (model-set-prop! m 'arch-name "qwen35"))
             (bpb   (model-kv-block-bytes m))
             (arena (emmu-arena-create 16 bpb))
             (eng   (engine-create "cpu" m arena 16 128))
             (st    (%make-test-server "qwen35-spec" m tok eng arena bpb 8))
             (cdfa  (let ((d (emmu-dfa-create 9 0)))
                      (byte-dfa-set-trans! d 0 (char->integer #\{) 1)
                      (byte-dfa-set-trans! d 1 (char->integer #\o) 2)
                      (byte-dfa-set-trans! d 2 (char->integer #\k) 3)
                      (byte-dfa-set-trans! d 3 (char->integer #\:) 4)
                      (byte-dfa-set-trans! d 4 (char->integer #\a) 5)
                      (byte-dfa-set-trans! d 4 (char->integer #\b) 6)
                      (byte-dfa-set-trans! d 5 (char->integer #\x) 7)
                      (byte-dfa-set-trans! d 6 (char->integer #\y) 7)
                      (byte-dfa-set-trans! d 7 (char->integer #\}) 8)
                      (byte-dfa-set-accept! d 8 1)
                      d)))
        (reset-mode-selector-stats!)
        (let-values (((r _plen)
                      (build-gen-req st "s2t-spec-fw" "a" 32 #f #f #f #f #f #f #f "1:0:1:8"
                                     +mode-auto+ 1 0 #f #f cdfa #t '() #f 0 #f #f
                                     enable-thinking?: #t thinking-budget: 64)))
          (using (req r :- gen-req)
            (set! req.prefill-pos req.plen)
            (set! req.decode-step 1)
            (set! req.last-tok (vector-ref req.pvec 0))
            ;; While `in-thinking? == #t`, `select-wave-plan!` MUST NOT stage body DFA drafts!
            (let* ((_p1  (select-wave-plan! st (list req)))
                   (m-th (mode-selector-metrics)))
              (check (hash-ref m-th "dfa_auto_forced_staged" 0) => 0))
            ;; Once thinking closes (`in-thinking? = #f`), body DFA jump-forward engages cleanly!
            (set! req.in-thinking? #f)
            (let* ((_p2  (select-wave-plan! st (list req)))
                   (m-bd (mode-selector-metrics)))
              (check (hash-ref m-bd "dfa_auto_forced_staged" 0) => 1)))
          (cleanup-req-mode-state! "s2t-spec-fw")
          (destroy-owned-dfa! cdfa #t))
        (engine-destroy! eng)))))
