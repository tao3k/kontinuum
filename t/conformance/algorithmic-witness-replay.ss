;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal `leanpoo.counterexample.v1` Algorithmic, Optimization & Algebraic
;;; Witness Replay Oracle (`t/conformance/algorithmic-witness-replay.ss`).
;;;
;;; Replays Lean-synthesized `LeanPoo.Verification.AlgorithmicRefutation` JSON
;;; counterexamples directly against real production Scheme modules and exits
;;; non-zero (`1`) iff the real implementation actively rejects the unsound
;;; optimization, bound violation, or broken algebraic assumption.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :tao3k/kontinuum/std/algorithms/lowmem-asymmetric-silicon
        :tao3k/kontinuum/runtime/decode/canonical-quotient-verifier
        :tao3k/kontinuum/std/algorithms/epistemic-frontier-kernels
        :tao3k/kontinuum/reasoning/evidence/proto-slot-slab
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl)

(export main)

(include "itf-harness.ss")

(def (replay-asymmetric-silicon-energy wit exp act)
  (let* ((k-ops (jref wit "kOps"))
         (tdp   (jref wit "tdpCapMw"))
         (max-c (jref exp "maxAllowedCost"))
         (obs-c (jref act "observedOptCost"))
         (isl   (make-silicon-island-slab))
         (routed (silicon-island-route-slab isl k-ops tdp))
         (e-routed (silicon-island-energy-slab-uj isl routed k-ops))
         (e-cube   (silicon-island-energy-slab-uj isl 2 k-ops))
         (e-vec    (silicon-island-energy-slab-uj isl 1 k-ops))
         (routed-hi (silicon-island-route-slab isl 300 tdp))
         (e-hi      (silicon-island-energy-slab-uj isl routed-hi 300)))
    (unless (and (= e-cube obs-c) (= e-vec max-c) (> e-cube e-vec)
                 (= routed-hi 2) (< e-hi (silicon-island-energy-slab-uj isl 1 300)))
      (displayln "[WITNESS-MODEL-MISMATCH] cube=" e-cube " vec=" e-vec " hi=" routed-hi)
      (exit 0))
    (if (and (not (= routed 2)) (<= e-routed max-c))
      (begin
        (displayln "[WITNESS-REJECTED] asymmetric-silicon rejected naive Cube ("
                   e-cube " uJ > " max-c " uJ), routed=" routed " (" e-routed " uJ)")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] router selected Cube below knee: routed=" routed " e=" e-routed)
        (exit 0)))))

(def (replay-quotient-idempotence wit)
  (let* ((tbl-list (jref wit "table"))
         (n (length tbl-list))
         (qs (make-equivalence-quotient-session n '((1 0))))
         (good-ok? (quotient-verify-table-idempotent? qs))
         (tbl (canonical-quotient-session-canon-table qs)))
    (let lp ((xs tbl-list) (i 0))
      (when (pair? xs)
        (s32vector-set! tbl i (car xs))
        (lp (cdr xs) (+ i 1))))
    (let ((bad-ok? (quotient-verify-table-idempotent? qs)))
      (unless good-ok?
        (displayln "[WITNESS-CONTROL-FAIL] strict identity quotient failed idempotence")
        (exit 0))
      (if (not bad-ok?)
        (begin
          (displayln "[WITNESS-REJECTED] quotient-verify-table-idempotent? rejected non-idempotent table")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] non-idempotent quotient table was erroneously admitted")
          (exit 0))))))

(def (replay-depth-exit-margin wit)
  (let* ((z1  (jref wit "z1"))
         (z2  (jref wit "z2"))
         (rem (jref wit "remBound"))
         (us  (jref wit "checkUs"))
         (tight-ok? (depth-adaptive-exit-safe? z1 z2 rem #t us))
         (safe-ok?  (depth-adaptive-exit-safe? (+ z1 1) z2 rem #t us)))
    (unless safe-ok?
      (displayln "[WITNESS-CONTROL-FAIL] strictly separated margin was rejected")
      (exit 0))
    (if (not tight-ok?)
      (begin
        (displayln "[WITNESS-REJECTED] depth-adaptive-exit-safe? rejected tight boundary z1="
                   z1 " z2=" z2 " rem=" rem)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] tight argmax-flip boundary was erroneously admitted")
        (exit 0)))))

(def (replay-proto-ascent-witness wit)
  (let* ((ent-slots (jref wit "entitySlots"))
         (qry-slots (jref wit "querySlots"))
         (proposer  (jref wit "proposer"))
         (endorser  (jref wit "endorser"))
         (slab      (create-proto-slot-slab))
         (to-sym    (lambda (n) (string->symbol (string-append "slot-" (number->string n)))))
         (ent-syms  (map to-sym ent-slots))
         (qry-syms  (map to-sym qry-slots))
         (ent-mask  (proto-slots->bloom-mask slab ent-syms))
         (qry-mask  (proto-slots->bloom-mask slab qry-syms))
         (sub-mask  (proto-slots->bloom-mask slab (list (car ent-syms))))
         (bad-bloom? (proto-bloom-subsumes? ent-mask qry-mask))
         (ok-bloom?  (proto-bloom-subsumes? ent-mask sub-mask))
         (rule (make-proto-causal-rule
                 "wit-r1" proposer
                 (list (make-proto-rule-clause 'match-proto 'state-ev (list (cons (car ent-syms) '?v)) #f 1))
                 (make-proto-rule-head 'temporal/weight-delta '?v 500 "witness-check")
                 'finite-domain-decrease))
         (entry (make-proto-rule-entry rule 'quarantined proposer #f 1 0 0 0 128 #f))
         (self-grad? (probationary-rule-can-graduate? StrictFourGateCompiler. entry endorser 0))
         (peer-grad? (probationary-rule-can-graduate? StrictFourGateCompiler. entry "independent-verifier" 0)))
    (unless (and ok-bloom? peer-grad?)
      (displayln "[WITNESS-CONTROL-FAIL] ok-bloom=" ok-bloom? " peer-grad=" peer-grad?)
      (exit 0))
    (if (and (not bad-bloom?) (not self-grad?))
      (begin
        (displayln "[WITNESS-REJECTED] proto-ascent rejected missing-slot Bloom query and self-endorsement")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] bad-bloom=" bad-bloom? " self-grad=" self-grad?)
        (exit 0)))))

(def (main . args)
  (when (null? args)
    (displayln "Usage: gxi algorithmic-witness-replay.ss <counterexample.json>")
    (exit 2))
  (let* ((path (car args))
         (doc  (call-with-input-file path read-json))
         (sch  (jref doc "schema"))
         (prop (jref doc "property"))
         (wit  (jref doc "witness"))
         (exp  (jref doc "expected"))
         (act  (jref doc "actual")))
    (unless (string=? sch "leanpoo.counterexample.v1")
      (displayln "[WITNESS-BAD-SCHEMA] " sch)
      (exit 0))
    (cond
      ((string=? prop "asymmetric-silicon-naive-cube-energy-dominance")
       (replay-asymmetric-silicon-energy wit exp act))
      ((string=? prop "quotient-idempotence-closure")
       (replay-quotient-idempotence wit))
      ((string=? prop "depth-adaptive-exit-margin-tightness")
       (replay-depth-exit-margin wit))
      ((string=? prop "proto-ascent-bloom-and-self-endorsement")
       (replay-proto-ascent-witness wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY] " prop)
       (exit 0)))))
