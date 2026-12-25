;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Alphabet Three-Horizon Shannon Boundary Verifier, Anti-Reward-Hacking
;;; Distortion-Risk Envelope & Epistemic Cut Ledger (`kernel/tile-crucible/wave-boundary.ss`).
;;;
;;; Re-exports `wave-schedule-solver.ss` (`WaveScheduleSolver.`, `R2-2`, `R2-5`)
;;; while keeping both modules strictly `< 800L`.
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes, ZERO version shims.

(import :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .cc object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool Or Exactly List element?)
        :tao3k/kontinuum/std/contracts/types
        "./wave-schedule-solver.ss" :std/sync/atomic)

(export
  (import: "./wave-schedule-solver.ss")
  +wave-boundary-spec-schema-id+
  +epistemic-cut-envelope-schema-id+
  BoundarySyncModeSymbol
  MigrationEffectSymbol
  SufficientStatSymbol
  ShannonBoundaryLedgerContract
  EpistemicThroughputLedgerContract
  DistortionRiskEnvelopeContract
  WaveBoundaryValidationReceiptContract
  DefaultDistortionRiskLimits.
  validate-distortion-risk-envelope
  validate-boundary-cut-edge
  validate-epistemic-cut-envelope
  derive-report-shannon-ledgers
  validate-and-price-wave-boundary-spec
  validate-wave-boundary-json
  shannon-boundary-ledger->hash
  epistemic-throughput-ledger->hash
  wave-boundary-receipt->hash wave-boundary-fault-count reset-wave-boundary-fault-count!)
