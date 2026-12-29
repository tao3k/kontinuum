;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fourth lazy witness replay shard (Witnesses #69+) loaded on demand by
;;; `t/conformance/algorithmic-witness-replay.ss` (kept modular and < 800 LOC).

(import "./witness-replay-common"
        :tao3k/kontinuum/std/ops/event-latch-ops
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/evolution/features/event-driven-wire-guard/objects
        :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-projection
        (only-in :clan/poo/object .cc)
        :tao3k/kontinuum/std/ops/transform-algebra
        :tao3k/kontinuum/std/ops/tensor-ops
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/wavefront/certified-envelope-sync
        :tao3k/kontinuum/runtime/wavefront/certified-mimo-splitk-plan
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/concurrency/continuation-watch-index
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/kernel/tile-schedule/online-solver
        :tao3k/kontinuum/reasoning/evolution/workload-feedback-mutator)

;; Witness #69 (`causal-abduction-loop`):
;; Naive argmax belief-world selection executes divergent action safe only in the
;; 70% world, and naive abduction admits unsafe proposals violating rpo-zero or
;; egress-cap. Real `causal-solve-belief-worlds` excludes divergent actions from
;; `minimax-safe-wave`, and `causal-verify-abduced-action` rejects unsafe proposals.
(def (replay-causal-abduction-naive-argmax-and-unsafe wit)
  (let* ((cap-f (/ (exact->inexact (jint (jref wit "egressCapMilli"))) 1000.0))
         (bad-f (/ (exact->inexact (jint (jref wit "unsafeEgressMilli"))) 1000.0))
         (w     (create-causal-world '(rpo-zero hsm-quorum-2-of-3 pci-audit-freeze))))
    (causal-world-assert-fact! w 'db 'status 'healthy 0 100 'system-telemetry 'sensor)
    (causal-world-set-resource! w 'hsm-quorum 2 'system-telemetry)
    (let* ((act-safe (make-causal-action 'safe-check "Safe" '() '()
                                         '((fact= db status healthy)) '() '((hsm-quorum . 2)) 1.0 '() 1.0))
           (act-div  (make-causal-action 'risky-cutover "Cutover" '() '()
                                         '((fact= replica mode ready)) '() '() 2.0 '() 1.0))
           (b1       (make-belief-branch 'likely 0.7 '((replica mode ready 0 100)) '()))
           (b2       (make-belief-branch 'tail 0.3 '((replica mode lagging 0 100)) '()))
           (brep     (causal-solve-belief-worlds w (list b1 b2) (list act-safe act-div) 10 cap-f))
           (bad-prop (make-abduced-proposal 'unsafe-prop "Unsafe" #f #t '() '() '() bad-f #f)))
      (let-values (((ok? _act reasons) (causal-verify-abduced-action w bad-prop 10 cap-f)))
        (if (and (equal? (belief-world-report-minimax-safe-wave brep) '(safe-check))
                 (not (memq 'risky-cutover (belief-world-report-minimax-safe-wave brep)))
                 (not ok?)
                 (pair? reasons))
          (begin
            (displayln "[WITNESS-REJECTED] causal-abduction-loop minimax-wave="
                       (belief-world-report-minimax-safe-wave brep)
                       " unsafe-proposal-rejected=" (length reasons))
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] ok=" ok?)
            (exit 0)))))))

;; Witness #70 (`epistemic-graph-query-engine`):
;; Naive undirected / unfiltered traversal admits a retracted reverse edge as a
;; live causal path and ignores `ctx.max-hops` clamping. Real
;; `epistemic-index-has-causal-path?` and `epistemic-index-lateral-reach-ids`
;; exclude retracted edges and clamp traversal hops to `ctx.max-hops`.
(def (replay-epistemic-query-naive-unfiltered-and-retracted wit)
  (let* ((req-hops (jint (jref wit "maxHopsRequested")))
         (ctx-hops (jint (jref wit "ctxMaxHops")))
         (mk (lambda (id pid)
               (make-epistemic-org-node
                 id pid "sub-a" 1 1 id '() '() '() '() '() #t
                 +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 2 "tenant-q" 100 50 25 '())))
         (nodes (list (mk "n0" #f) (mk "n1" "n0") (mk "n2" "n1")))
         (edges (list
                  (make-epistemic-lateral-edge "n0" "n1" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
                  (make-epistemic-lateral-edge "n1" "n2" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
                  (make-epistemic-lateral-edge "n2" "n0" 'causes +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0 1 100 1)))
         (ht (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nodes)
    (let* ((idx (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges ht)))
           (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-q" ctx-hops))
           (fwd? (epistemic-index-has-causal-path? idx "n0" "n2"))
           (rev? (epistemic-index-has-causal-path? idx "n2" "n0")))
      (let-values (((reached _crit)
                    (epistemic-index-lateral-reach-ids idx ctx '("n0") '(causes) req-hops direction: 'outgoing)))
        (if (and fwd? (not rev?) (not (member "n2" reached)))
          (begin
            (displayln "[WITNESS-REJECTED] epistemic-graph-query-engine blocked retracted reverse path and clamped hops="
                       ctx-hops " reached=" reached)
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] fwd=" fwd? " rev=" rev? " reached=" reached)
            (exit 0)))))))

;; Witness #71 (`event-driven-wire-guard`):
;; Naive uncapped exponential backoff (`base * 2^attempt = 960ms > 250ms`) and
;; per-packet worker spawning violate backoff cap and per-DID concurrency cap.
;; Real `wire-guard-backoff-ms` caps at `capMs` and `wire-guard-schedule-disconnect!`
;; coalesces duplicate storms to `<= 1` active disconnector per DID.
(def (replay-event-driven-wire-guard-naive-backoff-and-storm wit)
  (let* ((base-ms (jint (jref wit "baseMs")))
         (cap-ms  (jint (jref wit "capMs")))
         (attempt (jint (jref wit "attempt")))
         (dups    (jint (jref wit "duplicatePackets")))
         (got-ms  (wire-guard-backoff-ms base-ms cap-ms attempt))
         (g       (create-evolution-wire-guard 2 10 2))
         (gate    (create-event-latch 'wit-disc-gate))
         (done    (create-event-latch 'wit-disc-done)))
    (let* ((ok0 (wire-guard-schedule-disconnect!
                  g "did:hostile:1"
                  (lambda ()
                    (event-latch-wait-timeout! gate 0.2)
                    (event-latch-signal! done))))
           (extra-admitted
            (let lp ((i 1) (cnt 0))
              (if (fx>= i dups)
                cnt
                (lp (fx+ i 1)
                    (if (wire-guard-schedule-disconnect! g "did:hostile:1" (lambda () (void)))
                      (fx+ cnt 1)
                      cnt)))))
           (coal (wire-guard-coalesced-disconnects g))
           (actv (wire-guard-active-disconnectors g)))
      (event-latch-signal! gate)
      (event-latch-wait-timeout! done 1.0)
      (wire-guard-stop! g)
      (if (and (fx<= got-ms cap-ms) ok0 (fx= extra-admitted 0) (fx>= coal (fx- dups 1)) (fx<= actv 1))
        (begin
          (displayln "[WITNESS-REJECTED] event-driven-wire-guard capped backoff=" got-ms
                     "ms coalesced=" coal " active=" actv)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] got-ms=" got-ms " extra=" extra-admitted " coal=" coal)
          (exit 0))))))

;; Witness #72 (`semantic-speech-act-router`):
;; Naive neural router admits unendorsed or sub-1500bp `binding-state-update`
;; mutations and accepts position-biased single-pass judge verdicts. Real
;; `semantic-enforce-fail-closed-gate` and `semantic-judge-entailment-live!`
;; fail closed on low-margin/unendorsed updates and S2 swap flips.
(def (replay-semantic-speech-act-naive-unendorsed-and-judge wit)
  (let* ((low-m  (jint (jref wit "lowMarginBp")))
         (hi-m   (jint (jref wit "highMarginBp")))
         (min-p  (jint (jref wit "minProbBp")))
         (min-m  (jint (jref wit "minMarginBp"))))
    (register-semantic-decision-head-scorer!
      (lambda (_head _sess _state _quest _opts _pc _mt _temp)
        ;; Position-biased scorer: always picks slot 0 regardless of swap!
        (values 0 (f64vector 0.90 0.10) (f64vector 0.90 0.10) 0.1 0.2)))
    (let-values (((act-low fc-low?) (semantic-enforce-fail-closed-gate 'binding-state-update low-m #t))
                 ((act-un  fc-un?)  (semantic-enforce-fail-closed-gate 'binding-state-update hi-m #f)))
      (let ((jv (semantic-judge-entailment-live!
                  SemanticRouterEngine. #f #f "reply" "target" "contrast" min-p min-m)))
        (if (and fc-low? (eq? act-low 'read-only-status-audit)
                 fc-un?  (eq? act-un 'read-only-status-audit)
                 (not (semantic-judge-verdict-passed? jv)))
          (begin
            (displayln "[WITNESS-REJECTED] semantic-speech-act-router fail-closed low-margin="
                       act-low " unendorsed=" act-un " swap-judge-passed=" (semantic-judge-verdict-passed? jv))
            (exit 1))
          (begin
            (displayln "[WITNESS-UNREJECTED] fc-low=" fc-low? " fc-un=" fc-un?
                       " judge-passed=" (semantic-judge-verdict-passed? jv))
            (exit 0)))))))

;; Witness #73 (`epistemic-direct-mount-fanout`):
;; Naive direct-live mount without disk backing and silent dirty live reuse
;; violate Constitutional Law 24 (`DL-1b..1e`). Real `direct-live-choose-mount-plan`
;; returns `'reject-fail-closed` with `0` CBs and `direct-live-can-reuse-without-remount?`
;; forbids silent reuse when live state is dirty.
(def (replay-epistemic-direct-mount-naive-unbacked-and-dirty wit)
  (let* ((active (jint (jref wit "activeUmaBytes")))
         (slab   (jint (jref wit "slabBytes")))
         (maxuma (jint (jref wit "maxUmaBytes")))
         (dec    (direct-live-choose-mount-plan
                   DirectFusedMountPolicy. #t #f #f active slab maxuma))
         (reuse? (direct-live-can-reuse-without-remount?
                   DirectFusedMountPolicy. "ent-a" "ent-a" #t)))
    (if (and (eq? (direct-live-mount-decision-strategy dec) 'reject-fail-closed)
             (fx= (direct-live-mount-decision-command-buffers-used dec) 0)
             (not reuse?))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-direct-mount-fanout strategy="
                   (direct-live-mount-decision-strategy dec) " dirty-reuse=" reuse?)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] strategy=" (direct-live-mount-decision-strategy dec)
                   " reuse=" reuse?)
        (exit 0)))))

;; Witness #74 (`transform-algebra`):
;; Naive commutative scale/bias transform chain produces 7.0 vs 12.0 on x=1.0,
;; and inverted clamp bounds `(clamp 5 2)` are rejected by `parse-algebraic-transform`.
(def (replay-transform-algebra-naive-commutative-and-clamp wit)
  (let* ((x   (exact->inexact (jint (jref wit "x"))))
         (sc  (exact->inexact (jint (jref wit "scaleFactor"))))
         (bi  (exact->inexact (jint (jref wit "biasOffset"))))
         (lo  (jint (jref wit "clampLo")))
         (hi  (jint (jref wit "clampHi")))
         (v1  (eval-algebraic-transform-chain-f64 x (list (list 'scale sc) (list 'bias bi))))
         (v2  (eval-algebraic-transform-chain-f64 x (list (list 'bias bi) (list 'scale sc)))))
    (let-values (((ok? rsn) (parse-algebraic-transform (list 'clamp lo hi))))
      (if (and (> (abs (- v1 v2)) 1.0) (not ok?) (eq? rsn 'invalid-transform-clamp))
        (begin
          (displayln "[WITNESS-REJECTED] transform-algebra non-commutative v1=" v1
                     " v2=" v2 " inverted-clamp=" rsn)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] v1=" v1 " v2=" v2 " ok=" ok?)
          (exit 0))))))

;; Witness #75 (`epistemic-causal-world-bridge`):
;; Naive rank-0 hypothesis override of committed rank-3 telemetry fact and
;; retraction of ephemeral what-if node violate Theorem LM-4. Real
;; `epistemic-project-bridge-into-causal-world!` rejects rank-0 override and
;; preserves committed rank-3 fact.
(def (replay-epistemic-causal-bridge-naive-low-authority wit)
  (let* ((vt0 (jint (jref wit "validStart")))
         (vt1 (jint (jref wit "validEnd")))
         (w   (create-causal-world '(rpo-zero)))
         (_   (causal-world-assert-fact! w 'db 'mode 'primary vt0 vt1 'system-telemetry 'seed))
         (n-low (make-epistemic-org-node
                  "n-low" #f "sub" 1 1 "n-low" '() '() '() '() '() #t
                  +EPISTEMIC-MODE-COMMITTED+ 0 vt0 vt1 1 0 "tenant-b" 100 50 25
                  '((db mode hacked))))
         (n-wif (make-epistemic-org-node
                  "n-wif" #f "sub" 1 1 "n-wif" '() '() '() '() '() #t
                  +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ 7 vt0 vt1 1 0 "tenant-b" 100 50 25
                  '((db mode shadow))))
         (ht    (hash ("n-low" n-low) ("n-wif" n-wif)))
         (g     (make-epistemic-org-graph (list n-low n-wif) '() ht))
         (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-b" 3))
         (plan  (make-epistemic-surgical-bridge-plan
                  #t 'ok '() '("n-low") '() '() '() '("n-wif") '("n-low") '() #t #t 100 50 0))
         (rcpt  (epistemic-project-bridge-into-causal-world! w g plan ctx retract-excised?: #t)))
    (let-values (((cur-val cur-auth) (causal-world-query-fact-with-authority w 'db 'mode 10)))
      (if (and (eq? cur-val 'primary)
               (fx= cur-auth +AUTHORITY-SYSTEM-TELEMETRY+)
               (fx= (epistemic-causal-projection-receipt-facts-rejected-authority rcpt) 1)
               (fx= (epistemic-causal-projection-receipt-retracted-excised rcpt) 0))
        (begin
          (displayln "[WITNESS-REJECTED] epistemic-causal-world-bridge preserved rank-3=" cur-val
                     " rejected=" (epistemic-causal-projection-receipt-facts-rejected-authority rcpt))
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] val=" cur-val " auth=" cur-auth)
          (exit 0))))))

;; Witness #76 (`tensor-ops`):
;; Naive unfused matvec cost and NaN-unsafe argmax violate tensor-ops contract.
;; Real `argmax-f32` skips NaN and picks smallest finite tie index, while
;; `MatVecOp.` with epilogue hits exact fused FLOP bound `2*rows*cols + rows*xf`.
(def (replay-tensor-ops-naive-unfused-and-nan-argmax wit)
  (let* ((rows  (jint (jref wit "rows")))
         (cols  (jint (jref wit "cols")))
         (xf    (jint (jref wit "xfFlops")))
         (exp-i (jint (jref wit "expectedArgmaxIndex")))
         (idx   (argmax-f32 (f32vector +nan.0 -2.0 3.5 +nan.0 3.5) 0 5))
         (mv-op (.cc MatVecOp. transforms: '((softcap 5.0))))
         (flops (tensor-op-flops mv-op (cons rows cols)))
         (want  (fx+ (fx* 2 (fx* rows cols)) (fx* rows xf))))
    (if (and (fx= idx exp-i) (fx= flops want))
      (begin
        (displayln "[WITNESS-REJECTED] tensor-ops nan-safe argmax=" idx
                   " exact fused flops=" flops)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] idx=" idx " flops=" flops " want=" want)
        (exit 0)))))

;; Witness #77 (`epistemic-multi-stratum-composition`):
;; Naive raw KV concatenation and stale-epoch exact cone reuse violate Law 25.
;; Real `multi-stratum-evaluate-stitch-plan` rejects both fail-closed while
;; shared-prefix-plus-delta-suffix reuses `spine + s1` tokens with 0 phase error.
(def (replay-epistemic-multi-stratum-naive-raw-concat-and-stale wit)
  (let* ((sp   (jint (jref wit "spineTokens")))
         (t1   (jint (jref wit "stratumOneTokens")))
         (t2   (jint (jref wit "stratumTwoTokens")))
         (se   (jint (jref wit "staleEpoch")))
         (ee   (jint (jref wit "expectedEpoch")))
         (s1   (make-stratum-composition-spec "s1" 1 t1 0))
         (s2   (make-stratum-composition-spec "s2" 2 t2 t1))
         (ord  (list s1 s2))
         (exp  (make-composed-cone-identity "cone:s1+s2" "md-1" 42 "f16" "t-a" ee '("s1" "s2") "sha-12" #t 4))
         (stl  (make-composed-cone-identity "cone:s1+s2" "md-1" 42 "f16" "t-a" se '("s1" "s2") "sha-12" #t 4))
         (pfx  (make-composed-cone-identity "s1" "md-1" 42 "f16" "t-a" ee '("s1") "sha-1" #t 4))
         (p-raw (multi-stratum-evaluate-stitch-plan
                  MultiStratumCompositionPolicy. ord exp sp '()
                  #f #f 0 #f 0 0 #t #f #t #t))
         (p-stl (multi-stratum-evaluate-stitch-plan
                  MultiStratumCompositionPolicy. ord exp sp '()
                  stl #t 1024 #f 0 0 #f #f #t #t))
         (p-ok  (multi-stratum-evaluate-stitch-plan
                  MultiStratumCompositionPolicy. ord exp sp '()
                  #f #f 0 pfx (fx+ sp t1) 1024 #f #f #t #t)))
    (if (and (eq? (multi-stratum-stitch-plan-strategy p-raw) 'reject-fail-closed)
             (eq? (multi-stratum-stitch-plan-strategy p-stl) 'reject-fail-closed)
             (eq? (multi-stratum-stitch-plan-strategy p-ok) 'shared-prefix-plus-delta-suffix)
             (fx= (multi-stratum-stitch-plan-rope-phase-error p-ok) 0)
             (fx= (multi-stratum-stitch-plan-gdn-splice-error p-ok) 0))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-multi-stratum-composition raw="
                   (multi-stratum-stitch-plan-reason p-raw)
                   " stale=" (multi-stratum-stitch-plan-reason p-stl))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] raw=" (multi-stratum-stitch-plan-strategy p-raw)
                   " stl=" (multi-stratum-stitch-plan-strategy p-stl))
        (exit 0)))))

;; Witness #78 (`epistemic-radix-batch-tenant`):
;; Naive arrival-order batching pays redundant prefix prefill and cross-tenant reuse
;; breaks cryptographic isolation. Real `radix-schedule-multi-cone-batch` strictly
;; dominates naive prefill cost while `radix-tenant-axes-compatible?` rejects foreign tenants.
(def (replay-epistemic-radix-batch-naive-arrival-and-cross-tenant wit)
  (let* ((sp  (jint (jref wit "spineTokens")))
         (t0  (jint (jref wit "sharedStratumZeroTokens")))
         (t1  (jint (jref wit "sharedStratumOneTokens")))
         (ta  (jint (jref wit "leafATokens")))
         (tb  (jint (jref wit "leafBTokens")))
         (cat (hash ("s0" (make-stratum-composition-spec "s0" 0 t0 0))
                    ("s1" (make-stratum-composition-spec "s1" 1 t1 0))
                    ("la" (make-stratum-composition-spec "la" 2 ta 0))
                    ("lb" (make-stratum-composition-spec "lb" 2 tb 0))))
         (q1  (make-radix-batch-query-spec "q1" "t-a" '("la" "s0" "s1") "a" 16 #f #f #f #f #f))
         (q2  (make-radix-batch-query-spec "q2" "t-a" '("lb" "s1" "s0") "b" 16 #f #f #f #f #f))
         (sc  (radix-schedule-multi-cone-batch
                RadixBatchTenantPolicy.
                (list q1 q2)
                (lambda (_tid ids) (map (lambda (i) (hash-ref cat i)) ids))
                (lambda (_tid) '())
                (lambda (_tid) sp)))
         (xok (radix-tenant-axes-compatible?
                RadixBatchTenantPolicy. "t-a" 5 "md" 1 "f16" "t-b" 5 "md" 1 "f16")))
    (if (and (fx< (radix-batch-schedule-estimated-radix-prefill-tokens sc)
                  (radix-batch-schedule-estimated-naive-prefill-tokens sc))
             (fx>= (radix-batch-schedule-steiner-root-count sc) 1)
             (not xok))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-radix-batch-tenant radix="
                   (radix-batch-schedule-estimated-radix-prefill-tokens sc)
                   " < naive=" (radix-batch-schedule-estimated-naive-prefill-tokens sc))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] radix=" (radix-batch-schedule-estimated-radix-prefill-tokens sc)
                   " naive=" (radix-batch-schedule-estimated-naive-prefill-tokens sc) " xok=" xok)
        (exit 0)))))

;; Witness #79 (`context-algebra-ir`):
;; Naive sequential concatenation breaks commutativity on orthogonal Stratum-1 siblings.
;; Real `build-context-ir-graph` + `context-ir-linearize` yield identical root digest
;; and Star-Causal origin |Anchor| regardless of insertion order.
(def (replay-context-algebra-ir-naive-noncommutative-sibling wit)
  (let* ((at (jint (jref wit "anchorTokens")))
         (sa (jint (jref wit "siblingATokens")))
         (sb (jint (jref wit "siblingBTokens")))
         (a0 (create-context-ir-atom "anc" +context-stratum-anchor+ at content-digest: "0001"))
         (x1 (create-context-ir-atom "sib-a" +context-stratum-mutable+ sa
               parents: '("anc") content-digest: "1111" orthogonal?: #t))
         (x2 (create-context-ir-atom "sib-b" +context-stratum-mutable+ sb
               parents: '("anc") content-digest: "aaaa" orthogonal?: #t))
         (g1 (build-context-ir-graph (list a0 x1 x2)))
         (g2 (build-context-ir-graph (list x2 a0 x1)))
         (l1 (context-ir-linearize g1))
         (inv-rej? (with-catch (lambda (_e) #t)
                     (lambda ()
                       (build-context-ir-graph
                         (list x1 (create-context-ir-atom "bad" 0 8 parents: '("sib-a"))))
                       #f))))
    (if (and (equal? (context-ir-graph-ordered-ids g1) (context-ir-graph-ordered-ids g2))
             (string=? (context-ir-graph-root-digest g1) (context-ir-graph-root-digest g2))
             (fx= (hash-get (context-ir-linearized-star-causal-starts l1) "sib-a") at)
             (fx= (hash-get (context-ir-linearized-star-causal-starts l1) "sib-b") at)
             inv-rej?)
      (begin
        (displayln "[WITNESS-REJECTED] context-algebra-ir canonical-root="
                   (context-ir-graph-root-digest g1) " star-origin=" at)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] g1=" (context-ir-graph-ordered-ids g1)
                   " g2=" (context-ir-graph-ordered-ids g2))
        (exit 0)))))

;; Witness #80 (`simd-kernels`):
;; Naive F32 inflation fails to match prepacked 36B-per-32-elem Q8 SIMD tile footprint.
;; Real `simd-q8-prepack-bytes` strictly beats `4 * rows * cols`.
(def (replay-simd-kernels-naive-unpacked-quant-and-stride wit)
  (let* ((rows (jint (jref wit "rows")))
         (cols (jint (jref wit "cols")))
         (want-q8 (jint (jref wit "expectedQ8Bytes")))
         (want-f32 (jint (jref wit "expectedF32Bytes")))
         (got-q8 (simd-q8-prepack-bytes rows cols))
         (got-f32 (fx* 4 (fx* rows cols))))
    (if (and (fx= got-q8 want-q8) (fx= got-f32 want-f32) (fx< got-q8 got-f32))
      (begin
        (displayln "[WITNESS-REJECTED] simd-kernels q8-bytes=" got-q8 " < f32-bytes=" got-f32)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] got-q8=" got-q8 " got-f32=" got-f32)
        (exit 0)))))

;; Witness #81 (`think-deduction`):
;; Naive early think close under uncertified projection, open frontier with
;; contradictions, or net-negative gain is rejected by real `ascent-deduce-certified-think-state`,
;; and high-churn retraction is rejected by `ascent-use-dred-incremental?`.
(def (replay-think-deduction-naive-early-close-and-uncertified wit)
  (let* ((mode (string->symbol (jref wit "projectionMode")))
         (est  (jint (jref wit "estRemaining")))
         (inj  (jint (jref wit "injectCost")))
         (ans  (jint (jref wit "answerOverhead")))
         (aff  (jint (jref wit "affectedEdges")))
         (ctrk (jint (jref wit "cTrack")))
         (tot  (jint (jref wit "totalEdges")))
         (sp   (make-ascent-think-spec '((s p0 v)) '((p0 p1)) '((p1 bad)) '((s p1 v))))
         (v1   (ascent-deduce-certified-think-state sp '() mode 50 1 1))
         (v2   (ascent-deduce-certified-think-state sp '() 'decision-head 50 1 1 #f #f #f))
         (v3   (ascent-deduce-certified-think-state sp '() 'decision-head est inj ans))
         (dred (ascent-use-dred-incremental? aff ctrk tot)))
    (if (and (eq? (ascent-think-verdict-action v1) 'uncertified-projection-blocked)
             (eq? (ascent-think-verdict-action v2) 'await-frontier-closed)
             (eq? (ascent-think-verdict-action v3) 'net-negative-short-circuit-blocked)
             (not dred))
      (begin
        (displayln "[WITNESS-REJECTED] think-deduction actions="
                   (list (ascent-think-verdict-action v1)
                         (ascent-think-verdict-action v2)
                         (ascent-think-verdict-action v3))
                   " dred=" dred)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] v1=" (ascent-think-verdict-action v1)
                   " v2=" (ascent-think-verdict-action v2)
                   " v3=" (ascent-think-verdict-action v3) " dred=" dred)
        (exit 0)))))

;; Witness #82 (`certified-envelope-sync`):
;; Equal-length prefix overwrite MUST trigger `'full-rebuild`, and partial tail
;; block `3503 -> 3520` MUST sync `[109 .. 110)` (1 tail block < 110 full blocks).
(def (replay-certified-envelope-sync-naive-overwrite-and-partial wit)
  (let* ((opos (jint (jref wit "overwritePos")))
         (cpep (jint (jref wit "curPrefixEpoch")))
         (epep (jint (jref wit "envPrefixEpoch")))
         (pidx (jint (jref wit "partialIndexed")))
         (ppos (jint (jref wit "partialPos")))
         (sb   (jint (jref wit "expectedStartBlk")))
         (eb   (jint (jref wit "expectedEndBlk")))
         (r1   (plan-incremental-env-sync opos opos cpep epep 8 7 1 1))
         (r2   (plan-incremental-env-sync pidx ppos 1 1 9 7 1 1)))
    (if (and (eq? r1 'full-rebuild)
             (pair? r2)
             (fx= (car r2) sb)
             (fx= (cdr r2) eb)
             (fx< (fx- (cdr r2) (car r2)) eb))
      (begin
        (displayln "[WITNESS-REJECTED] certified-envelope-sync overwrite=" r1 " tail=" r2)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] r1=" r1 " r2=" r2)
        (exit 0)))))

;; Witness #83 (`certified-mimo-splitk-plan`):
;; Short sequence `< 1024` and `B = 0` are rejected by `certified-mimo-use-splitk?`,
;; while exact & middle split selectors stay bounded by `maxMidSplits` and `maxTotalSplits`.
(def (replay-certified-mimo-splitk-naive-short-and-unbounded wit)
  (let* ((sseq (jint (jref wit "shortSeqLen")))
         (lseq (jint (jref wit "longSeqLen")))
         (nmid (jint (jref wit "nMid")))
         (nkv  (jint (jref wit "nKv")))
         (gsz  (jint (jref wit "gsize")))
         (b    (jint (jref wit "batch")))
         (hd   (jint (jref wit "headDim")))
         (maxm (jint (jref wit "maxMidSplits")))
         (maxt (jint (jref wit "maxTotalSplits")))
         (u1   (certified-mimo-use-splitk? b sseq))
         (u2   (certified-mimo-use-splitk? 0 lseq))
         (pm   (certified-mimo-select-mid-splits nmid nkv gsz b hd))
         (pe   (certified-mimo-select-exact-splits lseq nkv gsz b hd)))
    (if (and (not u1) (not u2)
             (fx>= pm 1) (fx<= pm maxm)
             (fx>= pe 1) (fx<= pe maxt)
             (fx<= (fx+ pm 1) maxt))
      (begin
        (displayln "[WITNESS-REJECTED] certified-mimo-splitk-plan short=" u1
                   " pm=" pm " pe=" pe)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] u1=" u1 " u2=" u2 " pm=" pm " pe=" pe)
        (exit 0)))))

;; Witness #84 (`credit-stock`):
;; Double release is idempotent (preserves `free + leased = total`) and late
;; completion after single-winner takeover is strictly blocked.
(def (replay-credit-stock-naive-double-release-and-split-brain wit)
  (let* ((lg   (new-credit-ledger 8))
         (cap  (make-stock-4d (jint (jref wit "capHost")) (jint (jref wit "capDev"))
                              (jint (jref wit "capBatch")) (jint (jref wit "capKv"))))
         (need (make-stock-4d (jint (jref wit "needHost")) (jint (jref wit "needDev"))
                              (jint (jref wit "needBatch")) (jint (jref wit "needKv"))))
         (_    (credit-ledger-set-capacity! lg "n1" cap)))
    (let-values (((ls _v) (credit-lease-acquire! lg "n1" "r1" need)))
      (let* ((rel1 (credit-lease-release! lg ls))
             (rel2 (credit-lease-release! lg ls))
             (cons? (credit-ledger-all-conserved? lg))
             (tr   (new-takeover-tracker 8)))
        (flight-register! tr "f-dup" "node-dead" 1 'd)
        (let* ((tk   (flight-try-takeover! tr "f-dup" "node-dead" "node-live" 2))
               (late (flight-try-complete! tr "f-dup" "node-dead")))
          (if (and rel1 (not rel2) cons? tk (not late))
            (begin
              (displayln "[WITNESS-REJECTED] credit-stock double-rel=" rel2
                         " conserved=" cons? " late-complete=" late)
              (exit 1))
            (begin
              (displayln "[WITNESS-UNREJECTED] rel1=" rel1 " rel2=" rel2
                         " cons=" cons? " tk=" tk " late=" late)
              (exit 0))))))))

;; Witness #85 (`continuation-watch-index`):
;; Live `watch-index-collect-candidates` includes opaque watchers on non-empty
;; retractions (refuting key-only skip), returns `'()` on empty retractions,
;; and `shard-epoch-tracker` recomputes min-epoch when the lowest bucket drains.
(def (replay-continuation-watch-index-naive-opaque-skip wit)
  (let* ((ka  (string->symbol (jref wit "keyA")))
         (kb  (string->symbol (jref wit "keyB")))
         (epl (jint (jref wit "epLow")))
         (eph (jint (jref wit "epHigh")))
         (idx (new-fact-watch-index 16))
         (tr  (new-shard-epoch-tracker)))
    (watch-index-add! idx 1 'actor-a (list ka) #f)
    (watch-index-add! idx 2 'opaque-b '() #t)
    (watch-index-add! idx 3 'immune-c (list kb) #f)
    (epoch-tracker-add-locked! tr epl)
    (epoch-tracker-add-locked! tr eph)
    (epoch-tracker-remove-locked! tr epl)
    (let ((c-nonempty (watch-index-collect-candidates idx (list ka)))
          (c-empty    (watch-index-collect-candidates idx '()))
          (new-min    (epoch-tracker-min-fast tr)))
      (if (and (fx= (length c-nonempty) 2)
               (memq 'actor-a c-nonempty)
               (memq 'opaque-b c-nonempty)
               (null? c-empty)
               (fx= new-min eph))
        (begin
          (displayln "[WITNESS-REJECTED] continuation-watch-index nonempty=" (length c-nonempty)
                     " empty=" (length c-empty) " min-ep=" new-min)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] nonempty=" c-nonempty " empty=" c-empty " min=" new-min)
          (exit 0))))))

;; Witness #86 (`dual-slot-async-pipeline`):
;; Live `dual-slot-exec!` enforces single-GPU exclusive ownership via CAS
;; (rejecting concurrent exclusive claim on peer slot) and lossless word packing.
(def (replay-dual-slot-async-pipeline-naive-double-gpu wit)
  (let* ((st (jint (jref wit "state")))
         (sl (jint (jref wit "slot")))
         (ep (jint (jref wit "epoch")))
         (w  (pipe-pack-word st sl ep))
         (p  (create-dual-slot-pipeline)))
    (dual-slot-begin! p 0)
    (dual-slot-begin! p 1)
    (let* ((ok0   (dual-slot-exec! p 0 #f))
           (dbl1  (dual-slot-exec! p 1 #f))
           (same0 (dual-slot-exec! p 0 #t))
           (bij?  (and (fx= (pipe-word-state w) st)
                       (fx= (pipe-word-slot w) sl)
                       (fx= (pipe-word-epoch w) ep))))
      (dual-slot-retire! p 0)
      (dual-slot-abort! p 1)
      (if (and ok0 (not dbl1) (not same0) bij?)
        (begin
          (displayln "[WITNESS-REJECTED] dual-slot-async-pipeline dbl1=" dbl1
                     " same0=" same0 " bij=" bij?)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] ok0=" ok0 " dbl1=" dbl1 " same0=" same0 " bij=" bij?)
          (exit 0))))))

;; Witness #87 (`online-continuation-schedule`):
;; Live `solve-online-cut-plan` beats `always-replay` in ample arena via `'keep`
;; and remains feasible via `'replay` in tight arena where `always-keep` fails OOM.
(def (replay-online-continuation-schedule-naive-fixed-layout wit)
  (let* ((ample (jint (jref wit "ampleArena")))
         (tight (jint (jref wit "tightArena")))
         (live  (jint (jref wit "liveBlocks")))
         (toks  (jint (jref wit "clauseTokens")))
         (tpb   (jint (jref wit "tokensPerBlock")))
         (act   (jint (jref wit "activeCount")))
         (p-auto-a (solve-online-cut-plan "auto" #t "metal" ample live toks tpb act 0 0 0 256))
         (p-rep-a  (solve-online-cut-plan "always-replay" #t "metal" ample live toks tpb act 0 0 0 256))
         (p-auto-t (solve-online-cut-plan "auto" #t "metal" tight live toks tpb act 0 0 0 256))
         (p-keep-t (solve-online-cut-plan "always-keep" #t "metal" tight live toks tpb act 0 0 0 256)))
    (if (and (online-exec-plan-feasible? p-auto-a)
             (eq? (online-exec-plan-cut-policy p-auto-a) 'keep)
             (< (online-exec-plan-solved-cost-us p-auto-a)
                (online-exec-plan-solved-cost-us p-rep-a))
             (not (online-exec-plan-feasible? p-keep-t))
             (online-exec-plan-feasible? p-auto-t)
             (eq? (online-exec-plan-cut-policy p-auto-t) 'replay))
      (begin
        (displayln "[WITNESS-REJECTED] online-continuation-schedule ample-us="
                   (online-exec-plan-solved-cost-us p-auto-a)
                   " replay-us=" (online-exec-plan-solved-cost-us p-rep-a)
                   " tight-keep-ok=" (online-exec-plan-feasible? p-keep-t))
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] ample=" (online-exec-plan-cut-policy p-auto-a)
                   " tight-keep=" (online-exec-plan-feasible? p-keep-t))
        (exit 0)))))

;; Witness #88 (`workload-feedback-mutator`):
;; Floor-clamped shifts from a shared capacity-constrained donor are strictly
;; non-commutative while preserving exact sum conservation and `min-floor`.
(def (replay-workload-feedback-mutator-naive-commutative-shift wit)
  (let* ((d0   (jint (jref wit "donorInit")))
         (t1   (jint (jref wit "t1Init")))
         (t2   (jint (jref wit "t2Init")))
         (o0   (jint (jref wit "otherInit")))
         (del  (jint (jref wit "delta")))
         (fl   (jint (jref wit "minFloor")))
         (base (list (cons 'amx-pretrans d0) (cons 'kv-paged t1)
                     (cons 'spec-tree t2) (cons 'cow-prefix o0)))
         (ab   (shift-lane-weight-conserving
                 (shift-lane-weight-conserving base 'amx-pretrans 'kv-paged del fl)
                 'amx-pretrans 'spec-tree del fl))
         (ba   (shift-lane-weight-conserving
                 (shift-lane-weight-conserving base 'amx-pretrans 'spec-tree del fl)
                 'amx-pretrans 'kv-paged del fl))
         (tot  (+ d0 t1 t2 o0)))
    (if (and (not (equal? ab ba))
             (= (apply + (map cdr ab)) tot)
             (= (apply + (map cdr ba)) tot)
             (>= (cdr (assq 'amx-pretrans ab)) fl)
             (>= (cdr (assq 'amx-pretrans ba)) fl))
      (begin
        (displayln "[WITNESS-REJECTED] workload-feedback-mutator ab=" ab " ba=" ba)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] ab=" ab " ba=" ba)
        (exit 0)))))

(register-witness-shard-dispatch!
  (lambda (prop wit exp act)
    (cond
      ((string=? prop "naive-argmax-world-and-unsafe-abduction-match-minimax-gate")
       (replay-causal-abduction-naive-argmax-and-unsafe wit))
      ((string=? prop "naive-undirected-reach-and-retracted-edge-match-mvcc-query-law")
       (replay-epistemic-query-naive-unfiltered-and-retracted wit))
      ((string=? prop "naive-uncapped-backoff-and-dup-disconnect-match-event-wire-guard")
       (replay-event-driven-wire-guard-naive-backoff-and-storm wit))
      ((string=? prop "naive-unendorsed-update-and-single-pass-judge-match-fail-closed-router")
       (replay-semantic-speech-act-naive-unendorsed-and-judge wit))
      ((string=? prop "naive-unbacked-direct-live-and-dirty-reuse-match-law24-policy")
       (replay-epistemic-direct-mount-naive-unbacked-and-dirty wit))
      ((string=? prop "naive-commutative-transform-chain-and-inverted-clamp-match-algebra")
       (replay-transform-algebra-naive-commutative-and-clamp wit))
      ((string=? prop "naive-low-authority-override-and-whatif-retract-match-causal-bridge")
       (replay-epistemic-causal-bridge-naive-low-authority wit))
      ((string=? prop "naive-unfused-cost-and-nan-argmax-match-tensor-ops-contract")
       (replay-tensor-ops-naive-unfused-and-nan-argmax wit))
      ((string=? prop "naive-raw-kv-concat-and-stale-cone-match-law25-policy")
       (replay-epistemic-multi-stratum-naive-raw-concat-and-stale wit))
      ((string=? prop "naive-arrival-batch-and-cross-tenant-reuse-dominate-radix-c4")
       (replay-epistemic-radix-batch-naive-arrival-and-cross-tenant wit))
      ((string=? prop "naive-sequential-concat-preserves-orthogonal-sibling-commutativity")
       (replay-context-algebra-ir-naive-noncommutative-sibling wit))
      ((string=? prop "naive-f32-inflation-matches-prepacked-q8-simd-tile-bytes")
       (replay-simd-kernels-naive-unpacked-quant-and-stride wit))
      ((string=? prop "naive-early-close-and-uncertified-projection-match-bitemporal-deduction")
       (replay-think-deduction-naive-early-close-and-uncertified wit))
      ((string=? prop "naive-incremental-sync-skips-prefix-overwrite-and-partial-tail-block")
       (replay-certified-envelope-sync-naive-overwrite-and-partial wit))
      ((string=? prop "naive-unbounded-splitk-and-short-seq-admission-match-mimo-plan")
       (replay-certified-mimo-splitk-naive-short-and-unbounded wit))
      ((string=? prop "naive-double-release-and-split-brain-takeover-match-credit-stock")
       (replay-credit-stock-naive-double-release-and-split-brain wit))
      ((string=? prop "naive-opaque-skip-and-stale-min-epoch-match-watch-index")
       (replay-continuation-watch-index-naive-opaque-skip wit))
      ((string=? prop "naive-unclaimed-double-gpu-and-unmasked-pack-match-dual-slot")
       (replay-dual-slot-async-pipeline-naive-double-gpu wit))
      ((string=? prop "naive-always-replay-dominates-joint-online-continuation-schedule")
       (replay-online-continuation-schedule-naive-fixed-layout wit))
      ((string=? prop "naive-sequential-lane-shift-commutes-under-shared-donor-headroom")
       (replay-workload-feedback-mutator-naive-commutative-shift wit))
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT4] " prop)
       (exit 0)))))
