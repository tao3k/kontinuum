;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/ascent_scheduler_plas_sla_admission_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/ascent-scheduler-plas-sla-admission-attack.json`
;;; directly to REAL production module `compiler/ascent-scheduler/admission.ss`.

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/compiler/ascent-scheduler/admission)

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
               (now-ms  (jint (jref st "nowMs")))
               (c-starv (jint (jref st "starvationViolations")))
               (c-ord   (jint (jref st "orderViolations")))
               (aged    (make-admission-candidate 0 1 0 (+ now-ms 9000) 400 0 0))
               (short-j (make-admission-candidate 1 2 (- now-ms 10) (+ now-ms 100) 4 4 5)))
          (let-values (((ordered _reord _urg) (ascent-order-pending-candidates (list short-j aged) now-ms)))
            (let* ((winner-seq (admission-candidate-enqueue-seq (car ordered)))
                   (is-aged?   (ascent-aged-starvation? aged now-ms))
                   (starv-viol (if (and is-aged? (not (fx= winner-seq 1))) 1 0))
                   (ord-viol   (if (and is-aged? (not (ascent-plas-sla-precedes? aged short-j now-ms))) 1 0)))
              (assert-eq! 'attack-zero-starvation-violation starv-viol c-starv)
              (assert-eq! 'attack-zero-order-violation ord-viol c-ord)))))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((states (jlist (jref root "states")))
            (aged-cnt 0)
            (urg-cnt 0)
            (plas-cnt 0))
        (for-each
          (lambda (st)
            (let ((act    (jstr st "lastAction"))
                  (now-ms (jint (jref st "nowMs")))
                  (q-aged (jint (jref st "agedAdmitted")))
                  (q-urg  (jint (jref st "urgentAdmitted")))
                  (q-plas (jint (jref st "plasAdmitted")))
                  (q-stv  (jint (jref st "starvationViolations")))
                  (q-ov   (jint (jref st "orderViolations")))
                  (q-nv   (jint (jref st "negServiceViolations"))))
              (cond
               ((string=? act "init") (void))
               ((string=? act "advance-clock") (void))
               ((string=? act "admit-aged")
                (let ((c-aged (make-admission-candidate 0 1 0 #f 500 0 0))
                      (c-urg  (make-admission-candidate 1 2 now-ms (+ now-ms 100) 10 8 3)))
                  (assert-true! 'itf-aged-flagged (ascent-aged-starvation? c-aged now-ms))
                  (let-values (((ord reord urg) (ascent-order-pending-candidates (list c-urg c-aged) now-ms)))
                    (assert-eq! 'itf-aged-beats-urgent (admission-candidate-enqueue-seq (car ord)) 1)
                    (assert-eq! 'itf-aged-reordered reord 2)
                    (assert-eq! 'itf-aged-urgent-count urg 1))
                  (set! aged-cnt (fx+ aged-cnt 1))))
               ((string=? act "admit-urgent")
                (let ((c-urg  (make-admission-candidate 0 2 now-ms (+ now-ms 400) 200 0 0))
                      (c-norm (make-admission-candidate 1 1 now-ms (+ now-ms 5000) 10 10 0)))
                  (assert-true! 'itf-urgent-flagged (ascent-sla-urgent? c-urg now-ms))
                  (assert-false! 'itf-norm-not-urgent (ascent-sla-urgent? c-norm now-ms))
                  (let-values (((ord _r urg) (ascent-order-pending-candidates (list c-norm c-urg) now-ms)))
                    (assert-eq! 'itf-urgent-beats-normal (admission-candidate-enqueue-seq (car ord)) 2)
                    (assert-eq! 'itf-urgent-count urg 1))
                  (set! urg-cnt (fx+ urg-cnt 1))))
               ((string=? act "admit-plas")
                (let ((c-a (make-admission-candidate 0 1 now-ms #f 40 60 0))
                      (c-b (make-admission-candidate 1 2 now-ms #f 120 20 0)))
                  (assert-eq! 'itf-plas-clamped-zero (ascent-plas-effective-service c-a) 0)
                  (assert-eq! 'itf-plas-exact-diff (ascent-plas-effective-service c-b) 100)
                  (assert-true! 'itf-plas-shorter-first (ascent-plas-sla-precedes? c-a c-b now-ms))
                  (set! plas-cnt (fx+ plas-cnt 1)))))
              (assert-eq! 'itf-aged-cnt aged-cnt q-aged)
              (assert-eq! 'itf-urg-cnt urg-cnt q-urg)
              (assert-eq! 'itf-plas-cnt plas-cnt q-plas)
              (assert-eq! 'itf-zero-stv 0 q-stv)
              (assert-eq! 'itf-zero-ov 0 q-ov)
              (assert-eq! 'itf-zero-nv 0 q-nv)))
          states)))))

(def (probe-boundary-admission-total-order!)
  (let ((now 10000))
    ;; 1. Exact boundary predicates: SLA slack == 500 vs 501, aging == 2000 vs 1999, #f deadline
    (let ((dl-eq   (make-admission-candidate 0 1 now (+ now 500) 10 0 0))
          (dl-over (make-admission-candidate 1 2 now (+ now 501) 10 0 0))
          (dl-none (make-admission-candidate 2 3 now #f          10 0 0))
          (ag-eq   (make-admission-candidate 3 4 (- now 2000) #f 10 0 0))
          (ag-lt   (make-admission-candidate 4 5 (- now 1999) #f 10 0 0)))
      (assert-true!  'sla-exact-500-urgent (ascent-sla-urgent? dl-eq now))
      (assert-false! 'sla-501-not-urgent   (ascent-sla-urgent? dl-over now))
      (assert-false! 'sla-none-not-urgent  (ascent-sla-urgent? dl-none now))
      (assert-true!  'age-exact-2000-aged  (ascent-aged-starvation? ag-eq now))
      (assert-false! 'age-1999-not-aged    (ascent-aged-starvation? ag-lt now)))

    ;; 2. All 6 total-order tiers + tie-breakers + merge-sort on 0, 1, and 10 candidates
    (let-values (((ord0 r0 u0) (ascent-order-pending-candidates '() now)))
      (assert-eq! 'empty-list-ordered ord0 '())
      (assert-eq! 'empty-reordered r0 0)
      (assert-eq! 'empty-urgent u0 0))
    (let* ((c1 (make-admission-candidate 0 10 now #f 20 5 0)))
      (let-values (((ord1 r1 u1) (ascent-order-pending-candidates (list c1) now)))
        (assert-eq! 'singleton-len (length ord1) 1)
        (assert-eq! 'singleton-reordered r1 0)
        (assert-eq! 'singleton-urgent u1 0)))

    ;; Complete 10-element hierarchy testing every branch in `ascent-plas-sla-precedes?`
    (let* ((aged-1    (make-admission-candidate 0 1  (- now 3000) #f          900 0  -1))
           (aged-2    (make-admission-candidate 1 2  (- now 2500) #f          10  0   5))
           (urg-early (make-admission-candidate 2 3  now          (+ now 100) 500 0   0))
           (urg-late  (make-admission-candidate 3 4  now          (+ now 300) 10  0   9))
           (hi-boost2 (make-admission-candidate 4 5  now          (+ now 5000) 200 0  2))
           (hi-boost1 (make-admission-candidate 5 6  now          (+ now 5000) 10  0  1))
           (norm-shrt (make-admission-candidate 6 7  now          #f          30  10  0)) ; svc=20
           (norm-warm (make-admission-candidate 7 8  now          #f          100 60  0)) ; svc=40, warm=60
           (norm-cold (make-admission-candidate 8 9  now          #f          50  10  0)) ; svc=40, warm=10
           (norm-tie  (make-admission-candidate 9 10 now          #f          50  10  0)) ; svc=40, warm=10, seq=10
           (low-prio  (make-admission-candidate 10 11 now         #f          1   1  -1))
           (shuffled  (list low-prio norm-tie norm-cold norm-warm norm-shrt
                            hi-boost1 hi-boost2 urg-late urg-early aged-2 aged-1)))
      (let-values (((ordered reordered urgent) (ascent-order-pending-candidates shuffled now)))
        (assert-eq! 'full-hierarchy-order
                       (map admission-candidate-enqueue-seq ordered)
                       '(1 2 3 4 5 6 7 8 9 10 11))
        (assert-eq! 'full-hierarchy-urgent-count urgent 2)
        (assert-true! 'full-hierarchy-reordered-pos (fx> reordered 0))
        ;; Verify strict antisymmetry and irreflexivity across all pairs
        (for-each
          (lambda (a)
            (assert-false! 'irreflexive (ascent-plas-sla-precedes? a a now))
            (for-each
              (lambda (b)
                (when (ascent-plas-sla-precedes? a b now)
                  (assert-false! 'antisymmetric (ascent-plas-sla-precedes? b a now))))
              ordered))
          ordered)))))

(def (probe-concurrency-8thread-deterministic-sort!)
  (let* ((now 20000)
         (errs (make-atomic-fxbox 0))
         (batch
          (list
            (make-admission-candidate 0 5  now #f 100 20 0)
            (make-admission-candidate 1 2  (- now 2500) #f 500 0 0)
            (make-admission-candidate 2 4  now (+ now 200) 80 0 0)
            (make-admission-candidate 3 6  now #f 20 5 -1)
            (make-admission-candidate 4 3  now (+ now 5000) 90 10 2)
            (make-admission-candidate 5 1  (- now 3000) #f 900 0 -1)))
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 50)
                            (let-values (((ord _r urg) (ascent-order-pending-candidates batch now)))
                              (unless (and (equal? (map admission-candidate-enqueue-seq ord) '(1 2 4 3 5 6))
                                           (fx= urg 1))
                                (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-admission-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi ascent-scheduler-plas-sla-admission-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-admission-total-order!)
  (emit-refute-probe! "boundary" "ascent-scheduler-plas-sla-admission:total-order-aging-and-sla-bounds")
  (probe-concurrency-8thread-deterministic-sort!)
  (emit-refute-probe! "concurrency" "ascent-scheduler-plas-sla-admission:concurrent-8thread-deterministic-sort"))