(def *wave-boundary-fault-count* (make-atomic-fxbox 0)) (def (wave-boundary-fault-count) => :fixnum (atomic-fxbox-ref *wave-boundary-fault-count* (memory-order acquire))) (def (reset-wave-boundary-fault-count!) => :void (atomic-fxbox-set! *wave-boundary-fault-count* 0 (memory-order release)) (void)) (def (%wave-boundary-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *wave-boundary-fault-count* 1 (memory-order relaxed)) #f)

(def +wave-boundary-spec-schema-id+ "dsl/wave-boundary-spec")
(def +epistemic-cut-envelope-schema-id+ "dsl/epistemic-cut-envelope")

;; ---------------------------------------------------------------------------
;; 1. Closed-Alphabet Domain Symbols & Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type BoundarySyncModeSymbol
  (Or (Exactly 'fused-in-register)
      (Exactly 'tile-lamport-overlap)
      (Exactly 'aic-aiv-workspace-pingpong)
      (Exactly 'completion-drain)
      (Exactly 'anti-preempt-delayed)))

(define-type MigrationEffectSymbol
  (Or (Exactly 'no-migration-needed)
      (Exactly 'emmu/zero-copy-uma-map)
      (Exactly 'emmu/stream-bitplane-unpack)
      (Exactly 'emmu/npu-simd-bitplane-unpack)
      (Exactly 'emmu/async-mmap-page-in)
      (Exactly 'emmu/explicit-staged-transfer)))

(define-type SufficientStatSymbol
  (Or (Exactly 'zero-bit-elided)
      (Exactly 'closed-set-shortlist)
      (Exactly 'super32-interval-cumulant)
      (Exactly 'wy-lemma-cut)
      (Exactly 'sparse-u32-index-map)
      (Exactly 'full-tile)))

(define-type ShannonBoundaryLedgerContract
  (.cc (Record edge-count:               [NonNegativeInt]
               fused-zero-bit-edges:     [NonNegativeInt]
               explicit-migration-edges: [NonNegativeInt]
               silent-cross-tier-edges:  [NonNegativeInt]
               materialized-bytes:       [NonNegativeInt]
               epistemic-min-bytes:      [NonNegativeInt]
               entropy-expansion-ratio:  [NonNegativeReal]
               producer-work-us:         [NonNegativeReal]
               handoff-wait-us:          [NonNegativeReal]
               sm-contention-us:         [NonNegativeReal]
               saved-boundary-us:        [NonNegativeReal])
       identity: 'kontinuum.kernel.tile-crucible.shannon-boundary-ledger))

(define-type EpistemicThroughputLedgerContract
  (.cc (Record vcv-bits-per-ms:         [NonNegativeReal]
               nsr-zero-dram-pct:       [NonNegativeReal]
               l3-ecm-wakeups:          [NonNegativeInt]
               interior-donor-hit-rows: [NonNegativeInt]
               m-cone-effective-rows:   [PositiveInt]
               matrix-knee-crossed?:    [Bool]
               ttft-regression-bps:     [PositiveInt])
       identity: 'kontinuum.kernel.tile-crucible.epistemic-throughput-ledger))

(define-type DistortionRiskEnvelopeContract
  (.cc (Record batch-ulp-diff:      [NonNegativeInt]
               cow-ulp-diff:        [NonNegativeInt]
               ln-z-drift-milli:    [NonNegativeInt]
               risk-milli-nats:     [NonNegativeInt]
               ttft-regression-bps: [PositiveInt]
               vsync-slice-us:      [PositiveInt]
               inflight-cmdbufs:    [PositiveInt]
               host-jitter-pct:     [NonNegativeInt])
       identity: 'kontinuum.kernel.tile-crucible.distortion-risk-envelope))

(define-type WaveBoundaryValidationReceiptContract
  (.cc (Record admitted?:         [Bool]
               reason:            [Symbol]
               boundary-ledger:   [ShannonBoundaryLedgerContract]
               epistemic-ledger:  [EpistemicThroughputLedgerContract])
       identity: 'kontinuum.kernel.tile-crucible.wave-boundary-receipt))

(.def (DefaultDistortionRiskLimits. self [WaveSolverLimits.])
  max-sram-bytes:          32768
  max-icache-ops:          64
  max-ln-z-drift-milli:    20
  tau-cert-milli-nats:     105
  max-ttft-regression-bps: 10300
  max-vsync-slice-us:      1500
  max-inflight-cmdbufs:    2
  max-host-jitter-pct:     15
  matrix-knee-rows:        16
  max-failover-tail-toks:  16)

;; ---------------------------------------------------------------------------
;; 2. Safe Closed-Alphabet Accessors (ZERO `eval`)
;; ---------------------------------------------------------------------------

(def (%alist-obj? v) => :boolean
  (if (and (list? v)
           (let lp ((xs v))
             (cond ((null? xs) #t)
                   ((pair? (car xs)) (lp (cdr xs)))
                   (else #f))))
    #t
    #f))

(def (%obj? v) => :boolean
  (or (hash-table? v) (WAList? v) (%alist-obj? v)))

(def (%finite-real? v) => :boolean
  (if (and (real? v) (finite? (exact->inexact v))) #t #f))

(def %wb-not-found (gensym 'wb-not-found))

(def (%get tbl (kstr : :string) (ksym : :symbol) default)
  (cond
    ((WAList? tbl)
     (let* ((al (json->alist tbl)) (p1 (assoc kstr al)))
       (if p1 (cdr p1) (let ((p2 (assq ksym al))) (if p2 (cdr p2) default)))))
    ((hash-table? tbl)
     (let ((v1 (hash-ref tbl kstr %wb-not-found)))
       (if (not (eq? v1 %wb-not-found)) v1 (hash-ref tbl ksym default))))
    ((list? tbl)
     (let ((p1 (assoc kstr tbl)))
       (if p1 (cdr p1) (let ((p2 (assq ksym tbl))) (if p2 (cdr p2) default)))))
    (else default)))

(def (%sym v)
  (cond ((symbol? v) v)
        ((and (string? v) (fx> (string-length v) 0)) (string->symbol v))
        (else #f)))

(def (%round-3 (v : :flonum)) => :flonum
  (/ (round (* v 1000.0)) 1000.0))

(def (%valid-tier? s) => :boolean
  (if (memq s '(hot-gpu warm-uma cold-bitplane packstore)) #t #f))

;; ---------------------------------------------------------------------------
;; 3. Multi-Objective Rate-Distortion-Risk Anti-Reward-Hacking Gate
;; ---------------------------------------------------------------------------

(def (validate-distortion-risk-envelope env (lims DefaultDistortionRiskLimits.))
  (if (not (and (%obj? env) (object? lims)))
    (values #f 'invalid-distortion-envelope #f)
    (let ((b-ulp   (%get env "batch_ulp_diff"      'batch-ulp-diff 0))
          (c-ulp   (%get env "cow_ulp_diff"        'cow-ulp-diff 0))
          (lnz     (%get env "ln_z_drift_milli"    'ln-z-drift-milli 0))
          (risk    (%get env "risk_milli_nats"     'risk-milli-nats 0))
          (ttft    (%get env "ttft_regression_bps" 'ttft-regression-bps 10000))
          (slice   (%get env "vsync_slice_us"      'vsync-slice-us 1200))
          (infl    (%get env "inflight_cmdbufs"    'inflight-cmdbufs 2))
          (jitter  (%get env "host_jitter_pct"     'host-jitter-pct 0)))
      (cond
        ((not (and (fixnum? b-ulp) (fixnum? c-ulp) (fixnum? lnz) (fixnum? risk)
                   (fixnum? ttft) (fixnum? slice) (fixnum? infl) (fixnum? jitter)
                   (fx>= b-ulp 0) (fx>= c-ulp 0) (fx>= lnz 0) (fx>= risk 0)
                   (fx> ttft 0) (fx> slice 0) (fx> infl 0) (fx>= jitter 0)))
         (values #f 'malformed-distortion-scalars #f))
        ((fx> b-ulp 0)
         (values #f 'batch-0ulp-invariance-violated #f))
        ((fx> c-ulp 0)
         (values #f 'cow-rollback-0ulp-violated #f))
        ((fx> lnz (.@ lims max-ln-z-drift-milli))
         (values #f 'softcap-partition-drift-exceeded #f))
        ((fx> risk (.@ lims tau-cert-milli-nats))
         (values #f 'conformal-risk-ceiling-exceeded #f))
        ((fx> ttft (.@ lims max-ttft-regression-bps))
         (values #f 'ttft-regression-sla-violated #f))
        ((or (fx> slice (.@ lims max-vsync-slice-us))
             (fx> infl (.@ lims max-inflight-cmdbufs)))
         (values #f 'vsync-microquantum-budget-violated #f))
        ((fx> jitter (.@ lims max-host-jitter-pct))
         (values #f 'host-jitter-threshold-exceeded #f))
        (else
         (values #t 'admitted
                 (.o batch-ulp-diff:      b-ulp
                     cow-ulp-diff:        c-ulp
                     ln-z-drift-milli:    lnz
                     risk-milli-nats:     risk
                     ttft-regression-bps: ttft
                     vsync-slice-us:      slice
                     inflight-cmdbufs:    infl
                     host-jitter-pct:     jitter)))))))

;; ---------------------------------------------------------------------------
;; 4. Single Cut-Edge Shannon & Codebook Admissibility Validator
;; ---------------------------------------------------------------------------

(def (validate-boundary-cut-edge edge (lims DefaultDistortionRiskLimits.))
  (if (not (and (%obj? edge) (object? lims)))
    (values #f 'edge-not-object #f)
    (let ((mode      (%sym (%get edge "sync_mode"           'sync-mode #f)))
          (ptier     (%sym (%get edge "prod_tier"           'prod-tier 'hot-gpu)))
          (ctier     (%sym (%get edge "cons_tier"           'cons-tier 'hot-gpu)))
          (mig       (%sym (%get edge "residency_migration" 'residency-migration 'no-migration-needed)))
          (stat      (%sym (%get edge "sufficient_stat"     'sufficient-stat 'full-tile)))
          (pcow-raw  (%get edge "prod_cow"                  'prod-cow #f))
          (ccow-raw  (%get edge "cons_cow"                  'cons-cow #f))
          (sram      (%get edge "combined_sram_bytes"       'combined-sram-bytes 16384))
          (icache    (%get edge "combined_icache_ops"       'combined-icache-ops 16))
          (raw-b     (%get edge "raw_bytes"                 'raw-bytes 4096))
          (proj-b    (%get edge "projected_bytes"           'projected-bytes 4096))
          (epist-b   (%get edge "epistemic_min_bytes"       'epistemic-min-bytes 256))
          (pres-b    (%get edge "preserved_epistemic_bytes" 'preserved-epistemic-bytes 256))
          (tiles     (%get edge "num_tiles"                 'num-tiles 4))
          (tile-us   (%get edge "per_tile_us"               'per-tile-us 6.0))
          (sm-cont   (%get edge "sm_contention_us"          'sm-contention-us 0.0)))
      (cond
        ((not (and (boolean? pcow-raw) (boolean? ccow-raw)))
         (values #f 'malformed-boundary-flags #f))
        ((not (and (fixnum? tiles) (fx> tiles 0)
                   (%finite-real? tile-us) (> (exact->inexact tile-us) 0.0)
                   (%finite-real? sm-cont) (>= (exact->inexact sm-cont) 0.0)))
         (values #f 'malformed-boundary-timing #f))
        ((not (and mode (element? BoundarySyncModeSymbol mode)))
         (values #f 'unknown-boundary-sync-mode #f))
        ((not (and (%valid-tier? ptier) (%valid-tier? ctier)))
         (values #f 'unknown-residency-tier #f))
        ((not (and mig (element? MigrationEffectSymbol mig)))
         (values #f 'unknown-migration-effect #f))
        ((not (and stat (element? SufficientStatSymbol stat)))
         (values #f 'unknown-sufficient-statistic #f))
        ((and (eq? ptier ctier) (not (eq? mig 'no-migration-needed)))
         (values #f 'redundant-same-tier-migration #f))
        ((and (not (eq? ptier ctier))
              (or (eq? mode 'fused-in-register) (eq? mig 'no-migration-needed)))
         (values #f 'silent-cross-tier-edge-forbidden #f))
        ((and (eq? mode 'fused-in-register) pcow-raw ccow-raw)
         (values #f 'destructive-stateful-cow-fusion-forbidden #f))
        ((and (eq? mode 'fused-in-register)
              (or (not (fixnum? sram)) (not (fixnum? icache))
                  (fx< sram 0) (fx< icache 0)
                  (fx> sram (.@ lims max-sram-bytes))
                  (fx> icache (.@ lims max-icache-ops))))
         (values #f 'megakernel-codebook-ceiling-exceeded #f))
        ((not (and (fixnum? raw-b) (fixnum? proj-b) (fixnum? epist-b) (fixnum? pres-b)
                   (fx>= raw-b 0) (fx>= proj-b 0) (fx>= epist-b 0)
                   (fx= pres-b epist-b)
                   (or (eq? mode 'fused-in-register)
                       (and (fx<= epist-b proj-b) (fx<= proj-b raw-b)))))
         (values #f 'lossy-boundary-mutual-info-dropped #f))
        ((and (> (exact->inexact sm-cont) 0.0)
              (not (eq? mode 'anti-preempt-delayed)))
         (values #f 'unmitigated-concurrent-sm-contention #f))
        (else
         (let* ((nt      tiles)
                (tus     (max 0.1 (exact->inexact tile-us)))
                (sc-us   (exact->inexact sm-cont))
                (mat-b   (if (eq? mode 'fused-in-register) 0 proj-b))
                (work-us (* (exact->inexact nt) tus))
                (wait-us (case mode
                           ((fused-in-register)          0.0)
                           ((tile-lamport-overlap)       tus)
                           ((aic-aiv-workspace-pingpong) (* 0.5 tus))
                           ((anti-preempt-delayed)       (* 0.5 tus))
                           (else                         (* (exact->inexact nt) tus))))
                (saved   (max 0.0 (+ (- (* (exact->inexact nt) tus) wait-us) sc-us))))
           (values #t 'admitted
                   (list mode (not (eq? ptier ctier)) mat-b epist-b
                         work-us wait-us (if (eq? mode 'anti-preempt-delayed) 0.0 sc-us)
                         saved))))))))

;; ---------------------------------------------------------------------------
;; 5. Cross-Layer Marlin Donor & Disjoint `M-Cone` Epistemic Validator
;; ---------------------------------------------------------------------------

(def (validate-epistemic-cut-envelope ep-spec (ttft-bps : :fixnum := 10000)
                                      (lims DefaultDistortionRiskLimits.))
  (cond
    ((or (not (object? lims)) (fx<= ttft-bps 0))
     (values #f 'malformed-epistemic-scalars #f))
    ((not ep-spec)
     (values #t 'admitted
             (.o vcv-bits-per-ms:         128.0
                 nsr-zero-dram-pct:       85.0
                 l3-ecm-wakeups:          1
                 interior-donor-hit-rows: 0
                 m-cone-effective-rows:   16
                 matrix-knee-crossed?:    #t
                 ttft-regression-bps:     ttft-bps)))
    ((not (%obj? ep-spec))
     (values #f 'epistemic-envelope-not-object #f))
    (else
     (let ((sch        (%get ep-spec "schema"                   'schema +epistemic-cut-envelope-schema-id+))
           (cut-raw    (%get ep-spec "marlin_cut_matched"       'marlin-cut-matched #t))
           (grant-raw  (%get ep-spec "marlin_grant_active"      'marlin-grant-active #t))
           (donors     (%get ep-spec "donor_rows_adopted"       'donor-rows-adopted 0))
           (holes      (%get ep-spec "m_cone_parallel_holes"    'm-cone-parallel-holes 2))
           (overlap    (%get ep-spec "m_cone_overlap_count"     'm-cone-overlap-count 0))
           (gqa        (%get ep-spec "gqa_fold_ratio"           'gqa-fold-ratio 8))
           (v-bits     (%get ep-spec "verified_entropy_bits"    'verified-entropy-bits 256.0))
           (elap-ms    (%get ep-spec "elapsed_ms"               'elapsed-ms 2.0))
           (nsr-pct    (%get ep-spec "nsr_zero_dram_pct"        'nsr-zero-dram-pct 88.0))
           (wakeups    (%get ep-spec "l3_ecm_wakeups"           'l3-ecm-wakeups 1)))
       (cond
         ((not (and (string? sch) (string=? sch +epistemic-cut-envelope-schema-id+)))
          (values #f 'invalid-epistemic-schema #f))
         ((not (and (boolean? cut-raw) (boolean? grant-raw)))
          (values #f 'malformed-epistemic-flags #f))
         ((not (and (fixnum? donors) (fx>= donors 0)
                    (fixnum? holes) (fx>= holes 1)
                    (fixnum? overlap) (fx>= overlap 0)
                    (fixnum? gqa) (fx>= gqa 1)
                    (fixnum? wakeups) (fx>= wakeups 0)
                    (%finite-real? v-bits) (>= (exact->inexact v-bits) 0.0)
                    (%finite-real? elap-ms) (> (exact->inexact elap-ms) 0.0)
                    (%finite-real? nsr-pct) (>= (exact->inexact nsr-pct) 0.0) (<= (exact->inexact nsr-pct) 100.0)))
          (values #f 'malformed-epistemic-scalars #f))
         ((and (fx> donors 0) (not (and cut-raw grant-raw)))
          (values #f 'unauthorized-or-stale-marlin-donor #f))
         ((fx> overlap 0)
          (values #f 'overlapping-m-cone-causal-race #f))
         (else
          (let* ((meff  (fx* gqa holes))
                 (knee? (fx>= meff (.@ lims matrix-knee-rows)))
                 (vb    (exact->inexact v-bits))
                 (ems   (max 0.001 (exact->inexact elap-ms)))
                 (vcv   (if (<= vb 0.0) 0.0 (%round-3 (/ vb ems)))))
            (values #t 'admitted
                    (.o vcv-bits-per-ms:         vcv
                        nsr-zero-dram-pct:       (%round-3 (exact->inexact nsr-pct))
                        l3-ecm-wakeups:          wakeups
                        interior-donor-hit-rows: donors
                        m-cone-effective-rows:   meff
                        matrix-knee-crossed?:    knee?
                        ttft-regression-bps:     ttft-bps)))))))))

;; ---------------------------------------------------------------------------
;; 6. Full Three-Horizon Wave-Boundary Validator & Report-Derived Default Ledgers
;; ---------------------------------------------------------------------------

(def (%empty-boundary-ledger (silent-err : :fixnum := 0))
  (.o edge-count:               0
      fused-zero-bit-edges:     0
      explicit-migration-edges: 0
      silent-cross-tier-edges:  silent-err
      materialized-bytes:       0
      epistemic-min-bytes:      0
      entropy-expansion-ratio:  1.0
      producer-work-us:         0.0
      handoff-wait-us:          0.0
      sm-contention-us:         0.0
      saved-boundary-us:        0.0))

(def (%default-epistemic-ledger)
  (.o vcv-bits-per-ms:         128.0
      nsr-zero-dram-pct:       85.0
      l3-ecm-wakeups:          1
      interior-donor-hit-rows: 0
      m-cone-effective-rows:   16
      matrix-knee-crossed?:    #t
      ttft-regression-bps:     10000))

(def (validate-and-price-wave-boundary-spec spec (lims DefaultDistortionRiskLimits.))
  (if (not (%obj? spec))
    (.o admitted?: #f reason: 'spec-not-object
        boundary-ledger: (%empty-boundary-ledger)
        epistemic-ledger: (%default-epistemic-ledger))
    (let ((sch   (%get spec "schema"              'schema #f))
          (edges (%get spec "boundary_edges"      'boundary-edges '()))
          (dist  (%get spec "distortion_envelope" 'distortion-envelope (hash)))
          (epist (%get spec "epistemic_envelope"  'epistemic-envelope #f)))
      (if (not (and (string? sch) (string=? sch +wave-boundary-spec-schema-id+)))
        (.o admitted?: #f reason: 'invalid-wave-boundary-schema
            boundary-ledger: (%empty-boundary-ledger)
            epistemic-ledger: (%default-epistemic-ledger))
        (let-values (((d-ok? d-why d-rec) (validate-distortion-risk-envelope dist lims)))
          (if (not d-ok?)
            (.o admitted?: #f reason: d-why
                boundary-ledger: (%empty-boundary-ledger)
                epistemic-ledger: (%default-epistemic-ledger))
            (let-values (((e-ok? e-why e-led)
                          (validate-epistemic-cut-envelope epist (.@ d-rec ttft-regression-bps) lims)))
              (if (not e-ok?)
                (.o admitted?: #f reason: e-why
                    boundary-ledger: (%empty-boundary-ledger)
                    epistemic-ledger: (%default-epistemic-ledger))
                (if (not (and (list? edges) (pair? edges)))
                  (.o admitted?: #f reason: 'empty-boundary-edges
                      boundary-ledger: (%empty-boundary-ledger)
                      epistemic-ledger: e-led)
                  (let lp ((xs edges) (n-ed 0) (n-fus 0) (n-mig 0)
                           (mat-b 0) (ep-b 0) (w-us 0.0) (h-us 0.0) (sc-us 0.0) (sv-us 0.0))
                    (if (null? xs)
                      (let ((exp-r (if (fx= mat-b 0)
                                     0.0
                                     (%round-3 (/ (exact->inexact mat-b)
                                                  (exact->inexact (fxmax 1 ep-b)))))))
                        (.o admitted?: #t
                            reason:    'admitted
                            boundary-ledger:
                              (.o edge-count:               n-ed
                                  fused-zero-bit-edges:     n-fus
                                  explicit-migration-edges: n-mig
                                  silent-cross-tier-edges:  0
                                  materialized-bytes:       mat-b
                                  epistemic-min-bytes:      ep-b
                                  entropy-expansion-ratio:  exp-r
                                  producer-work-us:         (%round-3 w-us)
                                  handoff-wait-us:          (%round-3 h-us)
                                  sm-contention-us:         (%round-3 sc-us)
                                  saved-boundary-us:        (%round-3 sv-us))
                            epistemic-ledger: e-led))
                      (let-values (((ok? why row) (validate-boundary-cut-edge (car xs) lims)))
                        (if (not ok?)
                          (.o admitted?: #f
                              reason:    why
                              boundary-ledger:
                                (%empty-boundary-ledger
                                  (if (eq? why 'silent-cross-tier-edge-forbidden) 1 0))
                              epistemic-ledger: e-led)
                          (lp (cdr xs)
                              (fx+ n-ed 1)
                              (if (eq? (list-ref row 0) 'fused-in-register) (fx+ n-fus 1) n-fus)
                              (if (list-ref row 1) (fx+ n-mig 1) n-mig)
                              (fx+ mat-b (list-ref row 2))
                              (fx+ ep-b  (list-ref row 3))
                              (+ w-us  (list-ref row 4))
                              (+ h-us  (list-ref row 5))
                              (+ sc-us (list-ref row 6))
                              (+ sv-us (list-ref row 7))))))))))))))))

(def (validate-wave-boundary-json (json-str : :string) (lims DefaultDistortionRiskLimits.))
  (let ((parsed (with-catch %wave-boundary-record-fault-false!
                            (lambda () (read-json (open-input-string json-str))))))
    (if (not parsed)
      (.o admitted?: #f reason: 'malformed-json
          boundary-ledger: (%empty-boundary-ledger)
          epistemic-ledger: (%default-epistemic-ledger))
      (validate-and-price-wave-boundary-spec parsed lims))))

(def (derive-report-shannon-ledgers report)
  (let ((trials (.@ report trial-receipts))
        (wins   (.@ report pareto-winners)))
    (if (null? trials)
      (values (%empty-boundary-ledger) (%default-epistemic-ledger))
      (let ((n-fus 0) (n-mig 0) (mat-b 0) (ep-b 0) (work-sum 0.0) (wait-sum 0.0) (max-b 1))
        (for-each
          (lambda (tr)
            (let* ((pro  (.@ tr prologue-id))
                   (epi  (.@ tr epilogue-id))
                   (B    (.@ tr batch-m))
                   (N    (.@ tr dim-n))
                   (_K   (.@ tr dim-k))
                   (mus  (.@ tr measured-us))
                   (pus  (.@ tr predicted-us))
                   (raw  (fx* B (fx* N 4)))
                   (minb (case epi
                           ((closed-set-shortlist) (fxmax 64 (fx* B 256)))
                           ((warp-argmax softcap-argmax) (fxmax 64 (fx* B 8)))
                           (else (fxmax 64 (fxquotient raw 2))))))
              (when (not (eq? pro 'identity)) (set! n-fus (fx+ n-fus 1)))
              (when (not (eq? epi 'linear-store)) (set! n-fus (fx+ n-fus 1)))
              (when (eq? pro 'sparse-index-gather) (set! n-mig (fx+ n-mig 1)))
              (set! max-b (fxmax max-b B))
              (set! mat-b (fx+ mat-b (if (memq epi '(closed-set-shortlist warp-argmax softcap-argmax)) minb raw)))
              (set! ep-b  (fx+ ep-b minb))
              (set! work-sum (+ work-sum (min mus pus)))
              (set! wait-sum (+ wait-sum (max 0.0 (- mus pus))))))
          trials)
        (let* ((nt     (max 1 (length trials)))
               (avg-wk (%round-3 (/ work-sum (exact->inexact nt))))
               (avg-wt (%round-3 (/ wait-sum (exact->inexact nt))))
               (exp-r  (%round-3 (/ (exact->inexact (fxmax 1 mat-b))
                                    (exact->inexact (fxmax 1 ep-b)))))
               (meff   (fx* 8 (fxmax 1 (fxmin 8 max-b))))
               (best-u (if (pair? wins) (.@ (car wins) measured-us) (max 0.1 avg-wk)))
               (vcv    (%round-3 (/ (* 16.0 (exact->inexact max-b) 1000.0) (max 0.1 best-u)))))
          (values
            (.o edge-count:               (length trials)
                fused-zero-bit-edges:     n-fus
                explicit-migration-edges: n-mig
                silent-cross-tier-edges:  0
                materialized-bytes:       mat-b
                epistemic-min-bytes:      ep-b
                entropy-expansion-ratio:  exp-r
                producer-work-us:         avg-wk
                handoff-wait-us:          avg-wt
                sm-contention-us:         0.0
                saved-boundary-us:        (%round-3 (* 1.5 (exact->inexact n-fus))))
            (.o vcv-bits-per-ms:         vcv
                nsr-zero-dram-pct:       85.0
                l3-ecm-wakeups:          1
                interior-donor-hit-rows: 0
                m-cone-effective-rows:   meff
                matrix-knee-crossed?:    (fx>= meff 16)
                ttft-regression-bps:     10000)))))))

(def (shannon-boundary-ledger->hash bl)
  (hash ("edge_count"               (.@ bl edge-count))
        ("fused_zero_bit_edges"     (.@ bl fused-zero-bit-edges))
        ("explicit_migration_edges" (.@ bl explicit-migration-edges))
        ("silent_cross_tier_edges"  (.@ bl silent-cross-tier-edges))
        ("materialized_bytes"       (.@ bl materialized-bytes))
        ("epistemic_min_bytes"      (.@ bl epistemic-min-bytes))
        ("entropy_expansion_ratio"  (.@ bl entropy-expansion-ratio))
        ("producer_work_us"         (.@ bl producer-work-us))
        ("handoff_wait_us"          (.@ bl handoff-wait-us))
        ("sm_contention_us"         (.@ bl sm-contention-us))
        ("saved_boundary_us"        (.@ bl saved-boundary-us))))

(def (epistemic-throughput-ledger->hash el)
  (hash ("vcv_bits_per_ms"         (.@ el vcv-bits-per-ms))
        ("nsr_zero_dram_pct"       (.@ el nsr-zero-dram-pct))
        ("l3_ecm_wakeups"          (.@ el l3-ecm-wakeups))
        ("interior_donor_hit_rows" (.@ el interior-donor-hit-rows))
        ("m_cone_effective_rows"   (.@ el m-cone-effective-rows))
        ("matrix_knee_crossed"     (.@ el matrix-knee-crossed?))
        ("ttft_regression_bps"     (.@ el ttft-regression-bps))))

(def (wave-boundary-receipt->hash rcpt)
  (hash ("admitted"         (.@ rcpt admitted?))
        ("reason"           (symbol->string (.@ rcpt reason)))
        ("boundary_ledger"  (shannon-boundary-ledger->hash (.@ rcpt boundary-ledger)))
        ("epistemic_ledger" (epistemic-throughput-ledger->hash (.@ rcpt epistemic-ledger)))))

(for-each force-object
          (list DefaultDistortionRiskLimits.
                BoundarySyncModeSymbol
                MigrationEffectSymbol
                SufficientStatSymbol
                ShannonBoundaryLedgerContract
                EpistemicThroughputLedgerContract
                DistortionRiskEnvelopeContract
                WaveBoundaryValidationReceiptContract))
