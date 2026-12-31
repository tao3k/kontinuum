;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Plane-2 OOPP Governance Parameters, Formal Schedule Synthesis,
;;; UMA Staging, & Tail-Chunk Decomposition (`runtime/wavefront/oopp-wave-planner-core.ss`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .o .+ .call)
        (only-in :tao3k/kontinuum/runtime/oopp-prefill/conv-pyramid-gate-compact
                 ConvergenceNoveltyPyramidPolicy.
                 SharedGateWarmupCompactPolicy.
                 plan-conv-novelty-pyramid-schedule)
        (only-in :tao3k/kontinuum/runtime/oopp-prefill/convergence-skip-compact-act
                 ConvergenceDepthSkipPolicy.
                 CompactActivationPipePolicy.
                 plan-convergence-skip-compact-act)
        (only-in :tao3k/kontinuum/runtime/oopp-prefill/six-law-prefill
                 SixLawOoppPrefillPolicy.
                 six-law-oopp-decision-compaction-admitted?
                 six-law-evaluate-oopp-prefill)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+
                 six-law-strict-track?
                 six-law-head-role-split-allowed?)
        "device-program.ss"
        "graph-dispatch-spec.ss"
        "oopp-graph-scanner.ss")

(export
  oopp-prefill-enabled?
  set-oopp-prefill-enabled!
  current-oopp-verify-track
  current-oopp-capturing-emmu-slab?
  current-oopp-org-spine-spans
  current-oopp-post-chunk-hook
  current-oopp-post-chunk-tail-window
  current-oopp-active-tail-cap
  +oopp-prefill-rc-timeout+
  current-oopp-prefill-deadline-ms
  oopp-prefill-default-timeout-ms
  oopp-prefill-effective-timeout-ms
  oopp-prefill-deadline-exceeded?
  oopp-post-chunk-sync-required?
  oopp-swa-rope-horizon-reset-required?
  with-six-law-oopp-context
  oopp-hc-gdn-moe-pyramid-admissible?
  oopp-hc-gdn-moe-exec-path
  oopp-hc-gdn-moe-overram-admissible?
  oopp-mode0-token-bin
  oopp-hc-gdn-router-params-sound?
  (struct-out oopp-layer-desc)
  (struct-out oopp-graph-meta)
  (struct-out oopp-wave-plan)
  scan-gpu-prog-oopp-meta
  oopp-prewarm-psos!
  build-wave-protected-spine-mask!
  plan-oopp-wave
  stage-oopp-wave-state!
  oopp-split-tail-chunks
  %oopp-clamp-int)

;; Bulk-wave POO specialization of `ConvergenceNoveltyPyramidPolicy.` permitting
;; 6.25% (`625 bps`, 2 intact Super32 blocks = 64 tokens per 1024 bulk wave)
;; terminal retention exclusively on early bulk waves outside the active tail window.
(def BulkWavePyramidPolicy.
  (.+ ConvergenceNoveltyPyramidPolicy. (.o min-retention-floor-bps: 625)))

