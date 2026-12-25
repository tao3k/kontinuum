;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 100% AOT-Compiled Scheme MoE Wavefront Scheduler Runtime
;;; (`runtime feature module`, runtime feature contract).
;;;
;;; Owns ALL Wavefront control flow in AOT Gambit-C Scheme:
;;;   - Multi-layer reuse-first cold-tail planning + Analytic L2-LDA (`scheme-expert-planner`)
;;;   - Mode A: Spine-Only Multi-Layer 8L/CB Superblock Fusion (respecting 48-stratum HW bound)
;;;   - Mode B: Double-Buffered E-Core Async Cold Prefetch Lookahead + Mixed Dispatch
;;;   - Depth-Gated Early-Exit & Zero-Recompute Delimited-Continuation Tail Escalation
;;;   - Sub-Wave Micro-Slice Execution (`active-tokens <= wave-tokens`)
;;;
;;; C is strictly a razor-thin single-CommandBuffer Metal 3 AMX + mmap hardware actuator!

(export
  (import: "types.ss")
  make-wavefront-runtime-iface
 SchemeWavefrontRuntime.
        scheme-run-wavefront-range!)

(import :std/sync/atomic :std/interface
        "types.ss"
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/expert-planner/planner
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(def +hw-super-layers+ 8)
(def +hw-super-strata+ 48)

(.def (SchemeWavefrontRuntime. self)
  engine-id: 'scheme-wavefront-runtime
  role:      'pure-aot-scheme-wavefront-scheduler-over-atomic-metal-hw)

(def (%now-ms)
  (* 1000.0 (host-clock-now-s)))

(def (%find-next-cold-layer (meta : :u32vector) (from-l : :fixnum) (lim-l : :fixnum))
  (let lp ((nl from-l))
    (cond
     ((fx>= nl lim-l) -1)
     ((fx> (u32vector-ref meta (fx+ (fx* nl +preplan-layer-words+) 2)) 0) nl)
     (else (lp (fx+ nl 1))))))

(def +slda-dum-u32+ (make-u32vector 1 0))
(def +slda-dum-u64+ (make-u64vector 4 0))

(def (%layer-spine-strata h (meta : :u32vector) (L : :fixnum))
  (let* ((mb  (fx* L +preplan-layer-words+))
         (nsp (u32vector-ref meta (fx+ mb 1))))
    (let lp ((i 0) (acc 0))
      (if (fx>= i nsp)
        acc
        (let ((slot (u32vector-ref meta (fx+ mb +preplan-hdr-words+ i))))
          (lp (fx+ i 1) (fx+ acc (slda-hw-slot-ctrl! h 5 L slot 0 0 0 +slda-dum-u32+ 0 +slda-dum-u64+))))))))

;; Universal 100% Scheme Wavefront Executor over atomic C hardware primitives.
;; Returns an alist with full hardware + planning telemetry.
(def (scheme-run-wavefront-range! sw eids-u32 wts-f32
                                  k-max:          (k-max 8)
                                  k-min:          (k-min 2)
                                  tau-milli:      (tau-milli 850)
                                  max-cold:       (max-cold 6)
                                  align-mode:     (align-mode +align-l2-lda+)
                                  active-tokens:  (p-active #f)
                                  start-layer:    (start-l 0)
                                  end-layer:      (p-end #f)
                                  min-exit-layer: (p-min-exit #f)
                                  allow-exit?:    (allow-exit? #f)
                                  init-act?:      (init-act? #t)
                                  in-act-f32:     (in-act-f32 #f)
                                  in-parity:      (in-parity 0)
                                  release-cold?:  (release-cold? #t)
                                  out-act-f32:    (out-act-f32 #f))
  (let* ((h       (atomic-box-ref (.@ sw handle-box)))
         (_       (unless h (error "SchemeWavefrontRuntime: closed wavefront handle" (.@ sw model-id))))
         (layers  (.@ sw layers))
         (active  (or p-active (.@ sw wave)))
         (end-l   (or p-end layers))
         (min-ex  (or p-min-exit end-l))
         (can-ex? (and allow-exit? (> min-ex start-l) (< min-ex end-l)))
         (rel-u32 (if release-cold? 1 0))
         (lstride (fx* active k-max))
         (pol     (.o (:: @ +default-expert-planner-policy+)
                      k_max: k-max
                      k_min: k-min
                      tau_milli: tau-milli
                      max_cold_per_layer: max-cold
                      max_spine_per_layer: (.@ sw max-spine)
                      align_mode: align-mode)))
    ;; 1. Plan `[start-l .. end-l)` 100% in AOT Scheme (ZERO C planner!).
    (let-values (((meta pids pwts pruned _sp-tot _cd-tot raw-cold max-alpha plan-us)
                  (scheme-plan-moe-wavefront-range!
                    start-l end-l layers active (.@ sw spine-eids-vec)
                    eids-u32 wts-f32 pol)))
      (let* ((f1     (make-f64vector 1 0.0))
             (u3     (make-u64vector 3 0))
             (dummy  (make-f32vector 1 0.0))
             (parity (cond
                      (in-act-f32
                       (unless (= 1 (slda-hw-act-io! h 1 active 0 in-act-f32 (f32vector-length in-act-f32) f1 u3))
                         (error "scheme-run-wavefront-range!: hw-act-upload failed"))
                       0)
                      (init-act?
                       (unless (= 1 (slda-hw-act-io! h 0 active 0 dummy 0 f1 u3))
                         (error "scheme-run-wavefront-range!: hw-act-init failed"))
                       0)
                      (else
                       (bitwise-and in-parity 1))))
             (t0     (%now-ms))
             (gpu-ms 0.0)
             (wait-ms 0.0)
             (peak-phys 0)
             (peak-mtl  0)
             (super-cbs 0)
             (cold-mmaps 0)
             (spine-hits 0)
             (layers-exec 0)
             (early-exited? #f)
             (init-lim (if can-ex? min-ex end-l))
             (inflight-l (%find-next-cold-layer meta start-l init-lim))
             (inflight-b 0))
        ;; 2. Kick off initial E-core async mmap bank if any cold layer exists.
        (when (fx>= inflight-l 0)
          (let* ((mb (fx* inflight-l +preplan-layer-words+))
                 (nc (u32vector-ref meta (fx+ mb 2)))
                 (coff (fx+ mb +preplan-hdr-words+ +preplan-max-spine+)))
            (slda-hw-slot-ctrl! h 3 0 inflight-l nc rel-u32 0 meta coff +slda-dum-u64+)))
        ;; 3. Pure-Scheme Layer Execution Loop (Mode A Superblock + Mode B Async Cold + Early-Exit).
        (let ((final-l
               (let lp ((L start-l))
                 (if (fx>= L end-l)
                   L
                   (let* ((mb  (fx* L +preplan-layer-words+))
                          (kd  (u32vector-ref meta mb))
                          (nsp (u32vector-ref meta (fx+ mb 1)))
                          (ncd (u32vector-ref meta (fx+ mb 2))))
                     (if (fx= ncd 0)
                       ;; MODE A: Scheme Superblock Fusion (group consecutive Spine-only layers <= 8L / <= 48 strata).
                       (let* ((sb-lim (if (and can-ex? (fx< L min-ex)) min-ex end-l)))
                         (let-values (((S sp-acc)
                                       (let glp ((s 0) (sid 1) (sa 0))
                                         (let ((cur (fx+ L s)))
                                           (if (or (fx>= cur sb-lim)
                                                   (fx>= s +hw-super-layers+))
                                             (values s sa)
                                             (let* ((cm  (fx* cur +preplan-layer-words+))
                                                    (ckd (u32vector-ref meta cm))
                                                    (cnsp (u32vector-ref meta (fx+ cm 1)))
                                                    (cncd (u32vector-ref meta (fx+ cm 2))))
                                               (if (or (not (fx= cncd 0)) (not (fx= ckd kd)))
                                                 (values s sa)
                                                 (let ((need (%layer-spine-strata h meta cur)))
                                                   (if (fx> (fx+ sid need) (fx+ 1 +hw-super-strata+))
                                                     (values s sa)
                                                     (glp (fx+ s 1) (fx+ sid need) (fx+ sa cnsp)))))))))))
                           (unless (= 1 (slda-hw-dispatch!
                                          h 0 L S active kd parity lstride meta pids pwts f1 u3))
                             (error "scheme-run-wavefront-range!: superblock dispatch failed" L S))
                           (set! gpu-ms (+ gpu-ms (f64vector-ref f1 0)))
                           (set! parity (u64vector-ref u3 0))
                           (let ((cp (u64vector-ref u3 1))
                                 (cm (u64vector-ref u3 2)))
                             (when (> cp peak-phys) (set! peak-phys cp))
                             (when (> cm peak-mtl)  (set! peak-mtl cm)))
                           (set! super-cbs (+ super-cbs 1))
                           (set! spine-hits (+ spine-hits sp-acc))
                           (set! layers-exec (+ layers-exec S))
                           (let ((next-l (fx+ L S)))
                             (if (and can-ex? (fx>= next-l min-ex) (fx< next-l end-l))
                               (begin (set! early-exited? #t) next-l)
                               (lp next-l)))))
                       ;; MODE B: Scheme Double-Buffered E-Core Cold Wait + Lookahead Prefetch + Mixed Dispatch.
                       (begin
                         (unless (fx= inflight-l L)
                           (error "scheme-run-wavefront-range!: inflight bank mismatch" L inflight-l))
                         (let* ((gb inflight-b)
                                (ib (fx- 1 gb))
                                (tw (%now-ms)))
                           (unless (= 1 (slda-hw-slot-ctrl! h 4 gb 0 0 0 0 +slda-dum-u32+ 0 +slda-dum-u64+))
                             (error "scheme-run-wavefront-range!: bank wait failed" L gb))
                           (set! wait-ms (+ wait-ms (- (%now-ms) tw)))
                           ;; Lookahead prefetch next cold layer on idle bank `ib`.
                           (let* ((pref-lim (if (and can-ex? (fx<= (fx+ L 1) min-ex)) min-ex end-l))
                                  (nl (%find-next-cold-layer meta (fx+ L 1) pref-lim)))
                             (if (fx>= nl 0)
                               (let* ((nmb  (fx* nl +preplan-layer-words+))
                                      (nnc  (u32vector-ref meta (fx+ nmb 2)))
                                      (ncof (fx+ nmb +preplan-hdr-words+ +preplan-max-spine+)))
                                 (slda-hw-slot-ctrl! h 3 ib nl nnc rel-u32 0 meta ncof +slda-dum-u64+)
                                 (set! inflight-l nl)
                                 (set! inflight-b ib))
                               (begin
                                 (slda-hw-slot-ctrl! h 3 ib 0 0 rel-u32 1 meta 0 +slda-dum-u64+)
                                 (set! inflight-l -1))))
                           ;; Fire single-CB mixed GPU dispatch on bank `gb`.
                           (unless (= 1 (slda-hw-dispatch!
                                          h 1 L gb active kd parity lstride meta pids pwts f1 u3))
                             (error "scheme-run-wavefront-range!: mixed dispatch failed" L gb))
                           (set! gpu-ms (+ gpu-ms (f64vector-ref f1 0)))
                           (set! parity (u64vector-ref u3 0))
                           (let ((cp (u64vector-ref u3 1))
                                 (cm (u64vector-ref u3 2)))
                             (when (> cp peak-phys) (set! peak-phys cp))
                             (when (> cm peak-mtl)  (set! peak-mtl cm)))
                           (set! spine-hits (+ spine-hits nsp))
                           (set! cold-mmaps (+ cold-mmaps ncd))
                           (set! layers-exec (+ layers-exec 1))
                           (when (fx< inflight-l 0)
                             (slda-hw-slot-ctrl! h 4 ib 0 0 0 0 +slda-dum-u32+ 0 +slda-dum-u64+))
                           (let ((next-l (fx+ L 1)))
                             (if (and can-ex? (fx>= next-l min-ex) (fx< next-l end-l))
                               (begin (set! early-exited? #t) next-l)
                               (lp next-l)))))))))))
          ;; 4. Drain both E-core async banks, bump wave epoch, and read active buffer telemetry.
          (slda-hw-slot-ctrl! h 6 0 0 0 0 0 +slda-dum-u32+ 0 +slda-dum-u64+)
          (slda-hw-slot-ctrl! h 3 0 0 0 rel-u32 1 meta 0 +slda-dum-u64+)
          (slda-hw-slot-ctrl! h 4 0 0 0 0 0 +slda-dum-u32+ 0 +slda-dum-u64+)
          (slda-hw-slot-ctrl! h 3 1 0 0 rel-u32 1 meta 0 +slda-dum-u64+)
          (slda-hw-slot-ctrl! h 4 1 0 0 0 0 +slda-dum-u32+ 0 +slda-dum-u64+)
          (let* ((wall-ms (- (%now-ms) t0))
                 (act-buf (or out-act-f32 dummy))
                 (act-cap (if out-act-f32 (f32vector-length out-act-f32) 0)))
            (unless (= 1 (slda-hw-act-io! h 2 active parity act-buf act-cap f1 u3))
              (error "scheme-run-wavefront-range!: hw-act-read failed"))
            (let* ((l2-norm    (f64vector-ref f1 0))
                   (nan-inf    (u64vector-ref u3 0))
                   (hdim       (u64vector-ref u3 1))
                   (end-phys   (u64vector-ref u3 2))
                   (naive-full (* (- end-l start-l) active k-max))
                   (tot-u      (+ spine-hits cold-mmaps))
                   (tok-s      (if (> wall-ms 0.0) (/ (exact->inexact active) (/ wall-ms 1000.0)) 0.0))
                   (amort-x    (if (> tot-u 0) (/ (exact->inexact naive-full) (exact->inexact tot-u)) 0.0))
                   (sp-pct     (if (> tot-u 0) (quotient (* spine-hits 100) tot-u) 0)))
              `((model-id               . ,(.@ sw model-id))
                (scheme-planned         . #t)
                (scheme-hw-only         . #t)
                (scheme-plan-us         . ,plan-us)
                (scheme-max-l2-alpha    . ,max-alpha)
                (wall-ms                . ,wall-ms)
                (gpu-ms                 . ,gpu-ms)
                (wait-ms                . ,wait-ms)
                (l2-norm                . ,l2-norm)
                (tok-per-sec            . ,tok-s)
                (load-amortization-x    . ,amort-x)
                (layers                 . ,layers)
                (wave-tokens            . ,active)
                (hidden-dim             . ,hdim)
                (layers-executed        . ,layers-exec)
                (layers-skipped         . ,(- end-l final-l))
                (early-exited           . ,early-exited?)
                (peak-phys-mb           . ,peak-phys)
                (peak-mtl-mb            . ,peak-mtl)
                (end-phys-mb            . ,end-phys)
                (anon-weight-slab-bytes . 0)
                (cpu-copy-bytes         . 0)
                (naive-expert-loads     . ,naive-full)
                (total-unique-loads     . ,tot-u)
                (cold-mmap-loads        . ,cold-mmaps)
                (spine-hit-loads        . ,spine-hits)
                (spine-hit-pct          . ,sp-pct)
                (raw-cold-demand        . ,raw-cold)
                (pruned-slots           . ,pruned)
                (superblock-cbs         . ,super-cbs)
                (final-layer-idx        . ,final-l)
                (final-parity           . ,parity)
                (nan-inf                . ,nan-inf)))))))))

;; Canonical `:std/interface` adapter for `(decode +wavefront-runtime)`.
(defstruct wavefront-runtime-adapter () final: #t)

(defmethod {run-range! wavefront-runtime-adapter}
  (lambda (_self sw eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode)
    (scheme-run-wavefront-range! sw eids-u32 wts-f32
                                 k-max: k-max
                                 k-min: k-min
                                 tau-milli: tau-milli
                                 max-cold: max-cold
                                 align-mode: align-mode)))

(def (make-wavefront-runtime-iface)
  (WavefrontRuntimeIface (make-wavefront-runtime-adapter)))
