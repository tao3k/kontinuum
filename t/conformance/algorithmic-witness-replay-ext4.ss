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
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-bridge
        (only-in :clan/poo/object .cc)
        :tao3k/kontinuum/std/ops/transform-algebra
        :tao3k/kontinuum/std/ops/tensor-ops)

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
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT4] " prop)
       (exit 0)))))
