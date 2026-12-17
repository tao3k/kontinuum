;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Property-Based Test Suite for Unified Batched / Tree / M-Cone
;;; (`B = 1..16`, `is_tree in {0, 1, 2}`) Law 7 Certified Super32, Law 8
;;; `B >= 1` Read-Only `HolographicRouterTap.`, and Three-Plane Canonical
;;; `C4RewriterStack.` Composition (`BatchedCertifiedSuper32AndStackSafety.lean`
;;; Theorems BC-0..BC-6 & `[RED-NEG-BC-1..5]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/residency/epistemic-chat-certified-holographic)

(export batched-certified-super32-stack-pbt-test)

(def (%str-contains? (hay : :string) (ndl : :string)) => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length ndl)))
    (cond
      ((fx= nlen 0) #t)
      ((fx> nlen hlen) #f)
      (else
       (let lp ((i 0))
         (cond
           ((fx> (fx+ i nlen) hlen) #f)
           ((string=? (substring hay i (fx+ i nlen)) ndl) #t)
           (else (lp (fx+ i 1)))))))))

(def (%make-dummy-tenc)
  (new-graph-tape-encoder
    4
    (lambda (_i _v) (void))
    (lambda (_slot _fn _c0 _c1 _c2 _c3 _c4) 0)
    (lambda (_tape _nd _sr) 0)
    (lambda (ws)
      (u32vector-set! ws 0 0)
      (u32vector-set! ws 1 0)
      (u32vector-set! ws 2 0)
      (u32vector-set! ws 3 0))))

(def (%make-mock-certified-bank cert)
  (make-certified-super32-bank
    #f (coerce-information-certificate cert)
    2 2 32 #t 0 0 1 #t #t 0 0 0
    1 2 3 4 5 6 7 8 #f
    -1 -1 (make-u32vector 4 0) (make-u32vector 4 0) (make-u32vector 4 0)
    (make-vector 0 #f) (make-hash-table) #f))

(def (%make-mock-holo-tap)
  (make-holographic-router-tap
    #f #t 30 128 8 8 12345 9 42 960
    (make-u32vector 240 0) (make-vector 0 #f) (make-hash-table) 0 0 #f))

(def batched-certified-super32-stack-pbt-test
  (test-suite "batched-certified-super32-stack-pbt"

    (test-case "BC-1 & BC-2: 5-backend tile-lang MSL emits MgCertifiedPlan + batched kernels with cb_p clamp"
      (let ((msl (emit-gqa-certified-super32-f16-msl)))
        (check (string? msl) => #t)
        (check (%str-contains? msl "struct MgCertifiedPlan") => #t)
        (check (%str-contains? msl "kont_gqa_certified_super32_batch_f16_d128") => #t)
        (check (%str-contains? msl "kont_gqa_certified_super32_batch_f16_d256") => #t)
        (check (%str-contains? msl "kont_gqa_certified_super32_batch_f16_d512") => #t)
        ;; Theorem BC-1 & [RED-NEG-BC-1]: fail-closed cb_mode clamp to `cb_p >> 5`
        (check (%str-contains? msl "min(raw_hb, cb_hb)") => #t)
        ;; Theorem C-12: tail-packed per-block L2 Crest Factor present in batched path
        (check (%str-contains? msl "blk_crest") => #t)
        ;; Axiom I+ Second-Order MGF Online Mass Conservation present in batched path
        (check (%str-contains? msl "mass_budget") => #t)))

    (test-case "BC-2 & BC-3 & [RED-NEG-BC-3]: cert-admit-batched-certified-super32? enforces continuity, SWA exclusion, and equal-length epoch guard"
      ;; ZeroUlpExactCert admitted for B=1..16 even when env not built (`env_epoch = -1`)!
      (check (cert-admit-batched-certified-super32?
               ZeroUlpExactCert. 0 8 2560 8192 2 2 5 -1 0 -1 0 65536 4096) => #t)
      (check (cert-admit-batched-certified-super32?
               ZeroUlpExactCert. 0 16 2560 8192 2 2 5 -1 0 -1 0 65536 4096) => #t)
      ;; ArgmaxInvariantCert & BoundedKlCert admitted when epoch fresh and `indexed in [hist_end, pos0]`
      (check (cert-admit-batched-certified-super32?
               ArgmaxInvariantCert. 0 8 2560 8192 2 2 7 7 1 1 2560 65536 4096) => #t)
      (check (cert-admit-batched-certified-super32?
               BoundedKlCert. 0 4 2516 8192 2 2 7 7 1 1 2496 65536 4096) => #t)
      ;; [RED-NEG-BC-3]: Equal-length prompt overwrite (`pos0 = 2560`, `indexed = 2560`, `kvEp = 8 != envEp = 7`) MUST FAIL CLOSED!
      (check (cert-admit-batched-certified-super32?
               ArgmaxInvariantCert. 0 8 2560 8192 2 2 8 7 1 1 2560 65536 4096) => #f)
      (check (cert-admit-batched-certified-super32?
               BoundedKlCert. 0 8 2560 8192 2 2 8 7 1 1 2560 65536 4096) => #f)
      ;; Compaction epoch mismatch MUST fail closed!
      (check (cert-admit-batched-certified-super32?
               BoundedKlCert. 0 8 2560 8192 2 2 7 7 2 1 2560 65536 4096) => #f)
      ;; SWA layer (`swa-window > 0`) MUST ALWAYS be excluded!
      (check (cert-admit-batched-certified-super32?
               ZeroUlpExactCert. 1024 8 2560 8192 2 2 7 7 1 1 2560 65536 4096) => #f)
      ;; Oversized batch (`B = 17 > 16`) or short context (`hist_blks <= sink + local + 2`) MUST fail closed!
      (check (cert-admit-batched-certified-super32?
               BoundedKlCert. 0 17 2560 8192 2 2 7 7 1 1 2560 65536 4096) => #f)
      (check (cert-admit-batched-certified-super32?
               BoundedKlCert. 0 8 160 8192 2 2 7 7 1 1 160 65536 4096) => #f)
      ;; Maxwell's Demon guard (`env_bytes >= kv_bytes`) MUST fail closed!
      (check (cert-admit-batched-certified-super32?
               BoundedKlCert. 0 8 2560 8192 2 2 7 7 1 1 2560 4096 4096) => #f))

    (test-case "BC-5 & [RED-NEG-BC-4..5]: Three-plane C4RewriterStack canonical order, permutation invariance, PVM suspend, and external hook preservation"
      (let* ((tenc     (%make-dummy-tenc))
             (ext-op   (lambda (_i _op _B _emit _rem) 0))
             (ext-pre  (lambda (_e _os _oe _B _p0 _lm _akb) (void)))
             (ext-post (lambda (_j _op _B _emit _ndy) (void)))
             (st1      (create-c4-rewriter-stack))
             (st2      (create-c4-rewriter-stack))
             (cbank    (%make-mock-certified-bank ArgmaxInvariantCert.))
             (htap     (%make-mock-holo-tap)))
        ;; Install pre-existing external hooks on all 3 planes
        (graph-tape-set-op-rewriter! tenc 'caller-ext-op ext-op)
        (graph-tape-set-pre-submit-hook! tenc 'caller-ext-pre ext-pre)
        (graph-tape-set-post-op-hook! tenc 'caller-ext-post ext-post)
        ;; Order A: certified-super32 first, then holographic-tap
        (c4-rewriter-stack-set-certified-super32! st1 tenc cbank)
        (c4-rewriter-stack-set-holographic-tap! st1 tenc htap)
        (let ((layers-a  (c4-rewriter-stack-active-layers st1))
              (op-tag-a  (car (graph-tape-encoder-op-rewriter tenc)))
              (pre-tag-a (car (graph-tape-encoder-pre-submit-hook tenc)))
              (po-tag-a  (car (graph-tape-encoder-post-op-hook tenc))))
          (check layers-a => '(holographic-router-tap certified-super32 caller-external))
          (check (car op-tag-a) => 'certified-super32-bank)
          (check (car pre-tag-a) => 'certified-super32-auto)
          (check (car po-tag-a) => 'holographic-router-tap)
          ;; PVM suspend MUST preserve BOTH certified-super32 AND holographic-router-tap!
          (c4-rewriter-stack-with-pvm-suspended
            st1 tenc
            (lambda ()
              (check (c4-rewriter-stack-active-layers st1) => layers-a)
              (check (car (car (graph-tape-encoder-op-rewriter tenc))) => 'certified-super32-bank)
              (check (car (car (graph-tape-encoder-post-op-hook tenc))) => 'holographic-router-tap)))
          ;; [RED-NEG-BC-5]: Detaching certified-super32 preserves holographic-router-tap intact!
          (c4-rewriter-stack-set-certified-super32! st1 tenc #f)
          (check (c4-rewriter-stack-active-layers st1) => '(holographic-router-tap caller-external))
          (check (car (graph-tape-encoder-op-rewriter tenc)) => 'caller-ext-op)
          (check (car (graph-tape-encoder-pre-submit-hook tenc)) => 'caller-ext-pre)
          (check (car (car (graph-tape-encoder-post-op-hook tenc))) => 'holographic-router-tap)
          ;; Detaching holographic-tap restores ALL three external caller hooks cleanly!
          (c4-rewriter-stack-set-holographic-tap! st1 tenc #f)
          (check (c4-rewriter-stack-active-layers st1) => '())
          (check (car (graph-tape-encoder-op-rewriter tenc)) => 'caller-ext-op)
          (check (car (graph-tape-encoder-pre-submit-hook tenc)) => 'caller-ext-pre)
          (check (car (graph-tape-encoder-post-op-hook tenc)) => 'caller-ext-post)
          ;; Order B (reversed attach order) produces IDENTICAL canonical layer order!
          (c4-rewriter-stack-set-holographic-tap! st2 tenc htap)
          (c4-rewriter-stack-set-certified-super32! st2 tenc cbank)
          (check (c4-rewriter-stack-active-layers st2) => layers-a)
          (check (car (graph-tape-encoder-op-rewriter tenc)) => op-tag-a)
          (check (car (graph-tape-encoder-pre-submit-hook tenc)) => pre-tag-a)
          (check (car (graph-tape-encoder-post-op-hook tenc)) => po-tag-a))))

    (test-case "BC-6: POO prototype EpistemicChatCertifiedHolographic. exports exact 0-ULP contract"
      (check (.@ EpistemicChatCertifiedHolographic. zero-ulp-exact?) => #t)
      (check (.@ EpistemicChatCertifiedHolographic. feature-name)
             => 'residency-epistemic-chat-certified-holographic-stack)
      (check +certified-super32-max-batch+ => 16))))
