;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 100% AOT-Compiled Scheme CEGAR Counterexample Micro-Slice
;;; Surgical Tail Escalation, Async Parked Continuation Frame, Empirical Discrete
;;; Lyapunov Contraction Gate, and Control-Barrier Function (CBF) Dual-Model
;;; Co-Residency (`server/http-plane/features/cluster-gateway/cegar-microslice-cbf.ss`, `REQ-IDWR-67` / `REQ-IDWR-105`).
;;;
;;; ZERO thick C loops: all dirty-slot gather/scatter, sub-wave scheduling, damped
;;; Lyapunov residual iteration, and CBF breathing policy run 100% in AOT Scheme
;;; over the razor-thin atomic Metal 3 AMX hardware primitives!

(declare (block) (standard-bindings) (extended-bindings))

(export CegarMicrosliceCbf.
        continuation-park!
        cegar-microslice-resume!
        lyapunov-loop-probe!
        cbf-admit-or-breathe!
        cegar-cbf-contract-admitted?
        cegar-microslice-geometry-valid?
        cegar-lyapunov-params-valid?
        cegar-cbf-barrier-params-valid?
        cegar-microslice-cbf-sealed?)

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/runtime
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(def +cegar-max-wave-tokens+ 32)
(def +cegar-max-milli+ 1000)

