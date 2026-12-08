;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme + Native C11 Arena unit tests for state-aware UnifiedCheckpointProtocol
;;; (`server/kv-tiering-plane/checkpoint-protocol.ss`):
;;;   - `model-state-kind->symbol` ABI mapping (`0 -> 'paged-kv`, `1 -> 'mla-latent`,
;;;     `2 -> 'ssm-snapshot`, fail-closed on unknown code).
;;;   - Cross-state-kind restore rejection (`'state-kind-mismatch`).
;;;   - Unified `'keep` (0 KV tensor bytes copied, `O(prefix_blocks)` COW metadata)
;;;     vs `'replay` (zero pinned slabs, identical boundary guards) lifecycle.
;;;   - Output non-retraction, external-receipt monotonicity, producer-digest check,
;;;     fact-mutation fresh-generation rule, structural vs semantic commit separation,
;;;     and exact zero-leak C11 COW slab conservation on a real Hybrid SSM arena.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/kv-tiering-plane/checkpoint-protocol)

(export checkpoint-protocol-test)

(def (expect-error thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def checkpoint-protocol-test
  (test-suite "State-Aware Unified Checkpoint Protocol Contract"

    (test-case "model-state-kind->symbol maps all 3 recurrent kinds and fails closed"
      (check (model-state-kind->symbol 0) => 'paged-kv)
      (check (model-state-kind->symbol 1) => 'mla-latent)
      (check (model-state-kind->symbol 2) => 'ssm-snapshot)
      (check (valid-state-kind? 'paged-kv) => #t)
      (check (valid-state-kind? 'mla-latent) => #t)
      (check (valid-state-kind? 'ssm-snapshot) => #t)
      (check (valid-state-kind? 'unknown-kind) => #f)
      (check (expect-error (lambda () (model-state-kind->symbol 3))) => #t)
      (check (expect-error (lambda () (model-state-kind->symbol -1))) => #t))

    (test-case "SSM snapshot keep checkpoint enforces state-kind, boundary guards, and zero slab leaks"
      (let* ((m (c-kont-model-create-hybrid-ssm 4 128 4 2 1 4 32 32 4 "SSSA" 4 2 96 64 128 4 4242))
             (sk (model-state-kind->symbol (c-kont-model-state-kind m)))
             (blk-bytes (c-kont-model-kv-block-bytes m))
             (arena (emmu-arena-create 32 blk-bytes))
             (seq (emmu-seq-create arena 16)))
        (check sk => 'ssm-snapshot)
        (check (fx>= (emmu-seq-append-new-block! seq) 0) => #t)
        (check (fx>= (emmu-seq-append-new-block! seq) 0) => #t)
        (check (emmu-arena-live-blocks arena) => 2)
        ;; Reject incoherent cuts upfront
        (check (expect-error
                 (lambda ()
                   (capture-unified-checkpoint!
                     branch-id: "bad-pos"
                     source-seq: seq
                     state-kind: 'ssm-snapshot
                     materialized-kv-pos: 4
                     pending-input-tok: 7
                     prefix-ids: '()
                     prefix-text: ""
                     dfa-state: 0
                     committed-output-pos: 5)))
               => #t)
        (check (expect-error
                 (lambda ()
                   (capture-unified-checkpoint!
                     branch-id: "bad-keep"
                     source-seq: #f
                     state-kind: 'ssm-snapshot
                     cut-policy: 'keep
                     materialized-kv-pos: 8
                     pending-input-tok: 7
                     prefix-ids: '()
                     prefix-text: ""
                     dfa-state: 0)))
               => #t)
        (let ((ckpt (capture-unified-checkpoint!
                      branch-id: "ssm-b0"
                      incarnation: 1
                      generation: 2
                      source-seq: seq
                      state-kind: sk
                      cut-policy: 'keep
                      materialized-kv-pos: 8
                      pending-input-tok: 19
                      prefix-ids: '(1 2 3)
                      prefix-text: "abc"
                      dfa-state: 5
                      fact-revision: 10
                      producer-digest: "hybrid-ssm-v1"
                      committed-output-pos: 4
                      external-receipt-count: 3)))
          (emmu-seq-release-all! seq)
          (check (unified-checkpoint-state-kind ckpt) => 'ssm-snapshot)
          (check (unified-checkpoint-cut-policy ckpt) => 'keep)
          (check (unified-checkpoint-prefix-block-count ckpt) => 2)
          ;; Cross-state-kind restore is strictly rejected
          (let-values (((ok1 r1)
                        (checkpoint-can-restore?
                          ckpt
                          expected-state-kind: 'paged-kv
                          current-producer-digest: "hybrid-ssm-v1"
                          current-committed-pos: 4
                          current-external-receipts: 3
                          current-fact-revision: 10
                          next-generation: 2)))
            (check ok1 => #f)
            (check r1 => 'state-kind-mismatch))
          ;; Fact mutation without advancing generation is rejected
          (let-values (((ok2 r2)
                        (checkpoint-can-restore?
                          ckpt
                          expected-state-kind: 'ssm-snapshot
                          current-producer-digest: "hybrid-ssm-v1"
                          current-committed-pos: 4
                          current-external-receipts: 3
                          current-fact-revision: 11
                          next-generation: 2)))
            (check ok2 => #f)
            (check r2 => 'fact-change-requires-fresh-generation))
          ;; Valid state-matched restore succeeds with 0 KV tensor copy & O(prefix_blocks) metadata
          (let ((rv (restore-unified-checkpoint!
                      ckpt
                      expected-state-kind: 'ssm-snapshot
                      current-producer-digest: "hybrid-ssm-v1"
                      current-committed-pos: 6
                      current-external-receipts: 5
                      current-fact-revision: 11
                      next-generation: 3)))
            (check (checkpoint-restore-view-state-kind rv) => 'ssm-snapshot)
            (check (checkpoint-restore-view-cut-policy rv) => 'keep)
            (check (checkpoint-restore-view-generation rv) => 3)
            (check (checkpoint-restore-view-committed-output-pos rv) => 6)
            (check (checkpoint-restore-view-kv-data-copied-bytes rv) => 0)
            (check (checkpoint-restore-view-prefix-block-count rv) => 2)
            (check (and (checkpoint-restore-view-seq rv) #t) => #t)
            (emmu-seq-release-all! (checkpoint-restore-view-seq rv)))
          ;; Structural validity alone never admits commit when semantic validator rejects
          (let ((v-bad (checkpoint-commit-admissible?
                         ckpt
                         branch-generation: 3
                         live-generation: 3
                         observed-fact-revision: 11
                         live-fact-revision: 11
                         live-producer-digest: "hybrid-ssm-v1"
                         current-committed-pos: 6
                         candidate-output-pos: 10
                         structural-valid?: #t
                         semantic-valid?: #f)))
            (check (checkpoint-commit-verdict-admissible? v-bad) => #f)
            (check (checkpoint-commit-verdict-reason v-bad) => 'semantic-validator-rejected))
          ;; Release restores exact zero live COW slabs
          (release-unified-checkpoint! ckpt)
          (check (emmu-arena-live-blocks arena) => 0)
          (emmu-arena-destroy! arena)
          (c-kont-model-destroy m))))

    (test-case "replay cut-policy enforces identical state-kind and boundary guards with zero pinned slabs"
      (let ((ckpt (capture-unified-checkpoint!
                    branch-id: "replay-b0"
                    generation: 1
                    source-seq: #f
                    state-kind: 'mla-latent
                    cut-policy: 'replay
                    materialized-kv-pos: 12
                    pending-input-tok: 9
                    prefix-ids: '(4 5)
                    prefix-text: "de"
                    dfa-state: 2
                    fact-revision: 0
                    producer-digest: "mla-v1"
                    committed-output-pos: 4
                    external-receipt-count: 2)))
        (check (unified-checkpoint-cut-policy ckpt) => 'replay)
        (check (unified-checkpoint-kv-seq ckpt) => #f)
        (check (unified-checkpoint-prefix-block-count ckpt) => 0)
        ;; Mismatched state-kind rejected even on 'replay
        (let-values (((ok? reason)
                      (checkpoint-can-restore?
                        ckpt
                        expected-state-kind: 'ssm-snapshot
                        current-producer-digest: "mla-v1"
                        current-committed-pos: 4
                        current-external-receipts: 2)))
          (check ok? => #f)
          (check reason => 'state-kind-mismatch))
        ;; Matched state-kind returns view with seq = #f for deterministic prefix rebuild
        (let ((rv (restore-unified-checkpoint!
                    ckpt
                    expected-state-kind: 'mla-latent
                    current-producer-digest: "mla-v1"
                    current-committed-pos: 8
                    current-external-receipts: 4
                    current-fact-revision: 0
                    next-generation: 2)))
          (check (checkpoint-restore-view-seq rv) => #f)
          (check (checkpoint-restore-view-cut-policy rv) => 'replay)
          (check (checkpoint-restore-view-state-kind rv) => 'mla-latent)
          (check (checkpoint-restore-view-materialized-kv-pos rv) => 12)
          (check (checkpoint-restore-view-dfa-state rv) => 2))
        (release-unified-checkpoint! ckpt)
        (let-values (((ok2 r2)
                      (checkpoint-can-restore?
                        ckpt
                        expected-state-kind: 'mla-latent
                        current-producer-digest: "mla-v1")))
          (check ok2 => #f)
          (check r2 => 'checkpoint-released))))

    (test-case "portable cross-node descriptor enforces state-kind and fail-closed validation"
      (check (expect-error
               (lambda ()
                 (make-portable-checkpoint-descriptor
                   branch-id: "bad-sk"
                   state-kind: 'bogus-kind
                   materialized-kv-pos: 4
                   pending-input-tok: 7
                   all-materialized-tokens: '(1 2 3 4)
                   prompt-len: 4
                   prefix-gen-count: 0
                   prefix-text: ""
                   dfa-regex: ".*"
                   dfa-state: 0
                   producer-digest: "ssm-m1"
                   kv-scope-key: "scope-0")))
             => #t)
      (let ((desc (make-portable-checkpoint-descriptor
                    branch-id: "ssm-mig-1"
                    generation: 2
                    state-kind: 'ssm-snapshot
                    materialized-kv-pos: 4
                    pending-input-tok: 9
                    all-materialized-tokens: '(10 11 12 13)
                    prompt-len: 4
                    prefix-gen-count: 1
                    prefix-text: "ok"
                    dfa-regex: ".*"
                    dfa-state: 3
                    custody-mode: 'audit-0ulp
                    producer-digest: "ssm-m1"
                    kv-scope-key: "scope-0"
                    fact-revision: 5
                    committed-output-pos: 2
                    external-receipt-count: 1)))
        ;; Cross-state-kind migration rejected fail-closed
        (let-values (((ok1 r1)
                      (portable-checkpoint-validate
                        desc
                        receiver-requires-0ulp?: #t
                        expected-state-kind: 'paged-kv
                        current-producer-digest: "ssm-m1"
                        current-committed-pos: 2
                        current-external-receipts: 1
                        current-fact-revision: 5
                        next-generation: 2)))
          (check ok1 => #f)
          (check r1 => 'state-kind-mismatch))
        ;; Unknown state-kind on forged descriptor rejected fail-closed
        (let ((forged (cons '(state-kind . bogus-kind)
                            (filter (lambda (p) (not (eq? (car p) 'state-kind))) desc))))
          (let-values (((ok2 r2)
                        (portable-checkpoint-validate
                          forged
                          receiver-requires-0ulp?: #t
                          expected-state-kind: 'ssm-snapshot
                          current-producer-digest: "ssm-m1")))
            (check ok2 => #f)
            (check r2 => 'invalid-state-kind)))
        ;; Matched state-kind and boundaries accepted
        (let-values (((ok3 r3)
                      (portable-checkpoint-validate
                        desc
                        receiver-requires-0ulp?: #t
                        expected-state-kind: 'ssm-snapshot
                        current-producer-digest: "ssm-m1"
                        current-committed-pos: 3
                        current-external-receipts: 2
                        current-fact-revision: 6
                        next-generation: 3)))
          (check ok3 => #t)
          (check r3 => 'ok))))))
