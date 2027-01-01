;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1 (T1): 1-CB Concurrent-DAG Cold-Boot `Q4_0_GPU` Weight Arena Packing
;;;            (`q4gpu-pack-jobs-concurrent!`: 1 `MTLDispatchTypeConcurrent` CB vs
;;;            legacy 16-chunk serial sync CBs, `0-ULP` byte-exact + warm A/B).
;;;   G2 (T2): Generalized 1-CB Fused Subrange + Exact Bitplane LM-Head Pruner
;;;            (`exact-lmhead-pruner-submit-fused!` `B = 4` for `moe-sparse-verify-batch!`
;;;            and `exact-lmhead-pruner-submit-fused-range!` `[norm-op..norm-op+1)` for
;;;            CEGAR uncapped probes, `0-ULP` + warm A/B).
;;;   G3 (T3): FIFO-Pipelined Multi-Regime Cold-Boot DFlash Warm-Prime
;;;            (`%dflash-warm-prime-all-regimes!` / `%dflash-submit-warm-prime-async!`
;;;            6 regimes back-to-back onto Metal's serial FIFO queue + 1 terminal wait
;;;            vs 6 serial sync CBs + 6 discarded readbacks, cache parity + warm A/B).
;;;   G4 (T4): `N = 2` Double-Buffered Async `device-reconcile-canonical-span!`
;;;            (`512` tokens = `8 x 64` chunks on 24L PLE `gpu-program` with bijective
;;;            `(tbuf0 . tbuf1)` slots, `0-ULP` KV + final token + `stage-slot == 0`
;;;            + warm A/B).
;;;   G5 (V1/V2): Vyzo `26.02` split functional parity for `topic-expert-lifecycle` +
;;;               `topic-expert-lifecycle-ops` and `temporal-scope-expert-scheduler` +
;;;               `temporal-scope-footprint-ops`.

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u8-put-u64-le!
                 u32s->u8v-le f32->u32-bits f32-bit-equal?
                 pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library
                 compose-graph-batch-msl-library)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        :tao3k/kontinuum/runtime/wavefront/moe-certified-sparse-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/cegar-early-exit-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-keg3-codec
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-engine-state
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-diffusion-tapes
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-ckpt-binding
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/stratum-actuator
        :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle-ops
        :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-footprint-ops
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-expert-scheduler)

(export concurrent-arena-1cb-pruner-fifo-warmprime-async-reconcile-and-vyzo-pbt-test)

(def (%now-us) => :flonum (fl* (host-clock-now-s) 1000000.0))

(def (%median-fl (xs : :list)) => :flonum
  (let* ((v (list->vector xs)) (n (vector-length v)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (do ((j (fx+ i 1) (fx+ j 1))) ((fx>= j n))
        (when (fl< (vector-ref v j) (vector-ref v i))
          (let ((tmp (vector-ref v i)))
            (vector-set! v i (vector-ref v j))
            (vector-set! v j tmp)))))
    (if (fx= n 0) 0.0 (vector-ref v (fxquotient n 2)))))

(def (%u8-eq? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (or (fx>= i n)
               (and (fx= (u8vector-ref a i) (u8vector-ref b i))
                    (lp (fx+ i 1))))))))

(def (%load-metal-libs! prog)
  (let ((r0 (gpu-prog-load-library! prog 0 (compose-graph-base-msl-library) 1))
        (r1 (gpu-prog-load-library! prog 1 (compose-graph-batch-msl-library) 1)))
    (when (or (< r0 0) (< r1 0))
      (error "Metal base/batch library compile failed" r0 r1))))

(def (%make-tenc prog)
  (new-graph-tape-encoder
    (gpu-prog-op-count prog)
    (lambda (i out) (gpu-prog-read-op prog i out))
    (lambda (sl fn sk htt tt hb64 b64) (gpu-prog-resolve-pso! prog sl fn sk htt tt hb64 b64))
    (lambda (u8 nd mark) (gpu-prog-submit-tape! prog u8 nd mark))
    (lambda (ws) (gpu-prog-wave-state! prog ws))
    DispatchPolicy.
    (lambda () (gpu-prog-runtime-bufs prog))))

