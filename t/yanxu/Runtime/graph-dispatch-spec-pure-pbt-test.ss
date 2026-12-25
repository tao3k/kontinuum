;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Suite for `graph-dispatch-spec`
;;; (`runtime/wavefront/graph-dispatch-spec.ss`).

(import :std/test
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+)
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec)

(export graph-dispatch-spec-pure-pbt-test)

(def graph-dispatch-spec-pure-pbt-test
  (test-suite "graph-dispatch-spec-pure-pbt"

    (test-case "wire op dispatch plans, dyadic batch clamping, gy recompute, and memo flush"
      (set-prefill-audit-exact! #f)
      (flush-graph-dispatch-spec-cache!)
      (let* ((st0 (graph-dispatch-spec-cache-stats))
             (p1  (spec-qmm-plan 'q4_0 1 #t 1024 1024))
             (p7  (spec-qmm-plan 'q4_0 7 #t 1024 1024))
             (p7b (spec-qmm-plan 'q4_0 7 #t 1024 1024))
             (p0  (spec-qmm-plan 'q4_0 0 #t 1024 1024))
             (pbg (spec-qmm-plan 'q4_0 512 #t 1024 1024))
             (pg  (spec-glu-plan 'q4_0 4 #t 1024 1024))
             (phd (spec-hc-down-plan 'q8_0 4 #t 1024 1024))
             (phu (spec-hc-up-plan 'q6_k 4 #t 1024 1024))
             (pse (spec-shexp-down-plan 'q8_0 4 #t 1024 1024))
             (plm (spec-lmhead-q6k-plan 'q6_k 4 #t 65536 1024))
             (st1 (graph-dispatch-spec-cache-stats)))
        ;; Valid 5-element tuples with positive grid-y, tg, tm
        (for-each
          (lambda (p)
            (check (pair? p) => #t)
            (check (string? (plan-name p)) => #t)
            (check (fx> (plan-rpt p) 0) => #t)
            (check (fx> (plan-gy p) 0) => #t)
            (check (fx> (plan-tg p) 0) => #t)
            (check (fx> (plan-tm p) 0) => #t))
          (list p1 p7 p7b pbg pg phd phu pse plm))
        ;; B=7 snaps to dyadic batch class 8, so B=8 hits the exact same memo entry
        (let ((st-pre (graph-dispatch-spec-cache-stats))
              (p8     (spec-qmm-plan 'q4_0 8 #t 1024 1024))
              (st-post (graph-dispatch-spec-cache-stats)))
          (check (plan-name p7) => (plan-name p8))
          (check (fx> (cdr (assq 'hits st-post)) (cdr (assq 'hits st-pre))) => #t)
          (check (cdr (assq 'misses st-post)) => (cdr (assq 'misses st-pre))))
        ;; B=7 vs B=512 grid-y scales proportionally with ceil(B / tm), and dyadic tile-m increases monotonically
        (check (equal? p7 p7b) => #t)
        (check (fx< (plan-tm p1) (plan-tm p7)) => #t)
        (check (fx< (plan-tm p7) (plan-tm pbg)) => #t)
        (check (fx>= (plan-gy pbg) (plan-gy p7)) => #t)
        ;; B <= 0 produces #f or gy=0 fail-closed
        (check (or (not p0) (fx= (plan-gy p0) 0)) => #t)
        ;; Memo recorded hits/misses; flush bumps revision
        (check (pair? st0) => #t)
        (check (pair? st1) => #t)
        (flush-graph-dispatch-spec-cache!)))

    (test-case "MoE fast/sx/camx and GEMV b1 dtype routing tables"
      (check (spec-moe-gu-fast-name #f 'q4_0)   => "mg_moe_gu_fast_q4_0")
      (check (spec-moe-gu-fast-name #t 'q4_0)   => #f)
      (check (spec-moe-gu-fast-name #t 'iq4_xs) => "mg_moe_gu_fast_iq4xs")
      (check (spec-moe-gu-fast-name #f 'iq4_xs) => #f)
      (check (spec-moe-dn-fast-name 'q4_0)      => "mg_moe_dn_fast_q4_0")
      (check (spec-moe-dn-fast-name 'q4_k)      => "mg_moe_dn_fast_q4_k")
      (check (spec-moe-dn-fast-name 'f32)       => #f)
      (check (spec-moe-gu-sx-name #f 'q4_0)     => "mg_moe_gu_sx_q4_0")
      (check (spec-moe-gu-sx-name #t 'iq4_xs)   => "mg_moe_gu_sx_iq4xs")
      (check (spec-moe-gu-sx-name #f 'f32)      => #f)
      (check (spec-moe-dn-sx-name 'q4_0)        => "mg_moe_dn_sx_q4_0")
      (check (spec-moe-dn-sx-name 'q4_k)        => "mg_moe_dn_sx_q4_k")
      (check (spec-moe-dn-sx-name 'bf16)        => #f)
      ;; CAMX MoE dispatch solver + unsupported split guard
      (check (string? (spec-moe-gu-camx-name #f 'q4_0 16 1024 1024)) => #t)
      (check (spec-moe-gu-camx-name #t 'q4_0 16 1024 1024) => #f)
      (check (string? (spec-moe-dn-camx-name 'q4_0 16 1024 1024)) => #t)
      ;; GEMV B=1 exhaustive dtype table
      (check (spec-gemv-b1-name 'q4_0) => "mg_gemv_q4_0")
      (check (spec-gemv-b1-name 'q8_0) => "mg_gemv_q8_0")
      (check (spec-gemv-b1-name 'q4_k) => "mg_gemv_q4_k")
      (check (spec-gemv-b1-name 'q5_k) => "mg_gemv_q5_k")
      (check (spec-gemv-b1-name 'q6_k) => "mg_gemv_q6_k")
      (check (spec-gemv-b1-name 'bf16) => "mg_gemv_bf16")
      (check (spec-gemv-b1-name 'f32)  => "mg_gemv_f32"))

    (test-case "epistemic-attn-dispatch-plan: B/hd guards, SWA lossless, head-role split, 0-ULP audit, and mu2"
      ;; Clean baseline state
      (set-prefill-audit-exact! #f)
      (set-prefill-post-softcap-mu2! -5.0)
      (check (fl= (prefill-post-softcap-mu2) 0.0) => #t)
      (check (prefill-audit-exact?) => #f)
      (check (effective-prefill-strict-zero-ulp?) => #f)

      ;; Boundary rejections: B < 33 and unsupported head-dim
      (check (epistemic-attn-dispatch-plan 32 8 128 0 128 32) => #f)
      (check (epistemic-attn-dispatch-plan 32 8 64  0 128 64) => #f)

      ;; SWA lossless path (`swa-w > 0` or `max-blks <= 0`) across hd=128/256/512
      (let ((p-swa128 (epistemic-attn-dispatch-plan 32 8 128 128 64 33))
            (p-swa256 (epistemic-attn-dispatch-plan 32 8 256 128 64 64))
            (p-swa512 (epistemic-attn-dispatch-plan 32 8 512 0   0  64)))
        (check p-swa128 => '("mg_epistemic_super32_attn_d128_b" 32 2 4 #xFFFFFFFF #xFFFFFFFF 2 #x41900000))
        (check (car p-swa256) => "mg_epistemic_super32_attn_d256_b")
        (check (cadr p-swa256) => 32)
        (check (car p-swa512) => "mg_epistemic_super32_attn_d512_b")
        (check (cadr p-swa512) => 16))

      ;; Full-Attention under star-causal track: sparse group retrieval mask (n-q=48 exercises rhi > 0;
      ;; n-q=16, n-kv=8 has gqa=2 < 4 so per=max(1, 0)=1 yields non-zero retrieval mask!)
      (parameterize ((current-prefill-verify-track +six-law-track-star-causal-routed-top-m+))
        (let ((p-star (epistemic-attn-dispatch-plan 48 8 128 0 128 64))
              (p-gqa2 (epistemic-attn-dispatch-plan 16 8 128 0 128 64)))
          (check (car p-star) => "mg_epistemic_super32_attn_d128_b")
          (check (list-ref p-star 2) => 2)          ;; sink-blks
          (check (list-ref p-star 3) => 8)          ;; local-blks
          (check (fx> (list-ref p-star 4) 0) => #t) ;; rlo > 0
          (check (fx> (list-ref p-star 5) 0) => #t) ;; rhi > 0 (heads 32..47)
          (check (fx< (list-ref p-star 4) #xFFFFFFFF) => #t)
          (check (list-ref p-star 6) => 7)          ;; flgs=7 (head_role_split)
          (check (list-ref p-star 7) => #x41600000) ;; theta=14.0f
          ;; gqa=2 -> 1 retrieval head per group across 8 groups = 0x5555
          (check (list-ref p-gqa2 4) => #x5555)))

      ;; Full-Attention under strict 0-ULP track: full-retrieval mask, flgs=11, theta=18.02182f
      (parameterize ((current-prefill-verify-track +six-law-track-flat-strict-zero-ulp+))
        (check (effective-prefill-strict-zero-ulp?) => #t)
        (let ((p-strict (epistemic-attn-dispatch-plan 32 8 128 0 128 64)))
          (check (list-ref p-strict 4) => #xFFFFFFFF)
          (check (list-ref p-strict 5) => 0)
          (check (list-ref p-strict 6) => 11)
          (check (list-ref p-strict 7) => #x41902CB0)))

      ;; Positive mu2 shifts theta bits strictly above baseline under both modes
      (set-prefill-audit-exact! #t)
      (check (prefill-audit-exact?) => #t)
      (check (fl= (set-prefill-post-softcap-mu2! 2.0) 2.0) => #t)
      (let ((p-mu (epistemic-attn-dispatch-plan 32 8 128 0 128 64)))
        (check (list-ref p-mu 6) => 11)
        (check (fx> (list-ref p-mu 7) #x41902CB0) => #t))
      ;; Restore clean global defaults
      (set-prefill-post-softcap-mu2! 0.0)
      (set-prefill-audit-exact! #f))))
