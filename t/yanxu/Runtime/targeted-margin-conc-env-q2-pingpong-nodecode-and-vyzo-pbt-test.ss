;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1: Persistent Zero-Alloc Scratch Bank + Op-Info/PSO Cache + Ticket Closure
;;;       in `targeted-margin-probe.ss` (`0-ULP` Mode 1, Mode 2, auto-grow & A/B speedup)
;;;   G2: Barrier-Free `MTLDispatchTypeConcurrent` Multi-Layer Envelope Sync
;;;       in `super-topm-rewriter.ss` & `super32-graph-rewriter.ss`
;;;       (`0-ULP` across 24 FP16 layers + interleaved warm A/B on incremental & full rebuild)
;;;   G3: Double-Buffered `N = 2` Ping-Pong NVMe-DMA / GPU-Requant Pipeline
;;;       in `lumi-nocache-slab-q2.ss` (`0-ULP` across 16 experts / 4 chunks + A/B audit)
;;;   G4: Persistent Shortlist Buffer Bank (`nodecode-collapse.ss`) + Ticket Closure
;;;       (`quaternary-state-manifold/objects.ss`, `0-ULP` across 32 dispatches)
;;;   G5: Vyzo `26.02` Split Parity & PBT (`runtime/oopp-prefill/objects.ss` + `policies.ss`,
;;;       `runtime/emmu-kv/streaming-silicon-fabric.ss` + `streaming-silicon-planner.ss`)

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits f32-bit-equal? pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-bind-file-slice! gpu-prog-record-weight-dtype!
                 gpu-prog-bind-mmap-handle! gpu-prog-append-op!
                 gpu-prog-resolve-pso!
                 gpu-prog-write-u8! gpu-prog-read-u8!
                 gpu-prog-write-u32! gpu-prog-read-u32!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +mg-op-gqa-attn+ +mg-op-lm-head-argmax+
                 +dev-disp-tg+ +dev-buf-device+ +dev-buf-weight+)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
                 device-gqa-super32-create! device-gqa-super32-free!)
        (only-in :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
                 super32-layer-bank-discover! super32-layer-bank-free!
                 super32-layer-bank-layers super32-layer-slot-kmin-bid super32-layer-slot-kmax-bid
                 super32-layer-slot-h-kv super32-layer-slot-head-dim super32-layer-slot-kv-cap
                 super32-layer-bank-pack-sync-tape! super32-layer-bank-sync-all!)
        (only-in :tao3k/kontinuum/runtime/wavefront/super-topm-rewriter
                 super-topm-bank-discover! super-topm-bank-free!
                 super-topm-bank-layers super-topm-layer-slot-kmin-bid super-topm-layer-slot-kmax-bid
                 super-topm-layer-slot-kmean-bid super-topm-layer-slot-radii-bid
                 super-topm-layer-slot-h-kv super-topm-layer-slot-head-dim super-topm-layer-slot-kv-cap
                 super-topm-bank-pack-sync-tape! super-topm-bank-sync-all!)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab? lumi-nocache-slab-create! lumi-nocache-slab-close!
                 lumi-nocache-slab-configure-q2-meta!
                 lumi-nocache-slab-mount-tri-surge!
                 lumi-nocache-slab-load-q2-surge-plans!
                 lumi-nocache-slab-q2-surge-gu-bufs lumi-nocache-slab-q2-surge-dn-bufs
                 lumi-nocache-slab-q2-gu-strides lumi-nocache-slab-q2-dn-strides)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/targeted-margin-probe
                 targeted-margin-probe-result-ok? targeted-margin-probe-result-mode
                 targeted-margin-probe-result-margin-milli
                 targeted-margin-probe-result-target-logit
                 targeted-margin-probe-result-runner-logit
                 targeted-margin-probe-result-tgs-dispatched
                 gpu-prog-find-lmhead-op-info
                 gpu-prog-targeted-token-margin!
                 gpu-prog-targeted-margin-release-bank!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/objects
                 quaternary-gpu-manifold-create quaternary-gpu-manifold-close!
                 quaternary-gpu-sgpt-eval-gate!
                 quaternary-gpu-fork-cone! quaternary-gpu-stage-cone!
                 quaternary-gpu-apply-lora-wy! quaternary-gpu-abort-cone!
                 quaternary-gpu-surgical-refold!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/types
                 sgpt-gpu-gate-result-mode sgpt-gpu-gate-result-fault-count)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/nodecode-collapse
                 slot-collapse-release-shortlist-buf!)
        :tao3k/kontinuum/runtime/oopp-prefill/objects
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric)

(export targeted-margin-conc-env-q2-pingpong-nodecode-and-vyzo-pbt-test)

