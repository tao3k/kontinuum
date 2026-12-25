;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Actor-Fanout actor & Native SRFI-226 Delimited Continuation
;;; Batch Execution Runtime (`runtime/wavefront/continuation-batch.ss`, ADR-0151).
;;;
;;; Formal Grounding:
;;;   - Lean 4: `dev/proofs/lean/ContinuationBatchFoldingSafety.lean` (19 theorems)
;;;   - Quint:  `dev/proofs/quint/continuation-batch-folding/` (14 invariants + 14 mutants)
;;;
;;; Ownership:
;;;   Replaces monolithic blocking C batching (`metal_graph_batch.m`, `metal_graph_tree.m`,
;;;   `kont_mtl_graph_forward_batch`, `kont_mtl_graph_forward_plan` — all purged & forbidden)
;;;   with a genuine POO prototype hierarchy + incremental `.+` inheritance + 3-in-1
;;;   `json-proto` policy driving only stateless async Metal command-buffer tickets:
;;;     1. `eff-yield-gpu-ticket!` — non-blocking ticket poll + `(thread-yield!)` actor overlap
;;;     2. `eff-capture-layer-continuation!` — native atomic one-shot SRFI-226 capture at L_exit
;;;     3. `eff-resume-batched-tail!` — epoch-fenced, multi-stream-checked, one-shot tail resume
;;;     4. `eff-abort-wave!` — `abort-to-control-prompt` releasing active GPU tickets cleanly
;;;     5. `leviathan-chen-verify-step` / `specinfer-tree-verify-step` — exact unbiased temp > 0
;;;     6. `check-uma-zero-pagefault-budget` — 32 GiB UMA admission + `ru_majflt` telemetry

(import (only-in :clan/poo/object .def .o .@ .+ .call .cc force-object)
        (only-in :clan/poo/type define-type Record String Bool)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-ticket-wait-continue?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib)
        :tao3k/kontinuum/profiles/platforms/platform-profile
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-submit-async!
                 ws-pool-await-async!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 kont-actor-scheduler
                 current-wave-actor-scheduler
                 actor-exec-coop-yield-enabled?
                 actor-exec-actor-yield!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!) :std/sync/atomic)

(export
  ;; 3-in-1 json-proto policy contract & active profile
  BatchContinuationPolicyContract
  DefaultBatchContinuationPolicyJson
  ;; Epoch-fenced one-shot GPU continuation handle & wave telemetry
  (struct-out layer-continuation-handle)
  (struct-out continuation-wave-stats)
  (struct-out uma-budget-report)
  make-wave-scheduler-state
  wave-scheduler-epoch
  wave-scheduler-stats
  ;; Stratum partitioning & algebraic effects
  compute-op-strata
  can-resume-layer-continuation?
  ;; Genuine POO scheduler hierarchy (base + incremental `.+` specializations)
  BatchContinuationScheduler.
  StratumSliceScheduler.
  EarlyExitContinuationScheduler.
  OverlapActorScheduler.
  VsyncParetoMicroQuantumScheduler.
  vsync-admit-slice-or-yield!
  active-batch-continuation-scheduler
  ;; Exact unbiased stochastic speculative sampling (temp > 0, KL = 0)
  leviathan-chen-verify-step
  specinfer-tree-verify-step
  ;; Dual-topology zero-page-fault budget admission & majflt probe
  check-uma-zero-pagefault-budget
  check-platform-memory-budget
  process-major-page-faults
  ;; Backend-agnostic pure-Scheme async actor actuator driver (ANY backend, zero C/Metal FFI!)
  make-continuation-forward-fn continuation-batch-fault-count reset-continuation-batch-fault-count!)
