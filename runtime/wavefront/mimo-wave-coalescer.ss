;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Session Masked MIMO `8x8` & Heterogeneous Continuous-Batching
;;; Wave Coalescer (`runtime/wavefront/mimo-wave-coalescer.ss`, RFC-0005 Dim II/III).
;;; Unifies model-blind `min-kv-cap` discovery, `MimoDarkSlotScheduler.` wave admission,
;;; `EntropyTreeGovernor.` exact `BPAT` accounting, bank-sig-keyed `C4RewriterStack`
;;; compile-only prewarm, and heterogeneous `is_tree = 2` (`cb_mode`) mixed prefill+decode
;;; (`K in [1..8]` banked GDN / `K in [1..64]` non-recurrent, Lean Theorems 22-29).
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy mcone-wave-requires-lmhead?)
        (only-in :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill
                 nd9-mcone-gdn-bulk-prefill-admissible?)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-spec.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "concurrent-batch-server.ss"
        "mimo-dark-slot-scheduler.ss"
        "banked-gdn-pool.ss"
        "mimo-wave-coalescer-bank.ss"
        "mimo-bulk-suffix-prefill.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :std/sync/atomic)

(export
  +mimo-coalescer-max-streams+
  +mimo-coalescer-max-streams-non-recurrent+
  +mimo-gdn-max-bank-bytes+
  (struct-out mimo-coalesced-report)
  (struct-out mimo-queue-report)
  mimo-discover-min-kv-cap
  mimo-gdn-bank-bytes
  mimo-coalesce-plan-admissible?
  mimo-live-root-reuse-admissible?
  mimo-normalize-gdn-mask
  mimo-release-gdn-pool!
  mimo-coalescer-prewarm-tapes!
  mimo-coalescer-run-continuous-queue!
  mimo-coalescer-run-heterogeneous-sessions!
  MimoWaveCoalescer.)

(def +mimo-coalescer-max-streams+ 8)
(def +mimo-coalescer-max-streams-non-recurrent+ 64) ;; Lean Theorem 28: 0 B bank RAM on pure-attention/MoE models!
(def +mimo-gdn-max-bank-bytes+ 536870912) ;; 512 MiB (Lean Theorem 23)
(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))

