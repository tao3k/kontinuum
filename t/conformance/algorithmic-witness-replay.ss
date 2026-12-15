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
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/runtime/decode/prewarm-egraph-autolock)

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

(def (replay-ascent-stale-epoch wit)
  (let* ((cap       (jref wit "domainCap"))
         (fact-ep   (jref wit "factEpoch"))
         (alive?    (jref wit "branchAlive"))
         (dmask     (jref wit "deltaMask"))
         (cur-st    (jref wit "curStratum"))
         (next-st   (jref wit "nextStratum"))
         (st        (ascent-fixpoint-create cap 1))
         (_         (ascent-fixpoint-lineage-retract! st 0)) ;; epoch -> 2
         (cur-ep    (ascent-fixpoint-epoch st))
         (ok-str?   (ascent-fixpoint-advance-stratum! st cur-st))
         (bad-str?  (ascent-fixpoint-advance-stratum! st next-st))
         (bad-adm?  (ascent-fixpoint-delta-admit! st dmask fact-ep alive?))
         (known0    (ascent-fixpoint-known-mask st))
         (ok-adm?   (ascent-fixpoint-delta-admit! st dmask cur-ep #t)))
    (unless (and ok-str? ok-adm? (fx= cur-ep 2))
      (displayln "[WITNESS-CONTROL-FAIL] ok-str=" ok-str? " ok-adm=" ok-adm? " cur-ep=" cur-ep)
      (exit 0))
    (if (and (not bad-adm?) (not bad-str?) (fx= known0 0))
      (begin
        (displayln "[WITNESS-REJECTED] ascent-fixpoint rejected stale-epoch M6 delta and stratum regression")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] bad-adm=" bad-adm? " bad-str=" bad-str? " known0=" known0)
        (exit 0)))))

(def (replay-hierarchical-ring-bound wit exp act)
  (let* ((max-slots (jref wit "maxSlots"))
         (slot-b    (jref wit "slotBytes"))
         (m         (jref wit "milestones"))
         (max-c     (jref exp "maxAllowedCost"))
         (flat-c    (jref act "observedOptCost"))
         (st        (resume-ring-create max-slots slot-b)))
    (let lp ((i 0))
      (when (fx< i m)
        (resume-ring-append-commit! st #t)
        (lp (fx+ i 1))))
    (let ((ring-b (resume-ring-active-bytes st))
          (dur    (resume-ring-durable-milestones st))
          (comps  (resume-ring-compactions st)))
      (unless (and (fx= dur m) (fx>= comps 1))
        (displayln "[WITNESS-CONTROL-FAIL] dur=" dur " comps=" comps)
        (exit 0))
      (if (and (fx<= ring-b max-c) (fx< ring-b flat-c))
        (begin
          (displayln "[WITNESS-REJECTED] hierarchical-ring active-bytes=" ring-b
                     " <= " max-c " < flat-table=" flat-c)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] ring-b=" ring-b " max=" max-c " flat=" flat-c)
          (exit 0))))))

(def (replay-cartridge-probation-and-cap wit)
  (let* ((ep        (jref wit "schemaEpoch"))
         (ceil      (jref wit "hostCapCeiling"))
         (bad-cap   (jref wit "foreignEscalatedCap"))
         (ok-cap    (jref wit "foreignConfinedCap"))
         (ns-id     (jref wit "namespaceId"))
         (hits      (jref wit "originHits"))
         (bank      (skill-cartridge-bank-create ep "iface-v1" "gram-v1" ceil 32 7500))
         (bad-sub?  (cartridge-cap-subset? bad-cap ceil))
         (ok-sub?   (cartridge-cap-subset? ok-cap ceil)))
    (let-values (((esc-ok? esc-reason _s0)
                  (skill-cartridge-bank-import! bank ep "iface-v1" "gram-v1"
                    bad-cap ns-id #t hits 101 1 0 9000 "esc"))
                 ((for-ok? _r1 _s1)
                  (skill-cartridge-bank-import! bank ep "iface-v1" "gram-v1"
                    ok-cap ns-id #t hits 102 1 0 9000 "foreign-probation"))
                 ((nat-ok? _r2 _s2)
                  (skill-cartridge-bank-import! bank ep "iface-v1" "gram-v1"
                    ok-cap 0 #t 1 103 1 0 9000 "native-l0" 1)))
      (let-values (((for-hit? for-st _ns1 _lp1 _c1 _w1 _p1 _t1)
                    (skill-cartridge-bank-lookup bank 102))
                   ((nat-hit? nat-st _ns2 _lp2 _c2 _w2 _p2 _t2)
                    (skill-cartridge-bank-lookup bank 103)))
        (unless (and ok-sub? for-ok? nat-ok? nat-hit? (eq? nat-st 'l0-active))
          (displayln "[WITNESS-CONTROL-FAIL] ok-sub=" ok-sub? " for-ok=" for-ok?
                     " nat-ok=" nat-ok? " nat-hit=" nat-hit? " nat-st=" nat-st)
          (exit 0))
        (if (and (not bad-sub?) (not esc-ok?) (eq? esc-reason 'rejected-cap-escalation)
                 (not for-hit?) (eq? for-st 'probation-blocked))
          (begin
            (displayln "[WITNESS-REJECTED] cartridge-bank blocked cap escalation and zero-proof foreign L0 promotion")
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] bad-sub=" bad-sub? " esc-ok=" esc-ok?
                       " for-hit=" for-hit? " for-st=" for-st)
            (exit 0)))))))

(def (replay-egraph-non-zero-ulp wit)
  (let* ((base-us  (exact->inexact (jref wit "baseUs")))
         (cand-us  (exact->inexact (jref wit "candUs")))
         (zulp?    (jref wit "zeroUlpExact"))
         (bad-win? (persistent-megakernel-winner-better? zulp? cand-us base-us))
         (ok-win?  (persistent-megakernel-winner-better? #t cand-us base-us))
         (cands    (persistent-megakernel-canonicalize-candidates
                     '((legacy-2tuple 128) (full-pvm 0 2) (direct-proj 256 0) (full-pvm 256 2))
                     4 16384)))
    (unless (and ok-win? (fx= (length cands) 1))
      (displayln "[WITNESS-CONTROL-FAIL] ok-win=" ok-win? " cands=" cands)
      (exit 0))
    (if (not bad-win?)
      (begin
        (displayln "[WITNESS-REJECTED] prewarm-egraph-autolock rejected 1-ULP faster rewrite and malformed tuples")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] bad-win=" bad-win?)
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
      ((string=? prop "ascent-stale-epoch-and-stratum-regression")
       (replay-ascent-stale-epoch wit))
      ((string=? prop "hierarchical-ring-flat-memory-domination")
       (replay-hierarchical-ring-bound wit exp act))
      ((string=? prop "cartridge-skip-probation-fastpath")
       (replay-cartridge-probation-and-cap wit))
      ((string=? prop "egraph-rewrite-non-zero-ulp-fastpath")
       (replay-egraph-non-zero-ulp wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY] " prop)
       (exit 0)))))
