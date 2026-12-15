;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Second modular extension included by `t/conformance/algorithmic-witness-replay.ss`
;;; (Witnesses #34+: Law 18 delta-chunk/inter-wave hologram, Axiom III+ conformal
;;; risk semiring, and ADR-0246 Shannon entropy tree governor).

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
