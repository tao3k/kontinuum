;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/counterfactual_causal_refutation_spec.qnt` directly to the
;;; REAL production Gerbil module:
;;;   - `std/algorithms/counterfactual-causal-refutation.ss`
;;;
;;; Replays every Quint-generated ITF trace against a live `cccr-store` still
;;; bitset engine, verifying sound pre-execution refutation, exact Lyapunov
;;; potential conservation (`remainingDoomed + forbiddenDoomed == totalDoomed`),
;;; zero retry-amnesia loops, zero false rejections, zero wasted concrete builds,
;;; and cost dominance (`totalRefuteUs <= avoidedBuildUs`); plus executes live
;;; boundary & multi-thread concurrency probes emitting structured
;;; `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible? ColdNoveltyServingRegime.)
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation)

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
    (map jint
         (cond
          ((vector? raw) (vector->list raw))
          ((list? raw) raw)
          (else '())))))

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

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((store (cccr-store-create 64 80 12000))
          (prev-forb '())
          (prev-ref 0)
          (prev-amn 0)
          (prev-val 0))
      ;; Register finite doomed class {1..6}
      (for-each (lambda (m) (assert-eq! 'mark-doomed (cccr-mark-doomed-class! store m) #t))
                '(1 2 3 4 5 6))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st      (car xs))
                 (q-forb  (jset-ints (jref st "forbiddenMotifs")))
                 (q-rem   (jint (jref st "remainingDoomed")))
                 (q-ref   (jint (jref st "preExecRefutations")))
                 (q-amn   (jint (jref st "repeatAmnesiaHitsBlocked")))
                 (q-wbld  (jint (jref st "wastedConcreteBuilds")))
                 (q-frej  (jint (jref st "falseRejections")))
                 (q-val   (jint (jref st "validCommits")))
                 (q-rus   (jint (jref st "totalRefuteUs")))
                 (q-aus   (jint (jref st "avoidedBuildUs"))))
            (assert-eq! 'q-zero-wasted q-wbld 0)
            (assert-eq! 'q-zero-false-rej q-frej 0)
            (when (fx> idx 0)
              (let ((d-ref (fx- q-ref prev-ref))
                    (d-amn (fx- q-amn prev-amn))
                    (d-val (fx- q-val prev-val))
                    (added (filter (lambda (m) (not (member m prev-forb))) q-forb)))
                (assert-eq! 'ref-step-bound (and (fx>= d-ref 0) (fx<= d-ref 1)) #t)
                (assert-eq! 'amn-step-bound (and (fx>= d-amn 0) (fx<= d-amn 1)) #t)
                (assert-eq! 'val-step-bound (and (fx>= d-val 0) (fx<= d-val 1)) #t)
                (cond
                 ((pair? added)
                  (let ((m (car added)))
                    (assert-eq! 'precheck-refute-needed (cccr-precheck-fast store m #f) 'refute-needed)
                    (assert-eq! 'gate-refuted
                      (cccr-gate-candidate-fast! store m (fxarithmetic-shift-left 1 m) #f #f (fx+ 1000 m))
                      'refuted-pre-exec)))
                 ((fx> d-amn 0)
                  (assert-eq! 'amnesia-has-forbidden (pair? prev-forb) #t)
                  (let ((m (car prev-forb)))
                    (assert-eq! 'precheck-blocked (cccr-precheck-fast store m #f) 'blocked-unsat-core)
                    (assert-eq! 'gate-blocked
                      (cccr-gate-candidate-fast! store m (fxarithmetic-shift-left 1 m) #f #f (fx+ 1000 m))
                      'blocked-unsat-core)))
                 ((fx> d-val 0)
                  (let ((m (if (fx= (fxand idx 1) 0) 7 8)))
                    (assert-eq! 'precheck-valid (cccr-precheck-fast store m #t) 'valid-fast)
                    (assert-eq! 'gate-valid
                      (cccr-gate-candidate-fast! store m (fxarithmetic-shift-left 1 m) #t #t 0)
                      'admitted-valid))))))
            ;; Verify exact bitset, Lyapunov potential, telemetry, and safety parity on every step
            (assert-eq! 'lyapunov-fast (cccr-lyapunov-potential-fast store) q-rem)
            (assert-eq! 'safe-fast (cccr-safe? store) #t)
            (for-each
              (lambda (m)
                (assert-eq! (list 'forbidden-bit m)
                            (cccr-forbidden-fast? store m)
                            (if (member m q-forb) #t #f)))
              '(1 2 3 4 5 6 7 8))
            (let ((tel (cccr-telemetry store)))
              (assert-eq! 'tel-forbidden-count (tel-ref tel 'forbidden-count) (length q-forb))
              (assert-eq! 'tel-remaining-doomed (tel-ref tel 'remaining-doomed) q-rem)
              (assert-eq! 'tel-refutations (tel-ref tel 'refutations) q-ref)
              (assert-eq! 'tel-amnesia-blocks (tel-ref tel 'amnesia-blocks) q-amn)
              (assert-eq! 'tel-valid-admits (tel-ref tel 'valid-admits) q-val)
              (assert-eq! 'tel-false-rejections (tel-ref tel 'false-rejections) 0)
              (assert-eq! 'tel-wasted-builds (tel-ref tel 'wasted-builds) 0)
              (assert-eq! 'tel-total-refute-us (tel-ref tel 'total-refute-us) q-rus)
              (assert-eq! 'tel-avoided-build-us (tel-ref tel 'avoided-build-us) q-aus))
            (set! prev-forb q-forb)
            (set! prev-ref q-ref)
            (set! prev-amn q-amn)
            (set! prev-val q-val)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Verifies `cccr-store-create` cost-dominance sanitization when `refute-us <= 0`
;; and `build-us < default-refute-us`, verifies M1 peer censorship defense,
;; order-invariant XOR witness digest across permutations, and out-of-range guards.
(def (run-cost-dominance-clamp-and-censorship-defense-probe!)
  ;; 1. Negative refute-us with tiny build-us MUST preserve build-us >= refute-us!
  (let ((st-bad-args (cccr-store-create 64 -10 5)))
    (assert-eq! 'sanitized-refute-us (cccr-store-refute-us st-bad-args) +CCCR-DEFAULT-REFUTE-US+)
    (assert-eq! 'sanitized-build-dominance
                (fx>= (cccr-store-build-us st-bad-args) (cccr-store-refute-us st-bad-args)) #t)
    (assert-eq! 'sanitized-refute-ok
      (cccr-gate-candidate-fast! st-bad-args 1 1 #f #f 999) 'refuted-pre-exec)
    (assert-eq! 'sanitized-safe-after-refute (cccr-safe? st-bad-args) #t))
  ;; 2. Out-of-range guards, unsound witness rejection, and M1 peer censorship defense
  (let ((st (cccr-store-create 32 80 12000)))
    (assert-eq! 'oor-neg-precheck (cccr-precheck-fast st -1 #t) 'out-of-range)
    (assert-eq! 'oor-cap-gate (cccr-gate-candidate-fast! st 32 1 #f #f 7) 'out-of-range)
    (assert-eq! 'oor-mark-doomed (cccr-mark-doomed-class! st -1) #f)
    ;; Unsound witness (concrete-safe?=#t or witness=0) MUST be rejected without poisoning
    (assert-eq! 'unsound-concrete-safe
      (cccr-gate-candidate-fast! st 7 1 #f #t 555) 'rejected-unsound-witness)
    (assert-eq! 'unsound-zero-witness
      (cccr-gate-candidate-fast! st 7 1 #f #f 0) 'rejected-unsound-witness)
    (assert-eq! 'valid-motif-unpoisoned (cccr-forbidden-fast? st 7) #f)
    ;; Peer censorship attempt against valid motif 7 MUST be rejected
    (assert-eq! 'peer-censorship-blocked
      (cccr-admit-peer-clause! st 7 1 12345 (lambda (mid _c) (fx= mid 7)))
      'rejected-peer-censorship)
    (assert-eq! 'peer-valid-unpoisoned (cccr-forbidden-fast? st 7) #f)
    ;; Sound peer clause for doomed motif 2 MUST be admitted and idempotent
    (assert-eq! 'peer-sound-admitted
      (cccr-admit-peer-clause! st 2 4 7777 (lambda (mid _c) (not (fx= mid 2))))
      'admitted-peer-clause)
    (assert-eq! 'peer-sound-idempotent
      (cccr-admit-peer-clause! st 2 4 7777 (lambda (mid _c) (not (fx= mid 2))))
      'already-forbidden)
    (assert-eq! 'witness-ref-exact (cccr-witness-ref-fast st 2) 7777)
    (assert-eq! 'cone-ref-exact (cccr-cone-ref-fast st 2) 4)
    ;; Syncing an already-forbidden motif to mesh must preserve its stored witness (7777), not peer's 9998
    (let ((mesh (byzantine-mesh-create "cccr-sync-node" 3 1 128)))
      (let-values (((verdict mstat slot)
                    (cccr-verify-and-sync-mesh! st mesh 2 4 9998 (lambda (mid _c) (not (fx= mid 2))))))
        (assert-eq! 'mesh-sync-verdict verdict 'already-forbidden)
        (assert-eq! 'mesh-sync-status mstat 'admitted)
        (assert-eq! 'mesh-sync-stored-witness-slot slot (fxand 7777 127))))
    ;; Order-invariant XOR digest across reversed insertion orders
    (let ((s1 (cccr-store-create 64 80 12000))
          (s2 (cccr-store-create 64 80 12000)))
      (cccr-gate-candidate-fast! s1 3 8 #f #f 3003)
      (cccr-gate-candidate-fast! s1 5 32 #f #f 5005)
      (cccr-gate-candidate-fast! s2 5 32 #f #f 5005)
      (cccr-gate-candidate-fast! s2 3 8 #f #f 3003)
      (assert-eq! 'order-invariant-digest (cccr-unsat-core-digest s1) (cccr-unsat-core-digest s2))))
  (displayln "[REFUTE-PROBE] kind=boundary id=counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense"))

;; Live Red-Team Concurrency Probe:
;; Concurrent `cccr-mark-doomed-class!` + `cccr-gate-candidate-fast!` writers vs
;; continuous `cccr-safe?` and `cccr-lyapunov-potential-fast` readers: verifies
;; seqlock-consistent snapshots never yield spurious `#f` or torn invariants.
(def (run-concurrent-seqlock-safe-and-gate-stress-probe!)
  (let* ((st   (cccr-store-create 128 80 12000))
         (go   (make-atomic-fxbox 0))
         (done (make-atomic-fxbox 0))
         (bad  (make-atomic-fxbox 0)))
    (let ((t-w1
            (thread-start!
              (make-thread
                (lambda ()
                  (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                  (let lp ((m 0))
                    (when (fx< m 32)
                      (cccr-mark-doomed-class! st m)
                      (cccr-gate-candidate-fast! st m (fx+ 1 m) #f #f (fx+ 100 m))
                      (lp (fx+ m 1))))
                  (atomic-fxbox-fetch-add! done 1 (memory-order release))))))
          (t-w2
            (thread-start!
              (make-thread
                (lambda ()
                  (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                  (let lp ((m 32))
                    (when (fx< m 64)
                      (cccr-mark-doomed-class! st m)
                      (cccr-gate-candidate-fast! st m (fx+ 1 m) #f #f (fx+ 100 m))
                      (lp (fx+ m 1))))
                  (atomic-fxbox-fetch-add! done 1 (memory-order release))))))
          (t-r
            (thread-start!
              (make-thread
                (lambda ()
                  (let spin () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (spin)))
                  (let lp ((i 0))
                    (when (or (fx< i 300) (fx< (atomic-fxbox-ref done (memory-order acquire)) 2))
                      (unless (cccr-safe? st)
                        (atomic-fxbox-fetch-add! bad 1 (memory-order relaxed)))
                      (let ((pot (cccr-lyapunov-potential-fast st)))
                        (when (or (fx< pot 0) (fx> pot 64))
                          (atomic-fxbox-fetch-add! bad 1 (memory-order relaxed))))
                      (when (fx< i 4000)
                        (lp (fx+ i 1))))))))))
      (atomic-fxbox-set! go 1 (memory-order release))
      (thread-join! t-w1)
      (thread-join! t-w2)
      (thread-join! t-r))
    (assert-eq! 'conc-zero-torn-safe (atomic-fxbox-ref bad (memory-order acquire)) 0)
    (assert-eq! 'conc-final-lyapunov (cccr-lyapunov-potential-fast st) 0)
    (assert-eq! 'conc-final-safe (cccr-safe? st) #t)
    (let ((tel (cccr-telemetry st)))
      (assert-eq! 'conc-final-total-doomed (tel-ref tel 'total-doomed) 64)
      (assert-eq! 'conc-final-forbidden (tel-ref tel 'forbidden-count) 64)))
  (displayln "[REFUTE-PROBE] kind=concurrency id=counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress"))

(def (main . args)
  (when (null? args)
    (fail! "usage: counterfactual-causal-refutation-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-cost-dominance-clamp-and-censorship-defense-probe!)
  (run-concurrent-seqlock-safe-and-gate-stress-probe!)
  (assert-eq! 'cccr-contract-ok
    (engine-contract-admissible? CounterfactualCausalRefutationEngine.
      '((refute-us . 10) (build-us . 100))) #t)
  (assert-eq! 'cccr-contract-reject-over-cost
    (engine-contract-admissible? CounterfactualCausalRefutationEngine.
      '((refute-us . 200) (build-us . 100))) #f)
  ;; Deep-hunt boundary checks: positive motif-cap modulo & ColdNoveltyServingRegime policy dispatch
  (let-values (((m1 _w1) (cccr-reason->motif-and-witness "unsat-core-cap-1" 1))
               ((m5 _w5) (cccr-reason->motif-and-witness "unsat-core-cap-5" 5)))
    (assert-eq! 'cccr-motif-cap-1 m1 0)
    (assert-eq! 'cccr-motif-cap-5 (and (fx>= m5 0) (fx< m5 5)) #t))
  (assert-eq! 'cccr-cold-novelty-doomed
    (cccr-regime-policy ColdNoveltyServingRegime. 3 0) 'conservative-abstract-cone-audit)
  (assert-eq! 'cccr-cold-novelty-clear
    (cccr-regime-policy ColdNoveltyServingRegime. 0 0) 'verified-cold-novelty-pass)
  (displayln "CONFORMANCE-OK"))
