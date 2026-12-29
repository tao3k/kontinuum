;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/thought-graph-transducer-serving-pbt-test
;;; Feature:   Red-Blue PBT for RFC-0004 `ThoughtGraphAST` Zero-Mutex Server
;;;            Epistemic Plane & OpenAI HTTP/SSE Serving Integration:
;;;              1. Request detection & fail-closed envelope normalization
;;;              2. Cold turn `R1-Hard` `</think>\n\n` short-circuit & spin excision
;;;              3. Warm multi-tenant 5-Lane FWHT Tier-L0 hit (`0` GPU waves, `NSR = 100%`)
;;;              4. `intent-open` Autonomy Firewall fail-closed refusal
;;;              5. Coupled epoch + causal-cone revocation fencing stale L0 hits
;;;              6. Zero-hop SSE emission, Prometheus exposition & zero-mutex hygiene

(import :std/test
        :std/misc/ports
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascent-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router)

(export thought-graph-transducer-serving-pbt-test)

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx= nn 0)
      #t
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let chk ((j 0))
             (cond
               ((fx>= j nn) #t)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (chk (fx+ j 1)))
               (else #f)))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%make-thought-graph-fixture)
  (let* ((spec   (make-ascent-think-spec
                   '() '((within certified_bound)) '((nonzero zero))
                   '((denom nonzero true) (bound certified_bound 152KiB))))
         (holes0 (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                       (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'pending "")))
         (src    "thought{hole g1=[root]:solved(\"denom:nonzero:true\");hole g4=[g1]:solved(\"bound:within:152KiB\");goal g5=[g1,g4];}")
         (rp     (make-thought-hole-risk-profile 'g4 0.994 0.003 65)))
    (let-values (((doc0 spanned)
                  (render-thought-graph-ast-document holes0 'g5 '(g1 g4))))
      (values spec doc0 spanned src rp))))

(def thought-graph-transducer-serving-pbt-test
  (test-suite "RFC-0004 ThoughtGraphAST Zero-Mutex Server & OpenAI HTTP/SSE PBT"

    (test-case "Request grammar detection and fail-closed envelope normalization"
      (check (thought-graph-request-enabled? (hash ("thinking_grammar" "thought-graph-ast"))) => #t)
      (check (thought-graph-request-enabled? '(("thinking_grammar" . "thought-graph-ast"))) => #t)
      (check (thought-graph-request-enabled? (hash ("thinking_grammar" "sexpr-code"))) => #f)
      (check (thought-graph-request-enabled? (hash)) => #f)
      ;; Unknown completeness_mode MUST fail closed to `'intent-open` (never allow silent L0!)
      (let ((bad-env (extract-thought-graph-request-envelope
                       (hash ("thinking_grammar" "thought-graph-ast")
                             ("completeness_mode" "untrusted-mode")
                             ("feature_tokens" '("ub-cube" "152KiB"))))))
        (check (thought-graph-request-envelope-enabled? bad-env) => #t)
        (check (thought-graph-request-envelope-completeness-mode bad-env) => 'intent-open)
        (check (thought-graph-request-envelope-feature-tokens bad-env) => '("ub-cube" "152KiB"))))

    (test-case "End-to-end HTTP/SSE cold turn, warm FWHT L0 hit, Autonomy Firewall & epoch revocation"
      (reset-thought-graph-serving-telemetry!)
      (reset-default-thought-graph-fwht-pool! 1)
      (reset-http-epistemic-cascade-telemetry!)
      (let-values (((spec doc0 spanned src rp) (%make-thought-graph-fixture)))
        (let* ((emmu       (make-short-circuit-emmu-instance "server-tg-pbt" 32))
               (ft-a       '("ascend" "super32" "152KiB" "certified" "bound"))
               (ft-b       '("ascend" "super32" "152KiB" "certified" "bound"))
               (captured   '())
               (sse-chunks '())
               (write-json! (lambda (_resp _status obj)
                              (set! captured (cons obj captured))
                              (void)))
               (begin-sse!  (lambda (_resp) 'mock-sse-writer))
               (mk-sse      (lambda (_w _idx)
                              (let-values (((em raw) (make-sync-buffer-span-emitter-iface)))
                                (set! sse-chunks (cons raw sse-chunks))
                                (values em raw))))
               (wm-fn       (lambda (_raw) 1)))

          ;; 1. Cold HTTP JSON turn: R1-Hard `</think>\n\n` short-circuit excises 420 spin tokens
          (let-values (((rcpt1 pay1 meta1)
                        (serve-openai-thought-graph-turn!
                          'mock-resp
                          (hash ("thinking_grammar" "thought-graph-ast")
                                ("completeness_mode" "spec-complete")
                                ("feature_tokens" ft-a)
                                ("spin_tail_tokens" 420))
                          #t #f "req-tg-cold-1" "qwen4-35b-a3b"
                          spec 'g5 doc0 src "ANS:152KiB"
                          mk-sse wm-fn
                          meta-holes: spanned
                          risk-profile-opt: rp
                          emmu-opt: emmu
                          begin-sse-fn: begin-sse!
                          write-json-fn: write-json!)))
            (check (unified-epistemic-turn-receipt-short-circuited-r1? rcpt1) => #t)
            (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? rcpt1) => #f)
            (check (unified-epistemic-turn-receipt-spin-tokens-excised rcpt1) => 420)
            (check (fx<= (unified-epistemic-turn-receipt-peak-slc-kib rcpt1) +wy-tier1-slc-cap-kib+) => #t)
            (check (hash-get (hash-get pay1 "kontinuum_thought_graph") "thinking_grammar") => "thought-graph-ast")
            (check (hash-get meta1 "short_circuited_r1") => #t)
            (check (hash-get meta1 "spin_tokens_excised") => 420))

          ;; 2. Warm HTTP JSON turn on shared 5-Lane FWHT pool: 0 GPU waves, 0 DRAM, NSR = 100%
          (let-values (((rcpt2 pay2 meta2)
                        (serve-openai-thought-graph-turn!
                          'mock-resp
                          (hash ("thinking_grammar" "thought-graph-ast")
                                ("completeness_mode" "spec-complete")
                                ("feature_tokens" ft-b))
                          #t #f "req-tg-warm-2" "qwen4-35b-a3b"
                          spec 'g5 doc0 src "ANS:152KiB"
                          mk-sse wm-fn
                          meta-holes: spanned
                          risk-profile-opt: rp
                          emmu-opt: emmu
                          begin-sse-fn: begin-sse!
                          write-json-fn: write-json!)))
            (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? rcpt2) => #t)
            (check (unified-epistemic-turn-receipt-emitted-text rcpt2) => "</think>\n\nANS:152KiB")
            (check (hash-get meta2 "warm_l0_short_circuit") => #t)
            (check (hash-get meta2 "l3_neural_waves") => 0)
            (check (hash-get meta2 "dram_bytes_read") => 0)
            (check (hash-get meta2 "neural_silence_ratio_pct") => 100)
            (check (hash-get (hash-get pay2 "kontinuum_thought_graph") "warm_l0_short_circuit") => #t))

          ;; 3. Warm zero-hop SSE streaming turn (`stream? = #t`)
          (let-values (((rcpt3 pay3 meta3)
                        (serve-openai-thought-graph-turn!
                          'mock-resp
                          (hash ("thinking_grammar" "thought-graph-ast")
                                ("completeness_mode" "spec-complete")
                                ("feature_tokens" ft-b))
                          #t #t "req-tg-sse-3" "qwen4-35b-a3b"
                          spec 'g5 doc0 src "ANS:152KiB"
                          mk-sse wm-fn
                          meta-holes: spanned
                          risk-profile-opt: rp
                          emmu-opt: emmu
                          begin-sse-fn: begin-sse!
                          write-json-fn: write-json!)))
            (check pay3 => #f)
            (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? rcpt3) => #t)
            (check (hash-get meta3 "l3_neural_waves") => 0)
            (check (fx>= (length sse-chunks) 1) => #t))

          ;; 4. Red-Team: `intent-open` Autonomy Firewall refuses silent Tier-L0 bypass!
          (let-values (((rcpt4 _pay4 meta4)
                        (serve-openai-thought-graph-turn!
                          'mock-resp
                          (hash ("thinking_grammar" "thought-graph-ast")
                                ("completeness_mode" "intent-open")
                                ("feature_tokens" ft-b))
                          #t #f "req-tg-open-4" "qwen4-35b-a3b"
                          spec 'g5 doc0 src "ANS:152KiB"
                          mk-sse wm-fn
                          meta-holes: spanned
                          risk-profile-opt: rp
                          emmu-opt: emmu
                          begin-sse-fn: begin-sse!
                          write-json-fn: write-json!)))
            (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? rcpt4) => #f)
            (check (hash-get meta4 "intent_open_blocks") => 1)
            (check (hash-get meta4 "l0_tlb_tokens") => 0))

          ;; 5. Coupled Epoch + Causal-Cone Revocation fences off stale L0 hits
          (let-values (((new-ep revoked) (revoke-thought-graph-serving-epoch! #b1111)))
            (check new-ep => 2)
            (check (fx>= revoked 1) => #t)
            (let-values (((rcpt5 _pay5 meta5)
                          (serve-openai-thought-graph-turn!
                            'mock-resp
                            (hash ("thinking_grammar" "thought-graph-ast")
                                  ("completeness_mode" "spec-complete")
                                  ("feature_tokens" ft-b))
                            #t #f "req-tg-postrev-5" "qwen4-35b-a3b"
                            spec 'g5 doc0 src "ANS:152KiB"
                            mk-sse wm-fn
                            meta-holes: spanned
                            risk-profile-opt: rp
                            emmu-opt: emmu
                            begin-sse-fn: begin-sse!
                            write-json-fn: write-json!)))
              (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? rcpt5) => #f)
              (check (hash-get meta5 "lineage_epoch") => 2)))

          ;; 6. Verify 128B `still`-slab telemetry, Prometheus collector & zero-mutex hygiene
          (let* ((th    (thought-graph-serving-telemetry-hash))
                 (lines (telemetry-prometheus-lines ThoughtGraphServingCollector.))
                 (has-l0? (let lp ((xs lines))
                            (cond
                              ((null? xs) #f)
                              ((and (string? (car xs))
                                    (%str-contains? (car xs) "thought_graph_serving_warm_l0_hits"))
                               #t)
                              (else (lp (cdr xs))))))
                 (src-txt (read-file-string "server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane.ss")))
            (check (hash-get th "turns_total") => 5)
            (check (hash-get th "warm_l0_hits") => 2)
            (check (hash-get th "intent_open_blocks") => 1)
            (check (hash-get th "epoch_revocations") => 1)
            (check has-l0? => #t)
            (check (%str-contains? src-txt "(make-mutex") => #f)
            (check (%str-contains? src-txt "(mutex-lock!") => #f)))))))
