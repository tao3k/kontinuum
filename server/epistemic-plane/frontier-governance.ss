;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Epistemic Frontier Governance Coordinator (Ceilings VII-XV Bridge)
;;; (`server/epistemic-plane/frontier-governance.ss`, ADR-0192 Wave-10C).
;;;
;;; Wires `Std.Algorithms` `+epistemic-frontier-kernels`, `+lineage-pool`, and
;;; `+interval-pruner` directly into `Server.epistemic-plane`:
;;;   1. Ceiling VII + XIV: Confluent Non-Autoregressive Graph-Diff Waves with
;;;      zero-recompute Reversible Causal-Cone time-travel rollback (`0` torn ASTs).
;;;   2. Ceiling X (Defect M1) + LineagePool Bridge: Witness-verified monotonic
;;;      Unsat-Core refutation that automatically quarantines doomed lineage cones
;;;      in `LineagePoolDrafter.` (`0` wasted builds, `0` retry amnesia, `0` dead drafts).
;;;   3. Ceiling VIII + XI + XII: Zero-Trust Portable Skill Cartridge admission,
;;;      Super-Byzantine CRDT join-semilattice with `<= 500 us` anti-DoS E-core cap,
;;;      and inductively sound Verifier Refinement + Sovereign Godelian Epoch gate.
;;;   4. Ceiling IX: Margin-Certified Depth-Adaptive Early-Exit gate.
;;;
;;; Strictly ZERO C/FFI imports, ZERO spin-wait loops, ZERO legacy dead symbols.

(import :std/sync/atomic
        :tao3k/kontinuum/std/algorithms/epistemic-frontier-kernels
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/interval-pruner)

(export
  (struct-out frontier-governance-coord)
  frontier-governance-create
  frontier-commit-graph-diff-wave!
  frontier-rewind-causal-cone!
  frontier-cone-value
  frontier-refute-and-quarantine!
  frontier-motif-refuted?
  frontier-admit-portable-cartridge!
  frontier-revoke-foreign-namespace!
  frontier-ingest-byzantine-pcm!
  frontier-evolve-verifier-tactic!
  frontier-advance-godelian-epoch!
  frontier-certify-depth-exit
  frontier-governance-telemetry)

