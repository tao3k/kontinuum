;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; [LEGACY — SUPERSEDED BY 1-LAYER EAGLE-3 + POO ROLLOUT TOPOLOGY ALGEBRA (54.02)]
;;; Replaced by `runtime/decode/eagle-keg3-codec.ss`,
;;; `runtime/decode/eagle-tree-draft-engine.ss`, and
;;; `std/algorithms/entropy-tree-governor.ss`. Zero production runtime callers;
;;; retained only for historical PBT coverage pending final retirement.
;;;
;;; Runtime Decode Driver for Wait-Free Double-Buffered Shadow Draft Head,
;;; Live GPU Hidden-State Sketching, and Spine-First MoE MTP Tree Shaping
;;; (`runtime/decode/shadow-draft-mtp-driver.ss`).
;;;
;;; Architectural invariants:
;;;   - Pure-Scheme POO runtime module (`ZERO C/FFI`, `ZERO server/` imports,
;;;     `ZERO c-ast/gpu-dsl`, `ZERO raw mutex lock/unlock`).
;;;   - Automatically discovers pre-LM-head hidden state buffer and sparse MoE
;;;     topology directly from any compiled `gpu-program` (model-blind across
;;;     dense GDN, hybrid MoE, and GeGLU backbones).
;;;   - Unconditionally preserves exact zero-ULP target verification: the shadow
;;;     draft head and spine-first shaper ONLY propose candidate token trees;
;;;     target GPU verification governs every committed token.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/shadow-draft-head
        "device-program.ss")

(export
  (struct-out graph-hidden-probe)
  (struct-out shadow-draft-mtp-driver)
  discover-graph-hidden-probe
  graph-hidden-probe-read-sketch!
  create-shadow-draft-mtp-driver
  shadow-draft-driver-reset!
  shadow-draft-driver-propose-spine
  shadow-draft-driver-shape-tree!
  shadow-draft-driver-observe-wave!
  shadow-draft-driver-flush!
  shadow-draft-driver-close!
  shadow-draft-driver-telemetry
  ShadowDraftMtpDriver.)

