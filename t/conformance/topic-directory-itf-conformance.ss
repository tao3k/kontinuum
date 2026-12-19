;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/lockfree_engine_index_and_topic_directory_spec.qnt` directly
;;; to the REAL production Gerbil module:
;;;   - `runtime/concurrency/topic-directory.ss`
;;;
;;; Replays every Quint-generated ITF trace against live `topic-directory` and
;;; `affinity-directory` instances, verifying exact subscriber sets, version-
;;; fenced wait-free mirror convergence, tombstone sealing on delete/evict, and
;;; monotonic epoch advancement; plus executes live boundary & multi-thread
;;; concurrency probes emitting structured `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/topic-directory)

(def (insert-sorted x xs less?)
  (cond
   ((null? xs) (list x))
   ((less? x (car xs)) (cons x xs))
   (else (cons (car xs) (insert-sorted x (cdr xs) less?)))))

(def (sort-by xs less?)
  (let lp ((rest xs) (acc '()))
    (if (null? rest) acc (lp (cdr rest) (insert-sorted (car rest) acc less?)))))

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jset-ints v)
  (let ((raw (and (or (hash-table? v) (pair? v) (object? v)) (jref v "#set"))))
    (let ((xs (cond
               ((vector? raw) (vector->list raw))
               ((list? raw) raw)
               (else '()))))
      (sort-by (map jint xs) fx<))))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (node-str n)
  (string-append "node-" (number->string n)))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let* ((tdir (new-topic-directory 64))
           (adir (new-affinity-directory 64))
           (prev-sver 0)
           (prev-subs '())
           (prev-aver 0)
           (prev-aown 0)
           (prev-aep  0)
           (evict-toggle? #f))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st        (car xs))
                 (q-sver    (jint (jref st "stateVer")))
                 (q-pver    (jint (jref st "publishedVer")))
                 (q-subs    (jset-ints (jref st "activeSubs")))
                 (q-tstale  (jint (jref st "topicStaleOverwriteCount")))
                 (q-aver    (jint (jref st "affVer")))
                 (q-apver   (jint (jref st "affPubVer")))
                 (q-aown    (jint (jref st "affOwner")))
                 (q-aep     (jint (jref st "affEpoch")))
                 (q-astale  (jint (jref st "affStaleOverwriteCount")))
                 (q-aghost  (jint (jref st "affGhostEvictionCount")))
                 (q-areg    (jint (jref st "affEpochRegressedCount")))
                 (q-mutex   (jint (jref st "mutexAcquisitions")))
                 (q-eng-ok  (if (jref st "engineLookupCoherent") #t #f)))
            ;; Lock-free & version-monotonicity invariants (catches affPubVer/publishedVer faults)
            (assert-eq! 'zero-mutex q-mutex 0)
            (assert-eq! 'zero-topic-stale q-tstale 0)
            (assert-eq! 'zero-aff-stale q-astale 0)
            (assert-eq! 'zero-aff-ghost q-aghost 0)
            (assert-eq! 'zero-aff-epoch-regress q-areg 0)
            (assert-eq! 'topic-pub-le-state (fx<= q-pver q-sver) #t)
            (assert-eq! 'aff-pub-le-state (fx<= q-apver q-aver) #t)
            (assert-eq! 'engine-coherent q-eng-ok #t)
            (when (fx> idx 0)
              ;; 1. Replay TopicDirectory subscribe / unsubscribe / remove-node
              (when (fx> q-sver prev-sver)
                (let ((added   (filter (lambda (n) (not (member n prev-subs))) q-subs))
                      (removed (filter (lambda (n) (not (member n q-subs))) prev-subs)))
                  (for-each
                    (lambda (n) (topic-directory-subscribe! tdir (node-str n) '("fact-1")))
                    added)
                  (for-each
                    (lambda (n)
                      (if evict-toggle?
                        (topic-directory-remove-node! tdir (node-str n))
                        (topic-directory-unsubscribe! tdir (node-str n) '("fact-1")))
                      (set! evict-toggle? (not evict-toggle?)))
                    removed)))
              ;; 2. Replay AffinityDirectory put / delete / evict / advance-epoch
              (when (fx> q-aver prev-aver)
                (cond
                 ((fx> q-aown 0)
                  (if (and (fx= q-aown prev-aown) (fx> q-aep prev-aep))
                    (affinity-advance-epoch! adir q-aep)
                    (affinity-put! adir "prefix-1" (node-str q-aown) q-aep 4 "dig-1")))
                 (else
                  (if (and evict-toggle? (fx> prev-aown 0))
                    (affinity-evict-node! adir (node-str prev-aown))
                    (affinity-delete! adir "prefix-1"))
                  (set! evict-toggle? (not evict-toggle?))))))
            ;; 3. Assert exact observable parity between real directories and Quint state
            (let ((want-nodes (sort-by (map node-str q-subs) string<?))
                  (got-nodes  (sort-by (topic-directory-targets tdir '("fact-1")) string<?)))
              (assert-eq! 'topic-targets-match got-nodes want-nodes)
              (assert-eq! 'topic-has-topic (topic-directory-has-topic? tdir "fact-1") (pair? q-subs)))
            (let ((entry (affinity-lookup adir "prefix-1")))
              (if (fx= q-aown 0)
                (assert-eq! 'affinity-absent entry #f)
                (begin
                  (unless (affinity-entry? entry)
                    (fail! 'affinity-missing q-aown q-aep))
                  (assert-eq! 'affinity-owner (affinity-entry-node-id entry) (node-str q-aown))
                  (assert-eq! 'affinity-epoch (affinity-entry-epoch entry) q-aep)
                  (assert-eq! 'affinity-epoch-match
                              (affinity-entry? (affinity-lookup adir "prefix-1" q-aep)) #t)
                  (assert-eq! 'affinity-stale-epoch-rejected
                              (affinity-lookup adir "prefix-1" (fx+ q-aep 99)) #f))))
            (set! prev-sver q-sver)
            (set! prev-subs q-subs)
            (set! prev-aver q-aver)
            (set! prev-aown q-aown)
            (set! prev-aep q-aep)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Exercises opaque-node fanout, `opaque-node-cnt` exact parity across
;; subscribe/unsubscribe/remove-node, and 256-bit MoE expert bitmap scoring.
(def (run-opaque-fanout-and-expert-bitmap-probe!)
  (let ((tdir (new-topic-directory 64))
        (adir (new-affinity-directory 64)))
    (topic-directory-subscribe! tdir "worker-1" '("k1"))
    (topic-directory-subscribe! tdir "opaque-A" '() #t)
    ;; Duplicate opaque subscribe must NOT double-increment opaque-node-cnt
    (topic-directory-subscribe! tdir "opaque-A" '() #t)
    (assert-eq! 'opaque-cnt-1 (fx-counter-ref (topic-directory-opaque-node-cnt tdir)) 1)
    (assert-eq! 'opaque-stats-1 (cdr (assq 'opaque_nodes_count (topic-directory-stats tdir))) 1)
    (assert-eq! 'opaque-fanout-targets
                (sort-by (topic-directory-targets tdir '("k1")) string<?)
                '("opaque-A" "worker-1"))
    (topic-directory-unsubscribe! tdir "opaque-A" '() #t)
    (assert-eq! 'opaque-cnt-still-1 (fx-counter-ref (topic-directory-opaque-node-cnt tdir)) 1)
    (topic-directory-unsubscribe! tdir "opaque-A" '() #t)
    (assert-eq! 'opaque-cnt-0 (fx-counter-ref (topic-directory-opaque-node-cnt tdir)) 0)
    (assert-eq! 'opaque-fanout-after-unsub
                (sort-by (topic-directory-targets tdir '("k1")) string<?)
                '("worker-1"))
    (topic-directory-record-dispatch! tdir 3 5)
    (let ((st (topic-directory-stats tdir)))
      (assert-eq! 'dispatch-routed-3 (cdr (assq 'routed_frames_total st)) 3)
      (assert-eq! 'dispatch-suppressed-2 (cdr (assq 'suppressed_frames_total st)) 2))
    ;; MoE 256-bit expert bitmap overlap / cold-misses / Jaccard & node selection
    (let ((req (expert-bitmap-from-ids '(0 5 63 128 255)))
          (bm1 (expert-bitmap-from-ids '(0 5 63 128 255)))
          (bm2 (expert-bitmap-from-ids '(0 5)))
          (bm-disj (expert-bitmap-from-ids '(1 64 200))))
      (assert-eq! 'bm-roundtrip (expert-bitmap->ids req) '(0 5 63 128 255))
      (assert-eq! 'bm-popcount (expert-bitmap-popcount req) 5)
      (assert-eq! 'bm-cold-misses-bm2 (expert-bitmap-cold-misses req bm2) 3)
      (assert-eq! 'bm-union-count (expert-bitmap-union-count req bm2) 5)
      (assert-eq! 'bm-union-disjoint (expert-bitmap-union-count req bm-disj) 8)
      (assert-eq! 'bm-jaccard-partial (fl> (expert-bitmap-jaccard req bm2) 0.35) #t)
      (worker-expert-bitmap-set! adir "w1" bm1)
      (worker-expert-bitmap-set! adir "w2" bm2)
      (let-values (((best _sc cold ov)
                    (select-expert-affinity-node adir '("w2" "w1") req 5.0 (lambda (_n) 1.0))))
        (assert-eq! 'select-best-node best "w1")
        (assert-eq! 'select-best-cold cold 0)
        (assert-eq! 'select-best-overlap ov 5))))
  (displayln "[REFUTE-PROBE] kind=boundary id=topic-directory:opaque-node-fanout-and-expert-bitmap-affinity"))

;; Live Red-Team Concurrency Probe:
;; 4 concurrent threads racing `affinity-put!`, `affinity-evict-node!`,
;; `affinity-advance-epoch!`, and wait-free `affinity-lookup` + `topic-directory`
;; subscribe/remove/targets. Verifies zero crashes, monotonic epoch bounds, and
;; clean post-eviction quiescence.
(def (run-concurrent-topic-and-affinity-race-probe!)
  (let ((tdir (new-topic-directory 64))
        (adir (new-affinity-directory 64)))
    (let* ((t1 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 64)
                       (topic-directory-subscribe! tdir "n1" '("hot-k"))
                       (affinity-put! adir "p-race" "n1" 1 2 "d1")
                       (lp (fx+ i 1)))))))
           (t2 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 64)
                       (affinity-advance-epoch! adir (fx+ 2 (fxand i 3)))
                       (topic-directory-targets tdir '("hot-k"))
                       (lp (fx+ i 1)))))))
           (t3 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 64)
                       (affinity-evict-node! adir "n1")
                       (topic-directory-remove-node! tdir "n1")
                       (lp (fx+ i 1)))))))
           (t4 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 128)
                       (let ((e (affinity-lookup adir "p-race")))
                         (when (affinity-entry? e)
                           (unless (fx>= (affinity-entry-epoch e) 1)
                             (fail! 'race-epoch-underflow (affinity-entry-epoch e)))))
                       (lp (fx+ i 1))))))))
      (for-each thread-start! (list t1 t2 t3 t4))
      (for-each thread-join! (list t1 t2 t3 t4))
      ;; Final quiescent eviction must leave zero ghost entries
      (affinity-evict-node! adir "n1")
      (topic-directory-remove-node! tdir "n1")
      (assert-eq! 'post-race-affinity-evicted (affinity-lookup adir "p-race") #f)
      (assert-eq! 'post-race-topic-evicted (topic-directory-targets tdir '("hot-k")) '())))
  (displayln "[REFUTE-PROBE] kind=concurrency id=topic-directory:concurrent-affinity-put-evict-epoch-fence"))

(def (main . args)
  (when (null? args)
    (fail! "usage: topic-directory-itf-conformance.ss <trace.itf.json>"))
  (replay-itf-trace! (car args))
  (run-opaque-fanout-and-expert-bitmap-probe!)
  (run-concurrent-topic-and-affinity-race-probe!)
  ;; Equal-score affinity tie-breaker must prefer strictly fewer cold expert misses.
  (let ((adir (new-affinity-directory 64))
        (req  (make-u32vector 1 1))
        (bm-warm (make-u32vector 1 1))
        (bm-cold (make-u32vector 1 0)))
    (worker-expert-bitmap-set! adir "n-cold" bm-cold)
    (worker-expert-bitmap-set! adir "n-warm" bm-warm)
    (let-values (((best _sc best-cold _ov)
                  (select-expert-affinity-node adir '("n-cold" "n-warm") req 5.0
                    (lambda (nid) (if (string=? nid "n-warm") 5.0 0.0)))))
      (assert-eq! 'affinity-tiebreak-prefers-warmer best "n-warm")
      (assert-eq! 'affinity-tiebreak-cold-zero best-cold 0)))
  (displayln "CONFORMANCE-OK lockfree-topic-and-affinity-directory"))
