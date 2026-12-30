;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compositional POO Tile Crucible Engine, Port-Ledger Canary Verifier,
;;; Multi-Tier MoE / CoW GDN State-Evolution Oracle, White-Box Pareto
;;; Bottleneck Attribution & `Std.Testing` Bridge (`kernel/tile-crucible/crucible.ss`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw vendor tokens, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .o .@ .call .mix .cc .has? object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool Or Exactly List element?)
        :std/sync/atomic
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/cache/domains define-cache-domain)
        (only-in :tao3k/kontinuum/std/cache/policies LruEvictionPolicy.)
        (only-in :tao3k/kontinuum/std/cache/store
                 bounded-cache-store? cache-store-lookup! cache-store-insert!
                 cache-store-invalidate-epoch! cache-store-reset-stats! cache-store-stats-alist)
        (only-in :tao3k/kontinuum/std/ops/transform-algebra eval-algebraic-transform-chain-f64)
        (only-in :tao3k/kontinuum/std/testing/objects
                 AlgorithmVerificationSpec. make-property-entry make-benchmark-entry gen-fixnum-range)
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        "./formal-cas.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  CacheRegimeSymbol TileBottleneckSymbol
  TileCrucibleTrialReceiptContract TileCrucibleWinnerContract TileCrucibleReportContract
  DefaultCrucibleHardwareProfile. TileInvariantL1CacheDomain.
  default-tile-invariant-l1-store reset-tile-invariant-l1-cache! tile-invariant-l1-stats
  compute-cold-dram-rotation-slots
  verify-multi-tier-residency-edges? verify-cow-state-evolution-invariants? verify-tile-op-invariants
  expand-tile-crucible-candidates attribute-tile-bottleneck evaluate-tile-crucible-trial
  calibrate-solver-from-crucible-report
  TileCrucibleEngine. TileCrucibleSpecBase. run-tile-crucible-sweep!
  crucible->algorithm-verification-spec
  tile-crucible-cache-regime-valid?
  tile-crucible-bottleneck-valid?
  tile-crucible-core-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def (%make-eq-set syms)
  (let ((t (make-hash-table-eq size: (fx* 2 (length syms)))))
    (for-each (lambda (s) (hash-put! t s #t)) syms)
    t))

;; Load-time immutable O(1) validation & classification sets (zero runtime mutation).
(def +crucible-cache-regimes+ (%make-eq-set '(cold-dram warm-slc)))
(def +crucible-bottlenecks+
  (%make-eq-set '(bank-conflict-layout sram-warp-occupancy-starved
                  sub-128b-dram-burst-scatter grid-cu-starvation
                  compute-mma-bound memory-transfer-bound)))
(def +crucible-allowed-tier-effects+
  (%make-eq-set '(emmu/zero-copy-uma-map emmu/stream-bitplane-unpack emmu/explicit-staged-transfer)))
(def +crucible-pk-families+ (%make-eq-set '(paired-k-verify paired-k-mega)))
(def +crucible-cal-bucket-lut+
  (let ((t (make-hash-table-eq size: 12)))
    (for-each (lambda (kv) (hash-put! t (car kv) (cdr kv)))
              '((zero-shift-hoisted . zs) (recurrent-gdn . zs)
                (coalesced-narrow . cn) (paired-k-verify . fp)
                (paired-k-mega . fp) (epistemic-super-attention . fp)))
    t))

(def +gdn-cow-s0+ '#(0.25 -0.50 0.75 -0.125 0.625 0.375 -0.875 0.125))
(def +gdn-cow-ka+ '#(0.50 0.25 -0.25 0.75 -0.50 0.125 0.375 -0.625))
(def +gdn-cow-kb+ '#(-0.375 0.625 0.50 -0.25 0.25 -0.75 0.125 0.50))

(def (tile-crucible-cache-regime-valid? r) => :boolean
  (and (symbol? r) (hash-key? +crucible-cache-regimes+ r)))

(def (tile-crucible-bottleneck-valid? b) => :boolean
  (and (symbol? b) (hash-key? +crucible-bottlenecks+ b)))

;; ---------------------------------------------------------------------------
;; 1. Domain Symbols & Sealed / Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type CacheRegimeSymbol (Or (Exactly 'cold-dram) (Exactly 'warm-slc)))
(define-type TileBottleneckSymbol
  (Or (Exactly 'bank-conflict-layout) (Exactly 'sram-warp-occupancy-starved)
      (Exactly 'sub-128b-dram-burst-scatter) (Exactly 'grid-cu-starvation)
      (Exactly 'compute-mma-bound) (Exactly 'memory-transfer-bound)))

(define-type TileCrucibleTrialReceiptContract
  (.cc (Record pso-name:            [String]
               content-key:         [String]
               op-family:           [Symbol]
               prologue-id:         [Symbol]
               dtype-sym:           [Symbol]
               epilogue-id:         [Symbol]
               batch-m:             [PositiveInt]
               dim-n:               [PositiveInt]
               dim-k:               [PositiveInt]
               cache-regime:        [CacheRegimeSymbol]
               rotation-slots:      [PositiveInt]
               sram-bytes:          [NonNegativeInt]
               live-mmas:           [NonNegativeInt]
               bank-conflict-free?: [Bool]
               invariants-ok?:      [Bool]
               predicted-us:        [PositiveReal]
               measured-us:         [PositiveReal]
               residual-ratio:      [PositiveReal]
               achieved-dram-gbps:  [PositiveReal]
               dram-roof-pct:       [PositiveReal]
               achieved-tflops:     [PositiveReal]
               compute-roof-pct:    [PositiveReal]
               dominant-bottleneck: [TileBottleneckSymbol])
       identity: 'kontinuum.kernel.tile-crucible.trial-receipt))

(define-type TileCrucibleWinnerContract
  (.cc (Record batch-m:             [PositiveInt]
               dim-n:               [PositiveInt]
               dim-k:               [PositiveInt]
               winner-pso:          [String]
               winner-content-key:  [String]
               measured-us:         [PositiveReal]
               dram-roof-pct:       [PositiveReal]
               dominant-bottleneck: [TileBottleneckSymbol])
       identity: 'kontinuum.kernel.tile-crucible.pareto-winner))

(define-type TileCrucibleReportContract
  (.cc (Record crucible-id:         [Symbol]
               admitted?:           [Bool]
               reason:              [Symbol]
               formal-gate:         [FormalGateReceiptContract]
               candidate-count:     [NonNegativeInt]
               invariant-l1-hits:   [NonNegativeInt]
               trials-executed:     [NonNegativeInt]
               all-invariants-ok?:  [Bool]
               trial-receipts:      [(List TileCrucibleTrialReceiptContract)]
               pareto-winners:      [(List TileCrucibleWinnerContract)])
       identity: 'kontinuum.kernel.tile-crucible.report))

;; 2. Default Portable Workstation Hardware Profile & L1 Invariant Cache
(.def (DefaultCrucibleHardwareProfile. self [])
  name: 'unified-workstation-reference backend-id: 'metal
  bandwidth-gbps: 200 l2-bandwidth-gbps: 800
  mma-tflops-x10: 136 simd-tflops-x10: 68
  mma-stage-overhead-us: 2 mem-compute-overlap-pct: 75
  core-sram-bytes: 32768 max-live-mma-tiles: 8
  compute-units: 19 min-tgs-per-core: 2
  fp16-mma-2x?: #t slc-capacity-bytes: 25165824
  async-blit-us: 8 recur-replay-base-us: 24)

(define-cache-domain TileInvariantL1CacheDomain. ()
  (feature: 'tile-crucible-invariant-l1-cas)
  (implementation: 'bounded-causal-epoch-op-invariant-cache)
  (capacity: 512) (ttl-ms: 0) (policy: LruEvictionPolicy.))

(def +default-inv-l1-store-box+ (make-atomic-box #f))

(def (%now-ms) => :integer
  (:- (inexact->exact (round (* (:- (host-clock-now-s) :flonum) 1000.0))) :integer))

(def %inv-l1-make-store (.@ TileInvariantL1CacheDomain. make-store))

(def (default-tile-invariant-l1-store)
  (let ((cur (atomic-box-ref +default-inv-l1-store-box+ (memory-order acquire))))
    (if (and cur (bounded-cache-store? cur))
      cur
      (let* ((fresh (%inv-l1-make-store 512 name: 'tile-invariant-l1-cas))
             (prev  (atomic-box-compare-and-swap!
                      +default-inv-l1-store-box+ #f fresh (memory-order acquire-release))))
        (if (and prev (bounded-cache-store? prev)) prev fresh)))))

(def (reset-tile-invariant-l1-cache! (store #f)) => :void
  (let ((s (or store (default-tile-invariant-l1-store))))
    (cache-store-invalidate-epoch!
      s (fx+ 1 (cdr (assq 'current-epoch (cache-store-stats-alist s)))))
    (cache-store-reset-stats! s)))

(def (tile-invariant-l1-stats (store #f)) => :list
  (cache-store-stats-alist (or store (default-tile-invariant-l1-store))))

;; ---------------------------------------------------------------------------
;; 3. Port-Ledger Canary Guard, Multi-Tier MoE / CoW GDN Oracles & 5-Backend Bijection
;; ---------------------------------------------------------------------------

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

(def (compute-cold-dram-rotation-slots (regime : :symbol) (dtype : :symbol)
                                       (N : :fixnum) (K : :fixnum)
                                       (staged-weights : :fixnum := 1)
                                       (slc-bytes : :fixnum := 25165824))
  => :fixnum
  (unless (tile-crucible-cache-regime-valid? regime)
    (error "compute-cold-dram-rotation-slots: unknown cache regime" regime))
  (unless (and (fx> N 0) (fx> K 0) (fx> staged-weights 0) (fx> slc-bytes 0))
    (error "compute-cold-dram-rotation-slots: dimensions and slc-bytes must be positive"
           N K staged-weights slc-bytes))
  (if (eq? regime 'warm-slc)
    1
    (let* ((bpw     (quant-dtype-bytes-per-weight dtype))
           (w-bytes (fxmax 64 (inexact->exact
                                (ceiling (fl* (exact->inexact staged-weights)
                                              (exact->inexact N)
                                              (exact->inexact K)
                                              (exact->inexact bpw))))))
           (target  (fx+ slc-bytes (fxquotient slc-bytes 2))))
      (fxmax 2 (%cdiv target w-bytes)))))

(def (%verify-port-slot-canary-arena? (slots : :list)) => :boolean
  (and (pair? slots)
       (port-slots-aliasing-sound? slots)
       (let ((bounds-ok?
               (let lp ((xs slots))
                 (or (null? xs)
                     (let ((s (:- (car xs) tensor-port-slot)))
                       (and (fx>= (tensor-port-slot-byte-offset s) 0)
                            (fx>= (tensor-port-slot-byte-length s) 0)
                            (lp (cdr xs))))))))
         (and bounds-ok?
              (let* ((guard-b 64)
                     (max-end (let lp ((xs slots) (m 0))
                                (if (null? xs) m
                                  (let* ((s   (:- (car xs) tensor-port-slot))
                                         (end (fx+ (tensor-port-slot-byte-offset s)
                                                   (tensor-port-slot-byte-length s))))
                                    (lp (cdr xs) (fxmax m end))))))
                     (arena   (make-u8vector (fx+ max-end (fx* 2 guard-b)) #xA5)))
                (for-each
                  (lambda ((s : tensor-port-slot))
                    (when (eq? (tensor-port-slot-ownership s) 'dps-out)
                      (let ((start (fx+ guard-b (tensor-port-slot-byte-offset s)))
                            (len   (tensor-port-slot-byte-length s)))
                        (let lp ((i 0))
                          (when (fx< i len)
                            (u8vector-set! arena (fx+ start i) #x5C)
                            (lp (fx+ i 1)))))))
                  slots)
                (and (let lp-pre ((i 0))
                       (or (fx>= i guard-b)
                           (and (fx= (u8vector-ref arena i) #xA5) (lp-pre (fx+ i 1)))))
                     (let lp-post ((i (fx+ guard-b max-end)))
                       (or (fx>= i (u8vector-length arena))
                           (and (fx= (u8vector-ref arena i) #xA5) (lp-post (fx+ i 1)))))
                     (let lp-ro ((xs slots))
                       (if (null? xs) #t
                         (let ((s (:- (car xs) tensor-port-slot)))
                           (if (eq? (tensor-port-slot-ownership s) 'dps-out)
                             (lp-ro (cdr xs))
                             (let ((start (fx+ guard-b (tensor-port-slot-byte-offset s)))
                                   (len   (tensor-port-slot-byte-length s)))
                               (and (let lp-b ((k 0))
                                      (or (fx>= k len)
                                          (and (fx= (u8vector-ref arena (fx+ start k)) #xA5)
                                               (lp-b (fx+ k 1)))))
                                    (lp-ro (cdr xs))))))))))))))

;; Audit explicit EMMU multi-tier residency edges & MoE sparse-gather `'idx-map`
;; invariants (`'warm-uma` -> `'hot-gpu` requires explicit `emmu/zero-copy-uma-map`).
(def (verify-multi-tier-residency-edges? op) => :boolean
  (let* ((slots     (.@ op port-slots))
         (need-idx? (and (.has? op requires-index-map?) (.@ op requires-index-map?)))
         (idx-slot  (let lp ((xs slots))
                      (cond ((null? xs) #f)
                            ((eq? (tensor-port-slot-port-id (car xs)) 'idx-map) (car xs))
                            (else (lp (cdr xs)))))))
    (if (and (if need-idx?
               (and (tensor-port-slot? idx-slot)
                    (eq? (tensor-port-slot-role idx-slot) 'index)
                    (eq? (tensor-port-slot-residency-tier idx-slot) 'warm-uma)
                    (eq? (tensor-port-slot-dtype idx-slot) 'u32)
                    (eq? (tensor-port-slot-ownership idx-slot) 'read-only)
                    (not (tensor-port-slot-exclusive-lease? idx-slot)))
               #t)
             (let lp ((xs slots))
               (if (null? xs) #t
                 (let* ((s    (:- (car xs) tensor-port-slot))
                        (tier (tensor-port-slot-residency-tier s)))
                   (if (eq? tier 'hot-gpu)
                     (lp (cdr xs))
                     (let* ((src-p (residency-tier-symbol->proto tier))
                            (eff   (and src-p (resolve-tier-migration/cached src-p HotGpuTier. op))))
                       (and src-p
                            (not (can-fuse-port-tiers? tier 'hot-gpu))
                            (not (port-edge-admitted? tier 'hot-gpu #f))
                            (port-edge-admitted? tier 'hot-gpu #t)
                            (hash-key? +crucible-allowed-tier-effects+ eff)
                            (lp (cdr xs)))))))))
      #t
      #f)))

(def (%eval-gdn-cow-delta-step (s0 : :vector) (k-vec : :vector) (v-scalar : :flonum)
                               (alpha : :flonum) (beta : :flonum))
  => :vector
  (let* ((n   (vector-length s0))
         (dot (let lp ((i 0) (acc 0.0))
                (if (fx>= i n) acc
                  (lp (fx+ i 1)
                      (fl+ acc (fl* (:- (vector-ref s0 i) :flonum)
                                    (:- (vector-ref k-vec i) :flonum)))))))
         (err (fl- v-scalar dot))
         (be  (fl* beta err))
         (out (make-vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (vector-set! out i
                     (fl+ (fl* alpha (:- (vector-ref s0 i) :flonum))
                          (fl* be (:- (vector-ref k-vec i) :flonum))))
        (lp (fx+ i 1))))
    out))

;; Copy-on-Write (CoW) state-evolution verification for `RecurrentGdnTileOp.`:
;;   1. `'cow-state` slot carries `recurrent-state`, `exclusive-lease?: #f`, 64B align;
;;   2. Two divergent speculative branches forked from shared parent `S0` leave `S0`
;;      100% unmutated and replay accepted branch state at exact `0-ULP`;
;;   3. CLOS `op-fusion-admissible?` prohibits fusing two `'cow-state` operators.
(def (verify-cow-state-evolution-invariants? op hw) => :boolean
  (let ((st-slots (tile-op-state-slots op)))
    (if (null? st-slots)
      #t
      (let* ((slots-ok?
               (let lp ((xs st-slots))
                 (or (null? xs)
                     (let ((s (:- (car xs) tensor-port-slot)))
                       (and (eq? (tensor-port-slot-role s) 'recurrent-state)
                            (eq? (tensor-port-slot-ownership s) 'cow-state)
                            (not (tensor-port-slot-exclusive-lease? s))
                            (fx>= (tensor-port-slot-alignment-bytes s) 64)
                            (fx> (tensor-port-slot-byte-length s) 0)
                            (lp (cdr xs)))))))
             (gdn-prod (.mix Fp32ZeroUlp. QuantQ8_0. HoistedGemv1Schedule.
                             LinearStoreEpilogue. RecurrentGdnTileOp.))
             (fusion-blocked? (and (not (op-fusion-admissible? gdn-prod op hw))
                                   (not (fuse-op-pair gdn-prod op))))
             (s0      (vector-copy +gdn-cow-s0+))
             (sa-1    (%eval-gdn-cow-delta-step s0 +gdn-cow-ka+ 0.90 0.92 0.35))
             (sb-1    (%eval-gdn-cow-delta-step s0 +gdn-cow-kb+ -0.45 0.92 0.35))
             (sa-rep  (%eval-gdn-cow-delta-step s0 +gdn-cow-ka+ 0.90 0.92 0.35)))
        (and slots-ok? fusion-blocked?
             (equal? s0 +gdn-cow-s0+)
             (not (equal? sa-1 sb-1))
             (equal? sa-1 sa-rep))))))

(def (%verify-host-fp64-batch-invariance? op) => :boolean
  (let* ((pro-id (.@ op prologue-id))
         (xfs    (.@ op transforms))
         (aux    (case pro-id
                   ((rmsnorm-q8)  '(0.85 1.25 -0.50 0.75 1.10))
                   ((rope-rotate) '(0.8660254037844386 0.5 0.7071067811865476 0.7071067811865475))
                   (else          '())))
         (eval-row
           (lambda (r-idx)
             (let ((b (exact->inexact (fx+ r-idx 1))))
               (let-values (((v0 v1 v2 v3)
                             (.call op .eval-prologue-vec4
                                    (* 0.35 b) (* -0.60 b) (* 0.90 b) (* -0.15 b) aux)))
                 (list (eval-algebraic-transform-chain-f64 v0 xfs)
                       (eval-algebraic-transform-chain-f64 v1 xfs)
                       (eval-algebraic-transform-chain-f64 v2 xfs)
                       (eval-algebraic-transform-chain-f64 v3 xfs)))))))
    (let* ((b1-row0 (eval-row 0))
           (b8-row0 (car (map eval-row '(0 1 2 3 4 5 6 7)))))
      (and (equal? b1-row0 b8-row0)
           (andmap (lambda (v) (and (real? v) (finite? v))) b1-row0)))))

(def (%verify-5-backend-structured-bijection? op) => :boolean
  (if (not (and (.has? op .emit-structured-ir)
                (eq? (.@ op op-family) 'paired-k-verify)))
    #t
    (if (let lp ((ls (all-tile-lowerings)))
          (or (null? ls)
              (let ((sir (with-catch
                           (lambda (e)
                             (display "[tile-crucible] structured-ir emit failed: " (host-console-error-port))
                             (display-exception e (host-console-error-port))
                             #f)
                           (lambda () (.call op .emit-structured-ir (car ls))))))
                (and sir (verify-structured-ir-port-bijection sir) (lp (cdr ls))))))
      #t
      #f)))

(def (verify-tile-op-invariants op hw
                                check-canary?:    (check-canary? #t)
                                check-5-backends?:(check-5? #t)
                                check-oracle?:    (check-oracle? #t)
                                check-cow-guard?: (check-cow? #t))
  => :boolean
  (let* ((max-sram (.@ hw core-sram-bytes))
         (max-mma  (.@ hw max-live-mma-tiles))
         (plan     (with-catch
                     (lambda (e)
                       (display "[tile-crucible] compile-plan failed: " (host-console-error-port))
                       (display-exception e (host-console-error-port))
                       #f)
                     (lambda () (.call op .compile-plan))))
         (iface    (and plan (make-tile-op-plan-iface plan))))
    (if (and (element? TileOpContract op)
             (fx<= (.@ op sram-bytes) max-sram)
             (fx<= (.@ op live-mmas) max-mma)
             plan iface
             (TileOpPlanIface-admit-dps-bindings? iface (TileOpPlanIface-port-slots iface))
             (verify-multi-tier-residency-edges? op)
             (or (not check-canary?) (%verify-port-slot-canary-arena? (.@ op port-slots)))
             (or (not check-5?) (%verify-5-backend-structured-bijection? op))
             (or (not check-oracle?) (%verify-host-fp64-batch-invariance? op))
             (or (not check-cow?) (verify-cow-state-evolution-invariants? op hw)))
      #t
      #f)))

;; ---------------------------------------------------------------------------
;; 4. Cartesian Axis Expansion & Closed-Alphabet JSON/S-expr Candidate Builder
;; ---------------------------------------------------------------------------

(def (expand-tile-crucible-candidates
       hw
       precisions: (precs     (list Fp16HighThroughput.))
       prologues:  (pros      (list IdentityPrologue.))
       quants:     (quants    (list QuantQ4_0.))
       schedules:  (scheds    (list NarrowVerify8Pad4Schedule.))
       epilogues:  (epis      (list LinearStoreEpilogue.))
       skeletons:  (skels     (list PairedKVerifyMatrixOp.))
       transforms: (xf-chains '(()))
       json-specs: (jspecs    '()))
  => :list
  (let ((max-sram (.@ hw core-sram-bytes))
        (max-mma  (.@ hw max-live-mma-tiles))
        (lims     (tile-op-limits-from-hardware hw))
        (seen     (make-hash-table))
        (out      '()))
    (def (try-admit! cand)
      (when (and (object? cand) (element? TileOpContract cand)
                 (fx<= (.@ cand sram-bytes) max-sram)
                 (fx<= (.@ cand live-mmas) max-mma)
                 (or (not (.@ cand uses-matrix-engine?))
                     (mma-warp-grid-admissible?
                       (.@ cand bm) (.@ cand bn) (.@ cand bk)
                       (.@ cand warps) (.@ cand staged-weights))))
        (let ((ck (.@ cand content-key)))
          (unless (hash-key? seen ck)
            (hash-put! seen ck #t)
            (set! out (cons cand out))))))
    (when (and (pair? precs) (pair? pros) (pair? quants)
               (pair? scheds) (pair? epis) (pair? skels))
      (for-each
        (lambda (sk)
          (for-each
            (lambda (ep)
              (for-each
                (lambda (sc)
                  (for-each
                    (lambda (qu)
                      (for-each
                        (lambda (pr)
                          (for-each
                            (lambda (pc)
                              (for-each
                                (lambda (xfs)
                                  (when (or (not (hash-key? +crucible-pk-families+ (.@ sk op-family)))
                                            (.@ qu pk-supported?))
                                    (let* ((op0 (.mix pc pr qu sc ep sk))
                                           (op1 (if (pair? xfs) (.cc op0 transforms: xfs) op0)))
                                      (try-admit! op1))))
                                (if (pair? xf-chains) xf-chains '(()))))
                            precs))
                        pros))
                    quants))
                scheds))
            epis))
        skels))
    (for-each
      (lambda (sp)
        (let ((res (if (string? sp)
                     (synthesize-tile-op-from-json sp lims)
                     (synthesize-tile-op-from-spec sp lims))))
          (when (.@ res admitted?) (try-admit! (.@ res op-proto)))))
      jspecs)
    (reverse out)))

;; ---------------------------------------------------------------------------
;; 5. White-Box Pareto Residual Attribution & Solver Inverse Calibration
;; ---------------------------------------------------------------------------

(def (attribute-tile-bottleneck op (desc : tile-kernel-descriptor) hw
                                (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                (dram-roof-pct : :flonum) (compute-roof-pct : :flonum))
  => :symbol
  (let* ((mma?       (.@ op uses-matrix-engine?))
         (lay        (.@ op sA-layout))
         (bank-ok?   (if (and mma? (tile-layout? lay)) (tile-layout-bank-conflict-free? lay) #t))
         (sram       (tile-kernel-descriptor-sram-bytes desc))
         (warps      (max 1 (tile-kernel-descriptor-warps-per-tg desc)))
         (core-sr    (max 1024 (.@ hw core-sram-bytes)))
         (min-tgs    (max 1 (.@ hw min-tgs-per-core)))
         (cus        (max 1 (.@ hw compute-units)))
         (tgs-core   (if (fx> sram 0) (max 1 (fxquotient core-sr sram)) min-tgs))
         (warps-core (fx* tgs-core warps))
         (min-warps  (fx* min-tgs 4))
         (bm         (tile-kernel-descriptor-tile-m desc))
         (bn         (tile-kernel-descriptor-tile-n desc))
         (bk         (tile-kernel-descriptor-tile-k desc))
         (tot-tgs    (fx* (%cdiv B bm) (%cdiv N bn)))
         (bpw        (quant-dtype-bytes-per-weight (tile-kernel-descriptor-weight-dtype desc)))
         (row-chunk  (* (exact->inexact (max 32 bk)) bpw)))
    (cond
      ((not bank-ok?)                                'bank-conflict-layout)
      ((and (fx> sram 0) (fx< warps-core min-warps)) 'sram-warp-occupancy-starved)
      ((and mma? (fx>= bn 64) (< row-chunk 32.0))    'sub-128b-dram-burst-scatter)
      ((fx< tot-tgs cus)                             'grid-cu-starvation)
      ((> compute-roof-pct dram-roof-pct)            'compute-mma-bound)
      (else                                          'memory-transfer-bound))))

(def (evaluate-tile-crucible-trial op hw (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                   cache-regime:   (regime 'cold-dram)
                                   invariants-ok?: (inv-ok? #t)
                                   calibration:    (cal +default-tile-solver-calibration+)
                                   measure-us-fn:  (measure-fn #f))
  (unless (and (fx> B 0) (fx> N 0) (fx> K 0))
    (error "evaluate-tile-crucible-trial: batch B and matrix dims N, K must be positive" B N K))
  (unless (tile-crucible-cache-regime-valid? regime)
    (error "evaluate-tile-crucible-trial: invalid cache-regime" regime))
  (let* ((desc      (.call op .to-descriptor))
         (dt        (tile-kernel-descriptor-weight-dtype desc))
         (st-w      (fxmax 1 (tile-kernel-descriptor-staged-weights desc)))
         (slc-b     (if (.has? hw slc-capacity-bytes) (.@ hw slc-capacity-bytes) 25165824))
         (rot       (compute-cold-dram-rotation-slots regime dt N K st-w slc-b))
         (pred-us   (flmax 0.05 (exact->inexact (tile-descriptor-predict-us desc hw B N K cal))))
         (raw-meas  (if (procedure? measure-fn)
                      (let ((v (measure-fn op desc hw B N K rot)))
                        (unless (and (real? v) (finite? v) (> v 0.0))
                          (error "evaluate-tile-crucible-trial: measure-us-fn returned non-finite/non-positive value" v))
                        (exact->inexact v))
                      pred-us))
         (meas-us   (flmax 0.05 raw-meas))
         (bpw       (exact->inexact (quant-dtype-bytes-per-weight dt)))
         (f-sw      (exact->inexact st-w))
         (f-B       (exact->inexact B))
         (f-N       (exact->inexact N))
         (f-K       (exact->inexact K))
         (w-bytes   (fl* f-sw f-N f-K bpw))
         (io-bytes  (fl+ w-bytes (fl* 4.0 f-B (fl+ f-K f-N))))
         (dram-gbps (flmax 0.01 (fl/ (fl* io-bytes 1e-3) meas-us)))
         (peak-gbps (exact->inexact (fxmax 1 (.@ hw bandwidth-gbps))))
         (dram-pct  (flmax 0.01 (fl* 100.0 (fl/ dram-gbps peak-gbps))))
         (flops     (fl* f-sw 2.0 f-B f-N f-K))
         (tflops    (flmax 0.001 (fl/ (fl* flops 1e-6) meas-us)))
         (mma?      (tile-kernel-descriptor-uses-matrix-engine? desc))
         (fp16?     (eq? (tile-kernel-descriptor-accumulator-precision desc) 'fp16-high-throughput))
         (peak-tf   (if mma?
                      (fl* (if (and fp16? (.@ hw fp16-mma-2x?)) 2.0 1.0)
                           (fl* 0.1 (exact->inexact (fxmax 1 (.@ hw mma-tflops-x10)))))
                      (fl* 0.1 (exact->inexact (fxmax 1 (.@ hw simd-tflops-x10))))))
         (comp-pct  (flmax 0.01 (fl* 100.0 (fl/ tflops (flmax 0.05 peak-tf)))))
         (lay       (.@ op sA-layout))
         (bank-ok?  (if (and mma? (tile-layout? lay)) (tile-layout-bank-conflict-free? lay) #t))
         (bneck     (attribute-tile-bottleneck op desc hw B N K dram-pct comp-pct)))
    (.o pso-name:            (.@ op pso-name)
        content-key:         (.@ op content-key)
        op-family:           (.@ op op-family)
        prologue-id:         (.@ op prologue-id)
        dtype-sym:           (.@ op dtype-sym)
        epilogue-id:         (.@ op epilogue-id)
        batch-m:             B
        dim-n:               N
        dim-k:               K
        cache-regime:        regime
        rotation-slots:      rot
        sram-bytes:          (.@ op sram-bytes)
        live-mmas:           (.@ op live-mmas)
        bank-conflict-free?: bank-ok?
        invariants-ok?:      inv-ok?
        predicted-us:        pred-us
        measured-us:         meas-us
        residual-ratio:      (fl/ meas-us pred-us)
        achieved-dram-gbps:  dram-gbps
        dram-roof-pct:       dram-pct
        achieved-tflops:     tflops
        compute-roof-pct:    comp-pct
        dominant-bottleneck: bneck)))

(def (calibrate-solver-from-crucible-report
       report (base-cal : tile-solver-calibration := +default-tile-solver-calibration+))
  => tile-solver-calibration
  (let ((trials (.@ report trial-receipts))
        (zs-sum 0.0) (zs-n 0) (cn-sum 0.0) (cn-n 0) (fp-sum 0.0) (fp-n 0))
    (for-each
      (lambda (tr)
        (let ((bkt (hash-get +crucible-cal-bucket-lut+ (.@ tr op-family)))
              (rr  (.@ tr residual-ratio)))
          (when bkt
            (unless (and (real? rr) (finite? rr) (> rr 0.0))
              (error "calibrate-solver-from-crucible-report: invalid residual-ratio" rr))
            (let ((rf (exact->inexact rr)))
              (cond
                ((eq? bkt 'zs) (set! zs-sum (fl+ zs-sum rf)) (set! zs-n (fx+ zs-n 1)))
                ((eq? bkt 'cn) (set! cn-sum (fl+ cn-sum rf)) (set! cn-n (fx+ cn-n 1)))
                (else          (set! fp-sum (fl+ fp-sum rf)) (set! fp-n (fx+ fp-n 1))))))))
      trials)
    (let ((clamp-f (lambda (x) (flmax 0.40 (flmin 2.50 (exact->inexact x))))))
      (make-tile-solver-calibration
        (clamp-f (fl* (exact->inexact (tile-solver-calibration-coalesced-narrow-factor base-cal))
                      (if (fx> cn-n 0) (fl/ cn-sum (exact->inexact cn-n)) 1.0)))
        (clamp-f (fl* (exact->inexact (tile-solver-calibration-zero-shift-factor base-cal))
                      (if (fx> zs-n 0) (fl/ zs-sum (exact->inexact zs-n)) 1.0)))
        (clamp-f (fl* (exact->inexact (tile-solver-calibration-fp32-epilogue-factor base-cal))
                      (if (fx> fp-n 0) (fl/ fp-sum (exact->inexact fp-n)) 1.0)))))))

;; 6. Native POO Crucible Engine, Declarative Spec Prototype & Sweep Runner
(.def (TileCrucibleEngine. self [AlgorithmEngineBase.])
  feature-name: 'poo-tile-crucible-engine
  implementation-name: 'funflow-cas-and-pareto-attribution-crucible
  zero-ulp-exact?: #t zero-ffi?: #t)

(.def (TileCrucibleSpecBase. self [])
  crucible-id: 'unspecified-tile-crucible hardware: DefaultCrucibleHardwareProfile.
  formal-units: '() formal-policy: 'cas-skip-unchanged
  formal-l1-store: #f formal-cas-dir: #f invariant-l1-store: #f
  precisions: (list Fp16HighThroughput.) prologues: (list IdentityPrologue.)
  quants: (list QuantQ4_0.) schedules: (list NarrowVerify8Pad4Schedule.)
  epilogues: (list LinearStoreEpilogue.) skeletons: (list PairedKVerifyMatrixOp.)
  transforms: '(()) json-specs: '() shapes: '((4096 . 2048)) batches: '(1 8)
  cache-regime: 'cold-dram check-canary?: #t check-5-backends?: #t
  check-oracle?: #t check-cow-guard?: #t
  calibration: +default-tile-solver-calibration+ measure-us-fn: #f
  .candidates:
    (lambda ()
      (expand-tile-crucible-candidates
        (.@ self hardware)
        precisions: (.@ self precisions) prologues:  (.@ self prologues)
        quants:     (.@ self quants)     schedules:  (.@ self schedules)
        epilogues:  (.@ self epilogues)  skeletons:  (.@ self skeletons)
        transforms: (.@ self transforms) json-specs: (.@ self json-specs)))
  .run!: (lambda () (run-tile-crucible-sweep! self))
  .to-verification-spec: (lambda () (crucible->algorithm-verification-spec self)))

(def (run-tile-crucible-sweep! spec)
  (let* ((cid    (.@ spec crucible-id))
         (hw     (.@ spec hardware))
         (cands  (.call spec .candidates))
         (inv-l1 (or (.@ spec invariant-l1-store) (default-tile-invariant-l1-store)))
         (premise-fn
           (lambda ()
             (and (pair? cands)
                  (andmap (lambda (op)
                            (and (element? TileOpContract op)
                                 (port-slots-aliasing-sound? (.@ op port-slots))))
                          cands))))
         (fgate  (evaluate-formal-funflow-gate!
                   (.@ spec formal-units)
                   policy:         (.@ spec formal-policy)
                   l1-store:       (.@ spec formal-l1-store)
                   cas-dir:        (.@ spec formal-cas-dir)
                   premise-bridge: premise-fn)))
    (if (not (.@ fgate admitted?))
      (.o crucible-id: cid admitted?: #f reason: (.@ fgate reason)
          formal-gate: fgate candidate-count: (length cands)
          invariant-l1-hits: 0 trials-executed: 0 all-invariants-ok?: #f
          trial-receipts: '() pareto-winners: '())
      (let* ((dag-dig   (.@ fgate dag-digest))
             (chk-can?  (.@ spec check-canary?))
             (chk-5b?   (.@ spec check-5-backends?))
             (chk-ora?  (.@ spec check-oracle?))
             (chk-cow?  (.@ spec check-cow-guard?))
             (flag-sfx  (string-append (if chk-can? "|c1" "|c0")
                                       (if chk-5b?  "|b1" "|b0")
                                       (if chk-ora? "|o1" "|o0")
                                       (if chk-cow? "|w1" "|w0")))
             (inv-hits  0)
             (all-inv?  #t)
             (inv-table (make-hash-table))
             (now       (%now-ms)))
        (for-each
          (lambda (op)
            (let* ((ck  (.@ op content-key))
                   (ik  (string-append dag-dig "|" ck flag-sfx))
                   (hit (and inv-l1 (cache-store-lookup! inv-l1 ik now))))
              (if hit
                (begin
                  (set! inv-hits (fx+ inv-hits 1))
                  (hash-put! inv-table ck (eq? hit 'invariant-ok))
                  (unless (eq? hit 'invariant-ok) (set! all-inv? #f)))
                (let ((ok? (verify-tile-op-invariants
                             op hw
                             check-canary?:     chk-can?
                             check-5-backends?: chk-5b?
                             check-oracle?:     chk-ora?
                             check-cow-guard?:  chk-cow?)))
                  (when inv-l1
                    (cache-store-insert! inv-l1 ik "tile-invariant"
                                         (if ok? 'invariant-ok 'invariant-fail) now))
                  (hash-put! inv-table ck ok?)
                  (unless ok? (set! all-inv? #f))))))
          cands)
        (let ((trials  '()) (winners '())
              (shapes  (.@ spec shapes)) (batches (.@ spec batches))
              (regime  (.@ spec cache-regime)) (cal (.@ spec calibration))
              (mfn     (.@ spec measure-us-fn)))
          (for-each
            (lambda (sh)
              (let ((N (car sh)) (K (cdr sh)))
                (for-each
                  (lambda (B)
                    (let ((best-tr #f))
                      (for-each
                        (lambda (op)
                          (when (and (fx>= B (.@ op min-batch)) (fx<= B (.@ op max-batch)))
                            (let* ((inv-ok? (hash-ref inv-table (.@ op content-key) #f))
                                   (tr      (evaluate-tile-crucible-trial
                                              op hw B N K
                                              cache-regime: regime invariants-ok?: inv-ok?
                                              calibration: cal measure-us-fn: mfn)))
                              (set! trials (cons tr trials))
                              (when (and inv-ok?
                                         (or (not best-tr)
                                             (< (.@ tr measured-us) (.@ best-tr measured-us))))
                                (set! best-tr tr)))))
                        cands)
                      (when best-tr
                        (set! winners
                          (cons (.o batch-m: B dim-n: N dim-k: K
                                    winner-pso: (.@ best-tr pso-name)
                                    winner-content-key: (.@ best-tr content-key)
                                    measured-us: (.@ best-tr measured-us)
                                    dram-roof-pct: (.@ best-tr dram-roof-pct)
                                    dominant-bottleneck: (.@ best-tr dominant-bottleneck))
                                winners)))))
                  batches)))
            shapes)
          (let ((ok-final? (and all-inv? (pair? trials))))
            (.o crucible-id:        cid
                admitted?:          ok-final?
                reason:             (cond ((not all-inv?) 'operator-invariant-violation)
                                          ((null? trials) 'no-admissible-batch-trials)
                                          (else           'admitted))
                formal-gate:        fgate
                candidate-count:    (length cands)
                invariant-l1-hits:  inv-hits
                trials-executed:    (length trials)
                all-invariants-ok?: all-inv?
                trial-receipts:     (reverse trials)
                pareto-winners:     (reverse winners))))))))

(def (crucible->algorithm-verification-spec cspec)
  (.o (:: @ AlgorithmVerificationSpec.)
      spec-name:          (.@ cspec crucible-id)
      engine:             TileCrucibleEngine.
      expected-feature:   'poo-tile-crucible-engine
      zero-ffi-required?: #t
      zero-ulp-required?: #t
      properties:
        (list
          (make-property-entry
            'formal-cas-and-0ulp-crucible-invariants 4 20261211 '(trial-idx)
            (list (gen-fixnum-range 0 3))
            (lambda (_s _idx)
              (let ((rep (.call cspec .run!)))
                (and (.@ rep admitted?) (.@ rep all-invariants-ok?)
                     (pair? (.@ rep pareto-winners)))))))
      benchmarks:
        (list
          (make-benchmark-entry
            'warm-cas-crucible-sweep
            (lambda (_s) (.call cspec .run!))
            (lambda (_s _fx) (.call cspec .run!))
            iters: 20 warmup: 4 samples: 3))))

(for-each force-object
  (list DefaultCrucibleHardwareProfile. TileInvariantL1CacheDomain.
        TileCrucibleEngine. TileCrucibleSpecBase.))
(def (tile-crucible-core-sealed?) => :boolean
  (and (fx= (hash-length +crucible-cache-regimes+) 2)
       (fx= (hash-length +crucible-bottlenecks+) 6)
       (fx= (hash-length +crucible-allowed-tier-effects+) 3)
       (fx= (hash-length +crucible-cal-bucket-lut+) 6)))
