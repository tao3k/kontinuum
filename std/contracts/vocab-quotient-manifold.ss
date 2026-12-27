;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Pure-Scheme POO Contracts for Multi-Rate Dynamic Concept Manifold,
;;; Exact `0-ULP` Hierarchical Vocabulary Quotient (Maxwell's Demon Self-Check),
;;; and Fail-Closed `BeyondTransformerDynamicEnvelope` (`std/contracts/vocab-quotient-manifold.ss`).
;;;
;;; Grounded 1-to-1 in:
;;;   - Lean 4: `dev/proofs/lean/BeyondTransformerEdvm/MultiRateConceptManifoldAndVocabQuotient.lean`
;;;             `dev/proofs/lean/BeyondTransformerEdvm/SixLayerPooContractAndDynamicEnvelope.lean`
;;;   - CBMC:   `dev/proofs/cbmc/vocab-quotient-maxwell-demon-c11/harness.c`
;;;   - Quint:  `dev/proofs/quint/beyond_transformer_evm_concept_spec.qnt`
;;;
;;; Strictly Tier-1 pure Gerbil Scheme: ZERO upward imports, ZERO C/FFI,
;;; ZERO raw mutexes, ZERO `Any`, ZERO ASCII digits in exported symbols.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call)
        "formal-proof-kernel-capability.ss")

(export
  +bucket-one-envelope-cap-bytes+
  +envelope-full-cert-mask+
  +envelope-capsule-obl-bit+
  +envelope-spectral-obl-bit+
  +envelope-shortlist-obl-bit+
  +envelope-grace-obl-bit+
  (struct-out concept-span-frame)
  (struct-out vocab-quotient-frame)
  (struct-out beyond-transformer-dynamic-envelope)
  zero-entropy-span-certified?
  concept-span-dram-plan
  concept-span-dram-bytes-saved
  maxwell-demon-hot-certified?
  vocab-quotient-argmax-decide
  vocab-quotient-dram-bytes
  default-beyond-transformer-dynamic-envelope
  dynamic-envelope-valid?
  dynamic-envelope-touched-mask
  atomic-reload-dynamic-envelope
  make-live-dynamic-envelope-cell
  live-dynamic-envelope-ref
  live-dynamic-envelope-reload!
  ConceptManifoldContractMixin.
  BeyondTransformerEnvelopeMixin.)

(declare (block) (standard-bindings) (extended-bindings))