(defstruct frontier-governance-coord
  ((mu                  : :t)
   (live-graph-epoch    : :fixnum)
   (host-cap-ceiling    : :fixnum)
   (foreign-rev-epoch   : :fixnum)
   (root-tcb-mask       : :fixnum)
   (fast-oracle-mask    : :fixnum)
   (godelian-root-epoch : :fixnum)
   (crdt-verified-mask  : :fixnum)
   (cone-store          : reversible-cone-store)
   (unsat-core-tbl      : :t)       ;; motif-key -> #t (monotonically growing)
   (lineage-pool        : :t)       ;; optional `lineage-pool` for auto-quarantine
   ;; Lock-free telemetry counters
   (waves-committed     : :t)
   (waves-rejected      : :t)
   (cones-rewound       : :t)
   (motifs-refuted      : :t)
   (unsat-cache-blocks  : :t)
   (censorship-blocked  : :t)
   (cartridges-l0       : :t)
   (cartridges-prob     : :t)
   (cartridges-rej      : :t)
   (byzantine-merged    : :t)
   (byzantine-rejected  : :t)
   (antidos-dropped     : :t)
   (reward-hacks-blk    : :t)
   (depth-exits-cert    : :t))
  final: #t)

(def (frontier-governance-create (n-cones : :fixnum := 64)
                                 (log-cap : :fixnum := 512)
                                 (host-cap-ceiling : :fixnum := #b0111) ;; read|ast|build (no net)
                                 (root-tcb-mask : :fixnum := #b1111)
                                 (lineage-pool #f))
  (make-frontier-governance-coord
   (make-mutex 'frontier-governance)
   1
   host-cap-ceiling
   1
   root-tcb-mask
   (fxand 1 root-tcb-mask)
   1
   0
   (reversible-cone-store-create n-cones log-cap)
   (make-hash-table)
   lineage-pool
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)
   (make-atomic-fxbox 0)))

;; 1. Ceiling VII + XIV: Confluent Non-Autoregressive Graph-Diff Wave Commit
;;    `ops` is a list of `(cone-id . xor-delta)` pairs.
;;    Enforces pairwise disjoint target cones, `1 <= |ops| <= 16`, `retries <= 2`,
;;    exact `wave-epoch == live-graph-epoch`, and staged proof before atomic apply.
;;    Returns `(values verdict new-epoch)`.
(def (frontier-commit-graph-diff-wave! (coord : frontier-governance-coord)
                                       (ops : :list)
                                       (retry-count : :fixnum)
                                       (wave-epoch : :fixnum)
                                       (staged-proof-ok? : :boolean))
  (let* ((op-count (length ops))
         (disjoint?
           (let lp ((rest ops) (seen-mask 0))
             (cond
              ((null? rest) #t)
              ((not (pair? (car rest))) #f)
              (else
               (let* ((cid (caar rest))
                      (bit (if (and (fixnum? cid) (fx>= cid 0) (fx< cid 58))
                             (fxarithmetic-shift-left 1 cid)
                             0)))
                 (if (or (fx= bit 0) (not (graph-diff-cones-disjoint? seen-mask bit)))
                   #f
                   (lp (cdr rest) (fxior seen-mask bit)))))))))
    (let ((mu (frontier-governance-coord-mu coord)))
      (mutex-lock! mu)
      (let* ((live-ep (frontier-governance-coord-live-graph-epoch coord))
             (verdict (graph-diff-wave-admit op-count retry-count wave-epoch live-ep
                                             disjoint? staged-proof-ok?)))
        (if (eq? verdict 'commit-atomic-wave)
          (let ((store (frontier-governance-coord-cone-store coord))
                (next-ep (fx+ live-ep 1)))
            (for-each
              (lambda (op)
                (reversible-apply-delta! store (car op) (cdr op)))
              ops)
            (frontier-governance-coord-live-graph-epoch-set! coord next-ep)
            (mutex-unlock! mu)
            (atomic-fxbox-fetch-add! (frontier-governance-coord-waves-committed coord) 1)
            (values 'commit-atomic-wave next-ep))
          (begin
            (mutex-unlock! mu)
            (atomic-fxbox-fetch-add! (frontier-governance-coord-waves-rejected coord) 1)
            (values verdict live-ep)))))))

;; Ceiling XIV: O(k) bit-exact causal-cone time-travel rewind (`0` clean-cone pollution).
(def (frontier-rewind-causal-cone! (coord : frontier-governance-coord)
                                   (cone-id : :fixnum)) => :fixnum
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let ((undone (reversible-rewind-cone!
                   (frontier-governance-coord-cone-store coord) cone-id)))
      (mutex-unlock! mu)
      (when (fx> undone 0)
        (atomic-fxbox-fetch-add! (frontier-governance-coord-cones-rewound coord) 1))
      undone)))

(def (frontier-cone-value (coord : frontier-governance-coord) (cone-id : :fixnum)) => :fixnum
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let ((v (reversible-cone-ref (frontier-governance-coord-cone-store coord) cone-id)))
      (mutex-unlock! mu)
      v)))

;; 2. Ceiling X (Defect M1) + LineagePool Quarantine Bridge:
;;    Evaluates a candidate `motif-key` pre-execution. If already in the monotonic
;;    Unsat-Core store, blocks in O(1) (`0` refutation work, `0` wasted builds).
;;    If statically refuted with a locally verified witness (`unsat-core-clause-admissible?`),
;;    records the motif in `unsat-core-tbl` AND automatically calls `lineage-pool-quarantine!`
;;    on the bound `LineagePoolDrafter.` so all descendant lineages are excised too!
;;    Unverified peer-supplied Unsat-Core clauses are rejected (`reject-unverified-censorship`).
(def (frontier-refute-and-quarantine! (coord : frontier-governance-coord)
                                      (motif-key : :fixnum)
                                      (overapprox-sound? : :boolean)
                                      (violates-invariant? : :boolean)
                                      (witness-verified? : :boolean)
                                      (clause-non-empty? : :boolean := #t)) => :symbol
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let* ((tbl (frontier-governance-coord-unsat-core-tbl coord))
           (cached? (and (hash-get tbl motif-key) #t))
           (decision (counterfactual-refute-decision overapprox-sound?
                                                     violates-invariant?
                                                     cached?)))
      (cond
       ((eq? decision 'refute-cached-unsat-core)
        (mutex-unlock! mu)
        (atomic-fxbox-fetch-add! (frontier-governance-coord-unsat-cache-blocks coord) 1)
        'refute-cached-unsat-core)

       ((eq? decision 'refute-pre-execution)
        (if (unsat-core-clause-admissible? witness-verified? clause-non-empty?)
          (let ((lp (frontier-governance-coord-lineage-pool coord)))
            (hash-put! tbl motif-key #t)
            (mutex-unlock! mu)
            (when (lineage-pool? lp)
              (lineage-pool-quarantine! lp motif-key))
            (atomic-fxbox-fetch-add! (frontier-governance-coord-motifs-refuted coord) 1)
            'refute-pre-execution)
          (begin
            (mutex-unlock! mu)
            (atomic-fxbox-fetch-add! (frontier-governance-coord-censorship-blocked coord) 1)
            'reject-unverified-censorship)))

       (else
        (mutex-unlock! mu)
        'pass-to-execution)))))

(def (frontier-motif-refuted? (coord : frontier-governance-coord) (motif-key : :fixnum)) => :boolean
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let ((hit? (and (hash-get (frontier-governance-coord-unsat-core-tbl coord) motif-key) #t)))
      (mutex-unlock! mu)
      hit?)))

;; 3. Ceiling VIII: Zero-Trust Portable Skill Cartridge Admission + O(1) Revocation
(def (frontier-admit-portable-cartridge! (coord : frontier-governance-coord)
                                         (sig-ok? : :boolean)
                                         (schema-match? : :boolean)
                                         (iface-match? : :boolean)
                                         (grammar-match? : :boolean)
                                         (req-cap : :fixnum)
                                         (namespace-id : :fixnum)
                                         (cart-rev-epoch : :fixnum)
                                         (local-proof-passes : :fixnum)) => :symbol
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let* ((host-cap (frontier-governance-coord-host-cap-ceiling coord))
           (min-rev  (frontier-governance-coord-foreign-rev-epoch coord))
           ;; Native namespace (`0`) is unconditionally immune to foreign revocation!
           (revoked? (and (not (fx= namespace-id 0)) (fx< cart-rev-epoch min-rev)))
           (seal-ok? (cartridge-seal-valid? sig-ok? schema-match? iface-match? grammar-match?))
           (verdict  (cartridge-admission-decision seal-ok? req-cap host-cap revoked? local-proof-passes)))
      (mutex-unlock! mu)
      (cond
       ((eq? verdict 'admit-l0-active)
        (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-l0 coord) 1))
       ((eq? verdict 'admit-imported-probation)
        (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-prob coord) 1))
       (else
        (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-rej coord) 1)))
      verdict)))

(def (frontier-revoke-foreign-namespace! (coord : frontier-governance-coord)) => :fixnum
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let ((next (fx+ (frontier-governance-coord-foreign-rev-epoch coord) 1)))
      (frontier-governance-coord-foreign-rev-epoch-set! coord next)
      (mutex-unlock! mu)
      next)))

;; 4. Ceiling XI: Super-Byzantine Proof-Carrying CRDT Mesh Ingestion (`<= 500 us` anti-DoS)
(def (frontier-ingest-byzantine-pcm! (coord : frontier-governance-coord)
                                     (pcm-mask : :fixnum)
                                     (local-proof-ok? : :boolean)
                                     (req-cap : :fixnum)
                                     (pcm-rev-epoch : :fixnum)
                                     (ecore-verify-us : :fixnum))
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let* ((host-cap (frontier-governance-coord-host-cap-ceiling coord))
           (min-rev  (frontier-governance-coord-foreign-rev-epoch coord))
           (verdict  (if (fx< pcm-rev-epoch min-rev)
                       'reject-stale-revocation-epoch
                       (byzantine-packet-admit-decision local-proof-ok? req-cap host-cap ecore-verify-us))))
      (if (eq? verdict 'merge-crdt-verified)
        (let ((merged (crdt-semilattice-merge-mask
                       (frontier-governance-coord-crdt-verified-mask coord)
                       pcm-mask)))
          (frontier-governance-coord-crdt-verified-mask-set! coord merged)
          (mutex-unlock! mu)
          (atomic-fxbox-fetch-add! (frontier-governance-coord-byzantine-merged coord) 1)
          (values verdict merged))
        (let ((cur (frontier-governance-coord-crdt-verified-mask coord)))
          (mutex-unlock! mu)
          (if (eq? verdict 'drop-antidos-budget)
            (atomic-fxbox-fetch-add! (frontier-governance-coord-antidos-dropped coord) 1)
            (atomic-fxbox-fetch-add! (frontier-governance-coord-byzantine-rejected coord) 1))
          (values verdict cur))))))

;; 5. Ceiling XII: Inductively Sound Verifier Refinement & Sovereign Godelian Boundary
(def (frontier-evolve-verifier-tactic! (coord : frontier-governance-coord)
                                       (tactic-mask : :fixnum)
                                       (refinement-proved? : :boolean))
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let* ((fast (frontier-governance-coord-fast-oracle-mask coord))
           (root (frontier-governance-coord-root-tcb-mask coord))
           (next (verifier-tactic-admit-decision fast tactic-mask root refinement-proved?))
           (accepted? (and refinement-proved? (verifier-refines-root? tactic-mask root))))
      (frontier-governance-coord-fast-oracle-mask-set! coord next)
      (mutex-unlock! mu)
      (unless accepted?
        (atomic-fxbox-fetch-add! (frontier-governance-coord-reward-hacks-blk coord) 1))
      (values accepted? next))))

(def (frontier-advance-godelian-epoch! (coord : frontier-governance-coord)
                                       (human-signed? : :boolean)) => :fixnum
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let ((next (godelian-epoch-advance
                 (frontier-governance-coord-godelian-root-epoch coord)
                 human-signed?)))
      (frontier-governance-coord-godelian-root-epoch-set! coord next)
      (mutex-unlock! mu)
      next)))

;; 6. Ceiling IX: Margin-Certified Depth-Adaptive Early-Exit Gate
(def (frontier-certify-depth-exit (coord : frontier-governance-coord)
                                  (z1-scaled : :fixnum)
                                  (z2-scaled : :fixnum)
                                  (rem-perturb-bound : :fixnum)
                                  (recurrent-synced? : :boolean)
                                  (slice-us : :fixnum)) => :symbol
  (if (depth-adaptive-exit-safe? z1-scaled z2-scaled rem-perturb-bound
                                 recurrent-synced? slice-us)
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exits-cert coord) 1)
      'exit-early-certified)
    'continue-full-depth))

(def (frontier-governance-telemetry (coord : frontier-governance-coord))
  (let ((mu (frontier-governance-coord-mu coord)))
    (mutex-lock! mu)
    (let ((ep   (frontier-governance-coord-live-graph-epoch coord))
          (rev  (frontier-governance-coord-foreign-rev-epoch coord))
          (crdt (frontier-governance-coord-crdt-verified-mask coord))
          (fast (frontier-governance-coord-fast-oracle-mask coord))
          (root (frontier-governance-coord-root-tcb-mask coord))
          (gep  (frontier-governance-coord-godelian-root-epoch coord))
          (ucnt (hash-length (frontier-governance-coord-unsat-core-tbl coord))))
      (mutex-unlock! mu)
      (list
       (cons 'live-graph-epoch    ep)
       (cons 'foreign-rev-epoch   rev)
       (cons 'crdt-verified-mask  crdt)
       (cons 'fast-oracle-mask    fast)
       (cons 'root-tcb-mask       root)
       (cons 'godelian-root-epoch gep)
       (cons 'unsat-core-size     ucnt)
       (cons 'waves-committed     (atomic-fxbox-ref (frontier-governance-coord-waves-committed coord)))
       (cons 'waves-rejected      (atomic-fxbox-ref (frontier-governance-coord-waves-rejected coord)))
       (cons 'cones-rewound       (atomic-fxbox-ref (frontier-governance-coord-cones-rewound coord)))
       (cons 'motifs-refuted      (atomic-fxbox-ref (frontier-governance-coord-motifs-refuted coord)))
       (cons 'unsat-cache-blocks  (atomic-fxbox-ref (frontier-governance-coord-unsat-cache-blocks coord)))
       (cons 'censorship-blocked  (atomic-fxbox-ref (frontier-governance-coord-censorship-blocked coord)))
       (cons 'cartridges-l0       (atomic-fxbox-ref (frontier-governance-coord-cartridges-l0 coord)))
       (cons 'cartridges-prob     (atomic-fxbox-ref (frontier-governance-coord-cartridges-prob coord)))
       (cons 'cartridges-rej      (atomic-fxbox-ref (frontier-governance-coord-cartridges-rej coord)))
       (cons 'byzantine-merged    (atomic-fxbox-ref (frontier-governance-coord-byzantine-merged coord)))
       (cons 'byzantine-rejected  (atomic-fxbox-ref (frontier-governance-coord-byzantine-rejected coord)))
       (cons 'antidos-dropped     (atomic-fxbox-ref (frontier-governance-coord-antidos-dropped coord)))
       (cons 'reward-hacks-blk    (atomic-fxbox-ref (frontier-governance-coord-reward-hacks-blk coord)))
       (cons 'depth-exits-cert    (atomic-fxbox-ref (frontier-governance-coord-depth-exits-cert coord)))))))
