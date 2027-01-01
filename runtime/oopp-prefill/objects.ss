;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone OOPP Prefill Runtime Module (`ADR-0097`: Out-of-Order
;;; Pyramidal & Phase-Disaggregated Prefill, `runtime/oopp-prefill/objects.ss`,
;;; `REQ-EMMU-48`):
;;;   - Strictly separated from `runtime/epistemic-attention/` (sequence-mixing).
;;;   - Owns OOPP out-of-order streaming chunk waves, pyramidal token retention
;;;     schedules (`pyramidal-retention-bps in [2500..10000]`), zero-rollback
;;;     read-only speculative prefix commit (`read-only-eval? => commit-len = 0`),
;;;     and open-world disjoint hybrid single-CB layer-mask planning (`0` host syncs).
;;;   - Consumes `runtime/epistemic-attention/` cleanly by `SequenceMixingLayerContract`.

(import :clan/poo/object
        (only-in :clan/poo/object force-object)
        (only-in :clan/poo/type Type. Record define-type String Bool List Symbol Object element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/objects
                 SequenceMixingLayerContract
                 SuperWarpSparseAttention.
                 ChunkedWyGdnRecurrence.)
        (only-in :tao3k/kontinuum/std/lease/moe-exfold-tripath
                 ProtectedSpineMaskProto.
                 make-protected-spine-mask
                 ExFoldTableProto.
                 make-exfold-table
                 classify-single-moe-route)
        "policies.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export +oopp-prefill-contract-version+
        +oopp-prefill-max-layers+
        +oopp-prefill-default-chunk-tokens+
        (struct-out oopp-chunk-plan)
        (struct-out oopp-hybrid-schedule)
        (struct-out oopp-pyramid-plan)
        (struct-out oopp-exfold-policy)
        (struct-out oopp-stream-lease)
        OoppChunkPlanType
        OoppHybridScheduleType
        OoppPrefillSchedulerContract
        OoppPrefillBoundaryContract.
        OoppPrefillScheduler.
        OoppPyramidCurve.
        OoppExFoldGpuPolicy.
        OoppPriorityWaveQueue.
        OoppEpistemicBypassPolicy.
        select-epistemic-bypass-k
        compute-adaptive-survival-bps
        OnlineExFoldCentroidPolicy.
        SlcHotExpertAffinityPolicy.
        ZeroPenaltyContextGovernor.
        plan-zero-penalty-context-regime
        MegaWaveAmortizationPolicy.
        SerpentineSlcSchedulePolicy.
        plan-megawave-slc-dispatch
        OoppSuperwaveHeteroPolicy.
        ProtectedSpineMaskProto.
        make-protected-spine-mask
        ExFoldTableProto.
        make-exfold-table
        make-oopp-prefill-scheduler
        oopp-register-layer-kind
        oopp-layer-kind-count
        plan-oopp-chunk
        slice-prompt-into-oopp-chunks
        plan-oopp-hybrid-schedule
        plan-oopp-pyramid-curve
        oopp-effective-compute-ratio-bps
        plan-oopp-exfold-policy
        sort-oopp-waves-out-of-order
        settle-oopp-stream-lease
        plan-oopp-hetero-pingpong
        verify-oopp-prefill-plan!
        oopp-hybrid-masks-valid?
        oopp-exfold-admit-bounds-valid?
        oopp-prefill-objects-sealed?)

(def +oopp-prefill-contract-version+     1)
(def +oopp-prefill-max-layers+           64)
(def +oopp-prefill-default-chunk-tokens+ 32)

