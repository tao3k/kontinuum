;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator
;;; Feature:   Unified Epistemic Frontier Governance Coordinator wiring all nine
;;;            verified Still-Slab / Still-Bitset `Std.Algorithms` engines
;;;            (including `margin-certified-depth-exit`) with triple-epoch
;;;            causal-rewind and Sovereign Godelian fencing, zero-GC Unsat-Core
;;;            refutation with unlocked lineage-pool quarantine, Still-Slab
;;;            depth-adaptive early exit coupled to SEV/ESJS/SRT, zero-closure
;;;            `unwind-protect` locking, exact-once atomic shutdown freeze,
;;;            tracked CLOS-MOP engine specialization, and `FrontierGovernanceIface`.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO C/FFI
;;; imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/algorithms/epistemic-frontier-kernels
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/interval-pruner
        "types.ss"
        "core.ss"
        "depth-exit.ss")

(export
  (import: "types.ss")
  (struct-out frontier-governance-coord)
  frontier-governance-create
  frontier-governance-close!
  frontier-governance-closed?
  frontier-graph-epoch
  frontier-rewind-epoch
  frontier-godelian-epoch
  frontier-mcde-profile-epoch
  frontier-governance-epochs
  frontier-governance-all-engines-safe?
  frontier-certify-depth-exit-slab!
  frontier-certify-depth-exit-via-sev!
  frontier-depth-exit-and-fuse-silicon!
  frontier-depth-exit-and-pack-residual!
  frontier-calibrate-depth-profile!
  frontier-depth-exit-telemetry
  frontier-commit-graph-diff-wave!
  frontier-rewind-causal-cone!
  frontier-fence-rewind-epoch!
  frontier-cone-value
  frontier-refute-and-quarantine!
  frontier-motif-refuted?
  frontier-admit-portable-cartridge!
  frontier-revoke-foreign-namespace!
  frontier-begin-antidos-frame!
  frontier-ingest-byzantine-pcm!
  frontier-evolve-verifier-tactic!
  frontier-advance-godelian-epoch!
  frontier-certify-depth-exit
  frontier-certify-silicon-kernel!
  frontier-execute-silicon-tile!
  frontier-set-residual-predictor!
  frontier-admit-semantic-residual!
  frontier-governance-telemetry
  FrontierGovernanceEngine.
  (struct-out runtime-frontier-governance-adapter)
  make-frontier-governance-iface)

