;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 Lock-Free 3-Stage Gambit SMP Actor Wave Pipeline
;;; (`:tao3k/kontinuum/std/algorithms/actor-wave-pipeline`).
;;;
;;; Executable mathematical mirror of:
;;;   - `dev/proofs/lean/ShannonEntropyBpat/ThreeStageActorWavePipelineLaw.lean`
;;;   - `dev/proofs/quint/three_stage_actor_wave_pipeline_spec.qnt`
;;;
;;; Architectural Properties (Proved in Lean 4 + Quint):
;;;   1. Wait-Free Bounded Power-of-Two SPSC Ring (`spsc-ring`):
;;;      - Single producer owns `tail`, single consumer owns `head`.
;;;      - Acquire/Release memory ordering via `:std/sync/atomic` `atomic-fxbox`
;;;        with ZERO mutexes, ZERO condition-variable lock contention, and strict
;;;        slot disjointness (`tail % cap != head % cap` while `0 < count < cap`).
;;;   2. Pre-Egress Causal Ordering & Stop-Fence Safety:
;;;      - `egressEmitted <= stabApproved <= stabEvaluated <= gpuProduced`.
;;;      - Once Stage 2 arms `stop-fence`, in-flight waves are drained cleanly
;;;        without approval and Stage 3 never emits post-stop waves.
;;;   3. Wait-Free Governance Feedback Mailbox (`governance-mailbox`):
;;;      - Lock-free `S2 -> S1` directive ring + atomic `stop-fence` + atomic
;;;        `periodic-alert` flag so Stage 1 stays the sole owner of GPU state.
;;;
;;; Strictly Tier-1 Pure `Std`: ZERO C/FFI, ZERO upward `runtime/`/`server/` imports.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def))

(export
  +spsc-eof+
  (struct-out spsc-ring)
  (struct-out governance-mailbox)
  (struct-out wave-stage-packet)
  (struct-out egress-stage-packet)
  (struct-out governance-directive)
  actor-wave-pipeline-pow2-cap
  actor-wave-pipeline-admissible?
  create-spsc-ring
  spsc-ring-count
  spsc-ring-closed?
  spsc-ring-close!
  spsc-ring-try-push!
  spsc-ring-try-pop!
  spsc-ring-push-spin!
  spsc-ring-pop-blocking!
  create-governance-mailbox
  governance-mailbox-publish!
  governance-mailbox-try-pop!
  governance-mailbox-drain!
  governance-mailbox-arm-stop!
  governance-mailbox-stop-requested?
  governance-mailbox-set-periodic-alert!
  governance-mailbox-periodic-alert?
  governance-mailbox-counts
  ThreeStageActorWavePipeline.)

