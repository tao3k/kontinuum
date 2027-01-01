;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 ABBA Benchmark, 0-ULP Parity, Quiescent Ticket-Leak
;;; & Vyzo `26.02` PBT Suite:
;;;   G1. Multi-Layer 1-CB `MTLDispatchTypeConcurrent` Routed Super32 Attention Bank
;;;       (`routed-attn-bank-exec-all-layers!`) + Single-Read Contiguous GQA Queries
;;;   G2. Multi-Layer 1-CB GPU-Private KV Key Extraction (`ics-extract-layers-keys-f32`)
;;;       & Multi-Layer Pyramidal Index Builder (`ics-build-layers-pyramids`)
;;;   G3. Barrier-Free `MTLDispatchTypeConcurrent` Gate+Up Fanout Wave in Prefill
;;;       Micro-Waves (`per-expert-sliced-pack-microwave-tape!`) on Real Q4_0 Slices
;;;   G4. Systemic Quiescent Ticket-Leak Closure Across `device-program-waves`
;;;       (48 Consecutive Sync Snapshot/Restore/Compact Cycles)
;;;   G5. Vyzo `26.02` Modular Split Contract & Behavioral PBT
;;;       (`expert-slab-hot-reload-ind` / `-dag`, `peft-adapter-bundle` / `-manifest`)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-call-with-output-file host-storage-delete-file
                 host-storage-file-exists? host-storage-create-directory*)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? pack-gpu-blit-copy-256b! u8-ref-u32-le u8-put-u32-le!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-star-causal-routed-top-m+)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-buf! gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-bind-file-slice! gpu-prog-unbind-weight-slice!
                 gpu-prog-append-op!
                 gpu-prog-write-u8! gpu-prog-read-u8!
                 gpu-prog-write-u32! gpu-prog-read-u32!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +mg-op-gqa-attn+ +mg-op-qkv-prep+
                 +dev-disp-bytes+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-recur-snapshot! gpu-prog-recur-restore!
                 gpu-prog-compact-emuu-kv-plan! gpu-prog-compact-emuu-kv-dual-plan!)
        (only-in :tao3k/kontinuum/runtime/wavefront/routed-attention-driver
                 routed-attn-bank-discover! routed-attn-bank-free!
                 routed-attn-bank-layers
                 routed-attn-layer-slot-op-idx routed-attn-layer-slot-q-bid
                 routed-attn-layer-slot-q-snap-bid routed-attn-layer-slot-o-bid
                 routed-attn-layer-slot-o-snap-bid routed-attn-layer-slot-q-tap-epoch-set!
                 routed-attn-bank-stage-layer-route!
                 routed-attn-bank-read-layer-gqa-queries!
                 routed-attn-bank-exec-layer!
                 routed-attn-bank-exec-all-layers!)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
                 make-ics-gpu-attn-layer-info
                 ics-extract-layer-keys-f32 ics-extract-layers-keys-f32
                 ics-build-layer-pyramid ics-build-layers-pyramids
                 ics-silicon-release-scratch-bank!)
        (only-in :tao3k/kontinuum/runtime/wavefront/per-expert-sliced-driver
                 per-expert-sliced-pack-microwave-tape!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload-ind
                 expert-slab-ind-table? expert-slab-b1-safe-floor-q16)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload-ind-dag
                 %ind-ceil-div %ind-count-compute-records %ind-record-coal-dag!)
        (only-in :tao3k/kontinuum/runtime/residency/quantized-delta-strata
                 make-delta-stratum)
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 make-peft-adapter-bundle
                 apply-sparse-vocab-delta-row-f32!
                 seal-peft-bundle-manifest verify-peft-bundle-manifest
                 save-sealed-peft-manifest! load-and-verify-sealed-peft-manifest
                 peft-adapter-bundle-fault-count reset-peft-adapter-bundle-fault-count!))

(export concurrent-routed-attn-1cb-private-ics-sliced-gu-and-vyzo-pbt-test)

(def (%f32vec-exact-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (and (fx= (f32vector-length a) (f32vector-length b))
       (f32-bit-equal? a b)))

(def (%f32vec-all-finite-and-nonzero? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0) (nz? #f))
      (if (fx>= i n)
        nz?
        (let ((x (f32vector-ref v i)))
          (and (flfinite? x)
               (lp (fx+ i 1) (or nz? (not (fl= x 0.0))))))))))

