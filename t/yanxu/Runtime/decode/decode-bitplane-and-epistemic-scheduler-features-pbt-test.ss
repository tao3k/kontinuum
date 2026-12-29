;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based verification for the five converged runtime Yuanxu Features:
;;;   1. `(emmu-kv +gguf-tensor-index)`
;;;   2. `(emmu-kv +bitplane-pager)`
;;;   3. `(decode +kbp-bilinear-decoder)`
;;;   4. `(decode +epistemic-slot-slab)`
;;;   5. `(decode +epistemic-frame-scheduler)`

(import :std/test
        :std/vector/u8vector
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/types
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/parser
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/interface gguf.)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/interface gguf.)
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/types
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/interface bp.)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/decoder
        :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/objects
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/interface kbp.)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/slab
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/objects
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/interface slab.)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/scheduler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/objects
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/interface sched.))

(export decode-bitplane-and-epistemic-scheduler-features-pbt-test)

;; Helper: write synthetic GGUF v3 binary containing 2 F32 tensors (`token_embd.weight`
;; and `blk.0.ffn_gate_inp.weight`) so pure-Scheme parsing & wire projections execute
;; deterministically without external model files.
(def (%write-u32! buf off v) (u8vector-u32-native-set! buf off v))
(def (%write-u64! buf off v) (u8vector-u64-native-set! buf off v))
(def (%write-f32! buf off v) (u8vector-float-native-set! buf off v))

(def (%write-str! buf off s)
  (let* ((bs (string->utf8 s))
         (n  (u8vector-length bs)))
    (%write-u64! buf off n)
    (subu8vector-move! bs 0 n buf (+ off 8))
    (+ off 8 n)))

