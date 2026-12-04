;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XIX-1 (ADR-0070) End-to-End True-SMP Trinity Integration Suite:
;;; Composes ALL THREE Beyond-PolyStrata runtime subsystems live across Gambit True-SMP:
;;;   1. SRFI-230 Lock-Free Packed CAS Dual-Slot Async Pipeline (`server/dual-slot-pipeline.ss`)
;;;      + Supervised Lane-A GPU Actor & Lane-B Prep/Retire Actor
;;;   2. Predictive 3-Tier Router-Lookahead MoE Strata Cache (`server/moe-strata-cache.ss`)
;;;      + `MoE-Lookahead-Actor`
;;;   3. Depth-Parallel Zero-Clone Speculative Tree (`server/spec-tree-actors.ss`)
;;;      + 4-Worker `Spec-Tree-Actor-Pool` + SRFI-226 Deep Algebraic Effects

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/server/effect-handlers
        :tao3k/kontinuum/server/moe-strata-cache
        :tao3k/kontinuum/server/spec-tree-actors
        :tao3k/kontinuum/server/dual-slot-pipeline)

(export stage19-dual-slot-trinity-pipeline-test)

(def stage19-dual-slot-trinity-pipeline-test
  (test-suite "Stage XIX-1: Dual-Slot Async SRFI-226 x SRFI-230 x Gerbil Actor End-to-End Trinity Pipeline"
    (test-case "SRFI-230 Packed Pipeline Word Bijection (Lean Theorem 2)"
      (for-each
        (lambda (st)
          (for-each
            (lambda (slot)
              (for-each
                (lambda (ep)
                  (let ((w (pipe-pack-word st slot ep)))
                    (check (pipe-word-state w) => st)
                    (check (pipe-word-slot w)  => slot)
                    (check (pipe-word-epoch w) => ep)))
                '(0 1 42 65535)))
            '(0 1)))
        '(0 1 2 3 4)))

    (test-case "8-Wave Overlapped Dual-Slot Pipeline Composing MoE-Lookahead-Actor + 4-Actor Spec-Tree + SRFI-226 Effects"
      (let* ((eb (* 32 1024 1024))
             (strata (create-moe-strata-table 2 64 eb (* 8 eb) (* 8 eb)))
             (moe-actor (spawn-moe-lookahead-actor! strata))
             (tree-pool (spawn-spec-tree-actor-pool! 4))
             (pipe (start-dual-slot-actors! (create-dual-slot-pipeline)))
             (ovl-effects (make-atomic-fxbox 0))
             (tree-effects (make-atomic-fxbox 0))
             (branches '((1001 1002 1003 1004 1005)
                         (1101 1102 1103 1104 1105)
                         (1201 1202 1203 1204 1205))))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'dual-slot-wave-overlapped
                  (lambda (_payload ek)
                    (atomic-fxbox-fetch-add! ovl-effects 1 (memory-order relaxed))
                    (resume-effect-k! ek (void))))
            (cons 'spec-tree-ready
                  (lambda (_payload ek)
                    (atomic-fxbox-fetch-add! tree-effects 1 (memory-order relaxed))
                    (resume-effect-k! ek (void)))))
          (lambda ()
            (let ((res
                   (dual-slot-run-overlapped-waves!
                     pipe 8
                     ;; Lane-B CPU Prep: build 16-node 3-branch tree across 4 SMP Actors
                     ;; AND prefetch predicted Top-4 MoE experts via MoE-Lookahead-Actor!
                     (lambda (slot wave-idx)
                       (let* ((base-e (fx* (fxand wave-idx 3) 4))
                              (pred (vector base-e (fx+ base-e 1) (fx+ base-e 2) (fx+ base-e 3)))
                              (c-pin (moe-lookahead-prefetch-async moe-actor 0 pred)))
                         (let-values (((f max-d) (build-spec-tree-parallel! tree-pool (fx+ 100 wave-idx) branches 16)))
                           (completion-wait! c-pin)
                           (vector slot wave-idx f max-d pred))))
                     ;; Lane-A GPU Exec: verify wave hits 100% lookahead Hot experts (0 cold stalls!)
                     ;; and extract 6-token winning tree path vs 1-token linear baseline!
                     (lambda (slot payload)
                       (let* ((p-slot (vector-ref payload 0))
                              (wave-idx (vector-ref payload 1))
                              (f (vector-ref payload 2))
                              (pred (vector-ref payload 4))
                              (ts (spec-tree-frontier-tokens f))
                              (target-next (make-vector 16 7777)))
                         (check p-slot => slot)
                         (let-values (((hits stalls) (moe-strata-record-wave! strata 0 pred)))
                           (check hits => 4)
                           (check stalls => 0))
                         (let* ((first-child-tok (vector-ref ts 1))
                                (win-base (if (fx= first-child-tok 1201) 1101 1201))
                                (win-last (fx+ win-base 4)))
                           (vector-set! target-next 0 win-base)
                           (let lp ((i 1))
                             (when (fx< i 16)
                               (let ((tok (vector-ref ts i)))
                                 (cond
                                  ((and (fx>= tok win-base) (fx< tok win-last))
                                   (vector-set! target-next i (fx+ tok 1)))
                                  ((fx= tok win-last)
                                   (vector-set! target-next i (fx+ 5000 wave-idx)))))
                               (lp (fx+ i 1)))))
                         (let-values (((_win _path committed lin-acc)
                                       (spec-tree-extract-winning-path f target-next)))
                           (vector wave-idx (length committed) lin-acc pred))))
                     ;; Lane-B Retire: unpin epoch experts cleanly
                     (lambda (_slot out)
                       (moe-strata-unpin-lookahead! strata 0 (vector-ref out 3))
                       (cons (vector-ref out 1) (vector-ref out 2))))))
              (check (length res) => 8)
              ;; Every wave achieved 6 verified tokens vs 1 linear baseline (6x dominance!)
              (for-each (lambda (pair)
                          (check (car pair) => 6)
                          (check (cdr pair) => 1))
                        res)
              ;; 7 overlapped waves across 8 total waves, monotonic SRFI-230 epoch!
              (check (atomic-fxbox-ref ovl-effects (memory-order acquire)) => 7)
              (check (dual-slot-pipeline-slot-state pipe 0) => +SLOT-IDLE+)
              (check (dual-slot-pipeline-slot-state pipe 1) => +SLOT-IDLE+)
              (check (fx>= (dual-slot-pipeline-epoch pipe) 24) => #t)
              (let ((pt (dual-slot-pipeline-telemetry))
                    (ms (moe-strata-stats strata)))
                (check (fx>= (hash-ref pt "waves_completed") 8) => #t)
                (check (fx>= (hash-ref pt "overlapped_waves") 7) => #t)
                (check (hash-ref ms "lookahead_hits") => 32)
                (check (hash-ref ms "reactive_cold_stalls") => 0)))))
        ;; Zero-leak supervised teardown (Lean Theorem 5)
        (moe-strata-reclaim-unpinned! strata)
        (let ((ms (moe-strata-stats strata)))
          (check (hash-ref ms "hot_count") => 0)
          (check (hash-ref ms "warm_count") => 0)
          (check (hash-ref ms "pinned_hot") => 0))
        (stop-dual-slot-actors! pipe)
        (stop-spec-tree-actor-pool! tree-pool)
        (check (stop-moe-lookahead-actor! moe-actor) => 'stopped)))))
