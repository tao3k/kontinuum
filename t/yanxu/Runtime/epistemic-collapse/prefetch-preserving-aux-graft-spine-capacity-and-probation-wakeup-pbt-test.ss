;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT Suite: Prefetch-Preserving Multi-Aux Graft Arbitration,
;;; Topological Tree Spine-Capacity Right-Censoring, Spine-Preserving Fork
;;; Allocation, Probation-Preserving Adaptive Eblk Wakeup, and Vectorized
;;; BF16 Ground Max-Chunk-4 Striping.
;;;
;;; Mirrors `PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` &
;;; `prefetch_preserving_aux_graft_spine_capacity_and_probation_wakeup_spec.qnt`.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter)

(export prefetch-preserving-aux-graft-spine-capacity-and-probation-wakeup-pbt-test)

(def prefetch-preserving-aux-graft-spine-capacity-and-probation-wakeup-pbt-test
  (test-suite "prefetch-preserving-aux-graft-spine-capacity-and-probation-wakeup"
    (test-case "Prefetch-preserving aux-graft arbitration eliminates sub-cap prefetch discards"
      ;; Sub-capacity aux MUST defer to live DFlash prefetch so DFlash ∪ aux graft in 1 wave
      (for-each
        (lambda (cap)
          (do ((an 1 (+ an 1))) ((>= an cap))
            (check (aux-preempt-dflash-admissible? an cap #t #t #t #t) => #f)
            (check (dflash-aux-preempt-admissible? an cap #t #t #t #t) => #f))
          ;; Full-capacity saturation (aux >= df-cap) ALWAYS solo-preempts at 0 GPU draft cost
          (check (aux-preempt-dflash-admissible? cap cap #t #t #t #t) => #t)
          (check (aux-preempt-dflash-admissible? (+ cap 2) cap #t #t #t #t) => #t))
        '(4 8 16))
      ;; Without live prefetch or during cooldown or when DFlash off, candidate preempts normally
      (check (aux-preempt-dflash-admissible? 4 8 #t #f #t #t) => #t)
      (check (aux-preempt-dflash-admissible? 4 8 #t #t #f #t) => #t)
      (check (aux-preempt-dflash-admissible? 4 8 #f #t #t #t) => #t)
      ;; Non-candidate never preempts
      (check (aux-preempt-dflash-admissible? 16 8 #t #t #t #f) => #f)
      ;; Monotonicity in aux length
      (for-each
        (lambda (pf)
          (for-each
            (lambda (not-cd)
              (do ((a1 0 (+ a1 1))) ((> a1 16))
                (do ((a2 a1 (+ a2 1))) ((> a2 16))
                  (when (aux-preempt-dflash-admissible? a1 8 #t pf not-cd #t)
                    (check (aux-preempt-dflash-admissible? a2 8 #t pf not-cd #t) => #t)))))
            '(#f #t)))
        '(#f #t)))

    (test-case "Topological tree spine-capacity right-censoring and lock-in zero-fork spine depth"
      ;; Pure spine identity
      (do ((pn 0 (+ pn 1))) ((> pn 16))
        (check (tree-spine-capacity pn 0) => pn)
        (check (dflash-tree-spine-capacity pn 0) => pn))
      ;; Valid forked trees: exact spine capacity = propN - brCnt, right-censoring sound!
      (for-each
        (lambda (spec)
          (let* ((pn (car spec))
                 (br (cadr spec))
                 (exp-sc (caddr spec))
                 (sc (tree-spine-capacity pn br)))
            (check sc => exp-sc)
            (check (dflash-tree-spine-capacity pn br) => exp-sc)
            ;; 100%-spine-accepted wave achieves full right-censored 0.95 MLE!
            (check (dflash-right-censored-emp-p sc sc) => 0.95)
            ;; Decoupled Frechet calibration recognizes 100%-spine acceptance as right-censored!
            (when (>= sc 3)
              (check (> (dflash-update-decoupled-frechet-cal-q16 65536 sc 3.0 sc) 65536) => #t))))
        '((8 1 7) (8 2 6) (8 3 5) (6 1 5) (4 1 3) (16 2 14)))
      ;; Antitone in branch count and bounded in [2, propN]
      (do ((pn 2 (+ pn 1))) ((> pn 16))
        (do ((b1 0 (+ b1 1))) ((> b1 pn))
          (let ((sc1 (tree-spine-capacity pn b1)))
            (check (and (>= sc1 2) (<= sc1 pn)) => #t)
            (do ((b2 b1 (+ b2 1))) ((> b2 pn))
              (check (<= (tree-spine-capacity pn b2) sc1) => #t)))))
      ;; Spine-preserving max forks: 0 at >= 850, 1 at 650..849, 2 at < 650, antitone!
      (check (spine-preserving-max-forks 950 #t) => 0)
      (check (spine-preserving-max-forks 850 #t) => 0)
      (check (spine-preserving-max-forks 849 #t) => 1)
      (check (spine-preserving-max-forks 650 #t) => 1)
      (check (spine-preserving-max-forks 649 #t) => 2)
      (check (spine-preserving-max-forks 200 #t) => 2)
      (check (spine-preserving-max-forks 200 #f) => 0)
      (check (dflash-spine-preserving-max-forks 850 #t) => 0)
      (do ((p1 0 (+ p1 50))) ((> p1 1000))
        (do ((p2 p1 (+ p2 50))) ((> p2 1000))
          (check (<= (spine-preserving-max-forks p2 #t)
                     (spine-preserving-max-forks p1 #t)) => #t)))
      ;; Live `dflash-build-entropy-tree!` + `tree-spine-capacity` integration:
      ;; verifies exact spine capacity `vn - br` on live built DFlash trees!
      (let* ((bd 8)
             (ht (make-u32vector (* bd 2) 0))
             (hm (make-f32vector (* bd 4) 0.0))
             (ot (make-s32vector 16 0))
             (op (make-s32vector 16 -1)))
        (do ((r 1 (+ r 1))) ((>= r bd))
          (u32vector-set! ht (* r 2) (+ 100 r))
          (u32vector-set! ht (+ (* r 2) 1) (+ 200 r))
          (f32vector-set! hm (* r 4) 0.88)
          (f32vector-set! hm (+ (* r 4) 1) 0.11))
        (let-values (((vn br _el)
                      (dflash-build-entropy-tree! 42 ht hm bd ot op 8 2.0 18.0
                        (lambda (b) (cond ((<= b 2) 1.2) ((<= b 4) 1.6) (else 2.0)))
                        #t #f 0.02 0.60 1.0 65536 #f #t #f 0.88 75366)))
          (check vn => 8)
          (check (<= br 2) => #t)
          (check (tree-spine-capacity vn br) => (- vn br)))))

    (test-case "Probation-preserving adaptive eblk wakeup eliminates double-eblk storms and ladder resets"
      ;; Adaptive calm entropy ceiling: 900 on initial pause, 650 on deep backoff (>= 6)
      (check (inram-eblk-wakeup-h-cap 0) => 900)
      (check (inram-eblk-wakeup-h-cap 3) => 900)
      (check (inram-eblk-wakeup-h-cap 6) => 650)
      (check (inram-eblk-wakeup-h-cap 12) => 650)
      (check (dflash-inram-eblk-probation-wakeup? 3 3 #t 900) => #t)
      (check (dflash-inram-eblk-probation-wakeup? 6 6 #t 900) => #f)
      (check (dflash-inram-eblk-probation-wakeup? 6 6 #t 650) => #t)
      (check (dflash-inram-eblk-probation-wakeup? 0 3 #t 300) => #f)
      (check (dflash-inram-eblk-probation-wakeup? 3 3 #f 300) => #f)
      ;; Probation wakeup + immediate failed canary escalates in 1 wave (never 2 waves, never resets ladder!)
      (for-each
        (lambda (spec)
          (let* ((cur-b (car spec))
                 (exp-next (cadr spec)))
            (let-values (((wp wc wb) (dflash-inram-eblk-probation-wakeup-state 0 cur-b)))
              (check wp => 0)
              (check (>= wc 1) => #t)
              (check wb => cur-b)
              ;; Failed canary escalates immediately in 1 wave!
              (let-values (((nc np ncur) (dflash-inram-eblk-backoff-next #t wc wb)))
                (check nc => 0)
                (check np => exp-next)
                (check ncur => exp-next))
              ;; Succeeded canary resets cleanly to (0, 0, 0)!
              (let-values (((nc2 np2 ncur2) (dflash-inram-eblk-backoff-next #f wc wb)))
                (check nc2 => 0)
                (check np2 => 0)
                (check ncur2 => 0)))))
        '((3 6) (6 12) (12 12))))

    (test-case "BF16 V4 ground max-chunk-4 striping selects NR=2 chunks and preserves fallback"
      (check (bf16-ground-max-chunk #t 16896) => 4)
      (check (bf16-ground-max-chunk #t 2816) => 4)
      (check (dflash-bf16-ground-max-chunk #t 16896) => 4)
      (check (bf16-ground-max-chunk #f 16896) => 8)
      (check (bf16-ground-max-chunk #t 0) => 8)
      (check (bf16-ground-max-chunk #t 63) => 8))

    (test-case "Yuanxu Std.Decoding exports expose all laws cleanly"
      (let ((ex (.@ (.@ Decoding core) exports)))
        (check ((.@ ex aux-preempt-dflash?) 4 8 #t #t #t #t) => #f)
        (check ((.@ ex tree-spine-capacity) 8 2) => 6)
        (check ((.@ ex spine-max-forks) 850 #t) => 0)
        (check ((.@ ex eblk-wakeup-h-cap) 6) => 650)
        (check ((.@ ex eblk-probation-wakeup?) 6 6 #t 650) => #t)
        (check ((.@ ex bf16-ground-max-chunk) #t 16896) => 4)))))