;; 1. Confluent Graph-Diff Morphism Wave Commit + Reversible Continuation Delta Log
;;    Invalidates open silicon synthesis fence so kernels re-certify at the new graph epoch.
(def (frontier-commit-graph-diff-wave! (coord : frontier-governance-coord)
                                       (ops : :list)
                                       (retry-count : :fixnum)
                                       (wave-epoch : :fixnum)
                                       (staged-proof-ok? : :boolean))
  (let ((n-cones (frontier-governance-coord-n-cones coord)))
    (if (frontier-governance-closed? coord)
      (begin
        (atomic-fxbox-fetch-add! (frontier-governance-coord-waves-rejected coord) 1)
        (values 'reject-closed
                (atomic-fxbox-ref (frontier-governance-coord-graph-epoch-b coord) (memory-order acquire))))
      (let* ((op-count (length ops))
             (valid-and-disjoint?
               (let lp ((rest ops) (seen-mask 0))
                 (cond
                   ((null? rest) #t)
                   ((not (pair? (car rest))) #f)
                   (else
                    (let ((cid (caar rest))
                          (val (cdar rest)))
                      (if (and (fixnum? cid) (fixnum? val)
                               (fx>= cid 0) (fx< cid n-cones)
                               (fx< cid +frontier-max-cones-bitmask+))
                        (let ((bit (fxarithmetic-shift-left 1 cid)))
                          (if (graph-diff-cones-disjoint? seen-mask bit)
                            (lp (cdr rest) (fxior seen-mask bit))
                            #f))
                        #f)))))))
        (with-frontier-lock (frontier-governance-coord-mu coord)
          (let* ((live-ep (atomic-fxbox-ref (frontier-governance-coord-graph-epoch-b coord) (memory-order acquire)))
                 (verdict
                   (cond
                     ((frontier-governance-closed? coord) 'reject-closed)
                     ((or (fx< retry-count 0) (fx< wave-epoch 1)) 'reject-invalid-input)
                     (else (graph-diff-wave-admit op-count retry-count wave-epoch live-ep
                                                  valid-and-disjoint? staged-proof-ok?)))))
            (if (eq? verdict 'commit-atomic-wave)
              (let* ((gdm     (frontier-governance-coord-gdm-engine coord))
                     (rec     (frontier-governance-coord-rec-engine coord))
                     (esjs    (frontier-governance-coord-esjs-engine coord))
                     (gdm-ep  (graph-diff-epoch gdm))
                     (next-ep (fx+ live-ep 1)))
                (graph-diff-stage-reset! gdm)
                (for-each
                  (lambda (op)
                    (let* ((cid  (car op))
                           (xval (cdr op))
                           (bit  (fxarithmetic-shift-left 1 cid))
                           (cur  (reversible-slab-read-cell-fast rec cid))
                           (nxt  (fxxor (if (fx< cur 0) 0 cur) xval)))
                      (graph-diff-stage-push! gdm cid nxt gdm-ep bit #t 1)
                      (reversible-slab-apply-delta! rec cid +REC-OP-XOR+ xval bit)))
                  ops)
                (graph-diff-commit-staged-fast! gdm)
                (atomic-fxbox-set! (frontier-governance-coord-graph-epoch-b coord)
                                   next-ep (memory-order release))
                (when (frontier-governance-coord-silicon-fence-open? coord)
                  (frontier-governance-coord-silicon-fence-open?-set! coord #f)
                  (esjs-rewind-fence! esjs))
                (atomic-fxbox-fetch-add! (frontier-governance-coord-waves-committed coord) 1)
                (values 'commit-atomic-wave next-ep))
              (begin
                (atomic-fxbox-fetch-add! (frontier-governance-coord-waves-rejected coord) 1)
                (values verdict live-ep)))))))))

;; 2. Surgical Causal-Cone Rewind (bumps rewindEpoch and closes silicon effect fence)
(def (frontier-rewind-causal-cone! (coord : frontier-governance-coord)
                                   (cone-id : :fixnum))
  (let ((n-cones (frontier-governance-coord-n-cones coord)))
    (if (or (frontier-governance-closed? coord)
            (fx< cone-id 0) (fx>= cone-id n-cones)
            (fx>= cone-id +frontier-max-cones-bitmask+))
      0
      (with-frontier-lock (frontier-governance-coord-mu coord)
        (if (frontier-governance-closed? coord)
          0
          (let* ((rec    (frontier-governance-coord-rec-engine coord))
                 (esjs   (frontier-governance-coord-esjs-engine coord))
                 (bit    (fxarithmetic-shift-left 1 cone-id))
                 (undone (reversible-slab-rewind-cone! rec bit)))
            (when (fx> undone 0)
              (atomic-fxbox-fetch-add! (frontier-governance-coord-rewind-epoch-b coord) 1 (memory-order acquire-release))
              (frontier-governance-coord-silicon-fence-open?-set! coord #f)
              (esjs-rewind-fence! esjs)
              (atomic-fxbox-fetch-add! (frontier-governance-coord-cones-rewound coord) 1))
            undone))))))

;; Unconditionally advance rewindEpoch and close the silicon synthesis fence
;; when an externally verified guarded rewind commits (e.g. ToolEffectLedger).
(def (frontier-fence-rewind-epoch! (coord : frontier-governance-coord))
  (if (frontier-governance-closed? coord)
    (atomic-fxbox-ref (frontier-governance-coord-rewind-epoch-b coord) (memory-order acquire))
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (if (frontier-governance-closed? coord)
        (atomic-fxbox-ref (frontier-governance-coord-rewind-epoch-b coord) (memory-order acquire))
        (let ((next-re (fx+ (atomic-fxbox-fetch-add!
                              (frontier-governance-coord-rewind-epoch-b coord) 1 (memory-order acquire-release))
                            1)))
          (frontier-governance-coord-silicon-fence-open?-set! coord #f)
          (esjs-rewind-fence! (frontier-governance-coord-esjs-engine coord))
          (atomic-fxbox-fetch-add! (frontier-governance-coord-cones-rewound coord) 1)
          next-re)))))

;; Wait-free seqlock causal-cone cell reader (`0` when OOB or closed).
(def (frontier-cone-value (coord : frontier-governance-coord) (cone-id : :fixnum)) => :fixnum
  (let ((n-cones (frontier-governance-coord-n-cones coord)))
    (if (or (frontier-governance-closed? coord) (fx< cone-id 0) (fx>= cone-id n-cones))
      0
      (let ((v (reversible-slab-read-cell-fast (frontier-governance-coord-rec-engine coord) cone-id)))
        (if (fx< v 0) 0 v)))))

;; 3. Wait-Free Zero-GC Still-Bitset Counterfactual Causal Refutation + Unlocked Lineage Quarantine
(def (frontier-motif-refuted? (coord : frontier-governance-coord) (motif-key : :fixnum)) => :boolean
  (if (and (fx>= motif-key 0) (fx< motif-key +frontier-direct-motif-cap+))
    (cccr-forbidden-fast? (frontier-governance-coord-cccr-engine coord) motif-key)
    (let ((slot (%frontier-lookup-motif-slot coord motif-key #f)))
      (and (fx>= slot 0)
           (cccr-forbidden-fast? (frontier-governance-coord-cccr-engine coord) slot)))))

(def (frontier-refute-and-quarantine! (coord : frontier-governance-coord)
                                      (motif-key : :fixnum)
                                      (overapprox-sound? : :boolean)
                                      (violates-invariant? : :boolean)
                                      (witness-verified? : :boolean)
                                      (clause-non-empty? : :boolean := #t))
  (if (frontier-governance-closed? coord)
    'reject-closed
    (if (frontier-motif-refuted? coord motif-key)
      (begin
        (atomic-fxbox-fetch-add! (frontier-governance-coord-unsat-cache-blocks coord) 1)
        'refute-cached-unsat-core)
      (let ((decision (counterfactual-refute-decision overapprox-sound? violates-invariant? #f)))
        (cond
          ((eq? decision 'refute-pre-execution)
           (if (unsat-core-clause-admissible? witness-verified? clause-non-empty?)
             (let ((outcome 'cached))
               (with-frontier-lock (frontier-governance-coord-mu coord)
                 (if (frontier-governance-closed? coord)
                   (set! outcome 'closed)
                   (let* ((cccr (frontier-governance-coord-cccr-engine coord))
                          (slot (%frontier-reserve-motif-slot coord motif-key)))
                     (cond
                       ((fx< slot 0)
                        (set! outcome 'overflow-full))
                       ((cccr-forbidden-fast? cccr slot)
                        (set! outcome 'cached))
                       (else
                        (let ((cone-bit (fxarithmetic-shift-left 1 (fxand motif-key 31)))
                              (w-dig    (fxior (fxand motif-key #x3FFFFFFF) 1)))
                          (cccr-admit-peer-clause! cccr slot cone-bit w-dig (lambda (_m _c) #f))
                          (%frontier-publish-motif-slot! coord slot motif-key)
                          (atomic-fxbox-fetch-add! (frontier-governance-coord-unsat-count-b coord) 1)
                          (set! outcome 'refuted)))))))
               (cond
                 ((eq? outcome 'refuted)
                  (let ((lp (frontier-governance-coord-lineage-pool coord)))
                    (when (lineage-pool? lp)
                      (lineage-pool-quarantine! lp motif-key))
                    (atomic-fxbox-fetch-add! (frontier-governance-coord-motifs-refuted coord) 1)
                    'refute-pre-execution))
                 ((eq? outcome 'closed)
                  'reject-closed)
                 ((eq? outcome 'overflow-full)
                  'reject-overflow-full)
                 (else
                  (atomic-fxbox-fetch-add! (frontier-governance-coord-unsat-cache-blocks coord) 1)
                  'refute-cached-unsat-core)))
             (begin
               (atomic-fxbox-fetch-add! (frontier-governance-coord-censorship-blocked coord) 1)
               'reject-unverified-censorship)))
          (else 'pass-to-execution))))))

;; 4. Zero-Trust Portable Skill Cartridge Admission + O(1) Foreign Namespace Revocation
(def (frontier-admit-portable-cartridge! (coord : frontier-governance-coord)
                                         (sig-ok? : :boolean)
                                         (schema-match? : :boolean)
                                         (iface-match? : :boolean)
                                         (grammar-match? : :boolean)
                                         (req-cap : :fixnum)
                                         (namespace-id : :fixnum)
                                         (cart-rev-epoch : :fixnum)
                                         (local-proof-passes : :fixnum))
  (if (frontier-governance-closed? coord)
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-rej coord) 1)
      'reject-closed)
    (if (or (fx< req-cap 0) (fx< local-proof-passes 0))
      (begin
        (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-rej coord) 1)
        'reject-invalid-input)
      (with-frontier-lock (frontier-governance-coord-mu coord)
        (if (frontier-governance-closed? coord)
          (begin
            (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-rej coord) 1)
            'reject-closed)
          (let* ((host-cap (frontier-governance-coord-host-cap-ceiling coord))
                 (min-rev  (atomic-fxbox-ref (frontier-governance-coord-foreign-rev-epoch-b coord) (memory-order acquire)))
                 (revoked? (and (not (fx= namespace-id 0)) (fx< cart-rev-epoch min-rev)))
                 (seal-ok? (cartridge-seal-valid? sig-ok? schema-match? iface-match? grammar-match?))
                 (verdict  (cartridge-admission-decision seal-ok? req-cap host-cap revoked? local-proof-passes))
                 (cbank    (frontier-governance-coord-cartridge-engine coord))
                 (dkey     (fx+ (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridge-key-seq-b coord) 1) 1)))
            (when (or (eq? verdict 'admit-l0-active) (eq? verdict 'admit-imported-probation))
              (skill-cartridge-bank-import!
                cbank
                (if schema-match? +frontier-cartridge-schema+ 0)
                (if iface-match? +frontier-cartridge-iface+ "mismatch-iface")
                (if grammar-match? +frontier-cartridge-grammar+ "mismatch-grammar")
                req-cap namespace-id sig-ok? (fxmax 1 local-proof-passes)
                dkey 1 0 9500 "admitted-skill" local-proof-passes)
              (when (and (eq? verdict 'admit-l0-active) (not (fx= namespace-id 0)))
                (skill-cartridge-bank-verify-local! cbank dkey (lambda (_k _c _t) #t))))
            (cond
              ((eq? verdict 'admit-l0-active)
               (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-l0 coord) 1))
              ((eq? verdict 'admit-imported-probation)
               (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-prob coord) 1))
              (else
               (atomic-fxbox-fetch-add! (frontier-governance-coord-cartridges-rej coord) 1)))
            verdict))))))

(def (frontier-revoke-foreign-namespace! (coord : frontier-governance-coord))
  (if (frontier-governance-closed? coord)
    (atomic-fxbox-ref (frontier-governance-coord-foreign-rev-epoch-b coord) (memory-order acquire))
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (if (frontier-governance-closed? coord)
        (atomic-fxbox-ref (frontier-governance-coord-foreign-rev-epoch-b coord) (memory-order acquire))
        (let* ((cbank (frontier-governance-coord-cartridge-engine coord))
               (mesh  (frontier-governance-coord-mesh-engine coord))
               (next  (fx+ (atomic-fxbox-ref (frontier-governance-coord-foreign-rev-epoch-b coord)
                                             (memory-order acquire))
                           1)))
          (skill-cartridge-bank-revoke-foreign! cbank)
          (byzantine-mesh-revoke-epoch! mesh #f)
          (atomic-fxbox-set! (frontier-governance-coord-foreign-rev-epoch-b coord)
                             next (memory-order release))
          next)))))

;; Explicit frame boundary reset for the 500 us E-core anti-DoS budget.
(def (frontier-begin-antidos-frame! (coord : frontier-governance-coord)
                                    (now-us : :fixnum := 0)) => :boolean
  (if (frontier-governance-closed? coord)
    #f
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (if (frontier-governance-closed? coord)
        #f
        (begin
          (byzantine-mesh-begin-frame! (frontier-governance-coord-mesh-engine coord) (fxmax 0 now-us))
          #t)))))

;; 5. Super-Byzantine Proof-Carrying CRDT Mesh Ingestion (strict cumulative <= 500 us E-core anti-DoS cap)
(def (frontier-ingest-byzantine-pcm! (coord : frontier-governance-coord)
                                     (pcm-mask : :fixnum)
                                     (local-proof-ok? : :boolean)
                                     (req-cap : :fixnum)
                                     (pcm-rev-epoch : :fixnum)
                                     (ecore-verify-us : :fixnum))
  (if (or (frontier-governance-closed? coord) (fx< req-cap 0) (fx< ecore-verify-us 0))
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-byzantine-rejected coord) 1)
      (values (if (frontier-governance-closed? coord) 'reject-closed 'reject-invalid-input)
              (atomic-fxbox-ref (frontier-governance-coord-crdt-verified-mask-b coord) (memory-order acquire))))
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (let ((cur-mask (atomic-fxbox-ref (frontier-governance-coord-crdt-verified-mask-b coord) (memory-order acquire))))
        (if (frontier-governance-closed? coord)
          (begin
            (atomic-fxbox-fetch-add! (frontier-governance-coord-byzantine-rejected coord) 1)
            (values 'reject-closed cur-mask))
          (let* ((host-cap  (frontier-governance-coord-host-cap-ceiling coord))
                 (min-rev   (atomic-fxbox-ref (frontier-governance-coord-foreign-rev-epoch-b coord) (memory-order acquire)))
                 (mesh      (frontier-governance-coord-mesh-engine coord))
                 (cost-us   (fxmax 1 ecore-verify-us))
                 (used-us   (byzantine-mesh-frame-verify-us mesh))
                 ;; Enforce cumulative frame anti-DoS cap strictly without auto-reset.
                 (verdict   (cond
                              ((fx< pcm-rev-epoch min-rev) 'reject-stale-revocation-epoch)
                              ((fx> (fx+ used-us cost-us) +frontier-max-antidos-us+) 'drop-antidos-budget)
                              (else (byzantine-packet-admit-decision local-proof-ok? req-cap host-cap ecore-verify-us)))))
            (if (eq? verdict 'merge-crdt-verified)
              (let ((merged (crdt-semilattice-merge-mask cur-mask pcm-mask)))
                (byzantine-mesh-admit-pcm!
                  mesh (fxior (fxand pcm-mask #x3FFFFFFF) 1) req-cap pcm-rev-epoch 1
                  cost-us (lambda (_d _c _r) local-proof-ok?))
                (atomic-fxbox-set! (frontier-governance-coord-crdt-verified-mask-b coord)
                                   merged (memory-order release))
                (atomic-fxbox-fetch-add! (frontier-governance-coord-byzantine-merged coord) 1)
                (values verdict merged))
              (begin
                (if (eq? verdict 'drop-antidos-budget)
                  (atomic-fxbox-fetch-add! (frontier-governance-coord-antidos-dropped coord) 1)
                  (atomic-fxbox-fetch-add! (frontier-governance-coord-byzantine-rejected coord) 1))
                (values verdict cur-mask)))))))))

;; 6. Inductively Sound Verifier Refinement & Sovereign Godelian Boundary
(def (frontier-evolve-verifier-tactic! (coord : frontier-governance-coord)
                                       (tactic-mask : :fixnum)
                                       (refinement-proved? : :boolean))
  (if (or (frontier-governance-closed? coord) (fx< tactic-mask 0))
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-reward-hacks-blk coord) 1)
      (values #f (atomic-fxbox-ref (frontier-governance-coord-fast-oracle-mask-b coord) (memory-order acquire))))
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (let ((fast (atomic-fxbox-ref (frontier-governance-coord-fast-oracle-mask-b coord) (memory-order acquire)))
            (root (frontier-governance-coord-root-tcb-mask coord)))
        (if (frontier-governance-closed? coord)
          (begin
            (atomic-fxbox-fetch-add! (frontier-governance-coord-reward-hacks-blk coord) 1)
            (values #f fast))
          (let* ((sev       (frontier-governance-coord-sev-engine coord))
                 (next      (verifier-tactic-admit-decision fast tactic-mask root refinement-proved?))
                 (accepted? (and refinement-proved? (verifier-refines-root? tactic-mask root))))
            (if accepted?
              (begin
                (when (fx> (fxand tactic-mask #xFFFFFFFF) 0)
                  (sev-compose-tactic-word! sev 0 (fxand tactic-mask #xFFFFFFFF)
                                            #t 'frontier-proposer 'frontier-endorser))
                (atomic-fxbox-set! (frontier-governance-coord-fast-oracle-mask-b coord)
                                   next (memory-order release))
                (values #t next))
              (begin
                (atomic-fxbox-fetch-add! (frontier-governance-coord-reward-hacks-blk coord) 1)
                (values #f fast)))))))))

(def (frontier-advance-godelian-epoch! (coord : frontier-governance-coord)
                                       (human-signed? : :boolean))
  (if (frontier-governance-closed? coord)
    (atomic-fxbox-ref (frontier-governance-coord-godelian-epoch-b coord) (memory-order acquire))
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (let ((cur (atomic-fxbox-ref (frontier-governance-coord-godelian-epoch-b coord) (memory-order acquire))))
        (if (or (frontier-governance-closed? coord) (not human-signed?))
          cur
          (let* ((sev  (frontier-governance-coord-sev-engine coord))
                 (esjs (frontier-governance-coord-esjs-engine coord))
                 (next (godelian-epoch-advance cur #t)))
            (sev-attempt-godelian-amendment!
              sev 0 0 #t +frontier-godelian-sig+ +frontier-godelian-sig+)
            (atomic-fxbox-set! (frontier-governance-coord-godelian-epoch-b coord)
                               next (memory-order release))
            (when (frontier-governance-coord-silicon-fence-open? coord)
              (frontier-governance-coord-silicon-fence-open?-set! coord #f)
              (esjs-rewind-fence! esjs))
            next))))))

;; 7. Bounds-Safe Margin-Certified Depth-Adaptive Early-Exit Gate
(def (frontier-certify-depth-exit (coord : frontier-governance-coord)
                                  (z1-scaled : :fixnum)
                                  (z2-scaled : :fixnum)
                                  (rem-perturb-bound : :fixnum)
                                  (recurrent-synced? : :boolean)
                                  (slice-us : :fixnum)) => :symbol
  (if (and (not (frontier-governance-closed? coord))
           recurrent-synced?
           (fx>= slice-us 0)
           (fx<= slice-us +frontier-max-vsync-us+)
           (fx>= rem-perturb-bound 0)
           (fx<= rem-perturb-bound +frontier-max-perturb-bound+)
           (> (- z1-scaled z2-scaled) (* 2 rem-perturb-bound)))
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-depth-exits-cert coord) 1)
      'exit-early-certified)
    'continue-full-depth))

;; 8. Proof-Carrying Epistemic-to-Silicon Joint Synthesis Certification & Triple-Epoch Execution
(def (frontier-certify-silicon-kernel! (coord : frontier-governance-coord)
                                       (scales : :t)
                                       (biases : :t)
                                       (n-stages : :fixnum)
                                       (cand-scale : :fixnum)
                                       (cand-bias : :fixnum)
                                       (buf-cap : :fixnum)
                                       (r-start : :fixnum)
                                       (r-len : :fixnum)
                                       (w-start : :fixnum)
                                       (w-len : :fixnum)
                                       (exec-us : :fixnum)
                                       (slc-mib : :fixnum)
                                       (streams-exceed-slc? : :boolean := #f)
                                       (no-alloc-bypass? : :boolean := #t)
                                       (mutates-past-fence? : :boolean := #f))
  (if (frontier-governance-closed? coord)
    (values #f 'reject-closed -1 0 0 0)
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (if (frontier-governance-closed? coord)
        (values #f 'reject-closed -1 0 0 0)
        (let ((esjs (frontier-governance-coord-esjs-engine coord)))
          (let-values (((ok? verdict slot)
                        (esjs-admit-kernel!
                          esjs scales biases n-stages cand-scale cand-bias
                          buf-cap r-start r-len w-start w-len
                          exec-us slc-mib streams-exceed-slc? no-alloc-bypass?
                          mutates-past-fence?)))
            (if ok?
              (let ((gep  (atomic-fxbox-ref (frontier-governance-coord-graph-epoch-b coord) (memory-order acquire)))
                    (rep  (atomic-fxbox-ref (frontier-governance-coord-rewind-epoch-b coord) (memory-order acquire)))
                    (ggep (atomic-fxbox-ref (frontier-governance-coord-godelian-epoch-b coord) (memory-order acquire))))
                (esjs-open-fence! esjs)
                (frontier-governance-coord-silicon-fence-open?-set! coord #t)
                (frontier-governance-coord-cert-graph-epoch-set! coord gep)
                (frontier-governance-coord-cert-rewind-epoch-set! coord rep)
                (frontier-governance-coord-cert-godelian-epoch-set! coord ggep)
                (atomic-fxbox-fetch-add! (frontier-governance-coord-silicon-certified coord) 1)
                (values #t verdict slot gep rep ggep))
              (values #f verdict -1 0 0 0))))))))

(def (frontier-execute-silicon-tile! (coord : frontier-governance-coord)
                                     (slot : :fixnum)
                                     (buf : :t)
                                     (req-graph-ep : :fixnum)
                                     (req-rewind-ep : :fixnum)
                                     (req-godelian-ep : :fixnum))
  (if (frontier-governance-closed? coord)
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-silicon-blk coord) 1)
      (values #f 'reject-closed 0))
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (let* ((gep  (atomic-fxbox-ref (frontier-governance-coord-graph-epoch-b coord) (memory-order acquire)))
             (rep  (atomic-fxbox-ref (frontier-governance-coord-rewind-epoch-b coord) (memory-order acquire)))
             (ggep (atomic-fxbox-ref (frontier-governance-coord-godelian-epoch-b coord) (memory-order acquire))))
        (if (and (not (frontier-governance-closed? coord))
                 (frontier-governance-coord-silicon-fence-open? coord)
                 (fx= req-graph-ep gep)
                 (fx= req-rewind-ep rep)
                 (fx= req-godelian-ep ggep)
                 (fx= (frontier-governance-coord-cert-graph-epoch coord) gep)
                 (fx= (frontier-governance-coord-cert-rewind-epoch coord) rep)
                 (fx= (frontier-governance-coord-cert-godelian-epoch coord) ggep))
          (let ((wrote (esjs-execute-tile-fast! (frontier-governance-coord-esjs-engine coord) slot buf #t)))
            (if (fx>= wrote 0)
              (begin
                (atomic-fxbox-fetch-add! (frontier-governance-coord-silicon-executed coord) 1)
                (values #t 'executed-fused-silicon wrote))
              (begin
                (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-silicon-blk coord) 1)
                (values #f 'reject-invalid-slot 0))))
          (begin
            (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-silicon-blk coord) 1)
            (values #f 'reject-stale-silicon-epoch 0)))))))

;; 9. Bijective Semantic Residual Transport Predictor & Serialized Dual-Epoch Admission
(def (frontier-set-residual-predictor! (coord : frontier-governance-coord)
                                       (lane : :fixnum)
                                       (sym-pred : :fixnum)) => :boolean
  (if (frontier-governance-closed? coord)
    #f
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (if (frontier-governance-closed? coord)
        #f
        (srt-set-sym-pred! (frontier-governance-coord-srt-engine coord) lane sym-pred)))))

(def (frontier-admit-semantic-residual! (coord : frontier-governance-coord)
                                        (lane : :fixnum)
                                        (raw-val : :fixnum)
                                        (sent-res : :fixnum)
                                        (req-graph-ep : :fixnum)
                                        (req-rewind-ep : :fixnum)
                                        (proof-bits : :fixnum := 4)
                                        (res-bit-width : :fixnum := 8)
                                        (raw-bits : :fixnum := 64))
  (if (frontier-governance-closed? coord)
    (begin
      (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1)
      'reject-closed)
    (with-frontier-lock (frontier-governance-coord-mu coord)
      (if (frontier-governance-closed? coord)
        (begin
          (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1)
          'reject-closed)
        (let ((gep (atomic-fxbox-ref (frontier-governance-coord-graph-epoch-b coord) (memory-order acquire)))
              (rep (atomic-fxbox-ref (frontier-governance-coord-rewind-epoch-b coord) (memory-order acquire))))
          (if (and (fx= req-graph-ep gep) (fx= req-rewind-ep rep))
            (let ((verdict (srt-admit-scalar-frame!
                             (frontier-governance-coord-srt-engine coord)
                             lane raw-val sent-res proof-bits res-bit-width raw-bits)))
              (if (or (eq? verdict 'admitted-entailed-zero-bit)
                      (eq? verdict 'admitted-bijective-residual))
                (atomic-fxbox-fetch-add! (frontier-governance-coord-residuals-admitted coord) 1)
                (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1))
              verdict)
            (begin
              (atomic-fxbox-fetch-add! (frontier-governance-coord-stale-residual-blk coord) 1)
              'reject-stale-residual-epoch)))))))

;; 10. Wait-Free Telemetry Snapshot across all nine unified frontier engines
(def (frontier-governance-telemetry (coord : frontier-governance-coord)) => :list
  (let-values (((gep rep ggep frep) (frontier-governance-epochs coord)))
    (let ((mcde (frontier-governance-coord-mcde-engine coord)))
      (list
        (cons 'live-graph-epoch       gep)
        (cons 'causal-rewind-epoch    rep)
        (cons 'godelian-root-epoch    ggep)
        (cons 'foreign-rev-epoch      frep)
        (cons 'mcde-profile-epoch     (frontier-mcde-profile-epoch coord))
        (cons 'closed?                (frontier-governance-closed? coord))
        (cons 'all-engines-safe?      (frontier-governance-all-engines-safe? coord))
        (cons 'mcde-safe?             (mcde-safe? mcde))
        (cons 'crdt-verified-mask     (atomic-fxbox-ref (frontier-governance-coord-crdt-verified-mask-b coord) (memory-order acquire)))
        (cons 'fast-oracle-mask       (atomic-fxbox-ref (frontier-governance-coord-fast-oracle-mask-b coord) (memory-order acquire)))
        (cons 'root-tcb-mask          (frontier-governance-coord-root-tcb-mask coord))
        (cons 'unsat-core-size        (atomic-fxbox-ref (frontier-governance-coord-unsat-count-b coord) (memory-order acquire)))
        (cons 'waves-committed        (atomic-fxbox-ref (frontier-governance-coord-waves-committed coord)))
        (cons 'waves-rejected         (atomic-fxbox-ref (frontier-governance-coord-waves-rejected coord)))
        (cons 'cones-rewound          (atomic-fxbox-ref (frontier-governance-coord-cones-rewound coord)))
        (cons 'motifs-refuted         (atomic-fxbox-ref (frontier-governance-coord-motifs-refuted coord)))
        (cons 'unsat-cache-blocks     (atomic-fxbox-ref (frontier-governance-coord-unsat-cache-blocks coord)))
        (cons 'censorship-blocked     (atomic-fxbox-ref (frontier-governance-coord-censorship-blocked coord)))
        (cons 'cartridges-l0          (atomic-fxbox-ref (frontier-governance-coord-cartridges-l0 coord)))
        (cons 'cartridges-prob        (atomic-fxbox-ref (frontier-governance-coord-cartridges-prob coord)))
        (cons 'cartridges-rej         (atomic-fxbox-ref (frontier-governance-coord-cartridges-rej coord)))
        (cons 'byzantine-merged       (atomic-fxbox-ref (frontier-governance-coord-byzantine-merged coord)))
        (cons 'byzantine-rejected     (atomic-fxbox-ref (frontier-governance-coord-byzantine-rejected coord)))
        (cons 'antidos-dropped        (atomic-fxbox-ref (frontier-governance-coord-antidos-dropped coord)))
        (cons 'reward-hacks-blk       (atomic-fxbox-ref (frontier-governance-coord-reward-hacks-blk coord)))
        (cons 'depth-exits-cert       (atomic-fxbox-ref (frontier-governance-coord-depth-exits-cert coord)))
        (cons 'depth-exit-blocks      (atomic-fxbox-ref (frontier-governance-coord-depth-exit-blocks coord)))
        (cons 'mcde-early-exits       (mcde-early-exits-fast mcde))
        (cons 'mcde-saved-layers      (mcde-saved-layers-total-fast mcde))
        (cons 'mcde-saved-bytes       (mcde-saved-bytes-total-fast mcde))
        (cons 'mcde-saved-us          (mcde-saved-us-total-fast mcde))
        (cons 'silicon-certified      (atomic-fxbox-ref (frontier-governance-coord-silicon-certified coord)))
        (cons 'silicon-executed       (atomic-fxbox-ref (frontier-governance-coord-silicon-executed coord)))
        (cons 'stale-silicon-blocked  (atomic-fxbox-ref (frontier-governance-coord-stale-silicon-blk coord)))
        (cons 'residuals-admitted     (atomic-fxbox-ref (frontier-governance-coord-residuals-admitted coord)))
        (cons 'stale-residual-blocked (atomic-fxbox-ref (frontier-governance-coord-stale-residual-blk coord)))))))

;; 11. Tracked CLOS-MOP Engine Registration (`AlgorithmEngineBase.`)
(.def (FrontierGovernanceEngine. self [AlgorithmEngineBase.])
  feature-name:        'epistemic-frontier-governance
  implementation-name: 'unified-nine-engine-still-slab-frontier-coordinator
  zero-ffi?:           #t
  zero-ulp-exact?:     #t
  backed-engines:      9)

(defmethod/tracked (engine-contract-admissible? (eng (prototype FrontierGovernanceEngine.)) ctx)
  (qualifier contract-and)
  (let* ((coord-pair (and (list? ctx) (assq 'frontier ctx)))
         (coord      (and coord-pair (cdr coord-pair)))
         (motif-pair (and (list? ctx) (assq 'motif-key ctx)))
         (motif-key  (and motif-pair (cdr motif-pair))))
    (cond
      ((not (frontier-governance-coord? coord)) #t)
      ((not (frontier-governance-all-engines-safe? coord)) #f)
      ((and (fixnum? motif-key) (frontier-motif-refuted? coord motif-key)) #f)
      (else #t))))

(defmethod/tracked (engine-capabilities (eng (prototype FrontierGovernanceEngine.)))
  (qualifier policy-append)
  '(confluent-graph-diff-morphism
    reversible-causal-cone-continuation
    still-bitset-counterfactual-refutation
    portable-proof-carrying-cartridge
    super-byzantine-crdt-mesh
    self-evolving-verifier-godelian-boundary
    epistemic-silicon-joint-synthesis-fence
    bijective-semantic-residual-transport
    margin-certified-depth-adaptive-exit
    atomic-shutdown-fence))

(defmethod/tracked (engine-specialize (eng (prototype FrontierGovernanceEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'full-nine-engine-still-slab-frontier)
        (cons 'silicon-triple-epoch-fence? #t)
        (cons 'mcde-depth-exit-still-slab? #t)
        (cons 'wait-free-unsat-precheck? #t)
        (cons 'max-vsync-slice-us +frontier-max-vsync-us+)))

(defmethod/tracked (engine-specialize (eng (prototype FrontierGovernanceEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-fast-bypass-with-depth-exit)
        (cons 'silicon-triple-epoch-fence? #t)
        (cons 'mcde-depth-exit-still-slab? #t)
        (cons 'wait-free-unsat-precheck? #t)
        (cons 'max-vsync-slice-us +frontier-max-vsync-us+)))

;; 12. Concrete `FrontierGovernanceIface` Runtime Adapter
(defstruct runtime-frontier-governance-adapter
  ((coord : frontier-governance-coord))
  final: #t)

(implement FrontierGovernanceIface runtime-frontier-governance-adapter
  (closed?
    (lambda (self)
      (frontier-governance-closed? (runtime-frontier-governance-adapter-coord self))))
  (all-engines-safe?
    (lambda (self)
      (frontier-governance-all-engines-safe? (runtime-frontier-governance-adapter-coord self))))
  (graph-epoch
    (lambda (self)
      (frontier-graph-epoch (runtime-frontier-governance-adapter-coord self))))
  (rewind-epoch
    (lambda (self)
      (frontier-rewind-epoch (runtime-frontier-governance-adapter-coord self))))
  (godelian-epoch
    (lambda (self)
      (frontier-godelian-epoch (runtime-frontier-governance-adapter-coord self))))
  (certify-depth-exit-slab!
    (lambda (self layer z-top z-second check-us slice-us motif-key)
      (let-values (((ok? status saved-l saved-b)
                    (frontier-certify-depth-exit-slab!
                      (runtime-frontier-governance-adapter-coord self)
                      layer z-top z-second check-us slice-us motif-key)))
        (vector ok? status saved-l saved-b))))
  (telemetry
    (lambda (self)
      (frontier-governance-telemetry (runtime-frontier-governance-adapter-coord self)))))

(def (make-frontier-governance-iface (coord : frontier-governance-coord))
  (FrontierGovernanceIface (make-runtime-frontier-governance-adapter coord)))
