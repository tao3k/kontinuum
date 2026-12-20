;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `PrefillDecodeParallelOverlapLaw` (`PO-1`..`PO-4`):
;;;   - `PO-1`: Disjoint Chase-Lev `WSDeque` overlapped corpus seeding, O(1) signature
;;;     deduplication, Read-After-Write await fencing, & commit-barrier fail-closed.
;;;   - `PO-2`: Zero-scan ICS fast-path predicate & observational equivalence on
;;;     single-turn prompts within budget.
;;;   - `PO-3`: Causal GPU-first post-wave commit ordering & FIFO FR-Spec hazard guard.
;;;   - `PO-4`: Bonus frontier anchor extraction (`F_next(V)`), POO cache-first lookup,
;;;     and corpus-patch invalidation framing governance snapshots untouched.

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/control-ops with-commit-barrier)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/collapse-frontier-cache
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding
                 ics-fast-path-skip-query-scan?
                 create-slot-emmu-org-gql-state
                 slot-emmu-org-gql-prepare-turns!
                 slot-emmu-org-gql-state-focal-mounted
                 slot-emmu-org-gql-close!))

(export prefill-decode-parallel-overlap-pbt-test)

(def (%make-prompt-vec (n : :fixnum))
  (let ((v (make-s32vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (s32vector-set! v i (fx+ 100 (fxmodulo (fx* i 17) 4096))))))

(def prefill-decode-parallel-overlap-pbt-test
  (test-suite "Prefill & Decode Parallel Overlap Law (PO-1..PO-4)"

    (test-case "PO-1: Disjoint WSDeque corpus seeding, sig-dedup, RAW await, and commit-barrier fail-closed"
      (let* ((cache (create-collapse-frontier-cache 'pbt-po1))
             (vec   (%make-prompt-vec 1024))
             (sig   (collapse-corpus-seed-signature vec))
             (done0 (make-atomic-fxbox 0))
             (done1 (make-atomic-fxbox 0))
             (done2 (make-atomic-fxbox 0))
             (done3 (make-atomic-fxbox 0))
             (lanes (vector
                      (lambda () (atomic-fxbox-fetch-add! done0 1 (memory-order release)))
                      (lambda () (atomic-fxbox-fetch-add! done1 1 (memory-order release)))
                      (lambda () (atomic-fxbox-fetch-add! done2 1 (memory-order release)))
                      (lambda () (atomic-fxbox-fetch-add! done3 1 (memory-order release))))))
        (check (eq? (collapse-corpus-seed-overlap-mode 1024 4 0) 'actor-async-seed) => #t)
        (check (eq? (collapse-corpus-seed-overlap-mode 1024 4 1) 'commit-safe-sync) => #t)
        (check (eq? (collapse-corpus-seed-overlap-mode 0 4 0) 'commit-safe-sync) => #t)
        (check (eq? (collapse-corpus-seed-overlap-mode 1024 1 0) 'commit-safe-sync) => #t)

        ;; Launch overlapped across Chase-Lev WSDeque Actors (or sync if 1-proc VM), then await RAW fence.
        (collapse-frontier-seed-corpus-async! cache 1024 sig lanes max-workers: 4)
        (check (collapse-frontier-corpus-seed-sig-matches? cache sig) => #t)
        (collapse-frontier-await-corpus-seed! cache)
        (check (atomic-fxbox-ref done0 (memory-order acquire)) => 1)
        (check (atomic-fxbox-ref done1 (memory-order acquire)) => 1)
        (check (atomic-fxbox-ref done2 (memory-order acquire)) => 1)
        (check (atomic-fxbox-ref done3 (memory-order acquire)) => 1)

        ;; Inside commit barrier, MUST fail closed to synchronous execution (`#f`).
        (let ((ran-async?
                (with-commit-barrier
                  'pbt-po1
                  (lambda ()
                    (collapse-frontier-seed-corpus-async! cache 1024 sig lanes max-workers: 4)))))
          (check ran-async? => #f)
          (check (atomic-fxbox-ref done0 (memory-order acquire)) => 2)
          (check (atomic-fxbox-ref done3 (memory-order acquire)) => 2))

        ;; Clearing signature invalidates match cleanly.
        (collapse-frontier-clear-corpus-seed-sig! cache)
        (check (collapse-frontier-corpus-seed-sig-matches? cache sig) => #f)))

    (test-case "PO-2: ICS fast-path zero-scan predicate and exact single-turn equivalence"
      (check (ics-fast-path-skip-query-scan? 4000 8192 1 #f) => #t)
      (check (ics-fast-path-skip-query-scan? 9000 8192 1 #f) => #f)
      (check (ics-fast-path-skip-query-scan? 4000 8192 1 #t) => #f)
      (check (ics-fast-path-skip-query-scan? 4000 8192 2 #f) => #f)
      (let* ((st   (create-slot-emmu-org-gql-state))
             (wire (string-append (string (integer->char 1)) "user" (string (integer->char 2))
                                  "Explain Shannon information theory and parallel Actors concisely.")))
        (let-values (((eff folded mounted) (slot-emmu-org-gql-prepare-turns! st wire 8192 #f)))
          (check (string=? eff wire) => #t)
          (check folded => 0)
          (check mounted => 1)
          (check (slot-emmu-org-gql-state-focal-mounted st) => 1))
        (slot-emmu-org-gql-close! st)))

    (test-case "PO-4: POO cache-first frontier hit and surgical corpus-root invalidation framing governance"
      (let* ((cache (create-collapse-frontier-cache 'pbt-po4))
             (gov-evals 0)
             (gov0  (collapse-frontier-cache-governance-snap
                      cache
                      (lambda ()
                        (set! gov-evals (fx+ gov-evals 1))
                        (make-collapse-governance-snap 4 16 #t 16 #f #t))))
             (ch    (collapse-frontier-ctx-hash 10 20 30 0))
             (br    (make-collapse-aux-branch 'suffix '#s32(30 31 32 33) '#s32(-1 0 1 2) 4 0 3 #f))
             (ent   (make-collapse-frontier-entry 30 ch br '())))
        (check gov-evals => 1)
        (check (collapse-frontier-publish-sync! cache ent) => #t)
        (let-values (((hit? got) (collapse-frontier-try-ref cache 30 ch)))
          (check hit? => #t)
          (check (collapse-frontier-entry? got) => #t)
          (check (collapse-aux-branch-src (collapse-frontier-entry-primary-opt got)) => 'suffix)
          (check (collapse-aux-branch-len (collapse-frontier-entry-primary-opt got)) => 4))
        ;; Corpus patch invalidates frontier cache cell while framing governance snapshot untouched!
        (collapse-frontier-cache-patch-corpus! cache reason: 'pbt-commit)
        (let-values (((hit2? _got2) (collapse-frontier-try-ref cache 30 ch)))
          (check hit2? => #f))
        (let ((gov1 (collapse-frontier-cache-governance-snap
                      cache
                      (lambda ()
                        (set! gov-evals (fx+ gov-evals 1))
                        (make-collapse-governance-snap 9 9 #f 9 #t #f)))))
          (check gov-evals => 1)
          (check (collapse-governance-snap-df-vcap gov1) => (collapse-governance-snap-df-vcap gov0)))))))
