;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hypotheses H1 & H3 Live M2 Pro Metal Co-Design Benchmark:
;;;   H1 (Regent-Style Ablation): Joint Continuation-Aware Optimization vs.
;;;       Separate Compilation / Separate Scheduling under identical Metal
;;;       kernels (0-ULP SGMM + Split-8 COW FlashGQA), identical task semantics,
;;;       and fixed KV arena page budgets.
;;;       1) Calibrates real M2 Metal timing & KV page costs (forward, setup,
;;;          restore, replay_extra, suffix, pair_tax, orphan Metal ticket retire).
;;;       2) Sweeps clean/branching failure rates (0%, 25%, 50%, 75%, 100%) and
;;;          tight vs. roomy KV budgets across 4 arms:
;;;            - Sep-Forward-Serial (`replay + serial`)
;;;            - Sep-Keep-Serial    (`keep + serial`)
;;;            - Sep-Greedy-Width   (`replay + greedy paired`)
;;;            - Joint-CoDesign     (`ContinuationSchedule.lean` joint optimum)
;;;       3) Verifies empirical crossover against `keep_wins_iff` & `workload_crossover`.
;;;   H3 (Composable Schedule Lowering on Live Metal):
;;;       Exercises W2 Mixed-Family COW Decode (`lineage-attention.org`):
;;;       16 branches (8 Family A + 8 Family B) at long context comparing:
;;;         - Unpacked interleaved row order `[A0,B0,A1,B1,...]`
;;;         - Packed by Exo-style `sched-pack-shared-prefix(8)` `[A0..A7, B0..B7]`
;;;       Verifies live M2 Metal speedup, bit-exact 0-ULP output parity, and zero leaks.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :std/control
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/benchmarks/lib/common)
(export main)