(def *continuation-batch-fault-count* (make-atomic-fxbox 0)) (def (continuation-batch-fault-count) => :fixnum (atomic-fxbox-ref *continuation-batch-fault-count* (memory-order acquire))) (def (reset-continuation-batch-fault-count!) => :void (atomic-fxbox-set! *continuation-batch-fault-count* 0 (memory-order release)) (void)) (def (%continuation-batch-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *continuation-batch-fault-count* 1 (memory-order relaxed)) #f)

;; -------------------------------------------------------------------------
;; 1. 3-in-1 json-proto Policy Contract (Zero Hardcoded Chip Names)
;; -------------------------------------------------------------------------

(define-type BatchContinuationPolicyContract
  (.cc (Record
        name:                       [String  default: "default-continuation-batch-policy"]
        layers-per-cb:              [Integer default: 0]
        poll-spin-iters:            [Integer default: 64]
        yield-on-pending?:          [Bool    default: #t]
        yield-sleep-after:          [Integer default: 128]
        yield-sleep-us:             [Integer default: 50]
        max-inflight-tickets:       [Integer default: 4]
        overlap-aux-actor?:         [Bool    default: #t]
        enable-stochastic-spec?:    [Bool    default: #t]
        prob-scale:                 [Integer default: 1000000]
        ;; Adaptive `0` sentinel: resolve UMA ceiling from live OS hardware telemetry (ZERO hardcoded machine RAM!).
        uma-budget-mb:              [Integer default: 0]
        resident-ngram-cap-mb:      [Integer default: 256]
        ngram-deadline-us:          [Integer default: 500]
        disk-query-no-cache?:       [Bool    default: #t]
        default-required-streams:   [Integer default: 1]
        recurrent-required-streams: [Integer default: 4]
        description:                [String  default: ""])))

(def DefaultBatchContinuationPolicyJson
  (json-proto BatchContinuationPolicyContract "./batch-continuation-policy.json"))

;; -------------------------------------------------------------------------
;; 2. Epoch-Fenced One-Shot SRFI-226 GPU Continuation Handle & State
;; -------------------------------------------------------------------------

;; Opaque handle guarding a live GPU residual boundary `Sigma_exit` captured at
;; stratum index `exit-op`. Enforces Lean Theorems 7, 8, 9, 12 and Quint INV-4..8.
(defstruct layer-continuation-handle
  (epoch            ; Integer wave epoch when captured
   consumed-box     ; AtomicFxBox (0=live, 1=consumed) — strictly one-shot CAS on resume or abort
   streams          ; Integer residual streams captured (1 standard, 4 HC h4)
   required-streams ; Integer model-required streams
   prefix-exact?    ; Bool — #t iff [0 .. exit-op) ran exact full top-k routing
   exit-op          ; Integer op index where tail resumes
   batch-size       ; Integer token count staged in residual slab
   k-proc           ; One-shot composable continuation `(lambda (resume-args) ...)`
   promote-fn)      ; Optional COW multi-shot promoter from `:std/control`
  final: #t
  id: tao3k/kontinuum#layer-continuation-handle)

(defstruct continuation-wave-stats
  (waves-completed
   waves-aborted
   strata-submitted
   actor-yields
   aux-overlaps
   cont-captures
   cont-resumes
   majflt-delta)
  transparent: #t
  id: tao3k/kontinuum#continuation-wave-stats)

(defstruct uma-budget-report
  (admitted?
   total-mb
   budget-mb
   headroom-mb
   ngram-within-cap?
   disk-no-cache?
   reason)
  transparent: #t
  id: tao3k/kontinuum#uma-budget-report)

(defstruct %sched-state
  (epoch
   waves-completed
   waves-aborted
   strata-submitted
   actor-yields
   aux-overlaps
   cont-captures
   cont-resumes
   majflt-base
   majflt-last
   live-cont        ; #f or active `layer-continuation-handle` (for zero-leak abort!)
   wave-prompt      ; SRFI-226 prompt token for wave abort
   stratum-prompt)  ; SRFI-226 prompt token for one-shot tail capture
  final: #t)

(def (process-major-page-faults)
  (let ((v ((current-process-majflt-probe))))
    (if (< v 0) 0 v)))

(def (make-wave-scheduler-state)
  (let ((mf (process-major-page-faults)))
    (make-%sched-state
      1 0 0 0 0 0 0 0 mf mf #f
      (make-prompt-token 'kont-batch-wave)
      (make-prompt-token 'kont-batch-stratum))))

(def (wave-scheduler-epoch (st : %sched-state))
  (%sched-state-epoch st))

(def (wave-scheduler-stats (st : %sched-state))
  (make-continuation-wave-stats
    (%sched-state-waves-completed st)
    (%sched-state-waves-aborted st)
    (%sched-state-strata-submitted st)
    (%sched-state-actor-yields st)
    (%sched-state-aux-overlaps st)
    (%sched-state-cont-captures st)
    (%sched-state-cont-resumes st)
    (max 0 (- (%sched-state-majflt-last st) (%sched-state-majflt-base st)))))

(def (%invalidate-live-cont! (st : %sched-state))
  (let ((h (%sched-state-live-cont st)))
    (when h
      (atomic-fxbox-swap! (layer-continuation-handle-consumed-box h) 1 (memory-order acquire-release))
      (%sched-state-live-cont-set! st #f))))

;; Lean Theorem 12 (`canResumeCont`) direct executable mirror:
(def (can-resume-layer-continuation? (h : layer-continuation-handle)
                                     (cur-epoch : :fixnum)
                                     (lossless? : :boolean))
  (and (fx= (atomic-fxbox-ref (layer-continuation-handle-consumed-box h) (memory-order acquire)) 0)
       (= (layer-continuation-handle-epoch h) cur-epoch)
       (= (layer-continuation-handle-streams h)
          (layer-continuation-handle-required-streams h))
       (or (not lossless?)
           (layer-continuation-handle-prefix-exact? h))))

;; -------------------------------------------------------------------------
;; 3. Declarative Op-Table Stratum Partitioning (Zero Hardcoded Layer IDs)
;; -------------------------------------------------------------------------

;; Default anchor op kinds marking per-layer boundaries in compiled `kont_mtl_graph`:
;;   7 = KONT_MG_OP_GQA_ATTN, 19 = KONT_MG_OP_GDN_RECURRENCE
(def +default-layer-anchor-kinds+ '(7 19))

;; Partition `[0 .. n-ops)` into `((start . end) ...)` command-buffer strata.
;; When `layers-per-cb <= 0` and `explicit-cut` is `#f`, returns `((0 . n-ops))`
;; for minimum Metal CB commit overhead on tight waves.
(def (compute-op-strata (n-ops : :fixnum)
                        op-kind-fn
                        (layers-per-cb : :fixnum)
                        (explicit-cut #f)
                        (anchor-kinds +default-layer-anchor-kinds+))
  (cond
   ((<= n-ops 0) '())
   ((and (<= layers-per-cb 0) (not explicit-cut))
    (list (cons 0 n-ops)))
   ((and explicit-cut (> explicit-cut 0) (< explicit-cut n-ops) (<= layers-per-cb 0))
    (list (cons 0 explicit-cut) (cons explicit-cut n-ops)))
   (else
    (let lp ((i 0) (seg-start 0) (layers-seen 0) (acc '()))
      (if (>= i n-ops)
        (let ((out (if (< seg-start n-ops) (cons (cons seg-start n-ops) acc) acc)))
          (reverse out))
        (let* ((k (op-kind-fn i))
               (is-anchor? (and (memv k anchor-kinds) #t))
               (l1 (if is-anchor? (+ layers-seen 1) layers-seen))
               (next-i (+ i 1))
               (hit-explicit? (and explicit-cut (= next-i explicit-cut)))
               (hit-stratum? (and is-anchor? (> layers-per-cb 0) (>= l1 layers-per-cb))))
          (if (and (< next-i n-ops) (or hit-explicit? hit-stratum?))
            (lp next-i next-i (if hit-stratum? 0 l1) (cons (cons seg-start next-i) acc))
            (lp next-i seg-start l1 acc))))))))

;; -------------------------------------------------------------------------
;; 4. Exact Unbiased Stochastic Speculative Verification (temp > 0, KL = 0)
;;    Direct mirror of Lean Theorems 4, 5, 6 (`ContinuationBatchFoldingSafety`).
;; -------------------------------------------------------------------------

;; Verify one proposed token `draft-tok` under exact scaled distributions `p-vec`
;; (target, post-temp/top-p) and `q-vec` (draft), using uniform draw `u-accept`
;; in `[0, scale)` and residual draw `u-res` in `[0, 1)`.
;; Returns `(values accepted? emitted-tok sum-acc sum-res)` where `sum-acc + sum-res == sum(p)`!
(def (leviathan-chen-verify-step p-vec q-vec draft-tok u-accept u-res)
  (let* ((n (vector-length p-vec))
         (p-d (vector-ref p-vec draft-tok))
         (q-d (vector-ref q-vec draft-tok))
         ;; Accumulate exact pointwise conservation `acc(x) = min(p,q)`, `res(x) = max(0, p-q)`
         (sums (let lp ((i 0) (sa 0) (sr 0))
                 (if (>= i n)
                   (cons sa sr)
                   (let* ((pi (vector-ref p-vec i))
                          (qi (vector-ref q-vec i))
                          (ai (min pi qi))
                          (ri (max 0 (- pi qi))))
                     (lp (+ i 1) (+ sa ai) (+ sr ri))))))
         (sum-acc (car sums))
         (sum-res (cdr sums)))
    (if (and (> q-d 0) (<= (* u-accept q-d) p-d))
      (values #t draft-tok sum-acc sum-res)
      (if (<= sum-res 0)
        (values #t draft-tok sum-acc sum-res)
        (let* ((target-mass (* u-res sum-res))
               (picked (let scan ((i 0) (cum 0))
                         (if (>= i (- n 1))
                           (- n 1)
                           (let* ((ri (max 0 (- (vector-ref p-vec i) (vector-ref q-vec i))))
                                  (c1 (+ cum ri)))
                             (if (and (> ri 0) (< target-mass c1))
                               i
                               (scan (+ i 1) c1)))))))
          (values #f picked sum-acc sum-res))))))

;; SpecInfer sibling-branch residual recursion for deterministic drafters
;; (Suffix Automaton / Tier-2 hot N-gram table, zero probability head needed).
;; Accepts branch `d_j` sequentially with exact unbiased remaining target mass `p_rem(d_j)`.
;; Returns `(values accepted-branch-idx-or-#f emitted-tok residual-sum)`.
(def (specinfer-tree-verify-step p-vec sibling-toks u-draws u-res)
  (let* ((n (vector-length p-vec))
         (rem (vector-copy p-vec))
         (total0 (let lp ((i 0) (s 0))
                   (if (>= i n) s (lp (+ i 1) (+ s (vector-ref rem i)))))))
    (let try ((bs sibling-toks) (us u-draws) (bidx 0) (rem-sum total0))
      (cond
       ((or (null? bs) (null? us) (<= rem-sum 0))
        (let* ((target-mass (* u-res (max 0 rem-sum)))
               (picked (let scan ((i 0) (cum 0))
                         (if (>= i (- n 1))
                           (- n 1)
                           (let ((c1 (+ cum (vector-ref rem i))))
                             (if (and (> (vector-ref rem i) 0) (< target-mass c1))
                               i
                               (scan (+ i 1) c1)))))))
          (values #f picked rem-sum)))
       (else
        (let* ((d (car bs))
               (u (car us))
               (pd (if (and (>= d 0) (< d n)) (vector-ref rem d) 0)))
          (if (and (> pd 0) (< (* u rem-sum) pd))
            (values bidx d (- rem-sum pd))
            (begin
              (when (and (>= d 0) (< d n))
                (vector-set! rem d 0))
              (try (cdr bs) (cdr us) (+ bidx 1) (- rem-sum pd))))))))))

;; -------------------------------------------------------------------------
;; 5. 32 GiB UMA Zero-Page-Fault Memory Admission Guard (REQ-CBF-6, Thm 13)
;; -------------------------------------------------------------------------

(def (check-uma-zero-pagefault-budget policy-proto model-mb runtime-mb draft-mb resident-ngram-mb
                                      (disk-no-cache? #t))
  (let* ((raw-bud   (.@ policy-proto uma-budget-mb))
         (budget    (if (> raw-bud 0)
                      raw-bud
                      (max 2048 (host-memory-telemetry-total-ram-mib
                                  (host-os-detailed-memory-telemetry)))))
         (ngram-cap (.@ policy-proto resident-ngram-cap-mb))
         (req-nc?   (.@ policy-proto disk-query-no-cache?))
         (total     (+ model-mb runtime-mb draft-mb resident-ngram-mb))
         (headroom  (- budget total))
         (fit?      (<= total budget))
         (ng-ok?    (<= resident-ngram-mb ngram-cap))
         (nc-ok?    (or (not req-nc?) disk-no-cache?))
         (ok?       (and fit? ng-ok? nc-ok?))
         (reason    (cond
                     ((not fit?) 'uma-budget-exceeded)
                     ((not ng-ok?) 'resident-ngram-cap-exceeded)
                     ((not nc-ok?) 'disk-query-missing-f-nocache)
                     (else 'admitted))))
    (make-uma-budget-report ok? total budget headroom ng-ok? nc-ok? reason)))

;; -------------------------------------------------------------------------
;; 6. POO Prototype Hierarchy + Incremental `.+` Inheritance
;; -------------------------------------------------------------------------

(.def (BatchContinuationScheduler. self [DefaultBatchContinuationPolicyJson])
  ;; Effect 1: Non-blocking poll + Gambit Actor-Fanout cooperative actor yield + breaker-aware exit.
  .await-ticket!:
  (lambda (st poll-fn wait-fn ticket)
    (let* ((spins  (.@ self poll-spin-iters))
           (yield? (.@ self yield-on-pending?)))
      (let lp ((s 0) (y 0))
        (let ((r (poll-fn ticket)))
          (cond
           ((= r 1)  (wait-fn ticket)) ; already complete — releases ticket slot immediately
           ((< r 0)  (wait-fn ticket)) ; propagate GPU error and release slot
           ((< s spins)
            (lp (+ s 1) y))
           ((not yield?)
            (lp s y))
           ((not (exec-residency-current-ticket-wait-continue? y 0))
            (wait-fn ticket)) ; residency breaker OPEN or yield budget exhausted — drain cleanly
           ((actor-exec-coop-yield-enabled? 'gpu-ticket-pending)
            (%sched-state-actor-yields-set! st (+ (%sched-state-actor-yields st) 1))
            (actor-exec-actor-yield!
              (:- (current-wave-actor-scheduler) kont-actor-scheduler)
              'gpu-ticket-pending
              (cons ticket poll-fn))
            (lp s (+ y 1)))
           ((= y 0)
            ;; Single cooperative yield outside an active delimited-control prompt, then
            ;; delegate directly to event-driven `wait-fn` (`HostWakePipeCap.`) so zero
            ;; SMP carriers spin-burn waiting on GPU hardware completion.
            (%sched-state-actor-yields-set! st (+ (%sched-state-actor-yields st) 1))
            (host-thread-yield!)
            (lp s 1))
           (else
            (wait-fn ticket)))))))

  ;; Effect 2: Immediate delimited-control wave abort (zero wasted tail CBs, zero slab leak).
  .abort-wave!:
  (lambda (st release-fn reason)
    (when release-fn (release-fn))
    (%invalidate-live-cont! st)
    (%sched-state-waves-aborted-set! st (+ (%sched-state-waves-aborted st) 1))
    (%sched-state-epoch-set! st (+ (%sched-state-epoch st) 1))
    (abort-to-control-prompt (%sched-state-wave-prompt st) (cons 'wave-aborted reason)))

  ;; Effect 3: Capture atomic one-shot SRFI-226 continuation at stratum boundary `exit-op`.
  .capture-tail!:
  (lambda (st exit-op batch-size streams req-streams prefix-exact? lossless?)
    (when (and lossless? (not prefix-exact?))
      (error "REQ-CBF-2 violation: cannot capture inexact reduced-K prefix in lossless mode"
             exit-op streams))
    (when (not (= streams req-streams))
      (error "REQ-CBF-2 violation: incomplete residual streams at Sigma_exit"
             streams req-streams))
    (shift-one-shot-to-control-prompt
      (%sched-state-stratum-prompt st)
      (lambda (k promote-fn)
        (let ((h (make-layer-continuation-handle
                   (%sched-state-epoch st)
                   (make-atomic-fxbox 0)
                   streams
                   req-streams
                   prefix-exact?
                   exit-op
                   batch-size
                   k
                   promote-fn)))
          (%sched-state-live-cont-set! st h)
          (%sched-state-cont-captures-set! st (+ (%sched-state-cont-captures st) 1))
          (cons 'captured-tail h)))))

  ;; Effect 4: Resume captured one-shot GPU continuation (epoch-fenced, linear, stream-checked).
  .resume-tail!:
  (lambda (st (h : layer-continuation-handle) resume-val lossless?)
    (let ((cur-ep (%sched-state-epoch st)))
      (unless (and (can-resume-layer-continuation? h cur-ep lossless?)
                   (fx= (atomic-fxbox-swap! (layer-continuation-handle-consumed-box h)
                                            1 (memory-order acquire-release))
                        0))
        (error "ADR-0151 continuation resume rejected (consumed, stale epoch, stream mismatch, or inexact prefix)"
               (list consumed?: (not (fx= (atomic-fxbox-ref (layer-continuation-handle-consumed-box h)
                                                            (memory-order acquire))
                                          0))
                     cont-epoch: (layer-continuation-handle-epoch h)
                     cur-epoch: cur-ep
                     streams: (layer-continuation-handle-streams h)
                     required: (layer-continuation-handle-required-streams h)
                     exact?: (layer-continuation-handle-prefix-exact? h)
                     lossless?: lossless?)))
      (%sched-state-live-cont-set! st #f)
      (%sched-state-cont-resumes-set! st (+ (%sched-state-cont-resumes st) 1))
      ((layer-continuation-handle-k-proc h) resume-val)))

  ;; Full wave execution over stateless async GPU actuator callbacks inside delimited prompts.
  ;; Supports:
  ;;   - optional `aux-thunk` overlapped on a concurrent Actor-Fanout actor while the GPU executes!
  ;;   - optional `on-stratum-fn`: `(stratum-idx op-end) -> 'continue | 'abort | 'capture`
  ;;   - optional `exit-op` cut point for live early-exit continuation capture/resume!
  .run-wave!:
  (lambda (st n-ops op-kind-fn begin-fn submit-fn poll-fn wait-fn release-fn end-fn
              n-tokens pos0 run-lmhead akb
              (aux-thunk #f)
              (on-stratum-fn #f)
              (exit-op #f)
              (streams 1)
              (req-streams 1)
              (prefix-exact? #t)
              (lossless? #t))
    (call-with-control-prompt
      (%sched-state-wave-prompt st)
      (lambda ()
        (let ((brc (begin-fn)))
          (when (not (= brc 0))
            (.call self .abort-wave! st release-fn (list 'begin-failed brc))))
        (let* ((lpcb    (.@ self layers-per-cb))
               (strata  (compute-op-strata n-ops op-kind-fn lpcb exit-op))
               (aux-box (make-atomic-box #f))
               (aux-h   (and aux-thunk
                             (.@ self overlap-aux-actor?)
                             (begin
                               (%sched-state-aux-overlaps-set! st (+ (%sched-state-aux-overlaps st) 1))
                               (default-ws-pool-submit-async!
                                 2 1
                                 (lambda (_tid _scratch _lo _hi)
                                   (atomic-box-set! aux-box (aux-thunk) (memory-order release)))
                                 1)))))
          (call-with-control-prompt
            (%sched-state-stratum-prompt st)
            (lambda ()
              (let lp ((ss strata) (sidx 0) (cur-B n-tokens) (cur-pos pos0))
                (if (null? ss)
                  (let ((aux-res (and aux-h
                                      (begin
                                        (ws-pool-await-async! aux-h)
                                        (atomic-box-ref aux-box (memory-order acquire))))))
                    (let ((erc (end-fn cur-B run-lmhead)))
                      (when (not (= erc 0))
                        (.call self .abort-wave! st release-fn (list 'end-failed erc)))
                      (%sched-state-waves-completed-set! st (+ (%sched-state-waves-completed st) 1))
                      (%sched-state-epoch-set! st (+ (%sched-state-epoch st) 1))
                      (%sched-state-majflt-last-set! st (process-major-page-faults))
                      (values 0 aux-res)))
                  (let* ((seg    (car ss))
                         (op-lo  (car seg))
                         (op-hi  (cdr seg))
                         (last?  (null? (cdr ss)))
                         (lm-arg (if last? run-lmhead 0))
                         (tk     (submit-fn op-lo op-hi cur-B cur-pos lm-arg akb)))
                    (when (if (wave-ticket? tk)
                            (< (wave-ticket-slot-id tk) 0)
                            (< tk 0))
                      (when aux-h (with-catch %continuation-batch-record-fault-false! (lambda () (ws-pool-await-async! aux-h))))
                      (.call self .abort-wave! st release-fn (list 'submit-failed tk op-lo op-hi)))
                    (%sched-state-strata-submitted-set! st (+ (%sched-state-strata-submitted st) 1))
                    (let ((wrc (.call self .await-ticket! st poll-fn wait-fn tk)))
                      (when (not (= wrc 0))
                        (when aux-h (with-catch %continuation-batch-record-fault-false! (lambda () (ws-pool-await-async! aux-h))))
                        (.call self .abort-wave! st release-fn (list 'gpu-ticket-error wrc tk))))
                    (let ((action (if (and on-stratum-fn (not last?))
                                    (on-stratum-fn sidx op-hi)
                                    'continue)))
                      (cond
                       ((eq? action 'abort)
                        (when aux-h (with-catch %continuation-batch-record-fault-false! (lambda () (ws-pool-await-async! aux-h))))
                        (.call self .abort-wave! st release-fn (list 'pruned-at-stratum sidx op-hi)))
                       ((and (pair? action) (eq? (car action) 'rebatch) (pair? (cdr action)))
                        ;; Zero-GC tail-capability rebatch: advance directly to the next stratum
                        ;; with updated `(batch-size . pos0)` inside the same SRFI-226 prompt!
                        (let ((rb (cdr action)))
                          (lp (cdr ss) (+ sidx 1) (car rb) (cdr rb))))
                       ((eq? action 'capture)
                        ;; Suspend via native one-shot SRFI-226 continuation!
                        ;; Caller resumes with `(cons new-batch-size new-pos0)` to execute tail in batch.
                        (let* ((resumed (.call self .capture-tail!
                                          st op-hi cur-B streams req-streams prefix-exact? lossless?))
                               (next-B  (if (pair? resumed) (car resumed) cur-B))
                               (next-p  (if (pair? resumed) (cdr resumed) cur-pos)))
                          (lp (cdr ss) (+ sidx 1) next-B next-p)))
                       (else
                        (lp (cdr ss) (+ sidx 1) cur-B cur-pos))))))))
            (lambda (suspended) suspended))))
      (lambda (aborted) aborted))))

;; Incremental POO specializations via `.+` (zero duplication!):
(def StratumSliceScheduler.
  (.+ BatchContinuationScheduler.
      (.o name: "stratum-slice-scheduler"
          layers-per-cb: 8
          poll-spin-iters: 32
          description: "8L/CB stratum-sliced async GPU scheduler")))

(def EarlyExitContinuationScheduler.
  (.+ StratumSliceScheduler.
      (.o name: "early-exit-continuation-scheduler"
          overlap-aux-actor?: #t
          description: "8L/CB scheduler capturing live one-shot SRFI-226 GPU continuations at L_exit")))

(def OverlapActorScheduler.
  (.+ BatchContinuationScheduler.
      (.o name: "overlap-actor-scheduler"
          layers-per-cb: 0
          poll-spin-iters: 16
          yield-on-pending?: #t
          overlap-aux-actor?: #t
          description: "Single-CB minimum-overhead async ticket scheduler yielding Actor-Fanout actors")))

;; Epistemic 120Hz VSync Pareto Micro-Quantum Scheduler:
;; Enforces `[800, 1500] us` micro-quanta, `inFlight <= 2`, mandatory streaming
;; `No-Allocate` SLC bypass, global `FrameQuantumBank` admission (`<= 4000 us`),
;; and `> 15%` slice-jitter cooperative breath yield (`0` busy-spin cores).
(def VsyncParetoMicroQuantumScheduler.
  (.+ StratumSliceScheduler.
      (.o name: "vsync-pareto-micro-quantum-scheduler"
          feature-name: 'vsync-pareto-micro-quantum-scheduler
          implementation-name: 'frame-bank-governed-no-allocate-vsync-slice-scheduler
          layers-per-cb: 4
          max-inflight-tickets: +vsync-max-in-flight+
          vsync-slice-min-us: +vsync-slice-min-us+
          vsync-slice-max-us: +vsync-slice-max-us+
          no-allocate-slc?: #t
          jitter-yield-pct-cap: +vsync-jitter-pct-cap+
          poll-spin-iters: 0
          yield-on-pending?: #t
          overlap-aux-actor?: #t
          description: "120Hz VSync Pareto [800,1500]us micro-quantum scheduler with No-Allocate SLC bypass")))

;; Cooperative zero-spin VSync admission + `> 15%` jitter breath yield helper.
;; Returns `(values granted-us yielded?)`.
(def (vsync-admit-slice-or-yield! (bank : frame-quantum-bank)
                                  (req-us : :fixnum)
                                  (actual-prev-us : :fixnum := 0)
                                  (baseline-us : :fixnum := 0)
                                  (background? : :boolean := #f))
  (let* ((jitter? (vsync-jitter-yield? actual-prev-us baseline-us))
         (_ (when jitter? (host-thread-yield!)))
         (granted (if background?
                    (frame-bank-admit-bg! bank req-us)
                    (frame-bank-admit-fg! bank req-us))))
    (when (fx= granted 0)
      (host-thread-yield!))
    (values granted (or jitter? (fx= granted 0)))))

(def *active-batch-continuation-scheduler*
  (make-parameter OverlapActorScheduler.))

(def (active-batch-continuation-scheduler)
  (*active-batch-continuation-scheduler*))

;; -------------------------------------------------------------------------
;; 7. Backend-Agnostic Async actor Actuator Driver (`WaveActuator.`, ADR-0154)
;;    Works identically on Apple Metal, NVIDIA CUDA, AMD ROCm, Huawei Ascend
;;    CANN, Vulkan, CPU SIMD, and deterministic test oracles!
;; -------------------------------------------------------------------------

(def (make-continuation-forward-fn actuator
                                   (scheduler-proto #f)
                                   (aux-thunk-box #f)
                                   (require-0ulp? #f)
                                   (profile-override #f))
  (let* ((prof  (or profile-override (.@ actuator profile)))
         (pbits (.@ actuator policy-bits))
         (_chk0 (when (not (= pbits 0))
                  (error "WaveActuator policy_bits must be 0 (Scheme owns all policy)"
                         (.@ actuator backend-id) pbits)))
         (sched (or scheduler-proto (active-batch-continuation-scheduler)))
         (st    (make-wave-scheduler-state))
         (has-rec? (.call actuator .has-recurrent?))
         (has-ple? (.call actuator .has-ple?))
         (n-ops (.call actuator .op-count))
         (ok-fn (lambda (i) (.call actuator .op-kind i)))
         (rel   (lambda () (.call actuator .release-tickets!)))
         (dma-us (.@ prof dma-h2d-us))
         (req-s (if has-rec?
                  (.@ sched recurrent-required-streams)
                  (.@ sched default-required-streams))))
    (values
     ;; Forward closure compatible with `runtime/emmu-kv/tree.ss` `.verify-on-actuator!`
     (lambda (toks n run-lm akb plan-u8 out-preds meta4)
       (if (not (can-dispatch-zero-ulp? prof require-0ulp?))
         -12 ; fail-closed: backend not hardware-qualified for 0-ULP (Lean Thm 31/33)
         (let* ((ep       (%sched-state-epoch st))
                ;; ADR-0168: Profile-driven recurrent snap-vs-readonly decision (ZERO hardcoding!):
                ;; reads `async-blit-us` vs `recur-replay-base-us` from the active hardware profile.
                (prefer-snap? (profile-prefer-snap-over-ro-gdn? prof))
                (plan-tree?   (and plan-u8 (>= (u8vector-length plan-u8) 1028)
                                   (= (u8vector-ref plan-u8 1024) 1)))
                (ro-ok?       (and has-rec? (> n 1) (<= n 8) (not (= run-lm 0))
                                   (or plan-tree? (not has-ple?) (not prefer-snap?))))
                (save-rec (cond
                            (ro-ok? 2)
                            ((and has-rec? (> n 1) (not (= run-lm 0))) 1)
                            (else 0)))
                (pos0     (.call actuator .pos))
                ;; Discrete HBM / staging backends enforce async H2D DMA fence before submit!
                (dma-rc   (if (> dma-us 0)
                            (let ((dtk (.call actuator .stage-h2d! toks n plan-u8 ep)))
                              (.call sched .await-ticket!
                                st
                                (lambda (tk) (.call actuator .poll-dma tk ep))
                                (lambda (tk) (.call actuator .wait-dma! tk ep))
                                dtk))
                            0)))
           (if (< dma-rc 0)
             dma-rc
             (let* ((poll (lambda (tk) (.call actuator .poll-ticket tk ep)))
                    (wait (lambda (tk) (.call actuator .wait-ticket! tk ep)))
                    (aux  (and aux-thunk-box (atomic-box-swap! aux-thunk-box #f (memory-order acquire-release))))
                    (res  (call-with-values
                            (lambda ()
                              (.call sched .run-wave!
                                st n-ops ok-fn
                                (lambda () (.call actuator .begin-wave! toks n save-rec plan-u8 ep))
                                (lambda (lo hi bn bp lm a)
                                  (.call actuator .submit-op-range! lo hi bn bp lm a ep))
                                poll wait rel
                                (lambda (bn lm)
                                  (.call actuator .end-wave! bn lm 1 out-preds meta4))
                                n pos0 run-lm akb aux #f #f req-s req-s #t #t))
                            (lambda xs xs))))
               (cond
                ((and (pair? res) (integer? (car res))) (car res))
                ((and (pair? res) (pair? (car res)) (eq? (caar res) 'wave-aborted)) -10)
                (else -11)))))))
     st
     sched)))

(for-each force-object
  (list BatchContinuationScheduler.
        StratumSliceScheduler.
        EarlyExitContinuationScheduler.
        OverlapActorScheduler.
        VsyncParetoMicroQuantumScheduler.))