(.def (CegarMicrosliceCbf. self)
  engine-id: 'cegar-microslice-cbf
  role:      'pure-aot-scheme-cegar-microslice-lyapunov-and-cbf-coresidency)

(force-object CegarMicrosliceCbf.)

(def (cegar-microslice-geometry-valid?
       (layers : :fixnum) (start-layer : :fixnum) (end-layer : :fixnum)
       (full-b : :fixnum) (flen : :fixnum)
       (k-min : :fixnum) (k-max : :fixnum) (tau-milli : :fixnum) (max-cold : :fixnum)) => :boolean
  (and (fx> layers 0)
       (fx>= start-layer 0) (fx< start-layer end-layer) (fx<= end-layer layers)
       (fx> full-b 0) (fx<= full-b +cegar-max-wave-tokens+)
       (fx> flen 0) (fx= (fxmodulo flen full-b) 0)
       (fx> k-min 0) (fx<= k-min k-max)
       (fx>= tau-milli 0) (fx<= tau-milli +cegar-max-milli+)
       (fx>= max-cold 0)))

(def (cegar-lyapunov-params-valid?
       (max-iters : :fixnum) (damping-milli : :fixnum) (rho-max-milli : :fixnum)) => :boolean
  (and (fx>= max-iters 1)
       (fx> damping-milli 0) (fx<= damping-milli +cegar-max-milli+)
       (fx> rho-max-milli 0) (fx<= rho-max-milli +cegar-max-milli+)))

(def (cegar-cbf-barrier-params-valid? incoming-est-mb barrier-limit-mb min-headroom-mb) => :boolean
  (and (real? incoming-est-mb) (finite? incoming-est-mb) (>= incoming-est-mb 0)
       (real? barrier-limit-mb) (finite? barrier-limit-mb) (> barrier-limit-mb 0)
       (real? min-headroom-mb) (finite? min-headroom-mb) (>= min-headroom-mb 0)))

(def (cegar-microslice-cbf-sealed?) => :boolean
  (and (eq? (.@ CegarMicrosliceCbf. engine-id) 'cegar-microslice-cbf)
       (fx= +cegar-max-wave-tokens+ 32)
       (fx= +cegar-max-milli+ 1000)))

(def (%sw-handle sw)
  (let ((h (atomic-box-ref (.@ sw handle-box))))
    (unless h (error "SpineLdaWavefront closed" (.@ sw model-id)))
    h))

(def (%alist-ref a k)
  (let ((p (assq k a))) (if p (cdr p) (error "cegar-microslice-cbf missing key" k))))

(def (%now-ms)
  (fl* 1000.0 (exact->inexact (host-clock-now-s))))

(def (%collect-dirty-indices (dirty-mask : :fixnum) (full-b : :fixnum))
  (when (or (fx<= full-b 0) (fx> full-b +cegar-max-wave-tokens+) (fx< dirty-mask 0))
    (error "cegar-microslice-cbf: invalid dirty-mask or wave size" dirty-mask full-b))
  (let ((idx (make-u32vector full-b 0))
        (cnt 0))
    (let lp ((b 0))
      (when (fx< b full-b)
        (when (not (fx= (fxand (fxarithmetic-shift-right dirty-mask b) 1) 0))
          (u32vector-set! idx cnt b)
          (set! cnt (fx+ cnt 1)))
        (lp (fx+ b 1))))
    (values idx cnt)))

(def (%gather-router-slices (layers : :fixnum) (start-l : :fixnum) (end-l : :fixnum)
                            (full-b : :fixnum) (k-max : :fixnum)
                            (dirty-idx : :u32vector) (n-dirty : :fixnum)
                            (eids-u32 : :u32vector) (wts-f32 : :f32vector))
  (let* ((sub-stride  (fx* n-dirty k-max))
         (full-stride (fx* full-b  k-max))
         (sub-eids    (make-u32vector (fx* layers sub-stride) 0))
         (sub-wts     (make-f32vector (fx* layers sub-stride) 0.0)))
    (let llp ((L start-l))
      (when (fx< L end-l)
        (let ((fb (fx* L full-stride))
              (sb (fx* L sub-stride)))
          (let dlp ((i 0))
            (when (fx< i n-dirty)
              (let ((src (fx+ fb (fx* (u32vector-ref dirty-idx i) k-max)))
                    (dst (fx+ sb (fx* i k-max))))
                (let klp ((k 0))
                  (when (fx< k k-max)
                    (u32vector-set! sub-eids (fx+ dst k) (u32vector-ref eids-u32 (fx+ src k)))
                    (f32vector-set! sub-wts  (fx+ dst k) (f32vector-ref wts-f32  (fx+ src k)))
                    (klp (fx+ k 1)))))
              (dlp (fx+ i 1)))))
        (llp (fx+ L 1))))
    (values sub-eids sub-wts)))

(def (%wavefront-upload-act! hw-handle active-tokens act-f32)
  (let ((n  (f32vector-length act-f32))
        (f1 (make-f64vector 1 0.0))
        (u3 (make-u64vector 3 0)))
    (unless (= 1 (slda-hw-act-io! hw-handle 1 active-tokens 0 act-f32 n f1 u3))
      (error "wavefront-upload-act! failed" active-tokens n))
    #t))

(def (%wavefront-park-act! hw-handle wave-tokens parked-layer parity frame-f32)
  (let* ((cap (f32vector-length frame-f32))
         (f1  (make-f64vector 1 0.0))
         (u3  (make-u64vector 3 0))
         (ok  (slda-hw-act-io! hw-handle 2 wave-tokens (bitwise-and parity 1) frame-f32 cap f1 u3)))
    (unless (= 1 ok)
      (error "wavefront-park-act! failed" parked-layer parity cap))
    (let* ((hdim  (u64vector-ref u3 1))
           (elems (* wave-tokens hdim))
           (fp32b (* elems 4))
           (fp16b (* elems 2)))
      (.o (parked-layer := parked-layer)
          parity:           (bitwise-and parity 1)
          fp32-frame-bytes: fp32b
          fp16-equiv-bytes: fp16b))))

(def (continuation-park! sw parked-layer parity frame-f32)
  (%wavefront-park-act! (%sw-handle sw) (.@ sw wave) parked-layer parity frame-f32))

;; 100% AOT Scheme CEGAR Counterexample Micro-Slice Surgical Tail Escalation (`B -> B_bad`).
(def (cegar-microslice-resume! sw parked-frame-f32 dirty-mask-u32
                               eids-u32 wts-f32
                               k-max: (k-max 4)
                               k-min: (k-min 2)
                               tau-milli: (tau-milli 850)
                               max-cold: (max-cold 4)
                               align-mode: (align-mode 2)
                               start-layer: (start-layer 24)
                               end-layer: (end-layer 40)
                               release-cold-after: (release-cold-after 1)
                               full-wave-tokens: (full-wave-tokens 32)
                               out-merged-f32: (out-merged-f32 #f))
  (let* ((h      (%sw-handle sw))
         (layers (.@ sw layers))
         (full-b (if (fx> full-wave-tokens 0) full-wave-tokens (.@ sw wave)))
         (flen   (f32vector-length parked-frame-f32)))
    (unless (cegar-microslice-geometry-valid?
              layers start-layer end-layer full-b flen k-min k-max tau-milli max-cold)
      (error "cegar-microslice-resume!: invalid geometry or routing parameters"
             layers start-layer end-layer full-b flen k-min k-max tau-milli max-cold))
    (when (and out-merged-f32 (or (not (f32vector? out-merged-f32))
                                  (fx< (f32vector-length out-merged-f32) flen)))
      (error "cegar-microslice-resume!: out-merged-f32 buffer too small" flen))
    (let* ((H      (fxquotient flen full-b))
           (out    (or out-merged-f32 (make-f32vector flen 0.0)))
           (t0     (%now-ms)))
      (let-values (((dirty-idx n-dirty) (%collect-dirty-indices dirty-mask-u32 full-b)))
        (when (fx= n-dirty 0) (error "cegar-microslice-resume!: empty dirty-mask"))
        ;; 1. Gather ONLY `n-dirty` counterexample rows into compact Metal input buffer.
        (let ((in-dirty (make-f32vector (fx* n-dirty H) 0.0)))
          (let dlp ((i 0))
            (when (fx< i n-dirty)
              (let ((src (fx* (u32vector-ref dirty-idx i) H))
                    (dst (fx* i H)))
                (let clp ((d 0))
                  (when (fx< d H)
                    (f32vector-set! in-dirty (fx+ dst d) (f32vector-ref parked-frame-f32 (fx+ src d)))
                    (clp (fx+ d 1)))))
              (dlp (fx+ i 1))))
          (%wavefront-upload-act! h n-dirty in-dirty)
          ;; 2. Gather ONLY `n-dirty` router slices & run 100% Scheme Wavefront Runtime!
          (let-values (((sub-eids sub-wts)
                        (%gather-router-slices layers start-layer end-layer full-b k-max
                                               dirty-idx n-dirty eids-u32 wts-f32)))
            (let* ((res-dirty (make-f32vector (fx* n-dirty H) 0.0))
                   (wf        (scheme-run-wavefront-range!
                                sw sub-eids sub-wts
                                k-max: k-max k-min: k-min tau-milli: tau-milli
                                max-cold: max-cold align-mode: align-mode
                                active-tokens: n-dirty
                                start-layer: start-layer end-layer: end-layer
                                init-act?: #f in-parity: 0
                                release-cold?: (fx= release-cold-after 1)
                                out-act-f32: res-dirty)))
              ;; 3. Freeze clean slots bit-for-bit (`0 ppm`) & scatter upgraded dirty rows.
              (let clp ((k 0))
                (when (fx< k flen)
                  (f32vector-set! out k (f32vector-ref parked-frame-f32 k))
                  (clp (fx+ k 1))))
              (let ((dirty-l2sq 0.0)
                    (nan-inf    (%alist-ref wf 'nan-inf)))
                (let dlp ((i 0))
                  (when (fx< i n-dirty)
                    (let ((src (fx* i H))
                          (dst (fx* (u32vector-ref dirty-idx i) H)))
                      (let clp ((d 0))
                        (when (fx< d H)
                          (let ((v (f32vector-ref res-dirty (fx+ src d))))
                            (f32vector-set! out (fx+ dst d) v)
                            (if (finite? v)
                              (set! dirty-l2sq (fl+ dirty-l2sq (fl* v v)))
                              (set! nan-inf (fx+ nan-inf 1))))
                          (clp (fx+ d 1)))))
                    (dlp (fx+ i 1))))
                ;; 4. Verify `0 ppm` bit-exact freeze on all clean slots.
                (let ((clean-max 0.0))
                  (let blp ((b 0))
                    (when (fx< b full-b)
                      (when (fx= (fxand (fxarithmetic-shift-right dirty-mask-u32 b) 1) 0)
                        (let ((base (fx* b H)))
                          (let clp ((d 0))
                            (when (fx< d H)
                              (let ((diff (flabs (fl- (f32vector-ref out (fx+ base d))
                                                      (f32vector-ref parked-frame-f32 (fx+ base d))))))
                                (when (fl> diff clean-max) (set! clean-max diff)))
                              (clp (fx+ d 1))))))
                      (blp (fx+ b 1))))
                  (let ((v-wall (fl- (%now-ms) t0))
                        (v-nan  nan-inf))
                    (.o wall-ms:            v-wall
                        gpu-ms:             (%alist-ref wf 'gpu-ms)
                        wait-ms:            (%alist-ref wf 'wait-ms)
                        dirty-l2:           (flsqrt dirty-l2sq)
                        clean-max-diff-ppm: (fl* clean-max 1e6)
                        dirty-tok-s:        (if (fl> v-wall 0.0) (fl/ (exact->inexact n-dirty) (fl/ v-wall 1000.0)) 0.0)
                        layers-exec:        (fx- end-layer start-layer)
                        dirty-slots:        n-dirty
                        clean-slots:        (fx- full-b n-dirty)
                        cold-mmaps:         (%alist-ref wf 'cold-mmap-loads)
                        spine-hits:         (%alist-ref wf 'spine-hit-loads)
                        superblock-cbs:     (%alist-ref wf 'superblock-cbs)
                        peak-phys-mb:       (%alist-ref wf 'peak-phys-mb)
                        peak-mtl-mb:        (%alist-ref wf 'peak-mtl-mb)
                        anon-bytes:         0
                        raw-cold-demand:    (%alist-ref wf 'raw-cold-demand)
                        parked-frame-kb:    (fxquotient (fx+ (fx* flen 4) 1023) 1024)
                        nan-inf:            v-nan
                        merged-f32:         out)))))))))))

;; 100% AOT Scheme Empirical Discrete Lyapunov Contraction Gate (`h^(t+1) = h^(t) + gamma * F_hot(h^(t))`).
(def (lyapunov-loop-probe! sw parked-frame-f32 dirty-mask-u32
                           eids-u32 wts-f32
                           k-max: (k-max 4)
                           k-min: (k-min 2)
                           tau-milli: (tau-milli 850)
                           max-cold: (max-cold 4)
                           align-mode: (align-mode 2)
                           loop-start: (loop-start 16)
                           loop-end: (loop-end 24)
                           max-iters: (max-iters 2)
                           damping-milli: (damping-milli 250)
                           rho-max-milli: (rho-max-milli 950)
                           release-cold-after: (release-cold-after 1))
  (let* ((h      (%sw-handle sw))
         (layers (.@ sw layers))
         (full-b (fxmin (.@ sw wave) +cegar-max-wave-tokens+))
         (flen   (f32vector-length parked-frame-f32)))
    (unless (and (cegar-microslice-geometry-valid?
                   layers loop-start loop-end full-b flen k-min k-max tau-milli max-cold)
                 (cegar-lyapunov-params-valid? max-iters damping-milli rho-max-milli))
      (error "lyapunov-loop-probe!: invalid geometry or Lyapunov parameters"
             layers loop-start loop-end full-b flen max-iters damping-milli rho-max-milli))
    (let* ((H      (fxquotient flen full-b))
           (t0     (%now-ms)))
      (let-values (((dirty-idx n-dirty) (%collect-dirty-indices dirty-mask-u32 full-b)))
        (when (fx= n-dirty 0) (error "lyapunov-loop-probe!: empty dirty-mask"))
        (let* ((nelems (fx* n-dirty H))
               (h-cur  (make-f32vector nelems 0.0))
               (f-hot  (make-f32vector nelems 0.0))
               (h0-sq  0.0))
          (let dlp ((i 0))
            (when (fx< i n-dirty)
              (let ((src (fx* (u32vector-ref dirty-idx i) H))
                    (dst (fx* i H)))
                (let clp ((d 0))
                  (when (fx< d H)
                    (let ((v (f32vector-ref parked-frame-f32 (fx+ src d))))
                      (f32vector-set! h-cur (fx+ dst d) v)
                      (set! h0-sq (fl+ h0-sq (fl* v v))))
                    (clp (fx+ d 1)))))
              (dlp (fx+ i 1))))
          (let-values (((sub-eids sub-wts)
                        (%gather-router-slices layers loop-start loop-end full-b k-max
                                               dirty-idx n-dirty eids-u32 wts-f32)))
            (let ((h0-norm (flsqrt h0-sq))
                  (gamma   (fl/ (exact->inexact damping-milli) 1000.0))
                  (gpu-tot 0.0)
                  (d-prev  0.0)
                  (d1      0.0)
                  (d2      0.0)
                  (rho     999.0)
                  (cold-tot 0)
                  (nan-inf 0)
                  (iters   0))
              (let ilp ((it 0))
                (when (and (fx< it max-iters) (fx= nan-inf 0))
                  (%wavefront-upload-act! h n-dirty h-cur)
                  (let ((wf (scheme-run-wavefront-range!
                              sw sub-eids sub-wts
                              k-max: k-max k-min: k-min tau-milli: tau-milli
                              max-cold: max-cold align-mode: align-mode
                              active-tokens: n-dirty
                              start-layer: loop-start end-layer: loop-end
                              init-act?: #f in-parity: 0
                              release-cold?: (fx= release-cold-after 1)
                              out-act-f32: f-hot)))
                    (set! gpu-tot (fl+ gpu-tot (exact->inexact (%alist-ref wf 'gpu-ms))))
                    (set! cold-tot (fx+ cold-tot (%alist-ref wf 'cold-mmap-loads)))
                    (set! nan-inf (fx+ nan-inf (%alist-ref wf 'nan-inf)))
                    (let ((diff-sq 0.0))
                      (let klp ((k 0))
                        (when (fx< k nelems)
                          (let* ((step (fl* gamma (f32vector-ref f-hot k)))
                                 (hn   (fl+ (f32vector-ref h-cur k) step)))
                            (f32vector-set! h-cur k hn)
                            (if (finite? hn)
                              (set! diff-sq (fl+ diff-sq (fl* step step)))
                              (set! nan-inf (fx+ nan-inf 1))))
                          (klp (fx+ k 1))))
                      (let ((d-cur (flsqrt diff-sq)))
                        (if (fx= it 0)
                          (set! d1 d-cur)
                          (begin
                            (set! d2 d-cur)
                            (set! rho (if (fl> d-prev 1e-12) (fl/ d-cur d-prev) 999.0))))
                        (set! d-prev d-cur)
                        (set! iters (fx+ iters 1)))))
                  (ilp (fx+ it 1))))
              (let* ((v-wall  (fl- (%now-ms) t0))
                     (rho-lim (fl/ (exact->inexact rho-max-milli) 1000.0))
                     (rel-d1  (if (fl> h0-norm 1e-12) (fl/ d1 h0-norm) 0.0))
                     (ok?     (and (fx= nan-inf 0) (fx>= iters 2) (fl> rel-d1 1e-6) (fl> rho 0.0) (fl< rho rho-lim)))
                     (v-nan   nan-inf))
                (.o wall-ms:             v-wall
                    gpu-ms:              gpu-tot
                    delta1-norm:         d1
                    delta2-norm:         d2
                    rho-ratio:           rho
                    rel-step-d1:         rel-d1
                    iters-run:           iters
                    contracted-admitted: ok?
                    fallback-to-tail:    (not ok?)
                    cold-mmaps:          cold-tot
                    dirty-slots:         n-dirty
                    nan-inf:             v-nan)))))))))

;; 100% Pure-Scheme Control-Barrier Function (CBF) Dynamic Residency Barrier Controller!
(def (cbf-admit-or-breathe! sw-parked incoming-est-mb barrier-limit-mb
                            min-headroom-mb: (min-headroom-mb 4096))
  (unless (cegar-cbf-barrier-params-valid? incoming-est-mb barrier-limit-mb min-headroom-mb)
    (error "cbf-admit-or-breathe!: invalid CBF barrier parameters"
           incoming-est-mb barrier-limit-mb min-headroom-mb))
  (let* ((h    (%sw-handle sw-parked))
         (aud0 (memory-audit-4metric sw-parked min-headroom-mb))
         (b4   (make-u64vector 4 0))
         (dum  (make-u32vector 1 0)))
    (let ((mtl-before (cdr (assq 'mtl-alloc-mb aud0)))
          (cur-slots  (slda-hw-slot-ctrl! h 6 0 0 0 0 0 dum 0 b4))
          (aud        aud0)
          (breathed   0))
      (let lp ((cs cur-slots))
        (when (and (> (+ (cdr (assq 'mtl-alloc-mb aud)) incoming-est-mb) barrier-limit-mb)
                   (fx> cs 0))
          (let ((ns (fx- cs 1)))
            (when (fx= 1 (slda-hw-slot-ctrl! h 2 ns 0 0 0 0 dum 0 b4))
              ;; Keep Scheme `spine-eids-vec` in lockstep with breathed Metal 3 Tier-0 Spine!
              (let ((sv (.@ sw-parked spine-eids-vec)))
                (when sv
                  (let ((vlen (vector-length sv)))
                    (let slp ((L 0))
                      (when (fx< L vlen)
                        (let* ((old (vector-ref sv L))
                               (olen (u32vector-length old))
                               (keep (fxmin ns olen)))
                          (when (fx< keep olen)
                            (let ((nw (make-u32vector keep 0)))
                              (let ilp ((i 0))
                                (when (fx< i keep)
                                  (u32vector-set! nw i (u32vector-ref old i))
                                  (ilp (fx+ i 1))))
                              (vector-set! sv L nw))))
                        (slp (fx+ L 1)))))))
              (set! breathed (fx+ breathed 1))
              (set! aud (memory-audit-4metric sw-parked min-headroom-mb))
              (lp ns)))))
      (let* ((v-mtl-after  (cdr (assq 'mtl-alloc-mb aud)))
             (v-phys-after (cdr (assq 'phys-footprint-mb aud)))
             (v-headroom   (cdr (assq 'darwin-headroom-mb aud)))
             (v-projected  (+ v-mtl-after incoming-est-mb))
             (v-admitted?  (and (<= v-projected barrier-limit-mb)
                                (<= v-phys-after (max barrier-limit-mb 512))
                                (>= v-headroom min-headroom-mb)))
             (v-lim        barrier-limit-mb))
        (.o admitted?:          v-admitted?
            breathed-steps:     breathed
            mtl-before-mb:      mtl-before
            mtl-after-mb:       v-mtl-after
            projected-total-mb: v-projected
            barrier-limit-mb:   v-lim
            phys-after-mb:      v-phys-after
            headroom-after-mb:  v-headroom)))))

(def (cegar-cbf-contract-admitted? anon-bytes full-wave-tokens cegar-dirty-slots
                                   clean-freeze-ppm dirty-parity-ppm cold-red-pct
                                   lyapunov-checked co-resident-models barrier-limit-mb
                                   dual-mtl-mb dual-phys-mb darwin-headroom-mb nan-inf)
  (and (exact-integer? anon-bytes) (>= anon-bytes 0)
       (exact-integer? full-wave-tokens) (> full-wave-tokens 0)
       (exact-integer? cegar-dirty-slots) (> cegar-dirty-slots 0)
       (<= cegar-dirty-slots full-wave-tokens)
       (exact-integer? clean-freeze-ppm) (>= clean-freeze-ppm 0)
       (exact-integer? dirty-parity-ppm) (>= dirty-parity-ppm 0)
       (exact-integer? cold-red-pct) (>= cold-red-pct 0)
       (exact-integer? lyapunov-checked) (>= lyapunov-checked 0)
       (exact-integer? co-resident-models) (> co-resident-models 0)
       (exact-integer? barrier-limit-mb) (> barrier-limit-mb 0)
       (exact-integer? dual-mtl-mb) (>= dual-mtl-mb 0)
       (exact-integer? dual-phys-mb) (>= dual-phys-mb 0)
       (exact-integer? darwin-headroom-mb) (>= darwin-headroom-mb 0)
       (exact-integer? nan-inf) (>= nan-inf 0)
       (fx= (c-kont-idwr-cegar-cbf-admitted
              anon-bytes full-wave-tokens cegar-dirty-slots clean-freeze-ppm
              dirty-parity-ppm cold-red-pct lyapunov-checked co-resident-models
              barrier-limit-mb dual-mtl-mb dual-phys-mb darwin-headroom-mb nan-inf)
            1)))
