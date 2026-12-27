;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/jepa-duplex-world
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Joint-Embedding Continuation-Quotient Collapse, Causal Demand Elimination,
;;; Neuro-Symbolic Discontinuity Closure, and Duplex Preemptive Provenance Firewall.
;;;
;;; Leverages Kontinuum's existing inference-engine components as one unified paradigm:
;;;   - `Std.Contracts` `JointEmbeddingWorldContractMixin.` & `TrainedJepaCartridgeProto.`,
;;;   - `OESTM` & `SRFI-226` Single-Flight (`oestm-single-flight.ss`) for mid-air
;;;     quotient coalescing across lexically divergent continuations (`O(K) -> O(U)`),
;;;   - `SGPT`, `SI-Plasticity` cones & `L0` Epistemic Morphism TLB (`sgpt-plasticity.ss`),
;;;   - `edvm-seq-manifold` `DRed` causal retraction & `IntentMoeResidencyProto.`
;;;     (`manifold-state.ss`, `intent-moe-residency.ss`, `holographic-evolution.ss`),
;;;   - Preemptive Zero-GC `SRFI-226` micro-quanta & 4D Strict Pareto evolution
;;;     (`micro-quantum-pareto-governor.ss`, `shannon-channel-ablation.ss`).
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/JointEmbeddingContinuationQuotientAndDuplexLaw.lean`
;;;   `dev/proofs/quint/beyond_transformer_jepa_duplex_spec.qnt`
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO raw OS mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix force-object)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-cone?
                 si-plasticity-cone-active?
                 si-plasticity-apply-lora-wy-fvec
                 si-plasticity-bank-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        "./oestm-single-flight.ss"
        "./micro-quantum-pareto-governor.ss"
        "./shannon-channel-ablation.ss"
        "./sgpt-plasticity.ss"
        "./holographic-evolution.ss"
        "./manifold-state.ss")

(export
  JepaDuplexWorldRuntimeProto.
  def-typed-duplex-action
  ClickDesktopTargetAction.
  TypeStructuredTextAction.
  EditWorkspaceAstAction.
  ExecutePrivilegedSystemAction.
  default-jepa-duplex-telemetry-sink
  jepa-duplex-world-metrics
  reset-jepa-duplex-world-metrics!
  (struct-out jepa-duplex-world-runtime)
  (struct-out jepa-continuation-branch)
  (struct-out jepa-quotient-batch-receipt)
  (struct-out jepa-step-verdict)
  (struct-out jepa-differential-frame-receipt)
  (struct-out jepa-suspended-actuation)
  (struct-out jepa-actuation-receipt)
  create-jepa-duplex-world-runtime
  jepa-world-attach-cartridge!
  jepa-world-project-latent
  jepa-world-energy-distance-milli
  jepa-world-compute-fwht-lanes
  jepa-world-coalesce-continuations!
  jepa-world-step-or-eliminate!
  jepa-duplex-ingest-differential-frame!
  jepa-duplex-preempt-and-rollback!
  jepa-duplex-dispatch-action!
  jepa-duplex-resume-approved-action!
  jepa-duplex-reject-suspended-action!
  jepa-world-evaluate-pareto-ladder)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. POO Runtime Prototype & Declarative Typed Duplex Action Macro ────────

(.def (JepaDuplexWorldRuntimeProto. self [JointEmbeddingWorldContractMixin.])
  feature-name:        'edvm-jepa-continuation-quotient-and-duplex-runtime
  implementation-name: 'pure-scheme-jepa-quotient-demand-elimination-and-duplex-firewall)

(force-object JepaDuplexWorldRuntimeProto.)

;; High-level Gerbil `defrules` macro synthesizing single-source POO typed
;; deterministic action prototypes (eliminating verbose JSON tool-call decode).
(defrules def-typed-duplex-action ()
  ((_ proto-id action-sym rank-fx span-toks-fx)
   (begin
     (.def proto-id
       action-sort:              'action-sym
       side-effect-rank:         rank-fx
       deterministic-span-toks:  span-toks-fx
       dfa-unique-continuation?: #t
       conditional-entropy-mbits: 0)
     (force-object proto-id))))

(def-typed-duplex-action ClickDesktopTargetAction.      click-desktop-target      1 16)
(def-typed-duplex-action TypeStructuredTextAction.      type-structured-text      1 24)
(def-typed-duplex-action EditWorkspaceAstAction.        edit-workspace-ast        2 32)
(def-typed-duplex-action ExecutePrivilegedSystemAction. execute-privileged-system 3 28)

;; ── 2. Lock-Free 128B `still` Telemetry Sink ────────────────────────────────

(def +jepa-duplex-tel-slots+
  '((quotient-coalesced-followers     . 0)
    (demand-eliminated-waves          . 1)
    (graduated-l0-morphism-hits       . 2)
    (discontinuity-fail-closed-exact  . 3)
    (silent-latent-advances           . 4)
    (coalesced-zero-lmhead-actions    . 5)
    (skipped-stationary-tiles         . 6)
    (preempt-cone-rollbacks           . 7)
    (suspended-approval-continuations . 8)
    (resumed-approved-actuations      . 9)))

(def default-jepa-duplex-telemetry-sink
  (make-still-telemetry-sink
    10
    '(jdw-quotient-coalesced-followers
      jdw-demand-eliminated-waves
      jdw-graduated-l0-morphism-hits
      jdw-discontinuity-fail-closed-exact
      jdw-silent-latent-advances
      jdw-coalesced-zero-lmhead-actions
      jdw-skipped-stationary-tiles
      jdw-preempt-cone-rollbacks
      jdw-suspended-approval-continuations
      jdw-resumed-approved-actuations)))

(def (%jdw-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 10) (fx> delta 0))
    (telemetry-sink-record-slot! default-jepa-duplex-telemetry-sink slot delta))
  (void))

(def (%jdw-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-jepa-duplex-telemetry-sink slot)))
    s))

(def (reset-jepa-duplex-world-metrics!) => :void
  (telemetry-sink-reset! default-jepa-duplex-telemetry-sink)
  (void))

(def (jepa-duplex-world-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%jdw-tel-ref (cdr kv))))
       +jepa-duplex-tel-slots+))

;; ── 3. Typed Runtime Records ────────────────────────────────────────────────

(defstruct jepa-duplex-world-runtime
  ((proto        : :t)
   (sgpt-rt      : sgpt-plasticity-runtime)
   (dma-pool     : linear-dma-staging-pool)
   (oestm        : oestm-bank)
   (holo-rt      : :t)   ;; optional `holographic-evolution-runtime`
   (seq-manifold : :t))  ;; optional `edvm-seq-manifold`
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#jepa-duplex-world-runtime)

(defstruct jepa-continuation-branch
  ((branch-id           : :symbol)
   (first-token-id      : :fixnum)
   (latent-fvec         : :f32vector)
   (plasticity-cone     : :t)
   (causal-support-mask : :integer)
   (wave-bytes          : :fixnum)
   (compute-thunk       : :procedure))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#jepa-continuation-branch)

(defstruct jepa-quotient-batch-receipt
  ((branch-results          : :list)
   (raw-branches            : :fixnum)
   (quotient-waves          : :fixnum)
   (coalesced-followers     : :fixnum)
   (lexically-divergent?    : :boolean)
   (kontinuum-dram-bytes    : :fixnum)
   (radix-prefix-dram-bytes : :fixnum)
   (shannon-gain            : :flonum)
   (single-flight-receipt   : single-flight-batch-receipt))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#jepa-quotient-batch-receipt)

(defstruct jepa-step-verdict
  ((mode             : :symbol)
   (payload          : :t)
   (gpu-wakes        : :fixnum)
   (recomputed-rows  : :fixnum)
   (dram-bytes       : :fixnum)
   (graduated-to-l0? : :boolean)
   (corouting-plan   : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#jepa-step-verdict)

(defstruct jepa-differential-frame-receipt
  ((total-tiles       : :fixnum)
   (dirty-tiles       : :fixnum)
   (skipped-tiles     : :fixnum)
   (dense-frame-bytes : :fixnum)
   (ingested-bytes    : :fixnum)
   (fused-dirty-items : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#jepa-differential-frame-receipt)

(defstruct jepa-suspended-actuation
  ((action-sort       : :symbol)
   (driver-provenance : :symbol)
   (side-effect-rank  : :fixnum)
   (clause-id         : :fixnum)
   (cone-id           : :fixnum)
   (risk-mnats        : :fixnum)
   (resume-k          : :procedure)
   (resolved?         : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#jepa-suspended-actuation)

(defstruct jepa-actuation-receipt
  ((status           : :symbol)
   (discharge-mode   : :symbol)
   (action-sort      : :symbol)
   (dram-bytes       : :fixnum)
   (lmhead-sweeps    : :fixnum)
   (admitted-risk    : :fixnum)
   (payload-or-susp  : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#jepa-actuation-receipt)

;; ── 4. Dual-Mode JEPA Representation Projection & Energy Metric ─────────────

(def (create-jepa-duplex-world-runtime
       (dim : :fixnum := 32)
       (rank : :fixnum := 4)
       proto:        (proto JepaDuplexWorldRuntimeProto.)
       dma-slots:    (dma-slots : :fixnum := 32)
       vertex-cap:   (vertex-cap : :fixnum := 64)
       holo-rt:      (holo-rt #f)
       seq-manifold: (seq-manifold #f))
  => jepa-duplex-world-runtime
  (unless (joint-embedding-world-contract-valid? proto)
    (error "create-jepa-duplex-world-runtime: invalid JointEmbeddingWorldContract" proto))
  (let ((srt (sgpt-plasticity-runtime-create
               dim rank tau-cert-mnats: (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))))
    (when (edvm-seq-manifold? seq-manifold)
      (edvm-manifold-set-l0-tlb! seq-manifold (sgpt-plasticity-runtime-morphism-tlb srt)))
    (make-jepa-duplex-world-runtime
      proto srt
      (linear-dma-pool-create dma-slots)
      (oestm-bank-create vertex-cap (fxmax 1 (fx* dim rank)))
      holo-rt seq-manifold)))

(def (jepa-world-attach-cartridge!
       (rt : jepa-duplex-world-runtime)
       cartridge) => jepa-duplex-world-runtime
  (unless (trained-jepa-cartridge-valid? cartridge)
    (error "jepa-world-attach-cartridge!: invalid TrainedJepaCartridgeContract" cartridge))
  (let ((derived (.mix (.o predictor-mode: 'trained-jepa-cartridge
                           attached-jepa-cartridge: cartridge
                           quotient-energy-radius-milli: (.@ cartridge quotient-radius-milli)
                           lipschitz-error-bound-milli:  (.@ cartridge lipschitz-bound-milli))
                       (jepa-duplex-world-runtime-proto rt))))
    (force-object derived)
    (unless (joint-embedding-world-contract-valid? derived)
      (error "jepa-world-attach-cartridge!: derived prototype failed contract check" derived))
    (set! (jepa-duplex-world-runtime-proto rt) derived)
    rt))

(def (%rms-normalize-fvec (src : :f32vector)) => :f32vector
  (let ((n (f32vector-length src)))
    (if (fx<= n 0)
      (make-f32vector 0 0.0)
      (let lp ((i 0) (ss 0.0))
        (if (fx>= i n)
          (let* ((rms (flsqrt (fl/ ss (fixnum->flonum n))))
                 (inv (if (fl> rms 1.0e-9) (fl/ 1.0 rms) 1.0))
                 (out (make-f32vector n 0.0)))
            (let clp ((j 0))
              (if (fx>= j n)
                out
                (begin
                  (f32vector-set! out j (fl* (f32vector-ref src j) inv))
                  (clp (fx+ j 1))))))
          (let ((x (f32vector-ref src i)))
            (lp (fx+ i 1) (fl+ ss (fl* x x)))))))))

(def (jepa-world-project-latent
       (rt : jepa-duplex-world-runtime)
       (hidden-fvec : :f32vector)
       plasticity-cone: (pcone #f)) => :f32vector
  (let* ((proto (jepa-duplex-world-runtime-proto rt))
         (with-cone (if (and (si-plasticity-cone? pcone)
                             (si-plasticity-cone-active? pcone))
                      (si-plasticity-apply-lora-wy-fvec pcone hidden-fvec hidden-fvec)
                      hidden-fvec)))
    (if (eq? (.@ proto predictor-mode) 'trained-jepa-cartridge)
      (%rms-normalize-fvec
        ((.@ (.@ proto attached-jepa-cartridge) project-latent-fn) with-cone))
      (%rms-normalize-fvec with-cone))))

(def (jepa-world-energy-distance-milli
       (rt : jepa-duplex-world-runtime)
       (z-a : :f32vector)
       (z-b : :f32vector)) => :fixnum
  (let ((proto (jepa-duplex-world-runtime-proto rt)))
    (if (eq? (.@ proto predictor-mode) 'trained-jepa-cartridge)
      ((.@ (.@ proto attached-jepa-cartridge) energy-distance-milli-fn) z-a z-b)
      (let ((n (fxmin (f32vector-length z-a) (f32vector-length z-b))))
        (if (fx<= n 0)
          0
          (let lp ((i 0) (acc 0.0))
            (if (fx>= i n)
              (inexact->exact (flround (fl* 1000.0 (flsqrt (fl/ acc (fixnum->flonum n))))))
              (let ((d (fl- (f32vector-ref z-a i) (f32vector-ref z-b i))))
                (lp (fx+ i 1) (fl+ acc (fl* d d)))))))))))

;; 5-lane sign-sketch compatible with `l0-morphism-tlb` FWHT Hamming distance.
(def (jepa-world-compute-fwht-lanes (z : :f32vector)) => :vector
  (let ((n (f32vector-length z))
        (lanes (make-vector 5 0)))
    (let lp ((i 0))
      (if (fx>= i n)
        lanes
        (let ((lane (fxmodulo i 5))
              (bit  (fxand (fxquotient i 5) 31)))
          (when (fl>= (f32vector-ref z i) 0.0)
            (vector-set! lanes lane
              (fxior (vector-ref lanes lane) (fxarithmetic-shift-left 1 bit))))
          (lp (fx+ i 1)))))))

;; ── 5. Mid-Air `SRFI-226` Continuation Quotient Coalescer ───────────────────

(def (%branches-lexically-divergent? (branches : :list)) => :boolean
  (if (or (null? branches) (null? (cdr branches)))
    #f
    (let ((t0 (jepa-continuation-branch-first-token-id (:- (car branches) jepa-continuation-branch))))
      (let lp ((rest (cdr branches)))
        (cond
          ((null? rest) #f)
          ((not (fx= t0 (jepa-continuation-branch-first-token-id
                          (:- (car rest) jepa-continuation-branch))))
           #t)
          (else (lp (cdr rest))))))))

(def (jepa-world-coalesce-continuations!
       (rt : jepa-duplex-world-runtime)
       (branches : :list)
       span-layers: (span-layers : :fixnum := 40)
       bytes-per-layer-wave: (bytes-per-layer-wave : :fixnum := 65536))
  => jepa-quotient-batch-receipt
  (let* ((proto  (jepa-duplex-world-runtime-proto rt))
         (srt    (jepa-duplex-world-runtime-sgpt-rt rt))
         (p-ep   (si-plasticity-bank-epoch (sgpt-plasticity-runtime-plasticity-bank srt)))
         (d-ep   (sgpt-page-table-rectification-epoch (sgpt-plasticity-runtime-page-table srt)))
         (lex-d? (%branches-lexically-divergent? branches))
         (reps-rev '()) ;; list of `(list class-id proj-z causal-mask)`
         (next-cid 1)
         (sf-reqs-rev '()))
    (let lp ((bs branches))
      (unless (null? bs)
        (let ((b (:- (car bs) jepa-continuation-branch)))
          (using (br b :- jepa-continuation-branch)
            (let* ((pz (jepa-world-project-latent rt br.latent-fvec plasticity-cone: br.plasticity-cone))
                   (matched-cid
                     (let clp ((rs (reverse reps-rev)))
                       (if (null? rs)
                         #f
                         (let* ((entry (car rs))
                                (cid   (:- (car entry) :fixnum))
                                (rz    (:- (cadr entry) :f32vector))
                                (rmask (caddr entry))
                                (edist (jepa-world-energy-distance-milli rt pz rz)))
                           (if (.call proto coalesce-continuations?
                                      edist br.causal-support-mask rmask p-ep p-ep d-ep d-ep)
                             cid
                             (clp (cdr rs)))))))
                   (cid (if matched-cid
                          matched-cid
                          (let ((c next-cid))
                            (set! next-cid (fx+ next-cid 1))
                            (set! reps-rev (cons (list c pz br.causal-support-mask) reps-rev))
                            c)))
                   (pkey (make-epistemic-promise-key
                           cid p-ep d-ep (fxand br.causal-support-mask #x3fffffff))))
              (set! sf-reqs-rev
                (cons (make-single-flight-request
                        br.branch-id pkey br.wave-bytes br.compute-thunk)
                      sf-reqs-rev)))))
        (lp (cdr bs))))
    (let* ((sf-rcpt  (single-flight-run-batch-srfi226!
                       (jepa-duplex-world-runtime-dma-pool rt)
                       (reverse sf-reqs-rev)))
           (raw-k    (length branches))
           (quot-u   (single-flight-batch-receipt-leader-waves sf-rcpt))
           (foll     (single-flight-batch-receipt-coalesced-followers sf-rcpt))
           (kont-b   (continuation-quotient-dram-bytes quot-u span-layers bytes-per-layer-wave))
           (radix-b  (radix-prefix-engine-dram-bytes raw-k quot-u lex-d? span-layers bytes-per-layer-wave))
           (gain     (exact->inexact (.call proto shannon-compression-gain radix-b kont-b))))
      (%jdw-tel! 0 foll)
      (make-jepa-quotient-batch-receipt
        (single-flight-batch-receipt-agent-results sf-rcpt)
        raw-k quot-u foll lex-d? kont-b radix-b gain sf-rcpt))))

;; ── 6. Causal Demand Elimination, Discontinuity Gate & `L0` Self-Acceleration ─

(def (jepa-world-step-or-eliminate!
       (rt : jepa-duplex-world-runtime)
       (subgoal-sym : :symbol)
       (anchor-fvec : :f32vector)
       (current-fvec : :f32vector)
       (compute-thunk : :procedure)
       ascent-constraint-flipped?: (ascent-flipped? : :boolean := #f)
       affected-causal-rows:       (affected-rows : :fixnum := 32)
       affected-clause-ids:        (affected-clause-ids : :list := '())
       requires-surface-emission?: (requires-surface? : :boolean := #t)
       span-tokens:                (span-tokens : :fixnum := 1)
       dfa-unique-continuation?:   (dfa-unique? : :boolean := #f)
       conditional-entropy-mbits:  (cond-entropy-mbits : :fixnum := 400)
       conformal-risk-mnats:       (risk-mnats : :fixnum := 25)
       logit-margin-milli:         (margin-milli : :fixnum := 120)
       backbone-body-bytes:        (backbone-bytes : :fixnum := 32768)
       full-lmhead-bytes:          (lmhead-bytes : :fixnum := 16384)
       hot-quotient-lmhead-bytes:  (hot-lmhead-bytes : :fixnum := 2048)
       cached-anchor-result:       (cached-result #f)
       has-cached-anchor?:         (has-cached? : :boolean := #f)
       graduate-morphism?:         (graduate? : :boolean := #f))
  => jepa-step-verdict
  (let* ((proto  (jepa-duplex-world-runtime-proto rt))
         (srt    (jepa-duplex-world-runtime-sgpt-rt rt))
         (holo   (jepa-duplex-world-runtime-holo-rt rt))
         (z-anc  (jepa-world-project-latent rt anchor-fvec))
         (z-cur  (jepa-world-project-latent rt current-fvec))
         (lanes  (jepa-world-compute-fwht-lanes z-cur))
         (edist  (jepa-world-energy-distance-milli rt z-anc z-cur))
         (radius (:- (.@ proto quotient-energy-radius-milli) :fixnum))
         (tau    (:- (.@ proto tau-cert-mnats-ceiling) :fixnum)))
    ;; 1. Probe `L0` Epistemic Morphism TLB first (`~250 ns`, `0` GPU wakes).
    (let-values (((route-mode l0-res _wakes _pruned _zombies)
                  (sgpt-plasticity-runtime-resolve-or-short-circuit!
                    srt subgoal-sym lanes z-cur z-cur 0 1 1 0.5 4)))
      (cond
        ((and (eq? route-mode 'l0-morphism-hit) (not ascent-flipped?))
         (%jdw-tel! 1 1)
         (%jdw-tel! 2 1)
         (make-jepa-step-verdict 'graduated-l0-morphism-hit l0-res 0 0 0 #t #f))
        ;; 2. Certified JEPA-Ascent Equivalence Cone Demand Elimination (`0` GPU wakes).
        ((and has-cached?
              (.call proto select-discharge-mode
                     #f span-tokens dfa-unique? cond-entropy-mbits
                     edist ascent-flipped? risk-mnats margin-milli)
              (neuro-symbolic-jepa-shortcut-admissible?
                edist radius ascent-flipped? risk-mnats tau
                (:- (.@ proto lipschitz-error-bound-milli) :fixnum) margin-milli))
         (%jdw-tel! 1 1)
         (make-jepa-step-verdict 'eliminated-invariant-cone cached-result 0 0 0 #f #f))
        ;; 3. Novel residual or logical discontinuity: fail-closed selective discharge + Plane-0 co-routing.
        (else
         (let* ((dmode (.call proto select-discharge-mode
                              requires-surface? span-tokens dfa-unique? cond-entropy-mbits
                              edist ascent-flipped? risk-mnats margin-milli))
                (co-plan (if (and (holographic-evolution-runtime? holo)
                                  (pair? affected-clause-ids))
                           (let-values (((_m _p plan)
                                         (holographic-evolution-resolve-and-coroute!
                                           holo affected-clause-ids 4000 800 400)))
                             plan)
                           #f))
                (dram-b (case dmode
                          ((silent-latent-advance)
                           (%jdw-tel! 4 1)
                           backbone-bytes)
                          ((coalesced-zero-lmhead)
                           (%jdw-tel! 5 1)
                           (let-values (((_m b _sk)
                                         (concept-span-dram-plan
                                           (make-concept-span-frame
                                             span-tokens #t 0 backbone-bytes lmhead-bytes))))
                             b))
                          (else
                           (%jdw-tel! 3 1)
                           (fx* (fxmax 1 span-tokens)
                                (fx+ backbone-bytes hot-lmhead-bytes)))))
                (val    (compute-thunk))
                (grad?  (if (and graduate?
                                 (not ascent-flipped?)
                                 (fx<= risk-mnats tau))
                          (begin
                            (sgpt-plasticity-runtime-install-morphism!
                              srt subgoal-sym lanes risk-mnats (lambda (_in) val))
                            #t)
                          #f)))
           (make-jepa-step-verdict
             dmode val 1 (causal-perturbation-recompute-rows #f #f affected-rows)
             dram-b grad? co-plan)))))))

;; ── 7. Duplex Differential Ingress, Preemptive Rollback & Approval Firewall ─

(def (jepa-duplex-ingest-differential-frame!
       (rt : jepa-duplex-world-runtime)
       (tile-deltas : :list)
       (tile-payloads : :list)
       bytes-per-tile: (bytes-per-tile : :fixnum := 4096))
  => jepa-differential-frame-receipt
  (let ((floor (:- (.@ (jepa-duplex-world-runtime-proto rt) tile-fwht-dirty-floor) :fixnum)))
    (let lp ((ds tile-deltas) (ps tile-payloads) (idx 0) (dirty 0) (skip 0) (acc '()))
      (if (or (null? ds) (null? ps))
        (let ((tot (fx+ dirty skip)))
          (%jdw-tel! 6 skip)
          (make-jepa-differential-frame-receipt
            tot dirty skip
            (fx* tot bytes-per-tile)
            (fx* dirty bytes-per-tile)
            (reverse acc)))
        (let ((d (:- (car ds) :fixnum)))
          (if (duplex-differential-tile-admit? d floor)
            (lp (cdr ds) (cdr ps) (fx+ idx 1) (fx+ dirty 1) skip
                (cons (cons idx (car ps)) acc))
            (lp (cdr ds) (cdr ps) (fx+ idx 1) dirty (fx+ skip 1) acc)))))))

;; Preempts an active hydration/planning wave via `SRFI-226` micro-quanta (`0` copied
;; tensor bytes), aborts the speculative `SI-Plasticity` cone (`0` Hessian cross-taint),
;; and retracts only the superseded intent clause via `DRed` while preserving valid
;; visual/environment `EMUU-KV` slabs!
(def (jepa-duplex-preempt-and-rollback!
       (rt : jepa-duplex-world-runtime)
       (src-fvec : :f32vector)
       (dst-fvec : :f32vector)
       (speculative-cone-id : :fixnum)
       (superseded-clause-id : :fixnum)
       (interrupt-handler-thunk : :procedure)
       total-hydration-us: (total-hydration-us : :fixnum := 24000)
       arrival-offset-us:  (arrival-offset-us : :fixnum := 1500))
  (let* ((proto (jepa-duplex-world-runtime-proto rt))
         (srt   (jepa-duplex-world-runtime-sgpt-rt rt))
         (mf    (jepa-duplex-world-runtime-seq-manifold rt))
         (qcfg  (make-micro-quantum-config
                  (:- (.@ proto preemption-quantum-cap-us) :fixnum)
                  5 1800
                  (:- (.@ proto interactive-preempt-slo-us) :fixnum)))
         (mq-rcpt (run-preemptive-micro-quantum-schedule!
                    qcfg src-fvec dst-fvec total-hydration-us arrival-offset-us
                    (lambda ()
                      (sgpt-plasticity-runtime-abort-cone! srt speculative-cone-id)
                      (when (and (edvm-seq-manifold? mf) (fx> superseded-clause-id 0))
                        (edvm-manifold-dred-retract-clause! mf superseded-clause-id))
                      (interrupt-handler-thunk)))))
    (%jdw-tel! 7 1)
    mq-rcpt))

(def (jepa-duplex-dispatch-action!
       (rt : jepa-duplex-world-runtime)
       action-proto
       (driver-provenance : :symbol)
       (actuate-thunk : :procedure)
       explicit-user-grant?: (explicit-grant? : :boolean := #f)
       conformal-risk-mnats: (risk-mnats : :fixnum := 20)
       clause-id:            (clause-id : :fixnum := 0)
       cone-id:              (cone-id : :fixnum := 0)
       backbone-body-bytes:  (backbone-bytes : :fixnum := 16384)
       full-lmhead-bytes:    (lmhead-bytes : :fixnum := 16384))
  => jepa-actuation-receipt
  (let* ((proto   (jepa-duplex-world-runtime-proto rt))
         (asort   (.@ action-proto action-sort))
         (srank   (:- (.@ action-proto side-effect-rank) :fixnum))
         (stoks   (:- (.@ action-proto deterministic-span-toks) :fixnum))
         (tau     (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
         (verdict (.call proto evaluate-actuation-firewall
                         driver-provenance explicit-grant? srank risk-mnats)))
    (let-values (((adm-risk _rem) (shannon-conformal-risk-ledger-admit tau (list risk-mnats))))
      (case verdict
        ((reject-invalid-provenance reject-conformal-risk-breach)
         (make-jepa-actuation-receipt verdict 'blocked asort 0 0 adm-risk #f))
        ((suspend-for-user-approval)
         ;; Capture genuine one-shot `SRFI-226` continuation awaiting explicit user grant!
         (let* ((ptok (make-prompt-token 'jepa-duplex-approval-gate))
                (step (call-with-control-prompt
                        ptok
                        (lambda ()
                          (let ((decision (shift-one-shot-to-control-prompt
                                            ptok (lambda (k _p) (cons 'suspended k)))))
                            (if (eq? decision 'approved)
                              (let-values (((dmode dram-b _sk)
                                            (concept-span-dram-plan
                                              (make-concept-span-frame
                                                stoks #t 0 backbone-bytes lmhead-bytes))))
                                (%jdw-tel! 5 1)
                                (%jdw-tel! 9 1)
                                (make-jepa-actuation-receipt
                                  'executed-after-user-approval dmode asort
                                  dram-b 0 adm-risk (actuate-thunk)))
                              (make-jepa-actuation-receipt
                                'rejected-and-retracted 'aborted asort 0 0 0 #f))))
                        (lambda (x) x))))
           (%jdw-tel! 8 1)
           (make-jepa-actuation-receipt
             'suspended-for-user-approval 'srfi-continuation-parked asort 0 0 adm-risk
             (make-jepa-suspended-actuation
               asort driver-provenance srank clause-id cone-id adm-risk (cdr step) #f))))
        (else
         (let-values (((dmode dram-b _sk)
                       (concept-span-dram-plan
                         (make-concept-span-frame
                           stoks #t 0 backbone-bytes lmhead-bytes))))
           (%jdw-tel! 5 1)
           (make-jepa-actuation-receipt
             'executed dmode asort dram-b 0 adm-risk (actuate-thunk))))))))

(def (jepa-duplex-resume-approved-action!
       (susp : jepa-suspended-actuation)) => jepa-actuation-receipt
  (when (jepa-suspended-actuation-resolved? susp)
    (error "jepa-duplex-resume-approved-action!: one-shot approval continuation already resolved" susp))
  (set! (jepa-suspended-actuation-resolved? susp) #t)
  ((jepa-suspended-actuation-resume-k susp) 'approved))

(def (jepa-duplex-reject-suspended-action!
       (rt : jepa-duplex-world-runtime)
       (susp : jepa-suspended-actuation)) => jepa-actuation-receipt
  (when (jepa-suspended-actuation-resolved? susp)
    (error "jepa-duplex-reject-suspended-action!: one-shot approval continuation already resolved" susp))
  (set! (jepa-suspended-actuation-resolved? susp) #t)
  (let ((srt (jepa-duplex-world-runtime-sgpt-rt rt))
        (mf  (jepa-duplex-world-runtime-seq-manifold rt))
        (cid (jepa-suspended-actuation-cone-id susp))
        (clid (jepa-suspended-actuation-clause-id susp)))
    (when (fx> cid 0)
      (sgpt-plasticity-runtime-abort-cone! srt cid))
    (when (and (edvm-seq-manifold? mf) (fx> clid 0))
      (edvm-manifold-dred-retract-clause! mf clid))
    ((jepa-suspended-actuation-resume-k susp) 'rejected)))

;; ── 8. Four-Dimensional Strict Pareto Cumulative Shannon Ablation Ladder ────

(def (jepa-world-evaluate-pareto-ladder
       (proto JepaDuplexWorldRuntimeProto.)
       raw-branches:       (raw-branches : :fixnum := 16)
       quotient-classes:   (quotient-classes : :fixnum := 2)
       span-tokens:        (span-tokens : :fixnum := 16)
       backbone-bytes:     (backbone-bytes : :fixnum := 65536)
       full-lmhead-bytes:  (full-lmhead-bytes : :fixnum := 32768)
       monolithic-wait-us: (mono-wait-us : :fixnum := 48000)) => :list
  (let* ((b0 (fx* raw-branches (fx* span-tokens (fx+ backbone-bytes full-lmhead-bytes))))
         (b1 (fx* raw-branches backbone-bytes))
         (b2 (fx* quotient-classes backbone-bytes))
         (b3 (fxquotient backbone-bytes 4))
         (q-wait (fx+ (:- (.@ proto preemption-quantum-cap-us) :fixnum) 5))
         (mk-row
           (lambda (tier-sym phys-b wait-us risk-mn)
             (let* ((gain (exact->inexact (.call proto shannon-compression-gain b0 phys-b)))
                    (cost (:- (.call proto shannon-source-channel-cost phys-b 0) :fixnum))
                    (en   (fx+ (fxquotient cost 1024) (fx* wait-us 2)))
                    (cvec (make-evolution-cost-vector #t wait-us phys-b en risk-mn)))
               (make-shannon-ablation-row tier-sym #t phys-b gain wait-us en risk-mn 4 cvec)))))
    (list (mk-row 'one-dim-token-radix-baseline       b0 mono-wait-us 90)
          (mk-row 'selective-poo-grammar-collapse     b1 (fxquotient mono-wait-us 2) 65)
          (mk-row 'srfi-jepa-quotient-coalescing      b2 q-wait 40)
          (mk-row 'jepa-dred-l0-morphism-graduation   b3 (fxquotient q-wait 2) 20))))
