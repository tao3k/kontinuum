#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Charter Bench 1 (ADR-0052 Stage I-A): Hybrid-SSM 4-in-1 Stress Matrix
;;;   Anchors real production failure clusters:
;;;     vLLM #53912/#54360/#49210 & llama.cpp #28286
;;;
;;; Combines ALL FOUR simultaneously in ONE live engine (Portable C11 CPU &
;;; Apple M2 Pro Metal):
;;;   1. Hybrid Gated DeltaNet SSM + GQA (`KONT_STATE_SSM_SNAPSHOT`, "SSSG")
;;;   2. Shared O(1) COW Prefix Cache (`kont_seq_fork_prefix` across R=16)
;;;   3. Multi-wave Speculative Decoding (`W=3`, 5 waves crossing block
;;;      boundaries with forced draft rejections) via Scheme-owned Actor-Fanout
;;;      `actor-exec-spec-wave-core!` (`4` persistent workers)
;;;   4. Lock-Free CAS Byte-DFA (`</think>` -> JSON tool-call grammar)
;;;      pre-compiled in parallel via `fanout-precompile-dfa-all-states!`
;;;      + mixed greedy/SplitMix64 samplers + partial & unsat masks.
;;;
;;; Verifies:
;;;   - Exact 0-ULP bit-for-bit parity (`R=16` concurrent == `R=1` isolated)
;;;   - 0 cross-request leakage, 0 livelock, 0 COW slab leaks (`live == 0`).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/os/pid
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/sampler-config
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify)

(export main)

(def (now-ms) (* (##fl- (time->seconds (current-time)) 0.0) 1000.0))

;; Synthetic 64-token BPE vocabulary covering reasoning `</think>` & JSON tool-call bytes.
(def (%write-reasoning-tool-tok path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":["
          "{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true},"
          "{\"id\":1,\"content\":\"<|sys|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"<|im_end|>\":0,\"<|sys|>\":1,"
          "\"<\":2,\"/\":3,\">\":4,\"{\":5,\"}\":6,\"\\\"\":7,\":\":8,\",\":9,"
          "\"a\":10,\"b\":11,\"c\":12,\"d\":13,\"e\":14,\"f\":15,\"g\":16,\"h\":17,"
          "\"i\":18,\"j\":19,\"k\":20,\"l\":21,\"m\":22,\"n\":23,\"o\":24,\"p\":25,"
          "\"q\":26,\"r\":27,\"s\":28,\"t\":29,\"u\":30,\"v\":31,\"w\":32,\"x\":33,"
          "\"y\":34,\"z\":35,\"0\":36,\"1\":37,\"2\":38,\"3\":39,\"4\":40,\"5\":41,"
          "\"6\":42,\"7\":43,\"8\":44,\"9\":45,\" \":46,\"_\":47,"
          "\"think\":48,\"</think>\":49,\"tool\":50,\"name\":51,\"args\":52,"
          "\"ok\":53,\"fix\":54,\"run\":55,\"edit\":56,\"read\":57,\"diff\":58,"
          "\"true\":59,\"false\":60,\"null\":61,\"[\":62,\"]\":63"
          "},\"merges\":[]}}")
        op))))

