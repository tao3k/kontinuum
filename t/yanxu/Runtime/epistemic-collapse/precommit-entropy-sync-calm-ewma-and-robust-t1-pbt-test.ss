;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Zero-Lag Pre-Commit Silicon Entropy Sync, Calm-Accelerated
;;; Asymmetric Silicon Entropy EWMA, and Jitter-Robust B=1 t1 Filtering
;;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean` +
;;;  `precommit_entropy_sync_calm_ewma_and_robust_t1_spec.qnt`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/objects
                 DecodeJacobiLookaheadExports))

(export precommit-entropy-sync-calm-ewma-and-robust-t1-pbt-test)

(def precommit-entropy-sync-calm-ewma-and-robust-t1-pbt-test
  (test-suite "precommit-entropy-sync-calm-ewma-and-robust-t1"

    (test-case "Obligation 1: Zero-lag pre-commit sync and post-wave fallback are strictly mutually exclusive"
      (for-each
        (lambda (has-cb?)
          (for-each
            (lambda (exec?)
              (let* ((pre  (std-decoding-precommit-entropy-sync-dispatch has-cb? exec?))
                     (post (std-decoding-postwave-entropy-poll-required? pre))
                     (cnt  (fx+ (if pre 1 0) (if post 1 0))))
                (check (and pre post) => #f)
                (check cnt => 1)))
            '(#f #t)))
        '(#f #t))
      ;; Exported on Tier-1 Std.Decoding & JacobiLookahead feature object
      (check (procedure? (.@ DecodeJacobiLookaheadExports pb-attach-entropy-sync!)) => #t)
      (check (procedure? (.@ DecodeJacobiLookaheadExports postwave-entropy-poll-required?)) => #t)
      (check (eq? (.@ BpatGovernorDecodingProto. precommit-sync?) std-decoding-precommit-entropy-sync-dispatch) => #t)
      (check (eq? (.@ DflashDecodingProto. precommit-sync?) std-decoding-precommit-entropy-sync-dispatch) => #t))

    (test-case "Obligation 2: Zero-lag spike suppresses prefetch; calm recovery admits immediately"
      (for-each
        (lambda (tau2-m)
          (for-each
            (lambda (h-spike)
              ;; High surprisal spike updated pre-commit strictly suppresses prefetch launch
              (let ((h-next (std-decoding-silicon-entropy-ewma-next-mbits #t #t 400 h-spike)))
                (check (fx>= h-next h-spike) => #t)
                (check (std-decoding-prefetch-launch-admissible? #f #t h-next tau2-m) => #f)))
            '(3501 4200 6000))
          ;; Invalid sensor reading fails closed to 16000 mbits and suppresses prefetch
          (let ((h-inv (std-decoding-silicon-entropy-ewma-next-mbits #t #f 300 200)))
            (check h-inv => 16000)
            (check (std-decoding-prefetch-launch-admissible? #f #t h-inv tau2-m) => #f))
          ;; Calm recovery dropping <= 1750 mbits immediately admits non-preempted prefetch
          (for-each
            (lambda (h-calm)
              (check (std-decoding-prefetch-launch-admissible? #f #t h-calm tau2-m) => #t))
            '(0 300 1000 1400 1750)))
        '(1300 1400 1500 1650)))

    (test-case "Obligation 3: Calm-accelerated EWMA recovers in 2 calm waves while keeping 0-wave spike snap"
      ;; Exhaustive grid over spikes <= 6000 and calm tokens <= 300: 2 calm waves <= 1725 <= 1750!
      (for-each
        (lambda (prev)
          (for-each
            (lambda (h1)
              (for-each
                (lambda (h2)
                  (let* ((e1 (std-decoding-silicon-entropy-ewma-next-mbits #t #t prev h1))
                         (e2 (std-decoding-silicon-entropy-ewma-next-mbits #t #t e1 h2))
                         (leg (fxquotient (fx+ (fx* 3 prev) h1) 4)))
                    (check (fx<= e2 1725) => #t)
                    (when (fx>= prev (fx+ h1 4))
                      (check (fx< e1 leg) => #t))))
                '(0 150 300)))
            '(0 150 300)))
        '(2000 3500 4500 5000 6000))
      ;; Stateful entropy-tree-governor matches Tier-1 SSOT law across spikes, calm, mid, and invalid!
      (let ((gov (create-entropy-tree-governor 2380000000.0 #t #f)))
        ;; First valid seeds directly
        (check (fl< (flabs (fl- (entropy-governor-observe-silicon-entropy! gov 0.4) 0.4)) 1e-6) => #t)
        ;; Spike snaps in 0 waves
        (check (fl< (flabs (fl- (entropy-governor-observe-silicon-entropy! gov 5.0) 5.0)) 1e-6) => #t)
        ;; Wave 1 calm (0.2b): half-life -> 2.60b (vs legacy 3.80b!)
        (let ((e1 (entropy-governor-observe-silicon-entropy! gov 0.2)))
          (check (fl< (flabs (fl- e1 2.6)) 1e-6) => #t))
        ;; Wave 2 calm (0.2b): half-life -> 1.40b <= 1.75b (unblocks prefetch in 2 waves!)
        (let ((e2 (entropy-governor-observe-silicon-entropy! gov 0.2)))
          (check (fl< (flabs (fl- e2 1.4)) 1e-6) => #t))
        ;; Tier-2 prose (2.2b): preserves smooth 0.75/0.25 -> 0.75*1.4 + 0.25*2.2 = 1.60b
        (let ((e3 (entropy-governor-observe-silicon-entropy! gov 2.2)))
          (check (fl< (flabs (fl- e3 1.6)) 1e-6) => #t))
        ;; Invalid fails closed to 16.0
        (check (entropy-governor-observe-silicon-entropy! gov +nan.0) => 16.0)
        (check (entropy-governor-observe-silicon-entropy! gov -1.0) => 16.0)))

    (test-case "Obligation 4: Jitter-robust B=1 t1 filter prevents 2x..3x swap stutter from collapsing tau"
      ;; Exact first-wave zero-hardcode seed preserved
      (check (std-decoding-next-t1-us-ewma 22500 16500 0) => 16500)
      (check (fl< (flabs (fl- (entropy-governor-next-t1-ms-ewma 22.5 16.5 0) 16.5)) 1e-6) => #t)
      ;; >3x spike hard-rejected
      (check (std-decoding-next-t1-us-ewma 16500 55000 2) => 16500)
      (check (fl< (flabs (fl- (entropy-governor-next-t1-ms-ewma 16.5 55.0 2) 16.5)) 1e-6) => #t)
      ;; Normal [65%, 150%] band passes through bit-identically
      (check (std-decoding-robust-t1-obs-us 16500 18000 2) => 18000)
      (check (std-decoding-robust-t1-obs-us 16500 14000 2) => 14000)
      ;; 2.8x swap stutter (46.2ms vs 16.5ms) clamped to 1.50x (24.75ms) -> <= +10% single-wave EWMA shift!
      (let* ((nxt-us (std-decoding-next-t1-us-ewma 16500 46200 2))
             (nxt-ms (entropy-governor-next-t1-ms-ewma 16.5 46.2 2)))
        (check (fx<= nxt-us (fxquotient (fx* 16500 110) 100)) => #t)
        (check (fl<= nxt-ms (fl* 16.5 1.100001)) => #t)
        ;; Verify floor bound on low outlier
        (check (fx>= (std-decoding-next-t1-us-ewma 16500 500 2) (fxquotient (fx* 16500 92) 100)) => #t)
        (check (fl>= (entropy-governor-next-t1-ms-ewma 16.5 0.5 2) (fl* 16.5 0.92)) => #t)))))
