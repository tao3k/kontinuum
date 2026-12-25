;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Three-Horizon External Tuning Diagnostic, Shannon Boundary &
;;; Epistemic Ledger Protocol (`kernel/tile-crucible/llm-feedback.ss`).
;;;
;;; Projects `TileCrucibleReportContract` (plus optional Horizon-2/3 wave-boundary
;;; validation receipt) into a single canonical, unversioned JSON packet
;;; (`schema: "crucible/llm-feedback"`) consumable by external tuners (Weaver / Marlin):
;;;   1. Stage-A/B Formal Gate Status & L1/L2 CAS Tier (`l1-std-cache`,
;;;      `l2-disk-cas`, `cold-executed`, `mixed-cas`, `gate-blocked`, `empty-gate`)
;;;   2. Horizon-1 Intra-Kernel Pareto Residual Summary & Calibrated Multipliers
;;;   3. Horizon-2 Inter-Kernel Shannon Boundary Ledger (`entropy_expansion_ratio`,
;;;      `fused_zero_bit_edges`, `silent_cross_tier_edges == 0`, `saved_boundary_us`)
;;;   4. Horizon-3 Cross-Layer Epistemic Throughput Ledger (`vcv_bits_per_ms`,
;;;      `nsr_zero_dram_pct`, `interior_donor_hit_rows`, `m_cone_effective_rows`)
;;;   5. Per-(Shape, Batch) Pareto Frontier Winners & Closed-Alphabet Mutation Hints
;;;
;;; Strictly ZERO C/FFI, ZERO raw vendor tokens, ZERO `Any`, ZERO `eval`,
;;; ZERO legacy `v1`/`v2` compatibility splits.

(import :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .cc object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool Or Exactly List element?)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
                 +tile-op-spec-schema-id+)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        "./formal-cas.ss"
        "./crucible.ss"
        "./wave-boundary.ss" :std/sync/atomic)

(export
  +tile-crucible-llm-feedback-schema-id+
  FormalCasTierSymbol
  CrucibleNextActionSymbol
  CrucibleMutationHintContract
  CrucibleLlmFeedbackContract
  formal-cas-tier-valid?
  crucible-next-action-valid?
  formal-gate-accounting-valid?
  classify-formal-cas-tier
  derive-crucible-mutation-hints
  build-crucible-llm-feedback
  crucible-llm-feedback->hash
  crucible-llm-feedback->json
  crucible-report->llm-feedback-hash
  crucible-report->llm-feedback-json
  parse-crucible-llm-feedback-json llm-feedback-fault-count reset-llm-feedback-fault-count!)
