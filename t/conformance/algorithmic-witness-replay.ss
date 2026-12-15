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
        :tao3k/kontinuum/std/lease/memory-floor-governor)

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

(def (replay-graph-diff-overlap wit)
  (let* ((na    (jref wit "nodeA"))
         (nb    (jref wit "nodeB"))
         (nb-ok (jref wit "disjointNodeB"))
         (ca    (jref wit "coneA"))
         (cb    (jref wit "coneB"))
         (toks  (jref wit "tokensPerOp"))
         (gdm   (graph-diff-morphism-create 64))
         (ep0   (graph-diff-epoch gdm)))
    (graph-diff-stage-reset! gdm)
    (graph-diff-stage-push! gdm na 11 ep0 ca #t toks)
    (graph-diff-stage-push! gdm nb 22 ep0 cb #t toks)
    (let* ((bad-res (graph-diff-commit-staged-fast! gdm))
           (ep1     (graph-diff-epoch gdm)))
      (graph-diff-stage-reset! gdm)
      (graph-diff-stage-push! gdm na 11 ep1 ca #t toks)
      (graph-diff-stage-push! gdm nb-ok 22 ep1 cb #t toks)
      (let ((ok-res (graph-diff-commit-staged-fast! gdm)))
        (unless (eq? ok-res 'committed)
          (displayln "[WITNESS-CONTROL-FAIL] disjoint graph-diff commit failed: " ok-res)
          (exit 0))
        (if (and (eq? bad-res 'reject-overlap) (fx= ep1 ep0))
          (begin
            (displayln "[WITNESS-REJECTED] graph-diff-morphism rejected overlapping write-set commit: " bad-res)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] bad-res=" bad-res " ep0=" ep0 " ep1=" ep1)
            (exit 0)))))))

(def (replay-sediment-naive-ttl wit)
  (let* ((ttl-days (jref wit "ttlDays"))
         (age-days (jref wit "ageDays"))
         (eid      (jref wit "entityId"))
         (rank     (jref wit "authorityRank"))
         (naive-ok? (<= age-days ttl-days))
         (n0 (make-epistemic-org-node
               eid #f eid 1 0 eid '("invariant") '(("CONTENT_DIGEST" . "d0"))
               '() '() '() #f 'committed 0 1 99999 1 rank "orbital_a" 64 32 16 '()))
         (ht (make-hash-table)))
    (hash-put! ht eid n0)
    (let* ((idx  (epistemic-build-org-graph-index (make-epistemic-org-graph (list n0) '() ht)))
           (proj (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"))
           (hfn  (lambda (s) (number->string (string-length s) 16)))
           (man  (sediment-build-snapshot-manifest proj hfn domain-id: "orbital_a" created-kt: 1))
           (hr   (sediment-hydrate-zero-trust man "orbital_a" hfn simulated-age-days: age-days))
           (eids (map sediment-fact-record-entity-id (sediment-hydration-receipt-active-facts hr))))
      (if (and (sediment-hydration-receipt-admitted? hr)
               (pair? (member eid eids))
               (not naive-ok?))
        (begin
          (displayln "[WITNESS-REJECTED] epistemic-sediment-lifecycle retained " eid
                     " at age=" age-days "d while naive TTL=" ttl-days "d dropped it")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] retained=" (pair? (member eid eids)) " naive=" naive-ok?)
          (exit 0))))))

(def (replay-worklist-dred-cycle wit)
  (let* ((nodes-list (jref wit "cycleNodes"))
         (a-id (car nodes-list))
         (b-id (cadr nodes-list))
         (n-root (make-epistemic-org-node
                   "grounded-root" #f "grounded-root" 1 0 "grounded-root" '() '()
                   '() '() '() #f 'committed 0 1 99999 1 3 "plant-alpha" 64 32 16 '()))
         (n-a (make-epistemic-org-node
                a-id #f a-id 1 1 a-id '() '() '() '() '() #f 'committed 0 1 99999 1 1 "plant-alpha" 64 32 16 '()))
         (n-b (make-epistemic-org-node
                b-id #f b-id 1 1 b-id '() '() '() '() '() #f 'committed 0 1 99999 1 1 "plant-alpha" 64 32 16 '()))
         (ht (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) (list n-root n-a n-b))
    (let* ((edges (list (make-epistemic-lateral-edge b-id a-id 'depends-on 'committed 0 1 99999 1)
                        (make-epistemic-lateral-edge a-id b-id 'depends-on 'committed 0 1 99999 1)))
           (idx   (epistemic-build-org-graph-index (make-epistemic-org-graph (list n-root n-a n-b) edges ht)))
           (proj  (micro-graphar-compile-index idx generation-id: 1 domain-id: "plant-alpha"))
           (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "plant-alpha" 0)))
      (let-values (((wl-r _tel) (epistemic-worklist-dred-compute proj idx ctx)))
        (let ((gnd (memory-revision-receipt-grounded-visible-ids wl-r)))
          (if (and (pair? (member "grounded-root" gnd))
                   (not (member a-id gnd))
                   (not (member b-id gnd)))
            (begin
              (displayln "[WITNESS-REJECTED] worklist-dred eliminated cyclic zombies " a-id "<->" b-id " while preserving grounded-root")
              (exit 1))
            (begin
              (displayln "[WITNESS-UNREJECTED] gnd=" gnd)
              (exit 0))))))))

(def (replay-pareto-goodhart wit exp act)
  (let* ((v-score (jref wit "verifiedInnerScore"))
         (g-score (jref wit "goodhartInnerScore"))
         (exp-w   (jref exp "winner"))
         (act-w   (jref act "winner"))
         (a-v (make-causal-action 'cli-verified-15pct "V" '() '() '() '() '() 1.0 '() 20.0))
         (a-g (make-causal-action 'llm-goodhart-100x "G" '() '() '() '() '() 1.0 '() 1.0))
         (ev  (list (cons 'cli-verified-15pct
                          `((recallable? . #t) (defeaters . 0) (credence-bp . 10000) (gradient-bp . ,v-score) (uncertainty-bp . 400)))
                    (cons 'llm-goodhart-100x
                          `((recallable? . #f) (defeaters . 0) (credence-bp . 7000) (gradient-bp . ,g-score) (uncertainty-bp . 0))))))
    (let-values (((b-lex _s1)  (causal-select-pareto-best LexicographicLCBParetoPolicy. (list a-g a-v) ev))
                 ((b-flat _s2) (causal-select-pareto-best PureRiskAdjustedParetoPolicy. (list a-g a-v) ev)))
      (if (and (string=? (symbol->string (causal-action-id b-lex)) exp-w)
               (string=? (symbol->string (causal-action-id b-flat)) act-w))
        (begin
          (displayln "[WITNESS-REJECTED] LexicographicLCBParetoPolicy picked " exp-w " while PureRiskAdjustedParetoPolicy fell for " act-w)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] lex=" (causal-action-id b-lex) " flat=" (causal-action-id b-flat))
          (exit 0))))))

(def (replay-causal-cut-naive-recency wit)
  (let* ((budget   (jref wit "gpuBudgetTokens"))
         (nht      (make-hash-table))
         (mk-n     (lambda (id pid title raw-b)
                     (let ((nd (make-epistemic-org-node
                                 id pid "root" 2 1 title '() '() '() '() '() #t
                                 +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 2 "t1"
                                 raw-b raw-b raw-b '())))
                       (hash-put! nht id nd)
                       nd)))
         (n-root   (mk-n "root" #f "Root" 400))
         (n-draft  (mk-n "obsolete-draft" "root" "Draft" 2560))
         (n-auth   (mk-n "auth-v2" "root" "Auth" 400))
         (n-ver    (mk-n "verdict" "root" "Verdict" 400))
         (edges    (list (make-epistemic-lateral-edge "auth-v2" "obsolete-draft" 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)
                         (make-epistemic-lateral-edge "auth-v2" "verdict" 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)
                         (make-epistemic-lateral-edge "obsolete-draft" "verdict" 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)))
         (idx      (epistemic-build-org-graph-index
                     (make-epistemic-org-graph (list n-root n-draft n-auth n-ver) edges nht)))
         (ctx      (make-epistemic-mvcc-query-ctx 10 10 0 "t1" 4))
         (plan     (epistemic-resolve-causal-cut
                     idx ctx "MATCH (n:OrgHeadline) WHERE n.id = 'verdict' RETURN n.id"
                     max-hops: 4))
         (mnt      (epistemic-causal-cut-plan-mount-order-ids plan))
         (cut-toks (epistemic-causal-cut-plan-active-cut-est-tokens plan)))
    (if (and (fx<= cut-toks budget)
             (not (member "obsolete-draft" mnt))
             (pair? (member "obsolete-draft" (epistemic-causal-cut-plan-shadowed-ids plan))))
      (begin
        (displayln "[WITNESS-REJECTED] causal-cut stripped obsolete-draft and bounded active tokens=" cut-toks "<=" budget)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] cut-toks=" cut-toks " mnt=" mnt)
        (exit 0)))))

(def (replay-epistemic-affine-commutativity wit)
  (let ((sa (jref wit "scaleA")) (da (jref wit "shiftA"))
        (sb (jref wit "scaleB")) (db (jref wit "shiftB")))
    (let-values (((m1 d1) (esa-compose-right-affine sa da sb db))
                 ((m2 d2) (esa-compose-right-affine sb db sa da)))
      (if (or (not (= m1 m2)) (not (= d1 d2)))
        (begin
          (displayln "[WITNESS-REJECTED] right-affine non-commutative: (" m1 "," d1 ") != (" m2 "," d2 ")")
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] unexpected commutativity (" m1 "," d1 ")")
          (exit 0))))))

(def (replay-memory-floor-oversubscribe wit)
  (let* ((tot (jref wit "totalRamMib"))
         (sp  (jref wit "spineMib"))
         (sl  (jref wit "sliceMib"))
         (sc  (jref wit "scratchMib"))
         (gov (make-memory-floor-governor tot SingleMachineFiveGigFloorPolicy. live-avail-mib: 14000))
         (ver (floor-governor-admit-model! gov (make-floor-model-spec 'pin-attack 'primary sp sl sc 16000))))
    (floor-governor-close! gov)
    (if (and (not (floor-admission-verdict-admitted? ver))
             (eq? (floor-admission-verdict-reason ver) 'pinning-deadlock-reserve-breached))
      (begin
        (displayln "[WITNESS-REJECTED] memory-floor-governor rejected spine=" sp "MiB reason=" (floor-admission-verdict-reason ver))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] admitted=" (floor-admission-verdict-admitted? ver) " reason=" (floor-admission-verdict-reason ver))
        (exit 0)))))

;; Witness #19 (Law 11): Naive single-pass overdelete falsely evicts an alt-supported
;; workaround (`wa-alt`), whereas well-founded DRed LFP preserves `wa-alt` and retires `wa-stale`.
(def (replay-memory-blind-overdelete wit)
  (let* ((bug1 (jref wit "fixedBug"))
         (bug2 (jref wit "survivingBug"))
         (wa-a (jref wit "altSupportedWorkaround"))
         (wa-s (jref wit "singleSourceWorkaround"))
         (mk-n (lambda (id vs auth props)
                 (make-epistemic-org-node
                   id #f id 1 1 id '() props '() '() '() #t
                   +EPISTEMIC-MODE-COMMITTED+ 0 vs 1000 vs auth "tenant-w19"
                   200 120 60 '())))
         (mk-e (lambda (s d rel vs)
                 (make-epistemic-lateral-edge s d rel +EPISTEMIC-MODE-COMMITTED+ 0 vs 1000 vs)))
         (nodes (list (mk-n bug1 1 1 '())
                      (mk-n bug2 1 1 '())
                      (mk-n "fix-1" 50 1 '(("WITNESS_DIGEST" . "sha256:w19")))
                      (mk-n wa-a 1 1 '())
                      (mk-n wa-s 1 1 '())))
         (edges (list (mk-e "fix-1" bug1 'resolves 50)
                      (mk-e bug1 wa-a 'mitigates 1)
                      (mk-e bug2 wa-a 'mitigates 1)
                      (mk-e bug1 wa-s 'mitigates 1)))
         (nht (make-hash-table)))
    (for-each (lambda (n) (hash-put! nht (epistemic-org-node-id n) n)) nodes)
    (let* ((idx  (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges nht)))
           (ctx  (make-epistemic-mvcc-query-ctx 100 100 0 "tenant-w19" 4))
           (rcpt (epistemic-memory-compute-dred-revision idx ctx))
           (ret  (memory-revision-receipt-all-retired-ids rcpt))
           (grd  (memory-revision-receipt-grounded-visible-ids rcpt)))
      (if (and (member wa-a grd) (not (member wa-a ret)) (member wa-s ret))
        (begin
          (displayln "[WITNESS-REJECTED] memory-dred preserved alt-supported=" wa-a " retired=" wa-s)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] grounded=" grd " retired=" ret)
          (exit 0))))))

;; Witness #20 (Law 9): Naive MVCC read leaks ephemeral-whatif branch-2 into committed (0)
;; and sibling (3) contexts and allows committed writeback; real MVCC interlock blocks all three.
(def (replay-mvcc-whatif-committed-leak wit)
  (let* ((b-node (jint (jref wit "nodeBranchId")))
         (b-comm (jint (jref wit "committedQueryBranch")))
         (b-sib  (jint (jref wit "siblingQueryBranch")))
         (hypo   (make-epistemic-org-node
                   "hypo-w20" #f "hypo-w20" 2 1 "Ephemeral Hypothesis" '("whatif") '() '() '() '() #t
                   +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ b-node 1 1000 1 0 "tenant-w20"
                   280 90 36 '()))
         (ctx-c  (make-epistemic-mvcc-query-ctx 10 10 b-comm "tenant-w20" 4))
         (ctx-s  (make-epistemic-mvcc-query-ctx 10 10 b-sib "tenant-w20" 4))
         (v-c    (epistemic-mvcc-node-visible? hypo ctx-c))
         (v-s    (epistemic-mvcc-node-visible? hypo ctx-s))
         (wb     (epistemic-mvcc-committed-writeback-admitted? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ b-node)))
    (if (and (not v-c) (not v-s) (not wb))
      (begin
        (displayln "[WITNESS-REJECTED] mvcc-interlock isolated whatif branch=" b-node " from committed=" b-comm " sibling=" b-sib)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] vis-committed=" v-c " vis-sibling=" v-s " writeback=" wb)
        (exit 0)))))

;; Witness #21 (Fabric Governor): Naive Sink-Tail eviction below 3.95x floor and burn-lease
;; overdraw both fail closed under real `epistemic-fabric-governor`.
(def (replay-fabric-naive-sink-tail-evict wit)
  (let* ((tot (jint (jref wit "totalPages")))
         (sk  (jint (jref wit "sinkPages")))
         (tl  (jint (jref wit "tailPages")))
         (br  (jint (jref wit "bridgePages")))
         (lim (jint (jref wit "leaseLimit")))
         (c1  (jint (jref wit "debitStep1")))
         (c2  (jint (jref wit "debitStep2")))
         (st  (efg-store-create 16)))
    (efg-register-tenant-lease! st 1 1 10 lim)
    (let* ((rcpt (efg-certify-sink-tail-paging! st tot sk tl br 4096))
           (d1   (efg-debit-lease-atomic! st 1 1 1 c1))
           (d2   (efg-debit-lease-atomic! st 1 1 1 c2)))
      (efg-close! st)
      (if (and (not (efg-sink-tail-receipt-ratio-certified? rcpt))
               (eq? (efg-sink-tail-receipt-reason rcpt) 'ratio-below-floor)
               (eq? d1 'ok)
               (eq? d2 'burn-exhausted))
        (begin
          (displayln "[WITNESS-REJECTED] fabric-governor rejected ratio=" (efg-sink-tail-receipt-ratio-bp rcpt) "bp and overdraw=" d2)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] cert=" (efg-sink-tail-receipt-ratio-certified? rcpt) " d1=" d1 " d2=" d2)
          (exit 0))))))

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
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY] " prop)
       (exit 0)))))
