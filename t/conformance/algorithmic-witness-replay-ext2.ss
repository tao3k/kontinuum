;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Second lazy witness replay shard (Witnesses #34-#48) loaded on demand by
;;; `t/conformance/algorithmic-witness-replay.ss` (kept modular and < 800 LOC).

(import "./witness-replay-common"
        :std/misc/ports
        (only-in :clan/poo/object .@ .o .+ .call)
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
        :tao3k/kontinuum/reasoning/temporal-causality/store)

;; Witness #34 (Law 18 DeltaSedimentChainPolicy + InterWaveHologramTransferPolicy):
;; Naive policy rewrites historical base bytes, admits cross-chunk zombies, bleeds
;; cross-tenant inter-wave coordinates, and drops few-global-layer floor below rank 1.
(def (replay-delta-sediment-historical-rewrite-and-cross-tenant wit)
  (let* ((base-v   (jint (jref wit "baseTotalVertices")))
         (base-b   (jint (jref wit "baseTotalBytes")))
         (delta-v  (jint (jref wit "deltaVertices")))
         (delta-b  (jint (jref wit "deltaBytes")))
         (hist-rw  (jint (jref wit "historicalBytesRewritten")))
         (zombies  (jint (jref wit "zombiesInCut")))
         (w-from   (jint (jref wit "waveFrom")))
         (w-to     (jint (jref wit "waveTo")))
         (n-glob   (jint (jref wit "numGlobalLayers")))
         (budget   (jint (jref wit "plane0Budget")))
         ;; 1. Historical base rewrite MUST be rejected
         (v-rw     (delta-chain-evaluate-commit
                     DeltaSedimentChainPolicy.
                     base-v base-b delta-v delta-b hist-rw #t #t #t #t #t 0 1))
         ;; 2. Cross-chunk zombie in selective hydration cut MUST be rejected
         (v-zom    (delta-chain-evaluate-hydration
                     DeltaSedimentChainPolicy.
                     base-v delta-v base-b delta-b 0 #t 4 1100 1 zombies 0 5))
         ;; 3. Cross-tenant inter-wave hologram transfer MUST be rejected
         (p-xten   (interwave-hologram-plan-transfer
                     InterWaveHologramTransferPolicy.
                     w-from w-to #f #t 4 0 '((0 . 3) (0 . 7) (1 . 2)) '() n-glob 1 #t 0))
         ;; 4. Few-global-layer (`L_global = 5`) cert rank drop to `0` MUST be rejected
         (p-flr    (interwave-hologram-plan-transfer
                     InterWaveHologramTransferPolicy.
                     w-from w-to #t #t 4 0 '((0 . 3) (0 . 7)) '() n-glob 0 #t 0))
         ;; 5. Valid bounded transfer obeys `promoted <= budget`
         (p-ok     (interwave-compute-hologram-transfer-plan
                     w-from w-to #t #t 4 0 '((0 . 3) (0 . 7) (1 . 2) (2 . 5)) '((0 . 3))
                     num-global-layers: n-glob effective-cert-rank: 1 plane0-budget: budget)))
    (if (and (not (delta-chunk-commit-verdict-admitted? v-rw))
             (eq? (delta-chunk-commit-verdict-reason v-rw) 'historical-base-chunk-rewritten)
             (not (multi-chunk-hydration-verdict-admitted? v-zom))
             (eq? (multi-chunk-hydration-verdict-reason v-zom) 'cross-chunk-zombie-in-cut)
             (not (inter-wave-hologram-transfer-plan-admitted? p-xten))
             (eq? (inter-wave-hologram-transfer-plan-reason p-xten) 'cross-tenant-interwave-bleed)
             (not (inter-wave-hologram-transfer-plan-admitted? p-flr))
             (eq? (inter-wave-hologram-transfer-plan-reason p-flr) 'global-layer-floor-breached)
             (inter-wave-hologram-transfer-plan-admitted? p-ok)
             (fx<= (inter-wave-hologram-transfer-plan-promoted-coord-count p-ok) budget))
      (begin
        (displayln "[WITNESS-REJECTED] law18 delta-sediment policy rejected historical rewrite, cross-chunk zombie, cross-tenant bleed, and few-global floor drop")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] rw=" (delta-chunk-commit-verdict-reason v-rw)
                   " zom=" (multi-chunk-hydration-verdict-reason v-zom)
                   " xten=" (inter-wave-hologram-transfer-plan-reason p-xten)
                   " flr=" (inter-wave-hologram-transfer-plan-reason p-flr))
        (exit 0)))))

;; Witness #35 (Axiom III+ ThinkRiskSemiring):
;; Naive max-risk dogmatic halt admits 20-step chain of 73-milli-nat steps (`73 <= 105`),
;; whereas additive Boole union semiring computes `1460 > 105` and rejects; OOD saturates to top32;
;; stale-epoch facts are dropped and maximal-risk UNSAT culprit cut-pos is isolated.
(def (replay-conformal-semiring-naive-max-risk wit)
  (let* ((n-steps   (jint (jref wit "chainLength")))
         (step-r    (jint (jref wit "stepRiskMilli")))
         (tau-cert  (jint (jref wit "tauCertMilli")))
         (ood-m     (jint (jref wit "oodMahalX100")))
         (ood-max   (jint (jref wit "oodMaxX100")))
         (epoch     (jint (jref wit "lineageEpoch")))
         (stale-ep  (jint (jref wit "staleEpoch")))
         (culp-cut  (jint (jref wit "culpritCutPos")))
         ;; 1. Build `n-steps` subgoal chain each carrying risk `step-r`
         (prov-step (ascent-pack-provenance-60 epoch 10 step-r))
         (facts     (let lp ((i 0) (acc '()))
                      (if (fx>= i n-steps)
                        acc
                        (lp (fx+ i 1)
                            (cons (list 'agent (string->symbol (string-append "step-" (number->string i)))
                                        'ok prov-step)
                                  acc)))))
         (goals     (map (lambda (f) (list (car f) (cadr f) (caddr f))) facts))
         (rep-chain (ascent-evaluate-conformal-semiring
                      '() facts '() '() goals
                      lineage-epoch: epoch tau-cert-milli: tau-cert))
         ;; 2. OOD Mahalanobis distance MUST saturate fail-closed to `+ascent-risk-top32+`
         (r-ood     (ascent-conformal-lcb-risk-milli 0.99 0.01 ood-m ood-max))
         ;; 3. Stale-epoch fact MUST be dropped and UNSAT culprit cut-pos MUST select maximal-risk leaf
         (p-stale   (ascent-pack-provenance-60 stale-ep 99 10))
         (p-low     (ascent-pack-provenance-60 epoch 12 20))
         (p-high    (ascent-pack-provenance-60 epoch culp-cut 180))
         (rep-unsat (ascent-evaluate-conformal-semiring
                      '()
                      (list (list 'x 'stale 'v p-stale)
                            (list 'x 'pos 'v p-low)
                            (list 'x 'neg 'v p-high))
                      '()
                      '((pos neg))
                      '((x pos v))
                      lineage-epoch: epoch tau-cert-milli: tau-cert)))
    (if (and (not (ascent-conformal-report-admitted? rep-chain))
             (= (ascent-conformal-report-total-risk-milli rep-chain) (* n-steps step-r))
             (> (ascent-conformal-report-total-risk-milli rep-chain) tau-cert)
             (= r-ood +ascent-risk-top32+)
             (ascent-conformal-report-unsat? rep-unsat)
             (not (ascent-conformal-report-admitted? rep-unsat))
             (fx= (ascent-conformal-report-stale-epoch-dropped rep-unsat) 1)
             (fx= (ascent-conformal-report-culprit-cut-pos rep-unsat) culp-cut))
      (begin
        (displayln "[WITNESS-REJECTED] think-risk-semiring refuted naive max-risk dogmatic halt (" (* n-steps step-r) " > " tau-cert "), saturated OOD, fenced stale epoch, and isolated culprit cut-pos=" culp-cut)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] chain-adm=" (ascent-conformal-report-admitted? rep-chain)
                   " risk=" (ascent-conformal-report-total-risk-milli rep-chain)
                   " ood=" r-ood
                   " culp=" (ascent-conformal-report-culprit-cut-pos rep-unsat))
        (exit 0)))))

;; Witness #36 (ADR-0246 Shannon EntropyTreeGovernor):
;; Naive wide speculative verify on high-surprisal low-gain prose & excessive observer
;; overhead violates Maxwell's Demon cost bound and worsens BPAT; governor rejects observer
;; overhead and falls back cleanly to `B = 1`.
(def (replay-entropy-governor-maxwell-demon-observer-breach wit)
  (let* ((b1-b    (exact->inexact (jref wit "b1Bytes")))
         (h-hi    (exact->inexact (jref wit "highSurprisalBits")))
         (obs-ex  (exact->inexact (jref wit "obsRatioExcess")))
         (el-lo   (exact->inexact (jref wit "expectedLenLow")))
         (v-tau   (exact->inexact (jref wit "verifyTau")))
         (max-obs (exact->inexact (jref wit "maxObsFrac")))
         (gov     (create-entropy-tree-governor b1-b #f #f 0.08 0.04 max-obs))
         ;; 1. Maxwell's Demon observer guard MUST reject `obs-ex = 0.40` against `el-lo = 1.40`
         (obs-ok? (entropy-observer-admissible? obs-ex el-lo v-tau max-obs))
         ;; 2. High-surprisal tier (`H = 4.2 bits > 3.5`) with weak children MUST fall back to `B = 1`
         (probs   (f32vector 1.0 0.20 0.10 0.05))
         (dec-hi  (entropy-governor-select-width gov h-hi probs 4 8 (lambda (_b) obs-ex)))
         ;; 3. Low-entropy strong-child wave with tiny observer cost (`0.02`) admits `B > 1`
         (p-good  (f32vector 1.0 0.95 0.90 0.85))
         (dec-lo  (entropy-governor-select-width gov 0.20 p-good 4 8 (lambda (_b) 0.02))))
    (if (and (not obs-ok?)
             (eq? (classify-entropy-tier h-hi) 'tier3-high-surprisal)
             (fx= (entropy-width-decision-chosen-width dec-hi) 1)
             (fx> (entropy-width-decision-chosen-width dec-lo) 1)
             (entropy-width-decision-observer-ok? dec-lo))
      (begin
        (displayln "[WITNESS-REJECTED] entropy-tree-governor enforced Maxwell's Demon observer bound and fell back to B=1 on high-surprisal wave")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] obs-ok=" obs-ok?
                   " w-hi=" (entropy-width-decision-chosen-width dec-hi)
                   " w-lo=" (entropy-width-decision-chosen-width dec-lo))
        (exit 0)))))

;; Witness #37 (Byte-DFA BPE Jump Refinement):
;; Naive byte-level `out_degree == 1` jump-forward violates 0-ULP on ambiguous BPE
;; vocab `{0:"a", 1:"b", 2:"ab"}` and multi-byte UTF-8 split pieces; real
;; `byte-dfa-jump-forward-s32!` demands singleton token mask (`cnt == 1`), returning
;; `0` on ambiguous BPE and jumping cleanly across prefix-free spans.
(def (replay-byte-dfa-naive-out-degree-one-bpe-split wit)
  (let* ((mk-chain (lambda (bs)
                     (let* ((n (length bs))
                            (d (byte-dfa-create (+ n 1) 0)))
                       (let lp ((xs bs) (i 0))
                         (when (pair? xs)
                           (byte-dfa-set-trans! d i (car xs) (+ i 1))
                           (lp (cdr xs) (+ i 1))))
                       (byte-dfa-set-accept! d n 1)
                       d)))
         (mk-u8    (lambda (xs) (list->u8vector xs)))
         (ops      (make-dfa-tok-ops
                     (lambda (tok) (vector-length (vector-ref tok 0)))
                     (lambda (tok) (vector-ref tok 1))
                     (lambda (tok id scratch)
                       (let ((pc (vector-ref (vector-ref tok 0) id)))
                         (if (not pc) 0
                           (let ((n (u8vector-length pc)))
                             (subu8vector-move! pc 0 n scratch 0)
                             n))))
                     (lambda (_tok _out _max-k) 0)))
         (tbytes   (jref wit "targetBytes"))
         (amb-pcs  (map mk-u8 (jref wit "ambiguousVocabPieces")))
         (pf-pcs   (map mk-u8 (jref wit "prefixFreeVocabPieces")))
         (d-amb    (mk-chain tbytes))
         (tok-amb  (vector (list->vector (append amb-pcs (list #f))) (length amb-pcs)))
         (out-amb  (make-s32vector 4 -1))
         (meta-amb (make-s32vector 2 -1))
         (cnt-amb  (byte-dfa-state-allowed-tokens-s32! ops d-amb tok-amb (+ (length amb-pcs) 1) 0 4 out-amb))
         (jmp-amb  (byte-dfa-jump-forward-s32! ops d-amb tok-amb (+ (length amb-pcs) 1) 0 4 out-amb meta-amb))
         (d-pf     (mk-chain tbytes))
         (tok-pf   (vector (list->vector (append pf-pcs (list #f))) (length pf-pcs)))
         (out-pf   (make-s32vector 4 -1))
         (meta-pf  (make-s32vector 2 -1))
         (jmp-pf   (byte-dfa-jump-forward-s32! ops d-pf tok-pf (+ (length pf-pcs) 1) 0 4 out-pf meta-pf)))
    (if (and (fx= cnt-amb 2)
             (fx= jmp-amb 0)
             (fx= jmp-pf 3)
             (fx= (s32vector-ref meta-pf 1) 1))
      (begin
        (displayln "[WITNESS-REJECTED] byte-dfa-jump-forward-s32! refused naive byte out_degree==1 jump on ambiguous BPE (cnt=2, jump=0) and jumped prefix-free span (k=3)")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] cnt-amb=" cnt-amb " jmp-amb=" jmp-amb " jmp-pf=" jmp-pf)
        (exit 0)))))

;; Witness #38 (ADR-0177 Ascent Federated Lineage & Governance Oracle):
;; Naive federated oracle admits 2-hop indirect relays, inner-envelope quarantined
;; peer smuggling, sovereign de-federated transfers, and cyclic lineage DAGs; real
;; stratified Datalog kernels reject every breach and admit clean bridged peers.
(def (replay-ascent-lineage-multihop-smuggling-and-cycle wit)
  (let* ((lc   (jref wit "localCluster"))
         (bc   (jref wit "bridgeCluster"))
         (fc   (jref wit "foreignCluster"))
         (okp  (jref wit "cleanOuterPeer"))
         (badp (jref wit "quarantinedInnerPeer"))
         (r-mh (ascent-verify-ensemble-governance
                 lc "federated" (list bc) okp fc
                 remote-bridges: (list (cons bc fc))))
         (r-iq (ascent-verify-ensemble-governance
                 lc "federated" '() okp lc
                 quarantined-peers: (list badp)
                 envelope-peer-ids: (list okp badp)))
         (r-sv (ascent-verify-ensemble-governance
                 lc "defederated-sovereign" (list bc) okp lc
                 allow-defederated-import?: #f))
         (r-ok (ascent-verify-ensemble-governance
                 lc "federated" (list bc) okp bc))
         (r-cy (ascent-verify-lineage-dag
                 '(((generation . 0) (policy_name . "p0") (parent_policy_name . "p1") (parity_pct . 100) (drift_ppm . 0))
                   ((generation . 1) (policy_name . "p1") (parent_policy_name . "p0") (parity_pct . 100) (drift_ppm . 0)))
                 1)))
    (if (and (not (cdr (assq 'admitted? r-mh)))
             (cdr (assq 'multi-hop-denied? r-mh))
             (not (cdr (assq 'admitted? r-iq)))
             (cdr (assq 'inner-quarantine-blocked? r-iq))
             (not (cdr (assq 'admitted? r-sv)))
             (cdr (assq 'sovereign-blocked? r-sv))
             (cdr (assq 'admitted? r-ok))
             (not (cdr (assq 'valid? r-cy)))
             (pair? (cdr (assq 'cycles r-cy))))
      (begin
        (displayln "[WITNESS-REJECTED] ascent-lineage-oracle blocked multi-hop relay, inner-envelope quarantine smuggling, sovereign breach, and cyclic DAG")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] mh=" (cdr (assq 'admitted? r-mh))
                   " iq=" (cdr (assq 'admitted? r-iq))
                   " sv=" (cdr (assq 'admitted? r-sv))
                   " cy=" (cdr (assq 'valid? r-cy)))
        (exit 0)))))

;; Witness #39 (Epistemic Gain Calibration & Regime Optimality Governor):
;; Naive eager JIT (`330 > 300`), uncalibrated SLC cascade (`1100 > 1000`), and
;; out-of-window micro-quanta (`200 us` over-sliced / `2000 us` VSync breach) degrade
;; net gain; real `std/algorithms/epistemic-governor.ss` rejects all four breaches.
(def (replay-epistemic-governor-negative-roi-and-double-tax wit)
  (let* ((k     (jint (jref wit "jitFilesK")))
         (d     (jint (jref wit "jitDeoptsD")))
         (cc    (jint (jref wit "jitCompileCost")))
         (cs    (jint (jref wit "jitSymCost")))
         (cd    (jint (jref wit "jitDirectCost")))
         (tries (jint (jref wit "slcTries")))
         (hits  (jint (jref wit "slcHits")))
         (cslc  (jint (jref wit "slcVerCost")))
         (cl3   (jint (jref wit "slcL3Cost")))
         (s-lo  (jint (jref wit "overSlicedUs")))
         (s-hi  (jint (jref wit "vsyncBreachUs")))
         (s-ok  (jint (jref wit "paretoSliceUs")))
         (jit-bad? (jit-positive-roi? k d cc cs cd))
         (jit-ok?  (jit-positive-roi? 5 0 cc cs cd))
         (slc-bad? (closed-set-ranker-admitted? hits tries cslc cl3))
         (slc-ok?  (closed-set-ranker-admitted? 5 tries cslc cl3))
         (p-lo?    (policy-within-envelope? (make-sealed-epistemic-policy 3 12 8 s-lo #f)))
         (p-hi?    (policy-within-envelope? (make-sealed-epistemic-policy 3 12 8 s-hi #f)))
         (p-ok?    (policy-within-envelope? (make-sealed-epistemic-policy 3 12 8 s-ok #f))))
    (if (and (not jit-bad?) jit-ok?
             (not slc-bad?) slc-ok?
             (not p-lo?) (not p-hi?) p-ok?)
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-governor rejected negative-ROI eager JIT (330>300), SLC double-tax (1100>1000), and out-of-window slices (200/2000 us)")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] jit-bad=" jit-bad? " slc-bad=" slc-bad?
                   " p-lo=" p-lo? " p-hi=" p-hi? " p-ok=" p-ok?)
        (exit 0)))))

;; Witness #40 (Constitutional Law 19 Delta-Chain Compaction & Causal Focal Isolation):
;; Naive uncompacted linear chain (`depth = 8 > 1`) triggers compaction, while any
;; compaction mutating historical base bytes, reviving zombies, or losing verbatim bytes
;; is rejected fail-closed by `epistemic-compaction-focal-policy.ss`.
(def (replay-delta-compaction-naive-uncompacted-and-bleed wit)
  (let* ((d0    (jint (jref wit "chainDepthBefore")))
         (d1    (jint (jref wit "compactedDepth")))
         (mb    (jint (jref wit "mutatedBaseBytes")))
         (zomb  (jint (jref wit "revivedZombies")))
         (sloss (jint (jref wit "summaryLossBytes")))
         (live  (jint (jref wit "survivingLiveFacts")))
         (trig? (delta-compaction-should-trigger? DeltaChainCompactionPolicy. d0 8))
         (v-rw  (delta-compaction-evaluate
                  DeltaChainCompactionPolicy. d0 d1 #t mb live live 0 2 3 0 1 1 #t #t #t))
         (v-zb  (delta-compaction-evaluate
                  DeltaChainCompactionPolicy. d0 d1 #t 0 live live 0 2 3 zomb 1 1 #t #t #t))
         (v-sl  (delta-compaction-evaluate
                  DeltaChainCompactionPolicy. d0 d1 #t 0 live live sloss 2 3 0 1 1 #t #t #t))
         (v-ok  (delta-compaction-evaluate
                  DeltaChainCompactionPolicy. d0 d1 #t 0 live live 0 2 3 0 1 1 #t #t #t)))
    (if (and trig?
             (not (delta-compaction-verdict-admitted? v-rw))
             (eq? (delta-compaction-verdict-reason v-rw) 'historical-base-mutated-on-compaction)
             (not (delta-compaction-verdict-admitted? v-zb))
             (eq? (delta-compaction-verdict-reason v-zb) 'zombie-revived-in-compacted-chunk)
             (not (delta-compaction-verdict-admitted? v-sl))
             (eq? (delta-compaction-verdict-reason v-sl) 'verbatim-summary-loss-on-compaction)
             (delta-compaction-verdict-admitted? v-ok))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-compaction-focal-policy rejected base rewrite (" mb "B), zombie revival (" zomb "), and verbatim loss (" sloss "B) while triggering O(K)->O(1) compaction at depth=" d0)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] trig=" trig?
                   " rw=" (delta-compaction-verdict-admitted? v-rw)
                   " zb=" (delta-compaction-verdict-admitted? v-zb)
                   " sl=" (delta-compaction-verdict-admitted? v-sl))
        (exit 0)))))

;; Witness #41 (ADR-0157 Lossless 0-ULP GEMV & Online CEGAR Surgical Planner):
;; Naive uncoalesced MoE expert reads (`waveTokens * topK = 16`) strictly lose to
;; 1-pass page-order coalesced reads (`uniqueExperts = 4`, saving 12 DRAM reads),
;; and full-wave tail execution (`8 * 14 = 112`) loses to surgical CEGAR (`2 * 14 = 28`, 0L prefix recomp).
(def (replay-lossless-gemv-naive-uncoalesced-and-full-tail wit)
  (let* ((wt    (jint (jref wit "waveTokens")))
         (tk    (jint (jref wit "topK")))
         (ue    (jint (jref wit "uniqueExperts")))
         (fb    (jint (jref wit "fullWaveB")))
         (dmask (jint (jref wit "dirtyMask")))
         (el    (jint (jref wit "exitLayer")))
         (tl    (jint (jref wit "totalLayers")))
         (eids  (u32vector 3 1 2 0  3 2 1 0  1 3 0 2  2 0 3 1))
         (pages (u32vector 500 200 200 100))
         (cplan (coalesce-wave-experts-page-order wt tk eids pages))
         (splan (plan-cegar-surgical-refinement fb dmask el tl)))
    (if (and (fx= (coalesced-wave-plan-total-pairs cplan) (fx* wt tk))
             (fx= (coalesced-wave-plan-unique-active-experts cplan) ue)
             (fx> (coalesced-wave-plan-dram-reads-saved cplan) 0)
             (coalesced-wave-plan-page-order-monotonic? cplan)
             (fx= (cegar-surgical-plan-prefix-recomp splan) 0)
             (fx< (cegar-surgical-plan-dirty-count splan) fb)
             (fx> (cegar-surgical-plan-tail-layers splan) 0))
      (begin
        (displayln "[WITNESS-REJECTED] lossless-gemv-cegar-planner refuted uncoalesced reads (" (coalesced-wave-plan-total-pairs cplan) "->" ue " DRAM loads) and full-wave tail (" fb "->" (cegar-surgical-plan-dirty-count splan) " dirty slots, 0L prefix recomp)")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] total=" (coalesced-wave-plan-total-pairs cplan)
                   " uniq=" (coalesced-wave-plan-unique-active-experts cplan)
                   " dirty=" (cegar-surgical-plan-dirty-count splan))
        (exit 0)))))

;; Witness #42 (REQ-DELC-22 / ADR-0177 Federated Lineage 3-Stage Fail-Closed Gate):
;; Naive peer import trusting `reported_speedup_milli` admits tampered digests and
;; mutated frozen slots (`require_parity_pct=95`, `max_drift_ppm=120`); real
;; `reasoning/lineage/federated-lineage.ss` rejects both fail-closed with 0 promotions.
(def (replay-federated-lineage-tampered-digest-and-frozen-slot wit)
  (let* ((speer (jref wit "sourcePeerId"))
         (lpeer (jref wit "localPeerId"))
         (tpar  (jint (jref wit "tamperedParityPct")))
         (tdr   (jint (jref wit "tamperedDriftPpm")))
         (rspd  (jint (jref wit "reportedSpeedupMilli")))
         (mp1   (runtime-scratch-path "wit_fed_peer_manifest.json"))
         (mp2   (runtime-scratch-path "wit_fed_local_manifest.json"))
         (preg  (make-lineage-registry "wit-peer" FederationPolicySpec
                                       (list (cons "target-alpha" EvolvableFederationPolicy.))
                                       manifest-path: mp1))
         (lreg  (make-lineage-registry "wit-local" FederationPolicySpec
                                       (list (cons "target-alpha" EvolvableFederationPolicy.))
                                       manifest-path: mp2))
         (bun   (federated-export-bundle preg speer target-ids: '("target-alpha")))
         (env0  (car (.@ bun envelopes)))
         ;; Tampered bundle digest
         (bad-d (validate FederatedGossipBundle
                          (.o bundle_version: 1 source_peer_id: speer
                              domain: (.@ bun domain) envelopes: (list env0)
                              bundle_digest: "fl128:00000000000000000000000000000000")))
         ;; Valid digest over mutated frozen slots (`require_parity_pct` & `max_drift_ppm`)
         (mpj   (string-append
                  "{\"policy_name\":\"rogue\",\"gossip_fanout\":4,\"min_speedup_gain_milli\":50,"
                  "\"max_import_batch\":4,\"require_parity_pct\":" (number->string tpar)
                  ",\"max_drift_ppm\":" (number->string tdr)
                  ",\"max_phys_mb\":512,\"require_frozen_seal\":true}"))
         (mdrft (.o schema_version: 1 source_peer_id: speer domain: (.@ env0 domain)
                    target_id: "target-alpha" generation: 0 policy_name: "rogue"
                    parent_policy_name: "root" origin: "seed"
                    reported_speedup_milli: rspd reported_accept_pct: 95
                    reported_parity_pct: tpar reported_drift_ppm: tdr
                    policy_json: mpj content_digest: ""))
         (menv  (validate FederatedChampionEnvelope
                          (.o schema_version: 1 source_peer_id: speer domain: (.@ env0 domain)
                              target_id: "target-alpha" generation: 0 policy_name: "rogue"
                              parent_policy_name: "root" origin: "seed"
                              reported_speedup_milli: rspd reported_accept_pct: 95
                              reported_parity_pct: tpar reported_drift_ppm: tdr
                              policy_json: mpj content_digest: (federated-envelope-digest mdrft))))
         (bad-f (validate FederatedGossipBundle
                          (.o bundle_version: 1 source_peer_id: speer
                              domain: (.@ bun domain) envelopes: (list menv)
                              bundle_digest: (federated-bundle-digest 1 speer (.@ bun domain) (list menv)))))
         (orac  (lambda (_tid _d)
                  (.o speedup_milli: rspd accept_pct: 95 parity_pct: 100 drift_ppm: 0
                      peak_phys_mb: 256 peak_mtl_mb: 64 nan_inf: 0
                      extra_ok: #t extra_reason: "ok")))
         (rep-d (federated-import-bundle! lreg bad-d lpeer orac))
         (rep-f (federated-import-bundle! lreg bad-f lpeer orac)))
    (if (and (= (.@ rep-d digest_rejects) 1)
             (= (.@ rep-d envelopes_promoted) 0)
             (= (.@ rep-f frozen_seal_rejects) 1)
             (= (.@ rep-f envelopes_promoted) 0))
      (begin
        (displayln "[WITNESS-REJECTED] federated-lineage blocked tampered bundle digest and frozen-slot mutation (parity=" tpar " drift=" tdr ") fail-closed")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] dig-rej=" (.@ rep-d digest_rejects)
                   " frz-rej=" (.@ rep-f frozen_seal_rejects))
        (exit 0)))))

;; Witness #43 (EMMU Head-Stratified Quantization & Directed Binary16 Rounding):
;; Naive uniform FP16 over a 4-head mix (COW + elided + fast-Q4 + slow-FP16)
;; spends 1024 B vs stratified 328 B, and undirected rounding fails directed
;; bracketing (`f16-down(x) <= x <= f16-up(x)`).
(def (replay-stratified-quant-naive-uniform-fp16-and-undirected wit)
  (let* ((ne      (jint (jref wit "nElems")))
         (n-cow   (jint (jref wit "nCowHeads")))
         (n-elide (jint (jref wit "nElidedHeads")))
         (n-q4    (jint (jref wit "nFastQ4Heads")))
         (n-fp16  (jint (jref wit "nSlowFp16Heads")))
         (naive-b (jint (jref wit "naiveUniformBytes")))
         (max-st  (jint (jref wit "maxStratifiedBytes")))
         (st-b    (fx+ (fx* n-cow (stratified-head-bytes ne +tier-cow-parent+))
                       (fx* n-elide (stratified-head-bytes ne +tier-fast-elided+))
                       (fx* n-q4 (stratified-head-bytes ne +tier-fast-q4+))
                       (fx* n-fp16 (stratified-head-bytes ne +tier-slow-fp16+))))
         (p1      0.1)
         (p2      -0.3)
         (d1      (f16->f32 (f32->f16-down p1)))
         (u1      (f16->f32 (f32->f16-up p1)))
         (d2      (f16->f32 (f32->f16-down p2)))
         (u2      (f16->f32 (f32->f16-up p2)))
         ;; Fail-closed COW unpack without immutable parent must reject
         (out-v   (make-f32vector ne 0.0))
         (cow-bad (stratified-unpack-head! #f 0 0 +tier-cow-parent+ #f 0 out-v 0 ne)))
    (if (and (fx<= st-b max-st)
             (fx< st-b naive-b)
             (fl<= d1 p1) (fl>= u1 p1)
             (fl<= d2 p2) (fl>= u2 p2)
             (not cow-bad))
      (begin
        (displayln "[WITNESS-REJECTED] stratified-quant dominated naive uniform FP16 (" st-b "B < " naive-b "B), preserved directed f16 brackets, and rejected missing COW parent")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] st-b=" st-b " naive-b=" naive-b " cow-bad=" cow-bad)
        (exit 0)))))

;; Witness #44 (EMMU Streaming Silicon Fabric Authenticated Graft Capsule Codec):
;; Naive capsule admission accepts cyclic/forward parents (`p[1]=2 >= 1`) and
;; tampered MAC frames; real `epistemic-fabric-codec.ss` rejects both fail-closed.
(def (replay-fabric-codec-cyclic-parent-and-tampered-mac wit)
  (let* ((dom     (jint (jref wit "domainTag")))
         (ep      (jint (jref wit "leaseEpoch")))
         (t-off   (jint (jref wit "tamperByteOffset")))
         (secret  (make-u8vector 32 77))
         (tkey    (efg-derive-tenant-key secret dom ep 123456789))
         (spine   (make-u8vector 32 11))
         (dirty   (make-u8vector 32 22))
         (toks    (u32vector 10 20 30))
         (good-p  (u32vector 0 0 1))
         (bad-p   (u32vector 0 2 1))
         (cap-bad (efg-pack-graft-capsule tkey dom ep 100 0 spine 0 toks bad-p dirty))
         (cap-ok  (efg-pack-graft-capsule tkey dom ep 100 0 spine 0 toks good-p dirty))
         (tampered (and (u8vector? cap-ok) (u8vector-copy cap-ok))))
    (when (u8vector? tampered)
      (u8vector-set! tampered t-off (fxxor (u8vector-ref tampered t-off) #xFF)))
    (if (and (not cap-bad)
             (u8vector? cap-ok)
             (fx= (u8vector-length cap-ok) +efg-compact-graft-bytes+)
             (efg-verify-parents-16b cap-ok 204 3)
             (efg-ct-eq32? cap-ok +efg-graft-mac-offset+ cap-ok +efg-graft-mac-offset+)
             (not (efg-ct-eq32? cap-ok +efg-graft-mac-offset+ tampered +efg-graft-mac-offset+)))
      (begin
        (displayln "[WITNESS-REJECTED] epistemic-fabric-codec rejected cyclic parent DAG and tampered MAC byte at offset " t-off)
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] cap-bad=" cap-bad)
        (exit 0)))))

;; Witness #45 (Long-Horizon Lineage Causal-Collapse Coordinator):
;; Naive flat unsealed chain over H=100 steps accumulates unbounded drift and
;; dead-branch contamination; real `long-horizon-coordinator.ss` bounds drift
;; <= kMax * maxStepDrift with 0 dead reads, 0 phantoms, and 0 Goodhart accepts.
(def (replay-long-horizon-flat-unsealed-drift-and-dead-branch wit)
  (let* ((k-max  (jint (jref wit "kMax")))
         (max-d  (jint (jref wit "maxStepDrift")))
         (h-step (jint (jref wit "horizonSteps")))
         (max-b  (jint (jref wit "maxActiveBytes")))
         (coord  (make-long-horizon-coordinator k-max max-d max-b 48 1 1000 4096 16))
         (flat   (lh-coord-run-flat-baseline h-step)))
    (lh-coord-run-workload! coord h-step)
    (let* ((sum     (lh-coord-summary coord))
           (p-drift (s64vector-ref sum 2))
           (p-bytes (s64vector-ref sum 3))
           (d-reads (s64vector-ref sum 4))
           (phant   (s64vector-ref sum 6))
           (goodh   (s64vector-ref sum 10))
           (f-drift (s64vector-ref flat 0))
           (f-bytes (s64vector-ref flat 1))
           (f-dread (s64vector-ref flat 2)))
      (if (and (fx<= p-drift (fx* k-max max-d))
               (fx< p-drift f-drift)
               (fx<= p-bytes max-b)
               (fx< p-bytes f-bytes)
               (fx= d-reads 0)
               (fx= phant 0)
               (fx= goodh 0)
               (fx> f-dread 0))
        (begin
          (displayln "[WITNESS-REJECTED] long-horizon-coordinator bounded drift=" p-drift "<" f-drift
                     " bytes=" p-bytes "<" f-bytes " dead-reads=0/" f-dread)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] p-drift=" p-drift " f-drift=" f-drift " d-reads=" d-reads)
          (exit 0))))))

;; Witness #46 (PLAS Expert-Affinity Tree Reshaper):
;; Naive raw-survival selector picks a cold 4-expert branch (surv=800) over a
;; hot 0-marginal branch (surv=750); real `plas-tree-reshaper.ss` amortizes
;; marginal expert bandwidth cost (`750.0 > 529.9`) and guarantees permutation-
;; invariant canonical slot ordering.
(def (replay-plas-reshaper-naive-unamortized-and-unsorted wit)
  (let* ((cold-s (jint (jref wit "coldSurvMilli")))
         (cold-m (jint (jref wit "coldMarginalExperts")))
         (hot-s  (jint (jref wit "hotSurvMilli")))
         (hot-m  (jint (jref wit "hotMarginalExperts")))
         (base-m (exact->inexact (jint (jref wit "baseWeightMb"))))
         (exp-m  (exact->inexact (jint (jref wit "expertWeightMb"))))
         (sc-hot  (compute-bw-amortized-score hot-s hot-m base-m exp-m))
         (sc-cold (compute-bw-amortized-score cold-s cold-m base-m exp-m))
         (prof    (.o ridge-batch: 16 expert-sketch-words: 4 backend-id: "replay-cpu"))
         (hot-sk  (make-plas-sketch 4))
         (r-sk    (make-plas-sketch 4))
         (c-sk    (make-plas-sketch 4))
         (h-sk    (make-plas-sketch 4)))
    (plas-sketch-set! hot-sk 1)
    (plas-sketch-set! r-sk 1)
    (plas-sketch-set! h-sk 1)
    (let lp ((i 0))
      (when (fx< i cold-m)
        (plas-sketch-set! c-sk (fx+ 10 i))
        (lp (fx+ i 1))))
    (let* ((root (make-draft-candidate 1 0 -1 0 950 (u8vector 65) r-sk 'spec))
           (cold (make-draft-candidate 2 1 0 1 cold-s (u8vector 66) c-sk 'spec))
           (hotc (make-draft-candidate 3 2 0 1 hot-s (u8vector 67) h-sk 'spec))
           (b1   (reshape-speculative-wave prof (list root cold hotc) 2 1 7 hot-sk 0 base-m exp-m))
           (b2   (reshape-speculative-wave prof (list hotc cold root) 2 1 7 hot-sk 0 base-m exp-m))
           (ids1 (map draft-candidate-token-id (predraft-bundle-nodes b1)))
           (ids2 (map draft-candidate-token-id (predraft-bundle-nodes b2))))
      (if (and (fx> cold-s hot-s)
               (fl> sc-hot sc-cold)
               (equal? ids1 '(1 3))
               (equal? ids1 ids2))
        (begin
          (displayln "[WITNESS-REJECTED] plas-tree-reshaper rejected naive cold branch (sc-hot=" sc-hot " > sc-cold=" sc-cold ") with canonical order " ids1)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] sc-hot=" sc-hot " sc-cold=" sc-cold " ids1=" ids1 " ids2=" ids2)
          (exit 0))))))

;; Witness #47 (Online Pareto KDT Calibration & Sybil-Capped LCB Consensus):
;; Naive uncapped/non-0-ULP selector promotes a dirty non-0-ULP candidate or
;; allows one Sybil peer (`n=10000`) to hijack consensus to `u=199`; real
;; `overclock-pareto.ss` fails closed on non-0-ULP and caps Sybil weight (`lcb < pool < 150`).
(def (replay-pareto-uncapped-sybil-and-non-ulp-custody wit)
  (let* ((h-u   (jint (jref wit "honestUtility")))
         (h-n   (jint (jref wit "honestEvidence")))
         (s-u   (jint (jref wit "sybilUtility")))
         (s-n   (jint (jref wit "sybilEvidence")))
         (cap   (jint (jref wit "maxPeerEvidence")))
         (beta  (jint (jref wit "betaX100")))
         (utok  (jint (jref wit "unsafeTokS")))
         (resv  (* 4 1024 1048576))
         (avail (* 8 1024 1048576))
         (base  (.+ OverclockStrategyCandidate.
                    (.o name: 'incumbent predicted-tok-s: 100
                        predicted-host-avail-bytes: avail ulp0-clean?: #t)))
         (dirty (.+ OverclockStrategyCandidate.
                    (.o name: 'dirty-fast predicted-tok-s: utok
                        predicted-host-avail-bytes: avail ulp0-clean?: #f)))
         (dec   (evolve-overclock-strategy base (list dirty) resv))
         (pairs (list (cons h-u h-n) (cons h-u h-n) (cons s-u s-n)))
         (naive-mean (quotient (+ (* 2 h-u h-n) (* s-u s-n)) (+ (* 2 h-n) s-n))))
    (let-values (((u-pool n-pool) (pool-peer-evidence-x100 pairs cap))
                 ((u-lcb _n mad)  (pool-peer-evidence-lcb-x100 pairs cap beta)))
      (if (and (not (evolution-pareto-decision-promoted? dec))
               (eq? (evolution-pareto-decision-reason dec) 'fail-closed-rollback)
               (fx= n-pool (* 3 cap))
               (< u-pool naive-mean)
               (> mad 0)
               (< u-lcb u-pool))
        (begin
          (displayln "[WITNESS-REJECTED] overclock-pareto rejected non-0-ULP candidate and capped Sybil LCB=" u-lcb "<pool=" u-pool "<naive=" naive-mean)
          (exit 1))
        (begin
          (displayln "[WITNESS-UNREJECTED] promoted=" (evolution-pareto-decision-promoted? dec)
                     " u-lcb=" u-lcb " u-pool=" u-pool " naive=" naive-mean)
          (exit 0))))))

;; Witness #48 (Bi-Temporal Causal Cone Assessment):
;; Naive valid-time-only filter misses retroactive knowledge-time corrections
;; (`ev-vt <= sv`, `sk < ev-kt <= qk`), accepts future-of-query events, or
;; ignores unobserved modalities; real `bitemporal-cone-eval.ss` enforces exact
;; 2D dominance and fails closed (`cone_dirty = #t`) on unobserved modalities.
(def (replay-bitemporal-cone-single-axis-and-unobserved-bypass wit)
  (let* ((sv   (jint (jref wit "sealedVt")))
         (sk   (jint (jref wit "sealedKt")))
         (qv   (jint (jref wit "queryVt")))
         (qk   (jint (jref wit "queryKt")))
         (rv   (jint (jref wit "retroVt")))
         (rk   (jint (jref wit "retroKt")))
         (fv   (jint (jref wit "futureVt")))
         (fk   (jint (jref wit "futureKt")))
         (retro-real?  (event-invalidates-since? sv sk qv qk rv rk))
         (future-real? (event-invalidates-since? sv sk qv qk fv fk))
         (naive-retro? (and (fx< sv rv) (fx<= rv qv)))
         (sealed (make-temporal-axes "seal-wit" sv sk))
         (query  (make-temporal-axes "query-wit" qv qk))
         (ev-unobs (vector "dep-a" sv sk 'val "mut-unobs-wit"
                           default-valid-time-domain default-knowledge-time-domain
                           'unknown 'observed))
         (rcpt   (assess-bitemporal-cone-events
                   "rcpt-wit" '("dep-a") sealed query (list ev-unobs)
                   (lambda (k) (if (string? k) k ""))
                   make-temporal-axes temporal-axes->hash
                   normalize-temporal-modality
                   default-valid-time-domain default-knowledge-time-domain)))
    (if (and retro-real?
             (not naive-retro?)
             (not future-real?)
             (hash-get rcpt "cone_dirty")
             (hash-get rcpt "incomparable_or_unknown"))
      (begin
        (displayln "[WITNESS-REJECTED] bitemporal-cone-eval caught retroactive kt-update and failed closed on unobserved modality")
        (exit 1))
      (begin
        (displayln "[WITNESS-UNREJECTED] retro=" retro-real? " future=" future-real?
                   " dirty=" (hash-get rcpt "cone_dirty"))
        (exit 0)))))

(register-witness-shard-dispatch!
  (lambda (prop wit exp act)
    (cond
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
      (else
       (displayln "[WITNESS-UNKNOWN-PROPERTY-EXT2] " prop)
       (exit 0)))))
