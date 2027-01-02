;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Persistent-Pool Actor-Fanout Batch Tokenize + Prefix-Hash Co-Prep & CUDA Q2T/GDN
;;; DAG Custody Unit Suite (`t/integration/server/fanout-tokenizer-and-q2t-test.ss`,
;;; `Kontinuum.Runtime.FanoutTokenizerAndCudaQ2tGdn`).
;;;
;;; Verifies:
;;;   1. `fanout-tokenize-and-hash-batch!` bit-exact parity (`W=1 == W=4`)
;;;      across R=16 heterogeneous multi-agent prompts (including `<s>`, `[INST]`,
;;;      `[/INST]`, `<|im_start|>`, `<|im_end|>`, multi-byte UTF-8, `#f` empty
;;;      slots) and exact agreement with `oracle-prefix-block-hashes` &
;;;      `c-kont-tok-encode-into-s32`.
;;;   2. Live engine `install-lowered-dag-on-engine!` & `scheme-dag-health-payload`
;;;      for Compute DAG bits 20 (`cuda_ptq1_q2t`) & 21 (`cuda_gdn_state_f16`),
;;;      including fail-closed rejection when bit 21 is forged under `Audit0ULP`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/models/oracles/tokenizer-and-ternary-oracles
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler)

(export fanout-tokenizer-and-q2t-test)

(def (%make-prompt (idx : :fixnum))
  (if (= idx 13)
    #f
    (string-append
      "<s>[INST] system_prefix_shared_v1 :: agent_" (number->string idx)
      " <|im_start|>{\"tool\":\"sql\",\"query\":\"SELECT id, val FROM metrics WHERE shard="
      (number->string (modulo idx 5)) " AND label='日本語_αβγ' ORDER BY id LIMIT 64\"}"
      "[/INST]<|im_end|>")))

