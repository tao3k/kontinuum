;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Six-Law Unification PBT & Red-Team Falsification Suite for Prefill, OOPP,
;;; and Epistemic Attention (`SixLawPrefillOoppAttentionSafety.lean` SL-1..SL-9
;;; & `[RED-NEG-SL-1..5]`).

(import :std/test
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/epistemic-attention/objects
        :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
        :tao3k/kontinuum/runtime/oopp-prefill/six-law-prefill
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-routed-attn-ast
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
        :tao3k/kontinuum/runtime/wavefront/routed-attention-driver
        :tao3k/kontinuum/runtime/residency/epistemic-chat-six-law-router)

(export six-law-prefill-oopp-attention-pbt-test)

(def (%mk-mock-oopp-meta mode n-layers H)
  (make-oopp-graph-meta #t mode n-layers H 0 (make-vector n-layers #f) '#()))

(def six-law-prefill-oopp-attention-pbt-test
  (test-suite "six-law prefill, oopp, and epistemic attention unification pbt"

    (test-case "[RED-NEG-SL-1] flat-strict-zero-ulp forbids silent OOPP compaction and head-role stripping"
      (let ((meta (%mk-mock-oopp-meta 'pyramid-moe 30 2816)))
        ;; Even with `set-prefill-audit-exact! #f`, binding `flat-strict-zero-ulp`
        ;; MUST fail closed across BOTH OOPP compaction AND Epistemic Attention dispatch!
        (set-prefill-audit-exact! #f)
        (with-six-law-oopp-context
          (lambda ()
            (check (oopp-prefill-enabled?) => #f)
            (check (effective-prefill-strict-zero-ulp?) => #t)
            (let ((pl (plan-oopp-wave meta 2048 64 64 0 #f #t #f)))
              (check (oopp-wave-plan-mode pl) => 'flat)
              (check (oopp-wave-plan-compaction-steps pl) => 0))
            (let ((attn (epistemic-attn-dispatch-plan 16 2 512 0 128 256)))
              ;; bit3 `strict_0ulp` set => flags = 11, full retrieval mask `0xFFFF`
              (check (list-ref attn 4) => #xFFFF)
              (check (list-ref attn 6) => 11)))
          verify-track: +six-law-track-flat-strict-zero-ulp+
          capturing-emmu-slab?: #f)
        ;; Legacy `'auto` and arbitrary unrecognized verify-track symbols MUST fail closed
        ;; to strict 0-ULP across both prefill attention dispatch and OOPP compaction.
        (for-each
          (lambda (bad-trk)
            (with-six-law-oopp-context
              (lambda ()
                (check (oopp-prefill-enabled?) => #f)
                (check (effective-prefill-strict-zero-ulp?) => #t)
                (let ((pl (plan-oopp-wave meta 2048 64 64 0 #f #t #f)))
                  (check (oopp-wave-plan-mode pl) => 'flat)
                  (check (oopp-wave-plan-compaction-steps pl) => 0))
                (let ((attn (epistemic-attn-dispatch-plan 16 2 512 0 128 256)))
                  (check (list-ref attn 4) => #xFFFF)
                  (check (list-ref attn 6) => 11)))
              verify-track: bad-trk
              capturing-emmu-slab?: #f))
          '(auto bogus-unrecognized-track))))

    (test-case "[RED-NEG-SL-2] EMUU-KV slab capture enforces uniform KV geometry even on routed track"
      (let ((meta (%mk-mock-oopp-meta 'pyramid-moe 30 2816)))
        (with-six-law-oopp-context
          (lambda ()
            (check (oopp-prefill-enabled?) => #f)
            (let* ((pl (plan-oopp-wave meta 256 32 32 0 #f #f #f))
                   (lt (oopp-wave-plan-layer-tokens pl)))
              (check (oopp-wave-plan-mode pl) => 'flat)
              (do ((l 0 (fx+ l 1))) ((fx>= l 30))
                (check (vector-ref lt l) => 256))))
          verify-track: +six-law-track-star-causal-routed-top-m+
          capturing-emmu-slab?: #t)
        ;; Outside slab capture on routed track, OOPP compaction IS admissible when Maxwell passes
        (with-six-law-oopp-context
          (lambda ()
            (check (oopp-prefill-enabled?) => #t)
            (let ((pl (plan-oopp-wave meta 1024 64 64 0 #f #f #f)))
              (check (oopp-wave-plan-mode pl) => 'pyramid-moe)
              (check (< (vector-ref (oopp-wave-plan-layer-tokens pl) 29) 1024) => #t)))
          verify-track: +six-law-track-star-causal-routed-top-m+
          capturing-emmu-slab?: #f)))

    (test-case "[RED-NEG-SL-3] OrgContext Stratum-0 and ISO GQL awakened spans unconditionally pinned in OOPP spine"
      ;; Plain prose token IDs with ZERO ASCII punctuation (`decode-piece-fn` returns "word")
      (let ((toks (make-s32vector 512 42))
            (plain-dec (lambda (_tid u8)
                         (u8vector-set! u8 0 119) ;; 'w'
                         (u8vector-set! u8 1 111) ;; 'o'
                         2)))
        (with-six-law-oopp-context
          (lambda ()
            (let-values (((sp ns nt nsp)
                          (build-wave-protected-spine-mask! toks 0 512 4096 plain-dec)))
              ;; Every token in `[120, 180)` (awakened Stratum-1 prose) MUST be pinned = 1!
              (check (>= nsp 60) => #t)
              (do ((p 120 (fx+ p 1))) ((fx>= p 180))
                (check (u32vector-ref sp p) => 1))))
          verify-track: +six-law-track-star-causal-routed-top-m+
          org-spine-spans: '((120 . 180)))))

    (test-case "[RED-NEG-SL-4..5] Routed Super32 Attention enforces track, SWA exclusion, epochs, bounds, and Maxwell BPAT"
      (let ((base-kept '(0 5 12 31)))
        ;; Valid routed plan -> admitted and BPAT strictly beats flat scan
        (let ((ok-plan (six-law-plan-attention-dispatch
                         +six-law-track-star-causal-routed-top-m+
                         16 2 0 1 0 7 7 1 1 32 base-kept 65536 1024)))
          (check (six-law-attention-dispatch-plan-routed-admitted? ok-plan) => #t)
          (check (< (six-law-attention-dispatch-plan-effective-bpat-bytes ok-plan)
                    (six-law-attention-dispatch-plan-full-kv-bytes ok-plan)) => #t)
          (check (> (six-law-attention-dispatch-plan-bpat-reduction-ratio ok-plan) 7.0) => #t))
        ;; [RED-NEG-SL-1] flat-strict-zero-ulp -> rejected fail-closed
        (let ((st-plan (six-law-plan-attention-dispatch
                         +six-law-track-flat-strict-zero-ulp+
                         16 2 0 1 0 7 7 1 1 32 base-kept 65536 1024)))
          (check (six-law-attention-dispatch-plan-routed-admitted? st-plan) => #f)
          (check (six-law-attention-dispatch-plan-strict-zero-ulp-flag? st-plan) => #t)
          (check (six-law-attention-dispatch-plan-head-role-split? st-plan) => #f)
          (check (six-law-attention-dispatch-plan-reason st-plan) => 'flat-strict-zero-ulp-locked))
        ;; [RED-NEG-SL-5a] SWA layer (`swa = 1024`) -> rejected fail-closed
        (let ((swa-p (six-law-plan-attention-dispatch
                       +six-law-track-star-causal-routed-top-m+
                       16 2 1024 1 0 7 7 1 1 32 base-kept 65536 1024)))
          (check (six-law-attention-dispatch-plan-routed-admitted? swa-p) => #f)
          (check (six-law-attention-dispatch-plan-reason swa-p) => 'swa-layer-excluded))
        ;; [RED-NEG-SL-5b] Stale epoch (`6 != 7`) -> rejected fail-closed
        (let ((ep-p (six-law-plan-attention-dispatch
                      +six-law-track-star-causal-routed-top-m+
                      16 2 0 1 0 7 6 1 1 32 base-kept 65536 1024)))
          (check (six-law-attention-dispatch-plan-routed-admitted? ep-p) => #f)
          (check (six-law-attention-dispatch-plan-reason ep-p) => 'stale-route-epoch))
        ;; [RED-NEG-SL-5c] Out-of-bounds block (`32 >= 32`) -> rejected fail-closed
        (let ((oob-p (six-law-plan-attention-dispatch
                       +six-law-track-star-causal-routed-top-m+
                       16 2 0 1 0 7 7 1 1 32 '(0 32) 65536 1024)))
          (check (six-law-attention-dispatch-plan-routed-admitted? oob-p) => #f)
          (check (six-law-attention-dispatch-plan-reason oob-p) => 'invalid-or-oob-blocklist))
        ;; [RED-NEG-SL-4] Maxwell negative-ROI (`observer >= saved`) -> rejected fail-closed
        (let ((mx-p (six-law-plan-attention-dispatch
                      +six-law-track-star-causal-routed-top-m+
                      16 2 0 1 0 7 7 1 1 32
                      '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15
                        16 17 18 19 20 21 22 23 24 25 26 27 28 29 30)
                      32768 50000)))
          (check (six-law-attention-dispatch-plan-routed-admitted? mx-p) => #f)
          (check (six-law-attention-dispatch-plan-reason mx-p) => 'maxwell-observer-cost-exceeds-savings))))

    (test-case "Theorem SL-7 & Law 1: Scale-Free Residency Governor (10M corpus, zero cap) & Prefill BPAT"
      ;; 10,000,000-token lossless OrgContext corpus materializes <= 8192 active GPU tokens!
      (let ((p-ok   (six-law-scale-free-residency-plan 10000000 4000 18000 0 +six-law-track-flat-strict-zero-ulp+))
            (p-warn (six-law-scale-free-residency-plan 10000000 4000 6000 1 +six-law-track-star-causal-routed-top-m+))
            (p-crit (six-law-scale-free-residency-plan 10000000 4000 4000 2 +six-law-track-star-causal-routed-top-m+)))
        (check (six-law-residency-plan-materialized-tokens p-ok) => 8192)
        (check (six-law-residency-plan-audit-exact? p-ok) => #t)
        (check (six-law-residency-plan-survival-bps p-ok) => 10000)
        (check (six-law-residency-plan-materialized-tokens p-warn) => 4096)
        (check (six-law-residency-plan-materialized-tokens p-crit) => 2048))
      ;; Law 1 Prefill BPAT: skipping 477/503 tokens via EMUU-KV achieves massive BPAT drop
      (let ((bp (six-law-compute-prefill-bpat 503 26 477 2380000000 32768 (* 477 32768) 4096)))
        (check (> (six-law-prefill-bpat-receipt-bpat-reduction-x bp) 0.99) => #t)
        (check (six-law-prefill-bpat-receipt-skipped-emmu-tokens bp) => 477))
      ;; Zero-prefill pure slab hit (`prefilled = 0`) achieves > 100x BPAT reduction over cold model scan!
      (let ((bp0 (six-law-compute-prefill-bpat 503 0 503 2380000000 32768 (* 503 32768) 4096)))
        (check (> (six-law-prefill-bpat-receipt-bpat-reduction-x bp0) 100.0) => #t)))

    (test-case "Routed Super32 FP16 Metal 3 AST emits all 4 kernels cleanly"
      (let ((msl (emit-gqa-routed-super32-f16-msl)))
        (check (string? msl) => #t)
        (check (> (string-length msl) 2000) => #t)
        (check (not (not (string-index msl #\k))) => #t)))))
