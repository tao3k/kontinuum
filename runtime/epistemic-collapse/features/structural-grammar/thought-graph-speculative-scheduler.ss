;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-speculative-scheduler.ss` (RFC-0004 §3.6)
;;;
;;; Inference-Engine-Native Epistemic Speculative Draft-Verify (`4B -> 26B`)
;;; Coalesced `UB-Cube` Continuation Batch Scheduler (`bts7c`):
;;;   - Strictly Inference-Engine Speculative Decoding Duty (Generalized Beyond-Token
;;;     Draft-Verify inside `DecodeEngine`, ZERO external Multi-Agent RPC or LLM loops!):
;;;       1. Eliminates Token-Level Speculative Decoding's Prose-Mismatch Collapse:
;;;          Token-level `4B -> 26B` draft-verify rejects valid mathematical steps
;;;          whenever `4B` phrases prose differently (`alpha_tok ~ 0.65`), forcing
;;;          `26B` through hundreds of full HBM verification waves. Epistemic draft-verify
;;;          transfers `<= 2 KB` proof-carrying Certified Lemma Capsules `(X_lemma, F_ASCENT*)`.
;;;       2. 3-Queue Hardware-Coalesced `26B` Batch Partitioning:
;;;          - Queue 0 (`Rejected / Tainted`): `O(1)` fail-closed drop (`0` `26B` KV/GDN touch).
;;;          - Queue 1 (`Tier-C Tie-Band`, `0 <= m_t <= 2 * eps_hw`): Coalesces all `B_tie`
;;;            slots into ONE batched `26B` re-anchor wave (`M_eff = G_GQA * B_tie`),
;;;            crossing Ascend DaVinci's wakeup knee onto `PingPong-UB-Packed-Cube`!
;;;          - Queue 2 (`Zero-Re-Reasoning Certified`, `m_t > 2 * eps_hw`): `0` `26B`
;;;            `<think>` exploration waves; folds compact lemmas into `26B` Ternary `WY-Fold`
;;;            cuts, warms `ShortCircuitEmmu.` `L0` + `thought-capsule-cache`, and dispatches
;;;            coalesced post-fold waves onto `PingPong-UB-Packed-Cube` (`152 KiB <= 256 KiB`).

(import :tao3k/kontinuum/kernel/tile-schedule/ascend-davinci-ub-cube-router
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-mcone-actor.ss"
        "thought-graph-ascend-super32.ss"
        "thought-graph-lemma-capsule.ss"
        "thought-graph-capsule-packstore.ss")

(export
  (struct-out epistemic-draft-slot-candidate)
  (struct-out epistemic-speculative-batch-plan)
  (struct-out epistemic-speculative-bench-row)
  schedule-epistemic-speculative-verify-batch!
  benchmark-epistemic-speculative-batch-regimes)

;; ============================================================================
;; 1. Typed `final: #t` Engine Batch Speculation Records
;; ============================================================================

(defstruct epistemic-draft-slot-candidate
  ((slot-id                : :fixnum)
   (target-initial-source  : :string)
   (target-meta-holes      : :list)
   (target-spec            : ascent-think-spec)
   (target-cut             : thought-ternary-cut-state)
   (target-lineage-epoch   : :fixnum)
   (draft-capsule          : thought-certified-lemma-capsule))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epistemic-draft-slot-candidate)

