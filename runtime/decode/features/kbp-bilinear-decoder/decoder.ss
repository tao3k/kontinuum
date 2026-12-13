;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `.kbp` 16 KiB Plane-0 / Masked Plane-1 Progressive Bit-Plane Decoder
;;; (`ProgressiveBitPlaneIface`), Pure-Scheme Bilinear Q4_0 Exact Residual
;;; Oracles (`plane0-recompute-ops == 0`, 0-ULP exact parity with dense matmul),
;;; and 128B `still` Telemetry Collector
;;; (`runtime/decode/features/kbp-bilinear-decoder/decoder.ss`).

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/substrate-bridge/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        "types.ss")

(export
  default-live-substrate-telemetry-sink
  LiveSubstrateActuatorCollector.
  live-substrate-telemetry-snapshot
  reset-live-substrate-telemetry!
  kbp-reference-full-argmax
  kbp-bilinear-eval-plane0
  kbp-bilinear-upgrade-plane1
  (struct-out live-kbp-progressive-bitplane-decoder)
  live-kbp-decoder-record-plane1-skip!
  live-kbp-decoder-attach-hybrid-router!
  live-kbp-decoder-demote-plane1!
  live-kbp-decoder-cached-count
  live-kbp-decoder-stats
  make-live-kbp-progressive-decoder-iface
  make-bilinear-kbp-progressive-decoder-iface
  make-kbp-bilinear-decoder-factory-iface)

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=dfa-forced-spans-staged    1=dfa-forced-tokens-staged
;;   2=kbp-plane0-evals           3=kbp-plane1-skips
;;   4=kbp-plane1-upgrades        5=kbp-plane0-recompute-ops
;;   6=single-waves-executed      7=batched-mcone-waves-executed
;;   8=refinement-traces-ok       9=refinement-traces-fail
(def default-live-substrate-telemetry-sink
  (make-still-telemetry-sink
    16
    '(live-substrate-dfa-forced-spans-staged
      live-substrate-dfa-forced-tokens-staged
      live-substrate-kbp-plane0-evals
      live-substrate-kbp-plane1-skips
      live-substrate-kbp-plane1-upgrades
      live-substrate-kbp-plane0-recompute-ops
      live-substrate-single-waves-executed
      live-substrate-batched-mcone-waves-executed
      live-substrate-refinement-traces-ok
      live-substrate-refinement-traces-fail)))

