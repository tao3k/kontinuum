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
        :tao3k/kontinuum/runtime/decode/prewarm-egraph-autolock
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/std/lease/execution-residency-governor
        :tao3k/kontinuum/std/lease/sparse-expert-residency
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        (only-in :clan/poo/object .@ .o .+ .call)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter
        :tao3k/kontinuum/std/lease/hybrid-compute-offload-router
        :tao3k/kontinuum/std/algorithms/epistemic-sync-governor
        :tao3k/kontinuum/std/lease/residency-headroom
        :tao3k/kontinuum/std/ops/event-latch-ops
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-compaction-focal-policy
        :tao3k/kontinuum/std/algorithms/lossless-gemv-cegar-planner
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/std/algorithms/stratified-quant
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-codec
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/std/algorithms/plas-tree-reshaper
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/std/algorithms/moe-spine-shaper
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/std/lease/moe-exfold-tripath)

(export main)

(include "itf-harness.ss")
(include "algorithmic-witness-replay-ext.ss")
(include "algorithmic-witness-replay-ext2.ss")
(include "algorithmic-witness-replay-ext3.ss")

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

(def (replay-seqlock-ab-fallback wit exp)
  (let* ((exp-gen (jref exp "selectedGen"))
         (dir     (string-append "/tmp/leanpoo-ab-witness-"
                    (number->string (##os-getpid)) "-"
                    (number->string (inexact->exact (floor (* 1000000 (time->seconds (current-time))))))))
         (dc1     (epistemic-decision-collapse-create 32 0.75))
         (dc2     (epistemic-decision-collapse-create 32 0.75))
         (dc3     (epistemic-decision-collapse-create 32 0.75)))
    (epistemic-decision-collapse-seal! dc1 1001 1 1 1 0 0.92 "gen1-intact" #f #f)
    (let ((c1 (decision-packstore-commit! dir dc1 "m-ab-wit" "bilinear")))
      (epistemic-decision-collapse-seal! dc2 1002 2 1 1 1 0.96 "gen2-corrupt" #f #f)
      (let* ((c2   (decision-packstore-commit! dir dc2 "m-ab-wit" "bilinear"))
             (g2   (decision-packstore-commit-receipt-generation c2))
             (tp2  (decision-packstore-texts-path dir g2)))
        (call-with-output-file [path: tp2 create: 'maybe truncate: #t]
          (lambda (p) (write-u8 255 p) (write-u8 0 p) (write-u8 255 p)))
        (let* ((h-fb  (decision-packstore-hydrate! dir dc3 "m-ab-wit" "bilinear"))
               (ok?   (decision-packstore-hydrate-receipt-ok? h-fb))
               (got-g (decision-packstore-hydrate-receipt-generation h-fb)))
          (with-catch void (lambda ()
            (for-each (lambda (fn) (with-catch void (lambda () (delete-file (path-expand fn dir)))))
                      (directory-files dir))
            (delete-directory dir)))
          (unless (and (decision-packstore-commit-receipt-ok? c1)
                       (decision-packstore-commit-receipt-ok? c2))
            (displayln "[WITNESS-CONTROL-FAIL] A/B commits failed")
            (exit 0))
          (if (and ok? (fx= got-g exp-gen))
            (begin
              (displayln "[WITNESS-REJECTED] decision-packstore fell back to intact gen=" got-g
                         " instead of naive total loss (0)")
              (exit 1))
            (begin
              (displayln "[WITNESS-UNREJECTED] hydrate ok=" ok? " gen=" got-g " expected=" exp-gen)
              (exit 0))))))))

(def (replay-mcde-uncertified-exit wit)
  (let* ((layers   (jref wit "totalLayers"))
         (min-rec  (jref wit "minRecLayer"))
         (lip      (jref wit "lipPerLayer"))
         (layer    (jref wit "layer"))
         (z1       (jref wit "z1"))
         (z2       (jref wit "z2"))
         (check-us (jref wit "checkUs"))
         (slice-us (jref wit "sliceUs"))
         (st       (mcde-store-create layers min-rec lip))
         (bad-st   (mcde-probe-layer-fast st layer z1 z2 check-us slice-us))
         (ok-st    (mcde-probe-layer-fast st layer (+ z2 3000) z2 check-us slice-us)))
    (unless (fx= ok-st +MCDE-STATUS-CERTIFIED-EXIT+)
      (displayln "[WITNESS-CONTROL-FAIL] ok-st=" ok-st)
      (exit 0))
    (if (fx= bad-st +MCDE-STATUS-CONTINUE-MARGIN+)
      (begin
        (displayln "[WITNESS-REJECTED] mcde-probe-layer-fast rejected uncertified greedy exit at z1="
                   z1 " z2=" z2 " status=" bad-st)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] mcde admitted uncertified exit status=" bad-st)
        (exit 0)))))

(def (replay-reversible-cone-rewind wit exp act)
  (let* ((c-steps  (jref wit "coneSteps"))
         (d-steps  (jref wit "disjointSteps"))
         (step-us  (jref wit "stepUs"))
         (bad-op   (jref wit "invalidOp"))
         (max-c    (jref exp "maxAllowedCost"))
         (full-c   (jref act "observedOptCost"))
         (slab     (reversible-slab-create 64 128)))
    (reversible-slab-init-cell! slab 0 100 1)
    (reversible-slab-init-cell! slab 1 500 2)
    (let ((bad-adm? (reversible-slab-apply-delta! slab 0 bad-op 7 1)))
      (let lp ((i 0))
        (when (fx< i c-steps)
          (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ 10 1)
          (lp (fx+ i 1))))
      (let lp ((i 0))
        (when (fx< i d-steps)
          (reversible-slab-apply-delta! slab 1 +REC-OP-ADD+ 1 2)
          (lp (fx+ i 1))))
      (let* ((reverted (reversible-slab-rewind-cone! slab 1))
             (c0       (reversible-slab-read-cell-fast slab 0))
             (c1       (reversible-slab-read-cell-fast slab 1))
             (obs-cost (fx* reverted step-us)))
        (unless (and (fx= c0 100) (fx= c1 (+ 500 d-steps)))
          (displayln "[WITNESS-CONTROL-FAIL] c0=" c0 " c1=" c1)
          (exit 0))
        (if (and (not bad-adm?) (fx<= obs-cost max-c) (fx< obs-cost full-c))
          (begin
            (displayln "[WITNESS-REJECTED] reversible-slab rejected non-invertible op=" bad-op
                       " and rewound cone cost=" obs-cost " <= " max-c " < full=" full-c)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] bad-adm=" bad-adm? " obs-cost=" obs-cost)
            (exit 0)))))))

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
      ((string=? prop "seqlock-ab-naive-single-candidate-fallback")
       (replay-seqlock-ab-fallback wit exp))
      ((string=? prop "mcde-naive-uncertified-early-exit")
       (replay-mcde-uncertified-exit wit))
      ((string=? prop "reversible-cone-rewind-vs-full-recompute-cost")
       (replay-reversible-cone-rewind wit exp act))
      ((string=? prop "graph-diff-overlapping-write-conflict")
       (replay-graph-diff-overlap wit))
      ((string=? prop "sediment-naive-ttl-eviction")
       (replay-sediment-naive-ttl wit))
      ((string=? prop "worklist-dred-cyclic-zombie")
       (replay-worklist-dred-cycle wit))
      ((string=? prop "pareto-goodhart-rank0")
       (replay-pareto-goodhart wit exp act))
      ((string=? prop "naive-eager-flat-mount-preserves-gpu-kv-budget")
       (replay-causal-cut-naive-recency wit))
      ((string=? prop "right-affine-operator-composition-is-commutative")
       (replay-epistemic-affine-commutativity wit))
      ((string=? prop "naive-static-oversubscribe-preserves-memory-floor-and-pinning-reserve")
       (replay-memory-floor-oversubscribe wit))
      ((string=? prop "naive-single-pass-overdelete-preserves-alt-supported-workaround")
       (replay-memory-blind-overdelete wit))
      ((string=? prop "naive-mvcc-read-preserves-ephemeral-whatif-branch-isolation")
       (replay-mvcc-whatif-committed-leak wit))
      ((string=? prop "naive-sink-tail-eviction-satisfies-ratio-floor-and-lease-conservation")
       (replay-fabric-naive-sink-tail-evict wit))
      ((string=? prop "naive-unguarded-exec-admit-under-high-pressure-and-stale-token-release")
       (replay-exec-residency-high-pressure-stale wit))
      ((string=? prop "naive-flat-eviction-preserves-pinned-experts-and-budget-under-pressure")
       (replay-sparse-expert-naive-pinned-evict wit))
      ((string=? prop "naive-handoff-and-rewind-skip-compensation-and-irreversible-floor")
       (replay-joint-tool-ghost-handoff-floor wit))
      ((string=? prop "naive-unfenced-drafter-indexes-zombie-foreign-and-crossmodel-trajectories")
       (replay-epistemic-drafter-zombie-crossmodel wit))
      ((string=? prop "naive-offload-router-upgrades-cold-p1-and-starves-prefill-on-cpu")
       (replay-hybrid-offload-naive-cold-p1 wit))
      ((string=? prop "naive-std-sync-admits-symlink-oversize-and-negative-vm-offset-budget")
       (replay-std-sync-symlink-neg-offset wit))
      ((string=? prop "naive-residency-guard-admits-under-warn-second-primary-and-low-reserve")
       (replay-residency-headroom-naive-warn-aux wit))
      ((string=? prop "naive-event-latch-loses-signal-or-blocks-after-close")
       (replay-event-latch-lost-wakeup-and-close wit))
      ((string=? prop "naive-unified-coordinator-admits-unconfined-moe-stale-epoch-and-foreign-bundle")
       (replay-unified-bpat-unconfined-moe-and-crossmodel wit))
      ((string=? prop "naive-scale-free-policy-relaxes-few-global-layer-floor-and-reads-full-manifest")
       (replay-scale-free-calm-floor-breach-and-full-manifest wit))
      ((string=? prop "naive-still-ring-misaligns-stride-and-overwrites-full-ring")
       (replay-still-ring-unaligned-stride-and-overflow wit))
      ((string=? prop "naive-coherent-lease-serves-dirty-slot-cone-and-wipes-warm-epoch-on-resource-edit")
       (replay-coherent-lease-naive-unaligned-and-stale-commit wit))
      ((string=? prop "naive-delta-sediment-rewrites-historical-base-and-bleeds-interwave-tenant-hologram")
       (replay-delta-sediment-historical-rewrite-and-cross-tenant wit))
      ((string=? prop "naive-max-risk-dogmatic-halt-ignores-additive-boole-union-and-ood-saturation")
       (replay-conformal-semiring-naive-max-risk wit))
      ((string=? prop "naive-unbounded-observer-and-high-surprisal-wide-probe-worsen-bpat")
       (replay-entropy-governor-maxwell-demon-observer-breach wit))
      ((string=? prop "naive-byte-out-degree-one-jump-preserves-bpe-zero-ulp")
       (replay-byte-dfa-naive-out-degree-one-bpe-split wit))
      ((string=? prop "naive-federated-oracle-admits-multihop-relay-inner-smuggling-and-lineage-cycles")
       (replay-ascent-lineage-multihop-smuggling-and-cycle wit))
      ((string=? prop "naive-eager-jit-slc-cascade-and-unbounded-slice-preserve-positive-roi")
       (replay-epistemic-governor-negative-roi-and-double-tax wit))
      ((string=? prop "naive-uncompacted-chain-and-base-rewrite-preserve-law-compaction-safety")
       (replay-delta-compaction-naive-uncompacted-and-bleed wit))
      ((string=? prop "naive-uncoalesced-expert-reads-and-full-wave-tail-dominate-cegar-planner")
       (replay-lossless-gemv-naive-uncoalesced-and-full-tail wit))
      ((string=? prop "naive-federated-import-accepts-tampered-digest-and-mutated-frozen-slots")
       (replay-federated-lineage-tampered-digest-and-frozen-slot wit))
      ((string=? prop "naive-uniform-fp16-and-undirected-rounding-dominate-stratified-quant")
       (replay-stratified-quant-naive-uniform-fp16-and-undirected wit))
      ((string=? prop "naive-fabric-capsule-accepts-cyclic-parents-and-tampered-mac")
       (replay-fabric-codec-cyclic-parent-and-tampered-mac wit))
      ((string=? prop "naive-flat-unsealed-chain-matches-bounded-subhorizon-drift-and-zero-dead-reads")
       (replay-long-horizon-flat-unsealed-drift-and-dead-branch wit))
      ((string=? prop "naive-unamortized-raw-survival-selector-matches-bw-amortized-plas-reshaper")
       (replay-plas-reshaper-naive-unamortized-and-unsorted wit))
      ((string=? prop "naive-uncapped-sybil-and-non-ulp-selector-matches-custody-safe-pareto-lcb")
       (replay-pareto-uncapped-sybil-and-non-ulp-custody wit))
      ((string=? prop "naive-single-axis-valid-time-filter-matches-bitemporal-cone-dominance")
       (replay-bitemporal-cone-single-axis-and-unobserved-bypass wit))
      ((string=? prop "naive-dfs-and-approx-kv-reuse-match-c4-diamond-zero-ulp-salvage")
       (replay-diamond-suffix-naive-dfs-and-approx-zero-ulp wit))
      ((string=? prop "naive-wide-fork-moe-drafter-beats-b1-and-respects-union-cap")
       (replay-moe-spine-naive-wide-fork-union-blowup wit))
      ((string=? prop "naive-short-match-and-unmerged-trie-match-longest-prefix-suffix-drafter")
       (replay-suffix-automaton-naive-short-match-and-dup-trie wit))
      ((string=? prop "naive-stale-branch-and-unverified-drift-match-six-plane-resumable-coordinator")
       (replay-long-horizon-resumable-naive-stale-branch-and-drift wit))
      ((string=? prop "naive-inward-fp16-rounding-and-1x-margin-gate-preserve-zero-ulp-attention")
       (replay-interval-pruner-naive-inward-and-margin wit))
      ((string=? prop "naive-stateless-byte-mask-and-greedy-split-preserve-utf8-phase-and-maximal-munch")
       (replay-utf-bpe-naive-mid-utf8-and-unbounded-coalesce wit))
      ((string=? prop "naive-fp8-overflow-nan-and-unclamped-e8m0-preserve-finite-quantization")
       (replay-quant-codecs-naive-nan-overflow-and-e8m0 wit))
      ((string=? prop "naive-unprotected-exfold-and-uncapped-fanin-preserve-spine-and-audit-zero-ulp")
       (replay-moe-exfold-naive-spine-fold-and-fanin wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY] " prop)
       (exit 0)))))
