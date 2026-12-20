;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 OOPP Pyramidal Compaction, Online Residual-Convergence Depth-Skip
;;; & Warmup-Safe Non-Spine Router-Mass Wave Planner
;;; (`runtime/wavefront/oopp-wave-planner.ss`, REQ-EMMU-76/82/83).
;;;
;;; Coordinates:
;;;   - `ConvergenceNoveltyPyramidPolicy.` (REQ-EMMU-82 monotonic layer schedule)
;;;   - `ConvergenceDepthSkipPolicy.`      (REQ-EMMU-76 bounded anti-drift skip)
;;;   - `SharedGateWarmupCompactPolicy.`   (REQ-EMMU-83 non-Spine router mass)
;;;   - Single-CB OOPP prefill wave emission over `graph-dispatch-encoder.ss`.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .o .+ .call)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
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
                 six-law-evaluate-oopp-prefill
                 six-law-project-org-spine-spans!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+
                 six-law-strict-track?
                 six-law-head-role-split-allowed?)
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-spec.ss"
        "graph-dispatch-encoder.ss")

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
  oopp-submit-prefill-wave!
  oopp-run-prefill-wave!
  oopp-split-tail-chunks
  oopp-run-prefill-chunks-async!)

;; Bulk-wave POO specialization of `ConvergenceNoveltyPyramidPolicy.` permitting
;; 6.25% (`625 bps`, 2 intact Super32 blocks = 64 tokens per 1024 bulk wave)
;; terminal retention exclusively on early bulk waves outside the active tail window.
(def BulkWavePyramidPolicy.
  (.+ ConvergenceNoveltyPyramidPolicy. (.o min-retention-floor-bps: 625)))

