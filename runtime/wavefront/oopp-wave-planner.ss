;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 OOPP Pyramidal Compaction, Online Residual-Convergence Depth-Skip
;;; & Warmup-Safe Non-Spine Router-Mass Wave Planner Facade
;;; (`runtime/wavefront/oopp-wave-planner.ss`).
;;;
;;; Composes `oopp-wave-planner-core.ss` (policies, schedule synthesis, staging,
;;; tail-chunk splitting) with single-CB OOPP wave emission and async N=2 execution.

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 causal-padded-prefill-width
                 dflash-causal-padded-tap-rows)
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-spec.ss"
        "graph-dispatch-encoder.ss"
        "oopp-graph-scanner.ss"
        "oopp-wave-planner-core.ss"
        "wavefront-dispatch-mop.ss")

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
  oopp-submit-prefill-wave!
  oopp-run-prefill-wave!
  oopp-split-tail-chunks
  oopp-run-prefill-chunks-async!)

;; ---------------------------------------------------------------------------
;; 1. Single-CB OOPP Wave Encoder & Submitter (Superstage + Concurrent-DAG)
;; ---------------------------------------------------------------------------

;; Encode a contiguous OOPP layer range `[lo, hi)` through `graph-tape-encode-oopp-range!`
;; (activating SuperstageFusionRewriter + exact DAG node recording), stopping cleanly at
;; `ares` (to inject `mg_conv_novelty_eval_b` immediately before `ares`) and at any op
;; intercepted by an optional `oopp-moe-hook` (`omh`).
(def (%oopp-encode-layer-span! enc (l : :fixnum) (lo : :fixnum) (hi : :fixnum)
                               (ares : :fixnum) (nov-x : :fixnum) (b-o : :fixnum) (H : :fixnum)
                               (cur-B : :fixnum) (kv-p0 : :fixnum) omh)
  (def (emit-novelty!)
    (graph-tape-emit-oopp-tg! enc "mg_conv_novelty_eval_b" cur-B 1 256
                              `((0 scratch ,nov-x) (1 scratch ,b-o) (2 rt 8)) `((3 ,H))))
  (cond
    ((and (fx>= ares lo) (fx< ares hi))
     (graph-tape-encode-oopp-range! enc lo ares cur-B kv-p0 #t omh l)
     (emit-novelty!)
     (graph-tape-encode-oopp-range! enc ares hi cur-B kv-p0 #t omh l))
    (else
     (graph-tape-encode-oopp-range! enc lo hi cur-B kv-p0 #t omh l))))

(def (oopp-submit-prefill-wave! prog enc (meta : oopp-graph-meta) (plan : oopp-wave-plan)
                                (cb : :fixnum) (c0 : :fixnum))
  (let* ((mode     (oopp-wave-plan-mode plan))
         (layers   (oopp-graph-meta-layers meta))
         (nl       (oopp-graph-meta-n-layers meta))
         (H        (oopp-graph-meta-H meta))
         (b-x      (oopp-graph-meta-b-x meta))
         (lt-vec   (oopp-wave-plan-layer-tokens plan))
         (warmup   (oopp-wave-plan-warmup-layers plan))
         (max-stk  (oopp-wave-plan-max-streak plan))
         (lkv      (gpu-prog-layer-emuu-kv-pos prog))
         (zero-f   (f32->u32-bits 0.0)))
    (graph-tape-begin-oopp-wave! enc)
    (let ((l0-start (if (fx> nl 0) (oopp-layer-desc-start-op (vector-ref layers 0)) 1)))
      (graph-tape-encode-oopp-range! enc 0 l0-start cb c0 #f))
    (cond
      ((and (memq mode '(pyramid-moe pyramid-gdn-attn pyramid-hc-gdn-moe))
            (graph-tape-has-range-submit-hook? enc)
            (not (and (memq mode '(pyramid-moe pyramid-hc-gdn-moe))
                      (graph-tape-oopp-moe-hook enc))))
       (let ((hc?      (eq? mode 'pyramid-hc-gdn-moe))
             (h-stream (* (oopp-graph-meta-n-streams meta) H))
             (b-hc-tmp (oopp-graph-meta-b-hc-tmp meta)))
         (let lp ((l 0) (cur-B cb) (prev-tk -1))
           (if (= l nl)
             prev-tk
             (let* ((ld      (vector-ref layers l))
                    (tgt-B   (vector-ref lt-vec l))
                    (kv-p0   (u32vector-ref lkv l))
                    (b-o     (oopp-layer-desc-b-o ld))
                    (c-tmp   (if hc? b-hc-tmp b-o))
                    (c-dim   (if hc? h-stream H))
                    (nov-x   (if hc? (oopp-layer-desc-b-h ld) b-x))
                    (ares    (oopp-layer-desc-attn-res-op ld))
                    (rop     (oopp-layer-desc-router-op ld))
                    (end-i   (oopp-layer-desc-end-op ld))
                    (pre-end (if (>= rop 0) rop end-i)))
               (when (> l 0) (graph-tape-begin-oopp-wave! enc))
               (when (< tgt-B cur-B)
                 (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                           '((0 rt 8)) `((1 ,cur-B) (2 ,tgt-B) (3 0) (4 0)))
                 (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" tgt-B 1 256
                                           `((0 scratch ,b-x) (1 scratch ,c-tmp) (2 rt 8)) `((3 ,c-dim)))
                 (graph-tape-emit-oopp-tg! enc "mg_oopp_copy_rows_b" tgt-B 1 256
                                           `((0 scratch ,c-tmp) (1 scratch ,b-x)) `((2 ,c-dim)))
                 (set! cur-B tgt-B))
               (%oopp-encode-layer-span! enc l (oopp-layer-desc-start-op ld) pre-end
                                         ares nov-x b-o H cur-B kv-p0 #f)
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
                       (lp (+ l 1) cur-B tk-pre))))))))))
      ((eq? mode 'pyramid-moe)
       (let ((cur-B cb) (omh (graph-tape-oopp-moe-hook enc)))
         (do ((l 0 (+ l 1))) ((= l nl))
           (let* ((ld    (vector-ref layers l))
                  (tgt-B (vector-ref lt-vec l))
                  (kv-p0 (u32vector-ref lkv l))
                  (b-o   (oopp-layer-desc-b-o ld))
                  (ares  (oopp-layer-desc-attn-res-op ld)))
             (when (< tgt-B cur-B)
               (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                         '((0 rt 8)) `((1 ,cur-B) (2 ,tgt-B) (3 0) (4 0)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-o) (2 rt 8)) `((3 ,H)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_copy_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-o) (1 scratch ,b-x)) `((2 ,H)))
               (set! cur-B tgt-B))
             (%oopp-encode-layer-span! enc l (oopp-layer-desc-start-op ld) (oopp-layer-desc-end-op ld)
                                       ares b-x b-o H cur-B kv-p0 omh)))
         (graph-tape-submit-oopp-wave! enc)))
      ((eq? mode 'pyramid-hc-gdn-moe)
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
                  (ares  (oopp-layer-desc-attn-res-op ld)))
             (when (< tgt-B cur-B)
               (graph-tape-emit-oopp-tg! enc "mg_oopp_pyramid_rank_b" 1 1 256
                                         '((0 rt 8)) `((1 ,cur-B) (2 ,tgt-B) (3 0) (4 0)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_compact_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-x) (1 scratch ,b-tmp) (2 rt 8)) `((3 ,h-stream)))
               (graph-tape-emit-oopp-tg! enc "mg_oopp_copy_rows_b" tgt-B 1 256
                                         `((0 scratch ,b-tmp) (1 scratch ,b-x)) `((2 ,h-stream)))
               (set! cur-B tgt-B))
             (%oopp-encode-layer-span! enc l (oopp-layer-desc-start-op ld) (oopp-layer-desc-end-op ld)
                                       ares b-h b-o H cur-B kv-p0 omh)))
         (graph-tape-submit-oopp-wave! enc)))
      ((eq? mode 'pyramid-gdn-attn)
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
             (if warm-c?
               (begin
                 (%oopp-encode-layer-span! enc l (oopp-layer-desc-start-op ld) (fx+ ares 1)
                                           ares b-x b-o H cur-B kv-p0 #f)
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
               (%oopp-encode-layer-span! enc l (oopp-layer-desc-start-op ld) (oopp-layer-desc-end-op ld)
                                         ares b-x b-o H cur-B kv-p0 #f))))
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

;; ---------------------------------------------------------------------------
;; 2. High-Level Single-Wave & Async Double-Buffered `N=2` Prefill Executors
;; ---------------------------------------------------------------------------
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
          (let* ((tail-len (%oopp-clamp-int 256 64 1024))
                 (bulk?    (<= (+ c0 cb) (max 0 (- total-pf tail-len))))
                 (swa-lv?  (and bulk? (> (+ c0 cb 1024) total-pf)))
                 (plan     (plan-oopp-wave meta cb n-sink n-tail n-spine #f bulk? swa-lv?)))
            (if (or (eq? (oopp-wave-plan-mode plan) 'flat)
                    (and (eq? (oopp-wave-plan-mode plan) 'pyramid-hc-gdn-moe)
                         (eq? (oopp-hc-gdn-moe-exec-path
                                (and (graph-tape-oopp-moe-hook enc) #t)
                                (graph-tape-has-range-submit-hook? enc)
                                (oopp-graph-meta-b-hc-tmp meta))
                              'flat)))
              'flat
              (let ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f)))
                (if (not (= r0 0))
                  -4
                  (begin
                    (stage-oopp-wave-state! prog spine cb c0)
                    (let* ((tk (oopp-submit-prefill-wave! prog enc meta plan cb c0))
                           (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                           (_rl (when (and (>= tk 0)
                                           (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0))
                                  (gpu-prog-release-tickets! prog)))
                           (py? (memq (oopp-wave-plan-mode plan) '(pyramid-moe pyramid-gdn-attn pyramid-hc-gdn-moe)))
                           (r2 (if (= r1 0) (gpu-prog-end-wave! prog cb 0 (if py? 0 1) cout st4) -1)))
                      (if (not (= r2 0))
                        -4
                        (begin
                          (when py?
                            (gpu-prog-advance-oopp-pos! prog cb (oopp-wave-plan-layer-tokens plan))
                            (%oopp-reset-expired-swa-kv-cursors! prog meta c0 cb total-pf))
                          0)))))))))))))

(def (oopp-run-prefill-chunks-async! prog enc (s32-all : :s32vector)
                                     (start-off : :fixnum) (chunks-in : :list)
                                     (total-pf : :fixnum) decode-piece-fn)
  (let* ((hook?  (and (graph-tape-has-range-submit-hook? enc) (not (graph-tape-oopp-moe-hook enc))))
         (chunks (if (oopp-prefill-enabled?) (oopp-split-tail-chunks chunks-in (not hook?)) chunks-in)))
    (if (null? chunks)
      0
      (let* ((has-rec?   (and (gpu-prog-has-recurrent? prog) #t))
             (has-ple?   (and (gpu-prog-has-ple? prog) #t))
             (ple-async? (or (not has-ple?) (pair? (gpu-prog-ple-slot-pair prog))))
             (max-cb   (apply max (map (lambda (c) (causal-padded-prefill-width has-rec? #t c)) chunks)))
             (nops     (gpu-prog-op-count prog))
             (meta     (and (oopp-prefill-enabled?) (scan-gpu-prog-oopp-meta prog)))
             (elig?    (and meta (oopp-graph-meta-eligible? meta)))
             (tail-len (%oopp-clamp-int 256 64 1024))
             (cin      (make-s32vector max-cb 0))
             (cout     (make-s32vector max-cb -1))
             (pc-hook  (current-oopp-post-chunk-hook))
             (pc-win   (:- (current-oopp-post-chunk-tail-window) :fixnum))
             (dl-ms    (current-oopp-prefill-deadline-ms))
             (now-ms   (lambda () (fl* 1000.0 (:- (exact->inexact (host-clock-now-s)) :flonum))))
             (drain!   (lambda (tk) (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) 0)))
             (live-tk  -1)
             (unrel-tks 0)
             (quiesce-if-watermark!
               (lambda (cur-inf cur-c0 cur-cb)
                 (if (wavefront-watermark-quiesce-needed?/fast QuiescentWatermarkWavePolicy. unrel-tks)
                   (let ((dr0 (drain! cur-inf)))
                     (set! live-tk -1)
                     (when (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0)
                       (gpu-prog-release-tickets! prog)
                       (set! unrel-tks 0))
                     (when (not (= dr0 0))
                       (error "oopp-run-prefill-chunks-async!: watermark drain failed" dr0))
                     (when (and pc-hook (> cur-cb 0)) (pc-hook prog cur-c0 cur-cb total-pf))
                     #t)
                   #f))))
        (gpu-prog-ensure-batch-capacity! prog max-cb)
        ;; Helper for 2-slot double-buffered async flat/dense chunk submission (`stage-slot 0 <-> 1`):
        ;; overlaps next chunk's host staging, PLE gather, & tape patching behind `in-flight`
        ;; GPU execution whenever `(not hook?)`, `ple-async?`, and `exec-b == cb`.
        (unwind-protect
          (let lp ((cs chunks) (rel 0) (in-flight -1) (if-c0 0) (if-cb 0) (slot 0))
            (set! live-tk in-flight)
            (if (null? cs)
              (let ((dr (drain! in-flight)))
                (set! live-tk -1)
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
                  (set! live-tk -1)
                  (gpu-prog-set-stage-slot! prog 0)
                  (gpu-prog-release-tickets! prog)
                  +oopp-prefill-rc-timeout+)
                (let* ((cb  (car cs))
                       (c0  (gpu-prog-pos prog))
                       (use-oopp? (and elig? (>= cb 64)
                                       (or (not (eq? (oopp-graph-meta-mode meta) 'pyramid-hc-gdn-moe))
                                           (not (eq? (oopp-hc-gdn-moe-exec-path
                                                       (and (graph-tape-oopp-moe-hook enc) #t)
                                                       (graph-tape-has-range-submit-hook? enc)
                                                       (oopp-graph-meta-b-hc-tmp meta))
                                                     'flat)))))
                       (run-flat!
                         (lambda (exec-b err-base)
                           ;; `run-flat!` dispatches through `graph-tape-submit-range!`, which invokes
                           ;; any installed `range-submit-hook` (including MoE slab drivers that manage
                           ;; and retire their own tickets even when `oopp-moe-hook` is also set).
                           ;; Only overlap 2-slot async flat chunks when NO `range-submit-hook` is active!
                           (let ((async-flat? (and (not (graph-tape-has-range-submit-hook? enc))
                                                   ple-async?
                                                   (= exec-b cb))))
                             (if async-flat?
                               (begin
                                 (when (quiesce-if-watermark! in-flight if-c0 if-cb)
                                   (set! in-flight -1)
                                   (set! if-cb 0)
                                   (set! slot 0))
                                 (when (oopp-post-chunk-sync-required? (and pc-hook #t) if-c0 if-cb total-pf pc-win)
                                   (let ((dr0 (drain! in-flight)))
                                     (set! live-tk -1)
                                     (when (not (= dr0 0))
                                       (error "oopp-run-prefill-chunks-async!: prior ticket failed" dr0))
                                     (when (and pc-hook (> if-cb 0)) (pc-hook prog if-c0 if-cb total-pf)))
                                   (set! in-flight -1)
                                   (set! if-cb 0)
                                   (set! slot 0))
                                 (gpu-prog-set-stage-slot! prog slot)
                                 (let ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f)))
                                   (if (not (= r0 0))
                                     (begin (drain! in-flight) (set! live-tk -1) (gpu-prog-set-stage-slot! prog 0) (- err-base 1))
                                     (let ((tk (graph-tape-submit-range! enc 0 nops cb c0 0 0)))
                                       (if (< tk 0)
                                         (begin (drain! in-flight) (set! live-tk -1) (gpu-prog-set-stage-slot! prog 0) (- err-base 2))
                                         (let ((dr (begin (set! live-tk tk) (set! unrel-tks (fx+ unrel-tks 1)) (drain! in-flight))))
                                           (if (not (= dr 0))
                                             (begin (drain! tk) (set! live-tk -1) (gpu-prog-set-stage-slot! prog 0) (- err-base 3))
                                             (let ((r2 (gpu-prog-end-wave! prog cb 0 1 cout #f)))
                                               (if (not (= r2 0))
                                                 (begin (drain! tk) (set! live-tk -1) (gpu-prog-set-stage-slot! prog 0) (- err-base 4))
                                                 (begin
                                                   (when (and pc-hook (> if-cb 0)
                                                              (oopp-post-chunk-sync-required? #t if-c0 if-cb total-pf pc-win))
                                                     (pc-hook prog if-c0 if-cb total-pf))
                                                   (lp (cdr cs) (+ rel cb) tk c0 cb (- 1 slot))))))))))))
                               (let ((dr (drain! in-flight)))
                                 (set! live-tk -1)
                                 (when (and (= dr 0) pc-hook (> if-cb 0)) (pc-hook prog if-c0 if-cb total-pf))
                                 (gpu-prog-set-stage-slot! prog 0)
                                 (if (not (= dr 0))
                                   err-base
                                   (let* ((r0 (gpu-prog-begin-wave! prog cin exec-b 0 #f))
                                          (tk (if (= r0 0) (graph-tape-submit-range! enc 0 nops exec-b c0 0 0) -1))
                                          (r1 (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1))
                                          (r2 (if (= r1 0) (gpu-prog-end-wave! prog exec-b 0 1 cout #f) -1)))
                                     (cond
                                       ((not (= r0 0)) (- err-base 1))
                                       ((< tk 0) (- err-base 2))
                                       ((not (= r1 0)) (- err-base 3))
                                       ((not (= r2 0)) (- err-base 4))
                                       (else
                                        (when (fx> exec-b cb)
                                          (gpu-prog-set-pos! prog (+ c0 cb)))
                                        (when pc-hook
                                          (pc-hook prog c0
                                                   (if (fx> exec-b cb) (dflash-causal-padded-tap-rows cb exec-b) cb)
                                                   total-pf))
                                        (lp (cdr cs) (+ rel cb) -1 0 0 0)))))))))))
                  (do ((j 0 (+ j 1))) ((= j cb))
                    (s32vector-set! cin j (s32vector-ref s32-all (+ start-off rel j))))
                  (if use-oopp?
                    (let-values (((spine n-sink n-tail n-spine)
                                  (build-wave-protected-spine-mask! cin c0 cb total-pf decode-piece-fn)))
                      (let* ((bulk?   (<= (+ c0 cb) (max 0 (- total-pf tail-len))))
                             (swa-lv? (and bulk? (> (+ c0 cb 1024) total-pf)))
                             (plan    (plan-oopp-wave meta cb n-sink n-tail n-spine #f bulk? swa-lv?)))
                        (if (eq? (oopp-wave-plan-mode plan) 'flat)
                          (run-flat! cb -42)
                          (begin
                            (when (quiesce-if-watermark! in-flight if-c0 if-cb)
                              (set! in-flight -1)
                              (set! if-cb 0)
                              (set! slot 0))
                            (when (or hook?
                                      (not ple-async?)
                                      (oopp-post-chunk-sync-required? (and pc-hook #t) if-c0 if-cb total-pf pc-win))
                              (let ((dr0 (drain! in-flight)))
                                (set! live-tk -1)
                                (when (not (= dr0 0)) (error "oopp-run-prefill-chunks-async!: prior ticket failed" dr0))
                                (when (and pc-hook (> if-cb 0)) (pc-hook prog if-c0 if-cb total-pf)))
                              (set! in-flight -1)
                              (set! if-cb 0)
                              (set! slot 0))
                            (gpu-prog-set-stage-slot! prog slot)
                            (let ((r0 (gpu-prog-begin-wave! prog cin cb 0 #f)))
                              (if (not (= r0 0))
                                (begin (drain! in-flight) (set! live-tk -1) (gpu-prog-set-stage-slot! prog 0) -51)
                                (begin
                                  (stage-oopp-wave-state! prog spine cb c0)
                                  (let* ((tk  (parameterize ((current-oopp-active-tail-cap
                                                               (if (eq? (oopp-wave-plan-mode plan) 'flat) 0 n-tail)))
                                                (oopp-submit-prefill-wave! prog enc meta plan cb c0)))
                                         (py? (memq (oopp-wave-plan-mode plan) '(pyramid-moe pyramid-gdn-attn pyramid-hc-gdn-moe))))
                                    (if (< tk 0)
                                      (begin (drain! in-flight) (set! live-tk -1) (gpu-prog-set-stage-slot! prog 0) -52)
                                      (let* ((_st (begin (set! live-tk (if hook? -1 tk))
                                                         (set! unrel-tks (fx+ unrel-tks 1))))
                                             (dr  (drain! (if hook? tk in-flight))))
                                        (if (not (= dr 0))
                                          (begin (unless hook? (drain! tk)) (set! live-tk -1) (gpu-prog-set-stage-slot! prog 0) -53)
                                          (begin
                                            (when (and hook?
                                                       (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0))
                                              (gpu-prog-release-tickets! prog)
                                              (set! unrel-tks 0))
                                            (when (and (not hook?)
                                                       (oopp-post-chunk-sync-required? (and pc-hook #t) if-c0 if-cb total-pf pc-win))
                                              (pc-hook prog if-c0 if-cb total-pf))
                                            (when has-ple? (gpu-prog-advance-ple-host! prog))
                                            (if py?
                                              (begin
                                                (gpu-prog-advance-oopp-pos! prog cb (oopp-wave-plan-layer-tokens plan))
                                                (%oopp-reset-expired-swa-kv-cursors! prog meta c0 cb total-pf))
                                              (gpu-prog-set-pos! prog (+ c0 cb)))
                                            (when (and hook? pc-hook) (pc-hook prog c0 cb total-pf))
                                            (lp (cdr cs) (+ rel cb)
                                                (if (or hook? (not ple-async?)) -1 tk)
                                                (if (or hook? (not ple-async?)) 0 c0)
                                                (if (or hook? (not ple-async?)) 0 cb)
                                                (if (or hook? (not ple-async?)) 0 (- 1 slot)))))))))))))))
                    (let* ((pad-w  (causal-padded-prefill-width has-rec? #t cb))
                           (exec-b (if (and (fx> pad-w cb) (fx<= pad-w max-cb)) pad-w cb)))
                      (when (fx> exec-b cb)
                        (let ((last-t (s32vector-ref cin (fx- cb 1))))
                          (do ((j cb (fx+ j 1))) ((fx>= j exec-b))
                            (s32vector-set! cin j last-t))))
                      (run-flat! exec-b -61)))))))
          (let ((rem live-tk))
            (set! live-tk -1)
            (when (>= rem 0) (drain! rem))
            (gpu-prog-set-stage-slot! prog 0)
            (gpu-prog-release-tickets! prog)))))))
