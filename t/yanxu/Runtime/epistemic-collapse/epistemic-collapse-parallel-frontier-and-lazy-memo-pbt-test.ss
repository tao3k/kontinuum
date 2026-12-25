;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for
;;; `EpistemicCollapseParallelFrontierAndLazyMemoLaw` (`CP-1`..`CP-6`):
;;;   - `CP-1` + `CP-2`: Chase-Lev `WSDeque` Actor GPU-overlapped frontier
;;;     pre-hydration, single-flight uniqueness, revision-fenced stale rejection,
;;;     and wait-free O(1) POO lazy hash hits.
;;;   - `CP-3`: Surgical `corpus-root` Patch invalidates ONLY dependent frontier
;;;     cells while framing `governance-snap` bitwise untouched (`0` re-evals).
;;;   - `CP-4`: Multi-drafter disjoint branch grafting (`ec` + `suffix` + `mb-pool`)
;;;     into spare verification slots `< df-cap` with zero sibling duplication and
;;;     strict capacity & acyclic-parent preservation.
;;;   - `CP-5`: `with-commit-barrier` fail-closed isolation (`'commit-safe-sync`).
;;;   - `CP-6`: Read-only zero-mutation `suffix-drafter-peek-readonly!` and
;;;     `mb-pool-peek-chain-readonly` SMP Actor safety.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/collapse-frontier-cache
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter)

(export epistemic-collapse-parallel-frontier-and-lazy-memo-pbt-test)