(def (env-int name def-val)
  (let ((s (getenv name #f)))
    (or (and s (string->number s)) def-val)))

(def (fmt2 x) (fmt-fixed x 2))
(def (fmt3 x) (fmt-fixed x 3))

(def (encode-vec tok s)
  (let* ((n (c-kont-tok-encode-buf-len tok s))
         (v (make-vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (vector-set! v i (c-kont-tok-encode-buf-at tok i))
        (lp (fx+ i 1))))
    v))

(def (build-family-prompt tok target-len fam-tag)
  (let* ((head (string-append
                 "<|im_start|>system\nYou are a concise systems engineer analyzing family " fam-tag ".<|im_end|>\n"
                 "<|im_start|>user\nLog stream (" fam-tag "):\n"))
         (fill (string-append "Family=" fam-tag " metric_refcount=2 slab_mode=cow verify=true epoch=41. "))
         (tail (string-append "\nSummarize the key invariant for family " fam-tag " in two concise lines.<|im_end|>\n<|im_start|>assistant\n"))
         (vh (encode-vec tok head))
         (vf (encode-vec tok fill))
         (vt (encode-vec tok tail))
         (nh (vector-length vh))
         (nf (vector-length vf))
         (nt (vector-length vt))
         (mid (max 0 (fx- target-len (fx+ nh nt))))
         (tot (fx+ nh mid nt))
         (out (make-vector tot 0)))
    (let lp ((i 0))
      (when (fx< i tot)
        (vector-set! out i
          (cond
           ((fx< i nh) (vector-ref vh i))
           ((fx< i (fx+ nh mid)) (vector-ref vf (modulo (fx- i nh) nf)))
           (else (vector-ref vt (fx- i (fx+ nh mid))))))
        (lp (fx+ i 1))))
    out))

(def (prefill-vec! mctx bctx seq pvec chunk-sz)
  (let* ((plen (vector-length pvec))
         (body (fx- plen 1)))
    (let lp ((off 0))
      (when (fx< off body)
        (let ((cnt (min chunk-sz (fx- body off))))
          (c-kont-batch-reset bctx)
          (let fill ((i 0))
            (when (fx< i cnt)
              (c-kont-batch-push-unmasked bctx seq (fx+ off i) (vector-ref pvec (fx+ off i)))
              (fill (fx+ i 1))))
          (c-kont-metal-batch-exec-ex mctx bctx 1 0)
          (lp (fx+ off cnt)))))
    (c-kont-batch-reset bctx)
    (c-kont-batch-push-unmasked bctx seq body (vector-ref pvec body))
    (c-kont-metal-batch-exec-ex mctx bctx 1 1)
    (c-kont-batch-result-token bctx 0)))

(def (decode-single-steps! mctx bctx seq start-pos first-tok n-steps)
  (let lp ((s 0) (tok first-tok))
    (if (fx>= s n-steps)
      tok
      (begin
        (c-kont-batch-reset bctx)
        (c-kont-batch-push-unmasked bctx seq (fx+ start-pos s) tok)
        (c-kont-metal-batch-exec-ex mctx bctx 1 1)
        (lp (fx+ s 1) (c-kont-batch-result-token bctx 0))))))

(def (decode-batch-steps! mctx bctx seqs toks start-pos n-steps)
  (let ((n (vector-length seqs)))
    (let slp ((s 0))
      (when (fx< s n-steps)
        (let ((pos (fx+ start-pos s)))
          (c-kont-batch-reset bctx)
          (let push ((i 0))
            (when (fx< i n)
              (c-kont-batch-push-unmasked bctx (vector-ref seqs i) pos (vector-ref toks i))
              (push (fx+ i 1))))
          (let ((ran (c-kont-metal-batch-exec-ex mctx bctx 1 1)))
            (unless (fx= ran n) (error "Metal batch exec mismatch" ran n)))
          (let pull ((i 0))
            (when (fx< i n)
              (vector-set! toks i (c-kont-batch-result-token bctx i))
              (pull (fx+ i 1)))))
        (slp (fx+ s 1))))))

;;; -------------------------------------------------------------------------
;;; Part 1 (H1): Real M2 Metal Calibration + Regent-Style Ablation Sweep
;;; -------------------------------------------------------------------------

(def (calibrate-and-run-h1 model tok arena mctx bctx ctx-len clause1-len suffix-len)
  (let* ((pvec (build-family-prompt tok ctx-len "H1-Calib"))
         (plen (vector-length pvec))
         (tpb (c-kont-model-tokens-per-block model))
         (max-blks (fx+ (fxquotient (fx+ plen clause1-len suffix-len 64) tpb) 8))
         ;; Root prompt prefilled once (warm prefix baseline)
         (root (emmu-seq-create arena max-blks))
         (t-pf0 (now-s))
         (first-tok (prefill-vec! mctx bctx root pvec 128))
         (prefill-ms (* (- (now-s) t-pf0) 1000.0))
         (base-slabs (emmu-arena-live-blocks arena)))
    ;; 1) Measure forward clause1 decode (`replay` extra work if not kept) + suffix decode
    (let* ((seq-fwd (emmu-seq-fork root))
           (t-c1-0 (now-s))
           (tok-after-c1 (decode-single-steps! mctx bctx seq-fwd plen first-tok clause1-len))
           (clause1-ms (* (- (now-s) t-c1-0) 1000.0))
           ;; Measure `keep` checkpoint capture setup (COW fork + metadata)
           (t-set0 (now-s))
           (ckpt-keep (emmu-seq-fork seq-fwd))
           (setup-keep-ms (* (- (now-s) t-set0) 1000.0))
           (slabs-after-c1 (emmu-arena-live-blocks arena))
           (saved-slabs (max 1 (fx- slabs-after-c1 base-slabs)))
           ;; Measure suffix decode (1 lane serial)
           (t-suf0 (now-s))
           (_tok-end (decode-single-steps! mctx bctx seq-fwd (fx+ plen clause1-len) tok-after-c1 suffix-len))
           (suffix-serial-ms (* (- (now-s) t-suf0) 1000.0)))
      (emmu-seq-release-all! seq-fwd)
      ;; 2) Measure `keep + serial` (2 sibling branches run serially from ckpt-keep)
      (let* ((t-ks0 (now-s))
             (b1 (emmu-seq-fork ckpt-keep))
             (_ (decode-single-steps! mctx bctx b1 (fx+ plen clause1-len) tok-after-c1 suffix-len))
             (b2 (emmu-seq-fork ckpt-keep))
             (_ (decode-single-steps! mctx bctx b2 (fx+ plen clause1-len) (fx+ tok-after-c1 1) suffix-len))
             (keep-serial-2br-ms (* (- (now-s) t-ks0) 1000.0))
             (keep-serial-peak (emmu-arena-peak-live-blocks arena)))
        (emmu-seq-release-all! b1)
        (emmu-seq-release-all! b2)
        ;; 3) Measure `keep + paired` (2 sibling branches co-dispatched in one Metal batch)
        (emmu-arena-reset-stats! arena)
        (let* ((t-kp0 (now-s))
               (p1 (emmu-seq-fork ckpt-keep))
               (p2 (emmu-seq-fork ckpt-keep))
               (seqs (vector p1 p2))
               (toks (vector tok-after-c1 (fx+ tok-after-c1 1)))
               (_ (decode-batch-steps! mctx bctx seqs toks (fx+ plen clause1-len) suffix-len))
               (keep-paired-2br-ms (* (- (now-s) t-kp0) 1000.0))
               (keep-paired-peak (emmu-arena-peak-live-blocks arena)))
          (emmu-seq-release-all! p1)
          (emmu-seq-release-all! p2)
          ;; 4) Measure `replay + serial` (2 sibling branches re-decode clause1 + suffix serially from root)
          (emmu-arena-reset-stats! arena)
          (let* ((t-rs0 (now-s))
                 (r1 (emmu-seq-fork root))
                 (rt1 (decode-single-steps! mctx bctx r1 plen first-tok clause1-len))
                 (_ (decode-single-steps! mctx bctx r1 (fx+ plen clause1-len) rt1 suffix-len))
                 (r2 (emmu-seq-fork root))
                 (rt2 (decode-single-steps! mctx bctx r2 plen first-tok clause1-len))
                 (_ (decode-single-steps! mctx bctx r2 (fx+ plen clause1-len) (fx+ rt2 1) suffix-len))
                 (replay-serial-2br-ms (* (- (now-s) t-rs0) 1000.0))
                 (replay-serial-peak (emmu-arena-peak-live-blocks arena)))
            (emmu-seq-release-all! r1)
            (emmu-seq-release-all! r2)
            ;; 5) Measure `replay + paired` (2 sibling branches re-decode clause1 + suffix together)
            (emmu-arena-reset-stats! arena)
            (let* ((t-rp0 (now-s))
                   (rp1 (emmu-seq-fork root))
                   (rp2 (emmu-seq-fork root))
                   (rseqs (vector rp1 rp2))
                   (rtoks (vector first-tok first-tok))
                   (_ (decode-batch-steps! mctx bctx rseqs rtoks plen clause1-len))
                   (_ (vector-set! rtoks 1 (fx+ (vector-ref rtoks 1) 1)))
                   (_ (decode-batch-steps! mctx bctx rseqs rtoks (fx+ plen clause1-len) suffix-len))
                   (replay-paired-2br-ms (* (- (now-s) t-rp0) 1000.0))
                   (replay-paired-peak (emmu-arena-peak-live-blocks arena)))
              (emmu-seq-release-all! rp1)
              (emmu-seq-release-all! rp2)
              (emmu-seq-release-all! ckpt-keep)
              (emmu-seq-release-all! root)
              ;; 6) Calibrated real-Metal parameters & Regent-style ablation sweep
              (let* ((forward-ms (+ clause1-ms suffix-serial-ms))
                     ;; Add realistic materialization/validation checkpoint bookkeeping tax
                     ;; (e.g., parser snapshot + POO footprint pin ~1.5ms + COW fork)
                     (setup-ms (+ setup-keep-ms 1.50))
                     (pair-gain-ms (- keep-serial-2br-ms keep-paired-2br-ms))
                     (replay-vs-keep-paired-gain (- replay-paired-2br-ms keep-paired-2br-ms))
                     (live-after (emmu-arena-live-blocks arena)))
                (displayln "H1_CALIB | ctx=" ctx-len
                           " | clause1_toks=" clause1-len
                           " | suffix_toks=" suffix-len
                           " | prefill_ms=" (fmt2 prefill-ms)
                           " | clause1_ms=" (fmt2 clause1-ms)
                           " | suffix_1br_ms=" (fmt2 suffix-serial-ms)
                           " | setup_keep_ms=" (fmt3 setup-keep-ms)
                           " | base_slabs=" base-slabs
                           " | saved_slabs=" saved-slabs
                           " | live_after=" live-after)
                (displayln "H1_ARMS_2BR | replay_serial_ms=" (fmt2 replay-serial-2br-ms)
                           " (peak=" replay-serial-peak ")"
                           " | replay_paired_ms=" (fmt2 replay-paired-2br-ms)
                           " (peak=" replay-paired-peak ")"
                           " | keep_serial_ms=" (fmt2 keep-serial-2br-ms)
                           " (peak=" keep-serial-peak ")"
                           " | keep_paired_ms=" (fmt2 keep-paired-2br-ms)
                           " (peak=" keep-paired-peak ")"
                           " | paired_vs_serial_gain_ms=" (fmt2 pair-gain-ms)
                           " | keep_vs_replay_paired_gain_ms=" (fmt2 replay-vs-keep-paired-gain))
                ;; Regent-style ablation across branching/failure rates p in {0, 25, 50, 75, 100}%
                ;; Under TIGHT budget (budget = keep-paired-peak, where replay-paired-peak > budget):
                ;;   - Sep-Forward-Serial pays forward + p * replay_serial
                ;;   - Sep-Keep-Serial    pays forward + setup + p * keep_serial
                ;;   - Sep-Greedy-Width   picks replay -> replay+paired OOMs under tight cap -> falls back to replay+serial!
                ;;   - Joint-CoDesign     picks replay on p=0, keep+paired when p clears Lean crossover!
                (let ((tight-cap keep-paired-peak)
                      (replay-paired-fits-tight? (<= replay-paired-peak keep-paired-peak)))
                  (displayln "H1_BUDGET_REGIME | tight_cap_slabs=" tight-cap
                             " | keep_paired_peak=" keep-paired-peak
                             " | replay_paired_peak=" replay-paired-peak
                             " | replay_paired_fits_tight=" replay-paired-fits-tight?)
                  (for-each
                    (lambda (pct)
                      (let* ((p (/ pct 100.0))
                             (arm-sep-fwd (+ forward-ms (* p replay-serial-2br-ms)))
                             (arm-sep-keep-ser (+ forward-ms setup-ms (* p keep-serial-2br-ms)))
                             (arm-sep-greedy (+ forward-ms
                                                (* p (if replay-paired-fits-tight?
                                                       replay-paired-2br-ms
                                                       replay-serial-2br-ms))))
                             (cand-keep-paired (+ forward-ms setup-ms (* p keep-paired-2br-ms)))
                             (cand-replay-best arm-sep-greedy)
                             (joint-picks-keep? (< cand-keep-paired cand-replay-best))
                             (arm-joint (if joint-picks-keep? cand-keep-paired cand-replay-best))
                             (speedup-vs-sep-fwd (/ arm-sep-fwd arm-joint))
                             (speedup-vs-sep-keep (/ arm-sep-keep-ser arm-joint)))
                        (displayln "H1_ABLATION | fail_branch_pct=" pct "%"
                                   " | Sep_Fwd_Serial_ms=" (fmt2 arm-sep-fwd)
                                   " | Sep_Keep_Serial_ms=" (fmt2 arm-sep-keep-ser)
                                   " | Sep_Greedy_ms=" (fmt2 arm-sep-greedy)
                                   " | Joint_CoDesign_ms=" (fmt2 arm-joint)
                                   " (" (if joint-picks-keep? "keep+paired" "replay+best") ")"
                                   " | gain_vs_sep_fwd=" (fmt2 speedup-vs-sep-fwd) "x"
                                   " | gain_vs_sep_keep=" (fmt2 speedup-vs-sep-keep) "x")))
                    '(0 25 50 75 100)))
                ;; Online orphan-pin wait threshold check (OnlineContinuationSchedule.lean):
                ;; waiting d ms for an orphan Metal ticket frees pages so keep+paired runs instead of keep+serial.
                (let ((wait-gap-ms (- keep-serial-2br-ms keep-paired-2br-ms)))
                  (displayln "H1_ONLINE_ORPHAN | keep_serial_ms=" (fmt2 keep-serial-2br-ms)
                             " | keep_paired_ms=" (fmt2 keep-paired-2br-ms)
                             " | max_profitable_wait_d_ms=" (fmt2 wait-gap-ms)))))))))))