;;; Gerbil v0.19 typed final structs for OOPP out-of-order pyramidal prefill waves.
(defstruct oopp-chunk-plan
  ((wave-id                 : :fixnum)
   (phase                   : :symbol)   ;; 'oopp-prefill | 'decode | 'speculative-verify
   (arrival-priority        : :fixnum)   ;; out-of-order stream rank (higher = earlier)
   (prompt-offset           : :fixnum)
   (batch-tokens            : :fixnum)
   (chunk-tokens            : :fixnum)
   (commit-len              : :fixnum)
   (pyramidal-retention-bps : :fixnum)   ;; 2500..10000 bps (10000 = full rectangular)
   (read-only-eval?         : :boolean)
   (host-syncs              : :fixnum))
  id: tao3k/kontinuum#oopp-chunk-plan
  transparent: #t
  final: #t)

(defstruct oopp-hybrid-schedule
  ((layer-count        : :fixnum)
   (attn-mask          : :integer)
   (gdn-mask           : :integer)
   (layer-kinds        : :list)
   (fp16-xnorm-direct? : :boolean)
   (host-syncs         : :fixnum))
  id: tao3k/kontinuum#oopp-hybrid-schedule
  transparent: #t
  final: #t)

;;; OOPP-1 AST-Protected Multi-Stage Pyramidal Depth Plan (`REQ-EMMU-52`, `ADR-0097`).
(defstruct oopp-pyramid-plan
  ((layer-count             : :fixnum)
   (batch-init              : :fixnum)
   (sink-tokens             : :fixnum)
   (local-tail-tokens       : :fixnum)
   (spine-pinned-count      : :fixnum)
   (pyramidal-prunable-mask : :integer)
   (layer-tokens            : :list)
   (effective-compute-bps   : :fixnum))
  id: tao3k/kontinuum#oopp-pyramid-plan
  transparent: #t
  final: #t)

;;; OOPP-3 GPU Loss-Gated ExFold Policy (`REQ-EMMU-52`, `ADR-0097`).
(defstruct oopp-exfold-policy
  ((tau-fold-bps            : :fixnum)
   (max-fold-fanin          : :fixnum)
   (audit-zero-ulp?         : :boolean)
   (protected-spine-immune? : :boolean))
  id: tao3k/kontinuum#oopp-exfold-policy
  transparent: #t
  final: #t)

;;; OOPP-4 Bounded Speculative Streaming Prefill Lease (`weaver` cancellation).
(defstruct oopp-stream-lease
  ((lease-quota-slices : :fixnum)
   (executed-slices    : :fixnum)
   (billed-slices      : :fixnum)
   (cancelled?         : :boolean))
  id: tao3k/kontinuum#oopp-stream-lease
  transparent: #t
  final: #t)

(define-type (OoppChunkPlanType @ Type.)
  .element?: oopp-chunk-plan?)

(define-type (OoppHybridScheduleType @ Type.)
  .element?: oopp-hybrid-schedule?)

(define-type OoppPrefillSchedulerContract
  (.cc (Record scheduler-id: [String]
               chunk-size: [Integer]
               pyramidal-retention-bps: [Integer]
               layer-kinds: [(List Object)]
               fp16-xnorm-direct?: [Bool]
               zero-host-sync?: [Bool])
       identity: 'kontinuum.oopp-prefill.scheduler))

;;; =========================================================================
;;; 1. OOPP Prefill Boundary Contract (Zero-Rollback Commit & Disjoint Masks)
;;; =========================================================================

(def (oopp-hybrid-masks-valid? layer-count attn-mask gdn-mask) => :boolean
  (if (and (fixnum? layer-count) (fx> layer-count 0) (fx<= layer-count +oopp-prefill-max-layers+)
           (exact-integer? attn-mask) (exact-integer? gdn-mask)
           (>= attn-mask 0) (>= gdn-mask 0)
           (= (bitwise-and attn-mask gdn-mask) 0)
           (let ((valid-mask (- (arithmetic-shift 1 layer-count) 1)))
             (= (bitwise-and (bitwise-ior attn-mask gdn-mask)
                             (bitwise-not valid-mask))
                0)))
    #t #f))

(def (%oopp-phase-valid? phase) => :boolean
  (if (or (eq? phase 'oopp-prefill) (eq? phase 'decode) (eq? phase 'speculative-verify)) #t #f))

(def (oopp-exfold-admit-bounds-valid? tau-fold-bps max-fold-fanin loss-bps target-fanin) => :boolean
  (if (and (fixnum? tau-fold-bps) (fixnum? max-fold-fanin)
           (fixnum? loss-bps) (fixnum? target-fanin)
           (fx> tau-fold-bps 0) (fx<= tau-fold-bps 10000)
           (fx> max-fold-fanin 0) (fx<= max-fold-fanin 32)
           (fx>= loss-bps 0) (fx< loss-bps tau-fold-bps)
           (fx>= target-fanin 0) (fx< target-fanin max-fold-fanin))
    #t #f))

(.def OoppPrefillBoundaryContract.
  contract-version: +oopp-prefill-contract-version+
  .valid-hybrid-masks?: oopp-hybrid-masks-valid?
  .validate-chunk-plan!:
    (lambda (plan)
      (unless (oopp-chunk-plan? plan)
        (error "OoppPrefillBoundaryContract.: expected oopp-chunk-plan"))
      (using (p plan :- oopp-chunk-plan)
        (unless (and (fx>= p.wave-id 0)
                     (%oopp-phase-valid? p.phase)
                     (fx>= p.prompt-offset 0)
                     (fx> p.batch-tokens 0)
                     (fx> p.chunk-tokens 0)
                     (fx>= p.commit-len 0)
                     (fx<= p.commit-len p.chunk-tokens)
                     (fx>= p.pyramidal-retention-bps 2500)
                     (fx<= p.pyramidal-retention-bps 10000)
                     (or (not p.read-only-eval?) (fx= p.commit-len 0))
                     (fx= p.host-syncs 0))
          (error "OoppPrefillBoundaryContract.: invalid oopp-chunk-plan invariants" p)))
      #t)
  .validate-hybrid-schedule!:
    (lambda (sched)
      (unless (oopp-hybrid-schedule? sched)
        (error "OoppPrefillBoundaryContract.: expected oopp-hybrid-schedule"))
      (using (s sched :- oopp-hybrid-schedule)
        (unless (and (oopp-hybrid-masks-valid? s.layer-count s.attn-mask s.gdn-mask)
                     (fx= s.host-syncs 0))
          (error "OoppPrefillBoundaryContract.: invalid oopp-hybrid-schedule" s)))
      #t))

;;; =========================================================================
;;; 2. Open-World Composable OOPP Prefill Scheduler
;;; =========================================================================

(.def OoppPrefillScheduler.
  scheduler-id: "kontinuum-oopp-prefill-v1"
  chunk-size: +oopp-prefill-default-chunk-tokens+
  pyramidal-retention-bps: 10000
  layer-kinds: (list SuperWarpSparseAttention. ChunkedWyGdnRecurrence.)
  fp16-xnorm-direct?: #t
  zero-host-sync?: #t)

(def (make-oopp-prefill-scheduler (scheduler-id : :string := "kontinuum-oopp-prefill-v1")
                                  (chunk-size : :fixnum := +oopp-prefill-default-chunk-tokens+)
                                  (pyramidal-retention-bps : :fixnum := 10000)
                                  (kinds : :list := (list SuperWarpSparseAttention. ChunkedWyGdnRecurrence.))
                                  (fp16-xnorm-direct? : :boolean := #t))
  (unless (and (> chunk-size 0) (<= chunk-size 512)
               (>= pyramidal-retention-bps 2500) (<= pyramidal-retention-bps 10000))
    (error "Invalid OoppPrefillScheduler bounds" chunk-size pyramidal-retention-bps))
  (for-each
    (lambda (k)
      (unless (element? SequenceMixingLayerContract k)
        (error "Invalid SequenceMixingLayer prototype in OoppPrefillScheduler" k)))
    kinds)
  (let ((s (.cc OoppPrefillScheduler.
                scheduler-id: scheduler-id
                chunk-size: chunk-size
                pyramidal-retention-bps: pyramidal-retention-bps
                layer-kinds: kinds
                fp16-xnorm-direct?: fp16-xnorm-direct?
                zero-host-sync?: #t)))
    (unless (element? OoppPrefillSchedulerContract s)
      (error "Invalid OoppPrefillScheduler" s))
    s))

(def (oopp-register-layer-kind sched layer-proto)
  (unless (element? SequenceMixingLayerContract layer-proto)
    (error "Cannot register non-conforming SequenceMixingLayer" layer-proto))
  (.cc sched layer-kinds: (append (.@ sched layer-kinds) (list layer-proto))))

(def (oopp-layer-kind-count sched)
  => :fixnum
  (length (.@ sched layer-kinds)))

(def (plan-oopp-chunk (wave-id : :fixnum)
                      (phase : :symbol)
                      (arrival-priority : :fixnum)
                      (prompt-offset : :fixnum)
                      (batch-tokens : :fixnum)
                      (chunk-tokens : :fixnum)
                      (commit-len : :fixnum)
                      (pyramidal-retention-bps : :fixnum)
                      (read-only-eval? : :boolean))
  => oopp-chunk-plan
  (let ((plan (make-oopp-chunk-plan wave-id phase arrival-priority prompt-offset
                                    batch-tokens chunk-tokens commit-len
                                    pyramidal-retention-bps read-only-eval? 0)))
    (.call OoppPrefillBoundaryContract. .validate-chunk-plan! plan)
    plan))

;;; Deterministic OOPP out-of-order chunk splitter for streaming tool outputs (`8K..64K+`).
(def (slice-prompt-into-oopp-chunks sched (wave-id-base : :fixnum) (total-tokens : :fixnum)
                                    (arrival-priority : :fixnum := 0))
  => :list
  (unless (and (fx>= wave-id-base 0) (fx>= total-tokens 0))
    (error "slice-prompt-into-oopp-chunks: invalid bounds" wave-id-base total-tokens))
  (let ((cs (:- (.@ sched chunk-size) :fixnum))
        (ret (:- (.@ sched pyramidal-retention-bps) :fixnum)))
    (let lp ((off 0) (wid wave-id-base) (acc '()))
      (if (fx>= off total-tokens)
        (reverse acc)
        (let* ((rem (fx- total-tokens off))
               (take (if (fx> rem cs) cs rem))
               (plan (plan-oopp-chunk wid 'oopp-prefill arrival-priority off
                                      take take take ret #f)))
          (lp (fx+ off take) (fx+ wid 1) (cons plan acc)))))))

(def (plan-oopp-hybrid-schedule sched
                                (layer-count : :fixnum)
                                (attn-mask : :integer)
                                (gdn-mask : :integer))
  => oopp-hybrid-schedule
  (let ((s (make-oopp-hybrid-schedule layer-count attn-mask gdn-mask
                                      (map (lambda (k) (.@ k kind)) (.@ sched layer-kinds))
                                      (.@ sched fp16-xnorm-direct?)
                                      0)))
    (.call OoppPrefillBoundaryContract. .validate-hybrid-schedule! s)
    s))

(def (verify-oopp-prefill-plan! plan-or-sched)
  (cond
   ((oopp-chunk-plan? plan-or-sched)
    (.call OoppPrefillBoundaryContract. .validate-chunk-plan! plan-or-sched))
   ((oopp-hybrid-schedule? plan-or-sched)
    (.call OoppPrefillBoundaryContract. .validate-hybrid-schedule! plan-or-sched))
   ((oopp-pyramid-plan? plan-or-sched)
    (.call OoppPyramidCurve. .validate-plan! plan-or-sched))
   (else (error "Unknown oopp-prefill plan artifact" plan-or-sched))))

;;; =========================================================================
;;; 3. Deep ADR-0097 OOPP Pillars: OOPP-1 Pyramidal Curve, OOPP-3 GPU ExFold,
;;;    and OOPP-4 Out-of-Order Affinity Wave Queue & Bounded Lease (`REQ-EMMU-52`)
;;; =========================================================================

(.def OoppPyramidCurve.
  min-retention-bps: 2500
  max-retention-bps: 10000
  .stage-bps-at-layer:
    (lambda (stages layer-idx)
      ;; `stages` is a list of `(start-layer . retention-bps)` ordered by ascending start-layer.
      (let lp ((xs stages) (cur 10000))
        (cond
         ((null? xs) cur)
         ((<= (caar xs) layer-idx) (lp (cdr xs) (cdar xs)))
         (else cur))))
  .validate-plan!:
    (lambda (plan)
      (unless (oopp-pyramid-plan? plan)
        (error "OoppPyramidCurve.: expected oopp-pyramid-plan"))
      (using (p plan :- oopp-pyramid-plan)
        (let ((floor-p (fxmax (fx+ p.sink-tokens p.local-tail-tokens) p.spine-pinned-count)))
          (unless (and (fx> p.layer-count 0) (fx<= p.layer-count +oopp-prefill-max-layers+)
                       (fx> p.batch-init 0) (fx<= p.batch-init 512)
                       (fx>= p.sink-tokens 0) (fx>= p.local-tail-tokens 0)
                       (fx>= p.spine-pinned-count 0)
                       (fx<= floor-p p.batch-init)
                       (fx= (length p.layer-tokens) p.layer-count)
                       (fx= (car p.layer-tokens) p.batch-init))
            (error "OoppPyramidCurve.: invalid top-level bounds" p))
          (let lp ((l 0) (prev p.batch-init) (xs p.layer-tokens))
            (unless (null? xs)
              (let ((cur (car xs)))
                (unless (and (fx> cur 0) (fx<= cur prev) (fx>= cur floor-p)
                             (fx>= (fx* cur 10000) (fx* p.batch-init min-retention-bps))
                             (or (fx= cur prev)
                                 (= (bitwise-and (arithmetic-shift p.pyramidal-prunable-mask (fx- 0 l)) 1) 1)))
                  (error "OoppPyramidCurve.: invariant violation at layer" l cur prev))
                (lp (fx+ l 1) cur (cdr xs)))))))
      #t))

(def (oopp-effective-compute-ratio-bps (batch-init : :fixnum) (layer-tokens : :list))
  => :fixnum
  (let ((n (length layer-tokens)))
    (if (or (<= batch-init 0) (= n 0))
      10000
      (let ((sum (let lp ((xs layer-tokens) (acc 0))
                   (if (null? xs) acc (lp (cdr xs) (+ acc (car xs)))))))
        (quotient (* sum 10000) (* n batch-init))))))

;;; Lowers an open-world depth retention curve into a verified per-layer active-token
;;; vector while strictly protecting GDN non-prunable boundaries (`pyramidal-prunable-mask`).
(def (plan-oopp-pyramid-curve (layer-count : :fixnum)
                              (batch-init : :fixnum)
                              (sink-tokens : :fixnum)
                              (local-tail-tokens : :fixnum)
                              (spine-pinned-count : :fixnum)
                              (pyramidal-prunable-mask : :integer)
                              (stages : :list))
  => oopp-pyramid-plan
  (unless (and (fx> layer-count 0) (fx<= layer-count +oopp-prefill-max-layers+)
               (fx> batch-init 0) (fx<= batch-init 512)
               (fx>= sink-tokens 0) (fx>= local-tail-tokens 0) (fx>= spine-pinned-count 0))
    (error "plan-oopp-pyramid-curve: invalid bounds" layer-count batch-init sink-tokens local-tail-tokens spine-pinned-count))
  (let* ((floor-p (fxmax (fx+ sink-tokens local-tail-tokens) spine-pinned-count))
         (min-25 (fxquotient (fx+ (fx* batch-init 2500) 9999) 10000))
         (hard-floor (fxmax floor-p min-25))
         (toks
          (let lp ((l 0) (prev batch-init) (acc '()))
            (if (fx>= l layer-count)
              (reverse acc)
              (let* ((bps (.call OoppPyramidCurve. .stage-bps-at-layer stages l))
                     (raw (fxmax hard-floor (fxquotient (fx* batch-init bps) 10000)))
                     (prunable? (= (bitwise-and (arithmetic-shift pyramidal-prunable-mask (fx- 0 l)) 1) 1))
                     (cur (cond
                           ((fx= l 0) batch-init)
                           ((not prunable?) prev)
                           (else (fxmin prev raw)))))
                (lp (fx+ l 1) cur (cons cur acc))))))
         (eff-bps (oopp-effective-compute-ratio-bps batch-init toks))
         (plan (make-oopp-pyramid-plan layer-count batch-init sink-tokens local-tail-tokens
                                       spine-pinned-count pyramidal-prunable-mask toks eff-bps)))
    (.call OoppPyramidCurve. .validate-plan! plan)
    plan))

(.def OoppExFoldGpuPolicy.
  default-tau-fold-bps: 0
  default-max-fold-fanin: 4
  .admit?:
    (lambda (policy is-protected? src-hot? dst-hot? loss-bps target-fanin)
      (using (p policy :- oopp-exfold-policy)
        (and (not is-protected?)
             (not p.audit-zero-ulp?)
             (not src-hot?)
             dst-hot?
             (oopp-exfold-admit-bounds-valid?
               p.tau-fold-bps p.max-fold-fanin loss-bps target-fanin)))))

(def (plan-oopp-exfold-policy (tau-fold-bps : :fixnum := 0)
                              (max-fold-fanin : :fixnum := 4))
  => oopp-exfold-policy
  (unless (and (fx>= tau-fold-bps 0) (fx<= tau-fold-bps 10000)
               (fx> max-fold-fanin 0) (fx<= max-fold-fanin 32))
    (error "Invalid OoppExFoldGpuPolicy bounds" tau-fold-bps max-fold-fanin))
  (make-oopp-exfold-policy tau-fold-bps max-fold-fanin (fx= tau-fold-bps 0) #t))

(def (%oopp-chunk-before? (a : oopp-chunk-plan) (b : oopp-chunk-plan)) => :boolean
  (let ((pa (oopp-chunk-plan-arrival-priority a))
        (pb (oopp-chunk-plan-arrival-priority b)))
    (if (or (fx> pa pb)
            (and (fx= pa pb)
                 (fx< (oopp-chunk-plan-prompt-offset a)
                      (oopp-chunk-plan-prompt-offset b))))
      #t #f)))

(.def OoppPriorityWaveQueue.
  .chunk-before?: %oopp-chunk-before?)

(def (%oopp-merge-chunks a b)
  (let lp ((xs a) (ys b) (acc '()))
    (cond
     ((null? xs) (append (reverse acc) ys))
     ((null? ys) (append (reverse acc) xs))
     ((%oopp-chunk-before? (car xs) (car ys))
      (lp (cdr xs) ys (cons (car xs) acc)))
     (else
      (lp xs (cdr ys) (cons (car ys) acc))))))

;;; Deterministic O(N log N) out-of-order merge sort by `(arrival-priority DESC, prompt-offset ASC)`.
(def (sort-oopp-waves-out-of-order (chunks : :list))
  => :list
  (let ms ((xs chunks) (n (length chunks)))
    (if (fx<= n 1)
      xs
      (let* ((half (fxarithmetic-shift-right n 1))
             (left (let sp ((k 0) (cur xs) (acc '()))
                     (if (fx>= k half) (reverse acc)
                       (sp (fx+ k 1) (cdr cur) (cons (car cur) acc)))))
             (right (list-tail xs half)))
        (%oopp-merge-chunks (ms left half) (ms right (fx- n half)))))))

;;; OOPP-4 bounded speculative-stream lease settlement (`billed <= executed <= lease-quota`).
(def (settle-oopp-stream-lease (lease-quota : :fixnum)
                               (executed : :fixnum)
                               (cancelled? : :boolean))
  => oopp-stream-lease
  (unless (and (> lease-quota 0) (>= executed 0))
    (error "Invalid OOPP stream lease bounds" lease-quota executed))
  (let* ((clamped-exec (min executed lease-quota))
         (billed clamped-exec))
    (make-oopp-stream-lease lease-quota clamped-exec billed cancelled?)))

(def %oopp-prefill-objects-sealed?
  (begin
    (for-each force-object
              (list OoppChunkPlanType OoppHybridScheduleType OoppPrefillSchedulerContract
                    OoppPrefillBoundaryContract. OoppPrefillScheduler. OoppPyramidCurve.
                    OoppExFoldGpuPolicy. OoppPriorityWaveQueue. OoppSuperwaveHeteroPolicy.
                    OoppEpistemicBypassPolicy. OnlineExFoldCentroidPolicy.
                    SlcHotExpertAffinityPolicy. ZeroPenaltyContextGovernor.
                    MegaWaveAmortizationPolicy. SerpentineSlcSchedulePolicy.))
    #t))

(def (oopp-prefill-objects-sealed?) => :boolean
  %oopp-prefill-objects-sealed?)