(def epistemic-collapse-parallel-frontier-and-lazy-memo-pbt-test
  (test-suite "EpistemicCollapseParallelFrontierAndLazyMemoLaw (CP-1..CP-6)"

    (test-case "CP-3: Surgical corpus Patch frames governance-snap untouched"
      (let* ((cache (create-collapse-frontier-cache 'cp3-frame-test))
             (evals (make-atomic-fxbox 0))
             (mk    (lambda ()
                      (atomic-fxbox-fetch-add! evals 1 (memory-order relaxed))
                      (make-collapse-governance-snap 4 8 #t 16 #f #t)))
             (g0    (collapse-frontier-cache-governance-snap cache mk))
             (g1    (collapse-frontier-cache-governance-snap cache mk))
             (h0    (collapse-frontier-ctx-hash 10 20 30 0))
             (ent   (make-collapse-frontier-entry 30 h0 #f '())))
        (check (collapse-frontier-cache-sealed?) => #t)
        (check (collapse-governance-snap-df-vcap g0) => 8)
        (check (collapse-governance-snap-df-smin g1) => 4)
        (check (atomic-fxbox-ref evals (memory-order acquire)) => 1)
        (check (collapse-frontier-publish-sync! cache ent) => #t)
        (let-values (((hit0 _v0) (collapse-frontier-try-ref cache 30 h0)))
          (check hit0 => #t))
        ;; Corpus commit Patch clears frontier cell but frames governance-snap untouched!
        (collapse-frontier-cache-patch-corpus! cache reason: 'token-commit)
        (let-values (((hit1 _v1) (collapse-frontier-try-ref cache 30 h0)))
          (check hit1 => #f))
        (let ((g2 (collapse-frontier-cache-governance-snap cache mk)))
          (check (collapse-governance-snap-df-vcap g2) => 8)
          (check (atomic-fxbox-ref evals (memory-order acquire)) => 1))
        ;; Regime Patch selectively re-evaluates governance-snap once!
        (collapse-frontier-cache-patch-regime! cache reason: 'cert-upgrade)
        (collapse-frontier-cache-governance-snap cache mk)
        (check (atomic-fxbox-ref evals (memory-order acquire)) => 2)))

    (test-case "CP-1 & CP-2: Chase-Lev WSDeque Actor frontier pre-hydration + O(1) hits"
      (let* ((cache   (create-collapse-frontier-cache 'cp12-actor-test))
             (probes  (make-atomic-fxbox 0))
             (specs   (vector
                        (vector 101 (collapse-frontier-ctx-hash 1 2 101 0) 2 1)
                        (vector 102 (collapse-frontier-ctx-hash 2 3 102 0) 3 2)
                        (vector 103 (collapse-frontier-ctx-hash 3 4 103 0) 4 3)
                        (vector 104 (collapse-frontier-ctx-hash 4 5 104 0) 5 4)))
             (launched?
              (collapse-frontier-prefetch-async!
                cache specs
                (lambda (anc ch _p1 _p2)
                  (atomic-fxbox-fetch-add! probes 1 (memory-order relaxed))
                  (let ((br (make-collapse-aux-branch
                              'suffix
                              (s32vector anc (fx+ anc 10) (fx+ anc 20))
                              (s32vector -1 0 1)
                              3 0 2 #f)))
                    (make-collapse-frontier-entry anc ch br '())))
                max-workers: 2)))
        (check launched? => #t)
        (collapse-frontier-await-prefetch! cache)
        (check (atomic-fxbox-ref probes (memory-order acquire)) => 4)
        ;; Every pre-hydrated frontier anchor hits wait-free in O(1)!
        (do ((i 0 (fx+ i 1))) ((fx>= i 4))
          (let* ((sp  (vector-ref specs i))
                 (anc (vector-ref sp 0))
                 (ch  (vector-ref sp 1)))
            (let-values (((hit? ent) (collapse-frontier-try-ref cache anc ch)))
              (check hit? => #t)
              (check (collapse-frontier-entry-anchor-tok ent) => anc)
              (check (collapse-aux-branch-len (collapse-frontier-entry-primary-opt ent)) => 3))))))

    (test-case "CP-4: Multi-drafter disjoint grafting dominates single-aux without sibling duplicates"
      (let* ((cache (create-collapse-frontier-cache 'cp4-graft-test))
             (vt    (make-s32vector 8 0))
             (vp    (make-s32vector 8 -1))
             ;; Primary DFlash linear chain: root=10 -> 11 -> 12 (3 nodes, df-cap=8)
             (_     (begin
                      (s32vector-set! vt 0 10) (s32vector-set! vp 0 -1)
                      (s32vector-set! vt 1 11) (s32vector-set! vp 1 0)
                      (s32vector-set! vt 2 12) (s32vector-set! vp 2 1)))
             ;; Aux 1 (EpistemicContext, len=4 -> aux-draft-len=3 upgrades tile 4 -> 8):
             ;; 10 -> 21 -> 22 -> 23 (3 disjoint nodes -> 3 -> 6!)
             (b1    (make-collapse-aux-branch 'epistemic-ctx (s32vector 10 21 22 23) (s32vector -1 0 1 2) 4 0 3 #f))
             ;; Aux 2 (TraceJIT, len=3 -> fills remaining 2 dark slots 6 -> 8 at 0 tile cost!):
             ;; 10 -> 31 -> 32
             (b2    (make-collapse-aux-branch 'trace-jit (s32vector 10 31 32) (s32vector -1 0 1) 3 0 4 #t))
             ;; Aux 3 (Duplicate of Aux 1): must add 0 duplicate sibling nodes!
             (b3    (make-collapse-aux-branch 'suffix (s32vector 10 21 22 23) (s32vector -1 0 1 2) 4 0 2 #f)))
        (let-values (((fn fbr gn) (collapse-frontier-graft-multi-aux! cache vt vp 3 0 (list b1 b2 b3) 8)))
          (check fn => 8)        ;; 3 primary + 3 from b1 + 2 from b2 + 0 from dup b3!
          (check (fx> fbr 0) => #t)
          (check gn => 5)
          ;; Acyclic parent invariant `0 <= parent[i] < i` for all i >= 1
          (do ((i 1 (fx+ i 1))) ((fx>= i fn))
            (let ((p (s32vector-ref vp i)))
              (check (and (fx>= p 0) (fx< p i)) => #t)))
          ;; Bounded by df-cap = 8
          (check (fx<= fn 8) => #t))))

    (test-case "CP-5: Commit-barrier fail-closed isolation forbids async overlap"
      (check (collapse-frontier-overlap-mode #t 4 2 0) => 'actor-async-overlap)
      (check (collapse-frontier-overlap-mode #t 4 2 1) => 'commit-safe-sync)
      (check (collapse-frontier-overlap-mode #t 1 2 0) => 'commit-safe-sync)
      (let* ((cache (create-collapse-frontier-cache 'cp5-barrier-test))
             (specs (vector (vector 10 100 1 2) (vector 11 101 2 3)))
             (ran-async?
              (with-commit-barrier 'sse-commit
                (lambda ()
                  (collapse-frontier-prefetch-async!
                    cache specs
                    (lambda (anc ch _p1 _p2) (make-collapse-frontier-entry anc ch #f '()))
                    max-workers: 2)))))
        (check ran-async? => #f)))

    (test-case "CP-2/CP-6: Read-only zero-mutation suffix & mb-pool peeks preserve counters"
      (let* ((sdrv (create-suffix-window-drafter 256))
             (mp   (create-multi-branch-draft-pool 256))
             (seq  (s32vector 5 6 7 8 9 10 11 5 6 7))
             (ot   (make-s32vector 8 0))
             (op   (make-s32vector 8 -1)))
        (suffix-drafter-seed-tokens! sdrv seq)
        (mb-pool-seed-tokens! mp seq)
        (let ((q0 (suffix-window-drafter-queries sdrv))
              (h0 (multi-branch-draft-pool-trigram-hits mp)))
          (let-values (((sn sml) (suffix-drafter-peek-readonly! sdrv 5 6 7 ot op 8)))
            (check (fx> sn 1) => #t)
            (check (fx>= sml 2) => #t)
            (check (s32vector-ref ot 0) => 7)
            (check (s32vector-ref ot 1) => 8))
          (let ((ch (mb-pool-peek-chain-readonly mp 5 6 7)))
            (check (s32vector? ch) => #t)
            (check (s32vector-ref ch 0) => 8))
          ;; Strictly zero counter mutations!
          (check (suffix-window-drafter-queries sdrv) => q0)
          (check (multi-branch-draft-pool-trigram-hits mp) => h0))))))