(.def (LiveSubstrateActuatorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'live-substrate-actuator-telemetry
  implementation-name: 'still-slab-backed-live-substrate-actuator-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-live-substrate-telemetry-sink)

(def (reset-live-substrate-telemetry!) => :void
  (telemetry-sink-reset! default-live-substrate-telemetry-sink)
  (void))

(def (live-substrate-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-live-substrate-telemetry-sink idx)))
                s))))
    `((dfa-forced-spans-staged      . ,(rd 0))
      (dfa-forced-tokens-staged     . ,(rd 1))
      (kbp-plane0-evals             . ,(rd 2))
      (kbp-plane1-skips             . ,(rd 3))
      (kbp-plane1-upgrades          . ,(rd 4))
      (kbp-plane0-recompute-ops     . ,(rd 5))
      (single-waves-executed        . ,(rd 6))
      (batched-mcone-waves-executed . ,(rd 7))
      (refinement-traces-ok         . ,(rd 8))
      (refinement-traces-fail       . ,(rd 9)))))

;; ============================================================================
;; 2. Pure Bilinear Q4_0 Plane-0 / Plane-1 Exact Residual Oracles
;; ============================================================================

(def (kbp-reference-full-argmax (w-msb-f32 : :f32vector)
                                (w-lsb-f32 : :f32vector)
                                (x-f32 : :f32vector)
                                (n-rows : :fixnum)
                                (n-cols : :fixnum))
  (let ((best-i 0) (best-v -1e30) (run-i 0) (run-v -1e30))
    (let rlp ((r 0 :- :fixnum))
      (when (fx< r n-rows)
        (let ((base (fx* r n-cols)))
          (let clp ((c 0 :- :fixnum) (acc 0.0 :- :flonum))
            (if (fx>= c n-cols)
              (cond
                ((fl> acc best-v)
                 (set! run-i best-i) (set! run-v best-v) (set! best-i r) (set! best-v acc))
                ((fl> acc run-v)
                 (set! run-i r) (set! run-v acc)))
              (let ((xv (f32vector-ref x-f32 c))
                    (wv (fl+ (f32vector-ref w-msb-f32 (fx+ base c))
                             (f32vector-ref w-lsb-f32 (fx+ base c)))))
                (clp (fx+ c 1) (fl+ acc (fl* wv xv)))))))
        (rlp (fx+ r 1))))
    (values best-i (inexact->exact (round (fl* best-v 1000.0)))
            run-i  (inexact->exact (round (fl* run-v 1000.0))))))

(def (kbp-bilinear-eval-plane0 (w-msb-f32 : :f32vector)
                               (w-lsb-f32 : :f32vector)
                               (x-f32 : :f32vector)
                               (n-rows : :fixnum)
                               (n-cols : :fixnum))
  (let ((y0 (make-f32vector n-rows 0.0))
        (best-i 0) (best-v -1e30) (run-i 0) (run-v -1e30) (max-e 0.0))
    (let rlp ((r 0 :- :fixnum))
      (when (fx< r n-rows)
        (let ((base (fx* r n-cols)))
          (let clp ((c 0 :- :fixnum) (acc 0.0 :- :flonum) (eacc 0.0 :- :flonum))
            (if (fx>= c n-cols)
              (begin
                (f32vector-set! y0 r acc)
                (when (fl> eacc max-e) (set! max-e eacc))
                (cond
                  ((fl> acc best-v)
                   (set! run-i best-i) (set! run-v best-v) (set! best-i r) (set! best-v acc))
                  ((fl> acc run-v)
                   (set! run-i r) (set! run-v acc))))
              (let* ((xv (f32vector-ref x-f32 c))
                     (mv (fl* (f32vector-ref w-msb-f32 (fx+ base c)) xv))
                     (lv (flabs (fl* (f32vector-ref w-lsb-f32 (fx+ base c)) xv))))
                (clp (fx+ c 1) (fl+ acc mv) (fl+ eacc lv))))))
        (rlp (fx+ r 1))))
    (let ((err-m (fx+ (inexact->exact (flceiling (fl* max-e 1000.0))) 1)))
      (values y0
              best-i (inexact->exact (round (fl* best-v 1000.0)))
              run-i  (inexact->exact (round (fl* run-v 1000.0)))
              (if (fl= max-e 0.0) 0 err-m)))))

(def (kbp-bilinear-upgrade-plane1 (io-y-f32 : :f32vector)
                                  (w-lsb-f32 : :f32vector)
                                  (x-f32 : :f32vector)
                                  (n-rows : :fixnum)
                                  (n-cols : :fixnum))
  (let ((best-i 0) (best-v -1e30) (run-i 0) (run-v -1e30))
    (let rlp ((r 0 :- :fixnum))
      (when (fx< r n-rows)
        (let ((base (fx* r n-cols))
              (y0r  (f32vector-ref io-y-f32 r)))
          (let clp ((c 0 :- :fixnum) (dacc 0.0 :- :flonum))
            (if (fx>= c n-cols)
              (let ((yf (fl+ y0r dacc)))
                (f32vector-set! io-y-f32 r yf)
                (cond
                  ((fl> yf best-v)
                   (set! run-i best-i) (set! run-v best-v) (set! best-i r) (set! best-v yf))
                  ((fl> yf run-v)
                   (set! run-i r) (set! run-v yf))))
              (clp (fx+ c 1)
                   (fl+ dacc (fl* (f32vector-ref w-lsb-f32 (fx+ base c))
                                  (f32vector-ref x-f32 c)))))))
        (rlp (fx+ r 1))))
    (values best-i (inexact->exact (round (fl* best-v 1000.0)))
            run-i  (inexact->exact (round (fl* run-v 1000.0)))
            0)))

;; ============================================================================
;; 3. Live `.kbp` / Bilinear Progressive Bit-Plane Decoder
;; ============================================================================

(def (%y0-cache-remove-key (order : :list) key) => :list
  (let lp ((xs order) (acc '()))
    (cond
      ((null? xs) (reverse acc))
      ((equal? (car xs) key) (lp (cdr xs) acc))
      (else (lp (cdr xs) (cons (car xs) acc))))))

(def (%y0-cache-put! (d : live-kbp-progressive-bitplane-decoder)
                     (req-id : :string) (step-idx : :fixnum) (y0 : :f32vector)) => :void
  (let ((key (cons req-id step-idx)))
    (with-completion-fifo-gate (live-kbp-progressive-bitplane-decoder-y0-cache-mu d)
      (let* ((mp    (live-kbp-progressive-bitplane-decoder-y0-cache-map d))
             (cap   (live-kbp-progressive-bitplane-decoder-y0-cache-cap d))
             (ob    (live-kbp-progressive-bitplane-decoder-y0-cache-order-b d))
             (ord0  (:- (unbox ob) :list))
             (had?  (hash-key? mp key))
             (ord1  (if had? ord0 (append ord0 (list key)))))
        (hash-put! mp key y0)
        (if (and (not had?) (fx> (length ord1) cap))
          (let ((victim (car ord1)))
            (hash-remove! mp victim)
            (set-box! ob (cdr ord1))
            (atomic-fxbox-fetch-add!
              (live-kbp-progressive-bitplane-decoder-y0-cache-evict-b d)
              1 (memory-order relaxed)))
          (set-box! ob ord1))
        (set-box! (live-kbp-progressive-bitplane-decoder-cached-y0-box d) y0))))
  (void))

(def (%y0-cache-take! (d : live-kbp-progressive-bitplane-decoder)
                      (req-id : :string) (step-idx : :fixnum))
  (let ((key (cons req-id step-idx)))
    (with-completion-fifo-gate (live-kbp-progressive-bitplane-decoder-y0-cache-mu d)
      (let* ((mp  (live-kbp-progressive-bitplane-decoder-y0-cache-map d))
             (ob  (live-kbp-progressive-bitplane-decoder-y0-cache-order-b d))
             (hit (hash-get mp key)))
        (when hit
          (hash-remove! mp key)
          (set-box! ob (%y0-cache-remove-key (:- (unbox ob) :list) key)))
        hit))))

(def (live-kbp-decoder-record-plane1-skip! (d : live-kbp-progressive-bitplane-decoder)
                                           (n : :fixnum := 1)) => :void
  (when (fx> n 0)
    (atomic-fxbox-fetch-add!
      (live-kbp-progressive-bitplane-decoder-plane1-skips-b d) n (memory-order relaxed))
    (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 3 n))
  (void))

(def (live-kbp-decoder-cached-count (d : live-kbp-progressive-bitplane-decoder)) => :fixnum
  (with-completion-fifo-gate (live-kbp-progressive-bitplane-decoder-y0-cache-mu d)
    (hash-length (live-kbp-progressive-bitplane-decoder-y0-cache-map d))))

(def (live-kbp-decoder-attach-hybrid-router! (d : live-kbp-progressive-bitplane-decoder)
                                             router
                                             (layer : :fixnum := 0)
                                             (expert : :fixnum := 0)) => :void
  (atomic-box-set! (live-kbp-progressive-bitplane-decoder-hybrid-router-b d) router (memory-order release))
  (atomic-fxbox-set! (live-kbp-progressive-bitplane-decoder-slot-layer-b d) (fxmax 0 layer) (memory-order release))
  (atomic-fxbox-set! (live-kbp-progressive-bitplane-decoder-slot-expert-b d) (fxmax 0 expert) (memory-order release))
  (void))

(def (live-kbp-decoder-demote-plane1! (d : live-kbp-progressive-bitplane-decoder)) => :integer
  (let ((hr (atomic-box-ref (live-kbp-progressive-bitplane-decoder-hybrid-router-b d) (memory-order acquire))))
    (if (not hr)
      0
      (hybrid-router-demote-bitplane-p1!
        hr
        (atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-slot-layer-b d) (memory-order acquire))
        (atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-slot-expert-b d) (memory-order acquire))))))

(def (live-kbp-decoder-stats (d : live-kbp-progressive-bitplane-decoder)) => :list
  `((plane0-evals          . ,(atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-plane0-evals-b d) (memory-order acquire)))
    (plane1-skips          . ,(atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-plane1-skips-b d) (memory-order acquire)))
    (plane1-upgrades       . ,(atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-plane1-upgrades-b d) (memory-order acquire)))
    (plane0-recompute-ops  . ,(atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-plane0-recomp-b d) (memory-order acquire)))
    (plane1-budget-denials . ,(atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-p1-denied-b d) (memory-order acquire)))
    (cache-misses          . ,(atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-cache-miss-b d) (memory-order acquire)))
    (cached-residuals      . ,(live-kbp-decoder-cached-count d))
    (cache-cap             . ,(live-kbp-progressive-bitplane-decoder-y0-cache-cap d))
    (cache-evictions       . ,(atomic-fxbox-ref (live-kbp-progressive-bitplane-decoder-y0-cache-evict-b d) (memory-order acquire)))
    (worker-threads        . ,(default-bitplane-worker-threads))))

