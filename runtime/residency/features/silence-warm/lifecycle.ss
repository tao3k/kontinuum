;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
;;;
;;; Transport-Agnostic SRFI-230 Preemptible Single-Flight Silence Warm-Up Engine
;;; (`shannon_silence_background_warm_preemption_and_coalescing_sound`).
;;;
;;; Strictly pure runtime lifecycle feature: ZERO TCP/HTTP/RPC wire framing,
;;; ZERO hardcoded model names, ZERO hardcoded machine constants.
;;;
;;; Phases:
;;;   0 (`idle`)         - slot not warmed
;;;   1 (`warming-core`) - non-preemptible single-flight core open + fast backend
;;;   2 (`warming-aux`)  - cooperatively preemptible optional pre-warm (tapes/dflash/prime)
;;;   3 (`yielded`)      - ready & clean at pos=0, yielded to live user turn
;;;   4 (`ready`)        - + complete & clean at pos=0

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name))

(export
  +silence-warm-phase-idle+
  +silence-warm-phase-core+
  +silence-warm-phase-aux+
  +silence-warm-phase-yielded+
  +silence-warm-phase-ready+
  silence-warm-phase-should-yield?
  silence-warm-request-action
  silence-warm-perceived-wait-ms
  silence-warm-post-turn-resume-admissible?
  silence-warm-phase2-order-ttft-safe?
  silence-warm-overram-calib-tokens
  silence-warm-overram-fallback-prime-needed?
  silence-warm-post-hook-reclosure-needed?
  silence-warm-oopp-psos-prewarmed?
  silence-warm-effective-inram-prime-batch
  silence-warm-grouped-gemm-prime-batch
  silence-warm-linear-plan-prewarm-admissible?
  silence-warm-shortlist-prewarm-widths
  silence-warm-shortlist-prewarm-positions
  silence-warm-coherent-prime-token-id
  silence-warm-bg-advise-layer-admissible?
  silence-warm-execute-phases!
  (struct-out silence-warm-controller)
  create-silence-warm-controller
  silence-warm-controller-phase
  silence-warm-controller-slot
  silence-warm-controller-live-waiters
  silence-warm-enter-live-turn!
  silence-warm-leave-live-turn!
  silence-warm-on-slot-switch!
  silence-warm-should-yield-now?
  silence-warm-mark-aux-phase!
  silence-warm-finish-phase!
  silence-warm-close-post-turn-resume!
  silence-warm-dispatch!)

(def +silence-warm-phase-idle+    0)
(def +silence-warm-phase-core+    1)
(def +silence-warm-phase-aux+     2)
(def +silence-warm-phase-yielded+ 3)
(def +silence-warm-phase-ready+   4)

;; Pure Lean-bound preemption predicate: optional warm MUST yield
;; immediately whenever any live user turn is waiting.
(def (silence-warm-phase-should-yield? (phase : :fixnum) (live-turn-waiters : :fixnum)) => :boolean
  (and (fx= phase +silence-warm-phase-aux+) (fx> live-turn-waiters 0)))

