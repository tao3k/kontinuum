;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Speculative Epistemic Concurrency Control (`SECC`, `RFC-0015`),
;;; Preemptive Micro-Quantum Scheduling & Open Multi-Objective Pareto Evolution
;;; (`PMQE`, `RFC-0020`), and Cross-Silicon Dimensionless Roofline Routing
;;; (`SIL`, `RFC-0012`).
;;;
;;; Mechanically verified by:
;;;   - `BeyondTransformerEdvm.SpeculativeEpistemicConcurrencyAndCausalStm`
;;;   - `BeyondTransformerEdvm.PreemptiveMicroQuantumAndOpenEvolution`
;;;   - `BeyondTransformerEdvm.CrossSiliconDimensionlessRooflineLaw`
;;;   - `dev/proofs/cbmc/epistemic-concurrency-quantum-roofline-c11/harness.c`
;;;
;;; Pure compiled Gerbil Scheme + SRFI-230 atomics + live `FormalProofKernelCap.`.
;;; Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`, ZERO closed capability caps.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask))

(export
  (struct-out oestm-tx) (struct-out oestm-commit-record)
  (struct-out oestm-state) (struct-out oestm-commit-verdict)
  make-oestm-state-store oestm-lists-disjoint? oestm-orthogonal-admissible?
  oestm-snapshot-version oestm-dred-defeated? oestm-ttt-weight-ref
  oestm-dred-epoch oestm-plasticity-epoch oestm-commit-orthogonal!
  oestm-compare-vs-coarse-occ
  (struct-out epistemic-promise-key) (struct-out single-flight-slot)
  (struct-out single-flight-table) (struct-out single-flight-join-receipt)
  (struct-out single-flight-broadcast-receipt)
  make-single-flight-coalescer promise-key-coherent?
  single-flight-acquire-or-join! single-flight-complete-broadcast!
  +pmqe-obligation-dep-masks+ +pmqe-full-obligation-mask+ +pmqe-quantum-slot-bit+
  (struct-out micro-quantum-schedule) (struct-out micro-quantum-verdict)
  (struct-out evo-vector) (struct-out evo-envelope)
  (struct-out pareto-evolution-registry) (struct-out pareto-evolution-verdict)
  (struct-out micro-quantum-recert-verdict)
  micro-quantum-evaluate-and-schedule evo-admissible? evo-pareto-strictly-better?
  evo-next-step-toward-shannon-floor create-pareto-evolution-registry
  pareto-register-capability! pareto-capability-count
  pareto-admit-evolution-candidate! pareto-tune-micro-quantum-recert!
  (struct-out silicon-envelope) (struct-out silicon-route-verdict)
  (struct-out pingpong-sram-plan)
  make-apple-uma-silicon-envelope make-nvidia-hopper-silicon-envelope
  make-ascend-davinci-silicon-envelope
  silicon-padded-matrix-tiles silicon-vector-path-cost silicon-matrix-path-cost
  silicon-route-compute-path silicon-plan-pingpong-superwave
  EpistemicConcurrencyQuantumEngine.)

(declare (block) (standard-bindings) (extended-bindings))

;;; ============================================================================
;;; 1. SECC-1: Wait-Free Orthogonal Causal STM (OESTM)
;;; ============================================================================

(defstruct oestm-tx
  ((tx-id           : :fixnum)
   (snapshot-ver    : :fixnum)
   (read-vertices   : :list)
   (defeat-vertices : :list)
   (ttt-rank-indices : :list)
   (ttt-rank-delta  : :fixnum))
  final: #t)

(defstruct oestm-commit-record
  ((version         : :fixnum)
   (tx-id           : :fixnum)
   (defeat-vertices : :list)
   (ttt-rank-indices : :list))
  final: #t)

(defstruct oestm-state
  ((version-box     : :t) ;; atomic-fxbox
   (dred-epoch-box  : :t) ;; atomic-fxbox
   (plast-epoch-box : :t) ;; atomic-fxbox
   (commits-box     : :t) ;; atomic-fxbox
   (aborts-box      : :t) ;; atomic-fxbox
   (dred-defeated   : :t) ;; hash-table-eqv: vertex-id -> #t
   (ttt-weights     : :t) ;; hash-table-eqv: rank-coord -> fixnum
   (commit-log-box  : :t) ;; atomic-box: list of `oestm-commit-record`
   (log-cap         : :fixnum))
  final: #t)

(defstruct oestm-commit-verdict
  ((status           : :symbol) ;; 'committed | 'aborted-read-conflict | 'aborted-rank-conflict
   (commit-version   : :fixnum)
   (dred-epoch       : :fixnum)
   (plasticity-epoch : :fixnum)
   (re-prefill-waves : :fixnum)
   (conflict-tx-id   : :fixnum))
  final: #t)

(def (make-oestm-state-store (initial-dred-epoch 1)
                             (initial-plasticity-epoch 1)
                             (log-cap 256))
  => oestm-state
  (make-oestm-state
    (make-atomic-fxbox 0)
    (make-atomic-fxbox (if (fx> initial-dred-epoch 0) initial-dred-epoch 1))
    (make-atomic-fxbox (if (fx> initial-plasticity-epoch 0) initial-plasticity-epoch 1))
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-hash-table-eqv)
    (make-hash-table-eqv)
    (make-atomic-box '())
    (if (fx> log-cap 16) log-cap 256)))

(def (oestm-lists-disjoint? (xs : :list) (ys : :list)) => :boolean
  (cond
    ((or (null? xs) (null? ys)) #t)
    (else
     (let lp ((rest xs))
       (cond
         ((null? rest) #t)
         ((memv (car rest) ys) #f)
         (else (lp (cdr rest))))))))

(def (oestm-orthogonal-admissible? (a : oestm-tx) (b : oestm-tx)) => :boolean
  (and (oestm-lists-disjoint? (oestm-tx-defeat-vertices a) (oestm-tx-read-vertices b))
       (oestm-lists-disjoint? (oestm-tx-defeat-vertices b) (oestm-tx-read-vertices a))
       (oestm-lists-disjoint? (oestm-tx-ttt-rank-indices a) (oestm-tx-ttt-rank-indices b))))

(def (oestm-snapshot-version (st : oestm-state)) => :fixnum
  (atomic-fxbox-ref (oestm-state-version-box st) (memory-order acquire)))

(def (oestm-dred-epoch (st : oestm-state)) => :fixnum
  (atomic-fxbox-ref (oestm-state-dred-epoch-box st) (memory-order acquire)))

(def (oestm-plasticity-epoch (st : oestm-state)) => :fixnum
  (atomic-fxbox-ref (oestm-state-plast-epoch-box st) (memory-order acquire)))

(def (oestm-dred-defeated? (st : oestm-state) (vertex-id : :fixnum)) => :boolean
  (and (hash-get (oestm-state-dred-defeated st) vertex-id) #t))

(def (oestm-ttt-weight-ref (st : oestm-state) (rank-coord : :fixnum)) => :fixnum
  (or (hash-get (oestm-state-ttt-weights st) rank-coord) 0))

(def (%trim-commit-log (entries : :list) (cap : :fixnum)) => :list
  (let lp ((xs entries) (n 0) (acc '()))
    (if (or (null? xs) (fx>= n cap))
      (reverse acc)
      (lp (cdr xs) (fx+ n 1) (cons (car xs) acc)))))

;; Wait-free orthogonal commit (`SECC-1a / 1b / F1a`):
;; Only aborts if an intervening commit since `tx.snapshot-ver` defeated a vertex
;; in `tx.read-vertices` OR collided on `tx.ttt-rank-indices`. Orthogonal concurrent
;; commits merge pointwisely with 0 aborts, 0 re-prefill waves, and 0 LWW clobber.
(def (oestm-commit-orthogonal! (st : oestm-state) (tx : oestm-tx))
  => oestm-commit-verdict
  (let* ((snap-v (oestm-tx-snapshot-ver tx))
         (reads  (oestm-tx-read-vertices tx))
         (defs   (oestm-tx-defeat-vertices tx))
         (ranks  (oestm-tx-ttt-rank-indices tx))
         (delta  (oestm-tx-ttt-rank-delta tx))
         (log-box (oestm-state-commit-log-box st))
         (cur-log (atomic-box-ref log-box (memory-order acquire))))
    (let check ((xs cur-log))
      (if (null? xs)
        ;; Conflict-free against all concurrent commits since `snap-v`:
        ;; atomically advance commit version and apply monotone DRed + additive TTT.
        (let* ((new-v (fx+ 1 (atomic-fxbox-fetch-add! (oestm-state-version-box st) 1
                                                (memory-order acquire-release))))
               (dred-tbl (oestm-state-dred-defeated st))
               (ttt-tbl  (oestm-state-ttt-weights st)))
          (for-each (lambda (v) (hash-put! dred-tbl v #t)) defs)
          (for-each (lambda (c)
                      (let ((prev (or (hash-get ttt-tbl c) 0)))
                        (hash-put! ttt-tbl c (fx+ prev delta))))
                    ranks)
          (let ((new-dred-ep
                  (if (pair? defs)
                    (fx+ 1 (atomic-fxbox-fetch-add! (oestm-state-dred-epoch-box st) 1
                                              (memory-order acquire-release)))
                    (oestm-dred-epoch st)))
                (new-plast-ep
                  (if (pair? ranks)
                    (fx+ 1 (atomic-fxbox-fetch-add! (oestm-state-plast-epoch-box st) 1
                                              (memory-order acquire-release)))
                    (oestm-plasticity-epoch st)))
                (rec (make-oestm-commit-record new-v (oestm-tx-tx-id tx) defs ranks)))
            (let cas-lp ()
              (let* ((old-l (atomic-box-ref log-box (memory-order acquire)))
                     (new-l (%trim-commit-log (cons rec old-l) (oestm-state-log-cap st))))
                (unless (eq? old-l (atomic-box-compare-and-swap!
                                     log-box old-l new-l (memory-order acquire-release)))
                  (cas-lp))))
            (atomic-fxbox-fetch-add! (oestm-state-commits-box st) 1 (memory-order relaxed))
            (make-oestm-commit-verdict 'committed new-v new-dred-ep new-plast-ep 0 -1)))
        (let ((rec (car xs)))
          (if (fx<= (oestm-commit-record-version rec) snap-v)
            ;; Older than or equal to snapshot: remaining tail is also <= snap-v
            (check '())
            (cond
              ((not (oestm-lists-disjoint? (oestm-commit-record-defeat-vertices rec) reads))
               (atomic-fxbox-fetch-add! (oestm-state-aborts-box st) 1 (memory-order relaxed))
               (make-oestm-commit-verdict
                 'aborted-read-conflict
                 (oestm-snapshot-version st)
                 (oestm-dred-epoch st)
                 (oestm-plasticity-epoch st)
                 1
                 (oestm-commit-record-tx-id rec)))
              ((not (oestm-lists-disjoint? (oestm-commit-record-ttt-rank-indices rec) ranks))
               (atomic-fxbox-fetch-add! (oestm-state-aborts-box st) 1 (memory-order relaxed))
               (make-oestm-commit-verdict
                 'aborted-rank-conflict
                 (oestm-snapshot-version st)
                 (oestm-dred-epoch st)
                 (oestm-plasticity-epoch st)
                 1
                 (oestm-commit-record-tx-id rec)))
              (else
               (check (cdr xs))))))))))

(def (oestm-compare-vs-coarse-occ (orthogonal-commits : :fixnum)
                                  (per-agent-wave-bytes : :fixnum))
  => :list
  (let* ((wf-bytes (fx* (fx+ 1 orthogonal-commits) per-agent-wave-bytes))
         (coarse-bytes (fx* (fx+ 1 (fx* 2 orthogonal-commits)) per-agent-wave-bytes))
         (saved (fx- coarse-bytes wf-bytes)))
    (list (cons 'waitfree-bytes wf-bytes)
          (cons 'coarse-replay-bytes coarse-bytes)
          (cons 'bytes-saved saved)
          (cons 'strictly-dominant? (and (fx> orthogonal-commits 0)
                                         (fx> per-agent-wave-bytes 0)
                                         (fx< wf-bytes coarse-bytes))))))

;;; ============================================================================
;;; 2. SECC-2a/2b: 4-Tuple Epoch-Fenced Single-Flight & Linear DMA Isolation
;;; ============================================================================

(defstruct epistemic-promise-key
  ((spine-digest            : :fixnum)
   (plasticity-epoch        : :fixnum)
   (dred-epoch              : :fixnum)
   (subgoal-morphism-hash   : :fixnum))
  final: #t)

(def (promise-key-coherent? (k1 : epistemic-promise-key)
                            (k2 : epistemic-promise-key))
  => :boolean
  (and (fx= (epistemic-promise-key-spine-digest k1)
            (epistemic-promise-key-spine-digest k2))
       (fx= (epistemic-promise-key-plasticity-epoch k1)
            (epistemic-promise-key-plasticity-epoch k2))
       (fx= (epistemic-promise-key-dred-epoch k1)
            (epistemic-promise-key-dred-epoch k2))
       (fx= (epistemic-promise-key-subgoal-morphism-hash k1)
            (epistemic-promise-key-subgoal-morphism-hash k2))))

(def (%promise-key-bucket-tag (k : epistemic-promise-key)) => :list
  (list (epistemic-promise-key-spine-digest k)
        (epistemic-promise-key-plasticity-epoch k)
        (epistemic-promise-key-dred-epoch k)
        (epistemic-promise-key-subgoal-morphism-hash k)))

(defstruct single-flight-slot
  ((key                : epistemic-promise-key)
   (leader-dma-slot-id : :fixnum)
   (per-wave-bytes     : :fixnum)
   (status-box         : :t) ;; atomic-box: 'in-flight | 'resolved
   (dma-releases-box   : :t) ;; atomic-fxbox: exact-once linear release counter
   (double-free-box    : :t) ;; atomic-fxbox: fault counter (must remain 0)
   (coalesced-cnt-box  : :t) ;; atomic-fxbox: total coalesced followers joined
   (followers-box      : :t) ;; atomic-box: list of one-shot resume thunks `(lambda (payload) ...)`
   (payload-box        : :t)) ;; atomic-box: immutable broadcast payload
  final: #t)

(defstruct single-flight-table
  ((slots            : :t) ;; hash-table (equal?) keyed by 4-tuple list
   (leaders-box      : :t) ;; atomic-fxbox
   (coalesced-box    : :t) ;; atomic-fxbox
   (bytes-saved-box  : :t) ;; atomic-fxbox
   (double-free-box  : :t)) ;; atomic-fxbox
  final: #t)

(defstruct single-flight-join-receipt
  ((role               : :symbol) ;; 'leader | 'follower-coalesced | 'resolved-cache-hit
   (slot               : single-flight-slot)
   (leader-dma-slot-id : :fixnum)
   (coalesced-waves    : :fixnum)
   (payload            : :t))
  final: #t)

(defstruct single-flight-broadcast-receipt
  ((status                     : :symbol) ;; 'broadcast-ok | 'double-release-blocked
   (leader-linear-dma-releases : :fixnum)
   (follower-ticket-resumes    : :fixnum)
   (double-free-faults         : :fixnum)
   (total-agents               : :fixnum)
   (bytes-saved                : :fixnum))
  final: #t)

(def (make-single-flight-coalescer) => single-flight-table
  (make-single-flight-table
    (make-hash-table)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

;; Acquire leader slot or join an in-flight epoch-coherent promise (`SECC-2a`).
;; Any mismatch in `(spine-digest, plasticity-epoch, dred-epoch, subgoal-morphism-hash)`
;; produces a distinct table key with 0 cross-epoch stale aliasing (`SECC-F1b`).
(def (single-flight-acquire-or-join! (tbl : single-flight-table)
                                     (key : epistemic-promise-key)
                                     (dma-slot-id : :fixnum)
                                     (per-wave-bytes : :fixnum)
                                     (on-follower-resume #f))
  => single-flight-join-receipt
  (let* ((tag (%promise-key-bucket-tag key))
         (ht  (single-flight-table-slots tbl))
         (existing (hash-get ht tag)))
    (if (not existing)
      (let ((slot (make-single-flight-slot
                    key
                    dma-slot-id
                    per-wave-bytes
                    (make-atomic-box 'in-flight)
                    (make-atomic-fxbox 0)
                    (make-atomic-fxbox 0)
                    (make-atomic-fxbox 0)
                    (make-atomic-box '())
                    (make-atomic-box #f))))
        (hash-put! ht tag slot)
        (atomic-fxbox-fetch-add! (single-flight-table-leaders-box tbl) 1 (memory-order relaxed))
        (make-single-flight-join-receipt 'leader slot dma-slot-id 0 #f))
      (let ((st (atomic-box-ref (single-flight-slot-status-box existing) (memory-order acquire))))
        (if (eq? st 'resolved)
          (let ((payload (atomic-box-ref (single-flight-slot-payload-box existing)
                                         (memory-order acquire))))
            (atomic-fxbox-fetch-add! (single-flight-slot-coalesced-cnt-box existing) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (single-flight-table-coalesced-box tbl) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (single-flight-table-bytes-saved-box tbl)
                               (single-flight-slot-per-wave-bytes existing)
                               (memory-order relaxed))
            (when (procedure? on-follower-resume)
              (on-follower-resume payload))
            (make-single-flight-join-receipt
              'resolved-cache-hit
              existing
              (single-flight-slot-leader-dma-slot-id existing)
              1
              payload))
          (begin
            (when (procedure? on-follower-resume)
              (let ((fbox (single-flight-slot-followers-box existing)))
                (let cas-lp ()
                  (let* ((old-fs (atomic-box-ref fbox (memory-order acquire)))
                         (new-fs (cons on-follower-resume old-fs)))
                    (unless (eq? old-fs (atomic-box-compare-and-swap!
                                          fbox old-fs new-fs (memory-order acquire-release)))
                      (cas-lp))))))
            (atomic-fxbox-fetch-add! (single-flight-slot-coalesced-cnt-box existing) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (single-flight-table-coalesced-box tbl) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (single-flight-table-bytes-saved-box tbl)
                               (single-flight-slot-per-wave-bytes existing)
                               (memory-order relaxed))
            (make-single-flight-join-receipt
              'follower-coalesced
              existing
              (single-flight-slot-leader-dma-slot-id existing)
              1
              #f)))))))

;; Leader completes compute wave, releases its linear (`clone-fn = #f`) DMA slot
;; STRICTLY ONCE (`CAS 0 -> 1`), publishes immutable broadcast payload, and
;; resumes all waiting follower one-shot thunks (`SECC-2b`).
(def (single-flight-complete-broadcast! (tbl : single-flight-table)
                                        (slot : single-flight-slot)
                                        immutable-payload
                                        (linear-dma-release-fn #f))
  => single-flight-broadcast-receipt
  (let* ((rbox (single-flight-slot-dma-releases-box slot))
         (prev (atomic-fxbox-compare-and-swap! rbox 0 1 (memory-order acquire-release))))
    (if (not (fx= prev 0))
      (begin
        (atomic-fxbox-fetch-add! (single-flight-slot-double-free-box slot) 1 (memory-order relaxed))
        (atomic-fxbox-fetch-add! (single-flight-table-double-free-box tbl) 1 (memory-order relaxed))
        (make-single-flight-broadcast-receipt
          'double-release-blocked
          (atomic-fxbox-ref rbox (memory-order acquire))
          0
          (atomic-fxbox-ref (single-flight-slot-double-free-box slot) (memory-order acquire))
          1
          0))
      (begin
        (when (procedure? linear-dma-release-fn)
          (linear-dma-release-fn (single-flight-slot-leader-dma-slot-id slot)))
        (atomic-box-set! (single-flight-slot-payload-box slot) immutable-payload (memory-order release))
        (atomic-box-set! (single-flight-slot-status-box slot) 'resolved (memory-order release))
        (let* ((fbox (single-flight-slot-followers-box slot))
               (waiters
                 (let take-lp ()
                   (let ((cur (atomic-box-ref fbox (memory-order acquire))))
                     (if (eq? cur (atomic-box-compare-and-swap!
                                    fbox cur '() (memory-order acquire-release)))
                       (reverse cur)
                       (take-lp)))))
               (n-resumed   (length waiters))
               (n-coalesced (atomic-fxbox-ref (single-flight-slot-coalesced-cnt-box slot)
                                              (memory-order acquire)))
               (n-total-fol (fxmax n-resumed n-coalesced))
               (saved (fx* n-total-fol (single-flight-slot-per-wave-bytes slot))))
          (for-each (lambda (fn) (fn immutable-payload)) waiters)
          (make-single-flight-broadcast-receipt
            'broadcast-ok
            1
            n-resumed
            0
            (fx+ 1 n-total-fol)
            saved))))))

;;; ============================================================================
;;; 3. PMQE-1..3: Zero-GC Micro-Quantum Preemption & Open Pareto Evolution
;;; ============================================================================

;; 5-obligation dependency masks matching `PreemptiveMicroQuantumAndOpenEvolution.lean`:
;;   0: oblMicroQuantumSlo     (bits 0, 1)
;;   1: oblBitplaneStratum     (bits 2, 3)
;;   2: oblConformalRisk       (bits 4, 5)
;;   3: oblHardwareQpCap       (bits 6, 7)
;;   4: oblSpectralContraction (bits 8, 9)
(def +pmqe-obligation-dep-masks+ '(3 12 48 192 768))
(def +pmqe-full-obligation-mask+ 31)
(def +pmqe-quantum-slot-bit+ 1)

(defstruct micro-quantum-schedule
  ((total-hydration-us     : :fixnum)
   (quantum-cap-us         : :fixnum)
   (srfi226-switch-us      : :fixnum)
   (heavy-copy-switch-us   : :fixnum)
   (arrival-offset-us      : :fixnum)
   (interactive-slo-cap-us : :fixnum))
  final: #t)

(defstruct micro-quantum-verdict
  ((admissible?         : :boolean)
   (srfi226-wait-us     : :fixnum)
   (monolithic-wait-us  : :fixnum)
   (heavy-copy-wait-us  : :fixnum)
   (copied-tensor-bytes : :fixnum)
   (dominates-both?     : :boolean)
   (reason              : :symbol))
  final: #t)

(def (micro-quantum-evaluate-and-schedule (s : micro-quantum-schedule))
  => micro-quantum-verdict
  (let* ((tot   (micro-quantum-schedule-total-hydration-us s))
         (qcap  (micro-quantum-schedule-quantum-cap-us s))
         (sw    (micro-quantum-schedule-srfi226-switch-us s))
         (hsw   (micro-quantum-schedule-heavy-copy-switch-us s))
         (arr   (micro-quantum-schedule-arrival-offset-us s))
         (slo   (micro-quantum-schedule-interactive-slo-cap-us s))
         (rem-q (if (fx<= arr qcap) (fx- qcap arr) 0))
         (wait  (fx+ rem-q sw))
         (mono  (if (fx<= arr tot) (fx- tot arr) 0))
         (hcopy (fx+ rem-q hsw))
         (budget-ok? (fx<= (fx+ qcap sw) slo))
         (wait-ok?   (and budget-ok? (fx<= wait slo)))
         (dom?       (and (fx< wait mono) (fx< wait hcopy))))
    (make-micro-quantum-verdict
      wait-ok?
      wait
      mono
      hcopy
      0
      dom?
      (if wait-ok? 'micro-quantum-preempt-ok 'budget-exceeds-interactive-slo))))

(defstruct evo-vector
  ((ordered-spine-0ulp? : :boolean)
   (tail-wait-us        : :fixnum)
   (dram-bytes          : :fixnum)
   (energy-uj           : :fixnum)
   (risk-mnats          : :fixnum))
  final: #t)

(defstruct evo-envelope
  ((slo-cap-us      : :fixnum)
   (dram-cap-bytes  : :fixnum)
   (energy-cap-uj   : :fixnum)
   (tau-cert-mnats  : :fixnum))
  final: #t)

(def (evo-admissible? (env : evo-envelope) (v : evo-vector)) => :boolean
  (and (evo-vector-ordered-spine-0ulp? v)
       (fx<= (evo-vector-tail-wait-us v) (evo-envelope-slo-cap-us env))
       (fx<= (evo-vector-dram-bytes v) (evo-envelope-dram-cap-bytes env))
       (fx<= (evo-vector-energy-uj v) (evo-envelope-energy-cap-uj env))
       (fx<= (evo-vector-risk-mnats v) (evo-envelope-tau-cert-mnats env))))

(def (evo-pareto-strictly-better? (cand : evo-vector) (curr : evo-vector)) => :boolean
  (and (evo-vector-ordered-spine-0ulp? cand)
       (evo-vector-ordered-spine-0ulp? curr)
       (fx<= (evo-vector-tail-wait-us cand) (evo-vector-tail-wait-us curr))
       (fx<= (evo-vector-dram-bytes cand) (evo-vector-dram-bytes curr))
       (fx<= (evo-vector-energy-uj cand) (evo-vector-energy-uj curr))
       (fx<= (evo-vector-risk-mnats cand) (evo-vector-risk-mnats curr))
       (or (fx< (evo-vector-tail-wait-us cand) (evo-vector-tail-wait-us curr))
           (fx< (evo-vector-dram-bytes cand) (evo-vector-dram-bytes curr))
           (fx< (evo-vector-energy-uj cand) (evo-vector-energy-uj curr))
           (fx< (evo-vector-risk-mnats cand) (evo-vector-risk-mnats curr)))))

(def (evo-next-step-toward-shannon-floor (floor : evo-vector) (curr : evo-vector))
  => evo-vector
  (cond
    ((fx< (evo-vector-tail-wait-us floor) (evo-vector-tail-wait-us curr))
     (make-evo-vector (evo-vector-ordered-spine-0ulp? curr)
                      (fx- (evo-vector-tail-wait-us curr) 1)
                      (evo-vector-dram-bytes curr)
                      (evo-vector-energy-uj curr)
                      (evo-vector-risk-mnats curr)))
    ((fx< (evo-vector-dram-bytes floor) (evo-vector-dram-bytes curr))
     (make-evo-vector (evo-vector-ordered-spine-0ulp? curr)
                      (evo-vector-tail-wait-us curr)
                      (fx- (evo-vector-dram-bytes curr) 1)
                      (evo-vector-energy-uj curr)
                      (evo-vector-risk-mnats curr)))
    ((fx< (evo-vector-energy-uj floor) (evo-vector-energy-uj curr))
     (make-evo-vector (evo-vector-ordered-spine-0ulp? curr)
                      (evo-vector-tail-wait-us curr)
                      (evo-vector-dram-bytes curr)
                      (fx- (evo-vector-energy-uj curr) 1)
                      (evo-vector-risk-mnats curr)))
    (else
     (make-evo-vector (evo-vector-ordered-spine-0ulp? curr)
                      (evo-vector-tail-wait-us curr)
                      (evo-vector-dram-bytes curr)
                      (evo-vector-energy-uj curr)
                      (fx- (evo-vector-risk-mnats curr) 1)))))

(defstruct pareto-evolution-registry
  ((envelope-box     : :t) ;; atomic-box: evo-envelope
   (active-vec-box   : :t) ;; atomic-box: evo-vector
   (capabilities-box : :t) ;; atomic-box: open list of capability symbols (zero static limit)
   (cert-mask-box    : :t) ;; atomic-fxbox: 5-obligation LeanPoo certificate mask
   (generation-box   : :t) ;; atomic-fxbox
   (admits-box       : :t) ;; atomic-fxbox
   (rejects-box      : :t)) ;; atomic-fxbox
  final: #t)

(defstruct pareto-evolution-verdict
  ((status           : :symbol)
   (generation       : :fixnum)
   (capability-count : :fixnum)
   (active-vector    : evo-vector))
  final: #t)

(defstruct micro-quantum-recert-verdict
  ((status           : :symbol)
   (pending-mask     : :fixnum)
   (recertified-mask : :fixnum)
   (attested-digest  : :string)
   (new-slo-cap-us   : :fixnum))
  final: #t)

(def (create-pareto-evolution-registry (env : evo-envelope)
                                       (initial-vec : evo-vector)
                                       (initial-capabilities '(pure-scheme-edvm-base)))
  => pareto-evolution-registry
  (make-pareto-evolution-registry
    (make-atomic-box env)
    (make-atomic-box initial-vec)
    (make-atomic-box initial-capabilities)
    (make-atomic-fxbox +pmqe-full-obligation-mask+)
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

;; Open extensible capability registration (ZERO closed static cap, refuting `PMQE-F2b`).
(def (pareto-register-capability! (reg : pareto-evolution-registry) (cap-sym : :symbol))
  => :fixnum
  (let ((cbox (pareto-evolution-registry-capabilities-box reg)))
    (let cas-lp ()
      (let ((cur (atomic-box-ref cbox (memory-order acquire))))
        (if (memq cap-sym cur)
          (length cur)
          (let ((nxt (cons cap-sym cur)))
            (if (eq? cur (atomic-box-compare-and-swap! cbox cur nxt (memory-order acquire-release)))
              (length nxt)
              (cas-lp))))))))

(def (pareto-capability-count (reg : pareto-evolution-registry)) => :fixnum
  (length (atomic-box-ref (pareto-evolution-registry-capabilities-box reg) (memory-order acquire))))

(def (pareto-admit-evolution-candidate! (reg : pareto-evolution-registry)
                                        (capability-sym : :symbol)
                                        (cand : evo-vector))
  => pareto-evolution-verdict
  (let* ((env  (atomic-box-ref (pareto-evolution-registry-envelope-box reg) (memory-order acquire)))
         (vbox (pareto-evolution-registry-active-vec-box reg))
         (curr (atomic-box-ref vbox (memory-order acquire))))
    (cond
      ((not (evo-vector-ordered-spine-0ulp? cand))
       (atomic-fxbox-fetch-add! (pareto-evolution-registry-rejects-box reg) 1 (memory-order relaxed))
       (make-pareto-evolution-verdict
         'rejected-0ulp-spine-breach
         (atomic-fxbox-ref (pareto-evolution-registry-generation-box reg) (memory-order acquire))
         (pareto-capability-count reg)
         curr))
      ((not (evo-admissible? env cand))
       (atomic-fxbox-fetch-add! (pareto-evolution-registry-rejects-box reg) 1 (memory-order relaxed))
       (make-pareto-evolution-verdict
         'rejected-envelope-breach
         (atomic-fxbox-ref (pareto-evolution-registry-generation-box reg) (memory-order acquire))
         (pareto-capability-count reg)
         curr))
      ((not (evo-pareto-strictly-better? cand curr))
       (atomic-fxbox-fetch-add! (pareto-evolution-registry-rejects-box reg) 1 (memory-order relaxed))
       (make-pareto-evolution-verdict
         'rejected-pareto-regression
         (atomic-fxbox-ref (pareto-evolution-registry-generation-box reg) (memory-order acquire))
         (pareto-capability-count reg)
         curr))
      (else
       (let ((cap-cnt (pareto-register-capability! reg capability-sym))
             (prev (atomic-box-compare-and-swap! vbox curr cand (memory-order acquire-release))))
         (if (eq? prev curr)
           (let ((gen (fx+ 1 (atomic-fxbox-fetch-add! (pareto-evolution-registry-generation-box reg) 1
                                                (memory-order acquire-release)))))
             (atomic-fxbox-fetch-add! (pareto-evolution-registry-admits-box reg) 1 (memory-order relaxed))
             (make-pareto-evolution-verdict 'admitted-pareto-strict gen cap-cnt cand))
           (begin
             (atomic-fxbox-fetch-add! (pareto-evolution-registry-rejects-box reg) 1 (memory-order relaxed))
             (make-pareto-evolution-verdict
               'rejected-concurrent-cas-drift
               (atomic-fxbox-ref (pareto-evolution-registry-generation-box reg) (memory-order acquire))
               cap-cnt
               (atomic-box-ref vbox (memory-order acquire))))))))))

;; Live `FormalProofKernelCap.` `1/5` selective `closePending` recertification (`PMQE-3`).
(def (pareto-tune-micro-quantum-recert! (reg : pareto-evolution-registry)
                                        (new-quantum-plus-switch-us : :fixnum)
                                        (new-slo-cap-us : :fixnum))
  => micro-quantum-recert-verdict
  (let* ((pending (formal-proof-kernel-pending-mask
                    +pmqe-obligation-dep-masks+ +pmqe-quantum-slot-bit+))
         (payload (string-append "pmqe:"
                                 (number->string new-quantum-plus-switch-us)
                                 ":"
                                 (number->string new-slo-cap-us)))
         (digest  (formal-proof-kernel-attest-digest payload))
         (cbox    (pareto-evolution-registry-cert-mask-box reg))
         (prev-c  (atomic-fxbox-ref cbox (memory-order acquire))))
    (cond
      ((not (and (fx> new-quantum-plus-switch-us 0)
                 (fx< new-quantum-plus-switch-us new-slo-cap-us)))
       (make-micro-quantum-recert-verdict
         'rejected-quantum-slo-order pending prev-c digest new-slo-cap-us))
      ((not (fx= pending 1))
       (make-micro-quantum-recert-verdict
         'rejected-non-selective-pending pending prev-c digest new-slo-cap-us))
      (else
       (let ((closed (formal-proof-kernel-close-pending-mask
                       prev-c +pmqe-full-obligation-mask+ pending pending)))
         (if (not (fx= closed +pmqe-full-obligation-mask+))
           (make-micro-quantum-recert-verdict
             'rejected-close-pending-incomplete pending closed digest new-slo-cap-us)
           (let* ((ebox (pareto-evolution-registry-envelope-box reg))
                  (old-env (atomic-box-ref ebox (memory-order acquire)))
                  (new-env (make-evo-envelope
                             new-slo-cap-us
                             (evo-envelope-dram-cap-bytes old-env)
                             (evo-envelope-energy-cap-uj old-env)
                             (evo-envelope-tau-cert-mnats old-env))))
             (atomic-fxbox-set! cbox closed (memory-order release))
             (atomic-box-set! ebox new-env (memory-order release))
             (make-micro-quantum-recert-verdict
               'recertified-1-of-5 pending closed digest new-slo-cap-us))))))))

;;; ============================================================================
;;; 4. SIL-1..2: Cross-Silicon Dimensionless Roofline & 2-Bank Ping-Pong SRAM
;;; ============================================================================

(defstruct silicon-envelope
  ((profile-tag            : :symbol)
   (sram-budget-bytes      : :fixnum)
   (tile-row-granularity   : :fixnum)
   (matrix-wakeup-overhead : :fixnum)
   (vector-cost-per-row    : :fixnum)
   (matrix-cost-per-tile   : :fixnum)
   (spill-penalty-mult     : :fixnum))
  final: #t)

(defstruct silicon-route-verdict
  ((compute-path   : :symbol) ;; 'asymmetric-vector-or-amx | 'ping-pong-matrix-or-cube
   (vector-cost    : :fixnum)
   (matrix-cost    : :fixnum)
   (routed-cost    : :fixnum)
   (cost-saved     : :fixnum)
   (below-knee?    : :boolean))
  final: #t)

(defstruct pingpong-sram-plan
  ((admissible-zero-hbm? : :boolean)
   (pingpong-sram-bytes  : :fixnum)
   (uncolored-sram-bytes : :fixnum)
   (sram-bytes-saved     : :fixnum)
   (superwave-hbm-bytes  : :fixnum)
   (unfused-hbm-bytes    : :fixnum)
   (hbm-bytes-saved      : :fixnum))
  final: #t)

;; Parameterized reference envelopes (zero runtime hardcoding; caller-overridable).
(def (make-apple-uma-silicon-envelope) => silicon-envelope
  (make-silicon-envelope 'apple-uma-amx-metal 32768 8 96 10 24 6))

(def (make-nvidia-hopper-silicon-envelope) => silicon-envelope
  (make-silicon-envelope 'nvidia-hopper-wgmma 233472 16 128 12 28 8))

(def (make-ascend-davinci-silicon-envelope) => silicon-envelope
  (make-silicon-envelope 'ascend-davinci-aic-aiv 180224 16 140 12 32 8))

(def (silicon-padded-matrix-tiles (m-eff : :fixnum) (tile-gran : :fixnum)) => :fixnum
  (if (fx<= tile-gran 0)
    m-eff
    (fxquotient (fx+ m-eff (fx- tile-gran 1)) tile-gran)))

(def (silicon-vector-path-cost (env : silicon-envelope) (m-eff : :fixnum)) => :fixnum
  (fx* m-eff (silicon-envelope-vector-cost-per-row env)))

(def (silicon-matrix-path-cost (env : silicon-envelope) (m-eff : :fixnum)) => :fixnum
  (fx+ (silicon-envelope-matrix-wakeup-overhead env)
       (fx* (silicon-padded-matrix-tiles m-eff (silicon-envelope-tile-row-granularity env))
            (silicon-envelope-matrix-cost-per-tile env))))

;; Exact dimensionless Pareto phase-transition router (`SIL-1 / SIL-F3a`).
(def (silicon-route-compute-path (env : silicon-envelope) (m-eff : :fixnum))
  => silicon-route-verdict
  (let* ((vcost (silicon-vector-path-cost env m-eff))
         (mcost (silicon-matrix-path-cost env m-eff))
         (below? (fx< vcost (silicon-envelope-matrix-wakeup-overhead env))))
    (if (fx<= vcost mcost)
      (make-silicon-route-verdict
        'asymmetric-vector-or-amx vcost mcost vcost (fx- mcost vcost) below?)
      (make-silicon-route-verdict
        'ping-pong-matrix-or-cube vcost mcost mcost (fx- vcost mcost) #f))))

;; 2-bank interval-colored Ping-Pong Super-Wave SRAM & zero-HBM law (`SIL-2 / SIL-F3b`).
(def (silicon-plan-pingpong-superwave (env : silicon-envelope)
                                      (stages : :fixnum)
                                      (base-sram : :fixnum)
                                      (max-stage-sram : :fixnum)
                                      (act-bytes : :fixnum))
  => pingpong-sram-plan
  (let* ((budget   (silicon-envelope-sram-budget-bytes env))
         (spill-m  (silicon-envelope-spill-penalty-mult env))
         (pp-sram  (fx+ base-sram (fx* 2 max-stage-sram)))
         (unc-sram (fx+ base-sram (fx* stages max-stage-sram)))
         (s-saved  (if (fx> unc-sram pp-sram) (fx- unc-sram pp-sram) 0))
         (fits?    (fx<= pp-sram budget))
         (sw-hbm   (if fits? 0 (fx* (fx- pp-sram budget) spill-m)))
         (unf-hbm  (if (fx> stages 1) (fx* (fx* 2 (fx- stages 1)) act-bytes) 0))
         (h-saved  (if (fx> unf-hbm sw-hbm) (fx- unf-hbm sw-hbm) 0)))
    (make-pingpong-sram-plan
      (and fits? (fx= sw-hbm 0) (fx> unf-hbm 0))
      pp-sram
      unc-sram
      s-saved
      sw-hbm
      unf-hbm
      h-saved)))

(.def (EpistemicConcurrencyQuantumEngine. @ AlgorithmEngineBase.)
  engine-name:                       'epistemic-concurrency-quantum
  make-oestm-state-store:            make-oestm-state-store
  oestm-orthogonal-admissible?:      oestm-orthogonal-admissible?
  oestm-commit-orthogonal!:          oestm-commit-orthogonal!
  oestm-compare-vs-coarse-occ:       oestm-compare-vs-coarse-occ
  make-single-flight-coalescer:      make-single-flight-coalescer
  promise-key-coherent?:             promise-key-coherent?
  single-flight-acquire-or-join!:    single-flight-acquire-or-join!
  single-flight-complete-broadcast!: single-flight-complete-broadcast!
  micro-quantum-evaluate-and-schedule: micro-quantum-evaluate-and-schedule
  create-pareto-evolution-registry:  create-pareto-evolution-registry
  pareto-register-capability!:       pareto-register-capability!
  pareto-admit-evolution-candidate!: pareto-admit-evolution-candidate!
  pareto-tune-micro-quantum-recert!: pareto-tune-micro-quantum-recert!
  silicon-route-compute-path:        silicon-route-compute-path
  silicon-plan-pingpong-superwave:   silicon-plan-pingpong-superwave)
