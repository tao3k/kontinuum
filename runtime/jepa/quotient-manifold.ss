;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/quotient-manifold
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Dual-Mode Latent Representation Projection (`Ordered-Spine + SI-Plasticity`
;;; default + pluggable `TrainedJepaCartridgeProto.`), Energy-Ball Metric,
;;; 5-Lane `FWHT` Sign-Sketch, and `SRFI-226` One-Shot Continuation Quotient
;;; Single-Flight Coalescer (`O(K) -> O(U)` across lexically divergent first tokens).
;;;
;;; Strictly depends ONLY downward on `std/*` (ZERO sibling `runtime/*` imports,
;;; ZERO `server/` imports, ZERO C/FFI, ZERO raw OS mutexes).

(import (only-in :clan/poo/object .def .o .@ .call .mix force-object)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-cone?
                 si-plasticity-cone-active?
                 si-plasticity-bank-create
                 si-plasticity-bank-epoch
                 si-plasticity-apply-lora-wy-fvec
                 l0-morphism-tlb-create)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-create
                 sgpt-page-table-rectification-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
                 holo-index-create)
        (only-in :tao3k/kontinuum/std/algorithms/still-ring-slab
                 still-byte-ring-create)
        "./types.ss")

(export
  JepaWorldFrameworkProto.
  JepaTelemetryCollector.
  default-jepa-telemetry-sink
  jepa-record-telemetry!
  jepa-framework-metrics
  reset-jepa-framework-metrics!
  create-jepa-world-runtime
  jepa-world-attach-cartridge!
  jepa-world-attach-dred-hook!
  jepa-world-attach-provenance-engine!
  jepa-world-project-latent
  jepa-world-energy-distance-milli
  jepa-world-compute-fwht-lanes
  jepa-world-compute-universal-fwht-lanes
  jepa-world-coalesce-continuations!
  jepa-world-coalesce-staged-continuations!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. POO Framework Prototype & 128B Immortal `still` Telemetry Collector ──

(.def (JepaWorldFrameworkProto. self [JointEmbeddingWorldContractMixin.])
  feature-name:        'jepa-continuation-quotient-and-duplex-framework
  implementation-name: 'pure-scheme-jepa-quotient-demand-elimination-and-duplex-firewall)

(force-object JepaWorldFrameworkProto.)

(def +jepa-tel-slots+
  '((quotient-coalesced-followers     . 0)
    (demand-eliminated-waves          . 1)
    (graduated-l0-morphism-hits       . 2)
    (discontinuity-fail-closed-exact  . 3)
    (silent-latent-advances           . 4)
    (coalesced-zero-lmhead-actions    . 5)
    (skipped-stationary-tiles         . 6)
    (preempt-cone-rollbacks           . 7)
    (suspended-approval-continuations . 8)
    (resumed-approved-actuations      . 9)
    (staged-saved-layer-executions    . 10)
    (synthesized-poo-grammars         . 11)
    (pareto-evolutions-committed      . 12)
    (multi-hop-taint-interceptions    . 13)
    (multi-horizon-cem-rollout-steps  . 14)
    (multi-horizon-drift-truncations  . 15)
    (hjepa-macro-waypoint-plans       . 16)
    (cone-plasticity-adaptations      . 17)
    (cone-plasticity-consolidations   . 18)
    (universal-subgoal-capsules       . 19)))

(def default-jepa-telemetry-sink
  (make-still-telemetry-sink
    20
    '(jepa-quotient-coalesced-followers
      jepa-demand-eliminated-waves
      jepa-graduated-l0-morphism-hits
      jepa-discontinuity-fail-closed-exact
      jepa-silent-latent-advances
      jepa-coalesced-zero-lmhead-actions
      jepa-skipped-stationary-tiles
      jepa-preempt-cone-rollbacks
      jepa-suspended-approval-continuations
      jepa-resumed-approved-actuations
      jepa-staged-saved-layer-executions
      jepa-synthesized-poo-grammars
      jepa-pareto-evolutions-committed
      jepa-multi-hop-taint-interceptions
      jepa-multi-horizon-cem-rollout-steps
      jepa-multi-horizon-drift-truncations
      jepa-hjepa-macro-waypoint-plans
      jepa-cone-plasticity-adaptations
      jepa-cone-plasticity-consolidations
      jepa-universal-subgoal-capsules)))

