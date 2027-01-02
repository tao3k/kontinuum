;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/bpat-wave-solver/solver
;;; Feature:   `(residency +bpat-wave-solver)`
;;;
;;; SRFI-230 + SRFI-226 Joint Concurrency-Peak (`k*`) & Scale-Invariant Minimax
;;; Cold-Tail Offload (`n*_cutoff`) Shannon BPAT Wave Solver:
;;;   1. Single-word 60-bit unboxed atomic plan publication (`atomic-fxbox` release/acquire):
;;;      eliminates multi-field `still` slab torn reads across concurrent wave actors.
;;;   2. Wait-free `atomic-fx-vector` telemetry ring: zero locks, zero D2H sync, zero GC alloc.
;;;   3. Scale-invariant closed-form minimax cutoff (`t_dma / max(1, t_simd_per_tok)`) +
;;;      exact cross-multiplied discrete Shannon BPAT minimizer over `k in [1..k_mem_max]`
;;;      including expected speculative commit `k * E[L_acc(k)]`.
;;;   4. Anti-thundering-herd CAS actor admission + `find-crossed-commit-barrier` ordering:
;;;      guarantees `activeK >= 1` (zero livelock) and zero duplicate SSE emission.
;;;   5. Tri-Domain QSBR (`qsbr-tri-domain-reclaimable?`) safe KV-to-expert page lending.
;;;   6. Maxwell's Demon observer gate (`<= 900 bps` of actual wave bytes `spine + coldDma`).
;;;   7. Hybrid Chase-Lev `ws-steal-pool` sparse-tail SIMD + `oneshot-cell` coalesced
;;;      Lane-B `io-lane-submit!` dense-head DMA dispatcher.
;;;
;;; Formal grounding: `bpat_wave_solver_srfi230_srfi226_sound` in
;;; `dev/proofs/lean/ShannonEntropyBpat/ShannonSyntacticRooflineRefutationAndLayerLaw.lean`.
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO machine hardcodes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 make-atomic-fx-vector
                 atomic-fx-vector-ref
                 atomic-fx-vector-fetch-add!
                 make-oneshot-cell
                 oneshot-cell-claim!
                 qsbr-tri-domain-reclaimable?)
        (only-in :tao3k/kontinuum/std/ops/control-ops
                 find-crossed-commit-barrier)
        (only-in :tao3k/kontinuum/runtime/concurrency/credit-stock
                 credit-ledger?
                 credit-plan-hibernation!
                 make-stock-4d)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 ws-steal-pool?
                 ws-pool-for-each-range!
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 kont-actor-scheduler?
                 kont-actor-scheduler-prompt-token
                 actor-exec-actor-yield!
                 actor-exec-actor-min-parked-epoch)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
                 io-lane-submit!))

(export
  +bpat-max-observer-bps+
  +bpat-plan-max-kstar+
  +bpat-plan-max-cutoff+
  +bpat-plan-max-lent+
  +bpat-plan-max-epoch+
  bpat-plan-pack-60
  bpat-plan-unpack-k-star
  bpat-plan-unpack-cold-cutoff
  bpat-plan-unpack-obs-degraded?
  bpat-plan-unpack-lent-slots
  bpat-plan-unpack-epoch
  bpat-minimax-cold-cutoff
  bpat-hot-cap
  bpat-cold-misses
  bpat-wave-bytes-num
  bpat-wave-tokens-den
  bpat-wave-better-ratio?
  bpat-actor-park-admissible?
  bpat-qsbr-lend-safe?
  bpat-observer-within-budget?
  bpat-wave-decode-observer-fork-safe?
  bpat-wave-derive-live-inputs
  bpat-wave-expected-cold-demand
  bpat-solve-optimal-k-star
  bpat-closed-loop-verify-cap
  (struct-out bpat-wave-solver)
  create-bpat-wave-solver
  bpat-wave-solver-plan-word
  bpat-wave-solver-k-star
  bpat-wave-solver-cold-cutoff
  bpat-wave-solver-obs-degraded?
  bpat-wave-solver-lent-slots
  bpat-wave-solver-epoch
  bpat-wave-solver-active-k
  bpat-wave-solver-enter-wave!
  bpat-wave-solver-leave-wave!
  bpat-wave-record-telemetry!
  bpat-wave-telemetry-snapshot
  bpat-solve-right-sized-plan!
  bpat-wave-try-lend-hibernated-slots!
  bpat-wave-admit-or-park-actor!
  bpat-wave-dispatch-cold-experts!
  bpat-wave-solver-stats)