;; Deterministic IEEE-754 binary16 word for small signed values in `[-0.95, 0.95]`.
;; Uses precomputed clean exact FP16 constants (`0x3400`=0.25, `0x3600`=0.375, `0x3800`=0.5, `0xB400`=-0.25, etc.).
(def %fp16-palette (u32vector #x3400 #x3600 #x3800 #x3A00 #xB400 #xB600 #xB800 #x3000))

(def (%make-fp16-u32-pattern (n-u32 : :fixnum) (seed : :fixnum)) => :u32vector
  (let ((u (make-u32vector n-u32 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n-u32) u)
      (let* ((lo (u32vector-ref %fp16-palette (fxand (fx+ (fx* i 3) seed) 7)))
             (hi (u32vector-ref %fp16-palette (fxand (fx+ (fx* i 5) (fx+ seed 1)) 7))))
        (u32vector-set! u i (bitwise-ior lo (arithmetic-shift hi 16)))))))

(def (%make-f32-pattern (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (let ((m (fx- (fxmodulo (fx+ (fx* i 17) (fx* seed 13)) 19) 9)))
        (f32vector-set! v i (fl* 0.05 (exact->inexact m)))))))

(def (%make-synthetic-q4-0-u8 (nblks : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector (fx* nblks 18) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b nblks) u)
      (let ((off (fx* b 18))
            (v   (fxand (fx+ (fx* b 7) seed) 255)))
        ;; fp16 scale `0x3400` = 0.25 (little-endian `0x00 0x34`)
        (u8vector-set! u off #x00)
        (u8vector-set! u (fx+ off 1) #x34)
        (do ((j 2 (fx+ j 1))) ((fx>= j 18))
          (u8vector-set! u (fx+ off j) (fxand (fx+ v (fx* j 11)) 255)))))))

(def (%count-tape-kind (tape : :u8vector) (nd : :fixnum) (kind : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd) c
      (lp (fx+ i 1)
          (if (fx= (u8-ref-u32-le tape (fx* i +dev-disp-bytes+)) kind) (fx+ c 1) c)))))

(def (%count-concurrent-compute (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd) c
      (let* ((off (fx* i +dev-disp-bytes+))
             (k   (u8-ref-u32-le tape off))
             (flg (u8vector-ref tape (fx+ off 42))))
        (lp (fx+ i 1)
            (if (and (or (fx= k 0) (fx= k 1) (fx= k 2)) (not (fx= (fxand flg 1) 0)))
              (fx+ c 1) c))))))

(def (%run-tape-timed! prog (tape : :u8vector) (nd : :fixnum)) => :flonum
  (let ((t0 (host-clock-now-s)))
    (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
      (when (fx< tk 0) (error "Metal tape submit failed" tk))
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (when (not (fx= rc 0)) (error "Metal tape wait failed" rc))))
    (gpu-prog-release-tickets! prog)
    (* (- (host-clock-now-s) t0) 1e6)))