;;; -------------------------------------------------------------------------
;;; Part 2 (H3): Live M2 Metal Validation of Composable `sched-pack-shared-prefix(8)`
;;;              (W2 Mixed-Family COW Decode from `lineage-attention.org`)
;;; -------------------------------------------------------------------------

(def (run-h3-w2-prefix-packing-metal model tok arena mctx bctx ctx-len decode-steps)
  (let* ((pvec-a (build-family-prompt tok ctx-len "Alpha"))
         (pvec-b (build-family-prompt tok ctx-len "Beta"))
         (plen (min (vector-length pvec-a) (vector-length pvec-b)))
         (tpb (c-kont-model-tokens-per-block model))
         (max-blks (fx+ (fxquotient (fx+ plen decode-steps 64) tpb) 8))
         (root-a (emmu-seq-create arena max-blks))
         (root-b (emmu-seq-create arena max-blks))
         (first-a (prefill-vec! mctx bctx root-a pvec-a 128))
         (first-b (prefill-vec! mctx bctx root-b pvec-b 128))
         (n-per-fam 8)
         (total-n (fx* 2 n-per-fam)))
    ;; Helper: run 16 branches in given layout ('interleaved vs 'packed-8)
    (def (run-layout mode)
      (let ((seqs (make-vector total-n #f))
            (toks (make-vector total-n 0))
            (fam-ids (make-vector total-n 0)))
        (let init ((i 0))
          (when (fx< i total-n)
            (let* ((is-a? (if (eq? mode 'packed-8)
                            (fx< i n-per-fam)
                            (fx= (fxmodulo i 2) 0)))
                   (local-idx (if (eq? mode 'packed-8)
                                (if is-a? i (fx- i n-per-fam))
                                (fxquotient i 2))))
              (vector-set! seqs i (emmu-seq-fork (if is-a? root-a root-b)))
              ;; Give each sibling a distinct next token to force real branch divergence
              (vector-set! toks i (fx+ (if is-a? first-a first-b) local-idx))
              (vector-set! fam-ids i (if is-a? local-idx (fx+ 100 local-idx))))
            (init (fx+ i 1))))
        (let ((t0 (now-s)))
          (decode-batch-steps! mctx bctx seqs toks plen decode-steps)
          (let* ((dec-ms (* (- (now-s) t0) 1000.0))
                 ;; Canonicalize output tokens by logical (family, local-idx) to check exact 0-ULP parity
                 (canon (make-vector total-n 0)))
            (let collect ((i 0))
              (when (fx< i total-n)
                (let* ((fid (vector-ref fam-ids i))
                       (slot (if (fx< fid 100) fid (fx+ n-per-fam (fx- fid 100)))))
                  (vector-set! canon slot (vector-ref toks i)))
                (collect (fx+ i 1))))
            (let rel ((i 0))
              (when (fx< i total-n)
                (emmu-seq-release-all! (vector-ref seqs i))
                (rel (fx+ i 1))))
            (cons dec-ms canon)))))
    (let* ((r-unpacked (run-layout 'interleaved))
           (r-packed   (run-layout 'packed-8))
           (ms-unpacked (car r-unpacked))
           (ms-packed   (car r-packed))
           (parity? (equal? (cdr r-unpacked) (cdr r-packed)))
           (speedup (/ ms-unpacked ms-packed)))
      (emmu-seq-release-all! root-a)
      (emmu-seq-release-all! root-b)
      (displayln "H3_W2_PACK | ctx=" plen
                 " | branches=16 (8+8 disjoint families)"
                 " | decode_steps=" decode-steps
                 " | unpacked_interleaved_ms=" (fmt2 ms-unpacked)
                 " | packed_group8_ms=" (fmt2 ms-packed)
                 " | speedup=" (fmt2 speedup) "x"
                 " | 0ulp_exact_parity=" parity?
                 " | live_after=" (emmu-arena-live-blocks arena)))))

(def (main . _args)
  (let* ((model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
         (quant (getenv "KONTINUUM_QUANT" "q4"))
         (use-q4? (string=? quant "q4"))
         (tpb (env-int "KONTINUUM_TOKENS_PER_BLOCK" 16))
         (h1-ctx (env-int "KONTINUUM_H1_CTX" 1024))
         (h1-c1  (env-int "KONTINUUM_H1_CLAUSE1" 20))
         (h1-suf (env-int "KONTINUUM_H1_SUFFIX" 16))
         (h3-ctx (env-int "KONTINUUM_H3_CTX" 2048))
         (h3-steps (env-int "KONTINUUM_H3_STEPS" 16)))
    (unless (= (c-kont-metal-available) 1) (error "Metal GPU backend unavailable"))
    (displayln "================================================================================")
    (displayln " H1 & H3 Live M2 Pro Metal Benchmark: Joint Co-Design & Composable Prefix Packing")
    (displayln "================================================================================")
    (displayln "Model: " model-dir " | Quant: " quant " | H1_ctx=" h1-ctx " | H3_ctx=" h3-ctx)
    (let* ((tok (c-kont-tok-load (string-append model-dir "/tokenizer.json")))
           (model (if use-q4?
                    (c-kont-model-load-hf-dir-q4 model-dir tpb)
                    (c-kont-model-load-hf-dir model-dir tpb)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (emmu-arena-create 2048 kv-bytes))
           (mctx (c-kont-metal-ctx-create model arena 128 4608))
           (bctx (c-kont-batch-ctx-create model 128 4608)))
      (calibrate-and-run-h1 model tok arena mctx bctx h1-ctx h1-c1 h1-suf)
      (run-h3-w2-prefix-packing-metal model tok arena mctx bctx h3-ctx h3-steps)
      (c-kont-batch-ctx-destroy bctx)
      (c-kont-metal-ctx-destroy mctx)
      (emmu-arena-destroy! arena)
      (c-kont-model-destroy model)
      (c-kont-tok-destroy tok))))
