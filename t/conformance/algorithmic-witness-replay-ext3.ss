;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Third modular extension included by `t/conformance/algorithmic-witness-replay.ss`
;;; (Witnesses #49+: diamond-suffix salvage, MoE spine shaper, suffix automaton
;;; drafter, and long-horizon resumable coordinator refutation handlers).

;; Witness #49 (`diamond-suffix-salvage`):
;; Naive DFS visits shared root 5x and enables approx KV reuse whenever cosine >= thresh,
;; ignoring `strict-zero-ulp? = #t`. Real C4 composer visits root strictly once (`1`),
;; forces `reuse-shifted-state? = #f` under strict 0-ULP, and computes exact RoPE delta.
(def (replay-diamond-suffix-naive-dfs-and-approx-zero-ulp wit)
  (let* ((cos-m   (jint (jref wit "cosineMilli")))
         (thr-m   (jint (jref wit "cosineThreshMilli")))
         (old-len (jint (jref wit "oldSpanLen")))
         (new-len (jint (jref wit "newSpanLen")))
         (budget  (jint (jref wit "waveBudget")))
         (cos-f   (/ (exact->inexact cos-m) 1000.0))
         (thr-f   (/ (exact->inexact thr-m) 1000.0))
         (rec     (capture-hot-suffix '(10 20 30 40 50) 1 99 10 1 old-len new-len cos-f))
         (ctx     (make-diamond-wave-context
                    backend-id: "cpu"
                    wave-budget: budget
                    anchor-pos: 20
                    max-seq: 128
                    strict-zero-ulp?: #t
                    allow-approx-state?: #t
                    cosine-thresh: thr-f
                    hot-suffix: rec
                    forced-skeleton-tokens: '(40 60)
                    neural-tokens: '(70 80)))
         (res     (.call DiamondWaveComposer. .compose-wave ctx))
         (splan   (.@ res salvage-plan))
         (visits  (.@ res diamond-root-visits))
         (reuse?  (.@ res reuse-shifted-state?))
         (delta   (salvage-graft-plan-rope-delta-pos splan)))
    (if (and (fx= visits 1)
             (not reuse?)
             (fx= delta (fx- new-len old-len))
             (fx<= (.@ res wave-len) budget))
      (begin
        (displayln "[WITNESS-REJECTED] diamond-suffix-salvage enforced C4 single-root="
                   visits " strict-0ulp-reuse=" reuse? " rope-delta=" delta)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] visits=" visits " reuse=" reuse? " delta=" delta)
        (exit 0)))))

;; Witness #50 (`moe-spine-shaper`):
;; Naive wide-fork MoE drafter exceeds U<=8 distinct-expert union cap and loses to B=1;
;; real `moe-spine-shaper` strictly enforces `U <= 8` and rejects non-profitable wide unions.
(def (replay-moe-spine-naive-wide-fork-union-blowup wit)
  (let* ((t-draft (jint (jref wit "tDraft")))
         (t-dense (jint (jref wit "tDense")))
         (c-exp   (jint (jref wit "cExp")))
         (top-k   (jint (jref wit "topK")))
         (u-cap   (jint (jref wit "unionCap")))
         (u-wide  (jint (jref wit "naiveWideUnion")))
         (k-acc   (jint (jref wit "kAcc")))
         (sh      (create-moe-spine-shaper #t top-k 64 u-wide 4 2 16.0))
         (toks    (make-s32vector 16 -1))
         (pars    (make-s32vector 16 -1))
         (efn     (lambda (depth tok is-fork?)
                    (cond
                      ((= depth 0) '(0 1 2 3))
                      ((not is-fork?) (list (+ 3 depth)))
                      ((= tok 500) '(50 51 52 53))
                      (else '(0 1)))))
         (beats-cap?  (moe-spine-beats-b1? t-draft t-dense c-exp top-k u-cap k-acc))
         (beats-wide? (moe-spine-beats-b1? t-draft t-dense c-exp top-k u-wide k-acc)))
    (let-values (((n u) (moe-spine-shape-tree!
                          sh 100 '(101 102 103 104) '((0 . 500) (0 . 201)) 16 toks pars efn)))
      (if (and (fx= (moe-spine-shaper-union-budget sh) u-cap)
               (fx<= u u-cap)
               (fx> (moe-spine-shaper-union-caps-enforced sh) 0)
               beats-cap?
               (not beats-wide?))
        (begin
          (displayln "[WITNESS-REJECTED] moe-spine-shaper clamped U=" u
                     "<=cap=" u-cap " caps-enforced=" (moe-spine-shaper-union-caps-enforced sh)
                     " beats-cap=" beats-cap? " beats-wide=" beats-wide? " nodes=" n)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] u=" u " beats-cap=" beats-cap? " beats-wide=" beats-wide?)
          (exit 0))))))

;; Witness #51 (`suffix-automaton-drafter`):
;; Naive short-match / unmerged-trie drafter emits stale 2-gram continuation `88` and
;; duplicates shared prefix `30` in the speculative tree; real `suffix-automaton`
;; selects longest 4-gram match `77`, enforces `min-n-floor`, and deduplicates trie prefixes.
(def (replay-suffix-automaton-naive-short-match-and-dup-trie wit)
  (let* ((long-n   (jint (jref wit "longMatchLen")))
         (floor-n  (jint (jref wit "minNFloor")))
         (shared-t (jint (jref wit "sharedPrefixToken")))
         (long-t   (jint (jref wit "longContTok")))
         (short-t  (jint (jref wit "shortContTok")))
         (sd       (make-suffix-drafter 2 8 256))
         (out      (make-s32vector 4 -1))
         (toks     (make-s32vector 16 -1))
         (pars     (make-s32vector 16 -1)))
    (suffix-drafter-ingest-list! sd
      (list 5 6 10 20 long-t 78 99 98 10 20 short-t 89 5 6 10 20))
    (let* ((k-long  (suffix-drafter-propose-into! sd 2 out 0 0))
           (got-n   (suffix-drafter-last-match-len sd))
           (got-tok (s32vector-ref out 0))
           (k-floor (suffix-drafter-propose-into! sd 2 out 0 floor-n)))
      (suffix-drafter-reset! sd)
      (suffix-drafter-ingest-list! sd
        (list 10 20 shared-t 40 50 10 20 shared-t 40 60 10 20))
      (let* ((n-tree (suffix-drafter-propose-tree sd 20 12 2 toks pars))
             (shared-root-cnt
               (let lp ((i 1) (c 0))
                 (if (fx>= i n-tree) c
                   (lp (fx+ i 1)
                       (if (and (fx= (s32vector-ref pars i) 0)
                                (fx= (s32vector-ref toks i) shared-t))
                         (fx+ c 1) c))))))
        (if (and (fx> k-long 0)
                 (fx= got-n long-n)
                 (fx= got-tok long-t)
                 (not (fx= got-tok short-t))
                 (fx= k-floor 0)
                 (fx= shared-root-cnt 1))
          (begin
            (displayln "[WITNESS-REJECTED] suffix-automaton picked longest-match n=" got-n
                       " tok=" got-tok " rejected floor=" floor-n " deduped-shared=" shared-root-cnt)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] got-n=" got-n " got-tok=" got-tok
                       " k-floor=" k-floor " shared-cnt=" shared-root-cnt)
            (exit 0)))))))

;; Witness #52 (`long-horizon-resumable-coordinator`):
;; Naive coordinator admits stale speculative branch commits (M8) and stale dirty-cone
;; commits (M9) while leaking milestones across crashes; real 6-plane coordinator
;; blocks M8/M9 stale probes with zero dead reads, zero lost milestones, and bounded drift.
(def (replay-long-horizon-resumable-naive-stale-branch-and-drift wit)
  (let* ((h         (jint (jref wit "horizonSteps")))
         (max-drift (jint (jref wit "maxAllowedPeakDrift")))
         (max-slots (jint (jref wit "maxResumeSlots")))
         (rt        (make-lh-resumable-runtime))
         (s         (lh-rt-run-stress-workload! rt h))
         (aget      (lambda (k) (cdr (assq k s))))
         (peak      (aget 'peak-drift))
         (dead      (aget 'dead-reads))
         (lost      (aget 'resume-lost-milestones))
         (corrupt   (aget 'resume-corrupt-recoveries))
         (slots     (aget 'resume-active-slots))
         (leaks     (aget 'branch-leaks))
         (stale-w   (aget 'world-stale-commits))
         (m8-blk    (aget 'm8-rejected-stale))
         (m9-blk    (aget 'm9-blocked-stale)))
    (if (and (fx<= peak max-drift)
             (fx<= slots max-slots)
             (fx= dead 0)
             (fx= lost 0)
             (fx= corrupt 0)
             (fx= leaks 0)
             (fx= stale-w 0)
             (fx> m8-blk 0)
             (fx> m9-blk 0))
      (begin
        (displayln "[WITNESS-REJECTED] long-horizon-resumable-coordinator blocked m8=" m8-blk
                   " m9=" m9-blk " peak-drift=" peak " lost=" lost " leaks=" leaks)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] peak=" peak " dead=" dead " lost=" lost
                   " m8=" m8-blk " m9=" m9-blk)
        (exit 0)))))

;; Witness #53 (`interval-pruner`):
;; Naive inward-rounded FP16 bounds drop sub-ULP key mass and naive 1x perturbation
;; margin skips attention verification when `logit_top - logit_second <= 2 * max_perturb`;
;; real `interval-pruner.ss` outward-rounds `[K_min, K_max]` and enforces `> 2 * max_perturb`.
(def (replay-interval-pruner-naive-inward-and-margin wit)
  (let* ((sub-milli (jint (jref wit "subUlpKeyValMilli")))
         (th-milli  (jint (jref wit "thresholdMilli")))
         (ltop      (fl/ (exact->inexact (jint (jref wit "logitTopMilli"))) 1000.0))
         (lsec      (fl/ (exact->inexact (jint (jref wit "logitSecondMilli"))) 1000.0))
         (mpert     (fl/ (exact->inexact (jint (jref wit "maxPerturbMilli"))) 1000.0))
         (dom       (jint (jref wit "weaverDomain")))
         (sub-val   (fl/ (exact->inexact sub-milli) 10000.0))
         (thresh    (fl/ (exact->inexact th-milli) 1000.0))
         (slab      (interval-pruner-create 3 8))
         (keys      (make-f32vector 8 sub-val))
         (q         (make-f32vector 8 1.0))
         (kept      (make-u32vector 3 99))
         (st        (make-u32vector 5 0)))
    (interval-pruner-build-block! slab 0 keys 1 dom 0)
    (interval-pruner-build-block! slab 1 keys 1 dom 0)
    (interval-pruner-build-block! slab 2 keys 1 dom 0)
    (let* ((kmax      (f32vector-ref (interval-pruner-slab-k-max-f32 slab) 8))
           (rc        (interval-pruner-prune! slab q 3 dom 1 1 thresh kept st))
           (pruned    (u32vector-ref st 3))
           (kept-cnt  (u32vector-ref st 2))
           (cert      (margin-safe-attention-certify ltop lsec mpert)))
      (if (and (fx= rc 1)
               (fl>= kmax sub-val)
               (fx= pruned 0)
               (fx= kept-cnt 3)
               (eq? cert 'audit-full-ulp))
        (begin
          (displayln "[WITNESS-REJECTED] interval-pruner outward-rounded kmax=" kmax
                     " >= " sub-val " kept=" kept-cnt " pruned=" pruned " cert=" cert)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] rc=" rc " kmax=" kmax " pruned=" pruned " cert=" cert)
          (exit 0))))))

;; Witness #54 (`utf-bpe-normalizer`):
;; Naive stateless byte masking admits ASCII tokens while UTF-8 continuation debt > 0,
;; and naive 1-byte emission fails maximal-munch coalescing; real `utf-bpe-normalizer.ss`
;; rejects mid-UTF-8 debt violations and coalesces `"abc"` to a single token id.
(def (replay-utf-bpe-naive-mid-utf8-and-unbounded-coalesce wit)
  (let* ((debt      (jint (jref wit "prevDebt")))
         (ascii-id  (jint (jref wit "asciiTokId")))
         (cont-id   (jint (jref wit "contTokId")))
         (coal-id   (jint (jref wit "coalescedTokId")))
         (raw-cnt   (jint (jref wit "rawTokenCount")))
         (vocab     (vector
                      (u8vector 97)             ;; 0: "a"
                      (u8vector 98)             ;; 1: "b" (ASCII, lead=0)
                      (u8vector 99)             ;; 2: "c"
                      (u8vector #xB8)           ;; 3: 1 UTF-8 cont byte
                      (u8vector 97 98 99)))     ;; 4: "abc"
         (ptbl      (build-utf8-phase-table vocab))
         (atlas     (build-flat-vocab-atlas vocab 16))
         (ascii-ok? (utf8-phase-valid-token? ptbl debt ascii-id))
         (cont-ok?  (utf8-phase-valid-token? ptbl debt cont-id)))
    (let-values (((masked n-masked) (mask-draft-probs-utf8 (vector 0.2 0.2 0.2 0.2 0.2) ptbl debt))
                 ((toks ok?)        (flat-vocab-maximal-munch-coalesce atlas (u8vector 97 98 99))))
      (if (and (not ascii-ok?)
               cont-ok?
               (fx= (vector-ref masked ascii-id) 0)
               (fx>= n-masked 4)
               ok?
               (equal? toks (list coal-id))
               (fx< (length toks) raw-cnt))
        (begin
          (displayln "[WITNESS-REJECTED] utf-bpe-normalizer rejected ASCII at debt=" debt
                     " masked=" n-masked " coalesced=" toks)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] ascii-ok=" ascii-ok? " cont-ok=" cont-ok?
                     " toks=" toks)
          (exit 0))))))

;; Witness #55 (`quant-codecs`):
;; Naive FP8 packing turns finite overflow `500.0` into NaN `0x7F` and unclamped MXFP4
;; E8M0 exponent (`raw_exp=130 -> 257/255`) emits the OCP NaN sentinel; real `quant-codecs.ss`
;; saturates FP8 finite overflows to `0x7E` (`448.0`) and clamps MXFP4 E8M0 to `<= 252`.
(def (replay-quant-codecs-naive-nan-overflow-and-e8m0 wit)
  (let* ((ov-in    (exact->inexact (jint (jref wit "fp8OverflowInput"))))
         (max-code (jint (jref wit "fp8MaxFiniteCode")))
         (nan-code (jint (jref wit "fp8NanCode")))
         (mx-e8m0  (jint (jref wit "mxfp4MaxBiasedCode")))
         (nan-sent (jint (jref wit "mxfp4NanSentinel")))
         (packed   (fp8-e4m3-pack ov-in))
         (nan-pack (fp8-e4m3-pack +nan.0))
         (deq-ov   (fp8-e4m3-dequant packed))
         (src      (make-f32vector 32 0.0))
         (pkt      (make-u8vector 17 0))
         (deq      (make-f32vector 32 0.0)))
    (f32vector-set! src 0 3.0e38)
    (let* ((rc (mxfp4-quantize-dequant-f32! src pkt deq 1))
           (e8 (u8vector-ref pkt 0)))
      (if (and (fx= packed max-code)
               (not (fx= packed nan-code))
               (fx= nan-pack nan-code)
               (flfinite? deq-ov)
               (fx= rc 1)
               (fx<= e8 mx-e8m0)
               (not (fx= e8 nan-sent))
               (flfinite? (f32vector-ref deq 0)))
        (begin
          (displayln "[WITNESS-REJECTED] quant-codecs saturated fp8=" packed
                     " (nan=" nan-pack ") and clamped mxfp4-e8m0=" e8 " < " nan-sent)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] packed=" packed " e8=" e8 " rc=" rc)
          (exit 0))))))

;; Witness #56 (`moe-exfold-tripath`):
;; Naive ExFold folds Protected Spine N tokens, overflows `max-fold-fanin`, and continues
;; folding under Audit0ULP (`tau-fold-bps == 0`); real `moe-exfold-tripath.ss` keeps
;; protected tokens cold, enforces `max_fanin_seen <= max-fold-fanin`, and folds 0 at `tau=0`.
(def (replay-moe-exfold-naive-spine-fold-and-fanin wit)
  (let* ((tau      (jint (jref wit "tauFoldBps")))
         (max-fi   (jint (jref wit "maxFoldFanin")))
         (prot-tok (jint (jref wit "protectedTok")))
         (hot-exp  (jint (jref wit "hotExpert")))
         (loss-bps (jint (jref wit "lossBps")))
         (spine    (make-protected-spine-mask (list prot-tok)))
         (tbl      (make-exfold-table
                     (list (list 0 10 hot-exp 9500 loss-bps)
                           (list 0 11 hot-exp 9500 loss-bps)
                           (list 0 12 hot-exp 9500 loss-bps))))
         (routes   (list (list 0 prot-tok 10 7000)
                         (list 0 2 10 6000)
                         (list 0 3 11 6000)
                         (list 0 4 12 6000)))
         (r-act    (make-tripath-moe-router tbl tau-fold-bps: tau max-fold-fanin: max-fi))
         (r-zero   (make-tripath-moe-router tbl tau-fold-bps: 0 max-fold-fanin: max-fi))
         (res      (.call r-act .route-prefill routes spine (list hot-exp)))
         (res0     (.call r-zero .route-prefill routes spine (list hot-exp)))
         (p-cold   (hash-get res "protected_cold_count"))
         (mx-fi    (hash-get res "max_fanin_seen"))
         (fi-blk   (hash-get res "fanin_blocks_count"))
         (z-fold   (hash-get res0 "exfold_count")))
    (if (and (fx= p-cold 1)
             (fx<= mx-fi max-fi)
             (fx> fi-blk 0)
             (fx= z-fold 0))
      (begin
        (displayln "[WITNESS-REJECTED] moe-exfold-tripath kept protected=" p-cold
                   " capped max-fanin=" mx-fi "<=" max-fi " blocks=" fi-blk " audit0ulp-folds=" z-fold)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] p-cold=" p-cold " mx-fi=" mx-fi
                   " fi-blk=" fi-blk " z-fold=" z-fold)
        (exit 0)))))