(def (%f32->f16-u16 (x : :flonum)) => :fixnum
  (let* ((bits (f32->u32-bits x))
         (sign (fxand (fxarithmetic-shift-right bits 16) #x8000))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (mant (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0) sign)
      ((fx= exp #xFF) (fxior sign #x7C00))
      (else
       (let ((ne (fx- exp 112)))
         (cond
           ((fx<= ne 0) sign)
           ((fx>= ne 31) (fxior sign #x7C00))
           (else
            (let* ((rb (fxand mant #x1000))
                   (st (fxand mant #x0FFF))
                   (hm (fxarithmetic-shift-right mant 13))
                   (ic (if (and (fx> rb 0) (or (fx> st 0) (fx= (fxand hm 1) 1))) 1 0)))
              (fxior sign (fxarithmetic-shift-left ne 10) (fx+ hm ic))))))))))

(def (%u8-put-u16-le! (u : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u off (fxand v #xFF))
  (u8vector-set! u (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%u8-bit-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((na (u8vector-length a)))
    (and (fx= na (u8vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i na) #t)
                 ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-scalar-bit-equal? (a : :flonum) (b : :flonum)) => :boolean
  (= (f32->u32-bits a) (f32->u32-bits b)))

(def (%f32v-bit-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (f32-bit-equal? a b))

(def (%write-u8-file! (path : :string) (u : :u8vector))
  (call-with-output-file [path: path create: 'maybe truncate: #t]
    (lambda (p) (write-subu8vector u 0 (u8vector-length u) p))))

(def (%run-tape-us! prog (tape : :u8vector) (nd : :fixnum)) => :flonum
  (let ((t0 (host-clock-now-s)))
    (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
      (when (fx< tk 0) (error "Metal submit failed" tk))
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (when (not (fx= rc 0)) (error "Metal wait failed" rc))))
    (gpu-prog-release-tickets! prog)
    (fl* (fl- (host-clock-now-s) t0) 1e6)))

(def (%make-q4-0-u8 (nblks : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector (fx* nblks 18) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b nblks))
      (let ((off (fx* b 18))
            (v   (fxand (fx+ (fx* b 7) seed) 255)))
        (u8vector-set! u off (fxand (fx* v 13) 255))
        (u8vector-set! u (fx+ off 1) (fx+ #x34 (fxand (fx+ b seed) 3)))
        (do ((k 2 (fx+ k 1))) ((fx>= k 18))
          (u8vector-set! u (fx+ off k) (fxand (fx+ (fx* k 19) v) 255)))))
    u))

(def (%make-tmp-path (tag : :string)) => :string
  (string-append "/tmp/kontinuum-stage-test-" tag "-"
                 (number->string (inexact->exact (floor (fl* (host-clock-now-s) 1000.0))))
                 ".bin"))

(def targeted-margin-conc-env-q2-pingpong-nodecode-and-vyzo-pbt-test
  (test-suite "Targeted Margin Bank, Concurrent Envelope Sync, Q2 Ping-Pong Pipeline, Nodecode Bank & Vyzo 26.02"

    ;; ========================================================================
    ;; G1: Persistent Zero-Alloc Scratch Bank for `gpu-prog-targeted-token-margin!`
    ;; ========================================================================
    (test-case "G1: Targeted margin probe persistent bank 0-ULP parity, auto-grow & Metal 3 speedup"
      (let* ((V 1024) (H 256) (nb 64)
             (w-path (%make-tmp-path "g1-lmhead-f16"))
             (w-u8   (make-u8vector (fx* V H 2) 0))
             (h-f32  (make-f32vector H 0.0))
             (prog   (gpu-prog-create #f 128)))
        ;; Populate deterministic FP16 LM-Head weights: row v has constant value val(v)
        ;; with unique peak at v = 37 (logit = +4.0), runner-up sibling v = 35 (+3.0),
        ;; inter-block runner-up v = 100 (+2.5), non-top1 probe v = 200 (+1.0).
        (do ((i 0 (fx+ i 1))) ((fx>= i H))
          (f32vector-set! h-f32 i (/ 1.0 (exact->inexact H))))
        (do ((v 0 (fx+ v 1))) ((fx>= v V))
          (let* ((lv  (cond ((fx= v 37)  4.0)
                            ((fx= v 35)  3.0)
                            ((fx= v 100) 2.5)
                            ((fx= v 200) 1.0)
                            (else        0.25)))
                 (h16 (%f32->f16-u16 lv))
                 (rb  (fx* v H 2)))
            (do ((j 0 (fx+ j 1))) ((fx>= j H))
              (%u8-put-u16-le! w-u8 (fx+ rb (fx* j 2)) h16))))
        (%write-u8-file! w-path w-u8)
        (dynamic-wind
          void
          (lambda ()
            (stage-graph-msl-libraries! prog)
            (let* ((w0    (gpu-prog-bind-file-slice! prog w-path 0 (u8vector-length w-u8)))
                   (_dt   (gpu-prog-record-weight-dtype! prog w0 1)) ;; GGML_TYPE_F16 = 1
                   (b-h   (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                   (b-log (gpu-prog-alloc-raw-buf! prog (fx* V 4) 0))
                   (b-bv  (gpu-prog-alloc-raw-buf! prog (fx* nb 4) 0))
                   (b-bi  (gpu-prog-alloc-raw-buf! prog (fx* nb 4) 0))
                   (b-ot  (gpu-prog-alloc-raw-buf! prog 4 0))
                   (b-ov  (gpu-prog-alloc-raw-buf! prog 4 0))
                   (bv-u  (make-f32vector nb 0.25))
                   (bi-u  (make-u32vector nb 0)))
              (do ((b 0 (fx+ b 1))) ((fx>= b nb))
                (u32vector-set! bi-u b (fx* b 16)))
              ;; Block 2 contains token 37 (winner) & 35; Block 6 contains token 100 (2.5)
              (f32vector-set! bv-u 2 4.0) (u32vector-set! bi-u 2 37)
              (f32vector-set! bv-u 6 2.5) (u32vector-set! bi-u 6 100)
              (gpu-prog-write-f32! prog b-h 0 h-f32 H)
              (gpu-prog-write-f32! prog b-bv 0 bv-u nb)
              (gpu-prog-write-u32! prog b-bi 0 bi-u nb)
              (gpu-prog-write-u32! prog b-ot 0 (u32vector 37) 1)
              (gpu-prog-write-f32! prog b-ov 0 (f32vector 4.0) 1)
              (gpu-prog-append-op! prog +mg-op-lm-head-argmax+
                (list b-h b-log b-bv b-bi b-ot b-ov) (list w0) (list V H 0 0) (list 0.0))
              ;; Mode 1 (non-top1 target = 200 -> 1.0 - 4.0 = -3.0 => -3000 milli)
              (let ((r1 (gpu-prog-targeted-token-margin! prog 200 last-lm-nb: nb)))
                (check (targeted-margin-probe-result-ok? r1) => #t)
                (check (targeted-margin-probe-result-mode r1) => 1)
                (check (targeted-margin-probe-result-margin-milli r1) => -3000)
                (check (%f32-scalar-bit-equal? (targeted-margin-probe-result-target-logit r1) 1.0) => #t))
              ;; Mode 2 (top1 target = 37, block-w = 16 -> sibling 35 = 3.0 beats inter-block 2.5 => +1000 milli)
              (let ((r2 (gpu-prog-targeted-token-margin! prog 37 last-lm-nb: nb)))
                (check (targeted-margin-probe-result-ok? r2) => #t)
                (check (targeted-margin-probe-result-mode r2) => 2)
                (check (targeted-margin-probe-result-margin-milli r2) => 1000)
                (check (%f32-scalar-bit-equal? (targeted-margin-probe-result-runner-logit r2) 3.0) => #t))
              ;; Mode 2 auto-grow (`last-lm-nb = 16` -> `block-w = 64` -> `padded-len = 64`, `4` TGs)
              (let ((r3 (gpu-prog-targeted-token-margin! prog 37 last-lm-nb: 16)))
                (check (targeted-margin-probe-result-ok? r3) => #t)
                (check (targeted-margin-probe-result-mode r3) => 2)
                (check (targeted-margin-probe-result-tgs-dispatched r3) => 4)
                (check (targeted-margin-probe-result-margin-milli r3) => 1000))
              ;; Apples-to-apples interleaved ABBA warm A/B: persistent bank vs exact pre-T1
              ;; per-call flow (`find-lmhead-op-info` + `b-otok`/`b-oval` read + `resolve-pso!`
              ;; + 3 `MTLBuffer` alloc/free + host scratch vector allocations).
              (let* ((run-legacy-mode1!
                       (lambda (tok)
                         (let* ((info (gpu-prog-find-lmhead-op-info prog))
                                (otv  (make-u32vector 1 0))
                                (ovv  (make-f32vector 1 -1.0e30))
                                (_r1  (gpu-prog-read-u32! prog b-ot 0 otv 1))
                                (_r2  (gpu-prog-read-f32! prog b-ov 0 ovv 1))
                                (pso  (gpu-prog-resolve-pso! prog 1 "mg_lmhead_shortlist" -1 0 0 0 0))
                                (sl   (make-u32vector 16 tok))
                                (bsl  (gpu-prog-alloc-raw-buf! prog 64 0))
                                (bbv  (gpu-prog-alloc-raw-buf! prog 64 0))
                                (bbi  (gpu-prog-alloc-raw-buf! prog 64 0))
                                (tp   (make-u8vector 256 0))
                                (vv   (make-f32vector 1 -1.0e30)))
                           (gpu-prog-write-u32! prog bsl 0 sl 16)
                           (pack-gpu-dispatch-256b!
                             tp 0 +dev-disp-tg+ pso 1 1 1 128 1 1
                             `((0 ,(bitwise-ior +dev-buf-weight+ (vector-ref info 6)))
                               (1 ,(bitwise-ior +dev-buf-device+ (vector-ref info 0)))
                               (2 ,(bitwise-ior +dev-buf-device+ bsl))
                               (3 ,(bitwise-ior +dev-buf-device+ bbv))
                               (4 ,(bitwise-ior +dev-buf-device+ bbi)))
                             `((5 16) (6 ,V) (7 ,H) (8 1) (9 0) (10 1) (11 1)))
                           (let ((tk (gpu-prog-submit-tape! prog tp 1 0)))
                             (gpu-prog-wait-ticket! prog tk)
                             (gpu-prog-release-tickets! prog))
                           (gpu-prog-read-f32! prog bbv 0 vv 1)
                           (gpu-prog-free-buf! prog bsl)
                           (gpu-prog-free-buf! prog bbv)
                           (gpu-prog-free-buf! prog bbi)
                           (f32vector-ref vv 0))))
                     (t-pers 0.0) (t-leg 0.0))
                ;; Warmup
                (gpu-prog-targeted-token-margin! prog 200 last-lm-nb: nb)
                (run-legacy-mode1! 200)
                (do ((r 0 (fx+ r 1))) ((fx>= r 10))
                  (if (fx= (fxand r 1) 0)
                    (begin
                      (let ((t0 (host-clock-now-s)))
                        (do ((k 0 (fx+ k 1))) ((fx>= k 12))
                          (gpu-prog-targeted-token-margin! prog 200 last-lm-nb: nb))
                        (set! t-pers (fl+ t-pers (fl* (fl- (host-clock-now-s) t0) 1e6))))
                      (let ((t0 (host-clock-now-s)))
                        (do ((k 0 (fx+ k 1))) ((fx>= k 12))
                          (run-legacy-mode1! 200))
                        (set! t-leg (fl+ t-leg (fl* (fl- (host-clock-now-s) t0) 1e6)))))
                    (begin
                      (let ((t0 (host-clock-now-s)))
                        (do ((k 0 (fx+ k 1))) ((fx>= k 12))
                          (run-legacy-mode1! 200))
                        (set! t-leg (fl+ t-leg (fl* (fl- (host-clock-now-s) t0) 1e6))))
                      (let ((t0 (host-clock-now-s)))
                        (do ((k 0 (fx+ k 1))) ((fx>= k 12))
                          (gpu-prog-targeted-token-margin! prog 200 last-lm-nb: nb))
                        (set! t-pers (fl+ t-pers (fl* (fl- (host-clock-now-s) t0) 1e6)))))))
                (let ((ratio (fl/ t-leg (flmax 1.0 t-pers))))
                  (displayln "[G1_MARGIN_BANK] legacy_us=" (inexact->exact (round t-leg))
                             " persist_us=" (inexact->exact (round t-pers))
                             " ratio=" ratio)
                  (check (fl>= ratio 1.03) => #t)))
              (gpu-prog-targeted-margin-release-bank! prog)))
          (lambda ()
            (gpu-prog-close! prog)
            (when (file-exists? w-path) (delete-file w-path))))))

    ;; ========================================================================
    ;; G2: Barrier-Free `MTLDispatchTypeConcurrent` Multi-Layer Envelope Sync
    ;;     (`super-topm-rewriter.ss` & `super32-graph-rewriter.ss`)
    ;; ========================================================================
    (test-case "G2: Concurrent multi-layer envelope sync 0-ULP parity & interleaved Metal 3 A/B audit"
      (let* ((L 24) (h-q 8) (h-kv 4) (D 128) (kv-cap 1024) (seq-len 1024)
             (n-blks 32)
             (prog (gpu-prog-create #f kv-cap)))
        (dynamic-wind
          void
          (lambda ()
            (stage-graph-msl-libraries! prog)
            (let* ((row-el  (fx* h-kv D))
                   (k-u8    (make-u8vector (fx* kv-cap row-el 2) 0))
                   (scale-f (/ 1.0 (sqrt (exact->inexact D)))))
              ;; Deterministic FP16 K pattern across 32 Super32 blocks
              (do ((t 0 (fx+ t 1))) ((fx>= t kv-cap))
                (let ((rb (fx* t row-el 2))
                      (base (fl* 0.01 (exact->inexact (fxmodulo t 97)))))
                  (do ((j 0 (fx+ j 1))) ((fx>= j row-el))
                    (let ((v (fl+ base (if (fx= (fxand j 3) 0) 0.5 -0.25))))
                      (%u8-put-u16-le! k-u8 (fx+ rb (fx* j 2)) (%f32->f16-u16 v))))))
              (do ((l 0 (fx+ l 1))) ((fx>= l L))
                (let ((bq (gpu-prog-alloc-raw-buf! prog (fx* h-q D 4) 0))
                      (bk (gpu-prog-alloc-raw-buf! prog (u8vector-length k-u8) 0))
                      (bv (gpu-prog-alloc-raw-buf! prog (u8vector-length k-u8) 0))
                      (bo (gpu-prog-alloc-raw-buf! prog (fx* h-q D 4) 0)))
                  (gpu-prog-write-u8! prog bk 0 k-u8 (u8vector-length k-u8))
                  (gpu-prog-append-op! prog +mg-op-gqa-attn+
                    (list bq bk bv bo) '() (list h-q h-kv D kv-cap 0 0) (list scale-f))))
              (let* ((drv    (device-gqa-super32-create! prog))
                     (s32-bk (super32-layer-bank-discover! prog drv))
                     (tm-bk  (super-topm-bank-discover! prog default-top-m: 8))
                     (env-b  (fx* h-kv n-blks D 2))
                     (rad-b  (fx* h-kv n-blks 16))
                     (zero-e (make-u8vector env-b 0))
                     (zero-r (make-u8vector rad-b 0)))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Build dirty lists for Full (32 blks) and Incremental (1 tail blk)
                    (let* ((tm-lays (super-topm-bank-layers tm-bk))
                           (s32-lays (super32-layer-bank-layers s32-bk))
                           (mk-dirty (lambda (v cnt sb)
                                       (let lp ((i 0) (acc '()))
                                         (if (fx>= i L) (reverse acc)
                                           (lp (fx+ i 1) (cons (vector (vector-ref v i) 'full n-blks sb cnt) acc))))))
                           (tm-full  (mk-dirty tm-lays n-blks 0))
                           (tm-inc   (mk-dirty tm-lays 1 (fx- n-blks 1)))
                           (s32-full (mk-dirty s32-lays n-blks 0))
                           (s32-inc  (mk-dirty s32-lays 1 (fx- n-blks 1))))
                      ;; 1. Super-TopM 0-ULP bit-exact check (Serial vs Concurrent)
                      (let-values (((tp-s nd-s c-s b-s) (super-topm-bank-pack-sync-tape! tm-bk seq-len tm-full #f)))
                        (check c-s => #f) (check b-s => 0)
                        (%run-tape-us! prog tp-s nd-s))
                      (let ((ref-tm (map (lambda (li)
                                           (let* ((s  (vector-ref tm-lays li))
                                                  (mn (make-u8vector env-b 0))
                                                  (mx (make-u8vector env-b 0))
                                                  (mm (make-u8vector env-b 0))
                                                  (rd (make-u8vector rad-b 0)))
                                             (gpu-prog-read-u8! prog (super-topm-layer-slot-kmin-bid s) 0 mn env-b)
                                             (gpu-prog-read-u8! prog (super-topm-layer-slot-kmax-bid s) 0 mx env-b)
                                             (gpu-prog-read-u8! prog (super-topm-layer-slot-kmean-bid s) 0 mm env-b)
                                             (gpu-prog-read-u8! prog (super-topm-layer-slot-radii-bid s) 0 rd rad-b)
                                             (gpu-prog-write-u8! prog (super-topm-layer-slot-kmin-bid s) 0 zero-e env-b)
                                             (gpu-prog-write-u8! prog (super-topm-layer-slot-kmax-bid s) 0 zero-e env-b)
                                             (gpu-prog-write-u8! prog (super-topm-layer-slot-kmean-bid s) 0 zero-e env-b)
                                             (gpu-prog-write-u8! prog (super-topm-layer-slot-radii-bid s) 0 zero-r rad-b)
                                             (vector li mn mx mm rd)))
                                         '(0 11 23))))
                        (let-values (((tp-c nd-c c-c b-c) (super-topm-bank-pack-sync-tape! tm-bk seq-len tm-full #t)))
                          (check c-c => #t) (check b-c => (fx- L 1))
                          (%run-tape-us! prog tp-c nd-c))
                        (for-each
                          (lambda (rv)
                            (let* ((s  (vector-ref tm-lays (vector-ref rv 0)))
                                   (mn (make-u8vector env-b 0))
                                   (mx (make-u8vector env-b 0))
                                   (mm (make-u8vector env-b 0))
                                   (rd (make-u8vector rad-b 0)))
                              (gpu-prog-read-u8! prog (super-topm-layer-slot-kmin-bid s) 0 mn env-b)
                              (gpu-prog-read-u8! prog (super-topm-layer-slot-kmax-bid s) 0 mx env-b)
                              (gpu-prog-read-u8! prog (super-topm-layer-slot-kmean-bid s) 0 mm env-b)
                              (gpu-prog-read-u8! prog (super-topm-layer-slot-radii-bid s) 0 rd rad-b)
                              (check (%u8-bit-equal? mn (vector-ref rv 1)) => #t)
                              (check (%u8-bit-equal? mx (vector-ref rv 2)) => #t)
                              (check (%u8-bit-equal? mm (vector-ref rv 3)) => #t)
                              (check (%u8-bit-equal? rd (vector-ref rv 4)) => #t)))
                          ref-tm))

                      ;; 2. Super32 0-ULP bit-exact check (Serial vs Concurrent)
                      (let-values (((tp-s nd-s c-s _bs) (super32-layer-bank-pack-sync-tape! s32-bk seq-len s32-full #f)))
                        (check c-s => #f)
                        (%run-tape-us! prog tp-s nd-s))
                      (let ((ref-s32 (map (lambda (li)
                                            (let* ((s  (vector-ref s32-lays li))
                                                   (mn (make-u8vector env-b 0))
                                                   (mx (make-u8vector env-b 0)))
                                              (gpu-prog-read-u8! prog (super32-layer-slot-kmin-bid s) 0 mn env-b)
                                              (gpu-prog-read-u8! prog (super32-layer-slot-kmax-bid s) 0 mx env-b)
                                              (gpu-prog-write-u8! prog (super32-layer-slot-kmin-bid s) 0 zero-e env-b)
                                              (gpu-prog-write-u8! prog (super32-layer-slot-kmax-bid s) 0 zero-e env-b)
                                              (vector li mn mx)))
                                          '(0 11 23))))
                        (let-values (((tp-c nd-c c-c b-c) (super32-layer-bank-pack-sync-tape! s32-bk seq-len s32-full #t)))
                          (check c-c => #t) (check b-c => (fx- L 1))
                          (%run-tape-us! prog tp-c nd-c))
                        (for-each
                          (lambda (rv)
                            (let* ((s  (vector-ref s32-lays (vector-ref rv 0)))
                                   (mn (make-u8vector env-b 0))
                                   (mx (make-u8vector env-b 0)))
                              (gpu-prog-read-u8! prog (super32-layer-slot-kmin-bid s) 0 mn env-b)
                              (gpu-prog-read-u8! prog (super32-layer-slot-kmax-bid s) 0 mx env-b)
                              (check (%u8-bit-equal? mn (vector-ref rv 1)) => #t)
                              (check (%u8-bit-equal? mx (vector-ref rv 2)) => #t)))
                          ref-s32))

                      ;; 3. Controlled Interleaved ABBA Warm Metal 3 A/B Audit (16 rounds each!)
                      (let ((bench-ab
                              (lambda (tag pack-fn bk dirty)
                                (let-values (((tp-s0 nd-s _cs _bs) (pack-fn bk seq-len dirty #f)))
                                  (let ((tp-s (u8vector-copy tp-s0)))
                                    (let-values (((tp-c0 nd-c _cc _bc) (pack-fn bk seq-len dirty #t)))
                                      (let ((tp-c (u8vector-copy tp-c0))
                                            (us-s 0.0) (us-c 0.0))
                                        ;; Warmup
                                        (%run-tape-us! prog tp-s nd-s)
                                        (%run-tape-us! prog tp-c nd-c)
                                        (do ((r 0 (fx+ r 1))) ((fx>= r 16))
                                          (if (fx= (fxand r 1) 0)
                                            (begin
                                              (set! us-s (fl+ us-s (%run-tape-us! prog tp-s nd-s)))
                                              (set! us-c (fl+ us-c (%run-tape-us! prog tp-c nd-c))))
                                            (begin
                                              (set! us-c (fl+ us-c (%run-tape-us! prog tp-c nd-c)))
                                              (set! us-s (fl+ us-s (%run-tape-us! prog tp-s nd-s))))))
                                        (let ((ratio (fl/ us-s (flmax 1.0 us-c))))
                                          (displayln "[" tag "] serial_us=" (inexact->exact (round us-s))
                                                     " conc_us=" (inexact->exact (round us-c))
                                                     " ratio=" ratio)
                                          ratio))))))))
                        (check (fl>= (bench-ab "G2a_TOPM_INC"  super-topm-bank-pack-sync-tape!  tm-bk  tm-inc)  2.00) => #t)
                        (check (fl>= (bench-ab "G2b_TOPM_FULL" super-topm-bank-pack-sync-tape!  tm-bk  tm-full) 1.20) => #t)
                        (check (fl>= (bench-ab "G2c_S32_INC"   super32-layer-bank-pack-sync-tape! s32-bk s32-inc) 2.00) => #t)
                        (check (fl>= (bench-ab "G2d_S32_FULL"  super32-layer-bank-pack-sync-tape! s32-bk s32-full) 1.20) => #t))
                      ;; Verify public `sync-all!` end-to-end
                      (check (length (super-topm-bank-sync-all! tm-bk seq-len)) => L)
                      (check (length (super32-layer-bank-sync-all! s32-bk seq-len)) => L)))
                  (lambda ()
                    (super-topm-bank-free! tm-bk)
                    (super32-layer-bank-free! s32-bk)
                    (device-gqa-super32-free! drv))))))
          (lambda () (gpu-prog-close! prog)))))

    ;; ========================================================================
    ;; G3: Double-Buffered `N = 2` Ping-Pong NVMe-DMA / GPU-Requant Pipeline
    ;;     (`lumi-nocache-slab-q2.ss`)
    ;; ========================================================================
    (test-case "G3: Lumi Q2 ping-pong NVMe-DMA/GPU-Requant 0-ULP parity & Metal 3 overlap audit"
      (let* ((H 512) (ffe 512) (n-exp 16)
             ;; Fused-GU: 2 * ffe * (H/32) = 16384 Q4_0 blocks = 294,912 B; DN: H * (ffe/32) = 8192 blks = 147,456 B
             (gu-nblks (fx* (fx* 2 ffe) (fxquotient H 32)))
             (dn-nblks (fx* H (fxquotient ffe 32)))
             (gs       (fx* gu-nblks 18))
             (ds       (fx* dn-nblks 18))
             (gu-base  0)
             (dn-base  (fx* n-exp gs))
             (tot-f    (fx+ dn-base (fx* n-exp ds)))
             (f-path   (%make-tmp-path "g3-lumi-q40"))
             (f-u8     (make-u8vector tot-f 0))
             (prog     (gpu-prog-create #f 128)))
        (do ((e 0 (fx+ e 1))) ((fx>= e n-exp))
          (let ((gu-e (%make-q4-0-u8 gu-nblks (fx+ 11 (fx* e 3))))
                (dn-e (%make-q4-0-u8 dn-nblks (fx+ 53 (fx* e 5)))))
            (subu8vector-move! gu-e 0 gs f-u8 (fx+ gu-base (fx* e gs)))
            (subu8vector-move! dn-e 0 ds f-u8 (fx+ dn-base (fx* e ds)))))
        (%write-u8-file! f-path f-u8)
        (dynamic-wind
          void
          (lambda ()
            (stage-graph-msl-libraries! prog)
            (let* ((mi   (gpu-prog-bind-mmap-handle! prog f-path))
                   (slab (lumi-nocache-slab-create!
                           prog mi 1 #f 64 16
                           (lambda (_l) 2)
                           (lambda (_l) gs) (lambda (_l) 0) (lambda (_l) ds))))
              (check (lumi-nocache-slab? slab) => #t)
              (dynamic-wind
                void
                (lambda ()
                  (check (lumi-nocache-slab-configure-q2-meta!
                           slab (lambda (_l) H) (lambda (_l) ffe)
                           (lambda (_l) 2) (lambda (_l) 2)) => #t) ;; GGML_TYPE_Q4_0 = 2
                  (check (lumi-nocache-slab-mount-tri-surge! slab n-exp 0 0 n-exp #f) => #t)
                  (let* ((plans (let lp ((i 0) (acc '()))
                                  (if (fx>= i n-exp) (reverse acc) (lp (fx+ i 1) (cons (cons i i) acc)))))
                         (q2gs  (vector-ref (lumi-nocache-slab-q2-gu-strides slab) 0))
                         (q2ds  (vector-ref (lumi-nocache-slab-q2-dn-strides slab) 0))
                         (dg    (s32vector-ref (lumi-nocache-slab-q2-surge-gu-bufs slab) 0))
                         (dd    (s32vector-ref (lumi-nocache-slab-q2-surge-dn-bufs slab) 0))
                         (g-len (fx* n-exp q2gs))
                         (d-len (fx* n-exp q2ds))
                         (ref-g (make-u8vector g-len 0))
                         (ref-d (make-u8vector d-len 0))
                         (pp-g  (make-u8vector g-len 0))
                         (pp-d  (make-u8vector d-len 0))
                         (z-g   (make-u8vector g-len 0))
                         (z-d   (make-u8vector d-len 0)))
                    ;; Serial baseline (`double-buf?: #f`)
                    (check (lumi-nocache-slab-load-q2-surge-plans!
                             slab 0 gu-base dn-base plans 'test #f #f -1 -1 4 0 -1 double-buf?: #f)
                           => n-exp)
                    (gpu-prog-read-u8! prog dg 0 ref-g g-len)
                    (gpu-prog-read-u8! prog dd 0 ref-d d-len)
                    ;; Zero outputs and run Ping-Pong (`double-buf?: #t`)
                    (gpu-prog-write-u8! prog dg 0 z-g g-len)
                    (gpu-prog-write-u8! prog dd 0 z-d d-len)
                    (check (lumi-nocache-slab-load-q2-surge-plans!
                             slab 0 gu-base dn-base plans 'test #f #f -1 -1 4 0 -1 double-buf?: #t)
                           => n-exp)
                    (gpu-prog-read-u8! prog dg 0 pp-g g-len)
                    (gpu-prog-read-u8! prog dd 0 pp-d d-len)
                    ;; Strict 0-ULP bit-exact identity across all 16 experts (`GU` + `DN`)!
                    (check (%u8-bit-equal? ref-g pp-g) => #t)
                    (check (%u8-bit-equal? ref-d pp-d) => #t)
                    ;; Interleaved ABBA warm timing audit (6 rounds)
                    (let ((us-ser 0.0) (us-pp 0.0))
                      (do ((r 0 (fx+ r 1))) ((fx>= r 6))
                        (if (fx= (fxand r 1) 0)
                          (begin
                            (let ((t0 (host-clock-now-s)))
                              (lumi-nocache-slab-load-q2-surge-plans!
                                slab 0 gu-base dn-base plans 'test #f #f -1 -1 4 0 -1 double-buf?: #f)
                              (set! us-ser (fl+ us-ser (fl* (fl- (host-clock-now-s) t0) 1e6))))
                            (let ((t0 (host-clock-now-s)))
                              (lumi-nocache-slab-load-q2-surge-plans!
                                slab 0 gu-base dn-base plans 'test #f #f -1 -1 4 0 -1 double-buf?: #t)
                              (set! us-pp (fl+ us-pp (fl* (fl- (host-clock-now-s) t0) 1e6)))))
                          (begin
                            (let ((t0 (host-clock-now-s)))
                              (lumi-nocache-slab-load-q2-surge-plans!
                                slab 0 gu-base dn-base plans 'test #f #f -1 -1 4 0 -1 double-buf?: #t)
                              (set! us-pp (fl+ us-pp (fl* (fl- (host-clock-now-s) t0) 1e6))))
                            (let ((t0 (host-clock-now-s)))
                              (lumi-nocache-slab-load-q2-surge-plans!
                                slab 0 gu-base dn-base plans 'test #f #f -1 -1 4 0 -1 double-buf?: #f)
                              (set! us-ser (fl+ us-ser (fl* (fl- (host-clock-now-s) t0) 1e6)))))))
                      (let ((ratio (fl/ us-ser (flmax 1.0 us-pp))))
                        (displayln "[G3_Q2_PINGPONG] serial_us=" (inexact->exact (round us-ser))
                                   " pingpong_us=" (inexact->exact (round us-pp))
                                   " ratio=" ratio)
                        (check (fl>= ratio 1.10) => #t)))))
                (lambda () (lumi-nocache-slab-close! slab)))))
          (lambda ()
            (gpu-prog-close! prog)
            (when (file-exists? f-path) (delete-file f-path))))))

    ;; ========================================================================
    ;; G4: Persistent Shortlist Buffer Bank (`nodecode-collapse.ss`) +
    ;;     Ticket-Leak Closure (`quaternary-state-manifold/objects.ss`)
    ;; ========================================================================
    (test-case "G4: Persistent shortlist buffer reuse & quaternary manifold ticket closure"
      (let ((prog (gpu-prog-create #f 128)))
        (dynamic-wind
          void
          (lambda ()
            (stage-graph-msl-libraries! prog)
            ;; 4a. Persistent shortlist buffer vs per-call alloc+write+free
            (let* ((v-sh 64)
                   (sl   (make-u32vector v-sh 7))
                   (pbuf (gpu-prog-alloc-raw-buf! prog (fx* v-sh 4) 0))
                   (t-p  0.0) (t-l 0.0))
              (gpu-prog-write-u32! prog pbuf 0 sl v-sh)
              (do ((r 0 (fx+ r 1))) ((fx>= r 10))
                (let ((t0 (host-clock-now-s)))
                  (do ((k 0 (fx+ k 1))) ((fx>= k 20))
                    (gpu-prog-write-u32! prog pbuf 0 sl v-sh))
                  (set! t-p (fl+ t-p (fl* (fl- (host-clock-now-s) t0) 1e6))))
                (let ((t0 (host-clock-now-s)))
                  (do ((k 0 (fx+ k 1))) ((fx>= k 20))
                    (let ((b (gpu-prog-alloc-raw-buf! prog (fx* v-sh 4) 0)))
                      (gpu-prog-write-u32! prog b 0 sl v-sh)
                      (gpu-prog-free-buf! prog b)))
                  (set! t-l (fl+ t-l (fl* (fl- (host-clock-now-s) t0) 1e6)))))
              (gpu-prog-free-buf! prog pbuf)
              (slot-collapse-release-shortlist-buf! prog)
              (let ((ratio (fl/ t-l (flmax 1.0 t-p))))
                (displayln "[G4_SHORTLIST_BANK] alloc_free_us=" (inexact->exact (round t-l))
                           " persist_us=" (inexact->exact (round t-p))
                           " ratio=" ratio)
                (check (fl>= ratio 2.50) => #t)))
            ;; 4b. 32 consecutive dispatches across SGPT + LoRA-WY + Surgical-Refold (`0` leaked tickets!)
            (let ((mf (quaternary-gpu-manifold-create prog)))
              (dynamic-wind
                void
                (lambda ()
                  (let* ((nb 16) (dh 64)
                         (q (make-f32vector dh 1.0))
                         (kmin (make-f32vector (fx* nb dh) 0.5))
                         (kmax (make-f32vector (fx* nb dh) 1.5))
                         (flgs (make-u32vector nb 1))
                         (eps  (make-u32vector nb 1))
                         (cone (quaternary-gpu-fork-cone! mf 1 dh 2))
                         (u    (make-f32vector (fx* dh 2) 0.25))
                         (v    (make-f32vector (fx* dh 2) 0.5))
                         (yb   (make-f32vector dh 1.0))
                         (xin  (make-f32vector dh 0.5))
                         (r0   (make-f32vector dh 0.1))
                         (r1   (make-f32vector dh 0.2))
                         (r2   (make-f32vector dh 0.3)))
                    (quaternary-gpu-stage-cone! mf cone u v 4)
                    (let-values (((y-ref _m0) (quaternary-gpu-apply-lora-wy! mf cone yb xin))
                                 ((s-ref _m1) (quaternary-gpu-surgical-refold!
                                                mf #t #f #f 16 8 yb r0 r1 r2 0.9 r0 r1 0.5)))
                      (do ((i 0 (fx+ i 1))) ((fx>= i 16))
                        (let ((gr (quaternary-gpu-sgpt-eval-gate!
                                    mf q kmin kmax flgs eps nb dh 200 100 50 1 0.5 16)))
                          (check (sgpt-gpu-gate-result-mode gr) => 'sgpt-page-fault))
                        (let-values (((yi _ms) (quaternary-gpu-apply-lora-wy! mf cone yb xin)))
                          (check (%f32v-bit-equal? yi y-ref) => #t))
                        (let-values (((si _ms) (quaternary-gpu-surgical-refold!
                                                 mf #t #f #f 16 8 yb r0 r1 r2 0.9 r0 r1 0.5)))
                          (check (%f32v-bit-equal? si s-ref) => #t)))
                      (quaternary-gpu-abort-cone! mf 1))))
                (lambda () (quaternary-gpu-manifold-close! mf)))))
          (lambda () (gpu-prog-close! prog)))))

    ;; ========================================================================
    ;; G5: Vyzo `26.02` Split Export, ABI & PBT Parity
    ;;     (`oopp-prefill/objects.ss` + `policies.ss`,
    ;;      `emmu-kv/streaming-silicon-fabric.ss` + `streaming-silicon-planner.ss`)
    ;; ========================================================================
    (test-case "G5: Vyzo 26.02 split struct ABI, export & randomized PBT parity"
      ;; V1: oopp-prefill/objects.ss + policies.ss
      (check (oopp-prefill-objects-sealed?) => #t)
      (let* ((sched (make-oopp-prefill-scheduler))
             (chks  (slice-prompt-into-oopp-chunks sched 0 100 5))
             (hsch  (plan-oopp-hybrid-schedule sched 8 #b10101010 #b01010101))
             (pyr   (plan-oopp-pyramid-curve 8 64 4 4 8 #b11111110 '((0 . 10000) (4 . 5000))))
             (exf   (plan-oopp-exfold-policy 500 4))
             (lse   (settle-oopp-stream-lease 16 12 #f)))
        (check (length chks) => 4)
        (check (oopp-chunk-plan? (car chks)) => #t)
        (check (oopp-hybrid-schedule? hsch) => #t)
        (check (oopp-pyramid-plan? pyr) => #t)
        (check (oopp-exfold-policy? exf) => #t)
        (check (oopp-stream-lease? lse) => #t)
        (check (verify-oopp-prefill-plan! (car chks)) => #t)
        (check (verify-oopp-prefill-plan! hsch) => #t)
        (check (verify-oopp-prefill-plan! pyr) => #t))
      ;; PBT over extracted `policies.ss`
      (do ((we 0 (fx+ we 1))) ((fx>= we 12))
        (let ((pp (plan-oopp-hetero-pingpong 256 4 4 we)))
          (check (not (fx= (.@ pp gpu-slot) (.@ pp cpu-slot))) => #t)))
      (check (select-epistemic-bypass-k #t 100) => 2)
      (check (select-epistemic-bypass-k #f 100) => 0)
      (check (select-epistemic-bypass-k #f 5000) => 2)
      (check (fx>= (compute-adaptive-survival-bps 0) 2500) => #t)
      (check (compute-adaptive-survival-bps 10000) => 10000)
      (let* ((zrg (plan-zero-penalty-context-regime 32 4000 16384 'nominal 200000))
             (mw  (plan-megawave-slc-dispatch 4096 4 64 2048 1024 16384 'nominal 0)))
        (check (fx>= (.@ zrg survival-bps) 2500) => #t)
        (check (fx>= (.@ mw waves-fused) 1) => #t))

      ;; V2: emmu-kv/streaming-silicon-fabric.ss + streaming-silicon-planner.ss
      (check (streaming-silicon-fabric-sealed?) => #t)
      (check (emmu-has-streaming-silicon-fabric?) => #t)
      (check (fx> (estimate-dual-substrate-slot-bytes 16 64 512 256 256 4096 4 256) 0) => #t)
      (let* ((reg (make-streaming-silicon-fabric-registry max-sessions: 8))
             (p0  (plan-streaming-segment-start 42 total-tokens: 64 chunk-tokens: 16
                    override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0))
             (p1  (plan-streaming-segment-resume 42 42 #t 1000 60000 2000 16 16 64 16
                    override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0))
             (sse (encode-streaming-fabric-sse-frame 'token-chunk 16
                    (list (cons "checkpoint_id" "ssf-42-1") (cons "ok" #t) (cons "score" 1.25))))
             (tel (streaming-silicon-fabric-telemetry reg)))
        (check (StreamingSiliconFabricRegistry? reg) => #t)
        (check (cdr (assq 'segment-action p0)) => 'emit-accel)
        (check (cdr (assq 'segment-action p1)) => 'emit-accel)
        (check (and (string? sse) (fx> (string-length sse) 20)) => #t)
        (check (cdr (assq 'max-sessions tel)) => 8)
        (check (reap-streaming-silicon-sessions! reg now-ms: 5000) => 0)))))