(def *oopp-prefill-enabled-box* (make-atomic-box #t))

;; Thread/actor-local Six-Law OOPP governance parameters (ZERO raw globals):
;;   - `current-oopp-verify-track`: `'flat-strict-zero-ulp` | `'star-causal-routed-top-m`
;;     (any unrecognized symbol fails closed to `flat-strict-zero-ulp`)
;;   - `current-oopp-capturing-emmu-slab?`: `#t` during `EMUU-KV` slab capture
;;     (Theorem SL-3 / `[RED-NEG-SL-2]`: enforces uniform per-layer KV geometry!)
;;   - `current-oopp-org-spine-spans`: list of `(lo . hi)` token spans from
;;     `OrgContext` Stratum-0 Anchor & ISO GQL awakened Stratum-1 sections
;;     (Theorem SL-4 / `[RED-NEG-SL-3]`: 100% immune to OOPP compaction!).
(def current-oopp-verify-track         (make-parameter +six-law-track-star-causal-routed-top-m+))
(def current-oopp-capturing-emmu-slab? (make-parameter #f))
(def current-oopp-org-spine-spans      (make-parameter '()))
(def current-oopp-post-chunk-hook        (make-parameter #f))
(def current-oopp-post-chunk-tail-window (make-parameter 0))
(def current-oopp-active-tail-cap        (make-parameter 0))

;; Strict fail-closed prefill deadline return code & pure Lean-bound predicate
;; (`shannon_prefill_deadline_warm_prime_and_single_cal_sound`):
;; any prefill exceeding its wall-clock deadline aborts cleanly at the next chunk
;; boundary (or final drain) with zero leaked GPU tickets or dangling stage slots.
(def +oopp-prefill-rc-timeout+ -104)
(def current-oopp-prefill-deadline-ms    (make-parameter #f))

;; Default prefill wall-clock timeout: `0.0` (disabled — NEVER hard-abort healthy
;; forward-progress prefill on an arbitrary elapsed-seconds guess; CoT budgeting
;; belongs in Reasoning / Temporary Causality). Returns positive ms ONLY when
;; `KONTINUUM_PREFILL_TIMEOUT_MS > 0` is explicitly requested by the caller/test.
(def (oopp-prefill-default-timeout-ms) => :flonum
  (let ((raw (getenv "KONTINUUM_PREFILL_TIMEOUT_MS" #f)))
    (if (string? raw)
      (let ((v (string->number raw)))
        (if (and (real? v) (> v 0)) (:- (exact->inexact v) :flonum) 0.0))
      0.0)))

;; Pure Token-Scaled Prefill Deadline Law (formalized in Lean 4):
;;   - `base-ms <= 0.0` (production default): returns `0.0` (NO wall-clock hard abort!).
;;   - Explicit tight test budgets (`0 < base-ms < 1000.0`) and short prompts (`<= 512`)
;;     preserve `base-ms` verbatim.
;;   - Explicit larger budgets scale linearly above `base-ms` (`+3.0 ms/tok` In-RAM,
;;     `+8.0 ms/tok` Over-RAM, capped at `300,000 ms`).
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

;; Pure Lean-bound `N=2` async ticket ring window isolation (`ooppPostChunkSyncRequired`):
;; synchronous post-chunk drain is ONLY required when the prior chunk overlaps the trailing
;; auxiliary context window (`if-c0 + if-cb + win-span > total-pf`, or `win-span <= 0`).
(def (oopp-post-chunk-sync-required?
       (has-hook? : :boolean) (if-c0 : :fixnum) (if-cb : :fixnum)
       (total-pf : :fixnum) (win-span : :fixnum)) => :boolean
  (and has-hook?
       (fx> if-cb 0)
       (or (fx<= win-span 0)
           (fx> (fx+ (fx+ if-c0 if-cb) win-span) total-pf))))

;; Pure Lean-bound SWA RoPE-horizon KV reset guard (`oopp_swa_rope_horizon_reset_and_dyadic_tail_sound`):
;; Global attention layers (`swa-win == 0`) NEVER reset; SWA layers (`swa-win > 0`) reset their
;; compacted KV cursor `lkv[l] := 0` strictly after bulk chunks `[c0 .. c0+cb)` that precede
;; the trailing SWA decode window (`c0 + cb + swa-win <= total-pf`), eliminating out-of-horizon
;; `Δpos >> swa-win` SWA RoPE phase collapse while preserving 100% N=2 async overlap.
(def (oopp-swa-rope-horizon-reset-required?
       (swa-win : :fixnum) (c0 : :fixnum) (cb : :fixnum) (total-pf : :fixnum)) => :boolean
  (and (fx> swa-win 0)
       (fx<= (fx+ (fx+ c0 cb) swa-win) total-pf)))

;; Lean-bound predicate: 4-stream HC + GDN + MoE OOPP pyramidal compaction is admissible iff
;; `ns in [2, 8]`, `(ns * H) % 64 == 0`, `nl >= 4`, `warmup > first-full-attn-layer`, and `omh-ready?`.
(def (oopp-hc-gdn-moe-pyramid-admissible?
       (ns : :fixnum) (H : :fixnum) (nl : :fixnum)
       (first-attn-l : :fixnum) (warmup : :fixnum) (omh-ready? : :boolean)) => :boolean
  (and omh-ready?
       (fx>= ns 2) (fx<= ns 8)
       (fx>= H 64) (fx= (fxmodulo (fx* ns H) 64) 0)
       (fx>= nl 4)
       (fx> warmup first-attn-l)
       (fx< warmup nl)))

;; Pure Lean-bound bin assignment mirror (`oopp_bin255_sink_preservation_and_hc_router_sound`):
;; bin 255 is strictly exclusive to pinned tokens; unpinned boundary neighbors get bin 254.
(def (oopp-mode0-token-bin (is-pinned? : :boolean) (block-has-pinned? : :boolean) (score-bin : :fixnum)) => :fixnum
  (cond (is-pinned? 255)
        (block-has-pinned? 254)
        (else (fxmin 253 (fxmax 0 score-bin)))))

;; Pure Lean-bound HC+GDN router exactness guard: 4-stream Hyper-Connections + recurrent GDN
;; decouples from MoE depth-skip and router-mass dropping (`conv=0, mass=10000, k=topK, streak=0`).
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

(def (%clamp-int val lo hi)
  (max lo (min hi val)))

(defstruct oopp-layer-desc
  ((layer-idx   : :fixnum)
   (start-op    : :fixnum)
   (end-op      : :fixnum)
   (attn-res-op : :fixnum)
   (is-rec?     : :boolean)
   (is-par-moe? : :boolean)
   (b-x         : :fixnum)
   (b-h         : :fixnum)
   (b-o         : :fixnum)
   (H           : :fixnum)
   (eps-bits    : :fixnum)
   (ffn-norm-op : :fixnum)
   (ffn-glu-op  : :fixnum)
   (ffn-down-op : :fixnum)
   (ffn-res-op  : :fixnum)
   (router-op   : :fixnum))
  transparent: #t
  final: #t)

(defstruct oopp-graph-meta
  ((eligible?          : :boolean)
   (mode               : :symbol)      ;; 'pyramid-moe | 'pyramid-gdn-attn | 'pyramid-hc-gdn-moe | 'none
   (n-layers           : :fixnum)
   (H                  : :fixnum)
   (b-x                : :fixnum)
   (layers             : :vector)      ;; vector of oopp-layer-desc
   (attn-layer-indices : :vector)      ;; vector: attn-op-ordinal -> layer-idx
   (n-streams          : :fixnum)      ;; 1 for standard residual, 4 for HC residual stream
   (b-hc-tmp           : :fixnum)      ;; scratch buf of width `n-streams * H` (`b1` of hc-group-rmsnorm)
   (layer-swa-wins     : :u32vector))  ;; per-layer sliding window (`0` for global/GDN, `> 0` for SWA)
  constructor: :init!
  transparent: #t
  final: #t)

(defmethod {:init! oopp-graph-meta}
  (lambda (self eligible? mode n-layers H b-x layers attn-layer-indices
           (n-streams 1) (b-hc-tmp -1) (layer-swa-wins #f))
    (struct-instance-init!
      self eligible? mode n-layers H b-x layers attn-layer-indices n-streams b-hc-tmp
      (if (u32vector? layer-swa-wins) layer-swa-wins (make-u32vector (fxmax 0 n-layers) 0)))))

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

;; ---------------------------------------------------------------------------
;; 1. Single-Pass Graph Layer Boundary Scanner (Cached on `gpu-program`)
;; ---------------------------------------------------------------------------
(def (%scan-layer-ffn prog nops op b-x start-op attn-res-op rec? saw-qkv? b-h b-o H eps-bits lidx)
  (let scan-f ((j (+ attn-res-op 1))
               (fnorm -1) (fglu -1) (fdown -1) (frouter -1))
    (if (>= j nops)
      (values #f nops)
      (begin
        (gpu-prog-read-op prog j op)
        (let ((kj (u32vector-ref op 0)))
          (cond
            ((and (= kj +mg-op-merge-norm-scale+) (= (u32vector-ref op 3) b-x))
             (values (make-oopp-layer-desc
                       lidx start-op (+ j 1) attn-res-op rec? #t
                       b-x b-h b-o H eps-bits fnorm fglu fdown -1 frouter)
                     (+ j 1)))
            ((and (= kj +mg-op-residual-add+) (= (u32vector-ref op 1) b-x))
             (values (make-oopp-layer-desc
                       lidx start-op (+ j 1) attn-res-op rec? #f
                       b-x b-h b-o H eps-bits fnorm fglu fdown j frouter)
                     (+ j 1)))
            (else
             (scan-f (+ j 1)
                     (if (and (< fnorm 0) (= kj +mg-op-rmsnorm+) (= (u32vector-ref op 1) b-x)) j fnorm)
                     (if (and (< fglu 0) (= kj +mg-op-glu-linear+)) j fglu)
                     (if (and (< fdown 0) (>= fglu 0) (= kj +mg-op-linear+)) j fdown)
                     (if (and (< frouter 0) (= kj +mg-op-router-topk+)) j frouter)))))))))

(def (%scan-hc-graph-layers prog nops op read-k b-x H ns)
  (let ((b-hc-tmp -1))
    (let lp ((i 1) (lidx 0) (layers-rev '()) (attn-rev '()))
      (if (>= (+ i 4) nops)
        (let* ((layers (list->vector (reverse layers-rev)))
               (nl     (vector-length layers))
               (alidx  (list->vector (reverse attn-rev)))
               (ok?    (and (>= nl 4) (>= b-hc-tmp 0))))
          (make-oopp-graph-meta
            ok? (if ok? 'pyramid-hc-gdn-moe 'none) nl H b-x layers alidx ns b-hc-tmp))
        (let ((ki (read-k i)))
          (cond
            ;; Final LM-head epilogue: `hc-group-rmsnorm`, `hc-coeffs`, `hc-pre-mix`, `lm-head-argmax`
            ((and (= ki +mg-op-hc-group-rmsnorm+)
                  (= (+ i 4) nops)
                  (= (read-k (+ i 3)) +mg-op-lm-head-argmax+))
             (lp nops lidx layers-rev attn-rev))
            ((and (= ki +mg-op-hc-group-rmsnorm+) (= (u32vector-ref op 1) b-x))
             (when (< b-hc-tmp 0) (set! b-hc-tmp (u32vector-ref op 2)))
             (let scan-sub1 ((j (+ i 1)) (b-h -1) (rec? #f) (saw-qkv? #f))
               (if (>= j nops)
                 (lp nops lidx layers-rev attn-rev)
                 (let ((kj (read-k j)))
                   (cond
                     ((and (= kj +mg-op-hc-post-inject+) (= (u32vector-ref op 1) b-x))
                      (let ((b-o (u32vector-ref op 2))
                            (ares j))
                        (let scan-sub2 ((m (+ j 1)) (frouter -1))
                          (if (>= m nops)
                            (lp nops lidx layers-rev attn-rev)
                            (let ((km (read-k m)))
                              (cond
                                ((and (= km +mg-op-hc-post-inject+) (= (u32vector-ref op 1) b-x))
                                 ;; Include optional Layer-0 trailing PLE ops (`linear* -> ple-gate-conv`)
                                 (let* ((after (+ m 1))
                                        (end-op
                                          (let scan-ple ((p after))
                                            (cond
                                              ((>= p nops) after)
                                              ((= (read-k p) +mg-op-hc-group-rmsnorm+) after)
                                              ((= (read-k p) +mg-op-ple-gate-conv+) (+ p 1))
                                              ((< (- p after) 4) (scan-ple (+ p 1)))
                                              (else after)))))
                                   (lp end-op
                                       (+ lidx 1)
                                       (cons (make-oopp-layer-desc
                                               lidx i end-op ares rec? #t
                                               b-x (if (>= b-h 0) b-h b-o) b-o H 0 -1 -1 -1 -1 frouter)
                                             layers-rev)
                                       (if saw-qkv? (cons lidx attn-rev) attn-rev))))
                                (else
                                 (scan-sub2 (+ m 1)
                                            (if (and (< frouter 0) (= km +mg-op-router-topk+)) m frouter)))))))))
                     (else
                      (scan-sub1 (+ j 1)
                                 (if (and (< b-h 0) (= kj +mg-op-hc-up-mix+)) (u32vector-ref op 3) b-h)
                                 (or rec? (= kj +mg-op-gdn-recurrence+))
                                 (or saw-qkv? (= kj +mg-op-qkv-prep+)))))))))
            (else
             (lp (+ i 1) lidx layers-rev attn-rev))))))))

(def (scan-gpu-prog-oopp-meta prog)
  (or (gpu-prog-oopp-layer-meta prog)
      (let* ((nops (gpu-prog-op-count prog))
             (op   (make-u32vector 40 0))
             (read-k (lambda (i) (gpu-prog-read-op prog i op) (u32vector-ref op 0)))
             (none-meta (make-oopp-graph-meta #f 'none 0 0 -1 '#() '#() 1 -1)))
        (if (< nops 8)
          (begin (gpu-prog-set-oopp-layer-meta! prog none-meta '#()) none-meta)
          (let* ((k0  (read-k 0))
                 (b-x (u32vector-ref op 1))
                 (H   (u32vector-ref op 25))
                 (ns  (let ((v (u32vector-ref op 26))) (if (> v 0) v 1))))
            (cond
              ((or (not (= k0 +mg-op-embed+)) (< H 64) (not (= (modulo (* ns H) 64) 0)) (> ns 8))
               (gpu-prog-set-oopp-layer-meta! prog none-meta '#()) none-meta)
              ((> ns 1)
               (let ((meta (%scan-hc-graph-layers prog nops op read-k b-x H ns)))
                 (gpu-prog-set-oopp-layer-meta! prog meta (oopp-graph-meta-attn-layer-indices meta))
                 meta))
              (else
               (let lp ((i 1) (lidx 0) (layers-rev '()) (attn-rev '()) (swa-rev '())
                        (has-rec? #f) (has-hc? #f) (has-par-moe? #f))
                 (if (or has-hc? (>= (+ i 1) nops))
                   (let* ((layers (list->vector (reverse layers-rev)))
                          (nl     (vector-length layers))
                          (alidx  (list->vector (reverse attn-rev)))
                          (swav   (list->u32vector (reverse swa-rev)))
                          (mode   (cond
                                    ((or has-hc? (< nl 4)) 'none)
                                    ((not has-rec?)        'pyramid-moe)
                                    ((not has-par-moe?)    'pyramid-gdn-attn)
                                    (else                  'none)))
                          (meta   (make-oopp-graph-meta
                                    (not (eq? mode 'none)) mode nl H b-x layers alidx 1 -1 swav)))
                     (gpu-prog-set-oopp-layer-meta! prog meta alidx)
                     meta)
                   (let ((ki (read-k i)))
                     (cond
                       ((= ki +mg-op-hc-group-rmsnorm+)
                        (lp nops lidx layers-rev attn-rev swa-rev has-rec? #t has-par-moe?))
                       ((and (= ki +mg-op-rmsnorm+)
                             (= (+ i 2) nops)
                             (= (read-k (+ i 1)) +mg-op-lm-head-argmax+))
                        (lp nops lidx layers-rev attn-rev swa-rev has-rec? has-hc? has-par-moe?))
                       ((and (= ki +mg-op-rmsnorm+) (= (u32vector-ref op 1) b-x))
                        (let ((b-h (u32vector-ref op 2))
                              (eps-bits (u32vector-ref op 33)))
                          (let scan-a ((j (+ i 1)) (rec? #f) (saw-qkv? #f) (swa-w 0))
                            (if (>= j nops)
                              (lp nops lidx layers-rev attn-rev swa-rev has-rec? #t has-par-moe?)
                              (let ((kj (read-k j)))
                                (cond
                                  ((or (and (= kj +mg-op-rmsnorm-add+) (= (u32vector-ref op 2) b-x))
                                       (and (= kj +mg-op-residual-add+) (= (u32vector-ref op 1) b-x)))
                                   (let ((b-o (if (= kj +mg-op-rmsnorm-add+)
                                                (u32vector-ref op 1)
                                                (u32vector-ref op 2))))
                                     (let-values (((ld next-i)
                                                   (%scan-layer-ffn prog nops op b-x i j rec? saw-qkv? b-h b-o H eps-bits lidx)))
                                       (if (not ld)
                                         (lp nops lidx layers-rev attn-rev swa-rev has-rec? #t has-par-moe?)
                                         (lp next-i
                                             (+ lidx 1)
                                             (cons ld layers-rev)
                                             (if saw-qkv? (cons lidx attn-rev) attn-rev)
                                             (cons swa-w swa-rev)
                                             (or has-rec? rec?)
                                             has-hc?
                                             (or has-par-moe? (oopp-layer-desc-is-par-moe? ld)))))))
                                  (else
                                   (scan-a (+ j 1)
                                           (or rec? (= kj +mg-op-gdn-recurrence+))
                                           (or saw-qkv? (= kj +mg-op-qkv-prep+))
                                           (if (= kj +mg-op-gqa-attn+) (u32vector-ref op 30) swa-w)))))))))
                       (else
                        (lp (+ i 1) lidx layers-rev attn-rev swa-rev has-rec? has-hc? has-par-moe?)))))))))))))

;; ---------------------------------------------------------------------------
;; 2. AST / Sink / Local-Tail Protected Spine Mask Synthesis
;; ---------------------------------------------------------------------------
(def (%structural-piece-bytes? u8 len)
  (let lp ((i 0))
    (if (>= i len)
      #f
      (let ((c (u8vector-ref u8 i)))
        (if (or (= c 10) (= c 13)            ;; newline / CR
                (= c 123) (= c 125)          ;; { }
                (= c 40) (= c 41)            ;; ( )
                (= c 91) (= c 93)            ;; [ ]
                (= c 60) (= c 62)            ;; < >
                (= c 58) (= c 59) (= c 61)   ;; : ; =
                (= c 35) (= c 96))           ;; # `
          #t
          (lp (+ i 1)))))))

;; Builds `spine-u32[0..cb-1]` (`1` = 100% pinned in sentinel bin 255).
;; Always pins Attention Sinks (`pos < 64`), Local Tail (`pos >= total-pf - 128`),
;; plus structural AST/delimiter tokens capped cleanly within the wave budget.
(def (build-wave-protected-spine-mask! (toks-s32 : :s32vector)
                                       (c0 : :fixnum)
                                       (cb : :fixnum)
                                       (total-pf : :fixnum)
                                       (decode-piece-fn #f))
  (let* ((spine    (make-u32vector cb 0))
         (tail-len (%clamp-int 256 64 1024))
         (tail-lo  (max 0 (- total-pf tail-len)))
         (n-sink   0)
         (n-tail   0)
         (n-spine  0)
         (tmp-u8   (and decode-piece-fn (make-u8vector 64 0))))
    ;; Pass 1: Attention Sinks (`pos < 64`), Local Tail (`pos >= total_pf - tail_len`),
    ;; & Wave-End Boundary (`last 32` tokens on bulk waves keep Super32 block + GDN conv1d exact!).
    (let ((wend-lo (max 0 (- cb (if (<= (+ c0 cb) tail-lo) 32 4)))))
      (do ((b 0 (+ b 1))) ((= b cb))
        (let ((pos (+ c0 b)))
          (cond
            ((< pos 64)
             (u32vector-set! spine b 1)
             (set! n-sink (+ n-sink 1)))
            ((or (>= pos tail-lo) (>= b wend-lo))
             (u32vector-set! spine b 1)
             (set! n-tail (+ n-tail 1)))))))
    ;; Pass 1b (Theorem SL-4 & `[RED-NEG-SL-3]`): Unconditionally pin ALL tokens
    ;; belonging to `OrgContext` Stratum-0 Anchor & ISO GQL awakened Stratum-1 spans
    ;; BEFORE any fallback ASCII punctuation scoring!
    (let ((org-spans (current-oopp-org-spine-spans)))
      (when (pair? org-spans)
        (set! n-spine (+ n-spine (six-law-project-org-spine-spans! spine c0 cb org-spans)))))
    ;; Pass 2: Contiguous 32-Token AST-Span Spine (selects whole highest-AST-density blocks,
    ;; ZERO scattered punctuation tearing! On tail waves where 256 tail tokens are already pinned,
    ;; keep pin-cap tight at `max(base-pinned, cb/4)` so the 256-tok active tail stays 100% lossless
    ;; without inflating deep plateau width to 384!)
    (let* ((base-pinned (+ n-sink n-tail))
           (bulk?       (<= (+ c0 cb) tail-lo))
           (pin-cap     (if bulk?
                          (if (> n-sink 0) (max 128 (quotient cb 16)) (max 96 (quotient cb 16)))
                          (max base-pinned (quotient cb 4))))
           (extra-blks  (quotient (max 0 (- pin-cap base-pinned)) 32))
           (n-blks      (quotient cb 32)))
      (when (and (> extra-blks 0) (> n-blks 0))
        (let ((scores (make-vector n-blks -1)))
          (do ((bk 0 (+ bk 1))) ((= bk n-blks))
            (let* ((lo (* bk 32)) (hi (+ lo 32)) (pinned? #f) (sc 0))
              (do ((b lo (+ b 1))) ((= b hi))
                (if (= (u32vector-ref spine b) 1)
                  (set! pinned? #t)
                  (when (if decode-piece-fn
                          (let ((len (decode-piece-fn (s32vector-ref toks-s32 b) tmp-u8)))
                            (and (> len 0) (%structural-piece-bytes? tmp-u8 len)))
                          (= (modulo b 8) 0))
                    (set! sc (+ sc 1)))))
              (unless pinned? (vector-set! scores bk sc))))
          (do ((p 0 (+ p 1))) ((= p extra-blks))
            (let ((best-bk -1) (best-sc -1))
              (do ((bk 0 (+ bk 1))) ((= bk n-blks))
                (let ((sc (vector-ref scores bk)))
                  (when (> sc best-sc) (set! best-sc sc) (set! best-bk bk))))
              (when (>= best-bk 0)
                (vector-set! scores best-bk -1)
                (let ((lo (* best-bk 32)))
                  (do ((b lo (+ b 1))) ((= b (+ lo 32)))
                    (u32vector-set! spine b 1)
                    (set! n-spine (+ n-spine 1))))))))))
    (values spine n-sink n-tail n-spine)))

;; ---------------------------------------------------------------------------
;; 3. Formal Plane-2 Schedule Synthesis (`REQ-EMMU-76/82/83`)
;; ---------------------------------------------------------------------------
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
             (warmup      (min (- nl 1) (%clamp-int def-warm 1 8)))
             (ret-bps     (%clamp-int def-ret min-ret 10000))
             ;; `oopp_bin255_sink_preservation_and_hc_router_sound`: decouple 4-stream HC +
             ;; recurrent GDN (`pyramid-hc-gdn-moe`) from MoE depth-skip & router-mass dropping
             ;; so HC residual norms and recurrent GDN state `S_l` stay strictly exact.
             (conv-bps    (if py-hc? 0 (%clamp-int (if use-bulk? 3500 3000) 0 5000)))
             (mass-bps    (if py-hc? 10000 (%clamp-int 8000 8000 10000)))
             (max-streak  (if py-hc? 0 (%clamp-int def-stk 1 3)))
             (k-floor     (if py-hc? 8 (%clamp-int 4 4 8)))
             (align-q     (if use-bulk? 32 64))
             (plat-pct    (%clamp-int def-plat 12 100))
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

;; ---------------------------------------------------------------------------
;; 4. UMA `MgOoppState` Staging (`64 KiB`, `B_max = 2048`, slot 8)
;; ---------------------------------------------------------------------------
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

;; Compile-only OOPP PSO + graph metadata staging (`live_four_stratum_warm_prime_and_oopp_prewarm_sound`):
;; resolves all 4 OOPP compaction Metal PSOs and scans `oopp-graph-meta` with ZERO GPU submits,
;; ZERO weight page faults, and ZERO swap — eliminating Turn-0 4K cold OOPP compile latency even
;; when tight UMA clamps live `warm-prime-batch` down to `8`!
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

;; ---------------------------------------------------------------------------
;; 5. Single-CB OOPP Wave Encoder & Submitter
;; ---------------------------------------------------------------------------
(def (oopp-submit-prefill-wave! prog enc (meta : oopp-graph-meta) (plan : oopp-wave-plan)
                                (cb : :fixnum) (c0 : :fixnum))
  (let* ((mode     (oopp-wave-plan-mode plan))
         (layers   (oopp-graph-meta-layers meta))
         (nl       (oopp-graph-meta-n-layers meta))
         (H        (oopp-graph-meta-H meta))
         (b-x      (oopp-graph-meta-b-x meta))
         (lt-vec   (oopp-wave-plan-layer-tokens plan))
         (warmup   (oopp-wave-plan-warmup-layers plan))
         (tau-bits (oopp-wave-plan-conv-tau-bits plan))
         (m-bits   (oopp-wave-plan-mass-thresh-bits plan))
         (k-flr    (oopp-wave-plan-k-floor plan))
         (max-stk  (oopp-wave-plan-max-streak plan))
         (lkv      (gpu-prog-layer-emuu-kv-pos prog))
         (zero-f   (f32->u32-bits 0.0)))
    (graph-tape-begin-oopp-wave! enc)
    ;; Op 0: Token Embedding at full `cb`
    (graph-tape-encode-oopp-op! enc 0 cb c0 #f #f)
    (cond
      ((and (or (eq? mode 'pyramid-moe) (eq? mode 'pyramid-gdn-attn))
            (graph-tape-has-range-submit-hook? enc)
            (not (and (eq? mode 'pyramid-moe) (graph-tape-oopp-moe-hook enc))))
       ;; Per-layer ticket reaping on the serial Metal queue (`LCP-9` / `[RED-NEG-LCP-7]`):
       ;; `graph-tape-submit-range!` synchronously waits router `tk-A`, so `prev-tk` and
       ;; `tk-pre` are ALREADY completed (~1us reap, 0 GPU stall), keeping peak active
       ;; tickets strictly `<= 3` across arbitrary layer counts and chunk counts.
       (let lp ((l 0) (cur-B cb) (prev-tk -1))
         (if (= l nl)
           prev-tk
           (let* ((ld      (vector-ref layers l))
                  (tgt-B   (vector-ref lt-vec l))
                  (kv-p0   (u32vector-ref lkv l))
                  (b-o     (oopp-layer-desc-b-o ld))
                  (ares    (oopp-layer-desc-attn-res-op ld))
                  (rop     (oopp-layer-desc-router-op ld))
                  (end-i   (oopp-layer-desc-end-op ld))
                  (pre-end (if (>= rop 0) rop end-i)))
             (when (> l 0) (graph-tape-begin-oopp-wave! enc))
             (when (< tgt-B cur-B)
               (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                         '((0 rt 8)) `((1 ,cur-B) (2 ,tgt-B) (3 0) (4 0)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8)) `((3 ,H)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_copy_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-o) (1 scratch ,b-x)) `((2 ,H)))
               (set! cur-B tgt-B))
             (do ((op-i (oopp-layer-desc-start-op ld) (+ op-i 1)))
                 ((= op-i pre-end))
               (when (= op-i ares)
                 (graph-tape-emit-oopp-tg! enc "mg_conv_novelty_eval_b" cur-B 1 256
                                           `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8)) `((3 ,H))))
               (graph-tape-encode-oopp-op! enc op-i cur-B kv-p0 #t #f))
             (let ((tk-pre (graph-tape-submit-oopp-wave! enc)))
               (if (< tk-pre 0)
                 (begin (when (>= prev-tk 0) (gpu-prog-wait-ticket! prog prev-tk)) tk-pre)
                 (if (>= rop 0)
                   (let ((tk-post (graph-tape-submit-range! enc rop end-i cur-B kv-p0 0 0)))
                     (when (>= prev-tk 0) (gpu-prog-wait-ticket! prog prev-tk))
                     (gpu-prog-wait-ticket! prog tk-pre)
                     (if (< tk-post 0) tk-post (lp (+ l 1) cur-B tk-post)))
                   (begin
                     (when (>= prev-tk 0) (gpu-prog-wait-ticket! prog prev-tk))
                     (lp (+ l 1) cur-B tk-pre)))))))))
      ((eq? mode 'pyramid-moe)
       (let ((cur-B cb) (omh (graph-tape-oopp-moe-hook enc)))
         (do ((l 0 (+ l 1))) ((= l nl))
           (let* ((ld    (vector-ref layers l))
                  (tgt-B (vector-ref lt-vec l))
                  (kv-p0 (u32vector-ref lkv l))
                  (b-o   (oopp-layer-desc-b-o ld))
                  (ares  (oopp-layer-desc-attn-res-op ld))
                  (rop   (oopp-layer-desc-router-op ld))
                  (warm? (< l warmup)))
             ;; Monotonic pyramidal compaction boundary (`B_l < B_{l-1}`)
             (when (< tgt-B cur-B)
               (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                         '((0 rt 8))
                                         `((1 ,cur-B) (2 ,tgt-B) (3 0) (4 0)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8))
                                         `((3 ,H)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_copy_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-o) (1 scratch ,b-x))
                                         `((2 ,H)))
               (set! cur-B tgt-B))
             (do ((op-i (oopp-layer-desc-start-op ld) (+ op-i 1)))
                 ((= op-i (oopp-layer-desc-end-op ld)))
               ;; Online residual-convergence telemetry right before Attention residual merge
               (when (= op-i ares)
                 (graph-tape-emit-oopp-tg! enc "mg_conv_novelty_eval_b" cur-B 1 256
                                           `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8))
                                           `((3 ,H))))
               (unless (and omh (omh enc l op-i cur-B))
                 ;; Exact full-K router (`r-imms = #f`) on `pyramid-hc-gdn-moe` preserves 4-stream HC + GDN state.
                 (graph-tape-encode-oopp-op! enc op-i cur-B kv-p0 #t #f)))))
         (graph-tape-submit-oopp-wave! enc)))
      ((eq? mode 'pyramid-hc-gdn-moe)
       ;; 4-Stream Hyper-Connections + GDN + Full-Attention + In-RAM 1-CB Grouped-GEMM MoE:
       ;; - Warmup `L0..warmup-1` (`warmup > firstFullAttnLayer`, includes Layer-0 PLE + 1st Full Attn)
       ;;   executes at 100% lossless full `cb`.
       ;; - Deep `L >= warmup`: compacts ALL `ns` HC streams (`ns * H` floats) in lockstep via
       ;;   `b-hc-tmp` (`b1` of `hc-group-rmsnorm`) preserving Sinks + Local Tail + Org Spine +
       ;;   wave-end 4..32 tokens for exact GDN `conv1d` state, and dispatches MoE via `omh` 1-CB!
       (let* ((cur-B    cb)
              (omh      (graph-tape-oopp-moe-hook enc))
              (h-stream (* (oopp-graph-meta-n-streams meta) H))
              (b-tmp    (oopp-graph-meta-b-hc-tmp meta)))
         (do ((l 0 (+ l 1))) ((= l nl))
           (let* ((ld    (vector-ref layers l))
                  (tgt-B (vector-ref lt-vec l))
                  (kv-p0 (u32vector-ref lkv l))
                  (b-h   (oopp-layer-desc-b-h ld))
                  (b-o   (oopp-layer-desc-b-o ld))
                  (ares  (oopp-layer-desc-attn-res-op ld))
                  (rop   (oopp-layer-desc-router-op ld))
                  (warm? (< l warmup)))
             (when (< tgt-B cur-B)
               (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                         '((0 rt 8)) `((1 ,cur-B) (2 ,tgt-B) (3 0) (4 0)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-tmp) (2 rt 8)) `((3 ,h-stream)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_copy_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-tmp) (1 scratch ,b-x)) `((2 ,h-stream)))
               (set! cur-B tgt-B))
             (do ((op-i (oopp-layer-desc-start-op ld) (+ op-i 1)))
                 ((= op-i (oopp-layer-desc-end-op ld)))
               (when (= op-i ares)
                 (graph-tape-emit-oopp-tg! enc "mg_conv_novelty_eval_b" cur-B 1 256
                                           `((0 scratch ,b-h) (1 scratch ,b-o) (2 rt 8)) `((3 ,H))))
               (unless (and omh (omh enc l op-i cur-B))
                 ;; Exact full-K router (`r-imms = #f`) on `pyramid-hc-gdn-moe` preserves 4-stream HC + GDN state.
                 (graph-tape-encode-oopp-op! enc op-i cur-B kv-p0 #t #f)))))
         (graph-tape-submit-oopp-wave! enc)))
      ((eq? mode 'pyramid-gdn-attn)
       ;; Full Pyramidal Compaction on Hybrid GDN + Attention:
       ;; - Warmup `L0..warmup-1`: 100% full `cb` GDN/Attn (lossless through 1st Full Attn),
       ;;   with decoupled FFN compaction on `L1..warmup-1` (preserving `b-x` intact!).
       ;; - Deep `L >= warmup`: Monotonic pyramidal compaction of `b-x` (`mode=0`, Spine + Sink +
       ;;   Tail + wave-end 4 pinned for exact GDN conv1d state), compacting GDN + Attn + FFN!
       (let ((cur-B cb)
             (warm-ffn-B (max 64 (* (quotient (max 128 (quotient cb 2)) 64) 64))))
         (do ((l 0 (+ l 1))) ((= l nl))
           (let* ((ld     (vector-ref layers l))
                  (tgt-B  (vector-ref lt-vec l))
                  (kv-p0  (u32vector-ref lkv l))
                  (b-o    (oopp-layer-desc-b-o ld))
                  (ares   (oopp-layer-desc-attn-res-op ld))
                  (fnorm  (oopp-layer-desc-ffn-norm-op ld))
                  (fglu   (oopp-layer-desc-ffn-glu-op ld))
                  (fdown  (oopp-layer-desc-ffn-down-op ld))
                  (fres   (oopp-layer-desc-ffn-res-op ld))
                  (warm-c? (and (> l 0) (< l warmup) (< warm-ffn-B cb)
                                (>= fnorm 0) (>= fglu 0) (>= fdown 0) (>= fres 0))))
             (when (< tgt-B cur-B)
               (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                         '((0 rt 8)) `((1 ,cur-B) (2 ,tgt-B) (3 0) (4 0)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8)) `((3 ,H)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_copy_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-o) (1 scratch ,b-x)) `((2 ,H)))
               (set! cur-B tgt-B))
             (do ((op-i (oopp-layer-desc-start-op ld) (+ op-i 1)))
                 ((> op-i ares))
               (when (= op-i ares)
                 (graph-tape-emit-oopp-tg! enc "mg_conv_novelty_eval_b" cur-B 1 256
                                           `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8)) `((3 ,H))))
               (graph-tape-encode-oopp-op! enc op-i cur-B kv-p0 #t #f))
             (if warm-c?
               (begin
                 (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                           '((0 rt 8)) `((1 ,cur-B) (2 ,warm-ffn-B) (3 1) (4 ,max-stk)))
                 (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" warm-ffn-B 1 256
                                           `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8)) `((3 ,H)))
                 (graph-tape-encode-oopp-rmsnorm-override! enc fnorm b-o warm-ffn-B)
                 (graph-tape-encode-oopp-op! enc fglu  warm-ffn-B kv-p0 #t #f)
                 (graph-tape-encode-oopp-op! enc fdown warm-ffn-B kv-p0 #t #f)
                 (graph-tape-emit-oopp-tg! enc "mg_oopp_scatter_add_rows_b" warm-ffn-B 1 256
                                           `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8) (3 scratch ,b-o))
                                           `((4 ,H) (5 ,zero-f) (6 0))))
               (do ((op-i (+ ares 1) (+ op-i 1)))
                   ((= op-i (oopp-layer-desc-end-op ld)))
                 (graph-tape-encode-oopp-op! enc op-i cur-B kv-p0 #t #f)))))
         (graph-tape-submit-oopp-wave! enc)))
      (else (graph-tape-submit-oopp-wave! enc)))))

(def (%oopp-reset-expired-swa-kv-cursors! prog (meta : oopp-graph-meta)
                                          (c0 : :fixnum) (cb : :fixnum) (total-pf : :fixnum)) => :void
  (let* ((swav (oopp-graph-meta-layer-swa-wins meta))
         (lkv  (gpu-prog-layer-emuu-kv-pos prog))
         (nl   (fxmin (u32vector-length swav) (u32vector-length lkv))))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) (void))
      (let ((sw (u32vector-ref swav l)))
        (when (oopp-swa-rope-horizon-reset-required? sw c0 cb total-pf)
          (u32vector-set! lkv l 0))))))

;; High-level single-wave OOPP prefill executor for `models/mtl-graph/dsl.ss`.
;; Returns `0` on success, `-4` on execution failure, or `'flat` when wave
;; should execute on the flat encoder path (short chunk, audit-exact, or ineligible graph).
(def (oopp-run-prefill-wave! prog enc (cin : :s32vector) (cb : :fixnum)
                             (c0 : :fixnum) (total-pf : :fixnum)
                             decode-piece-fn (cout : :s32vector) (st4 : :u32vector))
  (if (or (not (oopp-prefill-enabled?)) (< cb 64))
    'flat
    (let ((meta (scan-gpu-prog-oopp-meta prog)))
      (if (not (oopp-graph-meta-eligible? meta))
        'flat
        (let-values (((spine n-sink n-tail n-spine)
                      (build-wave-protected-spine-mask! cin c0 cb total-pf decode-piece-fn)))
          (let* ((tail-len (%clamp-int 256 64 1024))
                 (bulk?    (<= (+ c0 cb) (max 0 (- total-pf tail-len))))
                 (swa-lv?  (and bulk? (> (+ c0 cb 1024) total-pf)))
                 (plan     (plan-oopp-wave meta cb n-sink n-tail n-spine #f bulk? swa-lv?)))
            (if (or (eq? (oopp-wave-plan-mode plan) 'flat)
                    (and (eq? (oopp-wave-plan-mode plan) 'pyramid-hc-gdn-moe)
                         (not (graph-tape-oopp-moe-hook enc))))
              'flat
              (let ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f)))
                (if (not (= r0 0))
                  -4
                  (begin
                    (stage-oopp-wave-state! prog spine cb c0)
                    (let* ((tk (oopp-submit-prefill-wave! prog enc meta plan cb c0))
                           (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                           (py? (memq (oopp-wave-plan-mode plan) '(pyramid-moe pyramid-gdn-attn pyramid-hc-gdn-moe)))
                           (r2 (if (= r1 0) (gpu-prog-end-wave! prog cb 0 (if py? 0 1) cout st4) -1)))
                      (if (not (= r2 0))
                        -4
                        (begin
                          (when py?
                            (gpu-prog-advance-oopp-pos! prog cb (oopp-wave-plan-layer-tokens plan))
                            (%oopp-reset-expired-swa-kv-cursors! prog meta c0 cb total-pf))
                          0)))))))))))))

;; Keep the active tail wave <= 1280 tokens (`oopp_swa_rope_horizon_reset_and_dyadic_tail_sound`)
;; AND decompose un-prewarmed non-dyadic flat tails in `(64, 256) \ {128}` (e.g. `228 -> (128 64 36)`)
;; into prewarmed power-of-two / dyadic batch-class sub-chunks (`0` cold flat-tail tape misses,
;; exact token sum conservation):
;;   - `last-c > 1280` -> `(1024, last-c - 1024)` (interior power-of-two + non-sliver tail in `[257, 1024]`)
;;   - `128 < last-c < 256` -> `(128, 64, last-c - 192)` if `last-c > 192`, else `(128, last-c - 128)`
;;   - `64 < last-c < 128` -> `(64, last-c - 64)`
;;   - `last-c <= 64`, `last-c == 128`, or `256 <= last-c <= 1280` -> unchanged `(last-c)`
(def (oopp-split-tail-chunks chunks)
  (if (null? chunks)
    '()
    (let lp ((xs chunks) (acc '()))
      (if (null? (cdr xs))
        (let ((last-c (car xs)))
          (cond
            ((> last-c 1280)
             (reverse (cons (- last-c 1024) (cons 1024 acc))))
            ((and (> last-c 192) (< last-c 256))
             (reverse (cons (- last-c 192) (cons 64 (cons 128 acc)))))
            ((and (> last-c 128) (<= last-c 192))
             (reverse (cons (- last-c 128) (cons 128 acc))))
            ((and (> last-c 64) (< last-c 128))
             (reverse (cons (- last-c 64) (cons 64 acc))))
            (else
             (reverse (cons last-c acc)))))
        (lp (cdr xs) (cons (car xs) acc))))))

;; Async Double-Buffered `N=2` Ticket Ring Prefill Executor:
;; Overlaps Host wave `k+1` Spine mask synthesis, schedule planning, staging into
;; the alternating bank (`slot = 0/1`), and Metal command tape encoding with GPU
;; execution of wave `k` on the serial command queue. Keeps at most 2 command
;; buffers in flight and guarantees zero staging-buffer races.
(def (oopp-run-prefill-chunks-async! prog enc (s32-all : :s32vector)
                                     (start-off : :fixnum) (chunks-in : :list)
                                     (total-pf : :fixnum) decode-piece-fn)
  (let ((chunks (if (oopp-prefill-enabled?) (oopp-split-tail-chunks chunks-in) chunks-in)))
    (if (null? chunks)
      0
      (let* ((max-cb   (apply max chunks))
           (nops     (gpu-prog-op-count prog))
           (hook?    (and (graph-tape-has-range-submit-hook? enc) (not (graph-tape-oopp-moe-hook enc))))
           (meta     (and (oopp-prefill-enabled?) (scan-gpu-prog-oopp-meta prog)))
           (elig?    (and meta (oopp-graph-meta-eligible? meta)))
           (tail-len (%clamp-int 256 64 1024))
           (cin      (make-s32vector max-cb 0))
           (cout     (make-s32vector max-cb -1))
           (st4      (make-u32vector 4 0))
           (pc-hook  (current-oopp-post-chunk-hook))
           (pc-win   (:- (current-oopp-post-chunk-tail-window) :fixnum))
           (dl-ms    (current-oopp-prefill-deadline-ms))
           (now-ms   (lambda () (fl* 1000.0 (:- (exact->inexact (host-clock-now-s)) :flonum))))
           (drain!   (lambda (tk)
                       (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) 0))))
      (gpu-prog-ensure-batch-capacity! prog max-cb)
      (let lp ((cs chunks) (rel 0) (in-flight -1) (if-c0 0) (if-cb 0) (slot 0))
        (if (null? cs)
          (let ((dr (drain! in-flight)))
            (gpu-prog-set-stage-slot! prog 0)
            (gpu-prog-release-tickets! prog)
            (cond
              ((not (= dr 0)) -41)
              (else
               (when (and pc-hook (> if-cb 0)) (pc-hook prog if-c0 if-cb total-pf))
               0)))
          (if (oopp-prefill-deadline-exceeded? dl-ms (now-ms))
            (begin
              (drain! in-flight)
              (gpu-prog-set-stage-slot! prog 0)
              (gpu-prog-release-tickets! prog)
              +oopp-prefill-rc-timeout+)
            (let* ((cb  (car cs))
                 (c0  (gpu-prog-pos prog))
                 (use-oopp? (and elig? (>= cb 64)
                                 (or (not (eq? (oopp-graph-meta-mode meta) 'pyramid-hc-gdn-moe))
                                     (and (graph-tape-oopp-moe-hook enc) #t)))))
            (do ((j 0 (+ j 1))) ((= j cb))
              (s32vector-set! cin j (s32vector-ref s32-all (+ start-off rel j))))
            (if use-oopp?
              (let-values (((spine n-sink n-tail n-spine)
                            (build-wave-protected-spine-mask! cin c0 cb total-pf decode-piece-fn)))
                (let* ((bulk?   (<= (+ c0 cb) (max 0 (- total-pf tail-len))))
                       (swa-lv? (and bulk? (> (+ c0 cb 1024) total-pf)))
                       (plan    (plan-oopp-wave meta cb n-sink n-tail n-spine #f bulk? swa-lv?)))
                  (if (eq? (oopp-wave-plan-mode plan) 'flat)
                    (let ((dr (drain! in-flight)))
                      (when (and (= dr 0) pc-hook (> if-cb 0)) (pc-hook prog if-c0 if-cb total-pf))
                      (gpu-prog-set-stage-slot! prog 0)
                      (if (not (= dr 0))
                        -42
                        (let* ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f))
                               (tk (if (= r0 0) (graph-tape-submit-range! enc 0 nops cb c0 0 0) -1))
                               (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                               (r2 (if (= r1 0) (gpu-prog-end-wave! prog cb 0 1 cout st4) -1)))
                          (cond
                            ((not (= r0 0)) -43)
                            ((< tk 0) -44)
                            ((not (= r1 0)) -45)
                            ((not (= r2 0)) -46)
                            (else
                             (when pc-hook (pc-hook prog c0 cb total-pf))
                             (lp (cdr cs) (+ rel cb) -1 0 0 0))))))
                    (begin
                      (when (or hook?
                                (oopp-post-chunk-sync-required? (and pc-hook #t) if-c0 if-cb total-pf pc-win))
                        (let ((dr0 (drain! in-flight)))
                          (when (not (= dr0 0)) (error "oopp-run-prefill-chunks-async!: prior ticket failed" dr0))
                          (when (and pc-hook (> if-cb 0)) (pc-hook prog if-c0 if-cb total-pf)))
                        (set! in-flight -1)
                        (set! if-cb 0)
                        (set! slot 0))
                      (gpu-prog-set-stage-slot! prog slot)
                      (let ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f)))
                        (if (not (= r0 0))
                          (begin (drain! in-flight) (gpu-prog-set-stage-slot! prog 0) -51)
                          (begin
                            (stage-oopp-wave-state! prog spine cb c0)
                            (let* ((tk  (parameterize ((current-oopp-active-tail-cap
                                                         (if (eq? (oopp-wave-plan-mode plan) 'flat) 0 n-tail)))
                                          (oopp-submit-prefill-wave! prog enc meta plan cb c0)))
                                   (py? (memq (oopp-wave-plan-mode plan) '(pyramid-moe pyramid-gdn-attn pyramid-hc-gdn-moe))))
                              (if (< tk 0)
                                (begin (drain! in-flight) (gpu-prog-set-stage-slot! prog 0) -52)
                                (let ((dr (drain! (if hook? tk in-flight))))
                                  (if (not (= dr 0))
                                    (begin (unless hook? (drain! tk)) (gpu-prog-set-stage-slot! prog 0) -53)
                                    (begin
                                      (when hook? (gpu-prog-release-tickets! prog))
                                      (when (and (not hook?)
                                                 (oopp-post-chunk-sync-required? (and pc-hook #t) if-c0 if-cb total-pf pc-win))
                                        (pc-hook prog if-c0 if-cb total-pf))
                                      (if py?
                                        (begin
                                          (gpu-prog-advance-oopp-pos! prog cb (oopp-wave-plan-layer-tokens plan))
                                          (%oopp-reset-expired-swa-kv-cursors! prog meta c0 cb total-pf))
                                        (gpu-prog-set-pos! prog (+ c0 cb)))
                                      (when (and hook? pc-hook) (pc-hook prog c0 cb total-pf))
                                      (lp (cdr cs) (+ rel cb)
                                          (if hook? -1 tk)
                                          (if hook? 0 c0)
                                          (if hook? 0 cb)
                                          (if hook? 0 (- 1 slot)))))))))))))))
              (let ((dr (drain! in-flight)))
                (when (and (= dr 0) pc-hook (> if-cb 0)) (pc-hook prog if-c0 if-cb total-pf))
                (gpu-prog-set-stage-slot! prog 0)
                (if (not (= dr 0))
                  -61
                  (let* ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f))
                         (tk (if (= r0 0) (graph-tape-submit-range! enc 0 nops cb c0 0 0) -1))
                         (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                         (r2 (if (= r1 0) (gpu-prog-end-wave! prog cb 0 1 cout st4) -1)))
                    (cond
                      ((not (= r0 0)) -62)
                      ((< tk 0) -63)
                      ((not (= r1 0)) -64)
                      ((not (= r2 0)) -65)
                      (else
                       (when pc-hook (pc-hook prog c0 cb total-pf))
                       (lp (cdr cs) (+ rel cb) -1 0 0 0)))))))))))))))
