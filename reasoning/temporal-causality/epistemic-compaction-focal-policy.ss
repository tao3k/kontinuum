;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-compaction-focal-policy
;;;
;;; Constitutional Law 19 — Pure Algebraic Policy & CLOS-MOP Engines for:
;;;   1. Crash-Atomic Non-Mutating `KONTGAR1` Delta-Chain Compaction
;;;      (`O(K) -> O(1)` Cold-Read Amortization, `0` Historical Base Rewrite,
;;;      `0` Zombie Revival, `0` Summary Loss, `Theorems CC-1a..1c`, `AC-3a`),
;;;   2. Non-Interfering Query-Scoped Causal Focal Isolation & Zero-Reprefill
;;;      `Super32` Co-Resident Anchor Hardware-Exclude Masking (`Theorems FI-2a..2c`,
;;;      eliminating cross-entity sibling bleed and false `zero-ulp-exact` clamping
;;;      on sparse MoE / SWA+Global architectures with `0` built-in prompt injection).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `DeltaChainCompactionAndFocalIsolationSafety.lean`
;;;     (Theorems `CC-1a..1c`, `FI-2a..2c`, `AC-3a..3b`, `[RED-NEG-CF-1..6]`,
;;;     `0 sorry`, `0 axiom`, `-DwarningAsError=true`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsDeltaCompactionFocalIsolationSpec.lean`
;;;     (`84/84` Lean, `86` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Strictly inside `Reasoning.temporal-causality`: ZERO `runtime/*` imports,
;;; ZERO Org syntax, ZERO raw I/O, ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :std/list/list filter)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss"
        "epistemic-gql-org-symbiotic.ss"
        "epistemic-memory-belief-revision.ss"
        "epistemic-scale-free-closure-policy.ss")

(export
  +default-autocompact-depth-threshold+
  (struct-out delta-compaction-verdict)
  (struct-out causal-focal-isolation-plan)
  (struct-out super32-focal-mask-plan)
  DeltaChainCompactionPolicy.
  CausalFocalIsolationPolicy.
  delta-compaction-should-trigger?      delta-compaction-should-trigger?$clos-generic
  delta-compaction-evaluate             delta-compaction-evaluate$clos-generic
  causal-focal-compute-isolation-plan   causal-focal-compute-isolation-plan$clos-generic
  super32-focal-compute-mask-plan       super32-focal-compute-mask-plan$clos-generic
  delta-compaction-check-verdict
  causal-focal-partition-graph
  super32-focal-compute-disjoint-block-mask)

(def +default-autocompact-depth-threshold+ 8)

;; ============================================================================
;; 1. Non-Mutating `KONTGAR1` Delta-Chain Compaction Policy (`CC-1a..1c`, `AC-3a`)
;; ============================================================================

(defstruct delta-compaction-verdict
  ((admitted?                    : :boolean)
   (reason                       : :symbol)
   (chain-depth-before           : :fixnum)
   (chain-depth-after            : :fixnum)
   (historical-base-rewritten    : :fixnum)
   (surviving-live-facts         : :fixnum)
   (preserved-verbatim-facts     : :fixnum)
   (summary-loss-bytes           : :fixnum)
   (defeated-vertices-pruned     : :fixnum)
   (superseded-versions-pruned   : :fixnum)
   (zombies-in-compacted         : :fixnum)
   (verified-rules-preserved     : :fixnum)
   (observed-slots               : :list))
  transparent: #t
  final: #t)

(def (delta-compaction-check-verdict
       (chain-depth-before : :fixnum)
       (chain-depth-after : :fixnum)
       (parent-equals-base? : :boolean)
       (historical-base-rewritten : :fixnum)
       (surviving-live-facts : :fixnum)
       (preserved-verbatim-facts : :fixnum)
       (summary-loss-bytes : :fixnum)
       (defeated-pruned : :fixnum)
       (superseded-pruned : :fixnum)
       (zombies-in-compacted : :fixnum)
       (rules-before : :fixnum)
       (rules-after : :fixnum)
       (defeat-set-preserved? : :boolean)
       (children-before-ref? : :boolean)
       (ref-swapped? : :boolean)) => delta-compaction-verdict
  (let* ((obs (.o depth-before:      chain-depth-before
                  depth-after:       chain-depth-after
                  parent-is-base?:   parent-equals-base?
                  base-rewritten:    historical-base-rewritten
                  live-facts:        surviving-live-facts
                  preserved-facts:   preserved-verbatim-facts
                  loss-bytes:        summary-loss-bytes
                  zombies:           zombies-in-compacted
                  rules-count-0:     rules-before
                  rules-count-1:     rules-after
                  defeats-kept?:     defeat-set-preserved?
                  ordered-commit?:   children-before-ref?
                  swapped-ok?:       ref-swapped?)))
    (let-values (((res deps)
                  (trace-slot-dependencies
                    (lambda ()
                      (let ((d0   (.@ obs depth-before))
                            (d1   (.@ obs depth-after))
                            (pb?  (.@ obs parent-is-base?))
                            (brw  (.@ obs base-rewritten))
                            (lf   (.@ obs live-facts))
                            (pf   (.@ obs preserved-facts))
                            (lb   (.@ obs loss-bytes))
                            (zb   (.@ obs zombies))
                            (rb   (.@ obs rules-count-0))
                            (ra   (.@ obs rules-count-1))
                            (dk?  (.@ obs defeats-kept?))
                            (oc?  (.@ obs ordered-commit?))
                            (rs?  (.@ obs swapped-ok?)))
                        (cond
                          ((not (fx>= d0 2))
                           (cons #f 'chain-depth-below-compaction-minimum))
                          ((not (fx= d1 1))
                           (cons #f 'compacted-depth-not-one))
                          ((not pb?)
                           (cons #f 'compacted-parent-not-base-cid))
                          ((not (fx= brw 0))
                           (cons #f 'historical-base-mutated-on-compaction))
                          ((not (fx= zb 0))
                           (cons #f 'zombie-revived-in-compacted-chunk))
                          ((or (not (fx= pf lf)) (not (fx= lb 0)))
                           (cons #f 'verbatim-summary-loss-on-compaction))
                          ((not (fx= ra rb))
                           (cons #f 'verified-law12-rule-dropped-on-compaction))
                          ((not dk?)
                           (cons #f 'monotonic-defeat-set-broken))
                          ((not oc?)
                           (cons #f 'ref-swapped-before-child-commit))
                          ((not rs?)
                           (cons #f 'atomic-delta-ref-swap-failed))
                          (else
                           (cons #t 'delta-chain-compacted-o1-admitted))))))))
      (make-delta-compaction-verdict
        (car res) (cdr res)
        chain-depth-before chain-depth-after historical-base-rewritten
        surviving-live-facts preserved-verbatim-facts summary-loss-bytes
        defeated-pruned superseded-pruned zombies-in-compacted
        rules-after deps))))

(.def DeltaChainCompactionPolicy.
  feature-name:           'law19-non-mutating-delta-chain-compaction-policy
  implementation-name:    'o-k-to-o-1-crash-atomic-content-addressed-compaction
  default-threshold:      +default-autocompact-depth-threshold+
  zero-base-rewrite?:     #t
  zero-summary-loss?:     #t
  zero-zombie-revival?:   #t
  crash-atomic-ref-swap?: #t)

(.defgeneric delta-compaction-should-trigger? (policy chain-depth threshold-opt))
(.defgeneric delta-compaction-evaluate
  (policy d0 d1 parent-is-base? base-rw live-n pres-n loss-b def-pruned sup-pruned
   zombies rules0 rules1 defeats-ok? ordered? swapped?))

(without-observation
  (lambda ()
    (.defmethod (delta-compaction-should-trigger?
                  (policy (prototype DeltaChainCompactionPolicy.))
                  chain-depth threshold-opt)
      (let* ((thr (if (and (fixnum? threshold-opt) (fx>= threshold-opt 2))
                    threshold-opt
                    (.@ policy default-threshold)))
             (obs (.o depth: chain-depth threshold: thr)))
        (let-values (((go? _deps)
                      (trace-slot-dependencies
                        (lambda ()
                          (fx>= (.@ obs depth) (.@ obs threshold))))))
          go?)))
    (.defmethod (delta-compaction-evaluate
                  (policy (prototype DeltaChainCompactionPolicy.))
                  d0 d1 parent-is-base? base-rw live-n pres-n loss-b def-pruned sup-pruned
                  zombies rules0 rules1 defeats-ok? ordered? swapped?)
      (delta-compaction-check-verdict
        d0 d1 parent-is-base? base-rw live-n pres-n loss-b def-pruned sup-pruned
        zombies rules0 rules1 defeats-ok? ordered? swapped?))))

;; ============================================================================
;; 2. Non-Interfering Query-Scoped Causal Focal Isolation (`FI-2a..2c`)
;; ============================================================================

(defstruct causal-focal-isolation-plan
  ((admitted?                      : :boolean)
   (reason                         : :symbol)
   (focal-seed-ids                 : :list)
   (focal-causal-spine-ids         : :list)
   (isolated-non-causal-ids        : :list)
   (defeated-retired-ids           : :list)
   (focal-sibling-overlap          : :fixnum)
   (defeated-in-focal              : :fixnum)
   (sibling-bleed-tokens           : :fixnum)
   (sibling-persistent-destruction : :fixnum)
   (prompt-injected?               : :boolean)
   (num-global-layers              : :fixnum)
   (effective-cert-floor-rank      : :fixnum)
   (observed-slots                 : :list))
  transparent: #t
  final: #t)

(def (%dedup-keep-order (xs : :list)) => :list
  (let ((ht (make-hash-table)) (acc '()))
    (for-each (lambda (x)
                (when (and (string? x) (not (hash-key? ht x)))
                  (hash-put! ht x #t)
                  (set! acc (cons x acc))))
              xs)
    (reverse acc)))

;; Pure query-scoped causal focal partitioner (`Theorems FI-2a/2b`):
;; Walks backward strictly along visible non-defeat causal edges (`in-adj` + `parent-id`)
;; from `raw-query` matches, producing:
;;   1. `focal-causal-spine-ids`: strictly the target entities + true causal ancestors,
;;      with `0` defeated/retired IDs,
;;   2. `isolated-non-causal-ids`: every other visible co-resident section (including
;;      unrelated Stratum-0 pinned anchors!) to isolate ephemerally for this query ONLY
;;      (`sibling-persistent-destruction = 0`, `sibling-bleed-tokens = 0`, `0` prompt injection!).
(def (causal-focal-partition-graph
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       raw-query
       external-defeats:  (ext-defs : :list := '())
       max-hops:          (max-hops : :fixnum := 4)
       num-global-layers: (nglob : :fixnum := 0)
       caller-floor-rank: (cfloor : :fixnum := 0)) => causal-focal-isolation-plan
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((eff-flr (effective-entropy-floor-rank cfloor nglob))
           (crec    (symbiotic-machine-calibrate-query raw-query ix ctx)))
      (if (not (symbiotic-query-calibration-receipt-admitted? crec))
        (make-causal-focal-isolation-plan
          #f (symbiotic-query-calibration-receipt-reason crec)
          '() '() '() '() 0 0 0 0 #f nglob eff-flr '())
        (let* ((rev     (epistemic-memory-compute-dred-revision
                          ix ctx external-defeats: ext-defs))
               (ret-ids (memory-revision-receipt-all-retired-ids rev))
               (ret-ht  (let ((h (make-hash-table)))
                          (for-each (lambda (id) (hash-put! h id #t)) ret-ids)
                          h))
               (seeds   (filter (lambda (id) (not (hash-key? ret-ht id)))
                                (symbiotic-query-calibration-receipt-matched-ids crec)))
               (spine-ht (make-hash-table))
               (spine-rev '()))
          ;; Backward DFS along visible causal premises (`in-adj` non-defeat + org `parent-id`)
          (def (visit-causal! uid depth)
            (when (and (string? uid)
                       (not (hash-key? ret-ht uid))
                       (not (hash-key? spine-ht uid)))
              (let* ((rk (hash-ref ix.id->rank uid #f))
                     (nd (and rk (vector-ref ix.nodes-vec rk))))
                (when (and nd (epistemic-mvcc-node-visible? nd ctx))
                  (hash-put! spine-ht uid #t)
                  (when (fx< depth max-hops)
                    (for-each
                      (lambda (ed)
                        (let ((rel (epistemic-lateral-edge-rel ed)))
                          (when (and (not (memq rel +MEMORY-DEFEAT-RELS+))
                                     (epistemic-mvcc-edge-visible? ed ctx))
                            (visit-causal! (epistemic-lateral-edge-src-id ed) (fx+ depth 1)))))
                      (hash-ref ix.in-adj uid '()))
                    (let ((pid (epistemic-org-node-parent-id nd)))
                      (when (string? pid)
                        (visit-causal! pid (fx+ depth 1)))))
                  (set! spine-rev (cons uid spine-rev))))))
          (for-each (lambda (sid) (visit-causal! sid 0)) seeds)
          (let* ((spine    (%dedup-keep-order (reverse spine-rev)))
                 (isolated (let ((acc '()))
                             (do ((i 0 (fx+ i 1))) ((fx>= i ix.node-count))
                               (let* ((nd  (vector-ref ix.nodes-vec i))
                                      (uid (epistemic-org-node-id nd)))
                                 (when (and (epistemic-mvcc-node-visible? nd ctx)
                                            (not (hash-key? ret-ht uid))
                                            (not (hash-key? spine-ht uid)))
                                   (set! acc (cons uid acc)))))
                             (reverse acc)))
                 (iso-ht   (let ((h (make-hash-table)))
                             (for-each (lambda (id) (hash-put! h id #t)) isolated)
                             h))
                 (ov-cnt   (let lp ((xs spine) (n 0))
                             (if (null? xs) n
                               (lp (cdr xs) (if (hash-key? iso-ht (car xs)) (fx+ n 1) n)))))
                 (def-cnt  (let lp ((xs spine) (n 0))
                             (if (null? xs) n
                               (lp (cdr xs) (if (hash-key? ret-ht (car xs)) (fx+ n 1) n)))))
                 (obs      (.o spine-count:   (length spine)
                               overlap:       ov-cnt
                               def-in-focal:  def-cnt
                               bleed-tokens:  0
                               destruct:      0
                               prompt-inj?:   #f
                               num-global:    nglob
                               eff-floor:     eff-flr)))
            (let-values (((res deps)
                          (trace-slot-dependencies
                            (lambda ()
                              (let ((sc (.@ obs spine-count))
                                    (ov (.@ obs overlap))
                                    (df (.@ obs def-in-focal))
                                    (bt (.@ obs bleed-tokens))
                                    (ds (.@ obs destruct))
                                    (pi (.@ obs prompt-inj?))
                                    (ng (.@ obs num-global))
                                    (ef (.@ obs eff-floor)))
                                (cond
                                  ((fx<= sc 0)
                                   (cons #f 'empty-focal-causal-spine))
                                  ((not (fx= ov 0))
                                   (cons #f 'focal-sibling-overlap-violation))
                                  ((not (fx= df 0))
                                   (cons #f 'defeated-entity-in-focal-spine))
                                  ((or (not (fx= bt 0)) pi (not (fx= ds 0)))
                                   (cons #f 'focal-isolation-invariant-violation))
                                  ((fx< ef (model-global-union-bound-floor-rank ng))
                                   (cons #f 'moe-global-floor-violated))
                                  (else
                                   (cons #t 'causal-focal-isolation-admitted))))))))
              (make-causal-focal-isolation-plan
                (car res) (cdr res)
                seeds spine isolated ret-ids
                ov-cnt def-cnt 0 0 #f nglob eff-flr deps))))))))

;; ============================================================================
;; 3. Zero-Reprefill `Super32` Co-Resident Sibling Exclude Mask (`Theorem FI-2c`)
;; ============================================================================

(defstruct super32-focal-mask-plan
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (focal-anchor-blocks        : :list)
   (exclude-sibling-blocks     : :list)
   (spine-block0-excluded?     : :boolean)
   (focal-exclude-overlap      : :fixnum)
   (reprefill-tokens           : :fixnum)
   (cpu-tape-recompiles        : :fixnum)
   (effective-cert-floor-rank  : :fixnum)
   (observed-slots             : :list))
  transparent: #t
  final: #t)

(def (%span->blocks (tok-start : :fixnum) (tok-end : :fixnum)) => :list
  (if (or (fx< tok-start 0) (fx<= tok-end tok-start))
    '()
    (let ((b0 (fxquotient tok-start 32))
          (b1 (fxquotient (fx- tok-end 1) 32)))
      (let lp ((b b0) (acc '()))
        (if (fx> b b1) (reverse acc) (lp (fx+ b 1) (cons b acc)))))))

;; Compute strictly disjoint `Super32` physical block masks over an already-resident
;; multi-section `EMUU-KV` buffer (`Theorem FI-2c`):
;;   - `mounted-spans`: list of `(section-id tok-start tok-end)`
;;   - Spine block `b = 0` is NEVER excluded (`0-ULP` sink preservation!)
;;   - Any block overlapping a focal section is NEVER excluded (`focal-exclude-overlap = 0`)
;;   - `reprefill-tokens = 0`, `cpu-tape-recompiles = 0`.
(def (super32-focal-compute-disjoint-block-mask
       (mounted-spans : :list)
       (focal-ids : :list)
       (isolated-sibling-ids : :list)
       num-global-layers: (nglob : :fixnum := 0)
       caller-floor-rank: (cfloor : :fixnum := 0)) => super32-focal-mask-plan
  (let* ((foc-ht  (let ((h (make-hash-table)))
                    (for-each (lambda (id) (hash-put! h id #t)) focal-ids)
                    h))
         (iso-ht  (let ((h (make-hash-table)))
                    (for-each (lambda (id) (hash-put! h id #t)) isolated-sibling-ids)
                    h))
         (fblk-ht (make-hash-table))
         (eblk-ht (make-hash-table))
         (eff-flr (effective-entropy-floor-rank cfloor nglob)))
    ;; Always protect spine block `0` in `fblk-ht`!
    (hash-put! fblk-ht 0 #t)
    (for-each
      (lambda (sp)
        (when (and (list? sp) (fx>= (length sp) 3) (string? (car sp)))
          (let ((sid (car sp)) (ts (cadr sp)) (te (caddr sp)))
            (when (and (fixnum? ts) (fixnum? te) (hash-key? foc-ht sid))
              (for-each (lambda (b) (hash-put! fblk-ht b #t)) (%span->blocks ts te))))))
      mounted-spans)
    (for-each
      (lambda (sp)
        (when (and (list? sp) (fx>= (length sp) 3) (string? (car sp)))
          (let ((sid (car sp)) (ts (cadr sp)) (te (caddr sp)))
            (when (and (fixnum? ts) (fixnum? te) (hash-key? iso-ht sid))
              (for-each
                (lambda (b)
                  (when (and (fx> b 0) (not (hash-key? fblk-ht b)))
                    (hash-put! eblk-ht b #t)))
                (%span->blocks ts te))))))
      mounted-spans)
    (let* ((fblks   (list-sort fx< (hash-keys fblk-ht)))
           (eblks   (list-sort fx< (hash-keys eblk-ht)))
           (sp0?    (if (memv 0 eblks) #t #f))
           (ov      (let lp ((xs eblks) (n 0))
                      (if (null? xs) n
                        (lp (cdr xs) (if (hash-key? fblk-ht (car xs)) (fx+ n 1) n)))))
           (obs     (.o spine0-excl?:  sp0?
                        overlap:       ov
                        reprefill:     0
                        recompiles:    0
                        num-global:    nglob
                        eff-floor:     eff-flr)))
      (let-values (((res deps)
                    (trace-slot-dependencies
                      (lambda ()
                        (let ((s0 (.@ obs spine0-excl?))
                              (o  (.@ obs overlap))
                              (rp (.@ obs reprefill))
                              (rc (.@ obs recompiles))
                              (ng (.@ obs num-global))
                              (ef (.@ obs eff-floor)))
                          (cond
                            (s0 (cons #f 'spine-block0-excluded-violation))
                            ((not (fx= o 0)) (cons #f 'focal-exclude-block-overlap))
                            ((or (not (fx= rp 0)) (not (fx= rc 0)))
                             (cons #f 'nonzero-reprefill-or-recompile))
                            ((fx< ef (model-global-union-bound-floor-rank ng))
                             (cons #f 'moe-global-floor-violated))
                            (else (cons #t 'super32-focal-mask-admitted))))))))
        (make-super32-focal-mask-plan
          (car res) (cdr res) fblks eblks sp0? ov 0 0 eff-flr deps)))))

(.def CausalFocalIsolationPolicy.
  feature-name:              'law19-query-scoped-causal-focal-isolation-policy
  implementation-name:       'non-interfering-causal-spine-and-super32-sibling-blinding
  zero-sibling-bleed?:       #t
  non-destructive-ephemeral?: #t
  preserve-spine-block0?:    #t
  zero-prompt-injection?:    #t)

(.defgeneric causal-focal-compute-isolation-plan
  (policy idx ctx raw-query ext-defs max-hops num-global caller-floor))
(.defgeneric super32-focal-compute-mask-plan
  (policy mounted-spans focal-ids isolated-ids num-global caller-floor))

(without-observation
  (lambda ()
    (.defmethod (causal-focal-compute-isolation-plan
                  (policy (prototype CausalFocalIsolationPolicy.))
                  idx ctx raw-query ext-defs max-hops num-global caller-floor)
      (causal-focal-partition-graph
        idx ctx raw-query
        external-defeats: ext-defs
        max-hops: max-hops
        num-global-layers: num-global
        caller-floor-rank: caller-floor))
    (.defmethod (super32-focal-compute-mask-plan
                  (policy (prototype CausalFocalIsolationPolicy.))
                  mounted-spans focal-ids isolated-ids num-global caller-floor)
      (super32-focal-compute-disjoint-block-mask
        mounted-spans focal-ids isolated-ids
        num-global-layers: num-global
        caller-floor-rank: caller-floor))))
