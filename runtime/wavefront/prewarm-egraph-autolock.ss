;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live-Silicon Prewarm In-Process E-Graph Top-3 PSO Auto-Locker
;;; (`runtime/wavefront/prewarm-egraph-autolock.ss`):
;;;   Runs in-process Ordered-Spine `0-ULP` POO E-Graph saturation
;;;   (`kernel/tile-schedule/ordered-egraph-cps-mimo.ss`) while real mmap model
;;;   weights remain cold-resident (zero weight eviction), generates up to Top-3
;;;   hardware-envelope-admitted Persistent Megakernel VM candidates derived from
;;;   `(active-accelerator-profile)`, hot-evaluates them against the live `B = 1`
;;;   production baseline within a bounded wall-clock budget (`<= 3000 ms`),
;;;   verifies literal `0-ULP` bit-for-bit parity across every activation float,
;;;   and auto-locks the strictly fastest `0-ULP` winner (failing closed to
;;;   baseline if no candidate beats `base-us` or if any float drifts by 1-ULP).
;;;
;;; Formal Verification Alignment:
;;;   - Lean 4 (`tao3k/lean-poo`): `dev/proofs/lean/persistent-cps-mimo/PrewarmEgraphAutoLockSafety.lean`
;;;   - Quint: `dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt`
;;;     + `prewarm_egraph_autolock_adversarial.qnt` (`[NEG 27..30]`)
;;;
;;; Strictly ZERO C/FFI, ZERO `make-mutex`, ZERO hardcoded hardware counts, ZERO env vars.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal?)
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 KernelHardwareEnvelope.
                 make-ordered-tile-egraph
                 egraph-add-expr!
                 egraph-propose-rewrite!
                 egraph-saturate-ordered-zero-ulp!
                 egraph-extract-best
                 compile-egraph-to-cps-megakernel)
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-encoder.ss"
        "persistent-megakernel-matcher.ss"
        "persistent-megakernel-rewriter.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +prewarm-autolock-default-budget-ms+
  +prewarm-autolock-max-candidates+
  +prewarm-autolock-max-regs-per-thread+
  +prewarm-autolock-kernel-regs+
  +prewarm-autolock-kernel-sram-bytes+
  persistent-megakernel-egraph-plan
  persistent-megakernel-canonicalize-candidates
  persistent-megakernel-winner-better?
  persistent-megakernel-compute-speedup
  persistent-megakernel-autotune!)

(def +prewarm-autolock-default-budget-ms+   3000.0)
(def +prewarm-autolock-max-candidates+      3)
(def +prewarm-autolock-max-regs-per-thread+ 56)
(def +prewarm-autolock-kernel-regs+         44)
;; 2048 floats (`tg_xn`) + 16 floats (`tg_sh`) + 1 uint (`tg_tile`) = 8,260 B
(def +prewarm-autolock-kernel-sram-bytes+   8260)

(def +op-rmsnorm+ 1)

(def (%now-us) => :flonum
  (fl* (exact->inexact (host-clock-now-s)) 1000000.0))

(def (%canonical-pvm-tile-ir)
  '(epilogue-swiglu
     (tile-mma-ordered ffn-gate row-major
       (prologue-rmsnorm (tile-load x-act row-major 24 4096) 28 6144)
       (tile-load w-gate row-major 24 8192)
       44 12288)
     (tile-mma-ordered ffn-up row-major
       (prologue-rmsnorm (tile-load x-act row-major 24 4096) 28 6144)
       (tile-load w-up row-major 24 8192)
       44 12288)
     46 14336))

