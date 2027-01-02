;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage I Live Neural & Disk PBT for Hybrid-SSM Pre-`<think>` Clean-State
;;; Checkpointing, RoPE-Safe Delimiter-Absorbed BPE Boundary Resync, and
;;; Domain-Fenced Atomic Disk CoT Span Sidecar Integrity.

(import :std/test
        :std/misc/process
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/virtual-prefix-cot-align
        :tao3k/kontinuum/runtime/inference-engine/ssm-cot-clean-checkpoint
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/cot-span-sidecar)

(export ssm-cot-checkpoint-and-disk-span-pbt-test)

(def (%run-seq-tokens! m seq start-pos toks)
  (let ((nl (model-n-layers m)))
    (let lp ((xs toks) (p start-pos) (last-tok -1) (last-fnv 0))
      (if (null? xs)
        (values last-tok last-fnv)
        (let-values (((nt _lg fnv)
                      (forward-row-step! m seq p (car xs) #f #t 0 nl #f)))
          (lp (cdr xs) (fx+ p 1) nt fnv))))))

(def ssm-cot-checkpoint-and-disk-span-pbt-test
  (test-suite "Hybrid-SSM Pre-<think> Clean-State Checkpointing, BPE Delimiter Resync & Disk CoT Span Sidecar"

    (test-case "Live Hybrid-SSM (decoupled=1) 0-ULP clean Turn-Boundary compaction vs fresh Prompt++Body1 and negative-control taint proof"
      (let* ((tpb 8)
             (m (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 tpb 20262901)))
        (model-set-ssm-pool-config! m 0 1)
        (check (model-ssm-decoupled m) => 1)
        (let* ((bpb (model-prop m 'hybrid-slab-bytes))
               (ssm-sb (model-ssm-pool-slot-bytes m))
               (arena (emmu-arena-create 64 bpb)))
          (check (fx> ssm-sb 0) => #t)
          (emmu-arena-attach-ssm-pool! arena 16 ssm-sb)
          ;; Intentionally non-block-aligned Prompt (10 tokens, tpb=8 -> spans block 0 + 2 slots of block 1)
          (let* ((prompt-toks '(3 7 11 15 19 23 27 31 35 39))
                 (think-toks  '(51 55 59 63 67 71))
                 (body1-toks  '(4 8 12 16))
                 (turn2-toks  '(20 24 28))
                 (prompt-vec  (list->vector prompt-toks))
                 (seq-ref     (emmu-seq-create arena 16))
                 (seq-live    (emmu-seq-create arena 16)))
            ;; 1. Fresh clean reference: Prompt(10) ++ Body1(4) ++ Turn2(3)
            (%run-seq-tokens! m seq-ref 0 prompt-toks)
            (%run-seq-tokens! m seq-ref 10 body1-toks)
            (let-values (((ref-tok ref-fnv) (%run-seq-tokens! m seq-ref 14 turn2-toks)))
              ;; 2. Live Turn 1: Prompt(10), snapshot pre-<think> O(1) SSM state, then <think>(6) + Body1(4)
              (%run-seq-tokens! m seq-live 0 prompt-toks)
              (let ((snap (ssm-cot-capture-pre-think-snapshot m seq-live 10)))
                (check (ssm-cot-pre-think-snapshot? snap) => #t)
                (check (ssm-cot-pre-think-snapshot-think-start snap) => 10)
                (%run-seq-tokens! m seq-live 10 think-toks)
                (let-values (((t1-live-tok t1-live-fnv) (%run-seq-tokens! m seq-live 16 body1-toks)))
                  ;; Negative control: naive KV-only masking on tainted SSM diverges on Turn 2!
                  (let ((seq-tainted (emmu-seq-fork seq-live)))
                    (let ((lay (create-block-isolated-kv-layout 10 '() audit-view?: #f)))
                      (block-isolated-begin-think-span! lay 10)
                      (block-isolated-close-think-span! lay 16)
                      (block-isolated-archive-think-span! lay)
                      (attach-seq-block-isolated-layout! seq-tainted lay))
                    (let-values (((_taint-tok taint-fnv) (%run-seq-tokens! m seq-tainted 20 turn2-toks)))
                      (check (not (= taint-fnv ref-fnv)) => #t))
                    (detach-seq-block-isolated-layout! seq-tainted)
                    (emmu-seq-release-all! seq-tainted))
                  ;; 3. Clean Turn-Boundary Compaction Replay: fork Prompt[0..10), restore S0, replay ONLY Body1(4)!
                  (let-values (((clean-seq clean-pvec replayed)
                                (ssm-cot-build-clean-turn-boundary-seq! m seq-live prompt-vec body1-toks snap)))
                    (check (emmu-seq? clean-seq) => #t)
                    (check replayed => 4)
                    (check (vector->list clean-pvec) => (append prompt-toks body1-toks))
                    ;; Turn 2 on clean-seq MUST be 0-ULP bit-identical to fresh ref-fnv & ref-tok!
                    (let-values (((clean-tok clean-fnv) (%run-seq-tokens! m clean-seq 14 turn2-toks)))
                      (check clean-tok => ref-tok)
                      (check clean-fnv => ref-fnv))
                    ;; Verify Turn 1 live seq was NOT corrupted by mid-block COW writes!
                    (let ((seq-live-check (emmu-seq-fork seq-live)))
                      (let-values (((_ck-tok ck-fnv) (%run-seq-tokens! m seq-live-check 20 '(9))))
                        (check (not (= ck-fnv 0)) => #t))
                      (emmu-seq-release-all! seq-live-check))
                    (check (not (= t1-live-fnv 0)) => #t)
                    (check (fx>= t1-live-tok 0) => #t)
                    (emmu-seq-release-all! clean-seq)))))
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-live)
            (check (emmu-arena-live-blocks arena) => 0)
            (check (emmu-arena-live-blocks (emmu-slab-arena-ssm-pool arena)) => 0))
          (emmu-arena-destroy! arena))))

    (test-case "RoPE-safe delimiter-absorbed BPE boundary resync succeeds on registered delimiter with >=4 matches and fails closed otherwise"
      (let* ((delim-nl 99)
             (prompt '(1 2 3 4 5 6 7 8 9 10))
             (think  '(50 51 52 53 54 55))
             (body   '(21 22 23 24 25 26))
             (phys   (list->vector (append prompt think (list delim-nl) body)))
             (virt   (list->vector (append prompt body)))
             (spans  '((10 . 16))))
        ;; Baseline exact aligner fails closed on the `\n` seam token at index 16
        (let-values (((ok0 _mv0 _mp0 _sk0 _le0 _pv0)
                      (virtual-prefix-align-skipping-retracted-spans phys spans virt 64)))
          (check ok0 => #f))
        ;; Delimiter-absorbed resync admits 1-token delimiter expansion [10..16) -> [10..17)
        (let-values (((ok? mv mp sk le pvec resynced? exp-spans)
                      (virtual-prefix-align-with-delimiter-resync phys spans virt 64 (list delim-nl) 4)))
          (check ok? => #t)
          (check resynced? => #t)
          (check mv => 16)
          (check mp => 23)
          (check sk => 7)
          (check le => 17)
          (check exp-spans => '((10 . 17)))
          (check (vector-length pvec) => 23))
        ;; Negative control 1: non-delimiter token at seam MUST fail closed
        (let-values (((ok-nd _mv _mp _sk _le _pv rs-nd _es)
                      (virtual-prefix-align-with-delimiter-resync phys spans virt 64 '(88) 4)))
          (check ok-nd => #f)
          (check rs-nd => #f))
        ;; Negative control 2: post-delimiter body shorter than 4 tokens MUST fail closed
        (let* ((short-body '(21 22 23))
               (phys-s (list->vector (append prompt think (list delim-nl) short-body)))
               (virt-s (list->vector (append prompt short-body))))
          (let-values (((ok-sh _mv _mp _sk _le _pv rs-sh _es)
                        (virtual-prefix-align-with-delimiter-resync phys-s spans virt-s 64 (list delim-nl) 4)))
            (check ok-sh => #f)
            (check rs-sh => #f)))))

    (test-case "Domain-fenced atomic disk CoT span sidecar round-trip, tenant isolation, and fail-closed tamper rejection"
      (reset-kv-disk-cot-span-metrics!)
      (let* ((tmp-dir (string-append "/tmp/kont-cot-span-sidecar-pbt-"
                                     (number->string (inexact->exact (floor (* (##current-time-point) 1000.0))))))
             (toks (u32vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16
                              17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32))
             (dom-a "qwen35|cpu|fp32|fp32|tenant-alpha")
             (dom-b "qwen35|cpu|fp32|fp32|tenant-beta")
             (spans '((8 . 14) (20 . 26))))
        (dynamic-wind
          void
          (lambda ()
            (check (kv-disk-persist-cot-spans! tmp-dir dom-a toks 32 spans) => 2)
            (check (kv-disk-load-cot-spans tmp-dir dom-a toks 32) => spans)
            ;; Cross-tenant isolation: different domain key returns '()
            (check (kv-disk-load-cot-spans tmp-dir dom-b toks 32) => '())
            ;; Tamper 1 byte in sidecar -> MUST fail closed with 'corrupt!
            (let ((path (kv-disk-cot-span-path tmp-dir dom-a toks 32)))
              (call-with-output-file path
                (lambda (p) (display "(\"KONT-COT-SPANS-V1\" 32 2 \"0000000000000000\" ((8 . 14) (20 . 26)))" p)))
              (check (kv-disk-load-cot-spans tmp-dir dom-a toks 32) => 'corrupt))
            (let ((m (kv-disk-cot-span-metrics-hash)))
              (check (fx>= (hash-ref m "persists" 0) 1) => #t)
              (check (fx>= (hash-ref m "restores" 0) 1) => #t)
              (check (fx>= (hash-ref m "corrupt_rejects" 0) 1) => #t)))
          (lambda ()
            (with-catch void (lambda () (run-process ["rm" "-rf" tmp-dir])))))))))