(def (%create-synthetic-gguf! path)
  (let ((buf (make-u8vector 512 0))
        (off 0))
    ;; Header: magic "GGUF", version 3, n_tensors = 2, n_kv = 1
    (%write-u32! buf 0 #x46554747)
    (%write-u32! buf 4 3)
    (%write-u64! buf 8 2)
    (%write-u64! buf 16 1)
    (set! off 24)
    ;; KV 0: "general.alignment" -> u32(32)
    (set! off (%write-str! buf off "general.alignment"))
    (%write-u32! buf off 4)
    (%write-u32! buf (+ off 4) 32)
    (set! off (+ off 8))
    ;; Tensor 0: "token_embd.weight" [4, 2] F32 (32 bytes at rel-off 0)
    (set! off (%write-str! buf off "token_embd.weight"))
    (%write-u32! buf off 2)
    (%write-u64! buf (+ off 4) 4)
    (%write-u64! buf (+ off 12) 2)
    (%write-u32! buf (+ off 20) 0)
    (%write-u64! buf (+ off 24) 0)
    (set! off (+ off 32))
    ;; Tensor 1: "blk.0.ffn_gate_inp.weight" [4, 2] F32 (32 bytes at rel-off 32)
    (set! off (%write-str! buf off "blk.0.ffn_gate_inp.weight"))
    (%write-u32! buf off 2)
    (%write-u64! buf (+ off 4) 4)
    (%write-u64! buf (+ off 12) 2)
    (%write-u32! buf (+ off 20) 0)
    (%write-u64! buf (+ off 24) 32)
    (set! off (+ off 32))
    ;; Align data-base to 32 bytes and write 8 F32 floats for each tensor.
    (let* ((data-base (* (quotient (+ off 31) 32) 32))
           (total-len (+ data-base 64))
           (out (make-u8vector total-len 0)))
      (subu8vector-move! buf 0 off out 0)
      (let lp ((i 0))
        (when (fx< i 8)
          (%write-f32! out (+ data-base (* i 4)) (exact->inexact (+ i 1)))
          (%write-f32! out (+ data-base 32 (* i 4)) (exact->inexact (* (+ i 1) 0.5)))
          (lp (fx+ i 1))))
      (let ((p (open-output-file (list path: path create: 'maybe truncate: #t))))
        (try (write-subu8vector out 0 total-len p)
             (finally (close-output-port p))))
      data-base)))

(def (%create-synthetic-kbp! path)
  ;; Valid 16 KiB aligned `.kbp` file: n-rows=1, n-cols=32 -> p0=10B @ 16384, p1=8B @ 32768
  (let ((buf (make-u8vector 49152 0)))
    (%write-u32! buf 0 #x3150424B) ;; magic
    (%write-u32! buf 4 1)          ;; version
    (%write-u64! buf 8 1)          ;; n-rows
    (%write-u64! buf 16 32)        ;; n-cols
    (%write-u64! buf 40 16384)     ;; plane0 offset
    (%write-u64! buf 48 10)        ;; plane0 bytes
    (%write-u64! buf 56 32768)     ;; plane1 offset
    (%write-u64! buf 64 8)         ;; plane1 bytes
    (let ((p (open-output-file (list path: path create: 'maybe truncate: #t))))
      (try (write-subu8vector buf 0 (u8vector-length buf) p)
           (finally (close-output-port p))))))

(def decode-bitplane-and-epistemic-scheduler-features-pbt-test
  (test-suite "Runtime `(emmu-kv +gguf-tensor-index/+bitplane-pager)` & `(decode +kbp-bilinear-decoder/+epistemic-slot-slab/+epistemic-frame-scheduler)`"

    (test-case "1. `(emmu-kv +gguf-tensor-index)` parses GGUF v3, projects wires, and builds orthonormal Jacobi PCA basis"
      (let* ((iface (.@ EmmuKvGgufTensorIndexExports gguf-tensor-index-iface))
             (tmp   "/tmp/kontinuum-pbt-gguf-index.gguf"))
        (check (.@ EmmuKvGgufTensorIndexExports feature) => 'emmu-kv-gguf-tensor-index)
        (check (procedure? (.@ gguf.Feature refine)) => #t)
        (check (GgufTensorIndexIface? iface) => #t)
        (let ((dbase (%create-synthetic-gguf! tmp)))
          (try
            (let* ((idx  (GgufTensorIndexIface-parse-header iface tmp #f))
                   (idx2 (GgufTensorIndexIface-parse-header-cached iface tmp #f))
                   (embd (GgufTensorIndexIface-find-tensor iface idx "token_embd.weight"))
                   (rout (GgufTensorIndexIface-find-tensor iface idx "blk.0.ffn_gate_inp.weight")))
              (check (gguf-index? idx) => #t)
              (check (gguf-index? idx2) => #t)
              (check (gguf-index-data-base idx) => dbase)
              (check (not (not embd)) => #t)
              (check (not (not rout)) => #t)
              (check (gguf-tensor-d0 embd) => 4)
              (check (gguf-tensor-d1 embd) => 2)
              (let-values (((vals d1 d0) (GgufTensorIndexIface-read-f32-tensor iface idx "token_embd.weight")))
                (check d1 => 2)
                (check d0 => 4)
                (check (fl< (flabs (fl- (f32vector-ref vals 0) 1.0)) 1e-5) => #t)
                (check (fl< (flabs (fl- (f32vector-ref vals 7) 8.0)) 1e-5) => #t))
              (let-values (((rows nt) (GgufTensorIndexIface-sparse-pager-rows iface idx)))
                (check nt => 2)
                (check (u64vector-length rows) => 12))
              (let-values (((dw tot-b) (GgufTensorIndexIface-dense-router-wire iface idx 1 #f)))
                (check (u64vector-length dw) => 17)
                (check (> tot-b 0) => #t))
              (let ((ew (GgufTensorIndexIface-embd-head-wire iface idx #f)))
                (check (u64vector-ref ew 4) => 1)))
            (finally
              (when (file-exists? tmp) (delete-file tmp)))))
        ;; Pure-Scheme cyclic Jacobi orthonormal basis check on 3x4 full-rank matrix.
        (let ((g (f32vector 1.0 0.2 0.1 0.0
                            0.1 1.0 0.3 0.2
                            0.0 0.2 1.0 0.4)))
          (let-values (((vr oerr epct _ms) (scheme-jacobi-orthonormal-basis g 3 4 2)))
            (check (f32vector-length vr) => 8)
            (check (fl< oerr 1e-4) => #t)
            (check (fl> epct 50.0) => #t)))))

    (test-case "2. `(emmu-kv +bitplane-pager)` validates `.kbp` headers, worker thread defaults, and atomic close latch"
      (let* ((iface (.@ EmmuKvBitplanePagerExports bitplane-pager-iface))
             (tmp   "/tmp/kontinuum-pbt-bitplane.kbp"))
        (check (.@ EmmuKvBitplanePagerExports feature) => 'emmu-kv-bitplane-pager)
        (check (procedure? (.@ bp.Feature refine)) => #t)
        (check (BitplanePagerIface? iface) => #t)
        (check (BitplanePagerIface-default-worker-threads iface) => (fxmax 1 (##current-vm-processor-count)))
        (%create-synthetic-kbp! tmp)
        (try
          (let ((bp (BitplanePagerIface-open-pager! iface tmp)))
            (check (equal? (.@ bp engine-id) 'bitplane-pager) => #t)
            (check (u64vector-ref (.@ bp hdr-u64) 0) => 1)
            (check (u64vector-ref (.@ bp hdr-u64) 1) => 32)
            (BitplanePagerIface-close-pager! iface bp)
            ;; Idempotent close
            (BitplanePagerIface-close-pager! iface bp))
          (finally
            (when (file-exists? tmp) (delete-file tmp))))))

    (test-case "3. `(decode +kbp-bilinear-decoder)` achieves 0-ULP bilinear residual parity and bounded cache isolation"
      (let* ((factory (.@ DecodeKbpBilinearDecoderExports kbp-bilinear-decoder-factory-iface))
             (w-msb (f32vector 1.0 0.0 0.0 0.0
                               0.9 0.0 0.0 0.0
                               0.2 0.0 0.0 0.0
                               0.1 0.0 0.0 0.0))
             (w-lsb (f32vector 0.0 0.0 0.0 0.0
                               0.4 0.0 0.0 0.0
                               0.0 0.0 0.0 0.0
                               0.0 0.0 0.0 0.0))
             (x     (f32vector 1.0 0.0 0.0 0.0))
             (vocab '#("alpha" "beta" "gamma" "delta")))
        (check (.@ DecodeKbpBilinearDecoderExports feature) => 'decode-kbp-bilinear-decoder)
        (check (procedure? (.@ kbp.Feature refine)) => #t)
        (check (KbpBilinearDecoderFactoryIface? factory) => #t)
        (KbpBilinearDecoderFactoryIface-reset-telemetry! factory)
        (let-values (((ref-best _bm _ri _rm) (kbp-reference-full-argmax w-msb w-lsb x 4 4)))
          (check ref-best => 1)
          (let-values (((dec raw) (KbpBilinearDecoderFactoryIface-make-bilinear-decoder
                                    factory w-msb w-lsb x 4 4 vocab 2560 2048 2)))
            (let* ((probe (ProgressiveBitPlaneIface-eval-msb-plane! dec "req-1" 0 42))
                   (req   (make-lsb-upgrade-request "req-1" 0 probe 0))
                   (res   (ProgressiveBitPlaneIface-upgrade-lsb-batch! dec (list req)))
                   (r0    (car res))
                   (st    (kbp-decoder-stats raw)))
              (check (msb-plane-probe-top-tok probe) => 0)
              (check (lsb-upgrade-result-status r0) => 'ok)
              (check (lsb-upgrade-result-final-tok r0) => ref-best)
              (check (lsb-upgrade-result-final-text r0) => "beta")
              (check (cdr (assq 'plane0-recompute-ops st)) => 0)
              (check (fx>= (cdr (assq 'worker-threads st)) 1) => #t)
              ;; Second upgrade on consumed key must fail-closed with 'cache-miss
              (let ((miss (car (ProgressiveBitPlaneIface-upgrade-lsb-batch! dec (list req)))))
                (check (lsb-upgrade-result-status miss) => 'cache-miss)))))))

    (test-case "4. `(decode +epistemic-slot-slab)` enforces atomic seqlock reads and per-bit causal freshness"
      (let* ((iface (.@ DecodeEpistemicSlotSlabExports epistemic-slot-slab-iface))
             (ss    (EpistemicSlotSlabIface-create-slab iface 32)))
        (check (.@ DecodeEpistemicSlotSlabExports feature) => 'decode-epistemic-slot-slab)
        (check (procedure? (.@ slab.Feature refine)) => #t)
        (check (EpistemicSlotSlabIface? iface) => #t)
        (check (StillSlabIface-slot-count (StillSlabIface ss)) => 32)
        (EpistemicSlotSlabIface-write-seqlock! iface ss 3 #b1011 7 10)
        (let-values (((ok? seq cm pe we) (EpistemicSlotSlabIface-read-seqlock iface ss 3)))
          (check ok? => #t)
          (check (fx= (fxand seq 1) 0) => #t)
          (check cm => #b1011)
          (check pe => 7)
          (check we => 10)
          (check (EpistemicSlotSlabIface-seq-unchanged? iface ss 3 seq) => #t)
          (check (EpistemicSlotSlabIface-cone-fresh? iface ss cm we) => #t)
          ;; Stamping bit 1 at world-epoch 11 invalidates cone #b1011 at we=10.
          (EpistemicSlotSlabIface-stamp-bit-epochs! iface ss #b0010 11)
          (check (EpistemicSlotSlabIface-bit-epoch iface ss 1) => 11)
          (check (EpistemicSlotSlabIface-cone-fresh? iface ss cm we) => #f)
          ;; Unrelated cone #b0100 remains fresh!
          (check (EpistemicSlotSlabIface-cone-fresh? iface ss #b0100 we) => #t))))

    (test-case "5. `(decode +epistemic-frame-scheduler)` routes Symbolic-First, L0 TLB, L3 FrameQuantumBank, and freezes on close!"
      (let* ((iface (.@ DecodeEpistemicFrameSchedulerExports epistemic-frame-scheduler-iface))
             (sched (EpistemicFrameSchedulerIface-create-scheduler iface 64)))
        (check (.@ DecodeEpistemicFrameSchedulerExports feature) => 'decode-epistemic-frame-scheduler)
        (check (procedure? (.@ sched.Feature refine)) => #t)
        (check (EpistemicFrameSchedulerIface? iface) => #t)
        (EpistemicFrameSchedulerIface-begin-vsync-frame! iface sched 0 0)
        ;; Symbolic-First P-core zero-DRAM closure
        (let* ((req0 (make-epistemic-request-desc 11 1 1 0 0 0 0 0 0 1 #t #t 1000 1048576 2.5))
               (v0   (EpistemicFrameSchedulerIface-admit-request! iface sched req0 120 1200)))
          (check (epistemic-dispatch-verdict-route v0) => 'pcore-zero-dram)
          (check (epistemic-dispatch-verdict-silent-dram? v0) => #t))
        ;; L0 TLB morphism install & short-circuit hit
        (let ((slot (epistemic-scheduler-install-morphism!
                      sched 777 #b101 1 1 2 3 4 5 99 1234 #b101 #t (lambda () 'ok) 2 #t)))
          (check (fx>= slot 0) => #t)
          (let* ((req1 (make-epistemic-request-desc 777 #b101 1 1 2 3 4 5 2 8 #t #t 1000 1048576 1.5))
                 (v1   (EpistemicFrameSchedulerIface-admit-request! iface sched req1 120 1200)))
            (check (epistemic-dispatch-verdict-route v1) => 'l0-tlb-short-circuit)
            (check (epistemic-dispatch-verdict-tlb-slot v1) => slot))
          ;; Surgical causal-cone invalidation evicts slot
          (check (fx>= (EpistemicFrameSchedulerIface-invalidate-cone! iface sched #b001) 1) => #t))
        ;; SLC quota check (`tlb <= 8, lattice <= 6, core <= 12, total <= 24`) & exact-once close!
        (check (EpistemicFrameSchedulerIface-slc-admitted? iface 8 6 10 32) => #t)
        (check (EpistemicFrameSchedulerIface-slc-admitted? iface 8 8 8 32) => #f)
        (check (EpistemicFrameSchedulerIface-close! iface sched) => #t)
        (check (EpistemicFrameSchedulerIface-close! iface sched) => #f)
        (check (EpistemicFrameSchedulerIface-closed? iface sched) => #t)
        (let* ((req2 (make-epistemic-request-desc 11 1 1 0 0 0 0 0 0 1 #t #t 1000 1048576 1.0))
               (v2   (EpistemicFrameSchedulerIface-admit-request! iface sched req2 120 1200)))
          (check (epistemic-dispatch-verdict-route v2) => 'scheduler-closed))))))
