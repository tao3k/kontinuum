;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/compiler_sync_governor_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/compiler-sync-governor-safety-attack.json`
;;; directly to REAL production module
;;; `compiler/stratum-graph-kv/compiler-sync-governor.ss`.

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/compiler/stratum-graph-kv/compiler-sync-governor)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (replay-backward-attack-trace! root)
  (let ((steps (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (c-neg   (jint (jref st "negativeEpochHits")))
               (c-stale (jint (jref st "staleMemoAdmits")))
               (neg-ok  (compiler-sync-epoch-publish-admitted? #t -1 -1 8 0 2 #t))
               (stl-ok  (compiler-sync-memo-insert-admitted? 0 1))
               (neg-hit (if neg-ok 1 0))
               (stl-hit (if stl-ok 1 0)))
          (assert-eq! 'attack-zero-neg-epoch-hit neg-hit c-neg)
          (assert-eq! 'attack-zero-stale-memo stl-hit c-stale)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((states (jlist (jref root "states")))
            (prev-ep 0)
            (prev-sz 0)
            (prev-free 8))
        (for-each
          (lambda (st)
            (let ((act    (jstr st "lastAction"))
                  (q-ep   (jint (jref st "curEpoch")))
                  (q-sz   (jint (jref st "memoSize")))
                  (q-free (jint (jref st "freeCells")))
                  (q-blt  (jref st "oracleBuilt"))
                  (q-pub  (jref st "oraclePublished"))
                  (q-neg  (jint (jref st "negativeEpochHits")))
                  (q-stl  (jint (jref st "staleMemoAdmits")))
                  (q-trn  (jint (jref st "tornOracleReads"))))
              (cond
                ((string=? act "init") (void))
                ((string=? act "publish-epoch")
                 (let ((extra (fx- prev-free q-free)))
                   (assert-true! 'itf-publish-admitted
                                 (compiler-sync-epoch-publish-admitted?
                                   #t prev-ep prev-ep prev-free extra 2 #f))))
                ((string=? act "memo-insert")
                 (assert-true! 'itf-memo-admitted (compiler-sync-memo-insert-admitted? q-ep q-ep))
                 (assert-eq! 'itf-fifo-size
                             (compiler-sync-fifo-size-after-insert prev-sz 4 #f) q-sz))
                ((string=? act "memo-hit")
                 (assert-true! 'itf-memo-hit-admitted (compiler-sync-memo-insert-admitted? q-ep q-ep))
                 (assert-eq! 'itf-fifo-hit-size
                             (compiler-sync-fifo-size-after-insert prev-sz 4 #t) q-sz))
                ((string=? act "publish-oracle")
                 (assert-true! 'itf-oracle-tear-free
                               (compiler-sync-oracle-read-tear-free? q-blt q-pub)))
                ((string=? act "reclaim-cells") (void)))
              (assert-true! 'itf-oracle-inv (compiler-sync-oracle-read-tear-free? q-blt q-pub))
              (assert-eq! 'itf-zero-neg 0 q-neg)
              (assert-eq! 'itf-zero-stale 0 q-stl)
              (assert-eq! 'itf-zero-torn 0 q-trn)
              (set! prev-ep q-ep)
              (set! prev-sz q-sz)
              (set! prev-free q-free)))
          states)))))

(def (probe-boundary-compiler-sync-governor!)
  ;; 1. Epoch publication admission boundaries
  (assert-true!  'pub-ok-prot     (compiler-sync-epoch-publish-admitted? #t 0 0 8 6 2 #t))
  (assert-false! 'pub-over-res    (compiler-sync-epoch-publish-admitted? #t 0 0 8 7 2 #t))
  (assert-true!  'pub-ok-unprot   (compiler-sync-epoch-publish-admitted? #t 0 0 8 8 2 #f))
  (assert-false! 'pub-over-free   (compiler-sync-epoch-publish-admitted? #t 0 0 8 9 2 #f))
  (assert-false! 'pub-unhealthy   (compiler-sync-epoch-publish-admitted? #f 0 0 8 0 0 #f))
  (assert-false! 'pub-mismatch    (compiler-sync-epoch-publish-admitted? #t 1 2 8 0 0 #f))
  (assert-false! 'pub-neg-epoch   (compiler-sync-epoch-publish-admitted? #t -1 -1 8 0 0 #f))
  (assert-false! 'pub-neg-extra   (compiler-sync-epoch-publish-admitted? #t 0 0 8 -1 0 #f))
  (assert-false! 'pub-neg-free    (compiler-sync-epoch-publish-admitted? #t 0 0 -1 0 0 #f))
  (assert-false! 'pub-neg-reserve (compiler-sync-epoch-publish-admitted? #t 0 0 8 0 -1 #t))

  ;; 2. Reset-epoch memo admission & FIFO capacity evolution
  (assert-true!  'memo-eq-0      (compiler-sync-memo-insert-admitted? 0 0))
  (assert-false! 'memo-stale     (compiler-sync-memo-insert-admitted? 0 1))
  (assert-false! 'memo-neg-epoch (compiler-sync-memo-insert-admitted? -1 -1))
  (assert-eq! 'fifo-grow         (compiler-sync-fifo-size-after-insert 3 4 #f) 4)
  (assert-eq! 'fifo-cap          (compiler-sync-fifo-size-after-insert 4 4 #f) 4)
  (assert-eq! 'fifo-hit-clamp    (compiler-sync-fifo-size-after-insert 9 4 #t) 4)
  (assert-eq! 'fifo-neg-sz       (compiler-sync-fifo-size-after-insert -5 4 #f) 1)
  (assert-eq! 'fifo-zero-cap     (compiler-sync-fifo-size-after-insert 0 0 #f) 1)

  ;; 3. Tear-free oracle visibility, graph node admission, native plan admission
  (assert-true!  'oracle-unpub   (compiler-sync-oracle-read-tear-free? #f #f))
  (assert-true!  'oracle-built   (compiler-sync-oracle-read-tear-free? #t #t))
  (assert-false! 'oracle-torn    (compiler-sync-oracle-read-tear-free? #f #t))
  (assert-true!  'node-ok        (compiler-sync-graph-node-admitted? 0 0 #f))
  (assert-false! 'node-neg-ver   (compiler-sync-graph-node-admitted? -1 0 #f))
  (assert-false! 'node-neg-strat (compiler-sync-graph-node-admitted? 0 -1 #f))
  (assert-false! 'node-self-sup  (compiler-sync-graph-node-admitted? 1 1 #t))
  (assert-true!  'plan-ok        (compiler-sync-plan-admitted? 1 #t))
  (assert-false! 'plan-zero-bs   (compiler-sync-plan-admitted? 0 #t))
  (assert-false! 'plan-unver     (compiler-sync-plan-admitted? 4 #f))

  ;; 4. Sealed POO contract, derivation, policy snapshot, and CLOS methods
  (assert-true! 'coord-contract (element? CompilerEpistemicSyncContract CompilerSyncGovernorCoordinator.))
  (let* ((derived (derive-compiler-sync-governor (.o memo-cap: 32)))
         (snap    ((.@ derived policy-snapshot))))
    (assert-eq! 'derived-cap (.@ derived memo-cap) 32)
    (assert-eq! 'snap-raw-mu (cdr (assq 'raw-compiler-mutexes snap)) 0)
    (assert-eq! 'snap-depth (cdr (assq 'max-lock-depth snap)) +compiler-sync-max-lock-depth+)
    (assert-true! 'coord-slot-pub ((.@ derived epoch-publish-admitted?) #t 1 1 8 2 2 #t))
    (assert-true! 'coord-slot-memo ((.@ derived memo-insert-admitted?) 2 2))
    (assert-eq! 'coord-slot-fifo ((.@ derived fifo-size-after-insert) 2 4 #f) 3)
    (assert-true! 'coord-slot-oracle ((.@ derived oracle-read-tear-free?) #t #t))
    (assert-true! 'coord-slot-node ((.@ derived graph-node-admitted?) 0 0 #f))
    (assert-true! 'coord-slot-plan ((.@ derived native-plan-admitted?) 2 #t)))
  (let ((bad-raised? #f))
    (with-catch (lambda (_e) (set! bad-raised? #t))
                (lambda () (derive-compiler-sync-governor (.o zero-ffi?: #f))))
    (assert-true! 'derive-rejects-ffi bad-raised?))

  ;; 5. CLOS tracked methods
  (assert-true!  'adm-ok        (engine-contract-admissible? CompilerSyncGovernorCoordinator. '()))
  (assert-false! 'adm-raw-mu    (engine-contract-admissible? CompilerSyncGovernorCoordinator. '((raw-compiler-mutexes . 1))))
  (assert-false! 'adm-hi-depth  (engine-contract-admissible? CompilerSyncGovernorCoordinator. '((max-lock-depth . 2))))
  (assert-false! 'adm-neg-depth (engine-contract-admissible? CompilerSyncGovernorCoordinator. '((max-lock-depth . -1))))
  (assert-false! 'adm-no-wf     (engine-contract-admissible? CompilerSyncGovernorCoordinator. '((wait-free-memo-hits? . #f))))
  (assert-false! 'adm-no-fence  (engine-contract-admissible? CompilerSyncGovernorCoordinator. '((oracle-acquire-release? . #f))))
  (let ((caps (engine-capabilities CompilerSyncGovernorCoordinator.))
        (cold (engine-specialize CompilerSyncGovernorCoordinator. ColdNoveltyServingRegime.))
        (rec  (engine-specialize CompilerSyncGovernorCoordinator. RecurrentBarrierServingRegime.)))
    (assert-true! 'caps-has-zero-mu (and (memq 'zero-raw-compiler-mutexes caps) #t))
    (assert-eq! 'cold-strategy (cdr (assq 'strategy cold)) 'wait-free-atomic-snapshot-memo-and-epoch-read)
    (assert-eq! 'rec-strategy (cdr (assq 'strategy rec)) 'reset-fenced-fifo-memo-and-unwind-safe-plan-cleanup)))

(def (probe-concurrency-8thread-governor-storm!)
  (let* ((errs (make-atomic-fxbox 0))
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 60)
                            (let ((ok1 (compiler-sync-epoch-publish-admitted? #t k k 10 4 2 #t))
                                  (ok2 (not (compiler-sync-epoch-publish-admitted? #t -1 -1 10 0 0 #f)))
                                  (ok3 (fx= (compiler-sync-fifo-size-after-insert (fxmodulo k 64) 64 #f)
                                            (fxmin 64 (fx+ (fxmodulo k 64) 1))))
                                  (ok4 (engine-contract-admissible? CompilerSyncGovernorCoordinator. '()))
                                  (ok5 (not (engine-contract-admissible? CompilerSyncGovernorCoordinator. '((max-lock-depth . -1))))))
                              (unless (and ok1 ok2 ok3 ok4 ok5)
                                (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-governor-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi compiler-sync-governor-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-compiler-sync-governor!)
  (emit-refute-probe! "boundary" "compiler-sync-governor-safety:epoch-fifo-oracle-and-clos-contract-bounds")
  (probe-concurrency-8thread-governor-storm!)
  (emit-refute-probe! "concurrency" "compiler-sync-governor-safety:concurrent-8thread-admission-and-clos-storm"))