(defstruct mimo-coalesced-report
  ((streams           : :fixnum)
   (prefix-len        : :fixnum)
   (lane-stride       : :fixnum)
   (min-kv-cap        : :fixnum)
   (waves-total       : :fixnum)
   (decode-waves      : :fixnum)
   (total-gen-tokens  : :fixnum)
   (elapsed-ms        : :flonum)
   (decode-ms         : :flonum)
   (aggregate-tps     : :flonum)
   (per-stream-tps    : :flonum)
   (bpat-gb           : :flonum)
   (bpat-reduction-x  : :flonum)
   (extra-weight-bytes : :fixnum)
   (nan-count         : :fixnum)
   (stream-tokens     : :vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-coalesced-report)

(defstruct mimo-queue-report
  ((total-requests       : :fixnum)
   (physical-lanes       : :fixnum)
   (prefix-len           : :fixnum)
   (lane-stride          : :fixnum)
   (min-kv-cap           : :fixnum)
   (waves-total          : :fixnum)
   (decode-waves         : :fixnum)
   (total-gen-tokens     : :fixnum)
   (recycled-slots       : :fixnum)
   (trailing-compactions : :fixnum)
   (mean-active-lanes    : :flonum)
   (slot-saturation      : :flonum)
   (recycle-blit-ms      : :flonum)
   (elapsed-ms           : :flonum)
   (decode-ms            : :flonum)
   (aggregate-tps        : :flonum)
   (per-stream-tps       : :flonum)
   (bpat-gb              : :flonum)
   (bpat-reduction-x     : :flonum)
   (extra-weight-bytes   : :fixnum)
   (nan-count            : :fixnum)
   (request-tokens       : :vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-queue-report)

;; Model-blind scan of compiled `gpu-program` to find the tightest physical KV ring
;; capacity across ALL attention layers (e.g., `1024` SWA window on `Gemma-4-26B-A4B`,
;; `max-seq` on pure-global models). Prevents silent SWA wrap aliasing in `cb_mode`!
(def (mimo-discover-min-kv-cap prog) => :fixnum
  (%mimo-discover-min-kv-cap-impl prog))

;; Total GPU bank bytes required for `K` parallel streams on a hybrid GDN model
;; (`n-layers` GDN layers with `nv` value heads of `dk x dk` FP32 state + `n-ch x 4` conv state).
(def (mimo-gdn-bank-bytes (K : :fixnum) (n-layers : :fixnum) (nv : :fixnum)
                          (dk : :fixnum) (n-ch : :fixnum)) => :fixnum
  (* K n-layers (+ (* nv dk dk 4) (* n-ch 4 4))))

;; Fail-closed capacity & architecture admissibility guard (Lean Theorems 22, 23, 25, 26 & 28):
;;   - Pure-attention / MoE (`not has-recurrent?`): `1 <= K <= 64` (`0 B` recurrent bank RAM)
;;   - Banked hybrid GDN (`gdn-banked?`): `1 <= K <= 8` (`<= 408 MiB < 512 MiB` UMA bank cap)
;;   - `P >= 0`, `S >= max-lane-need >= 1`, and `P + K * S <= min-kv-cap`
(def (mimo-coalesce-plan-admissible? (has-recurrent? : :boolean)
                                     (K : :fixnum)
                                     (prefix-len : :fixnum)
                                     (max-lane-need : :fixnum)
                                     (min-kv-cap : :fixnum)
                                     gdn-banked?: (gdn-banked? : :boolean := #f)) => :boolean
  (let ((max-k (if has-recurrent?
                 +mimo-coalescer-max-streams+
                 +mimo-coalescer-max-streams-non-recurrent+)))
    (and (or (not has-recurrent?) gdn-banked?)
         (fx>= K 1) (fx<= K max-k)
         (fx>= prefix-len 0) (fx>= max-lane-need 1)
         (fx<= (fx+ prefix-len (fx* K max-lane-need)) min-kv-cap))))

;; Fail-closed Trigger B Zero-Re-Prefill Live Root KV/GDN Snapshot Reuse Gate
;; (`LiveForkReuseAndQuotientTraceSafety.lean` Theorem 47 & `[RED-NEG 45]`):
;;   - Rejects un-flushed pending R1/CEGAR state (`pending-dirty? = #t`).
;;   - Rejects zero or stale/divergent live GPU position (`gpu-pos != expected-pos`).
;;   - Enforces full MIMO KV / SWA / banked-GDN capacity bounds with `P = expected-pos`.
(def (mimo-live-root-reuse-admissible? (gpu-pos : :fixnum)
                                       (expected-pos : :fixnum)
                                       (pending-dirty? : :boolean)
                                       (has-recurrent? : :boolean)
                                       (K : :fixnum)
                                       (max-lane-need : :fixnum)
                                       (min-kv-cap : :fixnum)
                                       gdn-banked?: (gdn-banked? : :boolean := #f)) => :boolean
  (and (not pending-dirty?)
       (fx> expected-pos 0)
       (fx= gpu-pos expected-pos)
       (mimo-coalesce-plan-admissible?
         has-recurrent? K expected-pos max-lane-need min-kv-cap
         gdn-banked?: gdn-banked?)))

;; Release any GPU GDN bank held by a session's reusable `BankedGdnPool.`.
(def (mimo-release-gdn-pool! (pool : banked-gdn-pool)) => :void
  (banked-gdn-pool-release! pool %mimo-gdn-bank-free!)
  (void))

;; Normalize active lane bitmask (`>= eff-k` bits -> 1) so trailing compaction keeps `gdn-m == #xFF`.
(def (mimo-normalize-gdn-mask (amask : :fixnum) (eff-k : :fixnum)) => :fixnum
  (let* ((ek      (fxmax 0 (fxmin 8 eff-k)))
         (low-m   (fxand (fx- (fxarithmetic-shift-left 1 ek) 1) #xFF))
         (hi-ones (fxand (fxnot low-m) #xFF)))
    (fxand (fxior amask hi-ones) #xFF)))

;; Law 20 Compile-Only `M-Cone` Antichain Wave-Width Pre-Warming (`Theorems PW-3a..3c`).
(def (mimo-coalescer-prewarm-tapes!
       prog tenc (dyadic-widths : :list)
       gdn-pool-opt:        (gdn-pool-opt #f)
       with-decode-mode-fn: (with-mode-fn #f)
       full-splitk?:        (full-splitk? : :boolean := #t)) => :fixnum
  (%mimo-coalescer-prewarm-tapes-impl!
    prog tenc dyadic-widths gdn-pool-opt with-mode-fn full-splitk?))

(def (%as-s32 toks) => :s32vector
  (cond
    ((s32vector? toks) (:- toks :s32vector))
    ((list? toks)
     (let* ((n (length toks)) (v (make-s32vector n 0)))
       (let lp ((xs toks) (i 0)) => :s32vector
         (if (null? xs) v
           (begin (s32vector-set! v i (:- (car xs) :fixnum)) (lp (cdr xs) (fx+ i 1)))))))
    ((vector? toks)
     (let* ((n (vector-length toks)) (v (make-s32vector n 0)))
       (do ((i 0 (fx+ i 1))) ((fx>= i n))
         (s32vector-set! v i (:- (vector-ref toks i) :fixnum)))
       v))
    (else (make-s32vector 0 0))))

(def (%as-max-gens-vec (N : :fixnum) (default-max : :fixnum) max-gens-opt) => :u32vector
  (let ((v (make-u32vector N (fxmax 1 default-max))))
    (cond
      ((vector? max-gens-opt)
       (do ((i 0 (fx+ i 1))) ((fx>= i (fxmin N (vector-length max-gens-opt))))
         (u32vector-set! v i (fxmax 1 (:- (vector-ref max-gens-opt i) :fixnum)))))
      ((pair? max-gens-opt)
       (let lp ((xs max-gens-opt) (i 0))
         (when (and (pair? xs) (fx< i N))
           (u32vector-set! v i (fxmax 1 (:- (car xs) :fixnum)))
           (lp (cdr xs) (fx+ i 1))))))
    v))

;; Execute an arbitrary queue of `N >= 1` heterogeneous conversations over ONE
;; shared immutable prefix `prefix-toks` (`P >= 0`) and `K` physical KV lanes
;; (`1 <= K <= 8` banked-GDN or `1 <= K <= 64` non-recurrent MoE/attention) via
;; continuous-batching `is_tree = 2` (`cb_mode`) slot recycling + trailing idle-lane
;; compaction (Lean Theorems 28 & 29, `0 B` extra weight DRAM, `0` stale-KV leak!).
(def (mimo-coalescer-run-continuous-queue!
       prog tenc prefix-toks request-prompts
       (max-gen : :fixnum := 64)
       max-lanes:             (max-lanes : :fixnum := 0)
       max-gens:              (max-gens #f)
       eos-ids:               (eos-ids '())
       sched-opt:             (sched-opt #f)
       gov-opt:               (gov-opt #f)
       b1-bytes:              (b1-bytes : :flonum := 4200000000.0)
       reuse-live-prefix-pos: (reuse-live-prefix-pos #f)
       pending-dirty?:        (pending-dirty? : :boolean := #f)
       strict-live-reuse?:    (strict-live-reuse? : :boolean := #f)
       on-prefix-plan:        (on-prefix-plan #f)
       on-wave-complete:      (on-wave-complete #f)
       on-lane-event:         (on-lane-event #f)
       gdn-pool-opt:          (gdn-pool-opt #f)
       pre-seeded:            (pre-seeded #f))
  => mimo-queue-report
  (let* ((has-rec?  (and (gpu-prog-has-recurrent? prog) #t))
         (pvec      (%as-s32 prefix-toks))
         (pvec-len  (s32vector-length pvec))
         (live-req? (fixnum? reuse-live-prefix-pos))
         (live-pos  (if live-req? (:- reuse-live-prefix-pos :fixnum) 0))
         (gpu-pos0  (if live-req? (:- (gpu-prog-pos prog) :fixnum) 0))
         (live-pos-ok? (and live-req? (not pending-dirty?) (fx> live-pos 0) (fx= gpu-pos0 live-pos)))
         (_live-chk (when (and live-req? (not live-pos-ok?) (or strict-live-reuse? (fx= pvec-len 0)))
                      (error "mimo-coalescer-run-continuous-queue!: live root reuse rejected (stale pos or dirty pending)"
                             gpu-pos0 live-pos pending-dirty?)))
         (use-live? live-pos-ok?)
         (P         (if use-live? live-pos pvec-len))
         (rlist     (if (vector? request-prompts) (vector->list request-prompts) request-prompts))
         (rvecs     (list->vector (map %as-s32 rlist)))
         (N         (vector-length rvecs))
         (max-k     (if has-rec?
                      +mimo-coalescer-max-streams+
                      +mimo-coalescer-max-streams-non-recurrent+))
         (min-cap   (mimo-discover-min-kv-cap prog)))
    (when (fx<= N 0)
      (error "mimo-coalescer-run-continuous-queue!: empty request queue" N))
    (let* ((mgvec    (%as-max-gens-vec N max-gen max-gens))
           (max-need (let lp ((i 0) (m 0))
                       (if (fx>= i N) m
                         (let ((pl (s32vector-length (vector-ref rvecs i))))
                           (when (fx<= pl 0)
                             (error "mimo-coalescer-run-continuous-queue!: empty private prompt for request" i))
                           (lp (fx+ i 1) (fxmax m (fx+ pl (u32vector-ref mgvec i))))))))
           (tot-work (let lp ((i 0) (s 0))
                       (if (fx>= i N) s
                         (lp (fx+ i 1) (fx+ s (s32vector-length (vector-ref rvecs i)) (u32vector-ref mgvec i))))))
           (K        (if (fx> max-lanes 0)
                       max-lanes
                       (let ((fit-k (if (and (fx> min-cap P) (fx> max-need 0))
                                      (fxquotient (fx- min-cap P) max-need)
                                      0)))
                         (fxmin N (fxmin max-k fit-k))))))
      (when (or (fx<= K 0) (fx> K max-k) (fx> K N))
        (error "mimo-coalescer-run-continuous-queue!: physical lane count K out of bounds" K max-k N))
      (let* ((single-rec-lane? (and has-rec? (fx= K 1) (fx= N 1)))
             (pooled?          (and has-rec? (not single-rec-lane?) (banked-gdn-pool? gdn-pool-opt)))
             (gdn-bank         (cond
                                 ((or (not has-rec?) single-rec-lane?) #f)
                                 (pooled?
                                  (let-values (((bk _hit?)
                                                (banked-gdn-pool-acquire!
                                                  (:- gdn-pool-opt banked-gdn-pool)
                                                  prog K %mimo-gdn-bank-alloc %mimo-gdn-bank-free!)))
                                    bk))
                                 (else (%mimo-gdn-bank-alloc prog K))))
             (banked?  (or single-rec-lane? (and gdn-bank #t))))
        (unless (if use-live?
                  (mimo-live-root-reuse-admissible?
                    gpu-pos0 live-pos pending-dirty? has-rec? K max-need min-cap gdn-banked?: banked?)
                  (mimo-coalesce-plan-admissible? has-rec? K P max-need min-cap gdn-banked?: banked?))
          (unless pooled? (%mimo-gdn-bank-free! prog gdn-bank))
          (error "mimo-coalescer-run-continuous-queue!: plan violates MIMO KV/recurrence bounds"
                 has-rec? banked? use-live? K P max-need min-cap))
        (when (procedure? on-prefix-plan)
          (on-prefix-plan use-live? (if use-live? 0 P) P))
        (let ((prev-rw #f)
              (installed? #f))
          (unwind-protect
            (let* ((S      (fxquotient (fx- min-cap P) K))
                   (nops   (gpu-prog-op-count prog))
                   (mseq   (gpu-prog-max-seq prog))
                   (emmu   (make-emmu-kv-tree mseq))
                   (gov    (or gov-opt (create-entropy-tree-governor b1-bytes (gpu-program-has-moe? prog) #f)))
                   (toks   (make-s32vector K 0))
                   (outs   (make-s32vector K -1))
                   (meta4  (make-u32vector 4 0))
                   (depths (make-u32vector K 0))
                   (pidx   (make-u32vector K 0))
                   (gcnt   (make-u32vector K 0))
                   (job-id (make-u32vector K 0))
                   (done?  (make-vector K #f))
                   (hist   (make-vector K '()))
                   (outv   (make-vector N '()))
                   (mask-box (make-atomic-box #xFF))
                   (w-lim  (fx+ tot-work (fx* 2 N) 4))
                   (t0     (%now-ms)))
              ;; 1. Either reuse ALREADY-PREFILLED live GPU KV/GDN root `[0 .. P)` (`0` re-prefill,
              ;;    Lean Theorem 47), OR reset & prefill shared immutable prefix `[0 .. P)` ONCE!
              ;;    For multi-chunk prefixes (`P > pf-chunk`, no range-submit hook), overlaps
              ;;    chunk `i+1` host staging/tape-patching behind chunk `i` GPU execution via
              ;;    2-slot double-buffered `gpu-prog-set-stage-slot!` (`0 <-> 1`).
              (if use-live?
                (gpu-prog-ensure-batch-capacity! prog K)
                (begin
                  (gpu-prog-reset! prog)
                  (let* ((pf-chunk (fxmin 512 (fxmax 1 P)))
                         (async?   (and (fx> P pf-chunk)
                                        (not (graph-tape-has-range-submit-hook? tenc))
                                        (or (not (gpu-prog-has-ple? prog))
                                            (pair? (gpu-prog-ple-slot-pair prog))))))
                    (gpu-prog-ensure-batch-capacity! prog (fxmax K pf-chunk))
                    (if (not async?)
                      (let pf-lp ((pos 0))
                        (when (fx< pos P)
                          (let* ((c   (fxmin pf-chunk (fx- P pos)))
                                 (sub (if (and (fx= pos 0) (fx= c P))
                                        pvec
                                        (let ((v (make-s32vector c 0)))
                                          (do ((i 0 (fx+ i 1))) ((fx>= i c))
                                            (s32vector-set! v i (s32vector-ref pvec (fx+ pos i))))
                                          v))))
                            (let ((rc (gpu-prog-begin-wave! prog sub c 0 #f)))
                              (unless (fx= rc 0)
                                (error "mimo-coalescer-run-continuous-queue!: prefix begin-wave failed" rc pos c))
                              (let ((tk (graph-tape-submit-range! tenc 0 nops c pos 0 0)))
                                (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                                (gpu-prog-release-tickets! prog)
                                (gpu-prog-end-wave! prog c 0 1 #f meta4)))
                            (pf-lp (fx+ pos c)))))
                      (let ((in-flight -1)
                            (cbuf0 (make-s32vector pf-chunk 0))
                            (cbuf1 (make-s32vector pf-chunk 0)))
                        (unwind-protect
                          (let pf-lp ((pos 0) (slot 0))
                            (when (fx< pos P)
                              (let* ((c    (fxmin pf-chunk (fx- P pos)))
                                     (base (if (fx= slot 0) cbuf0 cbuf1))
                                     (sub  (if (fx= c pf-chunk) base (make-s32vector c 0))))
                                (do ((i 0 (fx+ i 1))) ((fx>= i c))
                                  (s32vector-set! sub i (s32vector-ref pvec (fx+ pos i))))
                                (gpu-prog-set-stage-slot! prog slot)
                                (let ((rc (gpu-prog-begin-wave! prog sub c 0 #f)))
                                  (unless (fx= rc 0)
                                    (error "mimo-coalescer-run-continuous-queue!: async prefix begin-wave failed" rc pos c))
                                  (let ((tk (graph-tape-submit-range! tenc 0 nops c pos 0 0)))
                                    (when (fx< tk 0)
                                      (error "mimo-coalescer-run-continuous-queue!: async prefix submit failed" tk pos c))
                                    (let ((prev-tk in-flight))
                                      (set! in-flight tk)
                                      (when (fx>= prev-tk 0)
                                        (let ((rcw (gpu-prog-wait-ticket! prog prev-tk)))
                                          (unless (fx= rcw 0)
                                            (error "mimo-coalescer-run-continuous-queue!: async prefix wait failed" rcw pos c))))
                                      (gpu-prog-end-wave! prog c 0 1 #f meta4))))
                                (pf-lp (fx+ pos c) (fx- 1 slot)))))
                          (let ((rem-tk in-flight))
                            (set! in-flight -1)
                            (when (fx>= rem-tk 0) (gpu-prog-wait-ticket! prog rem-tk))
                            (gpu-prog-release-tickets! prog)
                            (gpu-prog-set-stage-slot! prog 0))))))))
              (let ((gdn-seed #f)
                    (w0-bcast '()))
                (when gdn-bank
                  (let* ((max-s0   (let lp ((b 0) (m 0))
                                     (if (fx>= b K) m
                                       (lp (fx+ b 1) (fxmax m (s32vector-length (vector-ref rvecs b)))))))
                         (has-cp?  (fx>= (mimo-resolve-copy-pso! prog) 0))
                         (bulk-ok? (and (not pre-seeded)
                                        (nd9-mcone-gdn-bulk-prefill-admissible?
                                          #t (and (gpu-prog-has-ple? prog) #t) #t K N max-s0 S P min-cap))))
                    (cond
                      (bulk-ok?
                       ;; Reverse bulk prefill runs lane `K-1` directly from live GDN state and
                       ;; overwrites `gdn-bank[K-1]`, so only lanes `0 .. K-2` need prefix broadcast!
                       (when (fx> K 1)
                         (%mimo-gdn-bank-broadcast-prefix! prog gdn-bank (fx- K 1)))
                       (set! gdn-seed (mimo-try-gdn-reverse-bulk-suffix-prefill! prog tenc gdn-bank rvecs K N P S min-cap))
                       (unless gdn-seed
                         (if (%mimo-gdn-bank-w0-fuse-admissible? gdn-bank K has-cp?)
                           (set! w0-bcast (%mimo-gdn-bank-make-broadcast-entries gdn-bank K))
                           (%mimo-gdn-bank-broadcast-prefix! prog gdn-bank K))))
                      (pre-seeded
                       (%mimo-gdn-bank-broadcast-prefix! prog gdn-bank K))
                      ((%mimo-gdn-bank-w0-fuse-admissible? gdn-bank K has-cp?)
                       ;; Defer Wave-0 prefix broadcast into Wave-0 compute CB (`2 CB -> 1 CB`,
                       ;; `0` Blit encoder switches under concurrent compute-copy across all `K = 1..8`).
                       (set! w0-bcast (%mimo-gdn-bank-make-broadcast-entries gdn-bank K)))
                      (else
                       (%mimo-gdn-bank-broadcast-prefix! prog gdn-bank K))))
                  (when pooled?
                    (let ((pool (:- gdn-pool-opt banked-gdn-pool)))
                      (banked-gdn-pool-mark-blitted! pool prog K)
                      (unless (banked-gdn-pool-wave-zero-admissible? pool prog K)
                        (error "mimo-coalescer-run-continuous-queue!: pooled GDN wave-0 blit invariant failed" K))))
                  (set! prev-rw (%mimo-gdn-bank-install-rewriter! tenc gdn-bank mask-box))
                  (set! installed? #t))
                (do ((b 0 (fx+ b 1))) ((fx>= b K)) (u32vector-set! job-id b b))
                (let-values (((w0 dw0 tg0 dm0)
                              (let ((sv (or pre-seeded gdn-seed)))
                                (if sv
                                  (mimo-seed-bulk-prefill-lanes! sv K S mgvec eos-ids depths pidx gcnt hist toks done? outv on-lane-event)
                                  (begin (do ((b 0 (fx+ b 1))) ((fx>= b K)) (s32vector-set! toks b (s32vector-ref (vector-ref rvecs b) 0)))
                                         (values 0 0 0 0.0))))))
                  (let loop ((w w0) (dec-w dw0) (tot-gen tg0) (dec-ms dm0) (nan-c 0)
                             (next-job K) (recycled 0) (compacts 0) (act-sum (fx* w0 K)) (blit-ms 0.0)
                             (pend-bcast w0-bcast))
                => mimo-queue-report
                ;; 2a. Recycle any finished lane `b` immediately from pending queue (`depths[b] := 0`)!
                (let-values (((nj r-cnt r-lanes)
                              (let rlp ((b 0) (nj next-job) (rc 0) (rl '()))
                                (if (or (fx>= b K) (fx>= nj N))
                                  (values nj rc (reverse rl))
                                  (if (vector-ref done? b)
                                    (begin
                                      (u32vector-set! job-id b nj)
                                      (u32vector-set! depths b 0)
                                      (u32vector-set! pidx b 0)
                                      (u32vector-set! gcnt b 0)
                                      (vector-set! done? b #f)
                                      (vector-set! hist b '())
                                      (s32vector-set! toks b (s32vector-ref (vector-ref rvecs nj) 0))
                                      (rlp (fx+ b 1) (fx+ nj 1) (fx+ rc 1) (cons b rl)))
                                    (rlp (fx+ b 1) nj rc rl))))))
                  (let* ((pre-gdn (let ((rst (if (and gdn-bank (pair? r-lanes))
                                               (%mimo-gdn-bank-make-reset-entries gdn-bank r-lanes)
                                               '())))
                                    (if (pair? pend-bcast) (append pend-bcast rst) rst)))
                         (n-rec   (fx+ recycled r-cnt))
                         ;; 2b. Compute active count & trailing-compacted batch width `eff-K` (`<= K`)!
                         (alive-n (let lp ((b 0) (c 0))
                                    (if (fx>= b K) c
                                      (lp (fx+ b 1) (if (vector-ref done? b) c (fx+ c 1))))))
                         (eff-K   (let lp ((b (fx- K 1)))
                                    (cond ((fx< b 0) 0)
                                          ((not (vector-ref done? b)) (fx+ b 1))
                                          (else (lp (fx- b 1)))))))
                    (if (or (fx= alive-n 0) (fx= eff-K 0) (fx>= w w-lim))
                      (let* ((tot-ms (flmax 0.001 (fl- (%now-ms) t0)))
                             (eff-ms (if (fl> dec-ms 0.0) dec-ms tot-ms))
                             (atps   (fl/ (fl* (exact->inexact tot-gen) 1000.0) eff-ms))
                             (ptps   (fl/ atps (exact->inexact K)))
                             (mean-a (if (fx> w 0) (fl/ (exact->inexact act-sum) (exact->inexact w)) 0.0))
                             (sat    (fl/ mean-a (exact->inexact K)))
                             (gs     (entropy-governor-stats gov)))
                        (do ((b 0 (fx+ b 1))) ((fx>= b K))
                          (unless (vector-ref done? b)
                            (let ((jid (u32vector-ref job-id b)))
                              (vector-set! outv jid (reverse (vector-ref hist b)))
                              (when (procedure? on-lane-event) (on-lane-event jid -1 #t)))))
                        (make-mimo-queue-report
                          N K P S min-cap w dec-w tot-gen n-rec compacts mean-a sat blit-ms
                          tot-ms eff-ms atps ptps
                          (:- (cdr (assq 'bpat-gb gs)) :flonum)
                          (:- (cdr (assq 'bpat-reduction-x gs)) :flonum)
                          0 nan-c outv))
                      (begin
                        (when (mimo-dark-slot-scheduler? sched-opt)
                          (let ((s-eff (fxmin 8 alive-n)))
                            (mimo-scheduler-admit-wave! sched-opt 'dense-projection 1 0 0 (fxmax 0 (fx- s-eff 1)) 0 0 0)))
                        (let* ((amask   (let lp ((b 0) (m 0))
                                          (if (fx>= b eff-K) m
                                            (lp (fx+ b 1)
                                                (if (vector-ref done? b)
                                                  m
                                                  (bitwise-ior m (arithmetic-shift 1 b)))))))
                               (gdn-m   (mimo-normalize-gdn-mask amask eff-K))
                               (_mask   (when installed?
                                          (let ((prev-m (atomic-box-swap! mask-box gdn-m (memory-order acquire-release))))
                                            (when (and (not (fx= prev-m gdn-m)) (vector? prev-rw))
                                              (graph-tape-set-op-rewriter! tenc
                                                (%mimo-gdn-bank-make-rw-tag (vector-ref prev-rw 1) (vector-ref prev-rw 2) (vector-ref prev-rw 3) gdn-m)
                                                (vector-ref prev-rw 4))))))
                               (n-cmp   (if (fx< eff-K K) (fx+ compacts 1) compacts))
                               (min-rem (let lp ((b 0) (mr 1073741823))
                                          (if (fx>= b eff-K) mr
                                            (lp (fx+ b 1)
                                                (if (vector-ref done? b) mr
                                                  (fxmin mr (fx- (s32vector-length (vector-ref rvecs (u32vector-ref job-id b))) (u32vector-ref pidx b))))))))
                               (lm-flag (if (mcone-wave-requires-lmhead? alive-n min-rem) 1 0))
                               (wt0     (%now-ms))
                               (plan-u8 (stage-continuous-batch-plan! emmu eff-K P S min-cap depths active-mask: amask))
                               (rc0     (gpu-prog-begin-wave! prog toks eff-K 0 plan-u8))
                               ;; Single-CB zero-bubble fusion (`2 -> 1` CB): prepend recycled-lane GDN
                               ;; reset blits directly ahead of the compute wave (fail-closed under hooks).
                               (ok-sub? (and (fx= rc0 0)
                                             (if (pair? pre-gdn)
                                               (mimo-submit-fused-compute-and-blits!
                                                 prog tenc 0 nops eff-K P lm-flag pre-gdn '() '() '())
                                               (let* ((tk (graph-tape-submit-range! tenc 0 nops eff-K P lm-flag 0))
                                                      (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                                                 (gpu-prog-release-tickets! prog)
                                                 (fx= r1 0)))))
                               ;; `advance-pos = 0`: shared prefix `P` stays immutable; `depths[b]` tracks lanes!
                               (rc2     (if ok-sub? (gpu-prog-end-wave! prog eff-K lm-flag 0 outs meta4) -1))
                               (wms     (flmax 0.01 (fl- (%now-ms) wt0)))
                               (nf      (if (fx= rc2 0) (u32vector-ref meta4 0) 1)))
                          (if (or (not (fx= rc2 0)) (fx> nf 0))
                            (loop w-lim dec-w tot-gen dec-ms (fx+ nan-c (fxmax 1 nf))
                                  nj n-rec n-cmp act-sum blit-ms '())
                            (let ((w-gen 0))
                              (do ((b 0 (fx+ b 1))) ((fx>= b eff-K))
                                (unless (vector-ref done? b)
                                  (let* ((jid  (u32vector-ref job-id b))
                                         (sv   (vector-ref rvecs jid))
                                         (slen (s32vector-length sv))
                                         (mg-b (u32vector-ref mgvec jid))
                                         (pi   (u32vector-ref pidx b))
                                         (dp   (u32vector-ref depths b))
                                         (ndp  (fxmin (fx- S 1) (fx+ dp 1))))
                                    (if (fx< (fx+ pi 1) slen)
                                      ;; Still prefilling request `jid`'s private prompt in lane `b`
                                      (begin
                                        (u32vector-set! pidx b (fx+ pi 1))
                                        (u32vector-set! depths b ndp)
                                        (s32vector-set! toks b (s32vector-ref sv (fx+ pi 1))))
                                      ;; Emitting live decode token for request `jid` (`0-ULP`!)
                                      (let ((nt (s32vector-ref outs b)))
                                        (u32vector-set! pidx b slen)
                                        (if (and (pair? eos-ids) (memv nt eos-ids))
                                          (begin
                                            (vector-set! outv jid (reverse (vector-ref hist b)))
                                            (vector-set! done? b #t)
                                            (when (procedure? on-lane-event) (on-lane-event jid -1 #t)))
                                          (let ((ng (fx+ (u32vector-ref gcnt b) 1)))
                                            (vector-set! hist b (cons nt (vector-ref hist b)))
                                            (u32vector-set! gcnt b ng)
                                            (set! w-gen (fx+ w-gen 1))
                                            (when (procedure? on-lane-event) (on-lane-event jid nt #f))
                                            (if (or (fx>= ng mg-b) (fx>= (fx+ dp 1) S))
                                              (begin
                                                (vector-set! outv jid (reverse (vector-ref hist b)))
                                                (vector-set! done? b #t)
                                                (when (procedure? on-lane-event) (on-lane-event jid -1 #t)))
                                              (begin
                                                (u32vector-set! depths b ndp)
                                                (s32vector-set! toks b nt))))))))))
                              ;; Observe honest `BPAT` (`wms` includes fused recycle blit time!)
                              (when (fx> w-gen 0)
                                (entropy-governor-observe-wave!
                                  gov eff-K w-gen wms 0.0
                                  (if (gpu-program-has-moe? prog) -1.0 (entropy-tree-governor-b1-bytes gov))
                                  0.0))
                              (when (procedure? on-wave-complete)
                                (on-wave-complete w eff-K w-gen))
                              (loop (fx+ w 1)
                                    (if (fx> w-gen 0) (fx+ dec-w 1) dec-w)
                                    (fx+ tot-gen w-gen)
                                    (if (fx> w-gen 0) (fl+ dec-ms wms) dec-ms)
                                    nan-c nj n-rec n-cmp (fx+ act-sum alive-n) blit-ms '()))))))))))))
            (when installed? (%mimo-gdn-bank-restore-rewriter! tenc prev-rw))
            (if pooled?
              (banked-gdn-pool-mark-dirty! (:- gdn-pool-opt banked-gdn-pool))
              (%mimo-gdn-bank-free! prog gdn-bank))))))))

;; Execute a single cohort of `K` distinct user prompts concurrently over ONE
;; shared prefix `prefix-toks` (`P >= 0`) via `mimo-coalescer-run-continuous-queue!`
;; (Single Source of Truth with automatic trailing idle-lane compaction!).
(def (mimo-coalescer-run-heterogeneous-sessions!
       prog tenc prefix-toks stream-prompts
       (max-gen : :fixnum := 64) eos-ids: (eos-ids '()) sched-opt: (sched-opt #f)
       gov-opt: (gov-opt #f) b1-bytes: (b1-bytes : :flonum := 4200000000.0)) => mimo-coalesced-report
  (let* ((K  (if (vector? stream-prompts) (vector-length stream-prompts) (length stream-prompts)))
         (qr (mimo-coalescer-run-continuous-queue! prog tenc prefix-toks stream-prompts max-gen
               max-lanes: K eos-ids: eos-ids sched-opt: sched-opt gov-opt: gov-opt b1-bytes: b1-bytes)))
    (using (r qr :- mimo-queue-report)
      (make-mimo-coalesced-report
        r.physical-lanes r.prefix-len r.lane-stride r.min-kv-cap
        r.waves-total r.decode-waves r.total-gen-tokens r.elapsed-ms r.decode-ms
        r.aggregate-tps r.per-stream-tps r.bpat-gb r.bpat-reduction-x
        r.extra-weight-bytes r.nan-count r.request-tokens))))

(.def (MimoWaveCoalescer. self [AlgorithmEngineBase.])
  feature-name:           'rfc-0005-heterogeneous-mimo-continuous-batch-coalescer
  implementation-name:    'zero-extra-dram-is-tree-2-continuous-queue-mimo-coalescer
  zero-ulp-exact?:        #t
  max-streams:            +mimo-coalescer-max-streams+
  max-streams-non-rec:    +mimo-coalescer-max-streams-non-recurrent+
  max-gdn-bank-bytes:     +mimo-gdn-max-bank-bytes+
  discover-min-kv-cap:    mimo-discover-min-kv-cap
  gdn-bank-bytes:         mimo-gdn-bank-bytes
  admissible?:               mimo-coalesce-plan-admissible?
  live-root-reuse-admissible?: mimo-live-root-reuse-admissible?
  release-gdn-pool!:           mimo-release-gdn-pool!
  prewarm-tapes!:              mimo-coalescer-prewarm-tapes!
  run-queue!:                  mimo-coalescer-run-continuous-queue!
  run-sessions!:          mimo-coalescer-run-heterogeneous-sessions!)