(.def (JepaTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'jepa-framework-telemetry
  implementation-name: 'still-slab-backed-jepa-quotient-and-duplex-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-jepa-telemetry-sink)

(force-object JepaTelemetryCollector.)

(def (jepa-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 20) (fx> delta 0))
    (telemetry-sink-record-slot! default-jepa-telemetry-sink slot delta))
  (void))

(def (%jepa-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-jepa-telemetry-sink slot)))
    s))

(def (reset-jepa-framework-metrics!) => :void
  (telemetry-sink-reset! default-jepa-telemetry-sink)
  (void))

(def (jepa-framework-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%jepa-tel-ref (cdr kv))))
       +jepa-tel-slots+))

;; ── 2. Independent Runtime Factory & Hot-Pluggable Cartridge Attachment ─────

(def (create-jepa-world-runtime
       (dim : :fixnum := 32)
       (rank : :fixnum := 4)
       proto:             (proto JepaWorldFrameworkProto.)
       tlb-capacity:      (tlb-cap : :fixnum := 64)
       base-core-slots:   (base-core : :fixnum := 4)
       total-s2-slots:    (total-s2 : :fixnum := 16)
       ring-slots:        (ring-slots : :fixnum := 256)
       ring-tile-bytes:   (ring-tile-bytes : :fixnum := 256)
       holo-index:        (holo-opt #f)
       provenance-engine: (prov-opt #f)
       dred-retract-hook: (dred-hook #f))
  => jepa-world-runtime
  (unless (joint-embedding-world-contract-valid? proto)
    (error "create-jepa-world-runtime: invalid JointEmbeddingWorldContract" proto))
  (let* ((tau    (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
         (pbank  (si-plasticity-bank-create dim rank tau-cert-mnats: tau))
         (ptbl   (sgpt-page-table-create dim))
         (tlb    (l0-morphism-tlb-create capacity: tlb-cap tau-cert-mnats: tau))
         (holo   (or holo-opt (holo-index-create 1 (si-plasticity-bank-epoch pbank) base-core total-s2)))
         (pay-sz (fxmax 32 ring-tile-bytes))
         (ring   (still-byte-ring-create ring-slots pay-sz))
         (tx-s   (##still-copy (make-u8vector pay-sz 0)))
         (rx-s   (##still-copy (make-u8vector pay-sz 0))))
    (make-jepa-world-runtime
      proto pbank ptbl tlb holo ring tx-s rx-s prov-opt dred-hook)))

(def (jepa-world-attach-cartridge!
       (rt : jepa-world-runtime)
       cartridge) => jepa-world-runtime
  (unless (trained-jepa-cartridge-valid? cartridge)
    (error "jepa-world-attach-cartridge!: invalid TrainedJepaCartridgeContract" cartridge))
  (let ((derived (.mix (.o predictor-mode: 'trained-jepa-cartridge
                           attached-jepa-cartridge: cartridge
                           quotient-energy-radius-milli: (.@ cartridge quotient-radius-milli)
                           lipschitz-error-bound-milli:  (.@ cartridge lipschitz-bound-milli))
                       (jepa-world-runtime-proto rt))))
    (force-object derived)
    (unless (joint-embedding-world-contract-valid? derived)
      (error "jepa-world-attach-cartridge!: derived prototype failed contract check" derived))
    (set! (jepa-world-runtime-proto rt) derived)
    rt))

(def (jepa-world-attach-dred-hook!
       (rt : jepa-world-runtime)
       (hook-fn : :procedure)) => jepa-world-runtime
  (set! (jepa-world-runtime-dred-retract-hook rt) hook-fn)
  rt)

(def (jepa-world-attach-provenance-engine!
       (rt : jepa-world-runtime)
       prov-eng) => jepa-world-runtime
  (set! (jepa-world-runtime-provenance-engine rt) prov-eng)
  rt)

;; ── 3. Dual-Mode Latent Projection, Energy Metric & 5-Lane FWHT Sketch ──────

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
       (rt : jepa-world-runtime)
       (hidden-fvec : :f32vector)
       plasticity-cone: (pcone #f)) => :f32vector
  (let* ((proto (jepa-world-runtime-proto rt))
         (with-cone (if (and (si-plasticity-cone? pcone)
                             (si-plasticity-cone-active? pcone))
                      (si-plasticity-apply-lora-wy-fvec pcone hidden-fvec hidden-fvec)
                      hidden-fvec)))
    (if (eq? (.@ proto predictor-mode) 'trained-jepa-cartridge)
      (%rms-normalize-fvec
        ((.@ (.@ proto attached-jepa-cartridge) project-latent-fn) with-cone))
      (%rms-normalize-fvec with-cone))))

(def (jepa-world-energy-distance-milli
       (rt : jepa-world-runtime)
       (z-a : :f32vector)
       (z-b : :f32vector)) => :fixnum
  (let ((proto (jepa-world-runtime-proto rt)))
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

;; Hidden-dimension-free universal barycentric 64-ray `5-lane FWHT` sign-sketch:
;; maps any latent dimension `D` (`d=24`, `d=32`, `d=48`, `d=64`, `d=4096`) onto
;; an architecture-invariant 5-lane sketch without learned projection matrices.
(def (jepa-world-compute-universal-fwht-lanes
       (z : :f32vector)
       (canonical-rays : :fixnum := 64)) => :vector
  (let ((n     (f32vector-length z))
        (rays  (fxmax 1 (fxmin 155 canonical-rays)))
        (lanes (make-vector 5 0)))
    (if (fx<= n 0)
      lanes
      (let lp ((b 0))
        (if (fx>= b rays)
          lanes
          (let* ((idx  (fxmin (fx- n 1) (fxquotient (fx* b n) rays)))
                 (lane (fxmodulo b 5))
                 (bit  (fxand (fxquotient b 5) 30)))
            (when (fl>= (f32vector-ref z idx) 0.0)
              (vector-set! lanes lane
                (fxior (vector-ref lanes lane) (fxarithmetic-shift-left 1 bit))))
            (lp (fx+ b 1))))))))

;; ── 4. Mid-Air `SRFI-226` Continuation Quotient Single-Flight Coalescer ─────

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

;; Genuine `SRFI-226` one-shot delimited-continuation Single-Flight scheduler:
;; Leaders execute `(compute-thunk)` once per certified JEPA quotient class;
;; followers capture one-shot continuations via `shift-one-shot-to-control-prompt`
;; (`0` duplicate wave/DMA executions) and resume in `O(1)` upon leader completion.
(def (jepa-world-coalesce-continuations!
       (rt : jepa-world-runtime)
       (branches : :list)
       span-layers: (span-layers : :fixnum := 40)
       bytes-per-layer-wave: (bytes-per-layer-wave : :fixnum := 65536))
  => jepa-quotient-batch-receipt
  (let* ((proto      (jepa-world-runtime-proto rt))
         (p-ep       (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank rt)))
         (d-ep       (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt)))
         (lex-d?     (%branches-lexically-divergent? branches))
         (reps-rev   '())
         (next-cid   1)
         (leaders-ht (make-hash-table-eq))
         (parked-rev '())
         (out-ht     (make-hash-table-eq)))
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
                            c))))
              (if (not (hash-key? leaders-ht cid))
                ;; Leader wave for quotient class `cid`
                (let ((val (br.compute-thunk)))
                  (hash-put! leaders-ht cid (box val))
                  (hash-put! out-ht br.branch-id val))
                ;; Follower wave: park genuine `SRFI-226` one-shot delimited continuation!
                (let* ((ptok (make-prompt-token 'jepa-quotient-single-flight))
                       (step (call-with-control-prompt
                               ptok
                               (lambda ()
                                 (let ((shared-val
                                         (shift-one-shot-to-control-prompt
                                           ptok (lambda (k _p) (cons 'parked k)))))
                                   (hash-put! out-ht br.branch-id shared-val)
                                   shared-val))
                               (lambda (x) x))))
                  (when (and (pair? step) (eq? (car step) 'parked))
                    (set! parked-rev (cons (cons cid (cdr step)) parked-rev))))))))
        (lp (cdr bs))))
    ;; Resume all parked `SRFI-226` follower continuations with their leader's result!
    (for-each
      (lambda (pk)
        (let* ((cid (:- (car pk) :fixnum))
               (k   (:- (cdr pk) :procedure))
               (bx  (hash-get leaders-ht cid)))
          (k (unbox bx))))
      (reverse parked-rev))
    (let* ((raw-k   (length branches))
           (quot-u  (fx- next-cid 1))
           (foll    (fxmax 0 (fx- raw-k quot-u)))
           (kont-b  (continuation-quotient-dram-bytes quot-u span-layers bytes-per-layer-wave))
           (radix-b (radix-prefix-engine-dram-bytes raw-k quot-u lex-d? span-layers bytes-per-layer-wave))
           (gain    (exact->inexact (.call proto shannon-compression-gain radix-b kont-b)))
           (ordered (map (lambda (b)
                           (let ((id (jepa-continuation-branch-branch-id (:- b jepa-continuation-branch))))
                             (cons id (hash-get out-ht id))))
                         branches)))
      (jepa-record-telemetry! 0 foll)
      (make-jepa-quotient-batch-receipt
        ordered raw-k quot-u foll lex-d? kont-b radix-b gain))))

;; Framework-level two-stage continuation coalescing port (`[0 .. L_probe)` shallow
;; latent extraction -> JEPA Quotient Ball Coalescer -> `[L_probe .. L)` Single-Flight trunk).
;; Zero upward dependency on any concrete model runtime!
(def (jepa-world-coalesce-staged-continuations!
       (rt : jepa-world-runtime)
       (specs : :list))
  => jepa-staged-quotient-receipt
  (let* ((first-sp   (and (pair? specs) (:- (car specs) jepa-staged-branch-spec)))
         (pl         (if first-sp (fxmax 1 (jepa-staged-branch-spec-probe-layers first-sp)) 1))
         (nl         (if first-sp (fxmax (fx+ pl 1) (jepa-staged-branch-spec-total-layers first-sp)) 2))
         (tl         (fx- nl pl))
         (bpl        (if first-sp (fxmax 1024 (jepa-staged-branch-spec-bytes-per-layer first-sp)) 4096))
         (trunk-runs (box 0))
         (c-branches
           (map (lambda (sp)
                  (using (s sp :- jepa-staged-branch-spec)
                    (let ((probed-fvec (:- (s.probe-latent-fn) :f32vector)))
                      (make-jepa-continuation-branch
                        s.branch-id
                        s.first-token-id
                        probed-fvec
                        s.plasticity-cone
                        s.causal-support-mask
                        (fx* tl bpl)
                        (lambda ()
                          (set-box! trunk-runs (fx+ (unbox trunk-runs) 1))
                          (s.execute-trunk-fn probed-fvec))))))
                specs))
         (qrcpt  (jepa-world-coalesce-continuations!
                   rt c-branches span-layers: tl bytes-per-layer-wave: bpl))
         (raw-k  (jepa-quotient-batch-receipt-raw-branches qrcpt))
         (quot-u (unbox trunk-runs))
         (foll   (jepa-quotient-batch-receipt-coalesced-followers qrcpt))
         (act-l  (fx+ (fx* raw-k pl) (fx* quot-u tl)))
         (naiv-l (fx* raw-k nl))
         (lgain  (if (fx> act-l 0)
                   (fl/ (fixnum->flonum naiv-l) (fixnum->flonum act-l))
                   1.0)))
    (jepa-record-telemetry! 10 (fxmax 0 (fx- naiv-l act-l)))
    (make-jepa-staged-quotient-receipt
      (jepa-quotient-batch-receipt-branch-results qrcpt)
      raw-k quot-u foll pl nl act-l naiv-l lgain qrcpt)))