(def (%ast-has-fused-rmsnorm-mma? ast) => :boolean
  (cond
    ((eq? ast 'fused-rmsnorm-mma-ordered) #t)
    ((pair? ast) (or (%ast-has-fused-rmsnorm-mma? (car ast))
                     (%ast-has-fused-rmsnorm-mma? (cdr ast))))
    (else #f)))

;; Query active hardware envelope dynamically from `(active-accelerator-profile)` +
;; `KernelHardwareEnvelope.` (ZERO hardcoded GPU core counts or SRAM ceilings).
(def (%active-hw-envelope)
  (let* ((prof      (active-accelerator-profile))
         (cu-raw    (:- (.@ prof compute-units) :fixnum))
         (cu        (if (fx> cu-raw 0) cu-raw 1))
         (max-sram  (:- (.@ KernelHardwareEnvelope. max-stage-sram-bytes) :fixnum))
         (max-regs  (:- (.@ KernelHardwareEnvelope. max-metal-regs-per-thread) :fixnum))
         (max-k-cap 5)
         (max-tgs   (fx* cu max-k-cap)))
    (values cu max-tgs max-regs max-sram)))

;; Single-source hardware-envelope admissibility check (`PrewarmEgraphAutoLockSafety.lean`):
;; enforces `0 < k`, `k * cu <= max-tgs`, `kernel-regs <= max-regs`, and `0 < sram <= max-sram`.
(def (%hw-envelope-admits-k? (k : :fixnum) (sram-b : :fixnum)
                             (cu : :fixnum) (max-tgs : :fixnum)
                             (max-regs : :fixnum) (max-sram : :fixnum)) => :boolean
  (and (fx> k 0)
       (fx> cu 0)
       (fx<= (fx* k cu) max-tgs)
       (fx<= +prewarm-autolock-kernel-regs+ max-regs)
       (fx> sram-b 0)
       (fx<= sram-b max-sram)))

;; Run in-process Ordered-Spine `0-ULP` E-Graph saturation and extract up to Top-3
;; hardware-admitted `k-res` candidates (`Lean 4 PrewarmEgraphAutoLockSafety.lean`).
(def (persistent-megakernel-egraph-plan
       (candidate-k-list : :list := '(2 3 4))
       (max-candidates   : :fixnum := +prewarm-autolock-max-candidates+))
  (let-values (((cu max-tgs max-regs max-sram) (%active-hw-envelope)))
    (let* ((eg         (make-ordered-tile-egraph))
           (root-id    (egraph-add-expr! eg (%canonical-pvm-tile-ir)))
           (proposals  '(soa-coalesced-load
                         fuse-rmsnorm-into-ordered-mma
                         fp-reassociate-reduction
                         unguarded-fma-contraction))
           (prop-res   (map (lambda (r) (egraph-propose-rewrite! eg r)) proposals))
           (admitted   (map (lambda (p) (.@ p rule))
                            (filter (lambda (p) (.@ p admitted?)) prop-res)))
           (rejected   (map (lambda (p) (.@ p rule))
                            (filter (lambda (p) (not (.@ p admitted?))) prop-res)))
           (merges     (egraph-saturate-ordered-zero-ulp! eg))
           (best-node  (egraph-extract-best eg root-id))
           (best-ast   (.@ best-node ast))
           (fused?     (%ast-has-fused-rmsnorm-mma? best-ast))
           (cps-plan   (compile-egraph-to-cps-megakernel
                         eg root-id
                         cu +persistent-vm-default-k-res+
                         (fx* cu +persistent-vm-default-k-res+)
                         #f #t 1 1 1500 max-sram))
           (admit-k?   (lambda (k)
                         (and (fixnum? k)
                              (%hw-envelope-admits-k?
                                k +prewarm-autolock-kernel-sram-bytes+
                                cu max-tgs max-regs max-sram))))
           (raw-cands  (if (and fused? (.@ cps-plan admitted?))
                         (filter admit-k? candidate-k-list)
                         '()))
           (top-cands  (let lp ((xs raw-cands) (n 0) (acc '()))
                         (if (or (null? xs) (fx>= n max-candidates))
                           (reverse acc)
                           (let ((k (car xs)))
                             (if (member k acc)
                               (lp (cdr xs) n acc)
                               (lp (cdr xs) (fx+ n 1) (cons k acc))))))))
      `((compute-units      . ,cu)
        (max-resident-tgs   . ,max-tgs)
        (max-regs           . ,max-regs)
        (max-sram-bytes     . ,max-sram)
        (egraph-merges      . ,merges)
        (egraph-admitted    . ,admitted)
        (egraph-rejected    . ,rejected)
        (egraph-cost        . ,(.@ best-node cost))
        (egraph-fused-plan? . ,fused?)
        (cps-plan-admitted? . ,(.@ cps-plan admitted?))
        (candidate-k-list   . ,top-cands)))))

;; Auto-detect primary dense activation buffer `(buf-id . elem-count)` from `prog` ops
;; (first RMSNORM op's `b0` input & hidden dim `d0`) when caller does not specify one.
(def (%detect-primary-probe-buf (prog : gpu-program) (op-start : :fixnum) (op-end : :fixnum))
  (let ((meta (make-u32vector +gpu-op-meta-u32s+ 0)))
    (let lp ((i op-start))
      (if (fx>= i op-end)
        #f
        (begin
          (gpu-prog-read-op prog i meta)
          (let ((kind (u32vector-ref meta 0))
                (b0   (u32vector-ref meta 1))
                (d0   (u32vector-ref meta 25)))
            (if (and (fx= kind +op-rmsnorm+)
                     (fx>= b0 0) (fx< b0 #x0FFFFFFF)
                     (fx> d0 0) (fx<= d0 1048576))
              (cons b0 d0)
              (lp (fx+ i 1)))))))))

(def (%make-probe-input (len : :fixnum)) => :f32vector
  (let ((v (make-f32vector len 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i len) v)
      (f32vector-set! v i (fl+ (fl* 0.23 (sin (fl* (exact->inexact i) 0.031)))
                               (fl* 0.17 (cos (fl* (exact->inexact i) 0.073))))))))

(def (%f32vec-bit-equal? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (f32-bit-equal? a b n))

(def (%insert-fl (x : :flonum) (xs : :list)) => :list
  (cond
    ((null? xs) (list x))
    ((fl<= x (:- (car xs) :flonum)) (cons x xs))
    (else (cons (car xs) (%insert-fl x (cdr xs))))))

(def (%median-flonum (xs : :list)) => :flonum
  (if (null? xs)
    0.0
    (let* ((sorted (let lp ((rem xs) (acc '()))
                     (if (null? rem) acc (lp (cdr rem) (%insert-fl (:- (car rem) :flonum) acc)))))
           (n      (length sorted)))
      (:- (list-ref sorted (fxarithmetic-shift-right n 1)) :flonum))))

(def (%run-timed-range! (prog : gpu-program) (tenc : graph-tape-encoder)
                        (op-start : :fixnum) (op-end : :fixnum)
                        (probe-buf : :fixnum) (probe-in : :f32vector)
                        (probe-len : :fixnum)
                        (warmup : :fixnum) (iters : :fixnum))
  ;; 1. Warmup + capture exact `0-ULP` output vector from a clean `probe-in` input.
  (gpu-prog-write-f32! prog probe-buf 0 probe-in probe-len)
  (let ((tk0 (graph-tape-submit-range! tenc op-start op-end 1 0 0 0)))
    (when (fx< tk0 0)
      (error "persistent-megakernel-live-autotune!: submit failed during probe" tk0))
    (let ((wrc (gpu-prog-wait-ticket! prog tk0)))
      (gpu-prog-release-tickets! prog)
      (when (not (fx= wrc 0))
        (error "persistent-megakernel-live-autotune!: wait failed during probe" wrc))))
  (let ((out-vec (make-f32vector probe-len 0.0))
        (ndisp   (let-values (((_t nd _sr) (graph-tape-compile-or-patch-range! tenc op-start op-end 1 0 #f 0))) nd)))
    (gpu-prog-read-f32! prog probe-buf 0 out-vec probe-len)
    ;; Extra warmup waves (fail closed on submit/wait error)
    (do ((w 1 (fx+ w 1))) ((fx>= w warmup))
      (gpu-prog-write-f32! prog probe-buf 0 probe-in probe-len)
      (let ((tk (graph-tape-submit-range! tenc op-start op-end 1 0 0 0)))
        (when (fx< tk 0)
          (error "persistent-megakernel-live-autotune!: submit failed during warmup" tk w))
        (let ((wrc (gpu-prog-wait-ticket! prog tk)))
          (gpu-prog-release-tickets! prog)
          (when (not (fx= wrc 0))
            (error "persistent-megakernel-live-autotune!: wait failed during warmup" wrc w)))))
    ;; Timed steady-state median microseconds (pure GPU wave submit+wait, fail closed on error)
    (let lp ((k 0) (samples '()))
      (if (fx>= k iters)
        (values out-vec (%median-flonum samples) ndisp)
        (begin
          (gpu-prog-write-f32! prog probe-buf 0 probe-in probe-len)
          (let* ((t0 (flmax 0.0 (%now-us)))
                 (tk (graph-tape-submit-range! tenc op-start op-end 1 0 0 0)))
            (when (fx< tk 0)
              (error "persistent-megakernel-live-autotune!: submit failed during timing" tk k))
            (let* ((wrc (gpu-prog-wait-ticket! prog tk))
                   (dt  (flmax 1.0 (fl- (%now-us) t0))))
              (gpu-prog-release-tickets! prog)
              (when (not (fx= wrc 0))
                (error "persistent-megakernel-live-autotune!: wait failed during timing" wrc k))
              (lp (fx+ k 1) (cons dt samples)))))))))

;; Canonical 3-tuple `(profile tg-threads k-res)` admission and deduplication
;; (`WireLeaseClosEpochAndCandidateLatticeSafety.lean`):
;; accepts only canonical 3-tuples with `profile in {'direct-proj, 'full-pvm}`,
;; `tg > 0`, and `k > 0`; fails closed by dropping legacy 2-pairs or malformed specs.
(def (%canonical-prewarm-profile? p) => :boolean
  (or (eq? p 'direct-proj) (eq? p 'full-pvm)))

(def (persistent-megakernel-canonicalize-candidates
       (specs : :list)
       (max-cands : :fixnum)
       (sram-bytes : :fixnum)) => :list
  (let-values (((cu max-tgs max-regs max-sram) (%active-hw-envelope)))
    (let lp ((xs specs) (n 0) (acc '()))
      (if (or (null? xs) (fx>= n max-cands))
        (reverse acc)
        (let ((s (car xs)))
          (if (and (pair? s)
                   (pair? (cdr s))
                   (pair? (cddr s))
                   (null? (cdddr s))
                   (%canonical-prewarm-profile? (car s))
                   (fixnum? (cadr s))
                   (fixnum? (caddr s))
                   (fx> (:- (cadr s) :fixnum) 0)
                   (fx> (:- (caddr s) :fixnum) 0))
            (let* ((prof (car s))
                   (tg0  (:- (cadr s) :fixnum))
                   (k0   (:- (caddr s) :fixnum))
                   (tg   (if (eq? prof 'direct-proj) 256 (if (fx= tg0 128) 128 256)))
                   (sb   (if (eq? prof 'direct-proj) 4096 sram-bytes))
                   (ek   (if (eq? prof 'direct-proj)
                           (fxmax 1 k0)
                           (persistent-megakernel-effective-k-res k0 tg sb)))
                   (hw?  (%hw-envelope-admits-k? ek sb cu max-tgs max-regs max-sram))
                   (key  (list prof tg ek)))
              (if (or (not hw?) (member key acc))
                (lp (cdr xs) n acc)
                (lp (cdr xs) (fx+ n 1) (cons key acc))))
            (lp (cdr xs) n acc)))))))

(def (%rewriter-is-pvm? rw) => :boolean
  (and (pair? rw) (pair? (car rw)) (eq? (caar rw) 'persistent-megakernel-bank)))

(def (%has-direct-proj-subgraphs? (prog : gpu-program) (op-start : :fixnum) (op-end : :fixnum)) => :boolean
  (let* ((nops  (fxmax 0 (fx- op-end op-start)))
         (cache (make-vector (fxmax 1 nops) #f))
         (rd    (lambda (idx)
                  (let* ((off (fx- idx op-start))
                         (cur (vector-ref cache off)))
                    (if cur cur
                      (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
                        (gpu-prog-read-op prog idx v)
                        (vector-set! cache off v)
                        v))))))
    (let lp ((i op-start))
      (if (fx>= i op-end)
        #f
        (let ((op (rd i)))
          (if (and (fx= (u32vector-ref op 0) +pvm-op-linear+)
                   (or (pvm-match-direct-cat2-at rd i op-end)
                       (pvm-match-direct-qkv-at rd i op-end)))
            #t
            (lp (fx+ i 1))))))))

;; Live-silicon prewarm E-Graph Top-3 PSO auto-tuner on real cold-resident weights.
;; Searches the 3D `(profile, tg-threads, k-res)` lattice
;; (`DirectGridProjectionAndMultiProfilePvmSafety.lean` Theorems 10-13) across
;; `'direct-proj` (`4,096 B` SRAM direct-grid `Cat2`+`QKV` + wide `Tri-Proj QKV`)
;; and `'full-pvm` (`128t` + `256t`) when `Q4_0_GPU` is enabled.
;; Guarantees:
;;   - Zero weight reload/eviction.
;;   - `dynamic-wind` restores `pos`, recurrent/GDN flags, profile, occupancy, and `probe-buf`.
;;   - Strict `0-ULP` bit-for-bit verification against baseline on every candidate.
;;   - Strict speedup gate (`winner-us < base-us`); fails closed to baseline otherwise.
;;   - Wall-clock budget cutoff (`budget-ms`, default 3000 ms).
(def (persistent-megakernel-autotune!
       (prog : gpu-program)
       (tenc : graph-tape-encoder)
       (bank : persistent-megakernel-bank)
       op-start:          (op-start 0)
       op-end:            (op-end -1)
       probe-buf:         (probe-buf -1)
       probe-len:         (probe-len 0)
       candidate-k-list:  (candidate-k-list #f)
       candidate-configs: (candidate-configs #f)
       budget-ms:         (budget-ms +prewarm-autolock-default-budget-ms+)
       warmup:            (warmup 2)
       iters:             (iters 7)
       lock-winner?:      (lock-winner? #t))
  (let* ((t-start-us (flmax 0.0 (%now-us)))
         (nops       (gpu-prog-op-count prog))
         (eff-end    (if (fx< op-end 0) nops (fxmin op-end nops)))
         (q4gpu?     (persistent-megakernel-bank-q4gpu-enabled? bank))
         (cur-tg     (if q4gpu? (persistent-megakernel-bank-q4gpu-tg-threads bank) 128))
         (sram-b     (if q4gpu? 12356 +prewarm-autolock-kernel-sram-bytes+))
         (has-dproj? (and q4gpu? (%has-direct-proj-subgraphs? prog op-start eff-end)))
         (raw-specs  (cond
                       ((pair? candidate-configs) candidate-configs)
                       ((pair? candidate-k-list)
                        (map (lambda (k) (list 'full-pvm cur-tg (:- k :fixnum))) candidate-k-list))
                       (has-dproj? '((direct-proj 256 4) (full-pvm 128 3) (full-pvm 256 2)))
                       (q4gpu?     '((full-pvm 128 3) (full-pvm 128 2) (full-pvm 256 2)))
                       (else       '((full-pvm 128 2) (full-pvm 128 3) (full-pvm 128 4)))))
         (eff-specs  (persistent-megakernel-canonicalize-candidates
                       raw-specs +prewarm-autolock-max-candidates+ sram-b))
         (eg-plan    (persistent-megakernel-egraph-plan
                       (map caddr eff-specs) +prewarm-autolock-max-candidates+))
         (eg-ok?     (and (cdr (assq 'egraph-fused-plan? eg-plan))
                          (cdr (assq 'cps-plan-admitted? eg-plan))))
         (admitted-k (cdr (assq 'candidate-k-list eg-plan)))
         (cands      (if eg-ok?
                       (filter (lambda (sp) (and (memv (caddr sp) admitted-k) #t)) eff-specs)
                       '()))
         (detected   (if (and (fx>= probe-buf 0) (fx> probe-len 0))
                       (cons probe-buf probe-len)
                       (%detect-primary-probe-buf prog op-start eff-end))))
    (if (or (fx<= eff-end op-start) (null? cands) (not detected))
      (append
        `((locked?           . #f)
          (reason            . ,(cond ((fx<= eff-end op-start) 'empty-op-range)
                                      ((null? cands)           'no-egraph-admitted-candidates)
                                      (else                    'no-probe-buffer-detected)))
          (winner-profile    . #f)
          (winner-tg-threads . #f)
          (winner-k-res      . #f)
          (base-us           . 0.0)
          (winner-us         . 0.0)
          (speedup           . 1.0)
          (dispatches-base   . 0)
          (dispatches-pvm    . 0)
          (tested-count      . 0)
          (zero-ulp-count    . 0)
          (wall-ms           . ,(fl/ (flmax 1.0 (fl- (%now-us) t-start-us)) 1000.0))
          (candidates        . ()))
        eg-plan)
      (let* ((pbuf      (:- (car detected) :fixnum))
             (plen      (:- (cdr detected) :fixnum))
             (saved-buf (make-f32vector plen 0.0))
             (probe-in  (%make-probe-input plen))
             (old-pos   (gpu-prog-pos prog))
             (old-save  (gpu-program-wave-save-recur-in? prog))
             (old-ro    (gpu-program-wave-gdn-readonly? prog))
             (old-rw    (graph-tape-encoder-op-rewriter tenc))
             (base-rw   (if (%rewriter-is-pvm? old-rw) #f old-rw))
             (old-prof  (persistent-megakernel-bank-profile bank))
             (old-k     (persistent-megakernel-bank-k-res bank))
             (old-tg    (persistent-megakernel-bank-q4gpu-tg-threads bank))
             (has-rec?  (and (gpu-prog-has-recurrent? prog) #t))
             (winner-pr #f)
             (winner-tg #f)
             (winner-k  #f)
             (winner-us 1e18)
             (winner-nd 0)
             (base-us   0.0)
             (base-nd   0)
             (tested    0)
             (zulp-ok   0)
             (evals     '()))
        (gpu-prog-read-f32! prog pbuf 0 saved-buf plen)
        (when has-rec?
          (gpu-prog-recur-snapshot! prog))
        (dynamic-wind
          void
          (lambda ()
            (gpu-prog-set-pos! prog 0)
            (set! (gpu-program-wave-save-recur-in? prog) #f)
            (set! (gpu-program-wave-gdn-readonly? prog) 0)
            ;; 1. Baseline `B = 1` execution (retaining any non-PVM baseline such as `q4gpu-arena`)
            (when has-rec? (gpu-prog-recur-restore! prog))
            (persistent-megakernel-bank-restore-rewriter! tenc base-rw)
            (let-values (((base-out b-us b-nd)
                          (%run-timed-range! prog tenc op-start eff-end
                                             pbuf probe-in plen warmup iters)))
              (set! base-us b-us)
              (set! base-nd b-nd)
              ;; 2. Evaluate Top-3 E-Graph `(profile tg-threads k-res)` candidates within `budget-ms`
              (let lp ((ps cands))
                (when (and (pair? ps)
                           (fx< tested +prewarm-autolock-max-candidates+)
                           (fl< (fl/ (fl- (%now-us) t-start-us) 1000.0) budget-ms))
                  (let* ((spec (car ps))
                         (prof (car spec))
                         (tg   (:- (cadr spec) :fixnum))
                         (k    (:- (caddr spec) :fixnum)))
                    (when has-rec? (gpu-prog-recur-restore! prog))
                    (persistent-megakernel-bank-restore-rewriter! tenc base-rw)
                    (persistent-megakernel-bank-set-profile! bank prof)
                    (when q4gpu?
                      (persistent-megakernel-bank-set-q4gpu-tg-threads! bank tg))
                    (persistent-megakernel-bank-set-k-res! bank k)
                    (persistent-megakernel-bank-reset-stats! bank)
                    (persistent-megakernel-bank-install-rewriter! tenc bank)
                    (let-values (((cand-out c-us c-nd)
                                  (%run-timed-range! prog tenc op-start eff-end
                                                     pbuf probe-in plen warmup iters)))
                      (let* ((zulp?      (%f32vec-bit-equal? base-out cand-out plen))
                             (collapsed? (fx< c-nd b-nd))
                             (faster?    (and zulp? collapsed? (fl> c-us 0.0) (fl< c-us b-us)))
                             (sp         (if (fl> c-us 0.0) (fl/ b-us c-us) 0.0)))
                        (set! tested (fx+ tested 1))
                        (when zulp? (set! zulp-ok (fx+ zulp-ok 1)))
                        (set! evals
                          (cons `((profile . ,prof) (tg-threads . ,tg) (k-res . ,k)
                                  (zero-ulp? . ,zulp?) (collapsed? . ,collapsed?)
                                  (dispatches . ,c-nd) (cand-us . ,c-us)
                                  (speedup . ,sp) (admitted? . ,faster?))
                                evals))
                        (when (persistent-megakernel-winner-better? faster? c-us winner-us)
                          (set! winner-pr prof)
                          (set! winner-tg tg)
                          (set! winner-k k)
                          (set! winner-us c-us)
                          (set! winner-nd c-nd))))
                    (lp (cdr ps)))))))
          ;; Unconditional state restoration (`DirectGridProjectionAndMultiProfilePvmSafety.lean` Thm 13)
          (lambda ()
            (when has-rec? (gpu-prog-recur-restore! prog))
            (gpu-prog-write-f32! prog pbuf 0 saved-buf plen)
            (gpu-prog-set-pos! prog old-pos)
            (set! (gpu-program-wave-save-recur-in? prog) old-save)
            (set! (gpu-program-wave-gdn-readonly? prog) old-ro)
            (persistent-megakernel-bank-restore-rewriter! tenc old-rw)
            (persistent-megakernel-bank-set-profile! bank old-prof)
            (persistent-megakernel-bank-set-q4gpu-tg-threads! bank old-tg)
            (persistent-megakernel-bank-set-k-res! bank old-k)))
        ;; 3. Commit winner lock OR fail-closed to baseline
        (let* ((locked? (and winner-k lock-winner? #t))
               (wall-ms (fl/ (flmax 1.0 (fl- (%now-us) t-start-us)) 1000.0))
               (sp-win  (persistent-megakernel-compute-speedup winner-k base-us winner-us)))
          (when locked?
            (persistent-megakernel-bank-restore-rewriter! tenc base-rw)
            (when (symbol? winner-pr)
              (persistent-megakernel-bank-set-profile! bank winner-pr))
            (when (and q4gpu? (fixnum? winner-tg))
              (persistent-megakernel-bank-set-q4gpu-tg-threads! bank (:- winner-tg :fixnum)))
            (persistent-megakernel-bank-set-k-res! bank (:- winner-k :fixnum))
            (persistent-megakernel-bank-reset-stats! bank)
            (persistent-megakernel-bank-install-rewriter! tenc bank))
          (append
            `((locked?           . ,locked?)
              (reason            . ,(if winner-k (if locked? 'locked-fastest-zero-ulp 'evaluated-only)
                                      'baseline-retained-fail-closed))
              (winner-profile    . ,winner-pr)
              (winner-tg-threads . ,winner-tg)
              (winner-k-res      . ,winner-k)
              (base-us           . ,base-us)
              (winner-us         . ,(if winner-k winner-us base-us))
              (speedup           . ,sp-win)
              (dispatches-base   . ,base-nd)
              (dispatches-pvm    . ,(if winner-k winner-nd base-nd))
              (tested-count      . ,tested)
              (zero-ulp-count    . ,zulp-ok)
              (wall-ms           . ,wall-ms)
              (candidates        . ,(reverse evals)))
            eg-plan))))))

;; Pure winner-comparison and speedup helpers (SSOT for live & offline verification).
(def (persistent-megakernel-winner-better? faster? (c-us : :flonum) (winner-us : :flonum)) => :boolean
  (and faster? (fl< c-us winner-us)))

(def (persistent-megakernel-compute-speedup winner-k (base-us : :flonum) (winner-us : :flonum)) => :flonum
  (if (and winner-k (fl> winner-us 0.0)) (fl/ base-us winner-us) 1.0))
