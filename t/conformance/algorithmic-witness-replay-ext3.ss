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