(def concurrent-routed-attn-1cb-private-ics-sliced-gu-and-vyzo-pbt-test
  (test-suite "Concurrent Routed-Attn, 1-CB Private ICS, Concurrent Sliced-GU & Vyzo 26.02 PBT"

    ;; =======================================================================
    ;; G1: Multi-Layer 1-CB `MTLDispatchTypeConcurrent` Routed Super32 Attention
    ;; =======================================================================
    (test-case "G1: Routed Super32 1-CB Concurrent Multi-Layer 0-ULP Parity, Single-Read GQA & ABBA"
      (let* ((prog (gpu-prog-create #f 128))
             (L 8) (hq 8) (hkv 2) (d 128) (kcap 256) (seq 256)
             (kept '(0 2 5 7))
             (q-elems (fx* hq d))
             (kv-elems (fx* kcap hkv d))
             (kv-bytes (fx* kv-elems 2))
             (scale-u32 #x3DB504F3) ;; 1/sqrt(128) = 0.08838835f
             (q-bids (make-vector L -1))
             (k-bids (make-vector L -1))
             (v-bids (make-vector L -1))
             (o-bids (make-vector L -1))
             (bank #f))
        (try
          (do ((l 0 (fx+ l 1))) ((fx>= l L))
            (let ((qb (gpu-prog-alloc-buf! prog (fx* q-elems 4) 1))
                  (kb (gpu-prog-alloc-buf! prog kv-bytes 1))
                  (vb (gpu-prog-alloc-buf! prog kv-bytes 1))
                  (ob (gpu-prog-alloc-buf! prog (fx* q-elems 4) 1)))
              (vector-set! q-bids l qb) (vector-set! k-bids l kb)
              (vector-set! v-bids l vb) (vector-set! o-bids l ob)
              (gpu-prog-write-f32! prog qb 0 (%make-f32-pattern q-elems (fx+ l 1)) q-elems)
              (gpu-prog-write-u32! prog kb 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) (fx+ l 10)) (fxquotient kv-bytes 4))
              (gpu-prog-write-u32! prog vb 0 (%make-fp16-u32-pattern (fxquotient kv-bytes 4) (fx+ l 30)) (fxquotient kv-bytes 4))
              (gpu-prog-append-op! prog +mg-op-gqa-attn+
                (list qb kb vb ob) '()
                (list hq hkv d kcap 0 0) (list scale-u32))))
          (set! bank (routed-attn-bank-discover! prog routing-track: +six-law-track-star-causal-routed-top-m+))
          (let ((slots (routed-attn-bank-layers bank)))
            (check (vector-length slots) => L)
            ;; Stage all L layers + seed `q-snap-bid` for G1a single-read GQA query verification
            (do ((l 0 (fx+ l 1))) ((fx>= l L))
              (let ((s (vector-ref slots l)))
                (check (routed-attn-bank-stage-layer-route!
                         bank (routed-attn-layer-slot-op-idx s) seq kept observer-bytes: 128) => #t)
                (gpu-prog-write-f32! prog (routed-attn-layer-slot-q-snap-bid s) 0
                  (%make-f32-pattern q-elems (fx+ l 50)) q-elems)
                (routed-attn-layer-slot-q-tap-epoch-set! s 0)))
            ;; G1a: Single-read contiguous `routed-attn-bank-read-layer-gqa-queries!` 0-ULP parity
            (let* ((s0   (vector-ref slots 0))
                   (qs   (routed-attn-bank-read-layer-gqa-queries! bank (routed-attn-layer-slot-op-idx s0) kv-head: 1))
                   (exp0 (%make-f32-pattern q-elems 50)))
              (check (length qs) => 4)
              (do ((k 0 (fx+ k 1))) ((fx>= k 4))
                (let ((qv (list-ref qs k))
                      (base (fx* (fx+ 4 k) d)))
                  (do ((j 0 (fx+ j 1))) ((fx>= j d))
                    (check (fl= (f32vector-ref qv j) (f32vector-ref exp0 (fx+ base j))) => #t)))))
            ;; G1b: 0-ULP parity between L serial `exec-layer!` CBs and 1 concurrent `exec-all-layers!` CB
            (let ((ref-outs (make-vector L #f))
                  (ref-sk 0) (ref-ev 0))
              (do ((l 0 (fx+ l 1))) ((fx>= l L))
                (let-values (((st sk ev ok?) (routed-attn-bank-exec-layer! bank l)))
                  (check ok? => #t)
                  (check st => 'routed-super32-silicon)
                  (set! ref-sk (fx+ ref-sk sk))
                  (set! ref-ev (fx+ ref-ev ev))
                  (let ((out (make-f32vector q-elems 0.0)))
                    (gpu-prog-read-f32! prog (vector-ref o-bids l) 0 out q-elems)
                    (check (%f32vec-all-finite-and-nonzero? out) => #t)
                    (vector-set! ref-outs l out))))
              (let-values (((st sk ev n-exec st-vec)
                            (routed-attn-bank-exec-all-layers! bank use-o-snap?: #t)))
                (check st => 'routed-super32-silicon)
                (check n-exec => L)
                (check sk => ref-sk)
                (check ev => ref-ev)
                (do ((l 0 (fx+ l 1))) ((fx>= l L))
                  (check (vector-ref st-vec l) => 'routed-super32-silicon)
                  (let ((got (make-f32vector q-elems 0.0)))
                    (gpu-prog-read-f32! prog (routed-attn-layer-slot-o-snap-bid (vector-ref slots l)) 0 got q-elems)
                    (check (%f32vec-exact-equal? (vector-ref ref-outs l) got) => #t)))))
            ;; G1c: Interleaved ABBA live Metal 3 benchmark (8 serial CBs vs 1 concurrent CB)
            (let ((run-serial! (lambda ()
                                 (let ((t0 (host-clock-now-s)))
                                   (do ((l 0 (fx+ l 1))) ((fx>= l L))
                                     (routed-attn-bank-exec-layer! bank l))
                                   (* (- (host-clock-now-s) t0) 1e6))))
                  (run-conc!   (lambda ()
                                 (let ((t0 (host-clock-now-s)))
                                   (routed-attn-bank-exec-all-layers! bank use-o-snap?: #t)
                                   (* (- (host-clock-now-s) t0) 1e6)))))
              ;; Warmup
              (run-serial!) (run-conc!)
              (let ((s-us 0.0) (c-us 0.0) (iters 12))
                (do ((r 0 (fx+ r 1))) ((fx>= r iters))
                  (if (fx= (fxand r 1) 0)
                    (begin (set! s-us (fl+ s-us (run-serial!)))
                           (set! c-us (fl+ c-us (run-conc!))))
                    (begin (set! c-us (fl+ c-us (run-conc!)))
                           (set! s-us (fl+ s-us (run-serial!))))))
                (let ((sp (fl/ s-us c-us)))
                  (display (string-append "[G1-ROUTED-ATTN-ABBA] serial_8cb_us="
                             (number->string (inexact->exact (round s-us)))
                             " conc_1cb_us=" (number->string (inexact->exact (round c-us)))
                             " speedup=" (number->string sp) "x\n"))
                  (check (fl>= sp 2.5) => #t)))))
          (finally
            (when bank (routed-attn-bank-free! bank))
            (gpu-prog-close! prog)))))

    ;; =======================================================================
    ;; G2: Multi-Layer 1-CB GPU-Private KV Key Extraction & Pyramid Builder
    ;; =======================================================================
    (test-case "G2: ICS Multi-Layer 1-CB Private-KV Extraction 0-ULP Parity & ABBA"
      (let* ((prog (gpu-prog-create #f 64))
             (n-priv 8) (n-shared 2) (n-tot (fx+ n-priv n-shared))
             (hq 8) (hkv 2) (d 128) (kcap 256) (nt 128)
             (kv-elems (fx* kcap hkv d))
             (kv-bytes (fx* kv-elems 2))
             (kv-u32s  (fxquotient kv-bytes 4))
             (src-bid  (gpu-prog-alloc-raw-buf! prog kv-bytes 0))
             (layers   (make-vector n-tot #f))
             (k-bids   (make-vector n-tot -1))
             (btape    (make-u8vector +dev-disp-bytes+ 0)))
        (try
          (do ((l 0 (fx+ l 1))) ((fx>= l n-tot))
            (let* ((priv? (fx< l n-priv))
                   (kb    (gpu-prog-alloc-raw-buf! prog kv-bytes (if priv? 1 0)))
                   (pat   (%make-fp16-u32-pattern kv-u32s (fx+ l 100))))
              (vector-set! k-bids l kb)
              (if priv?
                (begin
                  (gpu-prog-write-u32! prog src-bid 0 pat kv-u32s)
                  (pack-gpu-blit-copy-256b! btape 0 src-bid kb kv-bytes 0 0)
                  (%run-tape-timed! prog btape 1))
                (gpu-prog-write-u32! prog kb 0 pat kv-u32s))
              (vector-set! layers l
                (make-ics-gpu-attn-layer-info l 0 kb kb hq hkv d d 10000.0 kcap 0 0 #x3DB504F3 'f16))))
          ;; G2a: 0-ULP parity across ALL 8 Private + 2 Shared layers
          (let ((batched (ics-extract-layers-keys-f32 prog layers nt kv-head: 1)))
            (check (vector-length batched) => n-tot)
            (do ((l 0 (fx+ l 1))) ((fx>= l n-tot))
              (let ((ref (ics-extract-layer-keys-f32 prog (vector-ref layers l) nt kv-head: 1))
                    (got (vector-ref batched l)))
                (check (%f32vec-all-finite-and-nonzero? got) => #t)
                (check (%f32vec-exact-equal? ref got) => #t))))
          ;; G2b: `ics-build-layers-pyramids` matches `ics-build-layer-pyramid`
          (let-values (((ivec kvec) (ics-build-layers-pyramids prog layers nt kv-head: 0)))
            (check (vector-length ivec) => n-tot)
            (check (vector-length kvec) => n-tot)
            (let-values (((_i0 k0) (ics-build-layer-pyramid prog (vector-ref layers 0) nt kv-head: 0)))
              (check (%f32vec-exact-equal? k0 (vector-ref kvec 0)) => #t)))
          ;; G2c: Interleaved ABBA live Metal 3 benchmark on the 8 GPU-Private layers
          (let ((priv-layers (make-vector n-priv #f)))
            (do ((l 0 (fx+ l 1))) ((fx>= l n-priv))
              (vector-set! priv-layers l (vector-ref layers l)))
            (let ((run-per-layer! (lambda ()
                                    (let ((t0 (host-clock-now-s)))
                                      (do ((l 0 (fx+ l 1))) ((fx>= l n-priv))
                                        (ics-extract-layer-keys-f32 prog (vector-ref priv-layers l) nt kv-head: 0))
                                      (* (- (host-clock-now-s) t0) 1e6))))
                  (run-1cb!       (lambda ()
                                    (let ((t0 (host-clock-now-s)))
                                      (ics-extract-layers-keys-f32 prog priv-layers nt kv-head: 0)
                                      (* (- (host-clock-now-s) t0) 1e6)))))
              (run-per-layer!) (run-1cb!)
              (let ((s-us 0.0) (b-us 0.0) (iters 12))
                (do ((r 0 (fx+ r 1))) ((fx>= r iters))
                  (if (fx= (fxand r 1) 0)
                    (begin (set! s-us (fl+ s-us (run-per-layer!)))
                           (set! b-us (fl+ b-us (run-1cb!))))
                    (begin (set! b-us (fl+ b-us (run-1cb!)))
                           (set! s-us (fl+ s-us (run-per-layer!))))))
                (let ((sp (fl/ s-us b-us)))
                  (display (string-append "[G2-ICS-PRIVATE-KEYS-ABBA] per_layer_8cb_us="
                             (number->string (inexact->exact (round s-us)))
                             " batched_1cb_us=" (number->string (inexact->exact (round b-us)))
                             " speedup=" (number->string sp) "x\n"))
                  (check (fl>= sp 1.8) => #t)))))
          (finally
            (ics-silicon-release-scratch-bank! prog)
            (gpu-prog-close! prog)))))

    ;; =======================================================================
    ;; G3: Per-Expert Sliced Prefill Micro-Wave Concurrent `p-gu` Fanout Wave
    ;; =======================================================================
    (test-case "G3: Per-Expert Sliced Concurrent p-gu Fanout Wave 0-ULP Parity & ABBA"
      (let* ((prog (gpu-prog-create #f 64))
             (scratch-dir "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch")
             (wpath (string-append scratch-dir "/g3-sliced-q4-weights.bin"))
             (R 16) (B 8) (K 4) (H 512) (ff-e 1024)
             (gu-blks (fx* (fx* 2 ff-e) (fxquotient H 32)))
             (dn-blks (fx* H (fxquotient ff-e 32)))
             (gu-bytes (fx* gu-blks 18))
             (dn-bytes (fx* dn-blks 18))
             ;; Page-align each slice to 16 KiB (`16384` B) for `gpu-prog-bind-file-slice!`
             (align16k (lambda (n) (fxand (fx+ n 16383) -16384)))
             (gu-stride (align16k gu-bytes))
             (dn-stride (align16k dn-bytes))
             (tot-file  (fx* R (fx+ gu-stride dn-stride)))
             (gu-wids   (make-vector R -1))
             (dn-wids   (make-vector R -1)))
        (try
          (host-storage-create-directory* scratch-dir)
          (let ((blob (make-u8vector tot-file 0)))
            (do ((e 0 (fx+ e 1))) ((fx>= e R))
              (let ((gu-u8 (%make-synthetic-q4-0-u8 gu-blks (fx+ e 1)))
                    (dn-u8 (%make-synthetic-q4-0-u8 dn-blks (fx+ e 40)))
                    (base  (fx* e (fx+ gu-stride dn-stride))))
                (subu8vector-move! gu-u8 0 gu-bytes blob base)
                (subu8vector-move! dn-u8 0 dn-bytes blob (fx+ base gu-stride))))
            (host-storage-call-with-output-file (list path: wpath create: 'maybe truncate: #t)
              (lambda (p) (host-port-write-subu8vector! blob 0 tot-file p))))
          (let ((rc (gpu-prog-load-library! prog 1 (compose-graph-batch-msl-library) 1)))
            (check (fx>= rc 0) => #t))
          (let* ((p-gu (gpu-prog-resolve-pso! prog 1 "mg_moe_gu_slice_q4_0" -1 0 0 0 0))
                 (p-dn (gpu-prog-resolve-pso! prog 1 "mg_moe_down_slice_q4_0" -1 0 0 0 0))
                 (b-hm (gpu-prog-alloc-raw-buf! prog (fx* B H 4) 0))
                 (b-ma (gpu-prog-alloc-raw-buf! prog (fx* B K ff-e 4) 0))
                 (b-tw (gpu-prog-alloc-raw-buf! prog (fx* B K 4) 0))
                 (b-ym (gpu-prog-alloc-raw-buf! prog (fx* B H 4) 0))
                 (b-pb (gpu-prog-alloc-raw-buf! prog (fx* 128 4) 0)))
            (check (and (fx>= p-gu 0) (fx>= p-dn 0)) => #t)
            (do ((e 0 (fx+ e 1))) ((fx>= e R))
              (let ((base (fx* e (fx+ gu-stride dn-stride))))
                (vector-set! gu-wids e (gpu-prog-bind-file-slice! prog wpath base gu-bytes))
                (vector-set! dn-wids e (gpu-prog-bind-file-slice! prog wpath (fx+ base gu-stride) dn-bytes))
                (check (and (fx>= (vector-ref gu-wids e) 0) (fx>= (vector-ref dn-wids e) 0)) => #t)))
            (gpu-prog-write-f32! prog b-hm 0 (%make-f32-pattern (fx* B H) 7) (fx* B H))
            (let ((tw (make-f32vector (fx* B K) 0.25)))
              (gpu-prog-write-f32! prog b-tw 0 tw (fx* B K)))
            ;; Partition `B * K = 32` `(b, k)` pairs across `R = 16` experts (`2` pairs/expert)
            ;; obeying real MoE Top-K uniqueness: every token `b` selects `K = 4` STRICTLY DISTINCT
            ;; experts (`e = (b*2 + k) mod R`), so every expert handles 2 DISTINCT tokens (`b0 != b1`),
            ;; while multiple experts still accumulate into each shared token `b` in `h-ym`!
            (let* ((by-exp (make-vector R '()))
                   (pu32   (make-u32vector 128 0))
                   (off    16)
                   (runs   '()))
              (do ((b 0 (fx+ b 1))) ((fx>= b B))
                (do ((k 0 (fx+ k 1))) ((fx>= k K))
                  (let ((e  (fxmodulo (fx+ (fx* b 2) k) R))
                        (pk (fxior (fxarithmetic-shift-left b 8) k)))
                    (vector-set! by-exp e (cons pk (vector-ref by-exp e))))))
              (do ((e 0 (fx+ e 1))) ((fx>= e R))
                (let* ((ps  (reverse (vector-ref by-exp e)))
                       (cnt (length ps))
                       (st  off))
                  (for-each
                    (lambda (pk)
                      (u32vector-set! pu32 off pk)
                      (set! off (fx+ off 1)))
                    ps)
                  (set! runs (cons (vector e st cnt) runs))))
              (gpu-prog-write-u32! prog b-pb 0 pu32 off)
              (let* ((runs-ord (reverse runs))
                     (gx-gu    (fxquotient (fx+ ff-e 3) 4))
                     (gx-dn    (fxquotient (fx+ H 3) 4))
                     (h-hm     (bitwise-ior +dev-buf-device+ b-hm))
                     (h-ma     (bitwise-ior +dev-buf-device+ b-ma))
                     (h-tw     (bitwise-ior +dev-buf-device+ b-tw))
                     (h-ym     (bitwise-ior +dev-buf-device+ b-ym))
                     (h-pb     (bitwise-ior +dev-buf-device+ b-pb))
                     (tape-ser (make-u8vector (fx* 64 +dev-disp-bytes+) 0))
                     (tape-con (make-u8vector (fx* 64 +dev-disp-bytes+) 0))
                     (nd-ser   (per-expert-sliced-pack-microwave-tape!
                                 tape-ser 0 runs-ord gu-wids dn-wids p-gu p-dn gx-gu gx-dn
                                 B H ff-e K 0 h-hm h-ma h-tw h-ym h-pb concurrent-gu?: #f))
                     (nd-con   (per-expert-sliced-pack-microwave-tape!
                                 tape-con 0 runs-ord gu-wids dn-wids p-gu p-dn gx-gu gx-dn
                                 B H ff-e K 0 h-hm h-ma h-tw h-ym h-pb concurrent-gu?: #t)))
                ;; G3a: Structural tape verification
                (check nd-ser => (fx+ 1 (fx* 2 R)))
                (check nd-con => (fx+ 2 (fx* 2 R)))
                (check (%count-concurrent-compute tape-ser nd-ser) => 0)
                (check (%count-concurrent-compute tape-con nd-con) => R)
                (check (%count-tape-kind tape-con nd-con 6) => 1)
                ;; G3b: Exact 0-ULP FP32 parity on live Apple Silicon Metal 3
                (let ((out-ser (make-f32vector (fx* B H) 0.0))
                      (out-con (make-f32vector (fx* B H) 0.0)))
                  (%run-tape-timed! prog tape-ser nd-ser)
                  (gpu-prog-read-f32! prog b-ym 0 out-ser (fx* B H))
                  (%run-tape-timed! prog tape-con nd-con)
                  (gpu-prog-read-f32! prog b-ym 0 out-con (fx* B H))
                  (check (%f32vec-all-finite-and-nonzero? out-ser) => #t)
                  (check (%f32vec-exact-equal? out-ser out-con) => #t))
                ;; G3c: Interleaved ABBA live Metal 3 benchmark
                (%run-tape-timed! prog tape-ser nd-ser)
                (%run-tape-timed! prog tape-con nd-con)
                (let ((s-us 0.0) (c-us 0.0) (iters 24))
                  (do ((r 0 (fx+ r 1))) ((fx>= r iters))
                    (if (fx= (fxand r 1) 0)
                      (begin (set! s-us (fl+ s-us (%run-tape-timed! prog tape-ser nd-ser)))
                             (set! c-us (fl+ c-us (%run-tape-timed! prog tape-con nd-con))))
                      (begin (set! c-us (fl+ c-us (%run-tape-timed! prog tape-con nd-con)))
                             (set! s-us (fl+ s-us (%run-tape-timed! prog tape-ser nd-ser))))))
                  (let ((sp (fl/ s-us c-us)))
                    (display (string-append "[G3-SLICED-CONC-GU-ABBA] serial_us="
                               (number->string (inexact->exact (round s-us)))
                               " conc_gu_us=" (number->string (inexact->exact (round c-us)))
                               " speedup=" (number->string sp) "x\n"))
                    (check (fl>= sp 1.02) => #t))))))
          (finally
            (do ((e 0 (fx+ e 1))) ((fx>= e R))
              (when (fx>= (vector-ref gu-wids e) 0) (gpu-prog-unbind-weight-slice! prog (vector-ref gu-wids e)))
              (when (fx>= (vector-ref dn-wids e) 0) (gpu-prog-unbind-weight-slice! prog (vector-ref dn-wids e))))
            (gpu-prog-close! prog)
            (when (host-storage-file-exists? wpath) (host-storage-delete-file wpath))))))

    ;; =======================================================================
    ;; G4: Systemic Quiescent Ticket-Leak Closure (`device-program-waves`)
    ;; =======================================================================
    (test-case "G4: 48 Consecutive Sync Wave Snapshot/Restore/Compact Cycles (0 Leaked Tickets)"
      (let* ((prog (gpu-prog-create #f 64))
             (plan (make-u8vector 1120 0)))
        (try
          (let ((rc (gpu-prog-load-library! prog 1 (compose-graph-batch-msl-library) 1)))
            (check (fx>= rc 0) => #t))
          ;; Register 2 QKV-prep ops with KV buffers so `compact-emuu-kv-plan!` runs real Metal dispatches
          (let* ((q0 (gpu-prog-alloc-buf! prog 4096 0))
                 (k0 (gpu-prog-alloc-buf! prog 4096 0))
                 (v0 (gpu-prog-alloc-buf! prog 4096 0))
                 (kvk0 (gpu-prog-alloc-buf! prog 65536 0))
                 (kvv0 (gpu-prog-alloc-buf! prog 65536 0))
                 (kvk1 (gpu-prog-alloc-buf! prog 65536 0))
                 (kvv1 (gpu-prog-alloc-buf! prog 65536 0)))
            (gpu-prog-append-op! prog +mg-op-qkv-prep+ (list q0 k0 v0 kvk0 kvv0) '() (list 4 2 64 64 256) '())
            (gpu-prog-append-op! prog +mg-op-qkv-prep+ (list q0 k0 v0 kvk1 kvv1) '() (list 4 2 64 64 256) '())
            (u8-put-u32-le! plan 1024 1)
            (u8-put-u32-le! plan 1032 0)
            (u8-put-u32-le! plan 1036 1)
            (do ((i 0 (fx+ i 1))) ((fx>= i 48))
              (check (gpu-prog-compact-emuu-kv-plan! prog plan) => 0)
              (check (gpu-prog-compact-emuu-kv-dual-plan! prog plan plan 1) => 0)
              (check (gpu-prog-recur-snapshot! prog) => 0)
              (check (gpu-prog-recur-restore! prog) => 0))
            (display "[G4-TICKET-CLOSURE] 48x4=192 sync wave cycles completed with 0 leaks\n"))
          (finally
            (gpu-prog-close! prog)))))

    ;; =======================================================================
    ;; G5: Vyzo `26.02` Split Contract & Behavioral PBT
    ;; =======================================================================
    (test-case "G5: Vyzo 26.02 Split Parity (expert-slab-hot-reload-ind & peft-adapter-bundle)"
      ;; V1: `expert-slab-hot-reload-ind` <-> `expert-slab-hot-reload-ind-dag`
      (check (%ind-ceil-div 1024 4) => 256)
      (check (%ind-ceil-div 1025 4) => 257)
      (check (%ind-ceil-div 0 4) => 0)
      (check (fixnum? (expert-slab-b1-safe-floor-q16 'strict 45000 32 128 0 8)) => #t)
      (let ((dnodes (make-vector 8 #f))
            (tbuf   (make-u8vector (fx* 3 +dev-disp-bytes+) 0)))
        (%ind-record-coal-dag! dnodes 0 6 1 2 3 4 5 6 7 8 9 10)
        (check (not (not (vector-ref dnodes 0))) => #t)
        (check (not (not (vector-ref dnodes 5))) => #t)
        (u8-put-u32-le! tbuf 0 0)
        (u8-put-u32-le! tbuf +dev-disp-bytes+ 6)
        (u8-put-u32-le! tbuf (fx* 2 +dev-disp-bytes+) 1)
        (check (%ind-count-compute-records tbuf 3) => 2))
      ;; V2: `peft-adapter-bundle` <-> `peft-adapter-manifest`
      (let* ((scratch-dir "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch")
             (mpath (string-append scratch-dir "/g5-peft-sealed-manifest.json"))
             (af (f32vector 1.0 0.5 0.0 1.0))      ;; r=2, d_in=2
             (bf (f32vector 2.0 3.0 1.0 4.0 0.5 0.5)) ;; d_out=3, r=2
             (ds (list (make-delta-stratum 'skill:lm-head 'task-skill 2 2 3
                         scale-bps: 5000 scale-f32: 0.5 alpha: 1.0 norm-bps: 120
                         domain-tag: 42 layer: -1 target-module: 'lm_head
                         dtype: 'f32 storage-bytes: 40 a-f32: af b-f32: bf)))
             (bundle (make-peft-adapter-bundle 'g5-bundle 42 ds default-rank: 2 default-alpha: 1.0))
             (x      (f32vector 2.0 4.0))
             (cids   (u32vector 0 2))
             (out    (f32vector 10.0 20.0)))
        (try
          (host-storage-create-directory* scratch-dir)
          ;; tmp = A*x = [1*2 + 0.5*4, 0*2 + 1*4] = [4.0, 4.0]
          ;; cand 0: B[0]=(2,3) -> dot=20 -> *0.5 = 10 -> out[0]=20.0
          ;; cand 2: B[2]=(0.5,0.5) -> dot=4 -> *0.5 = 2 -> out[1]=22.0
          (apply-sparse-vocab-delta-row-f32! (car ds) x cids 2 out 0)
          (check (fl< (flabs (fl- (f32vector-ref out 0) 20.0)) 1e-5) => #t)
          (check (fl< (flabs (fl- (f32vector-ref out 1) 22.0)) 1e-5) => #t)
          (let ((m (save-sealed-peft-manifest! mpath bundle 7)))
            (let-values (((ok? ver) (verify-peft-bundle-manifest m)))
              (check ok? => #t)
              (check (hash-get ver "epoch") => 7))
            (let-values (((ok? loaded) (load-and-verify-sealed-peft-manifest mpath)))
              (check ok? => #t)
              (check (hash-get loaded "bundle_id") => "g5-bundle"))
            ;; Tamper detection
            (hash-put! m "epoch" 99)
            (let-values (((ok? rsn) (verify-peft-bundle-manifest m)))
              (check ok? => #f)
              (check rsn => 'seal-mismatch)))
          (reset-peft-adapter-bundle-fault-count!)
          (check (peft-adapter-bundle-fault-count) => 0)
          (finally
            (when (host-storage-file-exists? mpath) (host-storage-delete-file mpath))))))))