(def *llm-feedback-fault-count* (make-atomic-fxbox 0)) (def (llm-feedback-fault-count) => :fixnum (atomic-fxbox-ref *llm-feedback-fault-count* (memory-order acquire))) (def (reset-llm-feedback-fault-count!) => :void (atomic-fxbox-set! *llm-feedback-fault-count* 0 (memory-order release)) (void)) (def (%llm-feedback-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *llm-feedback-fault-count* 1 (memory-order relaxed)) #f)

(def +tile-crucible-llm-feedback-schema-id+ "crucible/llm-feedback")

;; ---------------------------------------------------------------------------
;; 1. Canonical Symbolic Types & Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type FormalCasTierSymbol
  (Or (Exactly 'l1-std-cache)
      (Exactly 'l2-disk-cas)
      (Exactly 'cold-executed)
      (Exactly 'mixed-cas)
      (Exactly 'empty-gate)
      (Exactly 'gate-blocked)))

(define-type CrucibleNextActionSymbol
  (Or (Exactly 'crystallize-pareto-front)
      (Exactly 'mutate-schedule-axes)
      (Exactly 'mutate-wave-boundary-cut)
      (Exactly 'repair-formal-or-premises)
      (Exactly 'repair-operator-invariants)))

(define-type CrucibleMutationHintContract
  (.cc (Record bottleneck:       [TileBottleneckSymbol]
               occurrence-count: [PositiveInt]
               worst-pso:        [String]
               recommended-axis: [Symbol]
               action-directive: [String]
               suggested-values: [(List String)])
       identity: 'kontinuum.kernel.tile-crucible.mutation-hint))

(define-type CrucibleLlmFeedbackContract
  (.cc (Record schema:                  [String]
               crucible-id:             [Symbol]
               admitted?:               [Bool]
               status-reason:           [Symbol]
               formal-policy:           [FormalGatePolicySymbol]
               formal-dag-digest:       [String]
               formal-cas-tier:         [FormalCasTierSymbol]
               formal-total-nodes:      [NonNegativeInt]
               formal-l1-hits:          [NonNegativeInt]
               formal-l2-hits:          [NonNegativeInt]
               formal-skipped:          [NonNegativeInt]
               formal-executed:         [NonNegativeInt]
               premise-bridge-ok?:      [Bool]
               candidate-count:         [NonNegativeInt]
               invariant-l1-hits:       [NonNegativeInt]
               trials-executed:         [NonNegativeInt]
               all-invariants-ok?:      [Bool]
               peak-dram-roof-pct:      [NonNegativeReal]
               peak-comp-roof-pct:      [NonNegativeReal]
               mean-residual-ratio:     [NonNegativeReal]
               coalesced-narrow-factor: [NonNegativeReal]
               zero-shift-factor:       [NonNegativeReal]
               fp32-epilogue-factor:    [NonNegativeReal]
               pareto-winners:          [(List TileCrucibleWinnerContract)]
               boundary-ledger:         [ShannonBoundaryLedgerContract]
               epistemic-ledger:        [EpistemicThroughputLedgerContract]
               mutation-hints:          [(List CrucibleMutationHintContract)]
               next-action:             [CrucibleNextActionSymbol])
       identity: 'kontinuum.kernel.tile-crucible.llm-feedback))

;; ---------------------------------------------------------------------------
;; 2. Formal CAS Tier Classifier & Bottleneck-to-Mutation Prescriber
;; ---------------------------------------------------------------------------

(def (formal-cas-tier-valid? sym) => :boolean
  (if (memq sym '(l1-std-cache l2-disk-cas cold-executed mixed-cas empty-gate gate-blocked))
    #t
    #f))

(def (crucible-next-action-valid? sym) => :boolean
  (if (memq sym '(crystallize-pareto-front
                  mutate-schedule-axes
                  mutate-wave-boundary-cut
                  repair-formal-or-premises
                  repair-operator-invariants))
    #t
    #f))

(def (formal-gate-accounting-valid? tot l1 l2 exec) => :boolean
  (and (fixnum? tot) (fx>= tot 0)
       (fixnum? l1) (fx>= l1 0)
       (fixnum? l2) (fx>= l2 0)
       (fixnum? exec) (fx>= exec 0)
       (fx<= (fx+ l1 (fx+ l2 exec)) tot)))

(def (%round-3 (v : :flonum)) => :flonum
  (unless (and (flonum? v) (finite? v))
    (error "llm-feedback: non-finite flonum metric" v))
  (/ (round (* v 1000.0)) 1000.0))

(def (classify-formal-cas-tier fg) => :symbol
  (let ((ok?   (.@ fg admitted?))
        (tot   (.@ fg total-formal-nodes))
        (l1    (.@ fg l1-hits))
        (l2    (.@ fg l2-hits))
        (exec  (.@ fg executed-count)))
    (unless (boolean? ok?)
      (error "classify-formal-cas-tier: admitted? must be boolean" ok?))
    (unless (formal-gate-accounting-valid? tot l1 l2 exec)
      (error "classify-formal-cas-tier: inconsistent formal-gate node accounting"
             (list 'tot tot 'l1 l1 'l2 l2 'exec exec)))
    (cond
      ((not ok?)                                    'gate-blocked)
      ((fx= tot 0)                                  'empty-gate)
      ((and (fx= l1 tot) (fx= l2 0) (fx= exec 0))   'l1-std-cache)
      ((and (fx= l2 tot) (fx= l1 0) (fx= exec 0))   'l2-disk-cas)
      ((and (fx= exec tot) (fx= l1 0) (fx= l2 0))   'cold-executed)
      (else                                         'mixed-cas))))

(def (%prescription-for-bottleneck (bneck : :symbol))
  (case bneck
    ((bank-conflict-layout)
     (values 'profile
             "Eliminate shared-SRAM 32-bank stride conflicts by switching to pad4 or pad8 schedules."
             '("narrow-verify-8-pad4" "narrow-verify-16-pad4" "narrow-verify-16-pad8")))
    ((sram-warp-occupancy-starved)
     (values 'profile
             "Reduce per-threadgroup SRAM footprint or split over-fused edge via tile-lamport-overlap."
             '("narrow-verify-8-pad4" "narrow-verify-8-w4" "hoisted-gemv-4")))
    ((sub-128b-dram-burst-scatter)
     (values 'quant
             "Widen contiguous row-chunk DRAM burst size via wider bk or denser block quantizer."
             '("q8_0" "q6_k" "q4_k")))
    ((grid-cu-starvation)
     (values 'base_op
             "Increase total threadgroups across compute units via narrower tile-M/N or hoisted GEMV."
             '("zero-shift-hoisted" "narrow-verify-8-pad4")))
    ((compute-mma-bound)
     (values 'accum_prec
             "Saturate matrix engine throughput with FP16 accumulator or BM=64 mega-prefill schedule."
             '("fp16-high-throughput" "mega-prefill-64")))
    (else
     (values 'sync_mode
             "Near intra-kernel Pareto envelope: eliminate inter-kernel DRAM expansion via fused-in-register or closed-set-shortlist."
             '("fused-in-register" "tile-lamport-overlap" "closed-set-shortlist")))))

(def +ordered-bottlenecks+
  '(bank-conflict-layout
    sram-warp-occupancy-starved
    sub-128b-dram-burst-scatter
    grid-cu-starvation
    compute-mma-bound
    memory-transfer-bound))

(def (derive-crucible-mutation-hints (trials : :list)) => :list
  (let ((counts       (make-hash-table-eq))
        (worst-us     (make-hash-table-eq))
        (worst-pso-ht (make-hash-table-eq)))
    (for-each
      (lambda (tr)
        (let* ((b   (.@ tr dominant-bottleneck))
               (us  (.@ tr measured-us))
               (pso (.@ tr pso-name))
               (c0  (hash-ref counts b 0))
               (w0  (hash-ref worst-us b -1.0)))
          (unless (and (flonum? us) (finite? us) (>= us 0.0))
            (error "derive-crucible-mutation-hints: non-finite or negative measured-us" us))
          (hash-put! counts b (fx+ c0 1))
          (when (> us w0)
            (hash-put! worst-us b us)
            (hash-put! worst-pso-ht b pso))))
      trials)
    (let lp ((bs +ordered-bottlenecks+) (acc '()))
      (if (null? bs)
        (reverse acc)
        (let* ((b   (car bs))
               (cnt (hash-ref counts b 0)))
          (if (fx= cnt 0)
            (lp (cdr bs) acc)
            (let-values (((axis directive vals) (%prescription-for-bottleneck b)))
              (lp (cdr bs)
                  (cons (.o bottleneck:       b
                            occurrence-count: cnt
                            worst-pso:        (hash-ref worst-pso-ht b "")
                            recommended-axis: axis
                            action-directive: directive
                            suggested-values: vals)
                        acc)))))))))

;; ---------------------------------------------------------------------------
;; 3. Contract-Verified Feedback Builder & Unified JSON Serializer / Parser
;; ---------------------------------------------------------------------------

(def (%compute-pareto-residual-aggregates (trials : :list))
  (if (null? trials)
    (values 0.0 0.0 0.0)
    (let lp ((xs trials) (max-d 0.0) (max-c 0.0) (sum-r 0.0) (n 0))
      (if (null? xs)
        (values (%round-3 max-d)
                (%round-3 max-c)
                (%round-3 (/ sum-r (exact->inexact (max 1 n)))))
        (let* ((tr (car xs))
               (dr (.@ tr dram-roof-pct))
               (cr (.@ tr compute-roof-pct))
               (rr (.@ tr residual-ratio)))
          (unless (and (flonum? dr) (finite? dr) (>= dr 0.0)
                       (flonum? cr) (finite? cr) (>= cr 0.0)
                       (flonum? rr) (finite? rr) (>= rr 0.0))
            (error "llm-feedback: non-finite or negative Pareto trial metrics"
                   (list dr cr rr)))
          (lp (cdr xs)
              (max max-d dr)
              (max max-c cr)
              (+ sum-r rr)
              (fx+ n 1)))))))

(def (%decide-next-action report
                          (hints : :list)
                          (peak-dram : :flonum)
                          (peak-comp : :flonum)
                          b-ledger)
  => :symbol
  (let ((fg (.@ report formal-gate)))
    (cond
      ((not (.@ fg admitted?))         'repair-formal-or-premises)
      ((not (.@ report all-invariants-ok?)) 'repair-operator-invariants)
      ((not (.@ report admitted?))     'mutate-schedule-axes)
      ((> (.@ b-ledger entropy-expansion-ratio) 4.0)
       'mutate-wave-boundary-cut)
      ((and (or (>= peak-dram 70.0) (>= peak-comp 70.0))
            (not (let lp ((hs hints))
                   (and (pair? hs)
                        (or (memq (.@ (car hs) bottleneck)
                                  '(bank-conflict-layout
                                    sram-warp-occupancy-starved
                                    sub-128b-dram-burst-scatter))
                            (lp (cdr hs)))))))
       'crystallize-pareto-front)
      (else 'mutate-schedule-axes))))

(def (%resolve-shannon-ledgers report wb-opt)
  (if (and (object? wb-opt)
           (element? WaveBoundaryValidationReceiptContract wb-opt))
    (values (.@ wb-opt boundary-ledger) (.@ wb-opt epistemic-ledger))
    (derive-report-shannon-ledgers report)))

(def (build-crucible-llm-feedback
       report
       (base-cal : tile-solver-calibration := +default-tile-solver-calibration+)
       (wave-boundary-receipt #f))
  (let* ((fg     (.@ report formal-gate))
         (trials (.@ report trial-receipts))
         (hints  (derive-crucible-mutation-hints trials))
         (tier   (classify-formal-cas-tier fg))
         (cal    (calibrate-solver-from-crucible-report report base-cal)))
    (let-values (((pk-d pk-c mean-r) (%compute-pareto-residual-aggregates trials))
                 ((b-led e-led)      (%resolve-shannon-ledgers report wave-boundary-receipt)))
      (let* ((wb-bad? (and (object? wave-boundary-receipt)
                           (element? WaveBoundaryValidationReceiptContract wave-boundary-receipt)
                           (not (.@ wave-boundary-receipt admitted?))))
             (adm?    (and (.@ report admitted?) (not wb-bad?)))
             (rsn     (if wb-bad? (.@ wave-boundary-receipt reason) (.@ report reason)))
             (nxt     (if wb-bad?
                        'mutate-wave-boundary-cut
                        (%decide-next-action report hints pk-d pk-c b-led))))
        (.o schema:                  +tile-crucible-llm-feedback-schema-id+
            crucible-id:             (.@ report crucible-id)
            admitted?:               adm?
            status-reason:           rsn
            formal-policy:           (.@ fg policy)
            formal-dag-digest:       (.@ fg dag-digest)
            formal-cas-tier:         tier
            formal-total-nodes:      (.@ fg total-formal-nodes)
            formal-l1-hits:          (.@ fg l1-hits)
            formal-l2-hits:          (.@ fg l2-hits)
            formal-skipped:          (.@ fg skipped-count)
            formal-executed:         (.@ fg executed-count)
            premise-bridge-ok?:      (.@ fg premise-bridge-ok?)
            candidate-count:         (.@ report candidate-count)
            invariant-l1-hits:       (.@ report invariant-l1-hits)
            trials-executed:         (.@ report trials-executed)
            all-invariants-ok?:      (.@ report all-invariants-ok?)
            peak-dram-roof-pct:      pk-d
            peak-comp-roof-pct:      pk-c
            mean-residual-ratio:     mean-r
            coalesced-narrow-factor: (%round-3 (tile-solver-calibration-coalesced-narrow-factor cal))
            zero-shift-factor:       (%round-3 (tile-solver-calibration-zero-shift-factor cal))
            fp32-epilogue-factor:    (%round-3 (tile-solver-calibration-fp32-epilogue-factor cal))
            pareto-winners:          (.@ report pareto-winners)
            boundary-ledger:         b-led
            epistemic-ledger:        e-led
            mutation-hints:          hints
            next-action:             nxt)))))

(def (crucible-llm-feedback->hash fb)
  (hash
    ("schema"                    (.@ fb schema))
    ("target_spec_schema"        +tile-op-spec-schema-id+)
    ("wave_boundary_spec_schema" +wave-boundary-spec-schema-id+)
    ("epistemic_spec_schema"     +epistemic-cut-envelope-schema-id+)
    ("crucible_id"               (symbol->string (.@ fb crucible-id)))
    ("admitted"                  (.@ fb admitted?))
    ("status_reason"             (symbol->string (.@ fb status-reason)))
    ("next_action"               (symbol->string (.@ fb next-action)))
    ("formal_gate"
     (hash ("admitted"          (not (eq? (.@ fb formal-cas-tier) 'gate-blocked)))
           ("policy"            (symbol->string (.@ fb formal-policy)))
           ("dag_digest"        (.@ fb formal-dag-digest))
           ("cas_tier"          (symbol->string (.@ fb formal-cas-tier)))
           ("total_nodes"       (.@ fb formal-total-nodes))
           ("l1_hits"           (.@ fb formal-l1-hits))
           ("l2_hits"           (.@ fb formal-l2-hits))
           ("skipped_count"     (.@ fb formal-skipped))
           ("executed_count"    (.@ fb formal-executed))
           ("premise_bridge_ok" (.@ fb premise-bridge-ok?))))
    ("invariants"
     (hash ("all_invariants_ok" (.@ fb all-invariants-ok?))
           ("candidate_count"   (.@ fb candidate-count))
           ("invariant_l1_hits" (.@ fb invariant-l1-hits))
           ("trials_executed"   (.@ fb trials-executed))))
    ("pareto_residual_summary"
     (hash ("peak_dram_roof_pct"  (.@ fb peak-dram-roof-pct))
           ("peak_comp_roof_pct"  (.@ fb peak-comp-roof-pct))
           ("mean_residual_ratio" (.@ fb mean-residual-ratio))))
    ("calibrated_solver_factors"
     (hash ("coalesced_narrow_factor" (.@ fb coalesced-narrow-factor))
           ("zero_shift_factor"       (.@ fb zero-shift-factor))
           ("fp32_epilogue_factor"    (.@ fb fp32-epilogue-factor))))
    ("boundary_ledger"
     (shannon-boundary-ledger->hash (.@ fb boundary-ledger)))
    ("epistemic_ledger"
     (epistemic-throughput-ledger->hash (.@ fb epistemic-ledger)))
    ("pareto_winners"
     (map (lambda (w)
            (hash ("batch_m"             (.@ w batch-m))
                  ("dim_n"               (.@ w dim-n))
                  ("dim_k"               (.@ w dim-k))
                  ("winner_pso"          (.@ w winner-pso))
                  ("winner_content_key"  (.@ w winner-content-key))
                  ("measured_us"         (%round-3 (.@ w measured-us)))
                  ("dram_roof_pct"       (%round-3 (.@ w dram-roof-pct)))
                  ("dominant_bottleneck" (symbol->string (.@ w dominant-bottleneck)))))
          (.@ fb pareto-winners)))
    ("mutation_hints"
     (map (lambda (h)
            (hash ("bottleneck"        (symbol->string (.@ h bottleneck)))
                  ("occurrence_count"  (.@ h occurrence-count))
                  ("worst_pso"         (.@ h worst-pso))
                  ("recommended_axis"  (symbol->string (.@ h recommended-axis)))
                  ("action_directive"  (.@ h action-directive))
                  ("suggested_values"  (.@ h suggested-values))))
          (.@ fb mutation-hints)))))

(def (crucible-llm-feedback->json fb) => :string
  (:- (json->string (crucible-llm-feedback->hash fb)) :string))

(def (crucible-report->llm-feedback-hash
       report
       (base-cal : tile-solver-calibration := +default-tile-solver-calibration+)
       (wave-boundary-receipt #f))
  (crucible-llm-feedback->hash
    (build-crucible-llm-feedback report base-cal wave-boundary-receipt)))

(def (crucible-report->llm-feedback-json
       report
       (base-cal : tile-solver-calibration := +default-tile-solver-calibration+)
       (wave-boundary-receipt #f))
  => :string
  (json->string
    (crucible-report->llm-feedback-hash report base-cal wave-boundary-receipt)))

(def (%normalize-json-tree v)
  (cond
    ((WAList? v)
     (map (lambda (kv) (cons (car kv) (%normalize-json-tree (cdr kv))))
          (json->alist v)))
    ((hash-table? v)
     (let ((acc '()))
       (hash-for-each
         (lambda (k val)
           (set! acc (cons (cons k (%normalize-json-tree val)) acc)))
         v)
       acc))
    ((list? v)
     (map %normalize-json-tree v))
    (else v)))

(def (%alist-of-pairs? x) => :boolean
  (if (and (pair? x)
           (let lp ((xs x))
             (cond
               ((null? xs) #t)
               ((and (pair? xs) (pair? (car xs))) (lp (cdr xs)))
               (else #f))))
    #t
    #f))

(def (%valid-next-action-string? s) => :boolean
  (and (string? s)
       (crucible-next-action-valid? (string->symbol s))))

(def (parse-crucible-llm-feedback-json (json-str : :string))
  (let ((raw (with-catch %llm-feedback-record-fault-false!
                         (lambda () (read-json (open-input-string json-str))))))
    (if (not raw)
      #f
      (let* ((al  (%normalize-json-tree raw))
             (sch (and (%alist-of-pairs? al) (assoc "schema" al)))
             (cid (and (%alist-of-pairs? al) (assoc "crucible_id" al)))
             (adm (and (%alist-of-pairs? al) (assoc "admitted" al)))
             (nxt (and (%alist-of-pairs? al) (assoc "next_action" al)))
             (fg  (and (%alist-of-pairs? al) (assoc "formal_gate" al)))
             (bl  (and (%alist-of-pairs? al) (assoc "boundary_ledger" al)))
             (el  (and (%alist-of-pairs? al) (assoc "epistemic_ledger" al))))
        (if (and sch (equal? (cdr sch) +tile-crucible-llm-feedback-schema-id+)
                 cid (string? (cdr cid)) (fx> (string-length (cdr cid)) 0)
                 adm (boolean? (cdr adm))
                 nxt (%valid-next-action-string? (cdr nxt))
                 fg  (%alist-of-pairs? (cdr fg))
                 bl  (%alist-of-pairs? (cdr bl))
                 el  (%alist-of-pairs? (cdr el)))
          al
          (%llm-feedback-record-fault-false! 'invalid-schema))))))

(for-each force-object
          (list FormalCasTierSymbol
                CrucibleNextActionSymbol
                CrucibleMutationHintContract
                CrucibleLlmFeedbackContract))