;; Pure Lean-bound single-flight admission decision:
;; guarantees zero duplicate GPU loads/allocations when boot auto-warm and client
;; `/v1/models/warm` overlap on the same slot.
(def (silence-warm-request-action
       (current-phase : :fixnum)
       (target-slot : :fixnum)
       (active-slot : :fixnum)
       (async? : :boolean)) => :symbol
  (cond
    ((and (fx= active-slot target-slot) (fx= current-phase +silence-warm-phase-ready+))
     'hit-ready)
    ((and (fx= active-slot target-slot)
          (or (fx= current-phase +silence-warm-phase-core+)
              (fx= current-phase +silence-warm-phase-aux+)))
     (if async? 'coalesce-async 'coalesce-wait))
    (else 'start-warm)))

;; Pure Lean-bound Silence Latency Overlap law:
;; user-perceived wait collapses to `0 ms` whenever boot + warm completes within think-time.
(def (silence-warm-perceived-wait-ms
       (boot-ms : :fixnum)
       (warm-ms : :fixnum)
       (user-think-ms : :fixnum)) => :fixnum
  (fxmax 0 (fx- (fx+ (fxmax 0 boot-ms) (fxmax 0 warm-ms)) (fxmax 0 user-think-ms))))

;; Pure Lean-bound post-turn quiescent resume guard:
;; ONLY resumes yielded Phase-2 warm once active turns and live waiters are both 0.
(def (silence-warm-post-turn-resume-admissible?
       (phase : :fixnum)
       (active-turns : :fixnum)
       (live-turn-waiters : :fixnum)) => :boolean
  (and (fx= phase +silence-warm-phase-yielded+)
       (fx= active-turns 0)
       (fx= live-turn-waiters 0)))

;; Pure Lean-bound Phase-2 ordering TTFT safety law:
;; `tapes -> minimal prime -> dflash` guarantees `primed?` is `#t` whenever
;; `prime-step < dflash-step` and a live turn preempts after `prime-step`,
;; refuting `tapes -> dflash -> prime` where preemption leaves Turn 1 unprimed.
(def (silence-warm-phase2-order-ttft-safe?
       (tapes-step : :fixnum)
       (prime-step : :fixnum)
       (dflash-step : :fixnum)) => :boolean
  (and (fx>= tapes-step 1)
       (fx< tapes-step prime-step)
       (fx< prime-step dflash-step)))

;; Pure Lean-bound Over-RAM cold calibration token budget:
;;   - When sediment already exists on disk: `0` calibration tokens (direct hydrate, zero cold prefill stall).
;;   - When cold empty pool (`live-hot == 0`): caps calibration strictly at `<= 8` tokens.
;;   - When partially warmed (`live-hot > 0`): caps calibration strictly at `<= 12` tokens.
(def (silence-warm-overram-calib-tokens
       (sediment-exists? : :boolean)
       (live-hot : :fixnum)
       (requested-tokens : :fixnum)) => :fixnum
  (if sediment-exists?
    0
    (let ((req (fxmax 1 requested-tokens)))
      (if (fx<= live-hot 0)
        (fxmin 8 req)
        (fxmin 12 req)))))

;; Pure Lean-bound Over-RAM fallback prime guard:
;; Eliminates redundant double-prefill during cold Over-RAM warm-up:
;; returns `#f` whenever sediment already exists, calibration already ran, or warm yielded.
(def (silence-warm-overram-fallback-prime-needed?
       (sediment-exists? : :boolean)
       (calibration-ran? : :boolean)
       (yielded? : :boolean)) => :boolean
  (and (not yielded?)
       (not sediment-exists?)
       (not calibration-ran?)))

;; Pure Lean-bound Post-Hook Tape Re-Closure Law
;; (`shannon_post_hook_tape_reclosure_zero_decode_fork_and_split_ind_unlock_sound`):
;; Any Phase-2 aux stage (e.g. DFlash attaching `dflash-mtap` post-op-hook)
;; that advances `tape-rev` after Phase-2a invalidated the prewarmed tape cache.
;; Unless preempted by a live turn, Phase-2 MUST re-close tapes at `rev-after-hook`
;; so live Decode observes 0 cold sub-range recompilations.
(def (silence-warm-post-hook-reclosure-needed?
       (rev-after-tapes : :fixnum)
       (rev-after-hook : :fixnum)
       (yielded? : :boolean)) => :boolean
  (and (not yielded?)
       (fx>= rev-after-tapes 0)
       (fx>= rev-after-hook 0)
       (not (fx= rev-after-hook rev-after-tapes))))

;; Pure Lean-bound single-source OOPP PSO prewarm parity predicate:
;; Guarantees `oopp-prewarm-psos!` and `silence-warm-effective-inram-prime-batch`
;; consume the exact same boolean (`oopp-on? || compile-only-prewarm?`), refuting
;; the `oopp-on? = #f` 320-token cold-SSD warm-prime timeout that preempts DFlash!
(def (silence-warm-oopp-psos-prewarmed?
       (oopp-on? : :boolean)
       (compile-only-prewarm? : :boolean)) => :boolean
  (or oopp-on? compile-only-prewarm?))

;; Pure Lean-bound Compile-Only OOPP Prime Cap
;; (`shannon_catastrophic_roi_fast_exit_strided_tap_and_oopp_compile_prime_sound`):
;; Once `oopp-prewarm-psos!` compiles all OOPP kernels (`oopp-psos-prewarmed? = #t`)
;; or host memory pressure is active (`pressure-lvl >= 1`), cap live In-RAM warm-prime
;; to `min(plan-pb, max(8, cap-pb))` (`<= 16`), eliminating `320`-token 128-expert
;; cold-SSD page-fault bursts (`7.35s` + `p=1`) while keeping all Metal pipelines warm.
(def (silence-warm-effective-inram-prime-batch
       (plan-pb : :fixnum)
       (pressure-lvl : :fixnum)
       (oopp-psos-prewarmed? : :boolean)
       (cap-pb : :fixnum := 16)) => :fixnum
  (let ((pb  (fxmax 1 plan-pb))
        (cap (fxmax 8 cap-pb)))
    (if (or oopp-psos-prewarmed? (fx>= pressure-lvl 1))
      (fxmin pb cap)
      pb)))

;; Pure Lean-bound Pressure-Gated In-RAM Grouped-GEMM Warm-Prime Batch
;; (`AmortizedTauAndMoeForkGateLaw.lean` Section 3):
;; under nominal In-RAM residency (`pressure-lvl = 0`, `gg-cap >= 20`), primes
;; `pb = 20` coherent localized tokens (`cycle-len = 4`) so `B >= 17` enters
;; `grouped-gemm-1cb` during startup instead of compiling cold on live Turn 1 TTFT;
;; under any memory pressure (`>= 1`) or Over-RAM, fails closed strictly to `<= 8`.
(def (silence-warm-grouped-gemm-prime-batch
       (plan-pb : :fixnum)
       (pressure-lvl : :fixnum)
       (oopp-psos-prewarmed? : :boolean)
       (inram-strided? : :boolean)
       (gg-cap : :fixnum)) => :fixnum
  (if (and inram-strided? (fx= pressure-lvl 0) (fx>= gg-cap 20))
    20
    (silence-warm-effective-inram-prime-batch plan-pb pressure-lvl oopp-psos-prewarmed? 8)))

;; Pure Lean-bound Linear-Plan & Shortlist Tape Prewarm Closure Laws
;; (`TelescopingCalibrationAndLinearTapePrewarmLaw.lean` Section 2):
;; covers all linear-chain decode/verify widths `1 <= bw <= 8` and all odd/even
;; shortlist verify widths `2..8` across short/mid/long KV horizons `(0 256 1088)`.
(def (silence-warm-linear-plan-prewarm-admissible? (bw : :fixnum)) => :boolean
  (and (fx>= bw 1) (fx<= bw 8)))

(def (silence-warm-shortlist-prewarm-widths) => :list
  '(1 2 3 4 5 6 7 8 10 12 16))

(def (silence-warm-shortlist-prewarm-positions) => :list
  '(0 256 400 520 1088 2048))

;; Pure Lean-bound Coherent Localized In-RAM Prime Token Cycle (`CE-SW-2` in
;; `InRamSilenceWarmAndPostOoppClosureLaw.lean`):
;; bounds distinct cold token routes to `<= cycle-len` (default 4) during
;; synchronous Phase-2b prime so Grouped-GEMM PSOs compile without scattering
;; across ~120/128 cold SSD experts.
(def (silence-warm-coherent-prime-token-id
       (idx : :fixnum)
       (vocab-size : :fixnum)
       (cycle-len : :fixnum := 4)) => :fixnum
  (let* ((cyc  (fxmax 1 cycle-len))
         (span (fxmax 64 (fxmin 2048 vocab-size)))
         (slot (fxmodulo (fxmax 0 idx) cyc)))
    (fx+ 10 (fxmodulo (fx* slot 37) span))))

;; Pure Lean-bound Interruptible Single-Writer Background `MADV_WILLNEED` Guard (`CE-SW-3`
;; in `InRamSilenceWarmAndPostOoppClosureLaw.lean`):
;; fails closed immediately on any live user turn, yield signal, or UMA pressure/swapout.
(def (silence-warm-bg-advise-layer-admissible?
       (inram-strided? : :boolean)
       (yield-requested? : :boolean)
       (active-turns : :fixnum)
       (pressure-lvl : :fixnum)
       (swapout-rate : :fixnum)) => :boolean
  (and inram-strided?
       (not yield-requested?)
       (fx= active-turns 0)
       (fx<= pressure-lvl 0)
       (fx<= swapout-rate 0)))

;; Encapsulated SRFI-230 single-flight Silence Warm coordinator (zero globals!).
(defstruct silence-warm-controller
  (coord-gate
   phase-box
   slot-box
   live-waiters-box
   done-comp-box
   result-box
   error-box)
  final: #t)

(def (create-silence-warm-controller) => silence-warm-controller
  (make-silence-warm-controller
    (make-completion-fifo-gate 'silence-warm-coord)
    (make-atomic-fxbox +silence-warm-phase-idle+)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-box #f)
    (make-atomic-box #f)
    (make-atomic-box #f)))

(def (silence-warm-controller-phase (c : silence-warm-controller)) => :fixnum
  (using (s c :- silence-warm-controller)
    (atomic-fxbox-ref s.phase-box (memory-order acquire))))

(def (silence-warm-controller-slot (c : silence-warm-controller)) => :fixnum
  (using (s c :- silence-warm-controller)
    (atomic-fxbox-ref s.slot-box (memory-order acquire))))

(def (silence-warm-controller-live-waiters (c : silence-warm-controller)) => :fixnum
  (using (s c :- silence-warm-controller)
    (atomic-fxbox-ref s.live-waiters-box (memory-order acquire))))

(def (silence-warm-enter-live-turn! (c : silence-warm-controller)) => :fixnum
  (using (s c :- silence-warm-controller)
    (fx+ (atomic-fxbox-fetch-add! s.live-waiters-box 1 (memory-order acquire-release)) 1)))

(def (silence-warm-leave-live-turn! (c : silence-warm-controller)) => :fixnum
  (using (s c :- silence-warm-controller)
    (fxmax 0 (fx- (atomic-fxbox-fetch-sub! s.live-waiters-box 1 (memory-order acquire-release)) 1))))

(def (silence-warm-on-slot-switch! (c : silence-warm-controller) (slot : :fixnum)) => :void
  (using (s c :- silence-warm-controller)
    (when (not (fx= (atomic-fxbox-ref s.slot-box (memory-order acquire)) slot))
      (atomic-fxbox-set! s.phase-box +silence-warm-phase-idle+ (memory-order release))))
  (void))

(def (silence-warm-should-yield-now? (c : silence-warm-controller)) => :boolean
  (silence-warm-phase-should-yield?
    +silence-warm-phase-aux+
    (silence-warm-controller-live-waiters c)))

(def (silence-warm-mark-aux-phase! (c : silence-warm-controller)) => :void
  (using (s c :- silence-warm-controller)
    (atomic-fxbox-set! s.phase-box +silence-warm-phase-aux+ (memory-order release)))
  (void))

(def (silence-warm-finish-phase! (c : silence-warm-controller) (yielded? : :boolean)) => :fixnum
  (let ((ph (if yielded? +silence-warm-phase-yielded+ +silence-warm-phase-ready+)))
    (using (s c :- silence-warm-controller)
      (atomic-fxbox-set! s.phase-box ph (memory-order release)))
    ph))

(def (silence-warm-close-post-turn-resume!
       (c : silence-warm-controller)
       (slot : :fixnum)
       (active-turns : :fixnum)
       (other-live-waiters : :fixnum)) => :boolean
  (using (s c :- silence-warm-controller)
    (if (and (fx= (atomic-fxbox-ref s.slot-box (memory-order acquire)) slot)
             (silence-warm-post-turn-resume-admissible?
               (atomic-fxbox-ref s.phase-box (memory-order acquire))
               active-turns
               other-live-waiters))
      (begin
        (atomic-fxbox-set! s.phase-box +silence-warm-phase-ready+ (memory-order release))
        #t)
      #f)))

;; Single-flight Silence Warm dispatcher:
;;   - `run-phases-thunk`: `(lambda () -> result-val)` executing -> yield -> ;;   - `immediate-val-fn`: `(lambda (phase) -> result-val)` producing instant reply for
;;                         `'hit-ready` / `'coalesce-async` / newly-spawned async warm.
;; Returns `(values action result-val)` with strict single-flight coalescing and
;; exception propagation to synchronous waiters.
(def (silence-warm-dispatch!
       (c : silence-warm-controller)
       (slot : :fixnum)
       (async? : :boolean)
       run-phases-thunk
       immediate-val-fn)
  (using (s c :- silence-warm-controller)
    (let-values (((action cur-phase wait-comp my-comp)
                  (with-completion-fifo-gate s.coord-gate
                    (let* ((ph  (atomic-fxbox-ref s.phase-box (memory-order acquire)))
                           (ws  (atomic-fxbox-ref s.slot-box (memory-order acquire)))
                           (act (silence-warm-request-action ph slot ws async?)))
                      (case act
                        ((hit-ready)      (values 'hit-ready ph #f #f))
                        ((coalesce-async) (values 'coalesce-async ph #f #f))
                        ((coalesce-wait)  (values 'coalesce-wait ph (atomic-box-ref s.done-comp-box (memory-order acquire)) #f))
                        (else
                         (let ((nc (make-completion 'silence-warm-done)))
                           (atomic-fxbox-set! s.slot-box slot (memory-order release))
                           (atomic-fxbox-set! s.phase-box +silence-warm-phase-core+ (memory-order release))
                           (atomic-box-set! s.done-comp-box nc (memory-order release))
                           (atomic-box-set! s.error-box #f (memory-order release))
                           (values 'start-warm +silence-warm-phase-core+ #f nc))))))))
      (case action
        ((hit-ready)
         (values 'hit-ready (immediate-val-fn +silence-warm-phase-ready+)))
        ((coalesce-async)
         (values 'coalesce-async (immediate-val-fn cur-phase)))
        ((coalesce-wait)
         (when wait-comp (completion-wait! wait-comp))
         (let ((err (atomic-box-ref s.error-box (memory-order acquire))))
           (when err (raise err)))
         (values 'coalesce-wait
                 (or (atomic-box-ref s.result-box (memory-order acquire))
                     (immediate-val-fn (atomic-fxbox-ref s.phase-box (memory-order acquire))))))
        (else
         (let ((runner
                 (lambda ()
                   (try
                     (with-catch
                       (lambda (e)
                         (atomic-box-set! s.error-box e (memory-order release))
                         (atomic-fxbox-set! s.phase-box +silence-warm-phase-idle+ (memory-order release))
                         (unless async? (raise e)))
                       (lambda ()
                         (let ((res (run-phases-thunk)))
                           (atomic-box-set! s.result-box res (memory-order release))
                           res)))
                     (finally
                       (when my-comp (completion-try-post! my-comp #t)))))))
           (if async?
             (begin
               (host-thread-spawn/name 'silence-bg-warm runner)
               (values 'start-warm (immediate-val-fn +silence-warm-phase-core+)))
             (values 'start-warm (runner)))))))))

;; Transport-agnostic 2-phase preemptible Silence Warm phase sequencer
;; (`core -> mark-aux -> Yield 1 -> tapes -> Yield 2 -> prime -> Yield 3 -> dflash -> optional Post-Hook Tape Re-Closure`).
;; Strictly enforces `silence-warm-phase2-order-ttft-safe?` (`1 < 2 < 3`),
;; `silence-warm-post-hook-reclosure-needed?`, and cooperative preemption with zero RPC/TCP coupling.
;; Returns `(values t-tapes-ms t-prime-ms t-dflash-ms yielded? final-phase)`.
(def (silence-warm-execute-phases!
       (c : silence-warm-controller)
       (phase1-core! : :procedure)
       (phase2a-tapes! : :procedure)
       (phase2b-prime! : :procedure)
       (phase2c-dflash! : :procedure)
       (now-us-fn : :procedure)
       tape-rev-fn: (tape-rev-fn #f))
  (let ((t-tapes-ms  0)
        (t-prime-ms  0)
        (t-dflash-ms 0)
        (rev-after-2a -1)
        (yielded?    #f))
    (phase1-core!)
    (silence-warm-mark-aux-phase! c)
    (if (silence-warm-should-yield-now? c)
      (set! yielded? #t)
      (begin
        (let ((t0 (now-us-fn)))
          (phase2a-tapes!)
          (set! t-tapes-ms (quotient (max 0 (- (now-us-fn) t0)) 1000))
          (when (procedure? tape-rev-fn)
            (set! rev-after-2a (:- (tape-rev-fn) :fixnum))))
        (if (silence-warm-should-yield-now? c)
          (set! yielded? #t)
          (begin
            (let ((t1 (now-us-fn)))
              (when (eq? (phase2b-prime!) 'yielded)
                (set! yielded? #t))
              (set! t-prime-ms (quotient (max 0 (- (now-us-fn) t1)) 1000)))
            (if (or yielded? (silence-warm-should-yield-now? c))
              (set! yielded? #t)
              (let ((t2 (now-us-fn)))
                (phase2c-dflash!)
                (set! t-dflash-ms (quotient (max 0 (- (now-us-fn) t2)) 1000))
                (when (procedure? tape-rev-fn)
                  (let ((rev-after-2c (:- (tape-rev-fn) :fixnum)))
                    (if (silence-warm-should-yield-now? c)
                      (set! yielded? #t)
                      (when (silence-warm-post-hook-reclosure-needed? rev-after-2a rev-after-2c #f)
                        (let ((t3 (now-us-fn)))
                          (phase2a-tapes!)
                          (set! t-tapes-ms (fx+ t-tapes-ms (quotient (max 0 (- (now-us-fn) t3)) 1000))))))))))))))
    (let ((final-phase (silence-warm-finish-phase! c yielded?)))
      (values t-tapes-ms t-prime-ms t-dflash-ms yielded? final-phase))))
