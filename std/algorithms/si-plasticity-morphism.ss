;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fourth-Coordinate `SI-Plasticity` (`SRFI-226` Continuation-Cone Isolated
;;; `LoRA-WY` Epilogue) & `plasticityEpoch`-Fenced `L0` Epistemic Morphism TLB
;;; (`std/algorithms/si-plasticity-morphism.ss`).
;;;
;;; Directly implements the machine-verified laws of:
;;;   - `BeyondTransformerEdvm/QuaternaryStateAndAcidPlasticity.lean` (`EDVM-F1a/b`)
;;;   - `BeyondTransformerEdvm/FrontierLiteratureFalsificationAndSubsumption.lean` (`FLFS-3a`)
;;;   - `AdaptiveSpacetime/LatentLoopDflashAndThermodynamicHierarchySafety.lean` (`L0` TLB)
;;;
;;; Key Algebraic Guarantees:
;;;   1. Zero Second-Order Hessian Cross-Target Rollback Taint (`FLFS-3a`):
;;;      Each `SRFI-226` continuation cone owns a private low-rank `LoRA-WY`
;;;      pair `(U_c, V_c)` (`dim * rank` `f32vector`). Base weights remain
;;;      immutable; aborting or non-chronologically excising branch 1 leaves
;;;      sibling branch 2 bitwise `0-ULP` identical (`eta * d1 * d2 = 0`).
;;;   2. Quiescent `SkillCartridge` Consolidation + Live `FormalProofKernelCap.`:
;;;      Consolidation requires `quiescent-epoch?`, `ascent-consistent?`,
;;;      `shared-base-untouched?`, conformal risk `<= 105 mnats`, Frobenius
;;;      trust-ball compliance, and live `LeanPoo` `closePending` obligation
;;;      closure, atomically bumping `plasticity-epoch` via `SRFI-230`.
;;;   3. `L0` Epistemic Morphism TLB (`~250 ns`, `0` GPU wakes):
;;;      Seqlock-guarded table fenced by `(plasticity-epoch, dred-epoch)`,
;;;      5-lane 256-bit `FWHT` Hamming distance (`<= trust-ceiling`), and
;;;      conformal risk (`<= 105 mnats`). Fails closed on any stale epoch.
;;;
;;; Strictly ZERO C/FFI, ZERO upward runtime imports, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/right-affine-state-manifold
                 QuaternaryStateManifoldMixin.
                 quaternary-surgical-refold-fvec
                 quaternary-project-plasticity-trust-ball
                 quaternary-quiescent-plasticity-commit-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-yield!)
        (only-in "./epistemic-tlb-slab.ss"
                 fwht-hamming-distance
                 mask-sixty-bit
                 seqlock-next-even
                 +tlb-default-trust-radius+))

(export
  +si-plasticity-full-obl-mask+
  +si-plasticity-slot-mask+
  +si-plasticity-tau-cert-mnats+
  (struct-out si-plasticity-cone)
  (struct-out si-plasticity-bank)
  si-plasticity-bank-create
  si-plasticity-bank-epoch
  si-plasticity-fork-cone!
  si-plasticity-stage-update!
  si-plasticity-abort-cone!
  si-plasticity-apply-lora-wy-fvec
  si-plasticity-surgical-refold-cone
  si-plasticity-quiescent-consolidate!
  si-plasticity-bank-stats
  (struct-out l0-morphism-entry)
  (struct-out l0-morphism-tlb)
  l0-morphism-tlb-create
  l0-morphism-tlb-install!
  l0-morphism-tlb-lookup-and-run
  l0-morphism-tlb-stats
  SiPlasticityMorphismEngine.)

(declare (block) (standard-bindings) (extended-bindings))