(def +bucket-one-envelope-cap-bytes+ 65472)
(def +envelope-full-cert-mask+       #b1111)
(def +envelope-capsule-obl-bit+      #b0001)
(def +envelope-spectral-obl-bit+     #b0010)
(def +envelope-shortlist-obl-bit+    #b0100)
(def +envelope-grace-obl-bit+        #b1000)
(def +envelope-obl-deps+             (u64vector #b0001 #b0010 #b0100 #b1000))

;; ============================================================================
;; 1. Multi-Rate Dynamic Concept Manifold (`MCM-1`) & Vocabulary Quotient (`MCM-2`)
;; ============================================================================

(defstruct concept-span-frame
  ((span-tokens                   : :fixnum)
   (dfa-unique-continuation?      : :boolean)
   (conditional-entropy-mbits     : :fixnum)
   (backbone-body-bytes           : :fixnum)
   (full-lmhead-bytes             : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/contracts#concept-span-frame)

(defstruct vocab-quotient-frame
  ((best-hot-token-id            : :fixnum)
   (best-hot-logit               : :real)
   (best-cold-token-id           : :fixnum)
   (best-cold-actual-logit       : :real)
   (cold-tail-upper-logit        : :real)
   (hot-shortlist-bytes          : :fixnum)
   (coarse-envelope-bytes        : :fixnum)
   (cold-cluster-fallback-bytes  : :fixnum)
   (full-lmhead-bytes            : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/contracts#vocab-quotient-frame)

;; `MCM-1`: Zero-conditional-entropy deterministic DFA span certificate.
;; Refutes `MCM-F2a` heuristic confidence skipping: requires BOTH
;; `dfa-unique-continuation?` AND `conditional-entropy-mbits == 0`.
(def (zero-entropy-span-certified?
       (span-tokens : :fixnum)
       (dfa-unique? : :boolean)
       (cond-entropy-mbits : :fixnum)) => :boolean
  (and (fx>= span-tokens 2)
       dfa-unique?
       (fx= cond-entropy-mbits 0)))

;; Returns `(values mode dram-bytes lmhead-sweeps-skipped)` where `mode` is
;; `'coalesced-zero-lmhead` or `'sequential-exact`.
(def (concept-span-dram-plan (frame : concept-span-frame))
  (using (f frame :- concept-span-frame)
    (if (zero-entropy-span-certified? f.span-tokens
                                      f.dfa-unique-continuation?
                                      f.conditional-entropy-mbits)
      (values 'coalesced-zero-lmhead f.backbone-body-bytes f.span-tokens)
      (values 'sequential-exact
              (fx* f.span-tokens (fx+ f.backbone-body-bytes f.full-lmhead-bytes))
              0))))

(def (concept-span-dram-bytes-saved (frame : concept-span-frame)) => :fixnum
  (using (f frame :- concept-span-frame)
    (if (zero-entropy-span-certified? f.span-tokens
                                      f.dfa-unique-continuation?
                                      f.conditional-entropy-mbits)
      (fx+ (fx* (fx- f.span-tokens 1) f.backbone-body-bytes)
           (fx* f.span-tokens f.full-lmhead-bytes))
      0)))

;; `MCM-2a`: Maxwell's Demon strict cold-tail upper bound certificate.
(def (maxwell-demon-hot-certified? (cold-tail-upper : :real) (best-hot-logit : :real)) => :boolean
  (< cold-tail-upper best-hot-logit))

;; Returns `(values winner-token-id dram-bytes mode)` where `mode` is
;; `'maxwell-demon-hot-hit` (0 cold bytes!) or `'cold-cluster-escape`.
;; Refutes `MCM-F2b` static top-`V_hot` truncation: fail-closed escape guarantees
;; bit-identical `0-ULP` argmax whenever `best-cold-actual-logit <= cold-tail-upper-logit`.
(def (vocab-quotient-argmax-decide (frame : vocab-quotient-frame))
  (using (q frame :- vocab-quotient-frame)
    (let ((base-bytes (fx+ q.hot-shortlist-bytes q.coarse-envelope-bytes)))
      (if (maxwell-demon-hot-certified? q.cold-tail-upper-logit q.best-hot-logit)
        (values q.best-hot-token-id base-bytes 'maxwell-demon-hot-hit)
        (let ((winner (if (<= q.best-cold-actual-logit q.best-hot-logit)
                        q.best-hot-token-id
                        q.best-cold-token-id)))
          (values winner
                  (fx+ base-bytes q.cold-cluster-fallback-bytes)
                  'cold-cluster-escape))))))

(def (vocab-quotient-dram-bytes (frame : vocab-quotient-frame)) => :fixnum
  (let-values (((_win bytes _mode) (vocab-quotient-argmax-decide frame)))
    bytes))

;; ============================================================================
;; 2. Zero-Hardcoding `BeyondTransformerDynamicEnvelope` (`POO-2`, `POO-3`)
;; ============================================================================

(defstruct beyond-transformer-dynamic-envelope
  ((max-lemma-capsule-bytes : :fixnum)
   (spectral-rho-max        : :fixnum)
   (hidden-dim              : :fixnum)
   (hot-shortlist-size      : :fixnum)
   (cold-cluster-count      : :fixnum)
   (hard-budget-grace       : :fixnum)
   (spin-boundary-grace     : :fixnum)
   (cert-mask               : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/contracts#beyond-transformer-dynamic-envelope)

(def default-beyond-transformer-dynamic-envelope
  (make-beyond-transformer-dynamic-envelope
    4096   ;; default capsule ceiling (upgradeable dynamically up to Bucket-1 65472 B!)
    3840   ;; damped spectral radius (< hidden-dim)
    4096   ;; hidden dimension
    4096   ;; on-chip hot concept shortlist size `|V_hot|`
    256    ;; cold vocabulary quotient cluster count `G`
    128    ;; hard budget grace tokens
    2      ;; spin boundary grace waves
    +envelope-full-cert-mask+))

;; Closed-world invariant gate (`POO-2`, refuting `POO-F3a` Bucket-1 overflow
;; & undamped spectral radius).
(def (dynamic-envelope-valid? (env : beyond-transformer-dynamic-envelope)) => :boolean
  (using (e env :- beyond-transformer-dynamic-envelope)
    (and (fx> e.max-lemma-capsule-bytes 0)
         (fx<= e.max-lemma-capsule-bytes +bucket-one-envelope-cap-bytes+)
         (fx> e.hidden-dim 0)
         (fx> e.spectral-rho-max 0)
         (fx< e.spectral-rho-max e.hidden-dim)
         (fx> e.hot-shortlist-size 0)
         (fx> e.cold-cluster-count 0)
         (fx>= e.hard-budget-grace 0)
         (fx>= e.spin-boundary-grace 0))))

(def (dynamic-envelope-touched-mask
       (cur : beyond-transformer-dynamic-envelope)
       (cand : beyond-transformer-dynamic-envelope)) => :fixnum
  (using ((a cur :- beyond-transformer-dynamic-envelope)
          (b cand :- beyond-transformer-dynamic-envelope))
    (fxior (if (fx= a.max-lemma-capsule-bytes b.max-lemma-capsule-bytes) 0 +envelope-capsule-obl-bit+)
           (if (and (fx= a.spectral-rho-max b.spectral-rho-max)
                    (fx= a.hidden-dim b.hidden-dim))
             0
             +envelope-spectral-obl-bit+)
           (if (and (fx= a.hot-shortlist-size b.hot-shortlist-size)
                    (fx= a.cold-cluster-count b.cold-cluster-count))
             0
             +envelope-shortlist-obl-bit+)
           (if (and (fx= a.hard-budget-grace b.hard-budget-grace)
                    (fx= a.spin-boundary-grace b.spin-boundary-grace))
             0
             +envelope-grace-obl-bit+))))

;; Fail-closed atomic envelope reload (`POO-2` + `POO-3`):
;; Computes touched obligation subset (`1/4` when only `max-lemma-capsule-bytes` changes!)
;; and discharges it through live `FormalProofKernelCap.` `closePending` when docked.
;; Returns `(values accepted? active-envelope pending-mask recertified?)`.
(def (atomic-reload-dynamic-envelope
       (cur : beyond-transformer-dynamic-envelope)
       (cand : beyond-transformer-dynamic-envelope)
       (discharged-mask : :fixnum := +envelope-full-cert-mask+))
  (if (not (dynamic-envelope-valid? cand))
    (values #f cur 0 #f)
    (let* ((touched    (dynamic-envelope-touched-mask cur cand))
           (pk-active? (if (active-formal-proof-kernel-capability) #t #f))
           (pend-mask  (if pk-active?
                         (formal-proof-kernel-pending-mask +envelope-obl-deps+ touched)
                         touched))
           (prev-cert  (beyond-transformer-dynamic-envelope-cert-mask cur))
           (next-cert  (if pk-active?
                         (formal-proof-kernel-close-pending-mask
                           prev-cert +envelope-full-cert-mask+ pend-mask discharged-mask)
                         (if (and (fx= (fxand prev-cert +envelope-full-cert-mask+) +envelope-full-cert-mask+)
                                  (fx= (fxand discharged-mask pend-mask) pend-mask))
                           +envelope-full-cert-mask+
                           0))))
      (if (not (fx= next-cert +envelope-full-cert-mask+))
        (values #f cur pend-mask #f)
        (using (b cand :- beyond-transformer-dynamic-envelope)
          (values #t
                  (make-beyond-transformer-dynamic-envelope
                    b.max-lemma-capsule-bytes
                    b.spectral-rho-max
                    b.hidden-dim
                    b.hot-shortlist-size
                    b.cold-cluster-count
                    b.hard-budget-grace
                    b.spin-boundary-grace
                    next-cert)
                  pend-mask
                  pk-active?))))))

;; Lock-free `SRFI-230` `atomic-box` cell publishing the live active envelope across SMP cores.
(def (make-live-dynamic-envelope-cell
       (init : beyond-transformer-dynamic-envelope := default-beyond-transformer-dynamic-envelope))
  (unless (dynamic-envelope-valid? init)
    (error "make-live-dynamic-envelope-cell: invalid initial envelope" init))
  (make-atomic-box init))

(def (live-dynamic-envelope-ref cell)
  (atomic-box-ref cell (memory-order acquire)))

(def (live-dynamic-envelope-reload!
       cell
       (cand : beyond-transformer-dynamic-envelope)
       (discharged-mask : :fixnum := +envelope-full-cert-mask+))
  (let* ((cur (atomic-box-ref cell (memory-order acquire))))
    (let-values (((ok? next pend-mask recert?)
                  (atomic-reload-dynamic-envelope cur cand discharged-mask)))
      (when ok?
        (atomic-box-set! cell next (memory-order release)))
      (values ok? next pend-mask recert?))))

;; ============================================================================
;; 3. Reusable `:clan/poo` Mixin Prototypes (`RFC-0014`)
;; ============================================================================
;; Local aliases prevent `:clan/poo` self-slot shadowing (`<CyclicSlot>`).
(def %cm-zero-entropy-span-certified?  zero-entropy-span-certified?)
(def %cm-concept-span-dram-plan        concept-span-dram-plan)
(def %cm-concept-span-dram-bytes-saved concept-span-dram-bytes-saved)
(def %cm-maxwell-demon-hot-certified?  maxwell-demon-hot-certified?)
(def %cm-vocab-quotient-argmax-decide  vocab-quotient-argmax-decide)
(def %cm-vocab-quotient-dram-bytes     vocab-quotient-dram-bytes)
(def %env-dynamic-envelope-valid?      dynamic-envelope-valid?)
(def %env-dynamic-envelope-touched-mask dynamic-envelope-touched-mask)
(def %env-atomic-reload-dynamic-envelope atomic-reload-dynamic-envelope)

(.def ConceptManifoldContractMixin.
  feature-name:                  'multi-rate-concept-manifold-and-vocab-quotient
  zero-ulp-exact?:               #t
  zero-entropy-span-certified?:  %cm-zero-entropy-span-certified?
  concept-span-dram-plan:        %cm-concept-span-dram-plan
  concept-span-dram-bytes-saved: %cm-concept-span-dram-bytes-saved
  maxwell-demon-hot-certified?:  %cm-maxwell-demon-hot-certified?
  vocab-quotient-argmax-decide:  %cm-vocab-quotient-argmax-decide
  vocab-quotient-dram-bytes:     %cm-vocab-quotient-dram-bytes)

(.def BeyondTransformerEnvelopeMixin.
  feature-name:                   'beyond-transformer-dynamic-envelope
  bucket-one-cap-bytes:           +bucket-one-envelope-cap-bytes+
  default-envelope:               default-beyond-transformer-dynamic-envelope
  dynamic-envelope-valid?:        %env-dynamic-envelope-valid?
  dynamic-envelope-touched-mask:  %env-dynamic-envelope-touched-mask
  atomic-reload-dynamic-envelope: %env-atomic-reload-dynamic-envelope)
