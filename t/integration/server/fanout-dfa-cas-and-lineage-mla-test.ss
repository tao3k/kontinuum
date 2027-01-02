;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: Lock-Free CAS Byte-DFA Constrained Decoding,
;;; Persistent-Pool Shared-DFA Multi-State Pre-Compilation (`W=1 == W=4`),
;;; Non-EOS Special-Token Bijection & Vocab-Mismatch Fail-Closed Safety, and
;;; Scheme Compute DAG Bit 27 (CUDA Bounded-SMEM Lineage-Batched Flash-MLA).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
        :std/test
        :std/os/pid
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/dfa-and-lineage-mla-oracles
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools)

(export fanout-dfa-cas-and-lineage-mla-test)

(def (%build-test-bpe-tokenizer-file path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":["
          "{\"id\":2,\"content\":\"<|im_end|>\",\"special\":true},"
          "{\"id\":3,\"content\":\"<|sys|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"a\":0,\"b\":1,\"<|im_end|>\":2,\"<|sys|>\":3,"
          "\"ab\":4,\"<\":5,\"c\":6,\"d\":7,\"e\":8,\"f\":9,\"g\":10,\"h\":11"
          "},\"merges\":[]}}")
        op))))

(def (%build-cyclic-dfa n-states)
  (let ((dfa (emmu-dfa-create n-states 0)))
    (let lp ((s 0))
      (when (fx< s n-states)
        (let ((nxt (fxmodulo (fx+ s 1) n-states)))
          (byte-dfa-set-trans! dfa s (char->integer #\<) nxt)
          (byte-dfa-set-trans! dfa s (char->integer #\|) nxt)
          (byte-dfa-set-trans! dfa s (char->integer #\>) nxt)
          (byte-dfa-set-trans-range! dfa s (char->integer #\a) (char->integer #\z) nxt)
          (when (fx= (fxand s 1) 0)
            (byte-dfa-set-accept! dfa s 1)))
        (lp (fx+ s 1))))
    dfa))

(def fanout-dfa-cas-and-lineage-mla-test
  (test-suite "Lock-Free CAS Shared-DFA Pre-Compilation, Security Bounds & CUDA Lineage-MLA DAG Bit 27"
    (test-case "Scheme Compute DAG bit 27 (CUDA Lineage-MLA) Audit0ULP safety, unknown bit 28 & FNV-64 parity"
      (let* ((d-audit (compile-scheme-dag 'cuda-sm90 #t 16 1 'decode 'mla-moe 4 #f '()))
             (d-off   (compile-scheme-dag 'cuda-sm90 #t 16 1 'decode 'mla-moe 4 #f
                                          '((cuda-lineage-mla? . #f))))
             (f-audit (lowered-dag-flags d-audit))
             (f-off   (lowered-dag-flags d-off)))
        (check (validate-lowered-dag d-audit #t) => 'ok)
        (check (validate-lowered-dag d-off   #t) => 'ok)
        (check (not (= (bitwise-and f-audit +dag-cuda-lineage-mla+) 0)) => #t)
        (check (= (bitwise-and f-off +dag-cuda-lineage-mla+) 0) => #t)
        (check (oracle-cuda-lineage-mla-allowed? f-audit +dag-cuda-lineage-mla+ 8 0) => #t)
        (check (oracle-cuda-lineage-mla-allowed? f-audit +dag-cuda-lineage-mla+ 8 2) => #f)
        (check (oracle-cuda-lineage-mla-allowed? f-audit +dag-cuda-lineage-mla+ 1 0) => #f)
        (check (oracle-cuda-lineage-mla-allowed? f-off   +dag-cuda-lineage-mla+ 8 0) => #f)
        (check (oracle-cuda-lineage-mla-smem-bytes 4) => 3136)
        (check (oracle-cuda-lineage-mla-smem-bytes 8) => 4224)
        (check (<= (oracle-cuda-lineage-mla-smem-bytes 8) +oracle-cuda-smem-limit+) => #t)
        ;; Verify unknown bit 28 is rejected fail-closed
        (let* ((unk-flags (bitwise-ior f-audit (arithmetic-shift 1 28)))
               (unk-dig   (scheme-dag-digest-fnv64
                            unk-flags
                            (lowered-dag-cpu-gqa-min-ops d-audit)
                            (lowered-dag-cpu-mla-min-ops d-audit)
                            (lowered-dag-cpu-ssm-min-ops d-audit)
                            (lowered-dag-metal-moe-4sg-min-batch d-audit)
                            (lowered-dag-metal-moe-4sg-min-dim d-audit)
                            (lowered-dag-metal-moe-rms-min-batch d-audit)
                            (lowered-dag-metal-fused-swiglu-max-b d-audit)
                            (lowered-dag-metal-multi-proj-max-b d-audit)
                            (lowered-dag-cuda-graph-max-batch d-audit)))
               (unk-dag   (make-lowered-dag
                            unk-dig unk-flags
                            (lowered-dag-cpu-gqa-min-ops d-audit)
                            (lowered-dag-cpu-mla-min-ops d-audit)
                            (lowered-dag-cpu-ssm-min-ops d-audit)
                            (lowered-dag-metal-moe-4sg-min-batch d-audit)
                            (lowered-dag-metal-moe-4sg-min-dim d-audit)
                            (lowered-dag-metal-moe-rms-min-batch d-audit)
                            (lowered-dag-metal-fused-swiglu-max-b d-audit)
                            (lowered-dag-metal-multi-proj-max-b d-audit)
                            (lowered-dag-cuda-graph-max-batch d-audit)
                            2 'cuda-sm90 'mla-moe 'decode #t
                            (lowered-dag-unfused-nodes d-audit)
                            (lowered-dag-fused-nodes d-audit)
                            (lowered-dag-saved-dispatches d-audit)
                            (lowered-dag-nodes d-audit))))
          (check (validate-lowered-dag unk-dag #t) => 'unknown-flag-bit))
        ;; Scheme == C11 canonical FNV-64 digest parity
        (check (lowered-dag-digest d-audit)
               => (dag-desc-compute-digest-fields
                    f-audit
                    (lowered-dag-cpu-gqa-min-ops d-audit)
                    (lowered-dag-cpu-mla-min-ops d-audit)
                    (lowered-dag-cpu-ssm-min-ops d-audit)
                    (lowered-dag-metal-moe-4sg-min-batch d-audit)
                    (lowered-dag-metal-moe-4sg-min-dim d-audit)
                    (lowered-dag-metal-moe-rms-min-batch d-audit)
                    (lowered-dag-metal-fused-swiglu-max-b d-audit)
                    (lowered-dag-metal-multi-proj-max-b d-audit)
                    (lowered-dag-cuda-graph-max-batch d-audit)))))

    (test-case "Lock-free CAS Byte-DFA cap, non-EOS special bijection, vocab-mismatch & W=1==W=4 fan-out pre-compile"
      (let* ((pid (getpid))
             (tpath (string-append "/tmp/kont-fanout-dfa-unit-" (number->string pid) ".json"))
             (_wr (%build-test-bpe-tokenizer-file tpath))
             (tok (c-kont-tok-load tpath))
             (V 12)
             (nst 24))
        (delete-file tpath)
        (check (not (not tok)) => #t)
        (check (c-kont-tok-eos-id tok) => 2)
        ;; Fail-closed state count cap (`KONT_DFA_MAX_STATES = 65536`)
        (check (emmu-dfa-create 0 0) => #f)
        (check (emmu-dfa-create (+ +oracle-dfa-max-states+ 1) 0) => #f)

        (let* ((dfa-s (%build-cyclic-dfa nst))
               (dfa-p (%build-cyclic-dfa nst))
               (dfa-r (%build-cyclic-dfa 4))
               (w0 (fanout-dfa-precompile-waves-count))
               (pops-s (fanout-precompile-dfa-all-states! dfa-s tok V nst 1))
               (pops-p (fanout-precompile-dfa-all-states! dfa-p tok V nst 4)))
          (check (fx> (fanout-dfa-precompile-waves-count) w0) => #t)
          (check (byte-dfa-cached-masks dfa-s) => nst)
          (check (byte-dfa-cached-masks dfa-p) => nst)
          (check (byte-dfa-num-states dfa-p) => nst)
          ;; Bit-exact W=1 == W=4 popcounts and full step_token <-> get_state_mask bijection!
          (let lp ((s 0))
            (when (fx< s nst)
              (check (s32vector-ref pops-p s) => (s32vector-ref pops-s s))
              (let ((bs (emmu-dfa-get-state-mask dfa-p tok V s)))
                (check (not (not bs)) => #t)
                ;; Non-EOS special token id=3 ("<|sys|>") MUST be rejected by both APIs!
                (check (emmu-bitset-allows? bs 3) => 0)
                (check (emmu-dfa-step-token dfa-p tok s 3) => -1)
                ;; Regular '<' token id=5 MUST be allowed by both APIs!
                (check (emmu-bitset-allows? bs 5) => 1)
                (check (>= (emmu-dfa-step-token dfa-p tok s 5) 0) => #t)
                ;; EOS id=2 allowed iff state is accepting (even states)
                (check (emmu-bitset-allows? bs 2) => (if (fx= (fxand s 1) 0) 1 0))
                (check (>= (emmu-dfa-step-token dfa-p tok s 2) 0) => (fx= (fxand s 1) 0)))
              (lp (fx+ s 1))))

          ;; Fail-closed vocab mismatch rejection on pinned DFA
          (check (emmu-dfa-get-state-mask dfa-p tok (+ V 4) 0) => #f)
          (check (emmu-dfa-get-state-mask dfa-p tok (- V 1) 0) => #f)

          ;; Same-state concurrent CAS contention across 4 OS threads -> cached_masks == 1, exact popcount
          (let ((dup-states (make-vector 16 0))
                (dup-pops   (make-s32vector 16 0)))
            (fanout-precompile-dfa-states! dfa-r tok V dup-states dup-pops 2 4)
            (check (byte-dfa-cached-masks dfa-r) => 1)
            (let lp ((i 0))
              (when (fx< i 16)
                (check (s32vector-ref dup-pops i) => (s32vector-ref pops-s 0))
                (lp (fx+ i 1)))))

          (emmu-dfa-destroy! dfa-r)
          (emmu-dfa-destroy! dfa-p)
          (emmu-dfa-destroy! dfa-s)
          (c-kont-tok-destroy tok)
          (shutdown-default-actor-pool!))))))