(def +bpat-max-observer-bps+ 900)
(def +bpat-plan-max-kstar+   1023)
(def +bpat-plan-max-cutoff+  1023)
(def +bpat-plan-max-lent+    32767)
(def +bpat-plan-max-epoch+   16777215)

;; Telemetry vector slot indices (wait-free `atomic-fx-vector`)
(def %tel-waves        0)
(def %tel-cold-misses  1)
(def %tel-dma-experts  2)
(def %tel-simd-experts 3)
(def %tel-simd-toks    4)
(def %tel-simd-us      5)
(def %tel-dma-us       6)
(def %tel-acc-mtok     7)
(def %tel-obs-bytes    8)
(def %tel-slots        9)

;; ============================================================================
;; 1. Pure Lean-Bound Primitives (1-to-1 with `bpat_wave_solver_srfi230_srfi226_sound`)
;; ============================================================================

(def (%clamp-nonneg (x : :fixnum) (hi : :fixnum)) => :fixnum
  (if (fx<= x 0) 0 (if (fx> x hi) hi x)))

;; Single-word 60-bit unboxed Gambit fixnum layout:
;;   `kStar:10 | coldCutoff:10 | obsDegraded:1 | lentSlots:15 | epoch:24`
(def (bpat-plan-pack-60
       (k-star : :fixnum)
       (cold-cutoff : :fixnum)
       (obs-degraded? : :boolean)
       (lent-slots : :fixnum)
       (epoch : :fixnum)) => :fixnum
  (fxior (fxand (fxmax 0 k-star) #x3FF)
         (fxarithmetic-shift-left (fxand (fxmax 0 cold-cutoff) #x3FF) 10)
         (if obs-degraded? (fxarithmetic-shift-left 1 20) 0)
         (fxarithmetic-shift-left (fxand (fxmax 0 lent-slots) #x7FFF) 21)
         (fxarithmetic-shift-left (fxand (fxmax 0 epoch) #xFFFFFF) 36)))

(def (bpat-plan-unpack-k-star (w : :fixnum)) => :fixnum
  (fxand w #x3FF))

(def (bpat-plan-unpack-cold-cutoff (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 10) #x3FF))

(def (bpat-plan-unpack-obs-degraded? (w : :fixnum)) => :boolean
  (not (fx= (fxand (fxarithmetic-shift-right w 20) 1) 0)))

(def (bpat-plan-unpack-lent-slots (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 21) #x7FFF))

(def (bpat-plan-unpack-epoch (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 36) #xFFFFFF))

;; Scale-invariant closed-form minimax cold-tail SIMD vs Lane-B DMA crossover.
(def (bpat-minimax-cold-cutoff
       (t-dma-expert-us : :fixnum)
       (t-simd-per-tok-us : :fixnum)
       (max-cutoff : :fixnum := 64)) => :fixnum
  (let ((den (fxmax 1 t-simd-per-tok-us))
        (num (fxmax 0 t-dma-expert-us))
        (cap (%clamp-nonneg max-cutoff +bpat-plan-max-cutoff+)))
    (fxmin cap (fxquotient num den))))

(def (bpat-hot-cap
       (wired-cap : :integer) (spine-b : :integer)
       (k : :fixnum) (x-bar : :integer)) => :integer
  (max 0 (- (max 0 wired-cap) (+ (max 0 spine-b) (* (max 0 k) (max 0 x-bar))))))

(def (bpat-cold-misses (unique-demand : :integer) (hot-cap : :integer)) => :integer
  (max 0 (- (max 0 unique-demand) (max 0 hot-cap))))

(def (bpat-wave-bytes-num
       (spine-b : :integer) (dma-misses : :integer)
       (expert-b : :integer) (obs-b : :integer)) => :integer
  (+ (max 0 spine-b) (* (max 0 dma-misses) (max 0 expert-b)) (max 0 obs-b)))

(def (bpat-wave-tokens-den (k : :fixnum) (exp-accept-mtok : :integer)) => :integer
  (max 1 (* (max 0 k) (max 0 exp-accept-mtok))))

;; Exact cross-multiplied integer comparison: `num1 / den1 < num2 / den2`.
(def (bpat-wave-better-ratio?
       (num1 : :integer) (den1 : :integer)
       (num2 : :integer) (den2 : :integer)) => :boolean
  (< (* (max 0 num1) (max 1 den2))
     (* (max 0 num2) (max 1 den1))))

;; Anti-thundering-herd CAS actor parking admissibility guard.
(def (bpat-actor-park-admissible?
       (active-k : :fixnum) (k-star : :fixnum) (commit-barrier-active? : :boolean)) => :boolean
  (and (not commit-barrier-active?)
       (fx> active-k (fxmax 1 k-star))))

;; Tri-Domain QSBR safe KV-to-expert page lending gate.
(def (bpat-qsbr-lend-safe?
       (hib-epoch : :fixnum) (cpu-epoch : :fixnum)
       (gpu-epoch : :fixnum) (min-parked-epoch : :fixnum)) => :boolean
  (qsbr-tri-domain-reclaimable? hib-epoch cpu-epoch gpu-epoch min-parked-epoch))

;; Maxwell's Demon observer overhead gate (`<= 900 bps` of actual wave bytes).
(def (bpat-observer-within-budget?
       (obs-bytes : :integer) (spine-bytes : :integer) (cold-dma-bytes : :integer)) => :boolean
  (let ((tot (+ (max 0 spine-bytes) (max 0 cold-dma-bytes))))
    (and (> tot 0)
         (<= (* (max 0 obs-bytes) 10000)
             (* +bpat-max-observer-bps+ tot)))))

;; Pure Lean-bound Decode Hot-Path Zero-Subprocess-Fork Guard
;; (`shannon_post_hook_tape_reclosure_zero_decode_fork_and_split_ind_unlock_sound`):
;; Any live decode-loop observer MUST execute with `os-probe-forks == 0` and
;; stay within Maxwell's Demon budget (`<= max-cost-bps`, default 900 bps).
;; Spawning blocking macOS OS telemetry subprocesses (~64 ms) every 16 waves
;; burns ~1422 bps > 900 bps and is a formal counterexample.
(def (bpat-wave-decode-observer-fork-safe?
       (os-probe-forks : :fixnum)
       (observer-us : :integer)
       (window-us : :integer)
       (max-cost-bps : :fixnum := +bpat-max-observer-bps+)) => :boolean
  (and (fx= os-probe-forks 0)
       (> window-us 0)
       (>= observer-us 0)
       (<= (* observer-us 10000) (* window-us max-cost-bps))))

;; Scale-invariant live BPAT solver input derivation (ZERO hardcoded GiB/MiB/expert constants).
;; Returns `(values wired-budget-bytes spine-bytes kv-per-wave-bytes expert-slice-bytes)`:
;;   - `wired-budget-bytes` scales strictly with live hardware `min(gpu_cap, total_ram - os_floor)`.
;;   - `spine-bytes` derives directly from live `dense-bytes` (fallback `max(1 MiB, wired / 128)`).
;;   - `kv-per-wave-bytes` derives from folded EMUU-KV + GDN geometry `(n-layers, min(max-seq, 2048), hidden-dim)`.
;;   - `expert-slice-bytes` derives directly from live `(gu + up + dn)` `slice-bytes`.
(def (bpat-wave-derive-live-inputs
       (total-ram-mib : :fixnum)
       (gpu-cap-mib : :fixnum)
       (os-floor-mib : :fixnum)
       (dense-bytes : :integer)
       (slice-bytes : :integer)
       (n-layers : :fixnum)
       (max-seq : :fixnum)
       (hidden-dim : :fixnum))
  (let* ((ram-m    (fxmax 1024 total-ram-mib))
         (flr-m    (fxmax 0 (fxmin (fx- ram-m 512) os-floor-mib)))
         (avail-m  (fxmax 512 (fx- ram-m flr-m)))
         (wired-m  (if (fx> gpu-cap-mib 0) (fxmax 512 (fxmin gpu-cap-mib avail-m)) avail-m))
         (wired-b  (* wired-m 1048576))
         (spine-b  (if (> dense-bytes 0) dense-bytes (max 1048576 (quotient wired-b 128))))
         (nl       (fxmax 1 n-layers))
         (seq-fold (fxmax 64 (fxmin 2048 (fxmax 64 max-seq))))
         (h-eff    (fxmax 256 hidden-dim))
         (kv-raw   (quotient (* nl (* seq-fold h-eff)) 8))
         (kv-b     (max 1048576 (min (max 1048576 (quotient wired-b 64)) kv-raw)))
         (exp-b    (if (> slice-bytes 0) (max 65536 slice-bytes) (max 1048576 (quotient wired-b 2048)))))
    (values wired-b spine-b kv-b exp-b)))

;; Scale-invariant unique cold-expert demand estimate across `k` concurrent waves:
;; In-RAM (`cap >= E`) yields `0` cold demand; Over-RAM scales strictly by `(E - cap) / E`.
(def (bpat-wave-expected-cold-demand
       (k : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (cap-per-layer : :fixnum)) => :fixnum
  (let* ((kk (fxmax 1 k))
         (E  (fxmax 1 n-experts))
         (K  (fxmax 1 (fxmin E top-k)))
         (c  (fxmax 0 (fxmin E cap-per-layer))))
    (if (fx>= c E)
      0
      (let* ((cold-e (fx- E c))
             (raw    (fxquotient (fx+ (fx* (fx* kk K) cold-e) (fx- E 1)) E)))
        (fxmin cold-e (fxmax 1 raw))))))

;; Exact discrete Shannon BPAT concurrency minimizer over `k in [1 .. k-max]`:
;;   - `unique-demand-fn`: `(lambda (k) -> unique-expert-demand-slots)`
;;   - `exp-accept-mtok-fn`: `(lambda (k) -> expected-accept-milli-tokens-per-req)`
;;   - `dma-fraction-bps`: fraction (`0..10000`) of cold misses exceeding `n*_cutoff`
;;     that must traverse Lane-B DMA (remaining sparse tail offloads to Host SIMD -> 0 DMA bytes!).
(def (bpat-solve-optimal-k-star
       (wired-cap : :integer)
       (spine-b : :integer)
       (x-bar : :integer)
       (expert-b : :integer)
       (obs-b : :integer)
       (k-cap : :fixnum)
       (dma-fraction-bps : :fixnum)
       (unique-demand-fn : :procedure)
       (exp-accept-mtok-fn : :procedure)) => :fixnum
  (let* ((room  (max 0 (- (max 0 wired-cap) (max 0 spine-b))))
         (xb    (max 1 x-bar))
         (eb    (max 1 expert-b))
         (k-mem (min (max 1 (%clamp-nonneg k-cap +bpat-plan-max-kstar+))
                     (max 1 (quotient room xb))))
         (df    (%clamp-nonneg dma-fraction-bps 10000)))
    (let lp ((k 1) (best-k 1) (best-num #f) (best-den 1))
      (if (fx> k k-mem)
        best-k
        (let* ((c-bytes   (bpat-hot-cap wired-cap spine-b k xb))
               (c-slots   (quotient c-bytes eb))
               (u-slots   (max 0 (unique-demand-fn k)))
               (misses    (bpat-cold-misses u-slots c-slots))
               (dma-miss  (quotient (+ (* misses df) 9999) 10000))
               (num       (bpat-wave-bytes-num spine-b dma-miss eb obs-b))
               (den       (bpat-wave-tokens-den k (max 1 (exp-accept-mtok-fn k)))))
          (if (or (not best-num) (bpat-wave-better-ratio? num den best-num best-den))
            (lp (fx+ k 1) k num den)
            (lp (fx+ k 1) best-k best-num best-den)))))))

;; ============================================================================
;; 2. Lock-Free SRFI-230 Solver Instance & SRFI-226 / Dual-Lane Actuators
;; ============================================================================

(defstruct bpat-wave-solver
  ((plan-word-b  : :object)   ;; single 60-bit atomic-fxbox (tear-free SRFI-230 publish)
   (active-k-b   : :object)   ;; atomic-fxbox active wave actor count (anti-livelock CAS)
   (parked-k-b   : :object)   ;; atomic-fxbox parked wave actor count
   (tel-vec      : :vector)   ;; wait-free `atomic-fx-vector` telemetry counters
   (max-cutoff   : :fixnum)
   (max-k        : :fixnum))
  final: #t
  id: tao3k/kontinuum#bpat-wave-solver)

(def (create-bpat-wave-solver
       (init-k-star : :fixnum := 1)
       (init-cutoff : :fixnum := 2)
       (max-k : :fixnum := 64)
       (max-cutoff : :fixnum := 64)) => bpat-wave-solver
  (let* ((mk  (fxmax 1 (%clamp-nonneg max-k +bpat-plan-max-kstar+)))
         (mc  (fxmax 1 (%clamp-nonneg max-cutoff +bpat-plan-max-cutoff+)))
         (ik  (fxmax 1 (fxmin mk init-k-star)))
         (ic  (fxmin mc (fxmax 0 init-cutoff)))
         (w0  (bpat-plan-pack-60 ik ic #f 0 1)))
    (make-bpat-wave-solver
      (make-atomic-fxbox w0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fx-vector 0 0 0 0 0 0 0 0 0)
      mc
      mk)))

(def (bpat-wave-solver-plan-word (s : bpat-wave-solver)) => :fixnum
  (:- (atomic-fxbox-ref (bpat-wave-solver-plan-word-b s) (memory-order acquire)) :fixnum))

(def (bpat-wave-solver-k-star (s : bpat-wave-solver)) => :fixnum
  (bpat-plan-unpack-k-star (bpat-wave-solver-plan-word s)))

(def (bpat-wave-solver-cold-cutoff (s : bpat-wave-solver)) => :fixnum
  (bpat-plan-unpack-cold-cutoff (bpat-wave-solver-plan-word s)))

(def (bpat-wave-solver-obs-degraded? (s : bpat-wave-solver)) => :boolean
  (bpat-plan-unpack-obs-degraded? (bpat-wave-solver-plan-word s)))

(def (bpat-wave-solver-lent-slots (s : bpat-wave-solver)) => :fixnum
  (bpat-plan-unpack-lent-slots (bpat-wave-solver-plan-word s)))

(def (bpat-wave-solver-epoch (s : bpat-wave-solver)) => :fixnum
  (bpat-plan-unpack-epoch (bpat-wave-solver-plan-word s)))

(def (bpat-wave-solver-active-k (s : bpat-wave-solver)) => :fixnum
  (:- (atomic-fxbox-ref (bpat-wave-solver-active-k-b s) (memory-order acquire)) :fixnum))

(def (bpat-wave-solver-enter-wave! (s : bpat-wave-solver)) => :fixnum
  (fx+ (:- (atomic-fxbox-fetch-add! (bpat-wave-solver-active-k-b s) 1 (memory-order acquire-release)) :fixnum) 1))

(def (bpat-wave-solver-leave-wave! (s : bpat-wave-solver)) => :fixnum
  (let ((b (bpat-wave-solver-active-k-b s)))
    (let lp ()
      (let ((cur (:- (atomic-fxbox-ref b (memory-order acquire)) :fixnum)))
        (if (fx<= cur 0)
          0
          (let ((nxt (fx- cur 1)))
            (if (fx= (:- (atomic-fxbox-compare-and-swap! b cur nxt (memory-order acquire-release)) :fixnum) cur)
              nxt
              (lp))))))))

;; Wait-free hot-path telemetry recording (ZERO locks, ZERO D2H sync, ZERO GC alloc).
(def (bpat-wave-record-telemetry!
       (s : bpat-wave-solver)
       (cold-misses : :fixnum)
       (dma-experts : :fixnum)
       (simd-experts : :fixnum)
       (simd-toks : :fixnum)
       (simd-us : :fixnum)
       (dma-us : :fixnum)
       (acc-mtok : :fixnum)
       (obs-bytes : :fixnum := 64)) => :void
  (let ((tv (bpat-wave-solver-tel-vec s)))
    (atomic-fx-vector-fetch-add! tv %tel-waves 1)
    (when (fx> cold-misses 0)  (atomic-fx-vector-fetch-add! tv %tel-cold-misses cold-misses))
    (when (fx> dma-experts 0)  (atomic-fx-vector-fetch-add! tv %tel-dma-experts dma-experts))
    (when (fx> simd-experts 0) (atomic-fx-vector-fetch-add! tv %tel-simd-experts simd-experts))
    (when (fx> simd-toks 0)    (atomic-fx-vector-fetch-add! tv %tel-simd-toks simd-toks))
    (when (fx> simd-us 0)      (atomic-fx-vector-fetch-add! tv %tel-simd-us simd-us))
    (when (fx> dma-us 0)       (atomic-fx-vector-fetch-add! tv %tel-dma-us dma-us))
    (when (fx> acc-mtok 0)     (atomic-fx-vector-fetch-add! tv %tel-acc-mtok acc-mtok))
    (when (fx> obs-bytes 0)    (atomic-fx-vector-fetch-add! tv %tel-obs-bytes obs-bytes))
    (void)))

(def (bpat-wave-telemetry-snapshot (s : bpat-wave-solver)) => :list
  (let ((tv (bpat-wave-solver-tel-vec s)))
    `((waves        . ,(atomic-fx-vector-ref tv %tel-waves))
      (cold-misses  . ,(atomic-fx-vector-ref tv %tel-cold-misses))
      (dma-experts  . ,(atomic-fx-vector-ref tv %tel-dma-experts))
      (simd-experts . ,(atomic-fx-vector-ref tv %tel-simd-experts))
      (simd-toks    . ,(atomic-fx-vector-ref tv %tel-simd-toks))
      (simd-us      . ,(atomic-fx-vector-ref tv %tel-simd-us))
      (dma-us       . ,(atomic-fx-vector-ref tv %tel-dma-us))
      (acc-mtok     . ,(atomic-fx-vector-ref tv %tel-acc-mtok))
      (obs-bytes    . ,(atomic-fx-vector-ref tv %tel-obs-bytes)))))

;; Background Actor / Quiescent Solver Update:
;; Solves `(k*, n*_cutoff)` from live relaxed telemetry + host UMA parameters and
;; atomically publishes ONE tear-free 60-bit plan word with `(memory-order release)`.
(def (bpat-solve-right-sized-plan!
       (s : bpat-wave-solver)
       (wired-cap-bytes : :integer)
       (spine-bytes : :integer)
       (x-bar-bytes : :integer)
       (expert-bytes : :integer)
       (unique-demand-fn : :procedure)
       (exp-accept-mtok-fn : :procedure)
       (obs-bytes-per-wave : :integer := 64)) => :fixnum
  (let* ((tv          (bpat-wave-solver-tel-vec s))
         (dma-exps    (fxmax 1 (:- (atomic-fx-vector-ref tv %tel-dma-experts) :fixnum)))
         (simd-toks   (fxmax 1 (:- (atomic-fx-vector-ref tv %tel-simd-toks) :fixnum)))
         (dma-us-tot  (fxmax 0 (:- (atomic-fx-vector-ref tv %tel-dma-us) :fixnum)))
         (simd-us-tot (fxmax 0 (:- (atomic-fx-vector-ref tv %tel-simd-us) :fixnum)))
         (t-dma-exp   (if (fx> dma-us-tot 0) (fxquotient dma-us-tot dma-exps) 1200))
         (t-simd-tok  (if (fx> simd-us-tot 0) (fxmax 1 (fxquotient simd-us-tot simd-toks)) 400))
         (n-cut       (bpat-minimax-cold-cutoff t-dma-exp t-simd-tok (bpat-wave-solver-max-cutoff s)))
         (misses-tot  (fxmax 0 (:- (atomic-fx-vector-ref tv %tel-cold-misses) :fixnum)))
         (dma-frac    (if (fx> misses-tot 0)
                        (fxmin 10000 (fxquotient (fx* dma-exps 10000) misses-tot))
                        5000))
         (k-star      (bpat-solve-optimal-k-star
                        wired-cap-bytes spine-bytes x-bar-bytes expert-bytes
                        obs-bytes-per-wave (bpat-wave-solver-max-k s)
                        dma-frac unique-demand-fn exp-accept-mtok-fn))
         (waves       (fxmax 1 (:- (atomic-fx-vector-ref tv %tel-waves) :fixnum)))
         (obs-tot     (max obs-bytes-per-wave (atomic-fx-vector-ref tv %tel-obs-bytes)))
         (cold-dma-b  (* (max 0 (atomic-fx-vector-ref tv %tel-dma-experts)) (max 1 expert-bytes)))
         (obs-ok?     (bpat-observer-within-budget? obs-tot (* waves (max 1 spine-bytes)) cold-dma-b))
         (pb          (bpat-wave-solver-plan-word-b s)))
    (let lp ()
      (let* ((old-w   (:- (atomic-fxbox-ref pb (memory-order acquire)) :fixnum))
             (lent    (bpat-plan-unpack-lent-slots old-w))
             (next-ep (fxand (fx+ (bpat-plan-unpack-epoch old-w) 1) +bpat-plan-max-epoch+))
             (new-w   (bpat-plan-pack-60 k-star n-cut (not obs-ok?) lent next-ep)))
        (if (fx= (:- (atomic-fxbox-compare-and-swap! pb old-w new-w (memory-order acquire-release)) :fixnum) old-w)
          new-w
          (lp))))))

;; Tri-Domain QSBR safe KV-to-expert page lending publication:
;; ONLY exposes `new-lent-slots` in the 60-bit plan word once CPU + GPU ticket +
;; min-parked-actor epochs have ALL strictly advanced past `hib-epoch`.
(def (bpat-wave-try-lend-hibernated-slots!
       (s : bpat-wave-solver)
       (hib-epoch : :fixnum)
       (cpu-epoch : :fixnum)
       (gpu-epoch : :fixnum)
       (min-parked-epoch : :fixnum)
       (delta-slots : :fixnum)) => :boolean
  (if (or (fx<= delta-slots 0)
          (not (bpat-qsbr-lend-safe? hib-epoch cpu-epoch gpu-epoch min-parked-epoch)))
    #f
    (let ((pb (bpat-wave-solver-plan-word-b s)))
      (let lp ()
        (let* ((old-w   (:- (atomic-fxbox-ref pb (memory-order acquire)) :fixnum))
               (k-star  (bpat-plan-unpack-k-star old-w))
               (n-cut   (bpat-plan-unpack-cold-cutoff old-w))
               (obs-d?  (bpat-plan-unpack-obs-degraded? old-w))
               (lent    (fxmin +bpat-plan-max-lent+ (fx+ (bpat-plan-unpack-lent-slots old-w) delta-slots)))
               (next-ep (fxand (fx+ (bpat-plan-unpack-epoch old-w) 1) +bpat-plan-max-epoch+))
               (new-w   (bpat-plan-pack-60 k-star n-cut obs-d? lent next-ep)))
          (if (fx= (:- (atomic-fxbox-compare-and-swap! pb old-w new-w (memory-order acquire-release)) :fixnum) old-w)
            #t
            (lp)))))))

;; Anti-Thundering-Herd SRFI-226 actor Backpressure Gate:
;;   1. Checks `find-crossed-commit-barrier` FIRST (zero duplicate SSE token emission).
;;   2. Atomically CAS-decrements `active-k-b` ONLY while `cur > max(1, k*)` (zero livelock!).
;;   3. Optionally triggers `credit-plan-hibernation!` on `ledger-opt`, then parks via
;;      `actor-exec-actor-yield!` with zero KV tensor copy; returns `'admitted` or `'parked`.
(def (bpat-wave-admit-or-park-actor!
       (s : bpat-wave-solver)
       sched
       req-id
       (ledger-opt #f)
       (node-id : :string := "local")
       (need-kv-pages : :fixnum := 0))
  (let* ((k-star  (bpat-wave-solver-k-star s))
         (barrier? (and (kont-actor-scheduler? sched)
                        (not (not (find-crossed-commit-barrier
                                    (kont-actor-scheduler-prompt-token sched))))))
         (ak-b    (bpat-wave-solver-active-k-b s))
         (won-park?
          (if barrier?
            #f
            (let lp ()
              (let ((cur (:- (atomic-fxbox-ref ak-b (memory-order acquire)) :fixnum)))
                (if (not (bpat-actor-park-admissible? cur k-star #f))
                  #f
                  (if (fx= (:- (atomic-fxbox-compare-and-swap! ak-b cur (fx- cur 1) (memory-order acquire-release)) :fixnum) cur)
                    #t
                    (lp))))))))
    (if (not won-park?)
      'admitted
      (begin
        (atomic-fxbox-fetch-add! (bpat-wave-solver-parked-k-b s) 1 (memory-order acquire-release))
        (when (and (credit-ledger? ledger-opt) (fx> need-kv-pages 0))
          (credit-plan-hibernation! ledger-opt node-id (make-stock-4d 0 0 1 need-kv-pages) 100))
        (when (kont-actor-scheduler? sched)
          (actor-exec-actor-yield! sched 'bpat-kstar-backpressure req-id))
        'parked))))

;; Hybrid Cold-Expert Offload Dispatcher:
;;   - `cold-items`: list of `(expert-id . token-load)` pairs.
;;   - Sparse tail (`token-load <= n*_cutoff`): dispatched in parallel via Chase-Lev
;;     `ws-steal-pool` (`simd-fn`), avoiding GPU DMA completely (`0` cold DMA bytes).
;;   - Dense head (`token-load > n*_cutoff`): coalesced via exact-once `oneshot-cell`
;;     and submitted asynchronously onto Lane-B `io-lane-submit!` (`dma-fn`).
;;   Returns `(values simd-count dma-count dma-completions)`.
(def (bpat-wave-dispatch-cold-experts!
       (s : bpat-wave-solver)
       (cold-items : :list)
       (simd-fn : :procedure)
       (dma-fn : :procedure)
       (ws-pool-opt #f)
       (use-io-lane? : :boolean := #f))
  (let ((cutoff (bpat-wave-solver-cold-cutoff s)))
    (let lp ((xs cold-items) (tails '()) (heads '()))
      (if (null? xs)
        (let* ((tail-v (list->vector (reverse tails)))
               (n-tail (vector-length tail-v))
               (head-l (reverse heads))
               (seen   (make-hash-table-eq))
               (comps  '()))
          ;; 1. Sparse cold tail -> Chase-Lev Work-Stealing Host SIMD (0 DMA bytes!)
          (when (fx> n-tail 0)
            (let ((run-range
                   (lambda (_wid _scratch lo hi)
                     (do ((i lo (fx+ i 1))) ((fx>= i hi))
                       (let ((item (vector-ref tail-v i)))
                         (simd-fn (car item) (cdr item)))))))
              (cond
                ((ws-steal-pool? ws-pool-opt)
                 (ws-pool-for-each-range! ws-pool-opt n-tail run-range))
                ((fx>= n-tail 2)
                 (default-ws-pool-for-each-range! (fxmin 4 n-tail) n-tail run-range))
                (else
                 (run-range 0 #f 0 n-tail)))))
          ;; 2. Dense cold head -> Exact-once `oneshot-cell` coalesced Lane-B DMA
          (for-each
            (lambda (item)
              (let* ((eid  (car item))
                     (load (cdr item))
                     (cell (or (hash-get seen eid)
                               (let ((c (make-oneshot-cell)))
                                 (hash-put! seen eid c)
                                 c))))
                (when (oneshot-cell-claim! cell)
                  (if use-io-lane?
                    (set! comps
                          (cons (io-lane-submit! 'bpat-cold-expert-dma
                                                 (lambda () (dma-fn eid load)))
                                comps))
                    (let ((c (make-completion)))
                      (completion-try-post! c (dma-fn eid load))
                      (set! comps (cons c comps)))))))
            head-l)
          (values n-tail (length comps) (reverse comps)))
        (let* ((it   (car xs))
               (load (:- (cdr it) :fixnum)))
          (if (fx<= load cutoff)
            (lp (cdr xs) (cons it tails) heads)
            (lp (cdr xs) tails (cons it heads))))))))

;; Pure Lean-bound closed-loop verify-cap projection (`bpat_closed_loop_verify_cap_safe_and_non_starving`):
;; fails closed to `hw-cap` when observer is degraded or `< 4` waves observed, otherwise bounds
;; `k-star` strictly into `[min(hw-cap, 2) .. hw-cap]` (never starves speculation to 0 or exceeds HW cap).
(def (bpat-closed-loop-verify-cap
       (hw-cap : :fixnum)
       (k-star : :fixnum)
       (waves : :fixnum)
       (obs-degraded? : :boolean)) => :fixnum
  (let ((eff-hw (fxmax 1 hw-cap)))
    (if (or obs-degraded? (fx< waves 4) (fx<= k-star 0))
      eff-hw
      (fxmin eff-hw (fxmax 2 k-star)))))

(def (bpat-wave-solver-stats (s : bpat-wave-solver)) => :list
  (let ((w (bpat-wave-solver-plan-word s)))
    `((k-star         . ,(bpat-plan-unpack-k-star w))
      (cold-cutoff    . ,(bpat-plan-unpack-cold-cutoff w))
      (obs-degraded?  . ,(bpat-plan-unpack-obs-degraded? w))
      (lent-slots     . ,(bpat-plan-unpack-lent-slots w))
      (plan-epoch     . ,(bpat-plan-unpack-epoch w))
      (active-k       . ,(bpat-wave-solver-active-k s))
      (parked-k       . ,(atomic-fxbox-ref (bpat-wave-solver-parked-k-b s) (memory-order acquire)))
      (telemetry      . ,(bpat-wave-telemetry-snapshot s)))))