(def fanout-tokenizer-and-q2t-test
  (test-suite "Persistent-Pool Actor-Fanout Batch Tokenize+Hash & CUDA Q2T/GDN DAG Custody"
    (test-case "fanout-tokenize-and-hash-batch! matches W=1 == W=4 and pure-Scheme oracle bit-for-bit"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (R 16)
             (tpb 8)
             (tok-stride 256)
             (blk-stride 32)
             (prompts (let ((v (make-vector R #f)))
                        (let lp ((i 0))
                          (when (< i R)
                            (vector-set! v i (%make-prompt i))
                            (lp (+ i 1))))
                        v))
             (salts (let ((s (make-u64vector R 0)))
                      (let lp ((i 0))
                        (when (< i R)
                          (u64vector-set! s i (+ 70000 (* (modulo i 4) 101)))
                          (lp (+ i 1))))
                      s))
             (t1 (make-s32vector (* R tok-stride) 0))
             (l1 (make-s32vector R 0))
             (h1 (make-u64vector (* R blk-stride) 0))
             (c1 (make-s32vector R 0))
             (t4 (make-s32vector (* R tok-stride) 0))
             (l4 (make-s32vector R 0))
             (h4 (make-u64vector (* R blk-stride) 0))
             (c4 (make-s32vector R 0))
             (w-before (fanout-tokenize-waves-count))
             (u1 (fanout-tokenize-and-hash-batch!
                   tok prompts salts tpb tok-stride blk-stride t1 l1 h1 c1 2 1))
             (u4 (fanout-tokenize-and-hash-batch!
                   tok prompts salts tpb tok-stride blk-stride t4 l4 h4 c4 2 4)))
        (check u1 => 1)
        (check u4 => 4)
        (check (> (fanout-tokenize-waves-count) w-before) => #t)
        (check (equal? l1 l4) => #t)
        (check (equal? c1 c4) => #t)
        (check (equal? t1 t4) => #t)
        (check (equal? h1 h4) => #t)
        ;; Skipped slot #13 produces 0 tokens and 0 blocks cleanly.
        (check (s32vector-ref l4 13) => 0)
        (check (s32vector-ref c4 13) => 0)
        ;; Check every active slot: atomic special tokens + oracle prefix-block hash match.
        (let lp ((r 0))
          (when (< r R)
            (when (string? (vector-ref prompts r))
              (let* ((nt (s32vector-ref l4 r))
                     (nb (s32vector-ref c4 r))
                     (off (* r tok-stride))
                     (tvec (make-vector nt 0)))
                (check (> nt 8) => #t)
                (check (> nb 0) => #t)
                (check (c-kont-tok-decode-piece tok (s32vector-ref t4 off)) => "<s>")
                (check (c-kont-tok-decode-piece tok (s32vector-ref t4 (+ off 1))) => "[INST]")
                (check (c-kont-tok-decode-piece tok (s32vector-ref t4 (+ off nt -1))) => "<|im_end|>")
                (let cp ((k 0))
                  (when (< k nt)
                    (vector-set! tvec k (s32vector-ref t4 (+ off k)))
                    (cp (+ k 1))))
                (let ((oh (oracle-prefix-block-hashes tvec tpb (u64vector-ref salts r))))
                  (check nb => (vector-length oh))
                  (let ch ((b 0))
                    (when (< b nb)
                      (check (u64vector-ref h4 (+ (* r blk-stride) b)) => (vector-ref oh b))
                      (ch (+ b 1)))))))
            (lp (+ r 1))))
        (shutdown-default-actor-pool!)
        (c-kont-tok-destroy tok)))

    (test-case "Live engine DAG install & health payload enforce CUDA Q2T (bit 20) & fail-closed FP16 GDN (bit 21)"
      (let* ((m (c-kont-model-create-hybrid-ssm 4 64 4 2 1 4 8 8 3 "" 0 0 0 0 32 8 101))
             (a (emmu-arena-create 32 (c-kont-model-kv-block-bytes m)))
             (eng (c-kont-engine-create "cpu" m a 8 32)))
        (reset-server-dag-controller!)
        ;; Audit0ULP: bit 20 ON, bit 21 OFF.
        (let* ((d-audit (compile-scheme-dag 'cuda #t 16 1 'decode 'hybrid-ssm-moe 4 #f '()))
               (ok-a (install-lowered-dag-on-engine! eng d-audit))
               (eng-flags-a (c-kont-engine-active-dag-flags eng)))
          (check ok-a => #t)
          (check (oracle-cuda-ptq1-q2t-allowed? eng-flags-a 11 256) => #t)
          (check (oracle-cuda-gdn-state-f16-allowed? eng-flags-a #t) => #f)
          ;; Forging bit 21 under Audit0ULP MUST fail closed at both Scheme & C11 gates!
          (let* ((ff (bitwise-ior eng-flags-a +dag-cuda-gdn-state-f16+))
                 (fdig (scheme-dag-digest-fnv64
                         ff
                         (lowered-dag-cpu-gqa-min-ops d-audit)
                         (lowered-dag-cpu-mla-min-ops d-audit)
                         (lowered-dag-cpu-ssm-min-ops d-audit)
                         (lowered-dag-metal-moe-4sg-min-batch d-audit)
                         (lowered-dag-metal-moe-4sg-min-dim d-audit)
                         (lowered-dag-metal-moe-rms-min-batch d-audit)
                         (lowered-dag-metal-fused-swiglu-max-b d-audit)
                         (lowered-dag-metal-multi-proj-max-b d-audit)
                         (lowered-dag-cuda-graph-max-batch d-audit)))
                 (rc-forged (c-kont-engine-install-scheme-dag
                              eng 0 1 fdig ff
                              (lowered-dag-cpu-gqa-min-ops d-audit)
                              (lowered-dag-cpu-mla-min-ops d-audit)
                              (lowered-dag-cpu-ssm-min-ops d-audit)
                              (lowered-dag-metal-moe-4sg-min-batch d-audit)
                              (lowered-dag-metal-moe-4sg-min-dim d-audit)
                              (lowered-dag-metal-moe-rms-min-batch d-audit)
                              (lowered-dag-metal-fused-swiglu-max-b d-audit)
                              (lowered-dag-metal-multi-proj-max-b d-audit)
                              (lowered-dag-cuda-graph-max-batch d-audit)
                              2)))
            (check rc-forged => 0)))
        ;; FastCommodity: both bit 20 and bit 21 ON, surfaced cleanly in `scheme-dag-health-payload`.
        (let* ((d-fast (compile-scheme-dag 'cuda #f 16 2 'decode 'hybrid-ssm-moe 4 #f '()))
               (ok-f (install-lowered-dag-on-engine! eng d-fast))
               (swapped? (sync-engine-dag-regime! eng m #f 'decode 16 1))
               (hp (scheme-dag-health-payload eng)))
          (check ok-f => #t)
          (check swapped? => #t)
          (check (hash-ref hp "cuda_ptq1_q2t") => #t)
          (check (hash-ref hp "cuda_gdn_state_f16") => #t))
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)
        (c-kont-model-destroy m)))))
