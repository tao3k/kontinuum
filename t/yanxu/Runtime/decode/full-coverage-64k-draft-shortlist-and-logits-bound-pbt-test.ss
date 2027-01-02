;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for `FullCoverage64kDraftShortlistAndLogitsBoundLaw.lean`
;;; and `full_coverage_64k_draft_shortlist_and_logits_bound_spec.qnt`.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 dflash-draft-frspec-k
                 dflash-logits-buf-bytes
                 dflash-effective-max-ctx
                 dflash-kv-mib
                 tiered-bilingual-prefix-counts
                 frspec-adaptive-k-v2
                 frspec-dynamic-head-size)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 dflash-topk-splitk-count)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 DFlashDraftPolicySpec.
                 current-epistemic-collapse-think-oopp-spec
                 validate-dflash-draft-policy-spec!))

(export full-coverage-64k-draft-shortlist-and-logits-bound-pbt-test)

(def full-coverage-64k-draft-shortlist-and-logits-bound-pbt-test
  (test-suite "FullCoverage64kDraftShortlistAndLogitsBoundLaw"

    (test-case "Section 1: 64K bilingual draft shortlist bounds, alignment & exact 32-split top-k"
      (check (dflash-draft-frspec-k 88064 262144) => 65536)
      (check (dflash-draft-frspec-k 88064 262144 65536) => 65536)
      (check (dflash-draft-frspec-k 88064 262144 131072) => 65536)
      (check (dflash-draft-frspec-k 88064 262144 32768) => 32768)
      (check (dflash-draft-frspec-k 88064 262144 4096) => 16384)
      (for-each
        (lambda (k)
          (let ((kd (dflash-draft-frspec-k k 262144 65536)))
            (check (fx<= kd k) => #t)
            (check (fx<= kd 65536) => #t)
            (check (fx= (fxmodulo kd 64) 0) => #t)
            (check (fx<= (dflash-topk-splitk-count kd) 32) => #t)))
        '(256 1024 8192 16384 32768 49152 65536 88064 131072))
      (check (dflash-topk-splitk-count 65536) => 32))

    (test-case "Section 2: 100% bilingual ASCII core closure & >3x multi-char CJK expansion over 32K"
      (let ((kh32 (frspec-dynamic-head-size 32768))
            (kh64 (frspec-dynamic-head-size 65536)))
        (check kh32 => 30720)
        (check kh64 => 63488)
        (check (fx= (fxmodulo kh64 32) 0) => #t)
        (let-values (((a32 c32) (tiered-bilingual-prefix-counts kh32 4 256 4096 24084 45794))
                     ((a64 c64) (tiered-bilingual-prefix-counts kh64 4 256 4096 24084 45794)))
          (check a64 => 24084)
          (check (< a32 24084) => #t)
          (check (>= c64 (* 3 c32)) => #t)
          (check (<= (+ 4 256 4096 a64 c64) kh64) => #t))))

    (test-case "Section 3: Zero-overshoot logits buffer & 512 MiB context-preserving UMA envelope"
      (check (dflash-logits-buf-bytes 16 65536) => 4194304)
      (for-each
        (lambda (bd)
          (check (<= (dflash-logits-buf-bytes bd 65536)
                     (dflash-logits-buf-bytes 16 65536))
                 => #t))
        '(4 8 16))
      ;; 512 MiB envelope preserves BOTH max-ctx = 4096 AND K_fr_draft = 65536
      (let* ((fr64    99)
             (eff-ctx (dflash-effective-max-ctx 2048 512 268 20480 fr64))
             (kv-mb   (dflash-kv-mib eff-ctx 20480))
             (base-mb (+ 268 kv-mb))
             (eff-k   (frspec-adaptive-k-v2 262144 65536 512 base-mb 2816)))
        (check eff-ctx => 4096)
        (check eff-k => 65536)
        (check (<= (+ base-mb fr64) 512) => #t))
      ;; Tight 384 MiB envelope gracefully adapts K_fr_draft below 65536
      (let ((eff-tight (frspec-adaptive-k-v2 262144 65536 384 348 2816)))
        (check (< eff-tight 65536) => #t)
        (check (>= eff-tight 256) => #t)
        (check (fx= (fxmodulo eff-tight 64) 0) => #t))
      ;; Declarative dynamic config defaults match Lean contract
      (let ((sp (current-epistemic-collapse-think-oopp-spec)))
        (check (eq? (validate-dflash-draft-policy-spec! DFlashDraftPolicySpec.) DFlashDraftPolicySpec.) => #t)
        (check (:- (.@ sp dflash-max-ram-mib) :fixnum) => 512)
        (check (:- (.@ sp dflash-draft-frspec-k) :fixnum) => 65536)))))
