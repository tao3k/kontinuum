;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/dispatch_residency_governor_spec.qnt` directly to the REAL
;;; production Gerbil module:
;;;   - `std/lease/dispatch-residency-governor.ss`

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .@ .+ .o .call)
        :tao3k/kontinuum/std/lease/dispatch-residency-governor)

(include "itf-harness.ss")

(def (jbool st key)
  (if (jref st key) #t #f))

(def (expected-dispatch-mode admitted? lvl)
  (cond
   ((or (not admitted?) (>= lvl 3)) 'fail-closed-deny)
   ((= lvl 2) 'conservative-replay)
   ((= lvl 1) 'pressure-contracted)
   (else      'adaptive-pareto)))

(def (replay-backward-attack-trace! root)
  (let* ((steps (let ((s (jref root "steps"))) (if (vector? s) (vector->list s) s))))
    (for-each
      (lambda (step)
        (let* ((st        (jref step "state"))
               (b-open?   (jbool st "breakerOpen"))
               (admitted? (not b-open?))
               (mg?       (jbool st "memGovOk"))
               (lvl       (jint (jref st "pressureLvl")))
               (claimed?  (jbool st "replayAdmitted"))
               (real-ok?  (dispatch-residency-replay-admissible? admitted? lvl mg?)))
          (assert-eq! 'backward-attack-replay-admissible real-ok? claimed?)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (call-with-input-file path read-all-as-string))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((states (let ((s (jref root "states"))) (if (vector? s) (vector->list s) s))))
        (let lp ((rest states) (idx 0))
          (when (pair? rest)
            (let* ((st        (car rest))
                   (b-open?   (jbool st "breakerOpen"))
                   (admitted? (not b-open?))
                   (mg?       (jbool st "memGovOk"))
                   (lvl       (jint (jref st "pressureLvl")))
                   (tc-max    (jint (jref st "activeTapeCacheMax")))
                   (tc-len    (jint (jref st "tapeCacheLen")))
                   (pol       (derive-adaptive-dispatch-policy DefaultDispatchPolicy. admitted? lvl)))
              (assert-eq! 'mode-match
                (classify-dispatch-residency-mode DispatchResidencyPolicy. #f admitted? lvl)
                (expected-dispatch-mode admitted? lvl))
              (assert-eq! 'zero-gpu-top
                (classify-dispatch-residency-mode DispatchResidencyPolicy. #t admitted? lvl)
                'zero-gpu-bypass)
              (assert-eq! 'tape-cache-max-match (.@ pol tape-cache-max-entries) tc-max)
              (assert-true! 'tape-cache-bounded (<= tc-len tc-max))
              (assert-eq! 'evict-at-cap (dispatch-residency-tape-cache-evict? tc-max tc-max) #t)
              (assert-eq! 'replay-admissible
                (dispatch-residency-replay-admissible? admitted? lvl mg?)
                (and admitted? mg? (< lvl 3)))
              (assert-eq! 'disk-hydrate-admissible
                (dispatch-residency-disk-hydrate-admissible? admitted? lvl)
                (and admitted? (< lvl 2)))
              (assert-eq! 'pin-admissible
                (dispatch-residency-cartridge-pin-admissible? admitted? lvl)
                (and admitted? (< lvl 2)))
              (assert-eq! 'fanout-admissible
                (dispatch-residency-fanout-admissible? admitted? lvl mg? 4)
                (and admitted? mg? (< lvl 3)))
              ;; Safety flags & resource conservation invariants from Quint trace
              (assert-eq! 'no-replay-bypass (jbool st "replayBypassGpu") #f)
              (assert-eq! 'no-disk-hydrate-viol (jbool st "diskHydrateViolated") #f)
              (assert-eq! 'no-mode-spec-viol (jbool st "modeSpecStagedUnderPressure") #f)
              (assert-eq! 'no-fanout-leak (jbool st "fanoutDeniedLeak") #f)
              (assert-eq! 'no-orphan-siblings (jint (jref st "fanoutOrphanSiblings")) 0)
              (assert-eq! 'no-shield-pin-viol (jbool st "shieldPinUnderHighPressure") #f)
              (assert-true! 'replay-seq-bounded (<= (jint (jref st "replaySeqAllocated")) 1))
              (lp (cdr rest) (+ idx 1)))))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): mode lattice across 0..3, replay/prefetch/spec/fanout/TTL caps
  (assert-eq! 'mode-0 (classify-dispatch-residency-mode DispatchResidencyPolicy. #f #t 0) 'adaptive-pareto)
  (assert-eq! 'mode-1 (classify-dispatch-residency-mode DispatchResidencyPolicy. #f #t 1) 'pressure-contracted)
  (assert-eq! 'mode-2 (classify-dispatch-residency-mode DispatchResidencyPolicy. #f #t 2) 'conservative-replay)
  (assert-eq! 'mode-3 (classify-dispatch-residency-mode DispatchResidencyPolicy. #f #t 3) 'fail-closed-deny)
  (assert-eq! 'replay-levels
    (list (dispatch-residency-replay-admissible? #t 0 #t)
          (dispatch-residency-replay-admissible? #t 2 #t)
          (dispatch-residency-replay-admissible? #t 3 #t)
          (dispatch-residency-replay-admissible? #f 0 #t)
          (dispatch-residency-replay-admissible? #t 0 #f))
    '(#t #t #f #f #f))
  (assert-eq! 'prefetch-levels
    (list (dispatch-residency-disk-prefetch-limit #t 0)
          (dispatch-residency-disk-prefetch-limit #t 1)
          (dispatch-residency-disk-prefetch-limit #t 2)
          (dispatch-residency-disk-prefetch-limit #f 0))
    '(2 1 0 0))
  (assert-eq! 'spec-cap-levels
    (list (dispatch-residency-adaptive-spec-cap 8 #t 0)
          (dispatch-residency-adaptive-spec-cap 8 #t 1)
          (dispatch-residency-adaptive-spec-cap 8 #t 2)
          (dispatch-residency-adaptive-spec-cap 0 #t 0))
    '(8 4 0 0))
  (assert-eq! 'fanout-width-levels
    (list (dispatch-residency-fanout-width-cap 8 #t 0)
          (dispatch-residency-fanout-width-cap 8 #t 1)
          (dispatch-residency-fanout-width-cap 8 #t 2)
          (dispatch-residency-fanout-width-cap 8 #t 3))
    '(8 4 1 0))
  (assert-eq! 'ttl-caps
    (list (dispatch-residency-shield-ttl-cap-ms #t 0)
          (dispatch-residency-shield-ttl-cap-ms #t 1)
          (dispatch-residency-shield-ttl-cap-ms #t 2)
          (dispatch-residency-shield-ttl-cap-ms #t 3))
    (list +drg-ttl-cap-normal-ms+ +drg-ttl-cap-warn-ms+ +drg-ttl-cap-high-ms+ +drg-ttl-cap-critical-ms+))
  (assert-eq! 'ttl-floor (dispatch-residency-shield-ttl-ms 100 #f #f #t 0) +drg-min-shield-ttl-ms+)
  (assert-eq! 'ttl-pin-demoted (dispatch-residency-shield-ttl-ms #f #f #t #t 2) +drg-ttl-cap-high-ms+)
  (assert-eq! 'ttl-pin-normal (dispatch-residency-shield-ttl-ms #f #f #t #t 0) +drg-ttl-cap-normal-ms+)
  (assert-eq! 'tape-evict-below (dispatch-residency-tape-cache-evict? 255 256) #f)
  (assert-eq! 'tape-evict-at (dispatch-residency-tape-cache-evict? 256 256) #t)
  (let* ((base-lm (.@ DefaultDispatchPolicy. lm-spec-max-batch))
         (p1 (derive-adaptive-dispatch-policy DefaultDispatchPolicy. #t 1))
         (p1-low-gdn (derive-adaptive-dispatch-policy
                       (.+ DefaultDispatchPolicy. (.o gdn-readonly-max-b: 1))
                       #t 1)))
    (assert-true! 'pressure1-halves-lm-batch (<= (.@ p1 lm-spec-max-batch) (max 8 (quotient base-lm 2))))
    (assert-eq! 'pressure1-gdn-clamps-to-base (.@ p1-low-gdn gdn-readonly-max-b) 1))
  (emit-refute-probe! "boundary" "dispatch-residency-governor:mode-lattice-antitone-caps-and-ttl-clamp")

  ;; Probe 2 (concurrency): 4 concurrent threads hammering a fresh DispatchResidencyGovernor's
  ;; 8 atomic recorders + policy derivation (verifies eager POO slot materialization)
  (let* ((gov (make-dispatch-residency-governor))
         (ts  (map (lambda (tid)
                     (spawn
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 50)
                             (.call gov record-replay-deny!)
                             (.call gov record-disk-hydrate-skip!)
                             (.call gov record-mode-spec-collapse!)
                             (.call gov record-fanout-deny!)
                             (.call gov record-shield-pin-demotion!)
                             (.call gov record-shield-ttl-clamp!)
                             (.call gov record-tape-eviction!)
                             (.call gov record-policy-adapt!)
                             (let ((pol (derive-adaptive-dispatch-policy DefaultDispatchPolicy. #t (modulo (+ tid i) 4))))
                               (assert-true! 'conc-tc-pos (> (.@ pol tape-cache-max-entries) 0)))
                             (lp (+ i 1)))))))
                   '(0 1 2 3))))
    (assert-eq! 'gov-pred (dispatch-residency-governor? gov) #t)
    (for-each thread-join! ts)
    (let ((tel (.call gov telemetry-alist)))
      (for-each
        (lambda (k) (assert-eq! k (cdr (assq k tel)) 200))
        '(replay-denials disk-hydrate-skips mode-spec-collapses fanout-denials
          shield-pin-demotions shield-ttl-clamps tape-evictions policy-adapts)))
    (.call gov reset-metrics!)
    (assert-eq! 'gov-reset-zero (cdr (assq 'replay-denials (.call gov telemetry-alist))) 0))
  (emit-refute-probe! "concurrency" "dispatch-residency-governor:concurrent-eager-poo-telemetry-and-policy-derive"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
