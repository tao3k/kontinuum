;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy
;;;
;;; Constitutional Law 18 — Pure Algebraic Policy & CLOS-MOP Engines for:
;;;   1. `O(|Delta|)` Append-Only `KONTGAR1` Delta-Chunk Sedimentation &
;;;      Multi-Chunk Selective Cold Hydration (`Theorems DC-1a..1c`),
;;;   2. Inter-Wave GPU Holographic MoE Expert Transfer (`Wave w -> Wave w+1`
;;;      `HolographicRouterTap.` -> `HolographicMoeCoRouter.` `Plane 0`
;;;      Migration, `Theorems IW-2a..2c`),
;;;   3. Endogenous Anti-Chatter Cross-Turn Experience Auto-Sedimentation
;;;      composing Law 10 `CausalExperienceAdmissionGate.` (`Theorems AE-3a..3b`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `DeltaChunkSedimentAndInterWaveHoloSafety.lean`
;;;     (Theorems `DC-1a..1c`, `IW-2a..2c`, `AE-3a..3b`, `[RED-NEG-DC-1..6]`,
;;;     `0 sorry`, `0 axiom`, `-DwarningAsError=true`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsDeltaChunkInterWaveHoloSpec.lean`
;;;     (`83/83` Lean, `85` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Strictly inside `Reasoning.temporal-causality`: ZERO `runtime/*` imports,
;;; ZERO Org syntax, ZERO raw I/O, ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        "epistemic-causal-admission-gate.ss"
        "epistemic-scale-free-closure-policy.ss")

(export
  +interwave-default-max-per-layer+
  +interwave-default-plane0-budget+
  (struct-out delta-chunk-commit-verdict)
  (struct-out multi-chunk-hydration-verdict)
  (struct-out inter-wave-hologram-transfer-plan)
  (struct-out endogenous-experience-partition)
  DeltaSedimentChainPolicy.
  InterWaveHologramTransferPolicy.
  EndogenousExperienceCommitPolicy.
  delta-chain-evaluate-commit             delta-chain-evaluate-commit$clos-generic
  delta-chain-evaluate-hydration          delta-chain-evaluate-hydration$clos-generic
  interwave-hologram-plan-transfer        interwave-hologram-plan-transfer$clos-generic
  endogenous-experience-filter-output     endogenous-experience-filter-output$clos-generic
  delta-chain-check-commit
  delta-chain-check-hydration
  interwave-rank-hologram-coords
  interwave-compute-hologram-transfer-plan
  endogenous-partition-turn-output)

(def +interwave-default-max-per-layer+ 8)
(def +interwave-default-plane0-budget+ 240)

;; ============================================================================
;; 1. `O(|Delta|)` Append-Only `KONTGAR1` Delta-Chunk Policy (`DC-1a..1c`)
;; ============================================================================

(defstruct delta-chunk-commit-verdict
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (base-total-vertices        : :fixnum)
   (base-total-bytes           : :fixnum)
   (delta-vertices             : :fixnum)
   (delta-bytes                : :fixnum)
   (historical-bytes-rewritten : :fixnum)
   (chain-depth-before         : :fixnum)
   (chain-depth-after          : :fixnum)
   (write-amplification-ratio  : :flonum))
  transparent: #t
  final: #t)

(def (delta-chain-check-commit
       (base-total-vertices : :fixnum)
       (base-total-bytes : :fixnum)
       (delta-vertices : :fixnum)
       (delta-bytes : :fixnum)
       (historical-bytes-rewritten : :fixnum)
       (parent-cid-matches? : :boolean)
       (base-cid-immutable? : :boolean)
       (all-delta-children-verified? : :boolean)
       (lstat-regular-only? : :boolean)
       (tenant-domain-matches? : :boolean)
       (chain-depth-before : :fixnum)
       (chain-depth-after : :fixnum))
  => delta-chunk-commit-verdict
  (let* ((full-b (fx+ base-total-bytes delta-bytes))
         (ratio  (if (fx> full-b 0)
                   (fl/ (exact->inexact (fx+ delta-bytes historical-bytes-rewritten))
                        (exact->inexact full-b))
                   0.0))
         (why
           (cond
             ((not (fx= historical-bytes-rewritten 0)) 'historical-base-chunk-rewritten)
             ((not parent-cid-matches?)                'broken-parent-cid-link)
             ((not base-cid-immutable?)                'base-cid-mutated)
             ((not all-delta-children-verified?)       'delta-child-sha256-failed)
             ((not lstat-regular-only?)                'symlink-or-non-regular-file)
             ((not tenant-domain-matches?)             'cross-tenant-domain-mismatch)
             ((not (fx= chain-depth-after (fx+ chain-depth-before 1)))
              'non-monotonic-chain-depth)
             ((fx<= delta-vertices 0)                  'empty-delta-chunk)
             (else                                     'delta-chunk-commit-admitted))))
    (make-delta-chunk-commit-verdict
      (eq? why 'delta-chunk-commit-admitted) why
      base-total-vertices base-total-bytes delta-vertices delta-bytes
      historical-bytes-rewritten chain-depth-before chain-depth-after ratio)))

(defstruct multi-chunk-hydration-verdict
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (base-vertices           : :fixnum)
   (delta-vertices          : :fixnum)
   (total-cold-bytes        : :fixnum)
   (cut-vertices-decoded    : :fixnum)
   (cut-cold-bytes-decoded  : :fixnum)
   (cold-skip-pct           : :flonum)
   (full-manifest-reads     : :fixnum)
   (base-defeated-by-delta  : :fixnum)
   (zombies-in-cut          : :fixnum)
   (summary-loss-bytes      : :fixnum)
   (drafter-seeded-nodes    : :fixnum))
  transparent: #t
  final: #t)

(def (delta-chain-check-hydration
       (base-vertices : :fixnum)
       (delta-vertices : :fixnum)
       (base-cold-bytes-total : :fixnum)
       (delta-cold-bytes-total : :fixnum)
       (full-manifest-reads : :fixnum)
       (chain-links-verified? : :boolean)
       (cut-vertices-decoded : :fixnum)
       (cut-cold-bytes-decoded : :fixnum)
       (base-defeated-by-delta : :fixnum)
       (zombies-in-cut : :fixnum)
       (summary-loss-bytes : :fixnum)
       (drafter-seeded-nodes : :fixnum))
  => multi-chunk-hydration-verdict
  (let* ((tot-v  (fx+ base-vertices delta-vertices))
         (tot-b  (fx+ base-cold-bytes-total delta-cold-bytes-total))
         (skip-p (if (fx> tot-b 0)
                   (fl* 100.0
                        (fl/ (exact->inexact (fxmax 0 (fx- tot-b cut-cold-bytes-decoded)))
                             (exact->inexact tot-b)))
                   0.0))
         (why
           (cond
             ((not (fx= full-manifest-reads 0)) 'full-manifest-read-forbidden)
             ((not chain-links-verified?)       'broken-delta-chain-link)
             ((not (fx= zombies-in-cut 0))      'cross-chunk-zombie-in-cut)
             ((not (fx= summary-loss-bytes 0))  'summary-loss-forbidden)
             ((fx> cut-vertices-decoded tot-v)  'cut-exceeds-total-vertices)
             ((fx> cut-cold-bytes-decoded tot-b) 'cut-exceeds-total-cold-bytes)
             ((fx< drafter-seeded-nodes cut-vertices-decoded)
              'drafter-under-seeded)
             (else                              'multi-chunk-selective-admitted))))
    (make-multi-chunk-hydration-verdict
      (eq? why 'multi-chunk-selective-admitted) why
      base-vertices delta-vertices tot-b cut-vertices-decoded cut-cold-bytes-decoded
      skip-p full-manifest-reads base-defeated-by-delta zombies-in-cut
      summary-loss-bytes drafter-seeded-nodes)))

(.def DeltaSedimentChainPolicy.
  feature-name:                'law18-delta-sediment-chain-policy
  zero-historical-rewrite?:    #t
  zero-full-manifest-reads?:   #t
  zero-cross-chunk-zombies?:   #t
  zero-summary-loss?:          #t)

(.defgeneric delta-chain-evaluate-commit
  (policy base-v base-b delta-v delta-b hist-rw parent-ok? base-imm? ch-ok? lstat-ok? ten-ok? d0 d1))

(.defmethod (delta-chain-evaluate-commit
              (policy (prototype DeltaSedimentChainPolicy.))
              base-v base-b delta-v delta-b hist-rw parent-ok? base-imm? ch-ok? lstat-ok? ten-ok? d0 d1)
  (without-observation
    (lambda ()
      (delta-chain-check-commit
        base-v base-b delta-v delta-b hist-rw parent-ok? base-imm? ch-ok? lstat-ok? ten-ok? d0 d1))))

(.defgeneric delta-chain-evaluate-hydration
  (policy base-v delta-v base-cb delta-cb f-reads chain-ok? cut-v cut-cb b-def zom s-loss seeded))

(.defmethod (delta-chain-evaluate-hydration
              (policy (prototype DeltaSedimentChainPolicy.))
              base-v delta-v base-cb delta-cb f-reads chain-ok? cut-v cut-cb b-def zom s-loss seeded)
  (without-observation
    (lambda ()
      (delta-chain-check-hydration
        base-v delta-v base-cb delta-cb f-reads chain-ok? cut-v cut-cb b-def zom s-loss seeded))))

;; ============================================================================
;; 2. Inter-Wave GPU Holographic MoE Expert Transfer (`IW-2a..2c`)
;; ============================================================================

(defstruct inter-wave-hologram-transfer-plan
  ((admitted?                : :boolean)
   (reason                   : :symbol)
   (wave-from                : :fixnum)
   (wave-to                  : :fixnum)
   (harvested-coord-count    : :fixnum)
   (promoted-coord-count     : :fixnum)
   (plane0-coord-budget      : :fixnum)
   (promoted-coords          : :list)   ;; sorted `(layer . expert)` pairs <= budget
   (spine-zero-ulp-protected? : :boolean)
   (cpu-tape-recompiles      : :fixnum)
   (effective-cert-rank      : :fixnum))
  transparent: #t
  final: #t)

;; Deterministic frequency-ranked per-layer Top-K selector over live GPU
;; `HolographicRouterTap.` coordinates `(layer . expert)` merged with verified
;; preloaded coordinates (`<= max-per-layer` per layer, `<= budget` total).
(def (interwave-rank-hologram-coords
       (harvested-coords : :list)
       (preloaded-coords : :list)
       max-per-layer: (max-per-layer : :fixnum := +interwave-default-max-per-layer+)
       plane0-budget: (budget : :fixnum := +interwave-default-plane0-budget+))
  => :list
  (let ((freq-ht (make-hash-table))
        (by-lay  (make-hash-table)))
    (for-each
      (lambda (p)
        (when (and (pair? p) (fixnum? (car p)) (fixnum? (cdr p))
                   (fx>= (car p) 0) (fx>= (cdr p) 0))
          (let ((cur (hash-ref freq-ht p 0)))
            (hash-put! freq-ht p (fx+ cur 1)))))
      harvested-coords)
    (for-each
      (lambda (p)
        (when (and (pair? p) (fixnum? (car p)) (fixnum? (cdr p))
                   (fx>= (car p) 0) (fx>= (cdr p) 0))
          ;; Preloaded verified tenant anchors receive +1 tie-break boost.
          (let ((cur (hash-ref freq-ht p 0)))
            (hash-put! freq-ht p (fx+ cur 1)))))
      preloaded-coords)
    (hash-for-each
      (lambda (p cnt)
        (let* ((lay (car p))
               (exp (cdr p))
               (cur (hash-ref by-lay lay '())))
          (hash-put! by-lay lay (cons (cons exp cnt) cur))))
      freq-ht)
    (let* ((layers (list-sort fx< (hash-keys by-lay)))
           (acc    '())
           (taken  0))
      (for-each
        (lambda (lay)
          (when (fx< taken budget)
            (let* ((ranked (list-sort
                             (lambda (a b)
                               (if (fx= (cdr a) (cdr b))
                                 (fx< (car a) (car b))
                                 (fx> (cdr a) (cdr b))))
                             (hash-ref by-lay lay '()))))
              (let lp ((xs ranked) (k 0))
                (when (and (pair? xs) (fx< k max-per-layer) (fx< taken budget))
                  (set! acc (cons (cons lay (caar xs)) acc))
                  (set! taken (fx+ taken 1))
                  (lp (cdr xs) (fx+ k 1)))))))
        layers)
      (reverse acc))))

(def (interwave-compute-hologram-transfer-plan
       (wave-from : :fixnum)
       (wave-to : :fixnum)
       (tenant-matches? : :boolean)
       (epoch-coherent? : :boolean)
       (causal-ancestor-count : :fixnum)
       (defeated-ancestors : :fixnum)
       (harvested-coords : :list)
       (preloaded-coords : :list)
       num-global-layers:   (num-global-layers : :fixnum := 0)
       effective-cert-rank: (eff-cert-rank : :fixnum := +entropy-cert-rank-argmax-invariant+)
       spine-zero-ulp?:     (spine-ok? : :boolean := #t)
       cpu-tape-recompiles: (tape-rec : :fixnum := 0)
       max-per-layer:       (max-per-layer : :fixnum := +interwave-default-max-per-layer+)
       plane0-budget:       (budget : :fixnum := +interwave-default-plane0-budget+))
  => inter-wave-hologram-transfer-plan
  (let* ((hcnt  (length harvested-coords))
         (mflr  (model-global-union-bound-floor-rank num-global-layers))
         (why
           (cond
             ((not (fx= wave-to (fx+ wave-from 1)))  'non-adjacent-causal-wave)
             ((not tenant-matches?)                  'cross-tenant-interwave-bleed)
             ((not epoch-coherent?)                  'epoch-incoherent)
             ((fx<= causal-ancestor-count 0)         'no-causal-ancestor-handoff)
             ((not (fx= defeated-ancestors 0))       'defeated-ancestor-in-handoff)
             ((not spine-ok?)                        'spine-zero-ulp-breached)
             ((not (fx= tape-rec 0))                 'cpu-tape-recompile-forbidden)
             ((fx< eff-cert-rank mflr)               'global-layer-floor-breached)
             ((fx<= budget 0)                        'zero-plane0-budget)
             (else                                   'interwave-hologram-transfer-admitted))))
    (if (not (eq? why 'interwave-hologram-transfer-admitted))
      (make-inter-wave-hologram-transfer-plan
        #f why wave-from wave-to hcnt 0 budget '() spine-ok? tape-rec eff-cert-rank)
      (let ((promoted (interwave-rank-hologram-coords
                        harvested-coords preloaded-coords
                        max-per-layer: max-per-layer
                        plane0-budget: budget)))
        (make-inter-wave-hologram-transfer-plan
          #t why wave-from wave-to hcnt (length promoted) budget promoted
          spine-ok? tape-rec eff-cert-rank)))))

(.def InterWaveHologramTransferPolicy.
  feature-name:                'law18-interwave-hologram-transfer-policy
  zero-cross-tenant-bleed?:    #t
  zero-ulp-spine-protected?:   #t
  zero-cpu-tape-recompiles?:   #t
  default-max-per-layer:       +interwave-default-max-per-layer+
  default-plane0-budget:       +interwave-default-plane0-budget+)

(.defgeneric interwave-hologram-plan-transfer
  (policy w-from w-to ten-ok? ep-ok? anc-n def-anc harvested preloaded n-glob eff-rk spine-ok? rec))

(.defmethod (interwave-hologram-plan-transfer
              (policy (prototype InterWaveHologramTransferPolicy.))
              w-from w-to ten-ok? ep-ok? anc-n def-anc harvested preloaded n-glob eff-rk spine-ok? rec)
  (without-observation
    (lambda ()
      (interwave-compute-hologram-transfer-plan
        w-from w-to ten-ok? ep-ok? anc-n def-anc harvested preloaded
        num-global-layers: n-glob
        effective-cert-rank: eff-rk
        spine-zero-ulp?: spine-ok?
        cpu-tape-recompiles: rec))))

;; ============================================================================
;; 3. Endogenous Anti-Chatter Cross-Turn Experience Partition (`AE-3a..3b`)
;; ============================================================================

(defstruct endogenous-experience-partition
  ((admitted?                : :boolean)
   (reason                   : :symbol)
   (candidate-count          : :fixnum)
   (admitted-segment-count   : :fixnum)
   (evicted-chatter-count    : :fixnum)
   (admitted-bytes           : :fixnum)
   (evicted-chatter-bytes    : :fixnum)
   (chatter-bytes-committed  : :fixnum)
   (defeated-facts-committed : :fixnum)
   (prompt-injected?         : :boolean)
   (admitted-verbatim-body   : :string)
   (admission-receipt        : causal-admission-receipt))
  transparent: #t
  final: #t)

;; Partition raw turn output through Law 10 `CausalExperienceAdmissionGate.`
;; so ONLY verified causal experience enters `$O(|\Delta|)$` `KONTGAR1` delta
;; sedimentation (`0` chatter committed, `0` summary loss, `0` built-in prompts!).
(def (endogenous-partition-turn-output
       (raw-output : :string)
       known-digests-ht:  (known-ht #f)
       turn-section-id:   (turn-id : :string := "sec-delta-experience")
       parent-section-id: (parent-id #f)
       supersedes-ids:    (supersedes-ids : :list := '())
       supports-ids:      (supports-ids : :list := '())
       gate:              (gate CausalExperienceAdmissionGate.))
  => endogenous-experience-partition
  (let* ((rec    (epistemic-admit-turn-output-verbatim
                   raw-output
                   known-digests-ht: known-ht
                   turn-section-id: turn-id
                   parent-section-id: parent-id
                   supersedes-ids: supersedes-ids
                   supports-ids: supports-ids
                   gate: gate))
         (tot    (causal-admission-receipt-total-segments rec))
         (adm-n  (length (causal-admission-receipt-admitted-segments rec)))
         (evc-n  (length (causal-admission-receipt-evicted-segments rec)))
         (adm-b  (causal-admission-receipt-admitted-bytes rec))
         (evc-b  (causal-admission-receipt-evicted-chatter-bytes rec))
         (body   (causal-admission-receipt-section-body rec))
         (has-a? (and (fx> adm-n 0) (fx> (string-length body) 0))))
    (make-endogenous-experience-partition
      has-a?
      (if has-a? 'endogenous-verbatim-experience-admitted 'all-chatter-evicted)
      tot adm-n evc-n adm-b evc-b 0 0 #f body rec)))

(.def EndogenousExperienceCommitPolicy.
  feature-name:           'law18-endogenous-experience-commit-policy
  zero-chatter-commit?:   #t
  zero-summary-loss?:     #t
  zero-prompt-injection?: #t
  admission-gate:         CausalExperienceAdmissionGate.)

(.defgeneric endogenous-experience-filter-output
  (policy raw-output known-ht turn-id parent-id supersedes-ids supports-ids))

(.defmethod (endogenous-experience-filter-output
              (policy (prototype EndogenousExperienceCommitPolicy.))
              raw-output known-ht turn-id parent-id supersedes-ids supports-ids)
  (without-observation
    (lambda ()
      (endogenous-partition-turn-output
        raw-output
        known-digests-ht: known-ht
        turn-section-id: turn-id
        parent-section-id: parent-id
        supersedes-ids: supersedes-ids
        supports-ids: supports-ids))))
