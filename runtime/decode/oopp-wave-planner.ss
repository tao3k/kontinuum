;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 OOPP Pyramidal Compaction, Online Residual-Convergence Depth-Skip
;;; & Warmup-Safe Non-Spine Router-Mass Wave Planner
;;; (`runtime/decode/oopp-wave-planner.ss`, REQ-EMMU-76/82/83).
;;;
;;; Coordinates:
;;;   - `ConvergenceNoveltyPyramidPolicy.` (REQ-EMMU-82 monotonic layer schedule)
;;;   - `ConvergenceDepthSkipPolicy.`      (REQ-EMMU-76 bounded anti-drift skip)
;;;   - `SharedGateWarmupCompactPolicy.`   (REQ-EMMU-83 non-Spine router mass)
;;;   - Single-CB OOPP prefill wave emission over `graph-dispatch-encoder.ss`.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/oopp-prefill/conv-pyramid-gate-compact
                 ConvergenceNoveltyPyramidPolicy.
                 SharedGateWarmupCompactPolicy.
                 plan-conv-novelty-pyramid-schedule)
        (only-in :tao3k/kontinuum/runtime/oopp-prefill/convergence-skip-compact-act
                 ConvergenceDepthSkipPolicy.
                 CompactActivationPipePolicy.
                 plan-convergence-skip-compact-act)
        "device-program.ss"
        "graph-dispatch-spec.ss"
        "graph-dispatch-encoder.ss")

(export
  oopp-prefill-enabled?
  set-oopp-prefill-enabled!
  (struct-out oopp-layer-desc)
  (struct-out oopp-graph-meta)
  (struct-out oopp-wave-plan)
  scan-gpu-prog-oopp-meta
  build-wave-protected-spine-mask!
  plan-oopp-wave
  stage-oopp-wave-state!
  oopp-submit-prefill-wave!
  oopp-run-prefill-wave!)

(def *oopp-prefill-enabled*
  (not (string=? (getenv "KONT_OOPP_PREFILL" "1") "0")))

(def (oopp-prefill-enabled?)
  (and *oopp-prefill-enabled* (not (prefill-audit-exact?))))

