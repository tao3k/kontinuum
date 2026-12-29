;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Red-Blue Tests for:
;;;   1. `ToolCallMconeCompiler.` (parallel tool-call DAG + `[RED-NEG 43]` cycle guard)
;;;   2. `Antlr4ProductMconeCompiler.` (native `:gerbil-parser` product rule + `0` syntax DRAM)
;;;   3. `StreamingNaturalForkCompiler.` + `ReactiveStreamForkObserver.` (zero-prompt
;;;      unconstrained natural-prose fork + `[RED-NEG 42]` prompt-mutation & singleton guard)
;;;   4. `TraceJitCascadePolicy.` + `trace-jit-wave-bridge` (`W_hi = 6 -> W_lo = 4`
;;;      longest-anchor dominance, Maxwell auto-throttle, dual-window `< 256 B` gossip,
;;;      `[RED-NEG 44]` alien/unsupported-window/low-k fail-closed rejection)
;;;
;;; Formal Grounding: `StreamingConeAndTraceCascadeSafety.lean` (Theorems 43-46) +
;;; `streaming_cone_and_trace_cascade_spec.qnt` (9/9 tests + 2,000 traces).

(import :std/test
        :std/encoding/json
        :std/list/walist
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-schema-mcone-compiler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-cone-frontends
        :tao3k/kontinuum/runtime/residency/epistemic-chat-mcone-session)

(export streaming-cone-and-trace-cascade-pbt-test)