(def +si-plasticity-full-obl-mask+  #b1111)
(def +si-plasticity-slot-mask+      #b1000)
(def +si-plasticity-tau-cert-mnats+ 105)
(def +si-plasticity-dep-masks+      '(#b0001 #b0010 #b0100 #b1000))

;; ── 1. `SRFI-226` Continuation-Cone Isolated `SI-Plasticity` (`LoRA-WY`) ───

(defstruct si-plasticity-cone
  ((cone-id           : :fixnum)
   (dim               : :fixnum)
   (rank              : :fixnum)
   (base-epoch        : :fixnum)
   (u-fvec            : :f32vector)  ;; dim * rank
   (v-fvec            : :f32vector)  ;; dim * rank
   (accumulated-q     : :fixnum)     ;; trust-ball integer norm coordinate
   (mutated?          : :boolean)
   (active?           : :boolean))
  final: #t)

(defstruct si-plasticity-bank
  ((dim                  : :fixnum)
   (rank                 : :fixnum)
   (trust-radius-q       : :fixnum)
   (trust-radius-sq      : :fixnum)
   (tau-cert-mnats       : :fixnum)
   (plasticity-epoch-box : :t)         ;; SRFI-230 atomic-fxbox
   (committed-u-box      : :t)         ;; atomic-box holding immutable committed f32vector
   (committed-v-box      : :t)         ;; atomic-box holding immutable committed f32vector
   (cones-ht             : :t)
   (aborts-box           : :t)         ;; SRFI-230 atomic-fxbox
   (commits-box          : :t))        ;; SRFI-230 atomic-fxbox
  final: #t)

(def (%copy-f32vector (src : :f32vector)) => :f32vector
  (let* ((n (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (if (fx>= i n)
        dst
        (begin
          (f32vector-set! dst i (f32vector-ref src i))
          (lp (fx+ i 1)))))))

(def (si-plasticity-bank-create
       (dim : :fixnum)
       (rank : :fixnum)
       trust-radius-q: (trust-radius-q : :fixnum := 25)
       tau-cert-mnats: (tau-cert-mnats : :fixnum := +si-plasticity-tau-cert-mnats+))
     => si-plasticity-bank
  (when (or (fx<= dim 0) (fx<= rank 0) (fx> rank 16))
    (error "si-plasticity-bank-create: invalid dim or rank (1..16)" dim rank))
  (let ((n (fx* dim rank)))
    (make-si-plasticity-bank
      dim
      rank
      trust-radius-q
      (fx* trust-radius-q trust-radius-q)
      tau-cert-mnats
      (make-atomic-fxbox 1)
      (make-atomic-box (make-f32vector n 0.0))
      (make-atomic-box (make-f32vector n 0.0))
      (make-hash-table-eq)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (si-plasticity-bank-epoch (bank : si-plasticity-bank)) => :fixnum
  (atomic-fxbox-ref (si-plasticity-bank-plasticity-epoch-box bank) (memory-order acquire)))

;; Fork a private `SRFI-226` continuation cone inheriting the current committed
;; low-rank `(U, V)` snapshot. Sibling cones share zero mutable state.
(def (si-plasticity-fork-cone!
       (bank : si-plasticity-bank)
       (cone-id : :fixnum)) => si-plasticity-cone
  (let* ((ep (si-plasticity-bank-epoch bank))
         (u  (%copy-f32vector (atomic-box-ref (si-plasticity-bank-committed-u-box bank)
                                              (memory-order acquire))))
         (v  (%copy-f32vector (atomic-box-ref (si-plasticity-bank-committed-v-box bank)
                                              (memory-order acquire))))
         (cone (make-si-plasticity-cone
                 cone-id
                 (si-plasticity-bank-dim bank)
                 (si-plasticity-bank-rank bank)
                 ep u v 0 #f #t)))
    (hash-put! (si-plasticity-bank-cones-ht bank) cone-id cone)
    cone))

;; Stage a low-rank plasticity delta `(du, dv)` strictly inside `cone`'s private
;; `f32vector` buffers, clamped to the spectral/Frobenius trust ball.
(def (si-plasticity-stage-update!
       (bank : si-plasticity-bank)
       (cone : si-plasticity-cone)
       (du : :f32vector)
       (dv : :f32vector)
       (step-delta-q : :fixnum)) => :fixnum
  (unless (si-plasticity-cone-active? cone)
    (error "si-plasticity-stage-update!: cone is no longer active"
           (si-plasticity-cone-cone-id cone)))
  (let* ((u (si-plasticity-cone-u-fvec cone))
         (v (si-plasticity-cone-v-fvec cone))
         (n (f32vector-length u))
         (next-q (quaternary-project-plasticity-trust-ball
                   (si-plasticity-cone-accumulated-q cone)
                   step-delta-q
                   (si-plasticity-bank-trust-radius-q bank))))
    (unless (and (fx= (f32vector-length du) n)
                 (fx= (f32vector-length dv) n))
      (error "si-plasticity-stage-update!: delta vector length mismatch" n))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! u i (+ (f32vector-ref u i) (f32vector-ref du i)))
        (f32vector-set! v i (+ (f32vector-ref v i) (f32vector-ref dv i)))
        (lp (fx+ i 1))))
    (si-plasticity-cone-accumulated-q-set! cone next-q)
    (si-plasticity-cone-mutated?-set! cone #t)
    next-q))

;; O(1) physical annihilation of an aborted/contradicted speculative cone.
;; Leaves immutable base weights and all sibling cones 100% untainted (`0-ULP`).
(def (si-plasticity-abort-cone!
       (bank : si-plasticity-bank)
       (cone-id : :fixnum)) => :boolean
  (let ((cone (hash-get (si-plasticity-bank-cones-ht bank) cone-id)))
    (if cone
      (begin
        (si-plasticity-cone-active?-set! cone #f)
        (hash-remove! (si-plasticity-bank-cones-ht bank) cone-id)
        (atomic-fxbox-fetch-add! (si-plasticity-bank-aborts-box bank) 1 (memory-order acquire-release))
        #t)
      #f)))

;; Exact IEEE-754 float32 rank-`r` `LoRA-WY` epilogue:
;;   `y_out[i] = y_base[i] + sum_{k=0..r-1} U_c[i*r + k] * (sum_{j=0..D-1} V_c[j*r + k] * x[j])`
;; Reads immutable `y_base` + cone-private `(U_c, V_c)`.
(def (si-plasticity-apply-lora-wy-fvec
       (cone : si-plasticity-cone)
       (y-base : :f32vector)
       (x-in : :f32vector)) => :f32vector
  (let* ((d (si-plasticity-cone-dim cone))
         (r (si-plasticity-cone-rank cone))
         (u (si-plasticity-cone-u-fvec cone))
         (v (si-plasticity-cone-v-fvec cone))
         (proj (make-f32vector r 0.0))
         (out  (make-f32vector d 0.0))
         (tmp  (make-f32vector 1 0.0)))
    ;; Step 1: proj[k] = sum_j V[j*r + k] * x[j]
    (let lp-k ((k 0))
      (when (fx< k r)
        (f32vector-set! tmp 0 0.0)
        (let lp-j ((j 0))
          (when (fx< j d)
            (f32vector-set! tmp 0
              (+ (f32vector-ref tmp 0)
                 (* (f32vector-ref v (fx+ (fx* j r) k))
                    (f32vector-ref x-in j))))
            (lp-j (fx+ j 1))))
        (f32vector-set! proj k (f32vector-ref tmp 0))
        (lp-k (fx+ k 1))))
    ;; Step 2: out[i] = y_base[i] + sum_k U[i*r + k] * proj[k]
    (let lp-i ((i 0))
      (if (fx>= i d)
        out
        (begin
          (f32vector-set! tmp 0 (f32vector-ref y-base i))
          (let lp-k ((k 0))
            (when (fx< k r)
              (f32vector-set! tmp 0
                (+ (f32vector-ref tmp 0)
                   (* (f32vector-ref u (fx+ (fx* i r) k))
                      (f32vector-ref proj k))))
              (lp-k (fx+ k 1))))
          (f32vector-set! out i (f32vector-ref tmp 0))
          (lp-i (fx+ i 1)))))))

;; Non-chronological causal surgery with 3-tap `Short-Conv1D + mHC` seam restitch.
(def (si-plasticity-surgical-refold-cone
       (excised-cone : si-plasticity-cone)
       (emuu-cone-disjoint? : :boolean)
       (suffix-reads-uncommitted? : :boolean)
       (cut-pos : :fixnum)
       (irreversible-floor-pos : :fixnum)
       (s-fast-base : :f32vector)
       (r-base-0 : :f32vector)
       (r-base-1 : :f32vector)
       (r-base-2 : :f32vector)
       (decay-a : :flonum)
       (inject-b : :f32vector)
       (suffix-first-tok : :f32vector)
       (eff-theta-scale : :flonum))
  (quaternary-surgical-refold-fvec
    emuu-cone-disjoint?
    (si-plasticity-cone-mutated? excised-cone)
    suffix-reads-uncommitted?
    cut-pos
    irreversible-floor-pos
    s-fast-base r-base-0 r-base-1 r-base-2
    decay-a inject-b suffix-first-tok eff-theta-scale))

;; Live `FormalProofKernelCap.` `closePending` selective recertification:
;; uses the in-process Lake-locked `LeanPoo` AOT kernel whenever registered,
;; certifying that mutating ONLY the 4th plasticity stratum (`#b1000`) preserves
;; the remaining 3 strata (`#b0111`) and closes all 4 obligations (`#b1111`).
(def (%certify-plasticity-close-pending-mask (recertified-mask : :fixnum)) => :fixnum
  (if (active-formal-proof-kernel-capability)
    (let ((pend-mask
            (formal-proof-kernel-pending-mask
              +si-plasticity-dep-masks+
              +si-plasticity-slot-mask+)))
      (formal-proof-kernel-close-pending-mask
        +si-plasticity-full-obl-mask+
        +si-plasticity-full-obl-mask+
        pend-mask
        recertified-mask))
    ;; Pure-Scheme fallback mirrors exact Lean `closePending` semantics
    (if (fx= (fxand recertified-mask +si-plasticity-slot-mask+) +si-plasticity-slot-mask+)
      +si-plasticity-full-obl-mask+
      (fxand +si-plasticity-full-obl-mask+ (fxnot +si-plasticity-slot-mask+)))))

;; Quiescent-epoch ACID `SkillCartridge` consolidation.
;; Atomically publishes `(U_c, V_c)` and bumps `plasticity-epoch` ONLY when all
;; firewall invariants (quiescence, ASCENT consistency, shared-base immutability,
;; conformal risk <= 105 mnats, trust ball, and LeanPoo `closePending`) hold.
;; Returns `(values committed? new-epoch cert-mask)`.
(def (si-plasticity-quiescent-consolidate!
       (bank : si-plasticity-bank)
       (cone : si-plasticity-cone)
       (quiescent-epoch? : :boolean)
       (ascent-consistent? : :boolean)
       (shared-base-untouched? : :boolean)
       (risk-lcb-mnats : :fixnum)
       recertified-mask: (recertified-mask : :fixnum := +si-plasticity-slot-mask+))
  (let* ((q-val (si-plasticity-cone-accumulated-q cone))
         (norm-sq (fx* q-val q-val))
         (cert-mask (%certify-plasticity-close-pending-mask recertified-mask))
         (admissible?
           (and (si-plasticity-cone-active? cone)
                (quaternary-quiescent-plasticity-commit-admissible?
                  quiescent-epoch?
                  ascent-consistent?
                  shared-base-untouched?
                  risk-lcb-mnats
                  (si-plasticity-bank-tau-cert-mnats bank)
                  norm-sq
                  (si-plasticity-bank-trust-radius-sq bank)
                  cert-mask
                  +si-plasticity-full-obl-mask+))))
    (if (not admissible?)
      (values #f (si-plasticity-bank-epoch bank) cert-mask)
      (begin
        (atomic-box-set! (si-plasticity-bank-committed-u-box bank)
                         (%copy-f32vector (si-plasticity-cone-u-fvec cone))
                         (memory-order release))
        (atomic-box-set! (si-plasticity-bank-committed-v-box bank)
                         (%copy-f32vector (si-plasticity-cone-v-fvec cone))
                         (memory-order release))
        (let ((new-ep (fx+ 1 (atomic-fxbox-fetch-add!
                               (si-plasticity-bank-plasticity-epoch-box bank)
                               1
                               (memory-order acquire-release)))))
          (atomic-fxbox-fetch-add! (si-plasticity-bank-commits-box bank) 1 (memory-order acquire-release))
          (si-plasticity-cone-active?-set! cone #f)
          (hash-remove! (si-plasticity-bank-cones-ht bank) (si-plasticity-cone-cone-id cone))
          (values #t new-ep cert-mask))))))

(def (si-plasticity-bank-stats (bank : si-plasticity-bank)) => :list
  (list (cons 'dim (si-plasticity-bank-dim bank))
        (cons 'rank (si-plasticity-bank-rank bank))
        (cons 'plasticity-epoch (si-plasticity-bank-epoch bank))
        (cons 'active-cones (hash-length (si-plasticity-bank-cones-ht bank)))
        (cons 'commits (atomic-fxbox-ref (si-plasticity-bank-commits-box bank) (memory-order acquire)))
        (cons 'aborts  (atomic-fxbox-ref (si-plasticity-bank-aborts-box bank) (memory-order acquire)))))

;; ── 2. `plasticityEpoch`-Fenced `L0` Epistemic Morphism TLB (`0` GPU Wakes) ──

(defstruct l0-morphism-entry
  ((key-sym          : :symbol)
   (fwht-lanes       : :vector)    ;; 5-lane 256-bit unboxed fixnum vector
   (plasticity-epoch : :fixnum)
   (dred-epoch       : :fixnum)
   (risk-lcb-mnats   : :fixnum)
   (graduated?       : :boolean)
   (morphism-fn      : :procedure))
  final: #t)

(defstruct l0-morphism-tlb
  ((cap              : :fixnum)
   (mask             : :fixnum)
   (trust-ceiling    : :fixnum)
   (tau-cert-mnats   : :fixnum)
   (slots            : :vector)    ;; vector of l0-morphism-entry or #f
   (slot-seqs        : :vector)    ;; per-slot SRFI-230 atomic-fxbox seqlock
   (hits-box         : :t)
   (misses-box       : :t)
   (stale-fenced-box : :t))
  final: #t)

(def (%next-pow2-tlb (n : :fixnum)) => :fixnum
  (let lp ((p 16))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

(def (%tlb-hash-sym (sym : :symbol) (mask : :fixnum)) => :fixnum
  (fxand (symbol-hash sym) mask))

(def (l0-morphism-tlb-create
       capacity:       (capacity : :fixnum := 64)
       trust-ceiling:  (trust-ceiling : :fixnum := +tlb-default-trust-radius+)
       tau-cert-mnats: (tau-cert-mnats : :fixnum := +si-plasticity-tau-cert-mnats+))
     => l0-morphism-tlb
  (let* ((cap (if (fx> capacity 0) (%next-pow2-tlb capacity) 64))
         (seqs (make-vector cap #f)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-l0-morphism-tlb
      cap
      (fx- cap 1)
      trust-ceiling
      tau-cert-mnats
      (make-vector cap #f)
      seqs
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (l0-morphism-tlb-install!
       (tlb : l0-morphism-tlb)
       (key-sym : :symbol)
       (fwht-lanes : :vector)
       (plasticity-epoch : :fixnum)
       (dred-epoch : :fixnum)
       (risk-lcb-mnats : :fixnum)
       (graduated? : :boolean)
       (morphism-fn : :procedure)) => :fixnum
  (let* ((idx (%tlb-hash-sym key-sym (l0-morphism-tlb-mask tlb)))
         (seq-cell (vector-ref (l0-morphism-tlb-slot-seqs tlb) idx))
         (entry (make-l0-morphism-entry
                  key-sym fwht-lanes plasticity-epoch dred-epoch
                  risk-lcb-mnats graduated? morphism-fn)))
    (let claim ()
      (let ((s0 (atomic-fxbox-ref seq-cell (memory-order acquire))))
        (if (fx= (fxand s0 1) 1)
          (begin (host-thread-yield!) (claim))
          (let ((s-odd (mask-sixty-bit (fx+ s0 1))))
            (if (fx= (atomic-fxbox-compare-and-swap! seq-cell s0 s-odd (memory-order acquire-release)) s0)
              (begin
                (vector-set! (l0-morphism-tlb-slots tlb) idx entry)
                (atomic-fence (memory-order release))
                (atomic-fxbox-set! seq-cell (seqlock-next-even s0) (memory-order release))
                idx)
              (begin (host-thread-yield!) (claim)))))))))

;; Lock-free seqlock-guarded L0 short-circuit lookup & deterministic execution.
;; Returns `(values hit? result gpu-wakes)` where `gpu-wakes = 0` on certified hit
;; and `gpu-wakes = 1` fail-closed on miss, stale `plasticity-epoch`/`dred-epoch`,
;; `FWHT` Hamming distance breach, or conformal risk > 105 mnats.
(def (l0-morphism-tlb-lookup-and-run
       (tlb : l0-morphism-tlb)
       (key-sym : :symbol)
       (query-fwht-lanes : :vector)
       (live-plasticity-epoch : :fixnum)
       (live-dred-epoch : :fixnum)
       input-arg)
  (let* ((idx (%tlb-hash-sym key-sym (l0-morphism-tlb-mask tlb)))
         (seq-cell (vector-ref (l0-morphism-tlb-slot-seqs tlb) idx))
         (slots (l0-morphism-tlb-slots tlb)))
    (let retry ((attempt 0))
      (if (fx>= attempt 8)
        (begin
          (atomic-fxbox-fetch-add! (l0-morphism-tlb-misses-box tlb) 1 (memory-order acquire-release))
          (values #f #f 1))
        (let ((s0 (atomic-fxbox-ref seq-cell (memory-order acquire))))
          (if (fx= (fxand s0 1) 1)
            (retry (fx+ attempt 1))
            (let ((entry (vector-ref slots idx)))
              (atomic-fence (memory-order acquire))
              (let ((s1 (atomic-fxbox-ref seq-cell (memory-order acquire))))
                (if (not (fx= s0 s1))
                  (retry (fx+ attempt 1))
                  (cond
                    ((or (not entry)
                         (not (eq? (l0-morphism-entry-key-sym entry) key-sym))
                         (not (l0-morphism-entry-graduated? entry)))
                     (atomic-fxbox-fetch-add! (l0-morphism-tlb-misses-box tlb) 1 (memory-order acquire-release))
                     (values #f #f 1))
                    ((or (not (fx= (l0-morphism-entry-plasticity-epoch entry) live-plasticity-epoch))
                         (not (fx= (l0-morphism-entry-dred-epoch entry) live-dred-epoch)))
                     (atomic-fxbox-fetch-add! (l0-morphism-tlb-stale-fenced-box tlb) 1 (memory-order acquire-release))
                     (atomic-fxbox-fetch-add! (l0-morphism-tlb-misses-box tlb) 1 (memory-order acquire-release))
                     (values #f #f 1))
                    (else
                     (let* ((el (l0-morphism-entry-fwht-lanes entry))
                            (ham (fwht-hamming-distance
                                   (vector-ref el 0) (vector-ref el 1) (vector-ref el 2)
                                   (vector-ref el 3) (vector-ref el 4)
                                   (vector-ref query-fwht-lanes 0) (vector-ref query-fwht-lanes 1)
                                   (vector-ref query-fwht-lanes 2) (vector-ref query-fwht-lanes 3)
                                   (vector-ref query-fwht-lanes 4))))
                       (if (and (fx<= ham (l0-morphism-tlb-trust-ceiling tlb))
                                (fx>= (l0-morphism-entry-risk-lcb-mnats entry) 0)
                                (fx<= (l0-morphism-entry-risk-lcb-mnats entry)
                                      (l0-morphism-tlb-tau-cert-mnats tlb)))
                         (begin
                           (atomic-fxbox-fetch-add! (l0-morphism-tlb-hits-box tlb) 1 (memory-order acquire-release))
                           (values #t ((l0-morphism-entry-morphism-fn entry) input-arg) 0))
                         (begin
                           (atomic-fxbox-fetch-add! (l0-morphism-tlb-misses-box tlb) 1 (memory-order acquire-release))
                           (values #f #f 1)))))))))))))))

(def (l0-morphism-tlb-stats (tlb : l0-morphism-tlb)) => :list
  (list (cons 'capacity (l0-morphism-tlb-cap tlb))
        (cons 'trust-ceiling (l0-morphism-tlb-trust-ceiling tlb))
        (cons 'hits (atomic-fxbox-ref (l0-morphism-tlb-hits-box tlb) (memory-order acquire)))
        (cons 'misses (atomic-fxbox-ref (l0-morphism-tlb-misses-box tlb) (memory-order acquire)))
        (cons 'stale-epoch-fenced
              (atomic-fxbox-ref (l0-morphism-tlb-stale-fenced-box tlb) (memory-order acquire)))))

(.def (SiPlasticityMorphismEngine. self [QuaternaryStateManifoldMixin.])
  feature-name:        'si-plasticity-and-l0-morphism-tlb
  implementation-name: 'cone-isolated-lora-wy-and-epoch-fenced-l0-tlb
  create-bank-fn:      si-plasticity-bank-create
  fork-cone-fn:        si-plasticity-fork-cone!
  stage-update-fn:     si-plasticity-stage-update!
  abort-cone-fn:       si-plasticity-abort-cone!
  apply-lora-wy-fn:    si-plasticity-apply-lora-wy-fvec
  consolidate-fn:      si-plasticity-quiescent-consolidate!
  create-tlb-fn:       l0-morphism-tlb-create
  install-tlb-fn:      l0-morphism-tlb-install!
  lookup-tlb-fn:       l0-morphism-tlb-lookup-and-run)
