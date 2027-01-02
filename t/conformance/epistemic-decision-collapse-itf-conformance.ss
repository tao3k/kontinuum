;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/epistemic_decision_collapse_spec.qnt` directly to the REAL
;;; production Gerbil module:
;;;   - `std/algorithms/epistemic-decision-collapse.ss`
;;;
;;; Replays every Quint-generated ITF trace against a live
;;; `epistemic-decision-collapse` still-slab instance, verifying bi-temporal
;;; world/policy epoch fencing, surgical dirty-cone invalidation, disjoint-cone
;;; preservation, confidence-gated auto-sealing, and zero stale serves; plus
;;; executes live boundary & multi-thread concurrency probes emitting structured
;;; `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse)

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

(def (jbool v)
  (cond
   ((boolean? v) v)
   ((string? v) (string=? v "true"))
   (else (and v #t))))

(def (jset-ints v)
  (let ((raw (and (or (hash-table? v) (pair? v) (object? v)) (jref v "#set"))))
    (map jint
         (cond
          ((vector? raw) (vector->list raw))
          ((list? raw) raw)
          (else '())))))

(def (ints->mask xs)
  (let lp ((rest xs) (acc 0))
    (if (null? rest)
      acc
      (lp (cdr rest) (fxior acc (fxarithmetic-shift-left 1 (car rest)))))))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (tel-ref tel key)
  (let ((p (assq key tel)))
    (if p (cdr p) #f)))

(def +KEY-SLOT0+ 1001)
(def +KEY-SLOT1+ 2002)
(def +CONE-SLOT0+ 1) ;; bit 0
(def +CONE-SLOT1+ 4) ;; bit 2
(def +MIN-CONF-BP+ 6000)
(def +MIN-CONF-FL+ 0.60)

(def (slot-can-serve? occ? cone pol prob-bp cur-pol dirty-mask)
  (and occ?
       (fx= pol cur-pol)
       (fx= (fxand cone dirty-mask) 0)
       (fx>= prob-bp +MIN-CONF-BP+)))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((dc (epistemic-decision-collapse-create 64 0.75))
          (prev-wep 1)
          (prev-pol 1)
          (prev-dirty 0)
          (prev-l0-hits 0)
          (prev-l1-evals 0)
          (prev-seals 0)
          (prev-esc 0)
          (prev-s0-occ #f)
          (prev-s0-wep 0)
          (prev-s0-pol 0)
          (prev-s0-prob 0)
          (prev-s1-occ #f)
          (prev-s1-wep 0)
          (prev-s1-pol 0)
          (prev-s1-prob 0))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st        (car xs))
                 (q-wep     (jint (jref st "curWorldEpoch")))
                 (q-pol     (jint (jref st "curPolicyEpoch")))
                 (q-dirty   (ints->mask (jset-ints (jref st "dirtyFacts"))))
                 (q-s0-occ  (jbool (jref st "slot0Occupied")))
                 (q-s0-wep  (jint (jref st "slot0WorldEpoch")))
                 (q-s0-pol  (jint (jref st "slot0PolicyEpoch")))
                 (q-s0-prob (jint (jref st "slot0ProbBp")))
                 (q-s1-occ  (jbool (jref st "slot1Occupied")))
                 (q-s1-wep  (jint (jref st "slot1WorldEpoch")))
                 (q-s1-pol  (jint (jref st "slot1PolicyEpoch")))
                 (q-s1-prob (jint (jref st "slot1ProbBp")))
                 (q-hits    (jint (jref st "l0Hits")))
                 (q-evals   (jint (jref st "l1Evals")))
                 (q-seals   (jint (jref st "l1AutoSeals")))
                 (q-esc     (jint (jref st "l2Escalations")))
                 (q-stale   (jint (jref st "staleServes"))))
            (assert-eq! 'quint-zero-stale q-stale 0)
            (when (fx> idx 0)
              (let ((d-wep   (fx- q-wep prev-wep))
                    (d-pol   (fx- q-pol prev-pol))
                    (d-evals (fx- q-evals prev-l1-evals))
                    (d-seals (fx- q-seals prev-seals))
                    (d-esc   (fx- q-esc prev-esc))
                    (d-hits  (fx- q-hits prev-l0-hits))
                    (added-dirty   (fxand q-dirty (fxnot prev-dirty)))
                    (cleared-dirty (fxand prev-dirty (fxnot q-dirty))))
                (assert-eq! 'hits-step-bound (and (fx>= d-hits 0) (fx<= d-hits 1)) #t)
                (assert-eq! 'seals-step-bound (and (fx>= d-seals 0) (fx<= d-seals 1)) #t)
                (cond
                 ((fx> d-pol 0)
                  (assert-eq! 'policy-bump-step (epistemic-decision-collapse-bump-policy-epoch! dc) q-pol))
                 ((fx> d-wep 0)
                  (cond
                   ((not (fx= added-dirty 0))
                    (assert-eq! 'retract-step (epistemic-decision-collapse-retract-facts! dc added-dirty) q-wep))
                   ((not (fx= cleared-dirty 0))
                    (assert-eq! 'reverify-step (epistemic-decision-collapse-reverify-facts! dc cleared-dirty #f) q-wep))
                   (else
                    ;; Idempotent retract or reverify on an already-set/already-clear bit
                    (let ((bit (if (not (fx= q-dirty 0))
                                 (fxand q-dirty (fx- 0 q-dirty))
                                 1)))
                      (if (not (fx= (fxand q-dirty bit) 0))
                        (assert-eq! 'retract-idem (epistemic-decision-collapse-retract-facts! dc bit) q-wep)
                        (assert-eq! 'reverify-idem (epistemic-decision-collapse-reverify-facts! dc bit #f) q-wep))))))
                 ((fx> d-evals 0)
                  (epistemic-decision-collapse-record-eval! dc)
                  (when (fx> d-esc 0)
                    (epistemic-decision-collapse-record-escalation! dc))
                  (let ((s0-changed? (or (not (eq? q-s0-occ prev-s0-occ))
                                         (not (fx= q-s0-wep prev-s0-wep))
                                         (not (fx= q-s0-pol prev-s0-pol))
                                         (not (fx= q-s0-prob prev-s0-prob))))
                        (s1-changed? (or (not (eq? q-s1-occ prev-s1-occ))
                                         (not (fx= q-s1-wep prev-s1-wep))
                                         (not (fx= q-s1-pol prev-s1-pol))
                                         (not (fx= q-s1-prob prev-s1-prob)))))
                    (cond
                     ((and (fx> d-seals 0) s1-changed?)
                      (assert-eq! 'seal-slot1
                        (epistemic-decision-collapse-seal!
                          dc +KEY-SLOT1+ +CONE-SLOT1+ q-s1-wep q-s1-pol 1
                          (fl/ (exact->inexact q-s1-prob) 10000.0) "opt1" #f)
                        #t))
                     ((and (fx> d-seals 0) s0-changed?)
                      (assert-eq! 'seal-slot0
                        (epistemic-decision-collapse-seal!
                          dc +KEY-SLOT0+ +CONE-SLOT0+ q-s0-wep q-s0-pol 0
                          (fl/ (exact->inexact q-s0-prob) 10000.0) "opt0" #f)
                        #t))
                     ((fx> d-seals 0)
                      ;; Re-seal with identical values on whichever slot is eligible
                      (let ((s0-ok? (and q-s0-occ (fx= q-s0-wep q-wep) (fx= q-s0-pol q-pol)
                                         (fx= (fxand +CONE-SLOT0+ q-dirty) 0))))
                        (if s0-ok?
                          (assert-eq! 'reseal-slot0
                            (epistemic-decision-collapse-seal!
                              dc +KEY-SLOT0+ +CONE-SLOT0+ q-s0-wep q-s0-pol 0
                              (fl/ (exact->inexact q-s0-prob) 10000.0) "opt0" #f)
                            #t)
                          (assert-eq! 'reseal-slot1
                            (epistemic-decision-collapse-seal!
                              dc +KEY-SLOT1+ +CONE-SLOT1+ q-s1-wep q-s1-pol 1
                              (fl/ (exact->inexact q-s1-prob) 10000.0) "opt1" #f)
                            #t))))
                     (else
                      ;; Rejected L1 seal (stale epoch, dirty cone, or low confidence)
                      (let ((low-prob (if (fx> d-esc 0) 0.55 0.82))
                            (eval-wep (if (fx> d-esc 0) q-wep (fx- q-wep 1))))
                        (assert-eq! 'seal-rejected
                          (epistemic-decision-collapse-seal!
                            dc +KEY-SLOT0+ +CONE-SLOT0+ eval-wep q-pol 0 low-prob "opt0" #f)
                          #f))))))
                 ((fx> d-hits 0)
                  (let* ((ok0 (slot-can-serve? q-s0-occ +CONE-SLOT0+ q-s0-pol q-s0-prob q-pol q-dirty))
                         (ok1 (slot-can-serve? q-s1-occ +CONE-SLOT1+ q-s1-pol q-s1-prob q-pol q-dirty))
                         (target-key  (if ok0 +KEY-SLOT0+ +KEY-SLOT1+))
                         (target-cone (if ok0 +CONE-SLOT0+ +CONE-SLOT1+))
                         (target-win  (if ok0 0 1)))
                    (assert-eq! 'hit-has-eligible-slot (or ok0 ok1) #t)
                    (let-values (((hit? status win _pf _txt _lv _c _w _p)
                                  (epistemic-decision-collapse-lookup! dc target-key +MIN-CONF-FL+ #f target-cone)))
                      (assert-eq! 'l0-hit-ok hit? #t)
                      (assert-eq! 'l0-hit-status status 'fast-hit)
                      (assert-eq! 'l0-hit-winner win target-win)))))))
            ;; Verify exact state & read-only lookup-fast parity on EVERY step
            (assert-eq! 'world-epoch (epistemic-decision-collapse-world-epoch dc) q-wep)
            (assert-eq! 'policy-epoch (epistemic-decision-collapse-policy-epoch dc) q-pol)
            (assert-eq! 'dirty-mask (epistemic-decision-collapse-dirty-mask dc) q-dirty)
            (assert-eq! 'safe (epistemic-decision-collapse-safe? dc) #t)
            (let* ((want0 (slot-can-serve? q-s0-occ +CONE-SLOT0+ q-s0-pol q-s0-prob q-pol q-dirty))
                   (want1 (slot-can-serve? q-s1-occ +CONE-SLOT1+ q-s1-pol q-s1-prob q-pol q-dirty))
                   (f0    (epistemic-decision-collapse-lookup-fast dc +KEY-SLOT0+ +MIN-CONF-BP+ #f +CONE-SLOT0+))
                   (f1    (epistemic-decision-collapse-lookup-fast dc +KEY-SLOT1+ +MIN-CONF-BP+ #f +CONE-SLOT1+))
                   (p0    (epistemic-decision-collapse-probe-slot-fast! dc +KEY-SLOT0+ +MIN-CONF-BP+ +CONE-SLOT0+))
                   (p1    (epistemic-decision-collapse-probe-slot-fast! dc +KEY-SLOT1+ +MIN-CONF-BP+ +CONE-SLOT1+)))
              (assert-eq! 'fast-slot0-parity (fx>= f0 0) want0)
              (assert-eq! 'fast-slot1-parity (fx>= f1 0) want1)
              (assert-eq! 'probe-slot0-parity (fx>= p0 0) want0)
              (assert-eq! 'probe-slot1-parity (fx>= p1 0) want1))
            (let ((tel (epistemic-decision-collapse-telemetry dc)))
              (assert-eq! 'tel-hits (tel-ref tel 'fast-hits) q-hits)
              (assert-eq! 'tel-evals (tel-ref tel 'metal-evals) q-evals)
              (assert-eq! 'tel-seals (tel-ref tel 'auto-seals) q-seals)
              (assert-eq! 'tel-esc (tel-ref tel 'escalations) q-esc)
              (assert-eq! 'tel-stale (tel-ref tel 'stale-serves) 0))
            (set! prev-wep q-wep)
            (set! prev-pol q-pol)
            (set! prev-dirty q-dirty)
            (set! prev-l0-hits q-hits)
            (set! prev-l1-evals q-evals)
            (set! prev-seals q-seals)
            (set! prev-esc q-esc)
            (set! prev-s0-occ q-s0-occ)
            (set! prev-s0-wep q-s0-wep)
            (set! prev-s0-pol q-s0-pol)
            (set! prev-s0-prob q-s0-prob)
            (set! prev-s1-occ q-s1-occ)
            (set! prev-s1-wep q-s1-wep)
            (set! prev-s1-pol q-s1-pol)
            (set! prev-s1-prob q-s1-prob)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Exercises power-of-two capacity overflow guard, negative winner rejection,
;; contaminated & stale-epoch seal rejection, and bi-temporal bit-epoch zombie
;; blocking across both `lookup!` and `lookup-fast` with zero disjoint collateral.
(def (run-pow2-guard-negative-winner-and-bit-epoch-probe!)
  ;; 1. Capacity rounding & overflow fail-closed guard
  (let ((dc16 (epistemic-decision-collapse-create 10 0.75))
        (dc32 (epistemic-decision-collapse-create 17 0.75)))
    (assert-eq! 'cap-16 (epistemic-decision-collapse-cap dc16) 16)
    (assert-eq! 'cap-32 (epistemic-decision-collapse-cap dc32) 32))
  (let ((caught? #f))
    (with-catch
      (lambda (_e) (set! caught? #t))
      (lambda () (epistemic-decision-collapse-create (fxarithmetic-shift-left 1 51) 0.75)))
    (assert-eq! 'pow2-overflow-rejected caught? #t))
  ;; 2. Negative winner, contaminated, and below-threshold rejection + bit-epoch zombie block
  (let ((dc (epistemic-decision-collapse-create 32 0.75)))
    (assert-eq! 'neg-winner-rejected
      (epistemic-decision-collapse-seal! dc 42 1 1 1 -1 0.95 "bad" #f) #f)
    (assert-eq! 'contaminated-rejected
      (epistemic-decision-collapse-seal! dc 42 1 1 1 0 0.95 "bad" #f #t) #f)
    (assert-eq! 'below-thr-rejected
      (epistemic-decision-collapse-seal! dc 42 1 1 1 0 0.50 "low" #f) #f)
    (assert-eq! 'seal-cone0
      (epistemic-decision-collapse-seal! dc 42 1 1 1 2 0.92 "ok0" #f) #t)
    (assert-eq! 'seal-cone2
      (epistemic-decision-collapse-seal! dc 43 4 1 1 3 0.94 "ok2" #f) #t)
    (assert-eq! 'fast-hit-before-mut
      (epistemic-decision-collapse-lookup-fast dc 42 7000 #f 1) 2)
    ;; Mutate fact bit 0 (dirty stays 0, bit-epochs[0] advances to 2)
    (assert-eq! 'commit-fact0 (epistemic-decision-collapse-commit-fact-change! dc 1) 2)
    (assert-eq! 'dirty-zero-after-commit (epistemic-decision-collapse-dirty-mask dc) 0)
    (assert-eq! 'bit0-epoch (epistemic-decision-collapse-bit-epoch dc 0) 2)
    (assert-eq! 'fast-zombie-blocked
      (epistemic-decision-collapse-lookup-fast dc 42 7000 #f 1) +EDC-FAST-CONE-DIRTY+)
    (let-values (((hit? status _w _pf _wt _lv _c _we _pe) (epistemic-decision-collapse-lookup! dc 42 0.70 #f 1)))
      (assert-eq! 'lookup-zombie-blocked hit? #f)
      (assert-eq! 'lookup-zombie-status status 'cone-epoch-stale))
    ;; Disjoint cone {2} remains 100% preserved!
    (assert-eq! 'disjoint-fast-preserved
      (epistemic-decision-collapse-lookup-fast dc 43 7000 #f 4) 3)
    ;; Foreign revocation epoch sync must advance monotonically and ignore stale epochs
    (assert-eq! 'sync-frev-advance (epistemic-decision-collapse-sync-foreign-rev-epoch! dc 5) 5)
    (assert-eq! 'sync-frev-stale-ignored (epistemic-decision-collapse-sync-foreign-rev-epoch! dc 3) 5)
    (assert-eq! 'sync-frev-observed (epistemic-decision-collapse-foreign-rev-epoch dc) 5)
    (assert-eq! 'safe-after-boundary (epistemic-decision-collapse-safe? dc) #t))
  (displayln "[REFUTE-PROBE] kind=boundary id=epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch"))

;; Live Red-Team Concurrency Probe:
;; Concurrent `commit-fact-change!` vs `lookup-fast` and `lookup!` under real
;; multi-thread interleavings: verifies zero zombie serves once `world-epoch`
;; advances past a sealed slot's `bit-epoch` and zero torn reads.
(def (run-concurrent-commit-fact-change-vs-lookup-fast-probe!)
  (let trial ((t 0))
    (when (fx< t 16)
      (let* ((dc   (epistemic-decision-collapse-create 64 0.75))
             (go   (make-atomic-fxbox 0))
             (done (make-atomic-fxbox 0))
             (bad  (make-atomic-fxbox 0)))
        (assert-eq! 'trial-seal0 (epistemic-decision-collapse-seal! dc 101 1 1 1 1 0.95 "a" #f) #t)
        (assert-eq! 'trial-seal2 (epistemic-decision-collapse-seal! dc 102 4 1 1 2 0.95 "b" #f) #t)
        (let ((t-writer
                (thread-start!
                  (make-thread
                    (lambda ()
                      (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                      (epistemic-decision-collapse-commit-fact-change! dc 1)
                      (atomic-fxbox-set! done 1 (memory-order release))))))
              (t-reader
                (thread-start!
                  (make-thread
                    (lambda ()
                      (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                      (let lp ((i 0))
                        (when (fx< i 200)
                          (let ((after? (fx= (atomic-fxbox-ref done (memory-order acquire)) 1))
                                (r0     (epistemic-decision-collapse-lookup-fast dc 101 7000 #f 1))
                                (r2     (epistemic-decision-collapse-lookup-fast dc 102 7000 #f 4)))
                            (when (and after? (fx>= r0 0))
                              (atomic-fxbox-fetch-add! bad 1 (memory-order relaxed)))
                            (when (not (fx= r2 2))
                              (atomic-fxbox-fetch-add! bad 1 (memory-order relaxed))))
                          (lp (fx+ i 1)))))))))
          (atomic-fxbox-set! go 1 (memory-order release))
          (thread-join! t-writer)
          (thread-join! t-reader))
        (assert-eq! 'concurrent-zero-zombies (atomic-fxbox-ref bad (memory-order acquire)) 0)
        (assert-eq! 'post-commit-fast-blocked
          (epistemic-decision-collapse-lookup-fast dc 101 7000 #f 1) +EDC-FAST-CONE-DIRTY+)
        (assert-eq! 'post-commit-disjoint-hit
          (epistemic-decision-collapse-lookup-fast dc 102 7000 #f 4) 2)
        (assert-eq! 'post-commit-safe (epistemic-decision-collapse-safe? dc) #t))
      (trial (fx+ t 1))))
  (displayln "[REFUTE-PROBE] kind=concurrency id=epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast"))

(def (main . args)
  (when (null? args)
    (fail! "usage: epistemic-decision-collapse-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-pow2-guard-negative-winner-and-bit-epoch-probe!)
  (run-concurrent-commit-fact-change-vs-lookup-fast-probe!)
  (assert-eq! 'edc-contract-ok
    (engine-contract-admissible? EpistemicDecisionCollapseEngine.
      '((slot-world-epoch . 2) (max-cone-bit-epoch . 1))) #t)
  (assert-eq! 'edc-contract-reject-behind
    (engine-contract-admissible? EpistemicDecisionCollapseEngine.
      '((slot-world-epoch . 1) (max-cone-bit-epoch . 2))) #f)
  ;; Deep-hunt boundary checks: foreign seal rev-epoch capture, foreign-revoked lookup!,
  ;; and positive-pbp atomic hydration
  (let ((dc (epistemic-decision-collapse-create 64 0.70)))
    (epistemic-decision-collapse-sync-foreign-rev-epoch! dc 3)
    (assert-eq! 'deep-edc-seal-foreign-cur
      (epistemic-decision-collapse-seal! dc 801 1 1 1 2 0.95 "f801" #f #f #f 5 #f) #t)
    (let-values (((hit? st _w _p _t _l _c _we _pe)
                  (epistemic-decision-collapse-lookup! dc 801 0.70 #f 1)))
      (assert-eq! 'deep-edc-foreign-hit hit? #t)
      (assert-eq! 'deep-edc-foreign-hit-st st 'fast-hit))
    (epistemic-decision-collapse-sync-foreign-rev-epoch! dc 4)
    (let-values (((hit? st _w _p _t _l _c _we _pe)
                  (epistemic-decision-collapse-lookup! dc 801 0.70 #f 2)))
      (assert-eq! 'deep-edc-foreign-revoked-hit hit? #f)
      (assert-eq! 'deep-edc-foreign-revoked-st st 'foreign-revoked))
    (let-values (((hok? hyd _skip hst)
                  (epistemic-decision-collapse-hydrate-slots-atomic! dc 1 (list (vector 802 1 1 1 1 9100 "h802")))))
      (assert-eq! 'deep-edc-hydrate-ok hok? #t)
      (assert-eq! 'deep-edc-hydrate-count hyd 1)
      (assert-eq! 'deep-edc-hydrate-st hst 'hydrated)))
  (displayln "CONFORMANCE-OK"))