(def streaming-cone-and-trace-cascade-pbt-test
  (test-suite "POO/CLOS-MOP Tool-Call, ANTLR4 Product, Streaming Natural Fork & Trace-JIT Cascade"

    (test-case "ToolCallMconeCompiler. stratifies acyclic DAG and rejects cycles [RED-NEG 43]"
      (let* ((manifest
               (write-json 'string
                 (list
                   (walist (list (cons "name" "fetch_metrics") (cons "description" "GPU latency")))
                   (walist (list (cons "name" "fetch_kv_stats") (cons "description" "KV occupancy")))
                   (walist (list (cons "name" "compute_bpat") (cons "type" "number")
                                 (cons "depends_on" '("fetch_metrics" "fetch_kv_stats")))))))
             (dag (cone-compile-spec ToolCallMconeCompiler. manifest)))
        (check (.@ dag valid?) => #t)
        (check (.@ dag wave-count) => 2)
        (check (.@ dag max-wave-width) => 2)
        (check (engine-contract-admissible? ToolCallMconeCompiler. manifest) => #t)
        (check (memq 'zero-prompt-parallel-tool-call-mcone
                     (engine-capabilities ToolCallMconeCompiler.)) => '(zero-prompt-parallel-tool-call-mcone))
        (let-values (((json-str _vals ok? _st)
                      (cone-assemble-output
                        ToolCallMconeCompiler. dag
                        (list (list 'h_fetch_metrics "16.9ms")
                              (list 'h_fetch_kv_stats "832 slots")
                              (list 'h_compute_bpat "0.31")))))
          (check ok? => #t)
          (let ((parsed (read-json (open-input-string json-str))))
            (check (length parsed) => 3)))
        ;; [RED-NEG 43]: cyclic tool dependency MUST fail closed!
        (let* ((cyclic
                 (write-json 'string
                   (list
                     (walist (list (cons "name" "tool_a") (cons "depends_on" '("tool_b"))))
                     (walist (list (cons "name" "tool_b") (cons "depends_on" '("tool_a")))))))
               (cdag (cone-compile-spec ToolCallMconeCompiler. cyclic)))
          (check (.@ cdag valid?) => #f)
          (check (.@ cdag error-reason) => 'cyclic-schema-dependency))))

    (test-case "Antlr4ProductMconeCompiler. compiles real :gerbil-parser .g4 product with 0 syntax DRAM"
      (let* ((g4 (string-append
                   "grammar AuditReport;\n"
                   "report : 'SUMMARY:' summary 'RISK:' risk 'SCORE:' score 'ACTION:' action ;\n"
                   "summary : STR ;\n"
                   "risk : STR ;\n"
                   "score : INT ;\n"
                   "action : STR ;\n"
                   "STR : '\"' (~'\"')* '\"' ;\n"
                   "INT : [0-9]+ ;\n"))
             (dag (cone-compile-spec Antlr4ProductMconeCompiler. g4)))
        (check (.@ dag valid?) => #t)
        (check (length (.@ dag fields)) => 4)
        (check (.@ dag syntax-literal-count) => 4)
        (check (engine-contract-admissible? Antlr4ProductMconeCompiler. g4) => #t)
        (let-values (((txt _vals ok? _st)
                      (cone-assemble-output
                        Antlr4ProductMconeCompiler. dag
                        (list (list 'h_summary "Zero-prompt product rule")
                              (list 'h_risk "None detected")
                              (list 'h_score "99")
                              (list 'h_action "Deploy to silicon")))))
          (check ok? => #t)
          (check (and (string? txt) (fx> (string-length txt) 30)) => #t))))

    (test-case "StreamingNaturalForkCompiler. zero-prompt guard & singleton fallback [RED-NEG 42]"
      (let* ((enum-prompt
               "Analyze modern inference:\n1. Memory residency\n2. Speculative trees\n3. Causal MVCC\n4. Formal verification")
             (items (extract-prompt-enumerated-items enum-prompt)))
        (check (length items) => 4)
        (let ((dag (cone-compile-spec StreamingNaturalForkCompiler. items)))
          (check (.@ dag valid?) => #t)
          (check (.@ dag wave-count) => 1)
          (check (.@ dag max-wave-width) => 4)
          (let-values (((md _vals ok? _st)
                        (cone-assemble-output
                          StreamingNaturalForkCompiler. dag
                          (map (lambda (f) (list (.@ f hole-id) "Concise technical prose."))
                               (.@ dag fields)))))
            (check ok? => #t)
            (check (fx> (string-length md) 60) => #t))))
      ;; Reactive stream observer: single paragraph stays NOT ready; 3 headings triggers ready!
      (let* ((obs-single (stream-fork-observe-text
                           ReactiveStreamForkObserver.
                           "The autumn wind blew quietly across the temple gardens without pause.\n"))
             (obs-multi  (stream-fork-observe-text
                           ReactiveStreamForkObserver.
                           "1. Cache Hierarchy\n2. Speculative Verification\n3. Causal MVCC\n\n")))
        (check (.@ obs-single ready?) => #f)
        (check (.@ obs-multi ready?) => #t)
        (check (.@ obs-multi heading-count) => 3))
      ;; [RED-NEG 42]: Prompt-injected subclass MUST be rejected by CLOS-MOP `contract-and`!
      (let ((bad-fork (.o (:: self [StreamingNaturalForkCompiler.])
                          prompt-injected?: #t)))
        (check (engine-contract-admissible? bad-fork "test") => #f))
      ;; Session composition checks
      (check (engine-contract-admissible? EpistemicChatToolMconeSession. '()) => #t)
      (check (engine-contract-admissible? EpistemicChatAntlr4MconeSession. '()) => #t)
      (check (engine-contract-admissible? EpistemicChatNaturalForkSession. '()) => #t))

    (test-case "TraceJitCascadePolicy. W6->W4 dominance, Maxwell throttle & Byzantine gossip [RED-NEG 44]"
      (let* ((peer-a (create-trace-jit-wave-bridge
                       model-fingerprint: #x112233445566
                       anchor-window: 6 lo-anchor-window: 4
                       promote-hits: 2 learn-span-len: 8))
             (peer-b (create-trace-jit-wave-bridge
                       model-fingerprint: #x112233445566
                       anchor-window: 6 lo-anchor-window: 4
                       promote-hits: 2 learn-span-len: 8))
             (alien  (create-trace-jit-wave-bridge
                       model-fingerprint: #x998877665544
                       anchor-window: 6 lo-anchor-window: 4))
             (span   (s32vector 101 102 103 104 105 106 107 108)))
        ;; Train Peer A across 8 distinct sessions (`k = 8`) so both W=6 and W=4 promote
        (do ((s 0 (fx+ s 1))) ((fx>= s 8))
          (trace-jit-bridge-reset-context! peer-a)
          (trace-jit-bridge-seed-tokens! peer-a (s32vector 10 20 30 40 50 60))
          (trace-jit-bridge-observe-committed! peer-a 60 span 8 #f #f))
        (let ((frames (trace-jit-bridge-export-gossip-frames peer-a min-k: 8)))
          (check (fx>= (length frames) 2) => #t)
          ;; Every frame strictly <= 256 B
          (for-each (lambda (fr) (check (fx<= (u8vector-length fr) 256) => #t)) frames)
          ;; Peer B admits both W=6 and W=4 frames; alien peer rejects ALL fail-closed ([RED-NEG 44])
          (let-values (((ok-b rej-b) (trace-jit-bridge-admit-gossip-batch! peer-b frames))
                       ((ok-x rej-x) (trace-jit-bridge-admit-gossip-batch! alien frames)))
            (check (fx>= ok-b 2) => #t)
            (check rej-b => 0)
            (check ok-x => 0)
            (check rej-x => (length frames)))
          ;; Disjoint 6-token prefix matching ONLY last 4 tokens `(30 40 50 60)` hits `W_lo = 4`!
          (let ((ot (make-s32vector 16 0))
                (op (make-s32vector 16 0)))
            (trace-jit-bridge-reset-context! peer-b)
            (trace-jit-bridge-seed-tokens! peer-b (s32vector 991 992 30 40 50 60))
            (let-values (((vn hit?) (trace-jit-bridge-propose-chain! peer-b 60 ot op 16 #t #f #f)))
              (check hit? => #t)
              (check vn => 9)
              (check (trace-jit-wave-bridge-last-hit-tier peer-b) => 'lo4))
            ;; Full 6-token match `(10 20 30 40 50 60)` strictly dominates with `hi6` (`Lean Thm 45`)!
            (trace-jit-bridge-reset-context! peer-b)
            (trace-jit-bridge-seed-tokens! peer-b (s32vector 10 20 30 40 50 60))
            (let-values (((vn hit?) (trace-jit-bridge-propose-chain! peer-b 60 ot op 16 #t #f #f)))
              (check hit? => #t)
              (check vn => 9)
              (check (trace-jit-wave-bridge-last-hit-tier peer-b) => 'hi6)))
          ;; Maxwell's Demon adaptive throttle: 4 consecutive misfired `lo4` waves gate `lo4` OFF,
          ;; AND cold Routed MoE (`has-moe? = #t, hot? = #f`) blocks cold `lo4` Coupon-Collector blowup!
          (check (trace-jit-maxwell-admit-lo? TraceJitCascadePolicy. 4 2 #f #f) => #f)
          (check (trace-jit-maxwell-admit-lo? TraceJitCascadePolicy. 4 10 #f #f) => #t)
          (check (trace-jit-maxwell-admit-lo? TraceJitCascadePolicy. 0 0 #t #f) => #f)
          (check (trace-jit-maxwell-admit-lo? TraceJitCascadePolicy. 0 0 #t #t) => #t)
          ;; Unsupported anchor window (`W = 2`) in gossip frame rejected fail-closed ([RED-NEG 44])
          (let* ((bad-cart (make-trace-cartridge #xABCD (u32vector 1 2 3 4) 16 16 0 0 #f #f))
                 (bad-fr   (trace-jit-encode-gossip-frame #x112233445566 bad-cart anchor-window: 2)))
            (let-values (((ok? why) (trace-jit-bridge-admit-gossip-frame! peer-b bad-fr)))
              (check ok? => #f)
              (check why => 'unsupported-anchor-window))))))))