(def (set-oopp-prefill-enabled! flag)
  (set! *oopp-prefill-enabled* (and flag #t)))

(def (%env-int-clamp name default lo hi)
  (let ((v (string->number (getenv name (number->string default)))))
    (if (and (fixnum? v) (>= v lo) (<= v hi))
      v
      (if (fixnum? v) (max lo (min hi v)) default))))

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
  ((eligible?         : :boolean)
   (mode              : :symbol)      ;; 'pyramid-moe | 'ffn-conv | 'none
   (n-layers          : :fixnum)
   (H                 : :fixnum)
   (b-x               : :fixnum)
   (layers            : :vector)      ;; vector of oopp-layer-desc
   (attn-layer-indices : :vector))    ;; vector: attn-op-ordinal -> layer-idx
  transparent: #t
  final: #t)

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

(def (scan-gpu-prog-oopp-meta prog)
  (or (gpu-prog-oopp-layer-meta prog)
      (let* ((nops (gpu-prog-op-count prog))
             (op   (make-u32vector 40 0))
             (read-k (lambda (i) (gpu-prog-read-op prog i op) (u32vector-ref op 0)))
             (none-meta (make-oopp-graph-meta #f 'none 0 0 -1 '#() '#())))
        (if (< nops 8)
          (begin (gpu-prog-set-oopp-layer-meta! prog none-meta '#()) none-meta)
          (let* ((k0  (read-k 0))
                 (b-x (u32vector-ref op 1))
                 (H   (u32vector-ref op 25))
                 (ns  (let ((v (u32vector-ref op 26))) (if (> v 0) v 1))))
            (if (or (not (= k0 +mg-op-embed+)) (> ns 1) (< H 64) (not (= (modulo H 64) 0)))
              (begin (gpu-prog-set-oopp-layer-meta! prog none-meta '#()) none-meta)
              (let lp ((i 1) (lidx 0) (layers-rev '()) (attn-rev '())
                       (has-rec? #f) (has-hc? #f) (has-par-moe? #f))
                (if (or has-hc? (>= (+ i 1) nops))
                  (let* ((layers (list->vector (reverse layers-rev)))
                         (nl     (vector-length layers))
                         (alidx  (list->vector (reverse attn-rev)))
                         (mode   (cond
                                   ((or has-hc? (< nl 4)) 'none)
                                   ((not has-rec?)        'pyramid-moe)
                                   ((not has-par-moe?)    'ffn-conv)
                                   (else                  'none)))
                         (meta   (make-oopp-graph-meta
                                   (not (eq? mode 'none)) mode nl H b-x layers alidx)))
                    (gpu-prog-set-oopp-layer-meta! prog meta alidx)
                    meta)
                  (let ((ki (read-k i)))
                    (cond
                      ((= ki +mg-op-hc-group-rmsnorm+)
                       (lp nops lidx layers-rev attn-rev has-rec? #t has-par-moe?))
                      ((and (= ki +mg-op-rmsnorm+)
                            (= (+ i 2) nops)
                            (= (read-k (+ i 1)) +mg-op-lm-head-argmax+))
                       (lp nops lidx layers-rev attn-rev has-rec? has-hc? has-par-moe?))
                      ((and (= ki +mg-op-rmsnorm+) (= (u32vector-ref op 1) b-x))
                       (let ((b-h (u32vector-ref op 2))
                             (eps-bits (u32vector-ref op 33)))
                         (let scan-a ((j (+ i 1)) (rec? #f) (saw-qkv? #f))
                           (if (>= j nops)
                             (lp nops lidx layers-rev attn-rev has-rec? #t has-par-moe?)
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
                                        (lp nops lidx layers-rev attn-rev has-rec? #t has-par-moe?)
                                        (lp next-i
                                            (+ lidx 1)
                                            (cons ld layers-rev)
                                            (if saw-qkv? (cons lidx attn-rev) attn-rev)
                                            (or has-rec? rec?)
                                            has-hc?
                                            (or has-par-moe? (oopp-layer-desc-is-par-moe? ld)))))))
                                 (else
                                  (scan-a (+ j 1)
                                          (or rec? (= kj +mg-op-gdn-recurrence+))
                                          (or saw-qkv? (= kj +mg-op-qkv-prep+))))))))))
                      (else
                       (lp (+ i 1) lidx layers-rev attn-rev has-rec? has-hc? has-par-moe?))))))))))))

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
         (tail-len (%env-int-clamp "KONT_OOPP_TAIL" 256 64 512))
         (tail-lo  (max 0 (- total-pf tail-len)))
         (n-sink   0)
         (n-tail   0)
         (n-spine  0)
         (tmp-u8   (and decode-piece-fn (make-u8vector 64 0))))
    ;; Pass 1: Attention Sinks & Local Tail (100% unconditional)
    (do ((b 0 (+ b 1))) ((= b cb))
      (let ((pos (+ c0 b)))
        (cond
          ((< pos 64)
           (u32vector-set! spine b 1)
           (set! n-sink (+ n-sink 1)))
          ((>= pos tail-lo)
           (u32vector-set! spine b 1)
           (set! n-tail (+ n-tail 1))))))
    ;; Pass 2: Structural AST / Delimiter Spine (bounded to preserve pyramid headroom)
    (let* ((base-pinned (+ n-sink n-tail))
           (max-extra   (max 0 (min (quotient cb 8)
                                    (- (quotient (* cb 3) 8) base-pinned)))))
      (when (> max-extra 0)
        (do ((b 0 (+ b 1))) ((or (= b cb) (>= n-spine max-extra)))
          (when (= (u32vector-ref spine b) 0)
            (let ((is-ast?
                    (if decode-piece-fn
                      (let ((len (decode-piece-fn (s32vector-ref toks-s32 b) tmp-u8)))
                        (and (> len 0) (%structural-piece-bytes? tmp-u8 len)))
                      (= (modulo b 16) 0))))
              (when is-ast?
                (u32vector-set! spine b 1)
                (set! n-spine (+ n-spine 1))))))))
    (values spine n-sink n-tail n-spine)))

;; ---------------------------------------------------------------------------
;; 3. Formal Plane-2 Schedule Synthesis (`REQ-EMMU-76/82/83`)
;; ---------------------------------------------------------------------------
(def (plan-oopp-wave (meta : oopp-graph-meta)
                     (cb : :fixnum)
                     (n-sink : :fixnum)
                     (n-tail : :fixnum)
                     (n-spine : :fixnum)
                     (audit-exact? : :boolean))
  (let ((nl (oopp-graph-meta-n-layers meta))
        (H  (oopp-graph-meta-H meta))
        (m  (oopp-graph-meta-mode meta)))
    (if (or audit-exact? (not (oopp-graph-meta-eligible? meta)) (< cb 64))
      (make-oopp-wave-plan 'flat cb (make-vector nl cb) 0 cb 0 0 (f32->u32-bits 1.0) 8 0)
      (let* ((py?         (eq? m 'pyramid-moe))
             (def-warm    (if py? 6 4))
             (def-ret     (if py? 2500 3750))
             (def-plat    (if py? 50 55))
             (def-stk     (if py? 2 1))
             (warmup      (min (- nl 1) (%env-int-clamp "KONT_OOPP_WARMUP" def-warm 1 8)))
             (ret-bps     (%env-int-clamp "KONT_OOPP_RET_BPS" def-ret 2500 10000))
             (conv-bps    (%env-int-clamp "KONT_OOPP_CONV_TAU_BPS" 3000 0 5000))
             (mass-bps    (%env-int-clamp "KONT_OOPP_MASS_BPS" 8200 8000 10000))
             (max-streak  (%env-int-clamp "KONT_OOPP_MAX_STREAK" def-stk 1 3))
             (k-floor     (%env-int-clamp "KONT_OOPP_K_FLOOR" 4 4 8))
             (align-q     64)
             ;; Plateau horizon: reach terminal retention by `plat-end`, keep deep layers compact
             (plat-pct    (%env-int-clamp "KONT_OOPP_PLATEAU_PCT" def-plat 25 100))
             (plat-end    (max (+ warmup 1) (min nl (quotient (* nl plat-pct) 100))))
             (pmask       (let lp ((l warmup) (acc 0))
                            (if (>= l plat-end) acc
                              (lp (+ l 1) (bitwise-ior acc (arithmetic-shift 1 l))))))
             (sched       (plan-conv-novelty-pyramid-schedule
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
;; 4. UMA `MgOoppState` Staging (`32 KiB`, slot 8)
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
    (gpu-prog-write-u32! prog sbuf 4096  oidx      cb)
    (gpu-prog-write-u32! prog sbuf 8192  opos      cb)
    (gpu-prog-write-f32! prog sbuf 16384 cscr      cb)
    (gpu-prog-write-u32! prog sbuf 20480 cstk      cb)))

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
         (lkv      (gpu-prog-layer-kv-pos prog))
         (zero-f   (f32->u32-bits 0.0)))
    (graph-tape-begin-oopp-wave! enc)
    ;; Op 0: Token Embedding at full `cb`
    (graph-tape-encode-oopp-op! enc 0 cb c0 #f #f)
    (cond
      ((eq? mode 'pyramid-moe)
       (let ((cur-B cb))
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
               (let ((r-imms (and (= op-i rop) (>= cur-B 33)
                                  (list (if warm? zero-f tau-bits)
                                        m-bits k-flr max-stk (if warm? 0 1)))))
                 (graph-tape-encode-oopp-op! enc op-i cur-B kv-p0 #t r-imms)))))))
      ((eq? mode 'ffn-conv)
       (do ((l 0 (+ l 1))) ((= l nl))
         (let* ((ld     (vector-ref layers l))
                (ffn-B  (vector-ref lt-vec l))
                (b-h    (oopp-layer-desc-b-h ld))
                (b-o    (oopp-layer-desc-b-o ld))
                (ares   (oopp-layer-desc-attn-res-op ld))
                (fnorm  (oopp-layer-desc-ffn-norm-op ld))
                (fglu   (oopp-layer-desc-ffn-glu-op ld))
                (fdown  (oopp-layer-desc-ffn-down-op ld))
                (fres   (oopp-layer-desc-ffn-res-op ld))
                (compact-ffn? (and (< ffn-B cb) (>= fnorm 0) (>= fglu 0) (>= fdown 0) (>= fres 0))))
           ;; GDN / Attention runs at 100% full `cb` (`S_t` and KV completely lossless!)
           (do ((op-i (oopp-layer-desc-start-op ld) (+ op-i 1)))
               ((> op-i ares))
             (when (= op-i ares)
               (graph-tape-emit-oopp-tg! enc "mg_conv_novelty_eval_b" cb 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8))
                                         `((3 ,H))))
             (graph-tape-encode-oopp-op! enc op-i cb c0 #f #f))
           (if compact-ffn?
             (begin
               (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                         '((0 rt 8))
                                         `((1 ,cb) (2 ,ffn-B) (3 1) (4 ,max-stk)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" ffn-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8))
                                         `((3 ,H)))
               ;; FFN RMSNorm reads compacted `b-o` -> `b-h` (preserving `b-x` intact!)
               (graph-tape-encode-oopp-rmsnorm-override! enc fnorm b-o ffn-B)
               (graph-tape-encode-oopp-op! enc fglu  ffn-B c0 #f #f)
               (graph-tape-encode-oopp-op! enc fdown ffn-B c0 #f #f)
               (graph-tape-emit-oopp-tg! enc "mg_oopp_scatter_add_rows_b" ffn-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8) (3 scratch ,b-o))
                                         `((4 ,H) (5 ,zero-f) (6 0))))
             (do ((op-i (+ ares 1) (+ op-i 1)))
                 ((= op-i (oopp-layer-desc-end-op ld)))
               (graph-tape-encode-oopp-op! enc op-i cb c0 #f #f)))))))
    (graph-tape-submit-oopp-wave! enc)))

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
          (let ((plan (plan-oopp-wave meta cb n-sink n-tail n-spine #f)))
            (if (eq? (oopp-wave-plan-mode plan) 'flat)
              'flat
              (let ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f)))
                (if (not (= r0 0))
                  -4
                  (begin
                    (stage-oopp-wave-state! prog spine cb c0)
                    (let* ((tk (oopp-submit-prefill-wave! prog enc meta plan cb c0))
                           (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                           (py? (eq? (oopp-wave-plan-mode plan) 'pyramid-moe))
                           (r2 (if (= r1 0) (gpu-prog-end-wave! prog cb 0 (if py? 0 1) cout st4) -1)))
                      (if (not (= r2 0))
                        -4
                        (begin
                          (when py?
                            (gpu-prog-advance-oopp-pos! prog cb (oopp-wave-plan-layer-tokens plan)))
                          0)))))))))))))