;; 6-state Byte-DFA modeling reasoning -> `</think>` -> structured JSON tool-call cycle:
;;   s0 (reasoning text / `<`) --`<`--> s1 --`/`..`>`--> s2 (open `{`)
;;   s2 --`{`--> s3 (key/value bytes) --`}`--> s4 (accept / next tool cycle)
;;   plus safe self-loops on alphanumeric/space so every active lane remains live & constrained.
(def (%build-reasoning-tool-dfa)
  (let ((dfa (emmu-dfa-create 6 0)))
    ;; s0: reasoning letters/digits/space stay in s0; `<` enters s1; `{` enters s3
    (byte-dfa-set-trans-range! dfa 0 (char->integer #\a) (char->integer #\z) 0)
    (byte-dfa-set-trans-range! dfa 0 (char->integer #\0) (char->integer #\9) 0)
    (byte-dfa-set-trans! dfa 0 (char->integer #\space) 0)
    (byte-dfa-set-trans! dfa 0 (char->integer #\_) 0)
    (byte-dfa-set-trans! dfa 0 (char->integer #\<) 1)
    (byte-dfa-set-trans! dfa 0 (char->integer #\{) 3)
    ;; s1: inside `</think>` closing tag -> `>` moves to s2
    (byte-dfa-set-trans! dfa 1 (char->integer #\/) 1)
    (byte-dfa-set-trans-range! dfa 1 (char->integer #\a) (char->integer #\z) 1)
    (byte-dfa-set-trans! dfa 1 (char->integer #\>) 2)
    ;; s2: post-`</think>` whitespace or `{` starts JSON tool-call in s3
    (byte-dfa-set-trans! dfa 2 (char->integer #\space) 2)
    (byte-dfa-set-trans! dfa 2 (char->integer #\{) 3)
    (byte-dfa-set-trans-range! dfa 2 (char->integer #\a) (char->integer #\z) 3)
    ;; s3: JSON tool payload -> `}` moves to accepting s4, `,`/`:`/`"`/alnum stay in s3
    (byte-dfa-set-trans-range! dfa 3 (char->integer #\a) (char->integer #\z) 3)
    (byte-dfa-set-trans-range! dfa 3 (char->integer #\0) (char->integer #\9) 3)
    (byte-dfa-set-trans! dfa 3 (char->integer #\") 3)
    (byte-dfa-set-trans! dfa 3 (char->integer #\:) 3)
    (byte-dfa-set-trans! dfa 3 (char->integer #\,) 3)
    (byte-dfa-set-trans! dfa 3 (char->integer #\space) 3)
    (byte-dfa-set-trans! dfa 3 (char->integer #\_) 3)
    (byte-dfa-set-trans! dfa 3 (char->integer #\}) 4)
    ;; s4: accepting tool boundary -> space stays in s4, `{` or letters start next clause in s5
    (byte-dfa-set-accept! dfa 4 1)
    (byte-dfa-set-trans! dfa 4 (char->integer #\space) 4)
    (byte-dfa-set-trans! dfa 4 (char->integer #\{) 3)
    (byte-dfa-set-trans-range! dfa 4 (char->integer #\a) (char->integer #\z) 5)
    ;; s5: accepting continuation -> letters/digits/space stay in s5, `<` returns to s1
    (byte-dfa-set-accept! dfa 5 1)
    (byte-dfa-set-trans-range! dfa 5 (char->integer #\a) (char->integer #\z) 5)
    (byte-dfa-set-trans-range! dfa 5 (char->integer #\0) (char->integer #\9) 5)
    (byte-dfa-set-trans! dfa 5 (char->integer #\space) 5)
    (byte-dfa-set-trans! dfa 5 (char->integer #\<) 1)
    dfa))

(def (%make-req-sampler r)
  (if (= (modulo r 2) 0)
    #f ;; greedy
    (parse-sampling-params
      (hash ("temperature" (+ 0.6 (* 0.03 (modulo r 7))))
            ("top_p" 0.92)
            ("top_k" 24)
            ("repetition_penalty" 1.12)
            ("seed" (+ 7000 (* r 131)))))))

(def (%run-4in1-backend (bk : :string) tok dfa)
  (let* ((V       (c-kont-tok-vocab-size tok))
         (tpb     8)
         (R       16)
         (W       3)
         (n-waves 5)
         (stride  (+ W 1))
         (eos     0)
         (prefix-len 16) ;; 2 full shared COW KV+SSM prefix blocks!
         ;; Hybrid Gated DeltaNet SSM + GQA ("SSSA" = 3 DeltaNet-SSM + 1 GQA)
         (m (c-kont-model-create-hybrid-ssm
              4 64 4 2 1 4 16 16 4 "SSSA" 0 0 0 128 V tpb 2026052))
         (bpb (c-kont-model-kv-block-bytes m))
         (a   (emmu-arena-create 512 bpb))
         (eng (c-kont-engine-create bk m a 128 128))
         (bctx (c-kont-batch-ctx-create m 128 128))
         (half-bs (emmu-bitset-create V)))
    (unless eng
      (emmu-bitset-destroy! half-bs)
      (c-kont-batch-ctx-destroy bctx)
      (emmu-arena-destroy! a)
      (c-kont-model-destroy m)
      (error "Backend unavailable" bk))
    (emmu-bitset-clear-all! half-bs)
    (let lp ((i 0))
      (when (< i V)
        (when (or (= (modulo i 2) 0) (= i 49) (= i 5) (= i 6))
          (emmu-bitset-allow! half-bs i))
        (lp (+ i 1))))
    ;; Build ONE shared 16-token COW prefix sequence (2 full Hybrid-SSM+GQA blocks)
    (let ((root-seq (emmu-seq-create a 32)))
      (let pf ((p 0))
        (when (< p prefix-len)
          (c-kont-batch-reset bctx)
          (c-kont-batch-push-unmasked bctx root-seq p (+ 10 (modulo (* p 7) 26)))
          (let ((rc (c-kont-engine-batch-exec eng bctx 1 0)))
            (unless (= rc 1) (error "Prefix prefill failed" rc)))
          (pf (+ p 1))))
      ;; Fork R=16 concurrent sequences AND R=16 isolated reference sequences from root-seq (O(1) COW!)
      (let* ((cow-blocks-saved (* (- R 1) (quotient prefix-len tpb)))
             (par-seqs (make-vector R #f))
             (ref-seqs (make-vector R #f))
             (par-pos  (make-s32vector R prefix-len))
             (ref-pos  (make-s32vector R prefix-len))
             (par-last (make-s32vector R 49)) ;; start with `</think>` (tok 49) or reasoning tokens
             (ref-last (make-s32vector R 49))
             (par-dfa  (make-s32vector R 0))
             (ref-dfa  (make-s32vector R 0))
             (par-hist (make-vector R '()))
             (ref-hist (make-vector R '()))
             (par-step (make-s32vector R 0))
             (ref-step (make-s32vector R 0))
             (samplers (make-vector R #f))
             (par-trace (make-vector R '()))
             (ref-trace (make-vector R '()))
             (par-hashes (make-vector R '()))
             (ref-hashes (make-vector R '()))
             (total-acc-toks 0))
        (let init ((r 0))
          (when (< r R)
            (vector-set! par-seqs r (emmu-seq-fork-prefix root-seq (quotient prefix-len tpb)))
            (vector-set! ref-seqs r (emmu-seq-fork-prefix root-seq (quotient prefix-len tpb)))
            ;; Mix initial last-tokens & DFA states (`0`, `1`, `2`, `3`, `4`, `5`) across 16 tenants
            (let ((lt (if (= (modulo r 4) 0) 49 (+ 10 (modulo (* r 5) 26))))
                  (ds (modulo r 6)))
              (s32vector-set! par-last r lt)
              (s32vector-set! ref-last r lt)
              (s32vector-set! par-dfa r ds)
              (s32vector-set! ref-dfa r ds))
            (vector-set! samplers r (%make-req-sampler r))
            (init (+ r 1))))
        ;; Release root template now that all 32 forks hold COW refs
        (emmu-seq-release-all! root-seq)

        ;; ── Execute R=16 Concurrent 4-in-1 Coalesced Waves (Actor-Fanout 4 workers) ──
        (let ((t0 (now-ms))
              (drafts (make-s32vector (* R W) 0))
              (otoks  (make-s32vector (* R stride) 0))
              (ocnts  (make-u32vector R 0))
              (oeffw  (make-u32vector R 0))
              (ohash  (make-u64vector (* R stride) 0))
              (oclps  (make-f64vector (* R stride) 0.0))
              (otcnt  (make-s32vector (* R stride) 0))
              (otids  (make-s32vector (* R stride 20) 0))
              (otlps  (make-f64vector (* R stride 20) 0.0)))
          (let wlp ((w 0))
            (when (< w n-waves)
              ;; Populate drafts (including deliberate mismatches on odd waves to force SSM+DFA rollback!)
              (let dlp ((r 0))
                (when (< r R)
                  (let jlp ((j 0))
                    (when (< j W)
                      (let ((dt (if (and (= (modulo w 2) 1) (= j 0))
                                  (+ 10 (modulo (+ r (* w 3) 7) 26))
                                  (+ 10 (modulo (+ r (* j 5) (* w 11)) 26)))))
                        (s32vector-set! drafts (+ (* r W) j) dt))
                      (jlp (+ j 1))))
                  (dlp (+ r 1))))
              (let ((descs (make-vector R #f)))
                (let blp ((r 0))
                  (when (< r R)
                    (let* ((sp (vector-ref samplers r))
                           (bm (if (= (modulo r 5) 2) half-bs #f))
                           ;; All 16 lanes use the shared Lock-Free CAS Byte-DFA!
                           (use-dfa dfa))
                      (vector-set! descs r
                        (vector (vector-ref par-seqs r)
                                (s32vector-ref par-pos r)
                                (s32vector-ref par-last r)
                                drafts (* r W) W
                                bm use-dfa (s32vector-ref par-dfa r)
                                (vector-ref par-hist r)
                                (if sp #t #f) sp
                                (s32vector-ref par-step r))))
                    (blp (+ r 1))))
                (let ((ran (actor-exec-spec-wave-core!
                             eng m bctx tok 128 128
                             (lambda (tkt bc) (c-kont-engine-batch-await eng tkt bc))
                             descs eos 1 #t stride
                             otoks ocnts oeffw ohash oclps otcnt otids otlps 4)))
                  (unless (= ran R) (error "Concurrent 16-way 4-in-1 wave failed" bk w ran)))
                ;; Advance per-request state atomically (`pos`, `last-tok`, `dfa-state`, `hist`, `step`)
                (let ulp ((r 0))
                  (when (< r R)
                    (let ((cnt (u32vector-ref ocnts r))
                          (cur-ds (s32vector-ref par-dfa r)))
                      (set! total-acc-toks (+ total-acc-toks cnt))
                      (let tlp ((i 0) (ds cur-ds))
                        (if (< i cnt)
                          (let* ((tk (s32vector-ref otoks (+ (* r stride) i)))
                                 (hs (u64vector-ref ohash (+ (* r stride) i)))
                                 (nds (if (>= tk 0) (emmu-dfa-step-token dfa tok ds tk) ds)))
                            (when (< nds 0) (error "Byte-DFA accepted invalid transition!" bk w r i tk ds))
                            (vector-set! par-trace r (cons tk (vector-ref par-trace r)))
                            (vector-set! par-hashes r (cons hs (vector-ref par-hashes r)))
                            (vector-set! par-hist r (cons tk (vector-ref par-hist r)))
                            (s32vector-set! par-last r tk)
                            (s32vector-set! par-pos r (+ (s32vector-ref par-pos r) 1))
                            (s32vector-set! par-step r (+ (s32vector-ref par-step r) 1))
                            (tlp (+ i 1) nds))
                          (s32vector-set! par-dfa r ds))))
                    (ulp (+ r 1)))))
              (wlp (+ w 1))))
          (let ((par-ms (- (now-ms) t0)))
            ;; ── Execute R=1 Isolated Sequential Reference (`B=1`, 1 request at a time) ──
            (let ((ot1 (make-s32vector stride 0)) (oc1 (make-u32vector 1 0))
                  (ow1 (make-u32vector 1 0))      (oh1 (make-u64vector stride 0))
                  (ol1 (make-f64vector stride 0.0)) (tc1 (make-s32vector stride 0))
                  (ti1 (make-s32vector (* stride 20) 0)) (tl1 (make-f64vector (* stride 20) 0.0))
                  (d1  (make-s32vector W 0)))
              (let rlp ((r 0))
                (when (< r R)
                  (let wlp ((w 0))
                    (when (< w n-waves)
                      (let jlp ((j 0))
                        (when (< j W)
                          (let ((dt (if (and (= (modulo w 2) 1) (= j 0))
                                      (+ 10 (modulo (+ r (* w 3) 7) 26))
                                      (+ 10 (modulo (+ r (* j 5) (* w 11)) 26)))))
                            (s32vector-set! d1 j dt))
                          (jlp (+ j 1))))
                      (let* ((sp (vector-ref samplers r))
                             (bm (if (= (modulo r 5) 2) half-bs #f))
                             (desc1 (vector (vector (vector-ref ref-seqs r)
                                                    (s32vector-ref ref-pos r)
                                                    (s32vector-ref ref-last r)
                                                    d1 0 W bm dfa (s32vector-ref ref-dfa r)
                                                    (vector-ref ref-hist r)
                                                    (if sp #t #f) sp
                                                    (s32vector-ref ref-step r))))
                             (ran (actor-exec-spec-wave-core!
                                    eng m bctx tok 128 128 #f
                                    desc1 eos 1 #t stride
                                    ot1 oc1 ow1 oh1 ol1 tc1 ti1 tl1 1)))
                        (unless (= ran 1) (error "Reference R=1 wave failed" bk r w ran))
                        (let ((cnt (u32vector-ref oc1 0))
                              (cur-ds (s32vector-ref ref-dfa r)))
                          (let tlp ((i 0) (ds cur-ds))
                            (if (< i cnt)
                              (let* ((tk (s32vector-ref ot1 i))
                                     (hs (u64vector-ref oh1 i))
                                     (nds (emmu-dfa-step-token dfa tok ds tk)))
                                (vector-set! ref-trace r (cons tk (vector-ref ref-trace r)))
                                (vector-set! ref-hashes r (cons hs (vector-ref ref-hashes r)))
                                (vector-set! ref-hist r (cons tk (vector-ref ref-hist r)))
                                (s32vector-set! ref-last r tk)
                                (s32vector-set! ref-pos r (+ (s32vector-ref ref-pos r) 1))
                                (s32vector-set! ref-step r (+ (s32vector-ref ref-step r) 1))
                                (tlp (+ i 1) nds))
                              (s32vector-set! ref-dfa r ds)))))
                      (wlp (+ w 1))))
                  (rlp (+ r 1)))))

            ;; ── Assert 100% 0-ULP Bit-Exact Parity Across All 16 Requests x 5 Waves ──
            (let ((parity-ok? #t))
              (let clp ((r 0))
                (when (< r R)
                  (unless (and (equal? (vector-ref par-trace r) (vector-ref ref-trace r))
                               (equal? (vector-ref par-hashes r) (vector-ref ref-hashes r))
                               (= (s32vector-ref par-dfa r) (s32vector-ref ref-dfa r)))
                    (set! parity-ok? #f)
                    (displayln "  [MISMATCH] bk=" bk " r=" r
                               " par-toks=" (reverse (vector-ref par-trace r))
                               " ref-toks=" (reverse (vector-ref ref-trace r))))
                  (clp (+ r 1))))
              ;; Release all 32 sequences and verify ZERO COW slab leaks!
              (let flp ((r 0))
                (when (< r R)
                  (emmu-seq-release-all! (vector-ref par-seqs r))
                  (emmu-seq-release-all! (vector-ref ref-seqs r))
                  (flp (+ r 1))))
              (let ((live-after (emmu-arena-live-blocks a))
                    (cas-losses (byte-dfa-cas-race-losses dfa))
                    (toks-per-s (if (> par-ms 0.0) (* 1000.0 (/ total-acc-toks par-ms)) 0.0)))
                (emmu-bitset-destroy! half-bs)
                (c-kont-batch-ctx-destroy bctx)
                (c-kont-engine-destroy eng)
                (emmu-arena-destroy! a)
                (c-kont-model-destroy m)
                (unless parity-ok? (error "0-ULP parity failed on 16-way 4-in-1!" bk))
                (unless (= live-after 0) (error "COW slab leak detected!" bk live-after))
                (displayln "  [" bk "] R=" R " waves=" n-waves " W=" W
                           " acc_toks=" total-acc-toks
                           " ms=" par-ms " tok_s=" toks-per-s
                           " cow_prefix_blks_saved=" cow-blocks-saved
                           " dfa_cas_losses=" cas-losses
                           " exact_0ulp_vs_R1=#t live_slabs=" live-after)))))))))

(def (main . _args)
  (let* ((tok-path (string-append "/tmp/kont-bench1-tok-" (number->string (getpid)) ".json"))
         (_ (%write-reasoning-tool-tok tok-path))
         (tok (c-kont-tok-load tok-path))
         (dfa (%build-reasoning-tool-dfa)))
    (when (file-exists? tok-path) (delete-file tok-path))
    (unless tok (error "Failed to load synthetic reasoning/tool BPE tokenizer"))
    ;; Parallel pre-compile all 6 DFA states across 4 fan-out workers (zero race leaks!)
    (let ((compiled (fanout-precompile-dfa-all-states! dfa tok (c-kont-tok-vocab-size tok) 4)))
      (displayln "CHARTER BENCH 1 (ADR-0052): 16-WAY HYBRID-SSM 4-IN-1 STRESS MATRIX (vLLM #53912/#54360/#49210):")
      (displayln "  [dfa-precompile] states=" (byte-dfa-num-states dfa)
                 " precompiled=" (s32vector-length compiled)
                 " cas_losses=" (byte-dfa-cas-race-losses dfa))
      (%run-4in1-backend "cpu" tok dfa)
      (%run-4in1-backend "metal" tok dfa)
      (emmu-dfa-destroy! dfa)
      (c-kont-tok-destroy tok)
      (shutdown-default-actor-pool!)
      (displayln "BENCH1_HYBRID_SSM_4IN1_ALL_OK"))))