;; Model-blind metadata discovered from a compiled `gpu-program`.
(defstruct graph-hidden-probe
  (prog
   (hidden-buf-id : :fixnum)
   (hidden-dim    : :fixnum)
   (vocab-size    : :fixnum)
   (is-moe?       : :boolean)
   (moe-top-k     : :fixnum)
   (moe-n-experts : :fixnum)
   (scratch-h     : :f32vector))
  transparent: #t
  final: #t)

;; Inspect a compiled `gpu-program` to locate its pre-LM-head hidden buffer `b_x`
;; and detect sparse MoE router topology (`+mg-op-router-topk+`).
(def (discover-graph-hidden-probe prog)
  (if (not prog)
    #f
    (let ((n-ops (gpu-prog-op-count prog))
          (meta  (make-u32vector 40 0)))
      (let lp ((i 0) (hid-buf -1) (hdim 0) (vsz 0) (moe? #f) (tk 1) (ne 1))
        (if (fx>= i n-ops)
          (if (and (fx>= hid-buf 0) (fx> hdim 0))
            (make-graph-hidden-probe
              prog hid-buf hdim vsz moe? tk ne (make-f32vector hdim 0.0))
            #f)
          (begin
            (gpu-prog-read-op prog i meta)
            (let ((k (u32vector-ref meta 0)))
              (cond
                ((fx= k +mg-op-lm-head-argmax+)
                 (lp (fx+ i 1)
                     (u32vector-ref meta 1)
                     (u32vector-ref meta 26)
                     (u32vector-ref meta 25)
                     moe? tk ne))
                ((fx= k +mg-op-router-topk+)
                 (lp (fx+ i 1)
                     hid-buf hdim vsz
                     #t
                     (fxmax 1 (u32vector-ref meta 27))
                     (fxmax 1 (u32vector-ref meta 26))))
                (else
                 (lp (fx+ i 1) hid-buf hdim vsz moe? tk ne))))))))))

;; Read row `slot-idx` of the pre-LM-head GPU hidden buffer and sketch into `out-f64`.
(def (graph-hidden-probe-read-sketch! (probe : graph-hidden-probe)
                                      (slot-idx : :fixnum)
                                      (out-f64 : :f64vector))
  => :boolean
  (let* ((prog (graph-hidden-probe-prog probe))
         (bid  (graph-hidden-probe-hidden-buf-id probe))
         (hdim (graph-hidden-probe-hidden-dim probe))
         (buf  (graph-hidden-probe-scratch-h probe))
         (d    (f64vector-length out-f64))
         (off  (fx* (fxmax 0 slot-idx) (fx* hdim 4))))
    (let ((rc (gpu-prog-read-f32! prog bid off buf hdim)))
      (if (fx= rc 0)
        (begin
          (latent-sketch-hidden-slice-into! buf 0 hdim out-f64 d)
          #t)
        #f))))

(defstruct shadow-draft-mtp-driver
  ((head          : shadow-draft-head)
   (shaper        : moe-spine-shaper)
   probe
   (sketch-buf    : :f64vector)
   (has-sketch?   : :boolean)
   (prev-tok      : :fixnum)
   (cur-tok       : :fixnum)
   (async-distill? : :boolean)
   (enforce-quota? : :boolean)
   (enable-shadow-propose? : :boolean)
   (min-active-gen : :fixnum)
   (waves-observed : :fixnum))
  final: #t)

(def (create-shadow-draft-mtp-driver (prog #f)
                                   (latent-dim : :fixnum := +shadow-draft-default-dim+)
                                   (active-cap : :fixnum := +shadow-draft-default-cap+)
                                   (bg-uma-pct : :fixnum := +shadow-draft-max-bg-uma-pct+)
                                   (union-budget : :fixnum := +moe-spine-default-union-budget+)
                                   (max-spine-depth : :fixnum := 4)
                                   (max-fork-width : :fixnum := +moe-spine-default-max-fork+)
                                   (baseline-b1-ms : :flonum := 16.0)
                                   (is-moe-override #f)
                                   (top-k-override #f)
                                   (n-experts-override #f)
                                   (async-distill? : :boolean := #t)
                                   (enforce-quota? : :boolean := #t)
                                   (enable-shadow-propose? : :boolean := #t)
                                   (min-active-gen : :fixnum := 1)
                                   (auto-publish-every : :fixnum := 8))
  (let* ((probe (discover-graph-hidden-probe prog))
         (is-moe? (cond
                    ((boolean? is-moe-override) is-moe-override)
                    (probe (graph-hidden-probe-is-moe? probe))
                    (else #f)))
         (top-k   (or top-k-override (and probe (graph-hidden-probe-moe-top-k probe)) 1))
         (n-exp   (or n-experts-override (and probe (graph-hidden-probe-moe-n-experts probe)) 1))
         (d       (fxmax 16 (fxmin 128 latent-dim)))
         (hd      (create-shadow-draft-head d active-cap bg-uma-pct auto-publish-every))
         (sh      (create-moe-spine-shaper
                    is-moe? top-k n-exp union-budget max-spine-depth max-fork-width baseline-b1-ms)))
    (make-shadow-draft-mtp-driver
      hd sh probe
      (make-f64vector d 0.0) #f
      -1 -1
      async-distill? enforce-quota? enable-shadow-propose?
      (fxmax 0 min-active-gen)
      0)))

(def (shadow-draft-driver-reset! (drv : shadow-draft-mtp-driver) (prompt-toks '()))
  (shadow-draft-reset! (shadow-draft-mtp-driver-head drv) prompt-toks)
  (set! (shadow-draft-mtp-driver-has-sketch? drv) #f)
  (set! (shadow-draft-mtp-driver-waves-observed drv) 0)
  (let lp ((xs prompt-toks) (p2 -1) (p1 -1))
    (if (null? xs)
      (begin
        (set! (shadow-draft-mtp-driver-prev-tok drv) p2)
        (set! (shadow-draft-mtp-driver-cur-tok drv) p1))
      (lp (cdr xs) p1 (car xs))))
  drv)

;; Wait-free speculative spine proposal from the active double-buffered shadow head.
(def (shadow-draft-driver-propose-spine (drv : shadow-draft-mtp-driver)
                                        (cur-tok : :fixnum)
                                        (max-depth : :fixnum := 4))
  (let* ((hd  (shadow-draft-mtp-driver-head drv))
         (gen (shadow-draft-active-gen hd)))
    (if (or (not (shadow-draft-mtp-driver-enable-shadow-propose? drv))
            (fx< gen (shadow-draft-mtp-driver-min-active-gen drv))
            (fx<= max-depth 0))
      '()
      (shadow-draft-propose
        hd
        (shadow-draft-mtp-driver-prev-tok drv)
        cur-tok
        max-depth
        (and (shadow-draft-mtp-driver-has-sketch? drv)
             (shadow-draft-mtp-driver-sketch-buf drv))))))

;; Compose a Spine-First narrow-fork speculative tree combining native MTP spine,
;; shadow draft forks, and optional secondary candidate chains strictly under the
;; MoE distinct expert union budget (`U <= 8`).
;; Returns `(values total-nodes distinct-union)`.
(def (shadow-draft-driver-shape-tree! (drv : shadow-draft-mtp-driver)
                                      (root-tok : :fixnum)
                                      mtp-spine
                                      secondary-chains
                                      (max-nodes : :fixnum)
                                      (toks-out : :s32vector)
                                      (pars-out : :s32vector)
                                      (expert-fn #f))
  (let* ((hd (shadow-draft-mtp-driver-head drv))
         (sh (shadow-draft-mtp-driver-shaper drv))
         (can-shadow? (and (shadow-draft-mtp-driver-enable-shadow-propose? drv)
                           (fx>= (shadow-draft-active-gen hd)
                                 (shadow-draft-mtp-driver-min-active-gen drv))))
         (sk (and (shadow-draft-mtp-driver-has-sketch? drv)
                  (shadow-draft-mtp-driver-sketch-buf drv))))
    (let-values (((sh-spine sh-forks)
                  (if can-shadow?
                    (shadow-draft-propose-with-fork
                      hd (shadow-draft-mtp-driver-prev-tok drv) root-tok
                      (moe-spine-shaper-effective-depth sh) sk)
                    (values '() '()))))
      (let* ((primary (if (pair? mtp-spine) mtp-spine sh-spine))
             (sec-forks
               (let lp ((chains secondary-chains) (acc '()))
                 (if (null? chains)
                   (reverse acc)
                   (let ((ch (car chains)))
                     (if (pair? ch)
                       (lp (cdr chains) (cons (cons 0 (car ch)) acc))
                       (lp (cdr chains) acc))))))
             (extra-sh (if (and (pair? mtp-spine) (pair? sh-spine))
                         (cons (cons 0 (car sh-spine)) sh-forks)
                         sh-forks))
             (all-forks (append extra-sh sec-forks)))
        (moe-spine-shape-tree!
          sh root-tok primary all-forks max-nodes toks-out pars-out expert-fn)))))

;; Observe verified target wave tokens (reading live GPU hidden state if probe attached),
;; enqueue non-blocking background distillation under `<= 5%` UMA quota, and update MoE ROI.
(def (shadow-draft-driver-observe-wave! (drv : shadow-draft-mtp-driver)
                                        verified-toks
                                        (wave-ms : :flonum := 0.0)
                                        (last-slot : :fixnum := 0))
  (let* ((hd    (shadow-draft-mtp-driver-head drv))
         (sh    (shadow-draft-mtp-driver-shaper drv))
         (probe (shadow-draft-mtp-driver-probe drv))
         (sbuf  (shadow-draft-mtp-driver-sketch-buf drv))
         (n-acc (length verified-toks)))
    (when (and probe (fx> n-acc 0))
      (when (graph-hidden-probe-read-sketch! probe last-slot sbuf)
        (set! (shadow-draft-mtp-driver-has-sketch? drv) #t)))
    (let lp ((xs verified-toks) (i 0))
      (when (pair? xs)
        (let* ((tk (car xs))
               (last? (null? (cdr xs)))
               (sk (and last? (shadow-draft-mtp-driver-has-sketch? drv) sbuf)))
          (set! (shadow-draft-mtp-driver-prev-tok drv)
                (shadow-draft-mtp-driver-cur-tok drv))
          (set! (shadow-draft-mtp-driver-cur-tok drv) tk)
          (if (shadow-draft-mtp-driver-async-distill? drv)
            (shadow-draft-enqueue-observation!
              hd tk sk (shadow-draft-mtp-driver-enforce-quota? drv))
            (shadow-draft-observe-sync!
              hd tk sk (shadow-draft-mtp-driver-enforce-quota? drv)))
          (lp (cdr xs) (fx+ i 1)))))
    (when (and (fx> n-acc 0) (finite? wave-ms) (fl> wave-ms 0.0))
      (moe-spine-record-wave-roi! sh wave-ms n-acc))
    (set! (shadow-draft-mtp-driver-waves-observed drv)
          (fx+ (shadow-draft-mtp-driver-waves-observed drv) 1))
    drv))

(def (shadow-draft-driver-flush! (drv : shadow-draft-mtp-driver))
  (shadow-draft-flush-actor! (shadow-draft-mtp-driver-head drv)))

(def (shadow-draft-driver-close! (drv : shadow-draft-mtp-driver))
  (shadow-draft-close! (shadow-draft-mtp-driver-head drv))
  drv)

(def (shadow-draft-driver-telemetry (drv : shadow-draft-mtp-driver))
  (let ((probe (shadow-draft-mtp-driver-probe drv)))
    (hash ("shadow_head"      (shadow-draft-telemetry (shadow-draft-mtp-driver-head drv)))
          ("moe_spine"        (moe-spine-telemetry (shadow-draft-mtp-driver-shaper drv)))
          ("waves_observed"   (shadow-draft-mtp-driver-waves-observed drv))
          ("has_gpu_probe"    (and probe #t))
          ("gpu_hidden_dim"   (if probe (graph-hidden-probe-hidden-dim probe) 0))
          ("gpu_is_moe"       (if probe (graph-hidden-probe-is-moe? probe) #f)))))

(.def (ShadowDraftMtpDriver. self [AlgorithmEngineBase.])
  feature-name:        'shadow-draft-mtp-driver
  implementation-name: 'runtime-double-buffered-shadow-draft-and-spine-first-moe-mtp-driver
  zero-ulp-exact?:     #t
  discover-probe:      discover-graph-hidden-probe
  create:              create-shadow-draft-mtp-driver
  reset!:              shadow-draft-driver-reset!
  propose-spine:       shadow-draft-driver-propose-spine
  shape-tree!:         shadow-draft-driver-shape-tree!
  observe-wave!:       shadow-draft-driver-observe-wave!
  flush!:              shadow-draft-driver-flush!
  close!:              shadow-draft-driver-close!
  telemetry:           shadow-draft-driver-telemetry)