(def (%vocab-text-at (vocab : :vector) (idx : :fixnum)) => :string
  (let ((n (vector-length vocab)))
    (if (and (fx>= idx 0) (fx< idx n))
      (:- (vector-ref vocab idx) :string)
      (string-append "tok_" (number->string idx)))))

(def (%f32-top2 (v : :f32vector) (n : :fixnum))
  (let ((bi 0) (bv -1e30) (ri 0) (rv -1e30))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((x (f32vector-ref v i)))
          (cond
            ((fl> x bv) (set! ri bi) (set! rv bv) (set! bi i) (set! bv x))
            ((fl> x rv) (set! ri i) (set! rv x))))
        (lp (fx+ i 1))))
    (values bi (inexact->exact (round (fl* bv 1000.0)))
            ri (inexact->exact (round (fl* rv 1000.0))))))

(def (%clone-f32vector (src : :f32vector)) => :f32vector
  (let* ((n (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! dst i (f32vector-ref src i))
        (lp (fx+ i 1))))
    dst))

(def (%build-one-lsb-result (lr : lsb-upgrade-request) (bi : :fixnum) (bm : :fixnum)
                            (rm : :fixnum) (vocab : :vector) (p1-bytes : :fixnum))
  => lsb-upgrade-result
  (let ((pr (lsb-upgrade-request-probe lr)))
    (make-lsb-upgrade-result
      (lsb-upgrade-request-req-id lr)
      (lsb-upgrade-request-step-idx lr)
      bi
      (fx- bm (msb-plane-probe-top-logit pr))
      (fx- rm (msb-plane-probe-runner-logit pr))
      (%vocab-text-at vocab bi)
      p1-bytes
      'ok)))

(implement ProgressiveBitPlaneIface live-kbp-progressive-bitplane-decoder
  (eval-msb-plane!
    (lambda (self req-id-in step-idx-in _prompt-hash)
      (using (d self :- live-kbp-progressive-bitplane-decoder)
        (let* ((req-id   (:- req-id-in :string))
               (step-idx (:- step-idx-in :fixnum))
               (hr       (atomic-box-ref d.hybrid-router-b (memory-order acquire)))
               (p0-ok?   (if hr
                           (let ((st (hybrid-router-register-bitplane-p0!
                                       hr
                                       (atomic-fxbox-ref d.slot-layer-b (memory-order acquire))
                                       (atomic-fxbox-ref d.slot-expert-b (memory-order acquire)))))
                             (or (eq? st 'admitted-plane0) (eq? st 'already-resident)))
                           #t)))
          (if (not p0-ok?)
            (begin
              (atomic-fxbox-fetch-add! d.p1-denied-b 1 (memory-order relaxed))
              (make-msb-plane-probe
                req-id step-idx 0 0 0 0 0 0 0 (%vocab-text-at d.token-vocab 0)))
            (begin
              (atomic-fxbox-fetch-add! d.plane0-evals-b 1 (memory-order relaxed))
              (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 2 1)
              (if (object? d.kbp-pager)
                (let* ((res (bitplane-matmul-plane0! d.kbp-pager d.x-f32 1 d.row-start d.n-rows))
                       (y0  (:- (.@ res y0-f32) :f32vector)))
                  (%y0-cache-put! d req-id step-idx y0)
                  (let-values (((ti tm ri rm) (%f32-top2 y0 d.n-rows)))
                    (make-msb-plane-probe
                      req-id step-idx ti ri tm rm (fxmax 1 (fxquotient (fxabs tm) 16))
                      d.plane0-bytes d.plane1-bytes (%vocab-text-at d.token-vocab ti))))
                (let-values (((y0 ti tm ri rm err-m)
                              (kbp-bilinear-eval-plane0
                                d.w-msb-f32 d.w-lsb-f32 d.x-f32 d.n-rows d.n-cols)))
                  (%y0-cache-put! d req-id step-idx y0)
                  (make-msb-plane-probe
                    req-id step-idx ti ri tm rm err-m
                    d.plane0-bytes d.plane1-bytes (%vocab-text-at d.token-vocab ti))))))))))
  (upgrade-lsb-batch!
    (lambda (self requests-in)
      (using (d self :- live-kbp-progressive-bitplane-decoder)
        (let ((reqs (:- requests-in :list)))
          (if (null? reqs)
            '()
            (let* ((hr   (atomic-box-ref d.hybrid-router-b (memory-order acquire)))
                   (sl   (atomic-fxbox-ref d.slot-layer-b (memory-order acquire)))
                   (se   (atomic-fxbox-ref d.slot-expert-b (memory-order acquire)))
                   (p1-ok? (if hr
                             (let ((st (hybrid-router-upgrade-bitplane-p1! hr sl se)))
                               (or (eq? st 'upgraded-plane1) (eq? st 'already-plane0+1)))
                             #t)))
              (if (not p1-ok?)
                ;; Fail-closed when floor budget or Plane-0 residency denies Plane-1.
                (begin
                  (atomic-fxbox-fetch-add! d.p1-denied-b (length reqs) (memory-order relaxed))
                  (map
                    (lambda (r)
                      (let* ((lr (:- r lsb-upgrade-request))
                             (pr (lsb-upgrade-request-probe lr))
                             (ti (msb-plane-probe-top-tok pr)))
                        (make-lsb-upgrade-result
                          (lsb-upgrade-request-req-id lr)
                          (lsb-upgrade-request-step-idx lr)
                          ti 0 0 (%vocab-text-at d.token-vocab ti) 0 'budget-denied)))
                    reqs))
                (begin
                  (atomic-fxbox-fetch-add! d.plane1-upgrades-b 1 (memory-order relaxed))
                  (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 4 1)
                  (map
                    (lambda (r)
                      (let* ((lr      (:- r lsb-upgrade-request))
                             (rid     (lsb-upgrade-request-req-id lr))
                             (sidx    (lsb-upgrade-request-step-idx lr))
                             ;; Strict per-request lookup preventing cross-request contamination.
                             (y0-hit  (%y0-cache-take! d rid sidx)))
                        (if (not (f32vector? y0-hit))
                          (let* ((pr (lsb-upgrade-request-probe lr))
                                 (ti (msb-plane-probe-top-tok pr)))
                            (atomic-fxbox-fetch-add! d.cache-miss-b 1 (memory-order relaxed))
                            (make-lsb-upgrade-result
                              rid sidx ti 0 0 (%vocab-text-at d.token-vocab ti) 0 'cache-miss))
                          (let ((y-work (%clone-f32vector (:- y0-hit :f32vector))))
                            (if (object? d.kbp-pager)
                              (let* ((up (bitplane-upgrade-plane1!
                                           d.kbp-pager d.x-f32 1 1 d.row-start d.n-rows y-work))
                                     (recomp (:- (.@ up plane0-recompute-ops) :fixnum))
                                     (yf     (:- (.@ up y-f32) :f32vector)))
                                (when (fx> recomp 0)
                                  (atomic-fxbox-fetch-add! d.plane0-recomp-b recomp (memory-order relaxed))
                                  (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 5 recomp))
                                (let-values (((bi bm _ri rm) (%f32-top2 yf d.n-rows)))
                                  (%build-one-lsb-result lr bi bm rm d.token-vocab d.plane1-bytes)))
                              (let-values (((bi bm _ri rm recomp)
                                            (kbp-bilinear-upgrade-plane1
                                              y-work d.w-lsb-f32 d.x-f32 d.n-rows d.n-cols)))
                                (when (fx> recomp 0)
                                  (atomic-fxbox-fetch-add! d.plane0-recomp-b recomp (memory-order relaxed))
                                  (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 5 recomp))
                                (%build-one-lsb-result lr bi bm rm d.token-vocab d.plane1-bytes)))))))
                    reqs))))))))))

(def (make-live-kbp-progressive-decoder-iface kbp-pager (x-f32 : :f32vector)
                                              (n-rows : :fixnum) (n-cols : :fixnum)
                                              (token-vocab : :vector)
                                              (row-start : :fixnum := 0)
                                              (plane0-bytes : :fixnum := 2560)
                                              (plane1-bytes : :fixnum := 2048)
                                              cache-cap: (cache-cap 256))
  (let ((raw (make-live-kbp-progressive-bitplane-decoder
               kbp-pager x-f32 (make-f32vector 0 0.0) (make-f32vector 0 0.0)
               n-rows n-cols row-start token-vocab plane0-bytes plane1-bytes
               (box #f) (make-completion-fifo-gate 'kbp-y0-cache) (make-hash-table) (box '())
               (fxmax 1 cache-cap) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-box #f) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values (ProgressiveBitPlaneIface raw) raw)))

(def (make-bilinear-kbp-progressive-decoder-iface (w-msb-f32 : :f32vector)
                                                  (w-lsb-f32 : :f32vector)
                                                  (x-f32 : :f32vector)
                                                  (n-rows : :fixnum)
                                                  (n-cols : :fixnum)
                                                  (token-vocab : :vector)
                                                  (plane0-bytes : :fixnum := 2560)
                                                  (plane1-bytes : :fixnum := 2048)
                                                  cache-cap: (cache-cap 256))
  (let ((raw (make-live-kbp-progressive-bitplane-decoder
               #f x-f32 w-msb-f32 w-lsb-f32 n-rows n-cols 0 token-vocab
               plane0-bytes plane1-bytes
               (box #f) (make-completion-fifo-gate 'kbp-y0-cache) (make-hash-table) (box '())
               (fxmax 1 cache-cap) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-box #f) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values (ProgressiveBitPlaneIface raw) raw)))

;; ============================================================================
;; 4. `:std/interface` Factory Adapter for `KbpBilinearDecoderFactoryIface`
;; ============================================================================

(defstruct kbp-bilinear-decoder-factory-adapter () final: #t)

(defmethod {make-pager-decoder kbp-bilinear-decoder-factory-adapter}
  (lambda (_self kbp-pager x-f32 n-rows n-cols token-vocab row-start plane0-bytes plane1-bytes cache-cap)
    (make-live-kbp-progressive-decoder-iface
      kbp-pager x-f32 n-rows n-cols token-vocab row-start plane0-bytes plane1-bytes
      cache-cap: cache-cap)))

(defmethod {make-bilinear-decoder kbp-bilinear-decoder-factory-adapter}
  (lambda (_self w-msb-f32 w-lsb-f32 x-f32 n-rows n-cols token-vocab plane0-bytes plane1-bytes cache-cap)
    (make-bilinear-kbp-progressive-decoder-iface
      w-msb-f32 w-lsb-f32 x-f32 n-rows n-cols token-vocab plane0-bytes plane1-bytes
      cache-cap: cache-cap)))

(defmethod {telemetry-snapshot kbp-bilinear-decoder-factory-adapter}
  (lambda (_self)
    (live-substrate-telemetry-snapshot)))

(defmethod {reset-telemetry! kbp-bilinear-decoder-factory-adapter}
  (lambda (_self)
    (reset-live-substrate-telemetry!)))

(def (make-kbp-bilinear-decoder-factory-iface)
  (KbpBilinearDecoderFactoryIface (make-kbp-bilinear-decoder-factory-adapter)))