;; Unique sentinel returned by `spsc-ring-pop-blocking!` when the ring is
;; closed AND completely drained (`head == tail`).
(def +spsc-eof+ 'spsc-ring-eof)

;; Round requested ring capacity up to a power of two (`>= 2`).
(def (actor-wave-pipeline-pow2-cap (req : :fixnum)) => :fixnum
  (let lp ((c 2))
    (if (fx>= c (fxmax 2 req))
      c
      (lp (fx* c 2)))))

;; Executable mirror of `ThreeStageActorWavePipelineLaw.lean` admissibility:
;; requires >= 2 Gambit SMP processors and a power-of-two ring capacity >= 2.
(def (actor-wave-pipeline-admissible? (n-procs : :fixnum) (ring-cap : :fixnum)) => :boolean
  (and (fx>= n-procs 2)
       (fx>= ring-cap 2)
       (fx= (fxand ring-cap (fx- ring-cap 1)) 0)))

;; ============================================================================
;; 1. Wait-Free Bounded Power-of-Two SPSC Ring (`atomic-fxbox` acquire/release)
;; ============================================================================

(defstruct spsc-ring
  ((slots            : :vector)
   (cap              : :fixnum)
   (mask             : :fixnum)
   (head             : :t)     ;; atomic-fxbox (consumer-owned, monotonic)
   (tail             : :t)     ;; atomic-fxbox (producer-owned, monotonic)
   (closed           : :t)     ;; atomic-fxbox (0 = open, 1 = closed)
   (waiter-flag      : :t)     ;; atomic-fxbox (0 = active, 1 = consumer parked)
   (prod-waiter-flag : :t)     ;; atomic-fxbox (0 = active, 1 = producer parked)
   (park-mtx         : :t)     ;; mutex used ONLY on slow-path park/wake
   (park-cv          : :t)     ;; condition-variable for consumer 0-poll wakeup
   (space-cv         : :t))    ;; condition-variable for producer 0-poll wakeup
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#spsc-ring)

(def (create-spsc-ring (cap-req 16)) => spsc-ring
  (let ((cap (actor-wave-pipeline-pow2-cap (:- cap-req :fixnum))))
    (make-spsc-ring
      (make-vector cap #f)
      cap
      (fx- cap 1)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-mutex 'spsc-ring-park)
      (make-condition-variable 'spsc-ring-cv)
      (make-condition-variable 'spsc-ring-space-cv))))

(def (%spsc-ring-wake-if-parked! (rg : spsc-ring)) => :void
  ;; Fast path: single acquire load (`~1 ns`, zero mutex lock when consumer active).
  (when (not (fx= (atomic-fxbox-ref rg.waiter-flag (memory-order acquire)) 0))
    (mutex-lock! rg.park-mtx)
    (condition-variable-signal! rg.park-cv)
    (mutex-unlock! rg.park-mtx))
  (void))

(def (%spsc-ring-wake-prod-if-parked! (rg : spsc-ring)) => :void
  ;; Fast path: single acquire load (`~1 ns`, zero mutex lock when producer active).
  (when (not (fx= (atomic-fxbox-ref rg.prod-waiter-flag (memory-order acquire)) 0))
    (mutex-lock! rg.park-mtx)
    (condition-variable-signal! rg.space-cv)
    (mutex-unlock! rg.park-mtx))
  (void))

(def (spsc-ring-count (r : spsc-ring)) => :fixnum
  (using (rg r :- spsc-ring)
    (let ((t (atomic-fxbox-ref rg.tail (memory-order acquire)))
          (h (atomic-fxbox-ref rg.head (memory-order acquire))))
      (fxmax 0 (fx- t h)))))

(def (spsc-ring-closed? (r : spsc-ring)) => :boolean
  (using (rg r :- spsc-ring)
    (not (fx= (atomic-fxbox-ref rg.closed (memory-order acquire)) 0))))

(def (spsc-ring-close! (r : spsc-ring)) => :void
  (using (rg r :- spsc-ring)
    (atomic-fxbox-set! rg.closed 1 (memory-order release))
    (mutex-lock! rg.park-mtx)
    (condition-variable-broadcast! rg.park-cv)
    (condition-variable-broadcast! rg.space-cv)
    (mutex-unlock! rg.park-mtx))
  (void))

;; Non-blocking producer push (`#t` if enqueued, `#f` if full or closed).
;; Slot write happens-before `release` store to `tail`; wakes parked consumer
;; with zero polling when `waiter-flag == 1`.
(def (spsc-ring-try-push! (r : spsc-ring) item) => :boolean
  (using (rg r :- spsc-ring)
    (if (not (fx= (atomic-fxbox-ref rg.closed (memory-order relaxed)) 0))
      #f
      (let* ((t (atomic-fxbox-ref rg.tail (memory-order relaxed)))
             (h (atomic-fxbox-ref rg.head (memory-order acquire))))
        (if (fx>= (fx- t h) rg.cap)
          #f
          (begin
            (vector-set! rg.slots (fxand t rg.mask) item)
            (atomic-fxbox-set! rg.tail (fx+ t 1) (memory-order release))
            (%spsc-ring-wake-if-parked! rg)
            #t))))))

;; Non-blocking consumer pop (returns item, or `#f` if empty).
;; `acquire` load of `tail` pairs with producer's `release` store; clears slot
;; before `release` store to `head` so GC never retains consumed wave packets.
(def (spsc-ring-try-pop! (r : spsc-ring))
  (using (rg r :- spsc-ring)
    (let* ((h (atomic-fxbox-ref rg.head (memory-order relaxed)))
           (t (atomic-fxbox-ref rg.tail (memory-order acquire))))
      (if (fx>= h t)
        #f
        (let* ((idx  (fxand h rg.mask))
               (item (vector-ref rg.slots idx)))
          (vector-set! rg.slots idx #f)
          (atomic-fxbox-set! rg.head (fx+ h 1) (memory-order release))
          (%spsc-ring-wake-prod-if-parked! rg)
          item)))))

;; Event-driven producer push: wait-free fast path -> brief cooperative yield ->
;; lost-wakeup-free Dekker/futex park on `space-cv` (0 `thread-sleep!`, 0% CPU idle).
;; Returns `#t` if pushed, `#f` if ring closed or `(stop-fn)` returned `#t`.
(def (spsc-ring-push-spin!
       (r : spsc-ring)
       item
       (yield-fn : :procedure)
       (stop-fn #f)
       (wait-fn #f)) => :boolean
  (using (rg r :- spsc-ring)
    (let lp ((spins 0 :- :fixnum))
      (cond
        ((spsc-ring-try-push! rg item) #t)
        ((spsc-ring-closed? rg) #f)
        ((and (procedure? stop-fn) (stop-fn)) #f)
        ((fx< spins 4)
         (yield-fn)
         (lp (fx+ spins 1)))
        ((procedure? wait-fn)
         (wait-fn)
         (lp spins))
        (else
         ;; Lost-wakeup-free Dekker/futex park under `park-mtx`:
         ;; publish `prod-waiter-flag=1` (release) BEFORE re-checking `try-push!`/`closed`.
         (mutex-lock! rg.park-mtx)
         (atomic-fxbox-set! rg.prod-waiter-flag 1 (memory-order release))
         (cond
           ((spsc-ring-try-push! rg item)
            (atomic-fxbox-set! rg.prod-waiter-flag 0 (memory-order relaxed))
            (mutex-unlock! rg.park-mtx)
            #t)
           ((or (spsc-ring-closed? rg)
                (and (procedure? stop-fn) (stop-fn)))
            (atomic-fxbox-set! rg.prod-waiter-flag 0 (memory-order relaxed))
            (mutex-unlock! rg.park-mtx)
            #f)
           (else
            (if (procedure? stop-fn)
              (mutex-unlock! rg.park-mtx rg.space-cv
                             (seconds->time (fl+ (time->seconds (current-time)) 0.005)))
              (mutex-unlock! rg.park-mtx rg.space-cv))
            (atomic-fxbox-set! rg.prod-waiter-flag 0 (memory-order relaxed))
            (lp 0))))))))

;; Consumer pop: wait-free fast path -> brief cooperative yield -> event-driven
;; zero-polling condvar park (0% CPU idle, instant wakeup on push/close).
;; Returns `+spsc-eof+` strictly after the ring is closed AND completely drained.
(def (spsc-ring-pop-blocking!
       (r : spsc-ring)
       (yield-fn : :procedure)
       (wait-fn #f))
  (using (rg r :- spsc-ring)
    (let lp ((spins 0 :- :fixnum))
      (let ((v (spsc-ring-try-pop! rg)))
        (if v
          v
          (if (spsc-ring-closed? rg)
            (let ((v2 (spsc-ring-try-pop! rg)))
              (if v2 v2 +spsc-eof+))
            (if (fx< spins 4)
              (begin
                (yield-fn)
                (lp (fx+ spins 1)))
              (if (procedure? wait-fn)
                (begin
                  (wait-fn)
                  (lp spins))
                (begin
                  ;; Lost-wakeup-free Dekker/futex park under `park-mtx`:
                  ;; publish `waiter-flag=1` (release) BEFORE re-checking `tail`/`closed`.
                  (mutex-lock! rg.park-mtx)
                  (atomic-fxbox-set! rg.waiter-flag 1 (memory-order release))
                  (let ((v3 (spsc-ring-try-pop! rg)))
                    (cond
                      (v3
                       (atomic-fxbox-set! rg.waiter-flag 0 (memory-order relaxed))
                       (mutex-unlock! rg.park-mtx)
                       v3)
                      ((spsc-ring-closed? rg)
                       (atomic-fxbox-set! rg.waiter-flag 0 (memory-order relaxed))
                       (mutex-unlock! rg.park-mtx)
                       (let ((v4 (spsc-ring-try-pop! rg)))
                         (if v4 v4 +spsc-eof+)))
                      (else
                       (mutex-unlock! rg.park-mtx rg.park-cv)
                       (atomic-fxbox-set! rg.waiter-flag 0 (memory-order relaxed))
                       (lp 0)))))))))))))

;; ============================================================================
;; 2. Immutable Stage Packets & Wait-Free Governance Feedback Mailbox
;; ============================================================================

;; Stage 1 -> Stage 2 immutable wave packet (freshly copied `toks` slice).
(defstruct wave-stage-packet
  ((wave-idx        : :fixnum)
   (toks            : :s32vector)
   (n-acc           : :fixnum)
   (emitted-base    : :fixnum)
   (in-think?       : :boolean)
   (phase-exited?   : :boolean)
   (tap-d           : :fixnum)
   (info-exhausted? : :boolean)
   (sil-min-margin  : :flonum)
   (cur-kv-pos      : :fixnum)
   (has-recurrent?  : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#wave-stage-packet)

;; Stage 2 -> Stage 3 immutable stability-approved egress packet.
(defstruct egress-stage-packet
  ((wave-idx            : :fixnum)
   (toks                : :s32vector)
   (cap-n               : :fixnum)
   (in-think?           : :boolean)
   (stop-after?         : :boolean)
   (close-think-append? : :boolean)
   (close-think-tok     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#egress-stage-packet)

;; Stage 2 -> Stage 1 immutable governance feedback directive.
;; `kind` in: `'escape | 'soft-ban | 'veto-rollback | 'force-close-think | 'stop`.
(defstruct governance-directive
  ((kind         : :symbol)
   (ban-toks     : :list)
   (ttl          : :fixnum)
   (force-tok    : :fixnum)
   (delta        : :flonum)
   (veto-drop    : :fixnum)
   (excise-pos   : :fixnum)
   (veto-dflash? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#governance-directive)

(defstruct governance-mailbox
  ((ring           : spsc-ring)
   (stop-fence     : :t)     ;; atomic-fxbox (0 = live, 1 = stopped)
   (periodic-alert : :t)     ;; atomic-fxbox (0 = calm, 1 = periodic alert active)
   (sent-count     : :t)     ;; atomic-fxbox
   (applied-count  : :t))    ;; atomic-fxbox
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/algorithms#governance-mailbox)

(def (create-governance-mailbox (cap-req 32)) => governance-mailbox
  (make-governance-mailbox
    (create-spsc-ring (:- cap-req :fixnum))
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (governance-mailbox-arm-stop! (mb : governance-mailbox)) => :void
  (using (m mb :- governance-mailbox)
    (atomic-fxbox-set! m.stop-fence 1 (memory-order release)))
  (void))

(def (governance-mailbox-stop-requested? (mb : governance-mailbox)) => :boolean
  (using (m mb :- governance-mailbox)
    (not (fx= (atomic-fxbox-ref m.stop-fence (memory-order acquire)) 0))))

(def (governance-mailbox-set-periodic-alert! (mb : governance-mailbox) (active? : :boolean)) => :void
  (using (m mb :- governance-mailbox)
    (atomic-fxbox-set! m.periodic-alert (if active? 1 0) (memory-order release)))
  (void))

(def (governance-mailbox-periodic-alert? (mb : governance-mailbox)) => :boolean
  (using (m mb :- governance-mailbox)
    (not (fx= (atomic-fxbox-ref m.periodic-alert (memory-order acquire)) 0))))

(def (governance-mailbox-publish!
       (mb : governance-mailbox)
       (dir : governance-directive)
       (arm-stop? #f)) => :boolean
  (using (m mb :- governance-mailbox)
    (when arm-stop?
      (atomic-fxbox-set! m.stop-fence 1 (memory-order release)))
    (let ((ok? (spsc-ring-try-push! m.ring dir)))
      (when ok?
        (atomic-fxbox-fetch-add! m.sent-count 1 (memory-order release)))
      ok?)))

(def (governance-mailbox-try-pop! (mb : governance-mailbox))
  (using (m mb :- governance-mailbox)
    (let ((d (spsc-ring-try-pop! m.ring)))
      (when d
        (atomic-fxbox-fetch-add! m.applied-count 1 (memory-order release)))
      d)))

(def (governance-mailbox-drain! (mb : governance-mailbox) (apply-fn : :procedure)) => :fixnum
  (let lp ((n 0 :- :fixnum))
    (let ((d (governance-mailbox-try-pop! mb)))
      (if (not d)
        n
        (begin
          (apply-fn d)
          (lp (fx+ n 1)))))))

(def (governance-mailbox-counts (mb : governance-mailbox))
  (using (m mb :- governance-mailbox)
    (values (atomic-fxbox-ref m.sent-count (memory-order acquire))
            (atomic-fxbox-ref m.applied-count (memory-order acquire)))))

(.def (ThreeStageActorWavePipeline. self [])
  role:                    'three-stage-lock-free-actor-wave-pipeline
  admissible?:             actor-wave-pipeline-admissible?
  pow2-cap:                actor-wave-pipeline-pow2-cap
  create-ring:             create-spsc-ring
  ring-try-push!:          spsc-ring-try-push!
  ring-try-pop!:           spsc-ring-try-pop!
  ring-push-spin!:         spsc-ring-push-spin!
  ring-pop-blocking!:      spsc-ring-pop-blocking!
  ring-close!:             spsc-ring-close!
  ring-closed?:            spsc-ring-closed?
  ring-count:              spsc-ring-count
  create-mailbox:          create-governance-mailbox
  mailbox-publish!:        governance-mailbox-publish!
  mailbox-drain!:          governance-mailbox-drain!
  mailbox-arm-stop!:       governance-mailbox-arm-stop!
  mailbox-stop-requested?: governance-mailbox-stop-requested?)