(def *oopp-prefill-enabled-box* (make-atomic-box #t))

(def current-oopp-verify-track           (make-parameter +six-law-track-star-causal-routed-top-m+))
(def current-oopp-capturing-emmu-slab?   (make-parameter #f))
(def current-oopp-post-chunk-hook        (make-parameter #f))
(def current-oopp-post-chunk-tail-window (make-parameter 0))
(def current-oopp-active-tail-cap        (make-parameter 0))

(def +oopp-prefill-rc-timeout+ -104)
(def current-oopp-prefill-deadline-ms    (make-parameter #f))

(def (oopp-prefill-default-timeout-ms) => :flonum
  (let ((raw (getenv "KONTINUUM_PREFILL_TIMEOUT_MS" #f)))
    (if (string? raw)
      (let ((v (string->number raw)))
        (if (and (real? v) (> v 0)) (:- (exact->inexact v) :flonum) 0.0))
      0.0)))

(def (oopp-prefill-effective-timeout-ms
       (base-ms : :flonum)
       (est-toks : :fixnum)
       (inram? : :boolean)) => :flonum
  (if (fl<= base-ms 0.0)
    0.0
    (let ((b (flmax 1.0 base-ms)))
      (if (or (fl< b 1000.0) (fx<= est-toks 512))
        b
        (let* ((extra  (exact->inexact (fx- est-toks 512)))
               (rate   (if inram? 3.0 8.0))
               (scaled (fl+ b (fl* extra rate))))
          (flmin 300000.0 scaled))))))

(def (oopp-prefill-deadline-exceeded? deadline-ms (now-ms : :flonum)) => :boolean
  (and (real? deadline-ms)
       (let ((dl (:- (exact->inexact deadline-ms) :flonum)))
         (and (fl> dl 0.0) (fl> now-ms dl)))))

(def (oopp-post-chunk-sync-required?
       (has-hook? : :boolean) (if-c0 : :fixnum) (if-cb : :fixnum)
       (total-pf : :fixnum) (win-span : :fixnum)) => :boolean
  (and has-hook?
       (fx> if-cb 0)
       (or (fx<= win-span 0)
           (fx> (fx+ (fx+ if-c0 if-cb) win-span) total-pf))))

(def (oopp-swa-rope-horizon-reset-required?
       (swa-win : :fixnum) (c0 : :fixnum) (cb : :fixnum) (total-pf : :fixnum)) => :boolean
  (and (fx> swa-win 0)
       (fx<= (fx+ (fx+ c0 cb) swa-win) total-pf)))

(def (oopp-hc-gdn-moe-pyramid-admissible?
       (ns : :fixnum) (H : :fixnum) (nl : :fixnum)
       (first-attn-l : :fixnum) (warmup : :fixnum) (omh-ready? : :boolean)) => :boolean
  (and omh-ready?
       (fx>= ns 2) (fx<= ns 8)
       (fx>= H 64) (fx= (fxmodulo (fx* ns H) 64) 0)
       (fx>= nl 4)
       (fx> warmup first-attn-l)
       (fx< warmup nl)))

(def (oopp-hc-gdn-moe-exec-path
       (omh-ready? : :boolean) (range-hook-ready? : :boolean) (b-hc-tmp : :fixnum)) => :symbol
  (cond
    ((fx< b-hc-tmp 0) 'flat)
    (omh-ready? 'inram-1cb)
    (range-hook-ready? 'overram-per-layer)
    (else 'flat)))

(def (oopp-hc-gdn-moe-overram-admissible?
       (ns : :fixnum) (H : :fixnum) (nl : :fixnum) (warmup : :fixnum)
       (b-hc-tmp : :fixnum) (omh-ready? : :boolean) (range-hook-ready? : :boolean)) => :boolean
  (and (fx>= ns 2) (fx<= ns 8)
       (fx>= H 64) (fx= (fxmodulo (fx* ns H) 64) 0)
       (fx>= nl 4)
       (fx>= warmup 1) (fx< warmup nl)
       (not (eq? (oopp-hc-gdn-moe-exec-path omh-ready? range-hook-ready? b-hc-tmp) 'flat))))

(def (oopp-mode0-token-bin (is-pinned? : :boolean) (block-has-pinned? : :boolean) (score-bin : :fixnum)) => :fixnum
  (cond (is-pinned? 255)
        (block-has-pinned? 254)
        (else (fxmin 253 (fxmax 0 score-bin)))))

(def (oopp-hc-gdn-router-params-sound?
       (is-hc-gdn? : :boolean) (conv-bps : :fixnum) (mass-bps : :fixnum)
       (k-floor : :fixnum) (top-k : :fixnum) (max-streak : :fixnum)) => :boolean
  (or (not is-hc-gdn?)
      (and (fx= conv-bps 0) (fx= mass-bps 10000) (fx= k-floor top-k) (fx= max-streak 0))))

(def (with-six-law-oopp-context thunk
       verify-track:         (trk +six-law-track-flat-strict-zero-ulp+)
       capturing-emmu-slab?: (cap? #f)
       org-spine-spans:      (spans '()))
  (parameterize ((current-oopp-verify-track trk)
                 (current-prefill-verify-track trk)
                 (current-oopp-capturing-emmu-slab? (and cap? #t))
                 (current-oopp-org-spine-spans spans))
    (thunk)))

(def (%env-oopp-prefill-disabled?)
  (let ((raw (getenv "KONTINUUM_OOPP_PREFILL" #f)))
    (and (string? raw)
         (let ((s (string-downcase raw)))
           (or (string=? s "0") (string=? s "off") (string=? s "false") (string=? s "no"))))))

(def (oopp-prefill-enabled?)
  (and (not (%env-oopp-prefill-disabled?))
       (atomic-box-ref *oopp-prefill-enabled-box* (memory-order acquire))
       (not (prefill-audit-exact?))
       (not (current-oopp-capturing-emmu-slab?))
       (six-law-head-role-split-allowed? (current-oopp-verify-track))))

(def (set-oopp-prefill-enabled! flag)
  (atomic-box-set! *oopp-prefill-enabled-box* (and flag #t) (memory-order release)))

(def (%oopp-clamp-int val lo hi)
  (max lo (min hi val)))

(defstruct oopp-wave-plan
  ((mode             : :symbol)       ;; 'pyramid-moe | 'ffn-conv | 'flat
   (batch-tokens     : :fixnum)
   (layer-tokens     : :vector)       ;; vector of length n-layers
   (compaction-steps : :fixnum)
   (protected-floor  : :fixnum)
   (warmup-layers    : :fixnum)
   (conv-tau-bits    : :fixnum)
   (mass-thresh-bits : :fixnum)
   (k-floor          : :fixnum)
   (max-streak       : :fixnum))
  transparent: #t
  final: #t)

(def (plan-oopp-wave (meta : oopp-graph-meta)
                     (cb : :fixnum)
                     (n-sink : :fixnum)
                     (n-tail : :fixnum)
                     (n-spine : :fixnum)
                     (audit-exact? : :boolean)
                     (bulk-wave? #f)
                     (swa-live? #f))
  (let* ((nl        (oopp-graph-meta-n-layers meta))
         (H         (oopp-graph-meta-H meta))
         (m         (oopp-graph-meta-mode meta))
         (trk-param (current-oopp-verify-track))
         (eff-trk   (if (or audit-exact? (six-law-strict-track? trk-param))
                      +six-law-track-flat-strict-zero-ulp+
                      trk-param))
         (cap-slab? (current-oopp-capturing-emmu-slab?))
         (prot-tot  (+ n-sink n-tail n-spine))
         (obs-u     (.call SixLawOoppPrefillPolicy. .estimate-observer-cost-units cb nl))
         (sav-u     (.call SixLawOoppPrefillPolicy. .estimate-saved-compute-units
                           cb prot-tot nl (if (eq? m 'pyramid-moe) 5 3)))
         (sl-dec    (six-law-evaluate-oopp-prefill eff-trk cap-slab? cb prot-tot nl obs-u sav-u))
         (sl-ok?    (six-law-oopp-decision-compaction-admitted? sl-dec)))
    (if (or audit-exact? (not sl-ok?) (not (oopp-graph-meta-eligible? meta)) (< cb 64))
      (make-oopp-wave-plan 'flat cb (make-vector nl cb) 0 cb 0 0 (f32->u32-bits 1.0) 8 0)
      (let* ((py-moe?     (eq? m 'pyramid-moe))
             (py-hc?      (eq? m 'pyramid-hc-gdn-moe))
             (use-bulk?   (and bulk-wave? (>= cb 256)))
             (first-al    (let ((av (oopp-graph-meta-attn-layer-indices meta)))
                            (if (and (vector? av) (> (vector-length av) 0)) (vector-ref av 0) 3)))
             (def-warm    (cond ((and py-hc? use-bulk?) 1)
                                (py-hc? (+ first-al 1))
                                ((and use-bulk? swa-live?) 2)
                                (use-bulk? 1)
                                (py-moe? 3)
                                (else 3)))
             (def-ret     (cond ((and py-hc? use-bulk? (= n-sink 0)) 937)
                                ((and py-hc? use-bulk?) 1250)
                                (py-hc? 2500)
                                ((and use-bulk? swa-live?) 1250)
                                ((and use-bulk? (= n-sink 0)) 937)
                                (use-bulk? 1250)
                                (else 2500)))
             (def-plat    (cond ((and py-hc? use-bulk?) 14)
                                (py-hc? 24)
                                ((and use-bulk? swa-live?) 20)
                                (use-bulk? 14)
                                (py-moe? 24)
                                (else 24)))
             (def-stk     (if py-moe? 2 (if py-hc? 0 1)))
             (pol         (if use-bulk? BulkWavePyramidPolicy. ConvergenceNoveltyPyramidPolicy.))
             (min-ret     (if use-bulk? 625 2500))
             (warmup      (min (- nl 1) (%oopp-clamp-int def-warm 1 8)))
             (ret-bps     (%oopp-clamp-int def-ret min-ret 10000))
             (conv-bps    (if py-hc? 0 (%oopp-clamp-int (if use-bulk? 3500 3000) 0 5000)))
             (mass-bps    (if py-hc? 10000 (%oopp-clamp-int 8000 8000 10000)))
             (max-streak  (if py-hc? 0 (%oopp-clamp-int def-stk 1 3)))
             (k-floor     (if py-hc? 8 (%oopp-clamp-int 4 4 8)))
             (align-q     (if use-bulk? 32 64))
             (plat-pct    (%oopp-clamp-int def-plat 12 100))
             (plat-end    (max (+ warmup 1) (min nl (quotient (* nl plat-pct) 100))))
             (pmask       (let lp ((l warmup) (acc 0))
                            (if (>= l plat-end) acc
                              (lp (+ l 1) (bitwise-ior acc (arithmetic-shift 1 l))))))
             (sched       (.call pol .synthesize-schedule pol
                            cb nl warmup ret-bps n-sink n-tail n-spine align-q pmask audit-exact?))
             (skip-plan   (plan-convergence-skip-compact-act
                            cb H conv-bps max-streak audit-exact? #t
                            ConvergenceDepthSkipPolicy. CompactActivationPipePolicy.))
             (lt-vec      (list->vector (.@ sched layer-tokens)))
             (eff-tau     (if (.@ skip-plan convergence-skip-enabled?)
                            (/ (exact->inexact (.@ skip-plan effective-conv-tau-bps)) 10000.0)
                            0.0))
             (eff-mass    (/ (exact->inexact mass-bps) 10000.0)))
        (make-oopp-wave-plan
          m cb lt-vec
          (.@ sched compaction-steps)
          (.@ sched protected-floor)
          warmup
          (f32->u32-bits eff-tau)
          (f32->u32-bits eff-mass)
          k-floor
          (.@ skip-plan max-skip-streak))))))

(def (stage-oopp-wave-state! prog (spine-u32 : :u32vector) (cb : :fixnum) (c0 : :fixnum))
  (let* ((sbuf (gpu-prog-oopp-state-buf prog))
         (oidx (make-u32vector cb 0))
         (opos (make-u32vector cb 0))
         (cscr (make-f32vector cb 1.0))
         (cstk (make-u32vector cb 0)))
    (do ((b 0 (+ b 1))) ((= b cb))
      (u32vector-set! oidx b b)
      (u32vector-set! opos b (+ c0 b)))
    (gpu-prog-write-u32! prog sbuf 0     spine-u32 cb)
    (gpu-prog-write-u32! prog sbuf 8192  oidx      cb)
    (gpu-prog-write-u32! prog sbuf 16384 opos      cb)
    (gpu-prog-write-f32! prog sbuf 32768 cscr      cb)
    (gpu-prog-write-u32! prog sbuf 40960 cstk      cb)))

(def (oopp-prewarm-psos! prog) => :fixnum
  (let ((n 0))
    (with-catch (lambda (_) #f) (lambda () (scan-gpu-prog-oopp-meta prog)))
    (for-each
      (lambda (nm)
        (when (fx>= (gpu-prog-resolve-pso! prog 1 nm -1 0 0 0 0) 0)
          (set! n (fx+ n 1))))
      '("mg_oopp_pyramid_rank_b"
        "mg_oopp_compact_rows_b"
        "mg_oopp_copy_rows_b"
        "mg_oopp_scatter_add_rows_b"))
    n))

(def (oopp-split-tail-chunks chunks (split-small-tail? : :boolean := #t))
  (if (null? chunks)
    '()
    (let lp ((xs chunks) (acc '()))
      (if (null? (cdr xs))
        (let ((last-c (car xs)))
          (cond
            ((> last-c 1280)
             (reverse (cons (- last-c 1024) (cons 1024 acc))))
            ((not split-small-tail?)
             (reverse (cons last-c acc)))
            ((and (> last-c 192) (< last-c 256))
             (reverse (cons (- last-c 192) (cons 64 (cons 128 acc)))))
            ((and (> last-c 128) (<= last-c 192))
             (reverse (cons (- last-c 128) (cons 128 acc))))
            ((and (> last-c 64) (< last-c 128))
             (reverse (cons (- last-c 64) (cons 64 acc))))
            (else
             (reverse (cons last-c acc)))))
        (lp (cdr xs) (cons (car xs) acc))))))