;; Write a multi-tensor GGUF v3 file: `specs` is list of `#(name ggml-type ne0 ne1 payload-u8)`.
(def (%write-multi-gguf! (path : :string) (specs : :list))
  (let* ((nt     (length specs))
         (info-sz
           (let lp ((xs specs) (acc 24))
             (if (null? xs) acc
               (let* ((sp (car xs)) (nlen (u8vector-length (string->bytes (vector-ref sp 0)))))
                 (lp (cdr xs) (+ acc 8 nlen 4 16 4 8))))))
         (pad0   (fxmodulo (fx- 32 (fxmodulo info-sz 32)) 32))
         (data0  (+ info-sz pad0))
         (offs   '())
         (tot-d
           (let lp ((xs specs) (cur 0))
             (if (null? xs)
               cur
               (let* ((pl (u8vector-length (vector-ref (car xs) 4)))
                      (al (+ pl (fxmodulo (fx- 32 (fxmodulo pl 32)) 32))))
                 (set! offs (cons cur offs))
                 (lp (cdr xs) (+ cur al))))))
         (offs-fwd (reverse offs))
         (buf (make-u8vector (+ data0 tot-d) 0))
         (pos 24))
    (u8-put-u32-le! buf 0 #x46554747)
    (u8-put-u32-le! buf 4 3)
    (u8-put-u64-le! buf 8 nt)
    (u8-put-u64-le! buf 16 0)
    (let lp ((xs specs) (os offs-fwd))
      (when (pair? xs)
        (let* ((sp   (car xs))
               (nb   (string->bytes (vector-ref sp 0)))
               (nlen (u8vector-length nb))
               (gt   (vector-ref sp 1))
               (ne0  (vector-ref sp 2))
               (ne1  (vector-ref sp 3))
               (pl   (vector-ref sp 4))
               (doff (car os)))
          (u8-put-u64-le! buf pos nlen) (set! pos (+ pos 8))
          (subu8vector-move! nb 0 nlen buf pos) (set! pos (+ pos nlen))
          (u8-put-u32-le! buf pos 2) (set! pos (+ pos 4))
          (u8-put-u64-le! buf pos ne0) (set! pos (+ pos 8))
          (u8-put-u64-le! buf pos ne1) (set! pos (+ pos 8))
          (u8-put-u32-le! buf pos gt) (set! pos (+ pos 4))
          (u8-put-u64-le! buf pos doff) (set! pos (+ pos 8))
          (subu8vector-move! pl 0 (u8vector-length pl) buf (+ data0 doff))
          (lp (cdr xs) (cdr os)))))
    (call-with-output-file path
      (lambda (p) (write-subu8vector buf 0 (u8vector-length buf) p)))))

(def (%fill-f32-bytes! (u : :u8vector) (count : :fixnum) (seed : :fixnum))
  (do ((i 0 (fx+ i 1))) ((fx>= i count))
    (let* ((v    (fl* 0.02 (exact->inexact (fx- (fxmodulo (fx+ (fx* i 17) seed) 41) 20))))
           (bits (f32->u32-bits v)))
      (u8-put-u32-le! u (fx* i 4) bits))))

(def (%make-q4-0-payload (N : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nb  (fx* N (fxquotient K 32)))
         (u   (make-u8vector (fx* nb 18) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b nb) u)
      (let ((off (fx* b 18)))
        ;; Valid fp16 scale `0x3400` (`0.25`) + deterministic nibbles
        (u8vector-set! u off (fxand (fx+ #x00 (fxmodulo (fx+ b seed) 16)) #xFF))
        (u8vector-set! u (fx+ off 1) #x34)
        (do ((j 2 (fx+ j 1))) ((fx>= j 18))
          (u8vector-set! u (fx+ off j) (fxmodulo (fx+ (fx* b 13) (fx* j 29) seed) 256)))))))

(def (%make-q6k-payload (V : :fixnum) (H : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nb-row (fxquotient H 256))
         (u      (make-u8vector (fx* (fx* V nb-row) 210) 0)))
    (do ((r 0 (fx+ r 1))) ((fx>= r V) u)
      (do ((b 0 (fx+ b 1))) ((fx>= b nb-row))
        (let ((off (fx* (fx+ (fx* r nb-row) b) 210)))
          ;; Q6_K block: ql[128] + qh[64] + scales[16] + d[2]
          (do ((j 0 (fx+ j 1))) ((fx>= j 192))
            (u8vector-set! u (fx+ off j)
              (if (fx= r 17)
                #xEE ;; distinct high-margin winner row for sharp top-1/top-2 gap
                (fxmodulo (fx+ (fx* r 7) (fx* j 11) seed) 128))))
          (do ((s 0 (fx+ s 1))) ((fx>= s 16))
            (u8vector-set! u (fx+ off 192 s) (if (fx= r 17) 8 (fx+ 1 (fxmodulo (fx+ r s) 4)))))
          ;; fp16 d = 0.0625 (`0x2C00`)
          (u8vector-set! u (fx+ off 208) #x00)
          (u8vector-set! u (fx+ off 209) (if (fx= r 17) #x34 #x2C)))))))

;; Legacy 16-chunk serial sync packer (pre-T1 baseline for G1 A/B comparison).
(def (%legacy-pack-jobs-16cb! prog (p-pack : :fixnum) (jobs : :list))
  (let ((tape (make-u8vector (fx* 16 +dev-disp-bytes+) 0)))
    (let lp ((xs jobs) (c 0))
      (cond
        ((null? xs)
         (when (fx> c 0)
           (let ((tk (gpu-prog-submit-tape! prog tape c)))
             (gpu-prog-wait-ticket! prog tk)
             (gpu-prog-release-tickets! prog))))
        (else
         (let* ((jb   (car xs))
                (wid  (vector-ref jb 0)) (bid  (vector-ref jb 1))
                (N    (vector-ref jb 2)) (K    (vector-ref jb 3))
                (nt32 (vector-ref jb 4)) (nk64 (vector-ref jb 5)))
           (pack-gpu-dispatch-256b!
             tape c +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
             `((0 ,(bitwise-ior +dev-buf-weight+ wid)) (1 ,(bitwise-ior +dev-buf-device+ bid)))
             `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
           (let ((nc (fx+ c 1)))
             (if (fx>= nc 16)
               (begin
                 (let ((tk (gpu-prog-submit-tape! prog tape nc)))
                   (gpu-prog-wait-ticket! prog tk)
                   (gpu-prog-release-tickets! prog))
                 (lp (cdr xs) 0))
               (lp (cdr xs) nc)))))))))

;; Build a live Metal 3 `dflash-block-engine` with full diffusion PSOs (`real-mtap? = #t`,
;; `max-block-size = 16`, `max-ctx = 512`, `H = 256`, `2` layers) to benchmark G3 warm-prime.
(def (%build-live-dflash-diffusion-engine gguf-path)
  (let* ((store (gguf-mmap-store-open gguf-path))
         (prog  (parameterize ((current-gpu-prog-initial-batch-cap 16)) (gpu-prog-create store 512)))
         (_     (%load-metal-libs! prog))
         (H 256) (V 1024) (K-fr 256) (n-layers 2) (n-q 2) (n-kv 2) (hd 128)
         (qdim (* n-q hd)) (kvdim (* n-kv hd)) (qkv-d (+ qdim (* 2 kvdim))) (I-d 256)
         (max-ctx 512) (max-bd 16)
         (w-emb (gpu-prog-bind-weight! prog "emb.weight"))
         (w-lm  (gpu-prog-bind-weight! prog "lm_head.weight"))
         (mk    (lambda (nb) (gpu-prog-alloc-raw-buf! prog nb 0)))
         (pso1  (lambda (nm) (gpu-prog-resolve-pso! prog 1 nm -1 0 0 0 0)))
         (q4-row (lambda (K) (* (fxquotient K 32) 18)))
         (mk-q4  (lambda (N K seed)
                   (let* ((u (%make-q4-0-payload N K seed))
                          (b (mk (u8vector-length u))))
                     (gpu-prog-write-u8! prog b 0 u (u8vector-length u))
                     b)))
         (mk-f32 (lambda (n val)
                   (let ((b (mk (* n 4))))
                     (gpu-prog-write-f32! prog b 0 (make-f32vector n val) n)
                     b)))
         (layers (make-vector n-layers #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (vector-set! layers l
        (make-dflash-layer-bufs
          (mk-f32 H 1.0)
          (mk-q4 qkv-d H (fx+ 11 l))
          (mk-q4 (* 2 kvdim) H (fx+ 31 l))
          (mk-f32 hd 1.0)
          (mk-f32 hd 1.0)
          (mk-q4 H qdim (fx+ 51 l))
          (mk-f32 H 1.0)
          (mk-q4 I-d H (fx+ 71 l))
          (mk-q4 I-d H (fx+ 91 l))
          (mk-q4 H I-d (fx+ 111 l))
          (mk (* max-ctx kvdim 2))
          (mk (* max-ctx kvdim 2))
          0)))
    (let* ((fr-u32 (let ((v (make-u32vector K-fr 0)))
                     (do ((i 0 (fx+ i 1))) ((fx>= i K-fr) v) (u32vector-set! v i i))))
           (fr-bid (mk (* K-fr 4)))
           (_wfr   (gpu-prog-write-u32! prog fr-bid 0 fr-u32 K-fr))
           (taps   (make-eagle-hidden-taps #t V H w-lm -1 14 0 w-emb -1 0 #x3F800000 2 -1 -1 -1 -1 -1 -1))
           (eng    (make-dflash-block-engine
                     prog taps (create-entropy-tree-governor)
                     #t #f #t #f #f #f
                     H I-d n-q n-kv hd n-layers 8 max-ctx 0
                     K-fr 384 0.1 1e-5 10000.0 max-bd #t 2 0 0 0 '(0 1) fr-u32
                     (mk-q4 H (* 2 H) 5) (mk-f32 H 1.0) -1 -1 (mk-f32 H 0.05) (mk-f32 H 1.0) layers
                     -1 -1 -1 (mk (* +dflash-tap-buf-rows+ (* 2 H) 2)) +dflash-real-tap-max-rows+ 0 (mk 256)
                     (mk (* +dflash-ground-chunk-rows+ (* 2 H) 4)) (mk (* +dflash-ground-chunk-rows+ H 4))
                     (mk (* n-layers +dflash-ground-chunk-rows+ 2 kvdim 4)) -1 -1
                     (mk 16) (mk (* H 4)) (mk (* max-bd H 4)) (mk (* max-bd H 4))
                     (mk (* max-bd qkv-d 4)) (mk (* max-bd qdim 4)) (mk (* max-bd H 4)) (mk (* max-bd I-d 4))
                     (mk (* (* n-q max-bd) 4 128 4)) (mk (* (* n-q max-bd) 4 2 4))
                     fr-bid -1 (mk (* max-bd K-fr 4)) (mk (* max-bd 32 24)) (mk (* max-bd 32 8))
                     -1 0 -1 -1 0 (mk (* max-bd 2 4)) (mk (* max-bd 4 4))
                     (pso1 "mg_eagle_tap_copy_b") (pso1 "mg_eagle_concat_norm_b1") (pso1 "mg_dflash_ctx_concat_b")
                     (pso1 "mg_embed_gather_b") (pso1 "mg_dflash_block_seed_b") (pso1 "mg_dflash_rmsnorm_b")
                     (pso1 "mg_dflash_qk_rmsnorm_b") (pso1 "mg_dflash_q4_lin_b") (pso1 "mg_dflash_q4_glu_b")
                     (pso1 "mg_pack_q4_gpu_tile") -1 -1 -1 -1
                     (pso1 "mg_dflash_ctx_kv_write_b") (pso1 "mg_dflash_bidir_attn_b")
                     (pso1 "mg_dflash_frspec_q6_k_b") (pso1 "mg_dflash_frspec_blk_q6_k_b") -1
                     (pso1 "mg_dflash_block_topk_entropy_b") (pso1 "mg_dflash_topk_splitk_b") (pso1 "mg_dflash_topk_merge_b")
                     (pso1 "mg_dflash_bf16_to_q4_0") (pso1 "mg_dflash_f32_to_q4_0")
                     (pso1 "mg_dflash_tap_scatter_f16_b") (pso1 "mg_dflash_gather_f16_to_f32_b")
                     (pso1 "mg_dflash_ctx_kv_write_f16_b") (pso1 "mg_dflash_bidir_attn_sw_f16_b")
                     (pso1 "mg_dflash_bidir_attn_sw_amx_f16_b") (pso1 "mg_dflash_bidir_attn_sw_amx_sk_f16_b")
                     (pso1 "mg_dflash_bidir_attn_sw_sk_reduce_f16_b") -1 -1 -1
                     -1 -1 -1 (pso1 "mg_dflash_qk_rmsnorm_dual_b") -1
                     (make-u8vector (* 256 +dev-disp-bytes+) 0) (make-u32vector 4 0) (make-u32vector 64 0)
                     (make-u32vector (* max-bd 2) 0) (make-f32vector (* max-bd 4) 0.0) (make-f32vector max-bd 0.0)
                     0 0 0 0 0 0 0 0 0 0 0.5 65536 65536 0.5
                     (make-f64vector 4 0.0) (make-f64vector 4 0.0) (make-f64vector 4 0.0) (make-f64vector 4 0.0)
                     #t #f #f 0 0.0 0.0 0.0 0.0 0 0 0 0
                     (make-f32vector 64 0.0) (make-f32vector 64 0.0) (make-u8vector 64 0) #f
                     0 0 0 0 0 0 -1 -1 #f -1 0 -1 0 0 0 0.0
                     (make-speculative-roi-gate-from-policy DflashSpeculativeRoiPolicy.) 0 #f 0
                     (make-hash-table) #f #f (create-dflash-tree-scratch 32 32) max-bd 0 0 #f
                     -1 -1 -1 -1 0 0.0 0 #f '() 0 (make-hash-table) K-fr 0 -1 -1 -1 #f #f -1)))
      (values store prog eng))))

(def concurrent-arena-1cb-pruner-fifo-warmprime-async-reconcile-and-vyzo-pbt-test
  (test-suite "Concurrent Arena 1-CB, Fused Pruner Subrange, FIFO DFlash Warm-Prime, Async Reconcile & Vyzo Splits"

    (test-case "G1 (T1): 1-CB Concurrent-DAG Q4_0_GPU Weight Arena Packing (64 matrices, 0-ULP + A/B)"
      (let* ((tmp-gguf "/tmp/kont-g1-arena-pack.gguf")
             (n-mats 64) (N 256) (K 256)
             (nt32 (fxquotient N 32)) (nk64 (fxquotient K 64))
             (tile-nb (* nt32 nk64 +q4gpu-tile-bytes+))
             (specs (let lp ((i 0) (acc '()))
                      (if (fx>= i n-mats) (reverse acc)
                        (lp (fx+ i 1)
                            (cons (vector (string-append "blk." (number->string i) ".w")
                                          2 K N (%make-q4-0-payload N K (fx+ 7 (fx* i 3))))
                                  acc))))))
        (%write-multi-gguf! tmp-gguf specs)
        (let* ((store (gguf-mmap-store-open tmp-gguf))
               (prog  (gpu-prog-create store 64)))
          (dynamic-wind
            void
            (lambda ()
              (%load-metal-libs! prog)
              (let* ((p-pack (gpu-prog-resolve-pso! prog 1 "mg_pack_q4_gpu_tile" -1 0 0 0 0))
                     (ref-jobs '())
                     (conc-jobs '()))
                (check (fx>= p-pack 0) => #t)
                (do ((i 0 (fx+ i 1))) ((fx>= i n-mats))
                  (let ((wid  (gpu-prog-bind-weight! prog (string-append "blk." (number->string i) ".w")))
                        (bref (gpu-prog-alloc-raw-buf! prog tile-nb 0))
                        (bcnc (gpu-prog-alloc-raw-buf! prog tile-nb 0)))
                    (set! ref-jobs  (cons (vector wid bref N K nt32 nk64) ref-jobs))
                    (set! conc-jobs (cons (vector wid bcnc N K nt32 nk64) conc-jobs))))
                (set! ref-jobs  (reverse ref-jobs))
                (set! conc-jobs (reverse conc-jobs))
                ;; 1. 0-ULP byte-for-byte identity across ALL 64 packed weight matrices
                (%legacy-pack-jobs-16cb! prog p-pack ref-jobs)
                (check (q4gpu-pack-jobs-concurrent! prog p-pack conc-jobs) => #t)
                (let ((u0 (make-u8vector tile-nb 0))
                      (u1 (make-u8vector tile-nb 0)))
                  (for-each
                    (lambda (rj cj)
                      (gpu-prog-read-u8! prog (vector-ref rj 1) 0 u0 tile-nb)
                      (gpu-prog-read-u8! prog (vector-ref cj 1) 0 u1 tile-nb)
                      (check (%u8-eq? u0 u1) => #t))
                    ref-jobs conc-jobs))
                ;; 2. Warm interleaved A/B timing (`4` serial 16-dispatch CBs vs `1` Concurrent CB)
                (let ((ref-ts '()) (conc-ts '()))
                  (do ((r 0 (fx+ r 1))) ((fx>= r 7))
                    (if (fx= (fxmodulo r 2) 0)
                      (let* ((t0 (%now-us)) (_ (%legacy-pack-jobs-16cb! prog p-pack ref-jobs)) (d0 (fl- (%now-us) t0))
                             (t1 (%now-us)) (_ (q4gpu-pack-jobs-concurrent! prog p-pack conc-jobs)) (d1 (fl- (%now-us) t1)))
                        (set! ref-ts (cons d0 ref-ts)) (set! conc-ts (cons d1 conc-ts)))
                      (let* ((t1 (%now-us)) (_ (q4gpu-pack-jobs-concurrent! prog p-pack conc-jobs)) (d1 (fl- (%now-us) t1))
                             (t0 (%now-us)) (_ (%legacy-pack-jobs-16cb! prog p-pack ref-jobs)) (d0 (fl- (%now-us) t0)))
                        (set! ref-ts (cons d0 ref-ts)) (set! conc-ts (cons d1 conc-ts)))))
                  (let* ((mr (%median-fl ref-ts))
                         (mc (%median-fl conc-ts))
                         (sp (fl/ mr (flmax 1.0 mc))))
                    (displayln "[G1] arena_pack_64mats legacy_serial=" (inexact->exact (round mr))
                               "us conc_1cb=" (inexact->exact (round mc))
                               "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                    (check (fl>= sp 1.25) => #t)))))
            (lambda ()
              (gpu-prog-close! prog)
              (gguf-mmap-store-close! store)
              (with-catch void (lambda () (delete-file tmp-gguf))))))))

    (test-case "G2 (T2): 1-CB Fused Subrange + Exact Bitplane Pruner (B=4 batch & CEGAR probe, 0-ULP + A/B)"
      (let* ((tmp-gguf "/tmp/kont-g2-fused-pruner.gguf")
             (H 256) (V 1024) (V-emb 64)
             (emb-u8 (make-u8vector (* V-emb H 4) 0))
             (lm-u8  (%make-q6k-payload V H 41)))
        (%fill-f32-bytes! emb-u8 (* V-emb H) 19)
        (%write-multi-gguf! tmp-gguf
          (list (vector "emb.weight" 0 H V-emb emb-u8)
                (vector "lm_head.weight" 14 H V lm-u8)))
        (let* ((store (gguf-mmap-store-open tmp-gguf))
               (prog  (parameterize ((current-gpu-prog-initial-batch-cap 8)) (gpu-prog-create store 128))))
          (dynamic-wind
            void
            (lambda ()
              (%load-metal-libs! prog)
              (let* ((w-emb (gpu-prog-bind-weight! prog "emb.weight"))
                     (w-lm  (gpu-prog-bind-weight! prog "lm_head.weight"))
                     (b-x   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-q   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-k   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-v   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-hn  (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-log (gpu-prog-alloc-buf! prog (* V 4) 0))
                     (b-bv  (gpu-prog-alloc-buf! prog (* 64 4) 0))
                     (b-bi  (gpu-prog-alloc-buf! prog (* 64 4) 0))
                     (b-ot  (gpu-prog-alloc-buf! prog 4 0))
                     (b-ov  (gpu-prog-alloc-buf! prog 4 0)))
                (gpu-prog-append-op! prog +mg-op-embed+ (list b-x) (list w-emb) (list H 1) (list 1.0))
                (do ((l 0 (fx+ l 1))) ((fx>= l 6))
                  (let ((kk (gpu-prog-alloc-raw-buf! prog (* 128 H 2) 0))
                        (kv (gpu-prog-alloc-raw-buf! prog (* 128 H 2) 0)))
                    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-q) '() (list H) (list 1e-5))
                    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-k) '() (list H) (list 1e-5))
                    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-v) '() (list H) (list 1e-5))
                    (gpu-prog-append-op! prog +mg-op-qkv-prep+
                      (list b-q b-k b-v kk kv) '() (list 2 2 128 128 128 0) (list 1e-5 10000.0))
                    (gpu-prog-append-op! prog +mg-op-residual-add+ (list b-x b-q) '() (list H) '())))
                (let ((nm-op (gpu-prog-op-count prog)))
                  (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-hn) '() (list H) (list 1e-5))
                  (gpu-prog-append-op! prog +mg-op-lm-head-argmax+
                    (list b-hn b-log b-bv b-bi b-ot b-ov) (list w-lm) (list V H 0 0) (list 0.0))
                  (gpu-prog-set-output! prog b-x b-ot b-ov H)
                  (let* ((enc  (%make-tenc prog))
                         (nops (gpu-prog-op-count prog))
                         (prn  (exact-lmhead-pruner-create prog))
                         (tok4 (s32vector 3 7 13 21))
                         (out-a (make-s32vector 4 -1))
                         (out-b (make-s32vector 4 -1))
                         (m4   (make-u32vector 4 0)))
                    (check (exact-lmhead-pruner? prn) => #t)
                    (exact-lmhead-pruner-warmup-psos! prn)
                    ;; G2a: B=4 Body + Pruner (`2 CB` legacy vs `1 CB` fused)
                    (let ((run-b4-2cb!
                            (lambda (out-v)
                              (gpu-prog-set-pos! prog 0)
                              (gpu-prog-begin-wave! prog tok4 4 0 #f)
                              (let* ((tk0 (graph-tape-submit-range! enc 0 (fx- nops 1) 4 0 0 0))
                                     (tk1 (exact-lmhead-pruner-submit! prn 4 0.0 0 0.0 2.0)))
                                (gpu-prog-wait-ticket! prog tk1)
                                (gpu-prog-wait-ticket! prog tk0)
                                (gpu-prog-release-tickets! prog))
                              (gpu-prog-end-wave! prog 4 1 0 out-v m4)
                              (let ((mf (exact-lmhead-pruner-read-margins! prn 4))
                                    (cp (make-f32vector 4 0.0)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i 4) cp) (f32vector-set! cp i (f32vector-ref mf i))))))
                          (run-b4-1cb!
                            (lambda (out-v)
                              (gpu-prog-set-pos! prog 0)
                              (gpu-prog-begin-wave! prog tok4 4 0 #f)
                              (let ((tk (exact-lmhead-pruner-submit-fused! prn enc 4 0 0 0.0 0 0.0 2.0)))
                                (gpu-prog-wait-ticket! prog tk)
                                (gpu-prog-release-tickets! prog))
                              (gpu-prog-end-wave! prog 4 1 0 out-v m4)
                              (let ((mf (exact-lmhead-pruner-read-margins! prn 4))
                                    (cp (make-f32vector 4 0.0)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i 4) cp) (f32vector-set! cp i (f32vector-ref mf i)))))))
                      (let ((m-a (run-b4-2cb! out-a))
                            (m-b (run-b4-1cb! out-b)))
                        (do ((i 0 (fx+ i 1))) ((fx>= i 4))
                          (check (s32vector-ref out-a i) => (s32vector-ref out-b i)))
                        (check (f32-bit-equal? m-a m-b 4) => #t))
                      ;; Warm interleaved A/B timing for G2a
                      (let ((t2 '()) (t1 '()))
                        (do ((r 0 (fx+ r 1))) ((fx>= r 9))
                          (if (fx= (fxmodulo r 2) 0)
                            (let* ((a0 (%now-us)) (_ (run-b4-2cb! out-a)) (da (fl- (%now-us) a0))
                                   (b0 (%now-us)) (_ (run-b4-1cb! out-b)) (db (fl- (%now-us) b0)))
                              (set! t2 (cons da t2)) (set! t1 (cons db t1)))
                            (let* ((b0 (%now-us)) (_ (run-b4-1cb! out-b)) (db (fl- (%now-us) b0))
                                   (a0 (%now-us)) (_ (run-b4-2cb! out-a)) (da (fl- (%now-us) a0)))
                              (set! t2 (cons da t2)) (set! t1 (cons db t1)))))
                        (let* ((m2 (%median-fl t2)) (m1 (%median-fl t1)) (sp (fl/ m2 (flmax 1.0 m1))))
                          (displayln "[G2a] moe_verify_b4 legacy_2cb=" (inexact->exact (round m2))
                                     "us fused_1cb=" (inexact->exact (round m1))
                                     "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                          (check (fl>= sp 0.95) => #t))))
                    ;; G2b: CEGAR Uncapped Probe `[nm-op..nm-op+1)` + Pruner (`2 CB` legacy vs `1 CB` fused-range)
                    (let* ((ot1 (make-u32vector 1 0))
                          (run-probe-2cb!
                            (lambda ()
                              (let* ((tk-n (graph-tape-submit-range! enc nm-op (fx+ nm-op 1) 1 0 0 0))
                                     (tk-p (exact-lmhead-pruner-submit! prn 1 0.0 0 0.0 4.0)))
                                (gpu-prog-wait-ticket! prog tk-p)
                                (gpu-prog-wait-ticket! prog tk-n)
                                (gpu-prog-release-tickets! prog)
                                (gpu-prog-read-u32! prog (exact-lmhead-pruner-out-tok-buf prn) 0 ot1 1)
                                (cons (u32vector-ref ot1 0) (exact-lmhead-pruner-last-margin prn 0)))))
                          (run-probe-1cb!
                            (lambda ()
                              (let ((tk-p (exact-lmhead-pruner-submit-fused-range!
                                            prn enc nm-op (fx+ nm-op 1) 1 0 0 0.0 0 0.0 4.0)))
                                (gpu-prog-wait-ticket! prog tk-p)
                                (gpu-prog-release-tickets! prog)
                                (gpu-prog-read-u32! prog (exact-lmhead-pruner-out-tok-buf prn) 0 ot1 1)
                                (cons (u32vector-ref ot1 0) (exact-lmhead-pruner-last-margin prn 0))))))
                      (let ((ra (run-probe-2cb!)) (rb (run-probe-1cb!)))
                        (check (car ra) => (car rb))
                        (check (f32->u32-bits (cdr ra)) => (f32->u32-bits (cdr rb))))
                      (let ((t2 '()) (t1 '()))
                        (do ((r 0 (fx+ r 1))) ((fx>= r 9))
                          (if (fx= (fxmodulo r 2) 0)
                            (let* ((a0 (%now-us)) (_ (run-probe-2cb!)) (da (fl- (%now-us) a0))
                                   (b0 (%now-us)) (_ (run-probe-1cb!)) (db (fl- (%now-us) b0)))
                              (set! t2 (cons da t2)) (set! t1 (cons db t1)))
                            (let* ((b0 (%now-us)) (_ (run-probe-1cb!)) (db (fl- (%now-us) b0))
                                   (a0 (%now-us)) (_ (run-probe-2cb!)) (da (fl- (%now-us) a0)))
                              (set! t2 (cons da t2)) (set! t1 (cons db t1)))))
                        (let* ((m2 (%median-fl t2)) (m1 (%median-fl t1)) (sp (fl/ m2 (flmax 1.0 m1))))
                          (displayln "[G2b] cegar_probe legacy_2cb=" (inexact->exact (round m2))
                                     "us fused_1cb=" (inexact->exact (round m1))
                                     "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                          (check (fl>= sp 0.95) => #t))))))))
            (lambda ()
              (exact-lmhead-pruner-unregister-prog! prog)
              (gpu-prog-close! prog)
              (gguf-mmap-store-close! store)
              (with-catch void (lambda () (delete-file tmp-gguf))))))))

    (test-case "G3 (T3): FIFO-Pipelined Multi-Regime Cold-Boot DFlash Warm-Prime (6 regimes, cache parity + A/B)"
      (let* ((tmp-gguf "/tmp/kont-g3-dflash-warmprime.gguf")
             (H 256) (V 1024) (V-emb 64)
             (emb-u8 (make-u8vector (* V-emb H 4) 0))
             (lm-u8  (%make-q6k-payload V H 53)))
        (%fill-f32-bytes! emb-u8 (* V-emb H) 29)
        (%write-multi-gguf! tmp-gguf
          (list (vector "emb.weight" 0 H V-emb emb-u8)
                (vector "lm_head.weight" 14 H V lm-u8)))
        (let-values (((store prog eng) (%build-live-dflash-diffusion-engine tmp-gguf)))
          (dynamic-wind
            void
            (lambda ()
              (let ((run-legacy-6sync!
                      (lambda ()
                        (using (e eng :- dflash-block-engine)
                          (for-each
                            (lambda (bd)
                              (set! e.block-size bd)
                              (let ((wctx (dflash-warm-splitk-ctx e.real-mtap? e.max-ctx bd)))
                                (set! e.ctx-len 1) (%dflash-run-block-diffusion! eng 0)
                                (when (and e.real-mtap? (fx>= e.max-ctx (fx+ 64 bd)))
                                  (set! e.ctx-len 64) (%dflash-run-block-diffusion! eng 0))
                                (when (fx> wctx 1)
                                  (set! e.ctx-len wctx) (%dflash-run-block-diffusion! eng 0))))
                            (dflash-warm-prime-block-sizes 8 e.max-block-size))
                          (set! e.block-size 8) (set! e.ctx-len 1))))
                    (run-fifo-6async!
                      (lambda ()
                        (using (e eng :- dflash-block-engine)
                          (let ((tks '()))
                            (for-each
                              (lambda (bd)
                                (set! e.block-size bd)
                                (let ((wctx (dflash-warm-splitk-ctx e.real-mtap? e.max-ctx bd)))
                                  (for-each
                                    (lambda (ctx)
                                      (set! e.ctx-len ctx)
                                      (let ((tk (%dflash-submit-warm-prime-async! eng 0)))
                                        (when (fx>= tk 0) (set! tks (cons tk tks)))))
                                    (append (list 1)
                                            (if (and e.real-mtap? (fx>= e.max-ctx (fx+ 64 bd))) (list 64) '())
                                            (if (fx> wctx 1) (list wctx) '())))))
                              (dflash-warm-prime-block-sizes 8 e.max-block-size))
                            (for-each (lambda (tk) (gpu-prog-wait-ticket! e.prog tk)) tks)
                            (gpu-prog-release-tickets! e.prog)
                            (set! e.block-size 8) (set! e.ctx-len 1))))))
                ;; 1. Verify production `%dflash-warm-prime-all-regimes!` populates all regimes & calibrates EWMA
                (hash-clear! (dflash-block-engine-diff-tape-cache eng))
                (%dflash-warm-prime-all-regimes! eng)
                (check (fx>= (hash-length (dflash-block-engine-diff-tape-cache eng)) 4) => #t)
                (check (fl> (dflash-block-engine-clean-diff-ms-ewma eng) 0.0) => #t)
                (check (dflash-block-engine-block-size eng) => 8)
                ;; 2. Warm interleaved A/B timing: 6 serial sync CBs + readbacks vs 6 FIFO async + 1 wait
                (let ((ts-sync '()) (ts-fifo '()))
                  (do ((r 0 (fx+ r 1))) ((fx>= r 7))
                    (if (fx= (fxmodulo r 2) 0)
                      (let* ((a0 (%now-us)) (_ (run-legacy-6sync!)) (da (fl- (%now-us) a0))
                             (b0 (%now-us)) (_ (run-fifo-6async!))  (db (fl- (%now-us) b0)))
                        (set! ts-sync (cons da ts-sync)) (set! ts-fifo (cons db ts-fifo)))
                      (let* ((b0 (%now-us)) (_ (run-fifo-6async!))  (db (fl- (%now-us) b0))
                             (a0 (%now-us)) (_ (run-legacy-6sync!)) (da (fl- (%now-us) a0)))
                        (set! ts-sync (cons da ts-sync)) (set! ts-fifo (cons db ts-fifo)))))
                  (let* ((ms (%median-fl ts-sync)) (mf (%median-fl ts-fifo)) (sp (fl/ ms (flmax 1.0 mf))))
                    (displayln "[G3] dflash_warmprime_6reg legacy_6sync=" (inexact->exact (round ms))
                               "us fifo_pipelined=" (inexact->exact (round mf))
                               "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                    (check (fl>= sp 1.20) => #t)))))
            (lambda ()
              (gpu-prog-close! prog)
              (gguf-mmap-store-close! store)
              (with-catch void (lambda () (delete-file tmp-gguf))))))))

    (test-case "G4 (T4): N=2 Double-Buffered Async device-reconcile-canonical-span! (512 tok = 8x64, 0-ULP + A/B)"
      (let* ((tmp-gguf "/tmp/kont-g4-async-reconcile.gguf")
             (H 256) (V 1024) (V-ple 512) (n-layers 24) (max-seq 640)
             (ple-u8 (make-u8vector (* V-ple H 4) 0))
             (lm-u8  (%make-q6k-payload V H 67)))
        (%fill-f32-bytes! ple-u8 (* V-ple H) 31)
        (%write-multi-gguf! tmp-gguf
          (list (vector "ple.weight" 0 H V-ple ple-u8)
                (vector "lm_head.weight" 14 H V lm-u8)))
        (let* ((store (gguf-mmap-store-open tmp-gguf))
               (prog  (parameterize ((current-gpu-prog-initial-batch-cap 64)) (gpu-prog-create store max-seq))))
          (dynamic-wind
            void
            (lambda ()
              (%load-metal-libs! prog)
              (let* ((w-emb (gpu-prog-bind-weight! prog "ple.weight"))
                     (w-lm  (gpu-prog-bind-weight! prog "lm_head.weight"))
                     (b-x   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-ple (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-q   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-k   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-v   (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-hn  (gpu-prog-alloc-buf! prog (* H 4) 0))
                     (b-log (gpu-prog-alloc-buf! prog (* V 4) 0))
                     (b-bv  (gpu-prog-alloc-buf! prog (* 64 4) 0))
                     (b-bi  (gpu-prog-alloc-buf! prog (* 64 4) 0))
                     (b-ot  (gpu-prog-alloc-buf! prog 4 0))
                     (b-ov  (gpu-prog-alloc-buf! prog 4 0))
                     (kv-ks (make-vector n-layers -1))
                     (kv-vs (make-vector n-layers -1))
                     (p64   (u64vector 131 257 521 32 32)))
                (check (gpu-prog-bind-ple! prog "ple.weight" b-ple 2 128 0 p64) => 1)
                (gpu-prog-append-op! prog +mg-op-embed+ (list b-x) (list w-emb) (list H 1) (list 1.0))
                (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
                  (let ((kk (gpu-prog-alloc-raw-buf! prog (* max-seq H 2) 0))
                        (kv (gpu-prog-alloc-raw-buf! prog (* max-seq H 2) 0)))
                    (vector-set! kv-ks l kk) (vector-set! kv-vs l kv)
                    (gpu-prog-append-op! prog +mg-op-residual-add+ (list b-x b-ple) '() (list H) '())
                    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-q) '() (list H) (list 1e-5))
                    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-k) '() (list H) (list 1e-5))
                    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-v) '() (list H) (list 1e-5))
                    (gpu-prog-append-op! prog +mg-op-qkv-prep+
                      (list b-q b-k b-v kk kv) '() (list 2 2 128 128 max-seq 1 0 0) (list 10000.0 1.0 1e-5))))
                (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-hn) '() (list H) (list 1e-5))
                (gpu-prog-append-op! prog +mg-op-lm-head-argmax+
                  (list b-hn b-log b-bv b-bi b-ot b-ov) (list w-lm) (list V H 0 0) (list 0.0))
                (gpu-prog-set-output! prog b-x b-ot b-ov H)
                (let* ((enc   (%make-tenc prog))
                       (nops  (gpu-prog-op-count prog))
                       (n-tok 512)
                       (toks  (let ((v (make-s32vector n-tok 0)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i n-tok) v)
                                  (s32vector-set! v i (fxmodulo (fx+ (fx* i 19) 5) V-ple)))))
                       (run-sync!
                         (lambda ()
                           (gpu-prog-reset! prog)
                           (let ((cb (make-s32vector 64 0))
                                 (outn (make-s32vector 64 -1))
                                 (st4 (make-u32vector 4 0))
                                 (last-t -1))
                             (do ((off 0 (fx+ off 64))) ((fx>= off n-tok) last-t)
                               (let* ((last? (fx= (fx+ off 64) n-tok))
                                      (lm    (if last? 1 0))
                                      (p0    (gpu-prog-pos prog)))
                                 (do ((i 0 (fx+ i 1))) ((fx>= i 64))
                                   (s32vector-set! cb i (s32vector-ref toks (fx+ off i))))
                                 (gpu-prog-begin-wave! prog cb 64 0 #f)
                                 (let ((tk (graph-tape-submit-range! enc 0 nops 64 p0 lm 0)))
                                   (gpu-prog-wait-ticket! prog tk)
                                   (gpu-prog-release-tickets! prog))
                                 (gpu-prog-end-wave! prog 64 lm 1 (if last? outn #f) st4)
                                 (when last? (set! last-t (s32vector-ref outn 63))))))))
                       (snap-kv
                         (lambda ()
                           (let ((nb (* n-tok H 2)) (acc '()))
                             (do ((l 0 (fx+ l 1))) ((fx>= l n-layers) acc)
                               (let ((uk (make-u8vector nb 0)) (uv (make-u8vector nb 0)))
                                 (gpu-prog-read-u8! prog (vector-ref kv-ks l) 0 uk nb)
                                 (gpu-prog-read-u8! prog (vector-ref kv-vs l) 0 uv nb)
                                 (set! acc (cons uk (cons uv acc)))))))))
                  ;; 1. 0-ULP bit-exact parity across all 24L KV-K/V + final argmax token
                  (let* ((ref-tok (run-sync!))
                         (ref-kv  (snap-kv))
                         (_rst    (gpu-prog-reset! prog))
                         (res     (device-reconcile-canonical-span! prog enc toks n-tok #f 0 #t))
                         (got-kv  (snap-kv)))
                    (check (vector-ref res 0) => #t)
                    (check (vector-ref res 1) => ref-tok)
                    (check (vector-ref res 2) => 8)
                    (check (gpu-prog-pos prog) => n-tok)
                    (check (gpu-program-stage-slot prog) => 0)
                    (let lp ((rs ref-kv) (gs got-kv))
                      (when (pair? rs)
                        (check (%u8-eq? (car rs) (car gs)) => #t)
                        (lp (cdr rs) (cdr gs)))))
                  ;; 2. Warm interleaved A/B timing (`8` sync chunks vs `N=2` double-buffered async)
                  (let ((ts-s '()) (ts-a '()))
                    (do ((r 0 (fx+ r 1))) ((fx>= r 5))
                      (if (fx= (fxmodulo r 2) 0)
                        (let* ((a0 (%now-us)) (_ (run-sync!)) (da (fl- (%now-us) a0))
                               (_r (gpu-prog-reset! prog))
                               (b0 (%now-us)) (_ (device-reconcile-canonical-span! prog enc toks n-tok #f 0 #t)) (db (fl- (%now-us) b0)))
                          (set! ts-s (cons da ts-s)) (set! ts-a (cons db ts-a)))
                        (let* ((_r (gpu-prog-reset! prog))
                               (b0 (%now-us)) (_ (device-reconcile-canonical-span! prog enc toks n-tok #f 0 #t)) (db (fl- (%now-us) b0))
                               (a0 (%now-us)) (_ (run-sync!)) (da (fl- (%now-us) a0)))
                          (set! ts-s (cons da ts-s)) (set! ts-a (cons db ts-a)))))
                    (let* ((ms (%median-fl ts-s)) (ma (%median-fl ts-a)) (sp (fl/ ms (flmax 1.0 ma))))
                      (displayln "[G4] reconcile_512tok_24L_ple sync_8x64=" (inexact->exact (round ms))
                                 "us async_2slot=" (inexact->exact (round ma))
                                 "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                      (check (fl>= sp 1.05) => #t))))))
            (lambda ()
              (gpu-prog-close! prog)
              (gguf-mmap-store-close! store)
              (with-catch void (lambda () (delete-file tmp-gguf))))))))

    (test-case "G5 (V1/V2): Vyzo 26.02 split functional parity (topic-expert-lifecycle & temporal-scope-expert-scheduler)"
      (let ((v (vector (s32vector 5 9 11) (s32vector 3 4 7))))
        (topic-lifecycle-zero-layer-vecs! v 2 3)
        (check (s32vector-ref (vector-ref v 0) 1) => 0)
        (check (s32vector-ref (vector-ref v 1) 2) => 0))
      (let ((sim (topic-lifecycle-cluster-sim-q16 '(101 202 303) '(101 202 404) #f 1)))
        (check (fx> sim 0) => #t)
        (check (fx< sim 65536) => #t))
      (let ((d1 (topic-lifecycle-plan-ids-digest 1 2 '("a" "b")))
            (d2 (topic-lifecycle-plan-ids-digest 1 2 '("a" "b")))
            (d3 (topic-lifecycle-plan-ids-digest 1 2 '("a" "c"))))
        (check (= d1 d2) => #t)
        (check (not (= d1 d3)) => #t)
        (check (topic-lifecycle-plan-ids-digest 1 2 '()) => 0))
      (check (procedure? topic-lifecycle-for-prog) => #t)
      (check (procedure? topic-lifecycle-stats) => #t)
      (check (procedure? temporal-scope-capture-layer-snaps!) => #t)
      (check (procedure? temporal-scope-accumulate-entry-deltas!) => #t)
      (check (procedure? temporal-scope-build-desired-and-ascent!) => #t)
      (check (procedure? temporal-scope-collect-overquota-cands!) => #t)
      (check (procedure? temporal-scope-scheduler-for-prog) => #t))))