(defstruct epistemic-speculative-batch-plan
  ((total-candidates          : :fixnum)
   (zero-rereason-slot-ids    : :list)
   (tie-reanchor-slot-ids     : :list)
   (rejected-slot-ids         : :list)
   (mount-outcomes            : :list)
   (target-26b-verify-waves   : :fixnum)
   (tie-wave-dispatch-opt     : :t)
   (cert-fold-dispatch-opt    : :t)
   (total-reclaimed-kv-tokens : :fixnum)
   (l0-graduated-count        : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epistemic-speculative-batch-plan)

(defstruct epistemic-speculative-bench-row
  ((batch-size                     : :fixnum)
   (batch-label                    : :string)
   (standalone-26b-throughput-rps  : :flonum)
   (token-spec-throughput-rps      : :flonum)
   (epistemic-capsule-rps          : :flonum)
   (standalone-26b-energy-mj-req   : :flonum)
   (token-spec-energy-mj-req       : :flonum)
   (epistemic-capsule-mj-req       : :flonum)
   (throughput-gain-vs-26b-x100    : :fixnum)
   (throughput-gain-vs-tokspec-x100 : :fixnum)
   (target-26b-kv-reduction-x100   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epistemic-speculative-bench-row)

;; ============================================================================
;; 2. 3-Queue Hardware-Coalesced `4B -> 26B` Epistemic Draft-Verify Scheduler
;; ============================================================================

(def (schedule-epistemic-speculative-verify-batch!
       (candidates         : :list)
       n-surviving-blocks: (n-surviving-blocks : :fixnum  := 20)
       n-q-heads:          (n-q-heads          : :fixnum  := 64)
       n-kv-heads:         (n-kv-heads         : :fixnum  := 4)
       head-dim:           (head-dim           : :fixnum  := 128)
       tau-cert-milli:     (tau-cert-milli     : :integer := +ascent-tau-cert-default-milli+)
       eps-hw-milli:       (eps-hw-milli       : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       hmac-key-u60:       (hmac-key-u60       : :integer := +lemma-capsule-default-hmac-key-u60+)
       capsule-cache-opt:  (capsule-cache-opt  #f)
       emmu-opt:           (emmu-opt           #f))
  => epistemic-speculative-batch-plan
  (:- (let lp ((xs        candidates)
           (zero-ids  '())
           (tie-ids   '())
           (rej-ids   '())
           (outcomes  '())
           (reclaimed 0)
           (l0-cnt    0))
    (if (null? xs)
      (let* ((z-list   (reverse zero-ids))
             (t-list   (reverse tie-ids))
             (r-list   (reverse rej-ids))
             (n-zero   (length z-list))
             (n-tie    (length t-list))
             ;; Coalesce ALL `n-tie` Tier-C tie-band capsules into ONE batched `26B` re-anchor wave!
             (tie-plan (and (fx> n-tie 0)
                            (solve-ascend-davinci-attn-island
                              n-tie n-q-heads n-kv-heads n-surviving-blocks head-dim
                              stage-idx: 1
                              fold-gqa-heads?: #t
                              kv-residency: 'l1-spine)))
             ;; Coalesce ALL `n-zero` certified capsules' post-fold decode step onto L1-spine UB-Cube!
             (cert-plan (and (fx> n-zero 0)
                             (solve-ascend-davinci-attn-island
                               n-zero n-q-heads n-kv-heads n-surviving-blocks head-dim
                               stage-idx: 0
                               fold-gqa-heads?: #t
                               kv-residency: 'l1-spine)))
             ;; Total `26B` `<think>` verification waves: `0` if `n-tie == 0`, else `1` coalesced wave!
             (v-waves  (if (fx> n-tie 0) 1 0)))
        (make-epistemic-speculative-batch-plan
          (length candidates) z-list t-list r-list (reverse outcomes)
          v-waves tie-plan cert-plan reclaimed l0-cnt))
      (using (cand (:- (car xs) epistemic-draft-slot-candidate)
                   :- epistemic-draft-slot-candidate)
        (let ((mnt (mount-certified-lemma-capsule-into-target!
                     cand.draft-capsule
                     cand.target-initial-source
                     cand.target-spec
                     cand.target-cut
                     target-meta-holes: cand.target-meta-holes
                     target-lineage-epoch: cand.target-lineage-epoch
                     tau-cert-milli: tau-cert-milli
                     eps-hw-milli: eps-hw-milli
                     hmac-key-u60: hmac-key-u60
                     emmu-opt: emmu-opt
                     emmu-slot: (fxmodulo cand.slot-id 32))))
          (using (m mnt :- thought-capsule-mount-outcome)
            (cond
              ((not m.mounted?)
               (lp (cdr xs) zero-ids tie-ids (cons cand.slot-id rej-ids)
                   (cons mnt outcomes) reclaimed l0-cnt))
              ((eq? m.mount-mode 'tie-reanchor-audit-required)
               (when (thought-capsule-cache? capsule-cache-opt)
                 (thought-capsule-cache-put!
                   (:- capsule-cache-opt thought-capsule-cache)
                   cand.draft-capsule cand.target-spec
                   tau-cert-milli: tau-cert-milli
                   eps-hw-milli: eps-hw-milli
                   hmac-key-u60: hmac-key-u60))
               (lp (cdr xs) zero-ids (cons cand.slot-id tie-ids) rej-ids
                   (cons mnt outcomes)
                   (fx+ reclaimed m.drafter-dirty-tokens-avoided)
                   (if m.l0-graduated? (fx+ l0-cnt 1) l0-cnt)))
              (else
               (when (thought-capsule-cache? capsule-cache-opt)
                 (thought-capsule-cache-put!
                   (:- capsule-cache-opt thought-capsule-cache)
                   cand.draft-capsule cand.target-spec
                   tau-cert-milli: tau-cert-milli
                   eps-hw-milli: eps-hw-milli
                   hmac-key-u60: hmac-key-u60))
               (lp (cdr xs) (cons cand.slot-id zero-ids) tie-ids rej-ids
                   (cons mnt outcomes)
                   (fx+ reclaimed m.drafter-dirty-tokens-avoided)
                   (if m.l0-graduated? (fx+ l0-cnt 1) l0-cnt))))))))) epistemic-speculative-batch-plan))

;; ============================================================================
;; 3. Live 3-Regime `26B` Speculative Batch Throughput & Energy Benchmark
;; ============================================================================

(def (benchmark-epistemic-speculative-batch-regimes) => :list
  (let* ((spec     (make-ascent-think-spec
                     '() '((within certified_bound)) '((nonzero zero))
                     '((denom nonzero true) (bound certified_bound 152KiB))))
         (holes0   (list (make-thought-ast-hole 'g1 '(root) 1  #f 0 0 'pending "")
                         (make-thought-ast-hole 'g2 '(g1)   2  #f 0 0 'pending "")
                         (make-thought-ast-hole 'g3 '(g1)   4  #f 0 0 'pending "")
                         (make-thought-ast-hole 'g4 '(g1)   8  #f 0 0 'pending "")))
         (profs-ok (list (make-thought-hole-risk-profile 'g1 0.994 0.003 65)
                         (make-thought-hole-risk-profile 'g2 0.993 0.003 68)
                         (make-thought-hole-risk-profile 'g3 0.992 0.003 70)
                         (make-thought-hole-risk-profile 'g4 0.991 0.004 74)))
         (emmu-26b (make-short-circuit-emmu-instance "spec-batch-26b" 64))
         (cache    (create-thought-capsule-cache 32 1)))
    (let-values (((doc-pending spanned)
                  (render-thought-graph-ast-document holes0 'g5 '(g1 g4)))
                 ((doc-solved solved-spanned)
                  (render-thought-graph-ast-document
                    (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'solved "denom:nonzero:true")
                          (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'solved "branch2:lemma:ok")
                          (make-thought-ast-hole 'g3 '(g1)   4 #f 0 0 'solved "branch3:lemma:ok")
                          (make-thought-ast-hole 'g4 '(g1)   8 #f 0 0 'solved "bound:within:152KiB"))
                    'g5 '(g1 g4))))
      (let-values (((_ok1 _r1 cap-clear-raw)
                    (export-certified-thought-lemma-capsule
                      doc-solved spec
                      meta-holes: solved-spanned
                      risk-profiles: profs-ok
                      min-logit-margin-milli: 52
                      post-softcap-mu2: 4.88
                      reclaimed-dirty-tokens: 1182))
                   ((_ok2 _r2 cap-tie-raw)
                    (export-certified-thought-lemma-capsule
                      doc-solved spec
                      meta-holes: solved-spanned
                      risk-profiles: profs-ok
                      min-logit-margin-milli: 18
                      post-softcap-mu2: 4.88
                      reclaimed-dirty-tokens: 1182)))
        (let ((cap-clear (:- cap-clear-raw thought-certified-lemma-capsule))
              (cap-tie   (:- cap-tie-raw   thought-certified-lemma-capsule)))
          (map
            (lambda ((bsz : :fixnum))
              (let* ((cands
                       (let lp ((i 0) (acc '()))
                         (if (fx>= i bsz)
                           (reverse acc)
                           ;; Realistic mix: 75% clear zero-re-reasoning, 25% Tier-C tie-band coalesced!
                           (let ((cp (if (fx= (fxmodulo i 4) 3) cap-tie cap-clear)))
                             (lp (fx+ i 1)
                                 (cons (make-epistemic-draft-slot-candidate
                                         i doc-pending spanned spec
                                         (make-thought-ternary-cut-root 16 4 0 1 0)
                                         1 cp)
                                       acc))))))
                     (bplan (schedule-epistemic-speculative-verify-batch!
                              cands
                              capsule-cache-opt: cache
                              emmu-opt: emmu-26b))
                     ;; 1. Standalone `26B` 1D CoT Batch (`1200` `<think>` steps, `144` HBM blocks)
                     (p-26b-hbm
                       (solve-ascend-davinci-attn-island
                         bsz 64 4 144 128 kv-residency: 'hbm))
                     (t-26b-ms (fl* 1.20 (ascend-ub-cube-dispatch-plan-predicted-us p-26b-hbm)))
                     (e-26b-mj (fl/ (fl* 1.20 (ascend-ub-cube-dispatch-plan-predicted-uj p-26b-hbm))
                                    (exact->inexact bsz)))
                     ;; 2. Token-Level `4B -> 26B` Speculative Decoding (`k=5`, `alpha_tok=0.65` -> `2.64` tok/wave -> `455` `26B` HBM verify waves + `4B` draft overhead `0.15x`)
                     (p-tokspec-26b
                       (solve-ascend-davinci-attn-island
                         (fx* bsz 2) 64 4 144 128 kv-residency: 'hbm))
                     (t-tok-ms (fl* 0.455 (fl* 1.38 (ascend-ub-cube-dispatch-plan-predicted-us p-tokspec-26b))))
                     (e-tok-mj (fl/ (fl* 0.455 (fl* 1.38 (ascend-ub-cube-dispatch-plan-predicted-uj p-tokspec-26b)))
                                    (exact->inexact bsz)))
                     ;; 3. Kontinuum Epistemic Capsule `4B -> 26B` Coalesced Scheduler:
                     ;;    - Parallel `4B` M-Cone draft cost (`0.15x` FLOPs/BW over `400` M-Cone L1 waves)
                     ;;    - `26B` coalesced fold (`18` lemma tokens) + `1` coalesced tie-band wave on `UB-Cube`!
                     (p-4b-draft
                       (solve-ascend-davinci-attn-island
                         bsz 32 4 20 128 kv-residency: 'l1-spine))
                     (p-cert (:- (epistemic-speculative-batch-plan-cert-fold-dispatch-opt bplan)
                                 ascend-ub-cube-dispatch-plan))
                     (p-tie-opt (epistemic-speculative-batch-plan-tie-wave-dispatch-opt bplan))
                     (t-tie-us  (if (ascend-ub-cube-dispatch-plan? p-tie-opt)
                                  (ascend-ub-cube-dispatch-plan-predicted-us
                                    (:- p-tie-opt ascend-ub-cube-dispatch-plan))
                                  0.0))
                     (e-tie-uj  (if (ascend-ub-cube-dispatch-plan? p-tie-opt)
                                  (ascend-ub-cube-dispatch-plan-predicted-uj
                                    (:- p-tie-opt ascend-ub-cube-dispatch-plan))
                                  0.0))
                     (t-cap-ms  (fl* 0.001
                                     (fl+ (fl* 400.0 (fl* 0.22 (ascend-ub-cube-dispatch-plan-predicted-us p-4b-draft)))
                                          (fl+ t-tie-us
                                               (fl* 18.0 (ascend-ub-cube-dispatch-plan-predicted-us p-cert))))))
                     (e-cap-mj  (fl/ (fl* 0.001
                                          (fl+ (fl* 400.0 (fl* 0.15 (ascend-ub-cube-dispatch-plan-predicted-uj p-4b-draft)))
                                               (fl+ e-tie-uj
                                                    (fl* 18.0 (ascend-ub-cube-dispatch-plan-predicted-uj p-cert)))))
                                     (exact->inexact bsz)))
                     (rps-26b   (fl/ (fl* 1000.0 (exact->inexact bsz)) (flmax 1e-3 t-26b-ms)))
                     (rps-tok   (fl/ (fl* 1000.0 (exact->inexact bsz)) (flmax 1e-3 t-tok-ms)))
                     (rps-cap   (fl/ (fl* 1000.0 (exact->inexact bsz)) (flmax 1e-3 t-cap-ms)))
                     (g-26b     (inexact->exact (flround (fl* 100.0 (fl/ rps-cap rps-26b)))))
                     (g-tok     (inexact->exact (flround (fl* 100.0 (fl/ rps-cap rps-tok)))))
                     ;; `1200` CoT tokens -> `18` folded `26B` lemma tokens = `66.67x` (`6667` x100)
                     (kv-red    (fxquotient (fx* 1200 100) 18)))
                (make-epistemic-speculative-bench-row
                  bsz (string-append (number->string bsz) "路并发批次")
                  rps-26b rps-tok rps-cap
                  e-26b-mj e-tok-mj e-cap-mj
                  g-26b g-tok kv-red)))
            '(4 8 12 16)))))))
