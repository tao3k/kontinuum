;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1 (T1): 1-CB Concurrent-DAG Cold-Boot `Q4_K_GPU` Weight Arena Packing
;;;            (`q4kgpu-pack-jobs-concurrent!`: 1 `MTLDispatchTypeConcurrent` CB vs
;;;            legacy 16-chunk serial sync CBs, `0-ULP` byte-exact + warm A/B).
;;;   G2 (T2): Hybrid GDN 24-Layer (48-Buffer) Lineage Pool Cached Hardware Blit +
;;;            Newest-First LIFO Ticket Drain & Release Closure (`0-ULP` across all
;;;            48 `S`/`conv` buffers + multi-snapshot LIFO drain & ticket-ring release).
;;;   G3 (T3): Zero-Allocation Persistent GPU Scratch Bank for
;;;            `vocab-quotient-demon-gpu-eval!` (`0` per-call Metal alloc/free vs
;;;            10x alloc+free, auto-grow parity, `0-ULP` + warm A/B).
;;;   G4 (T4): Over-RAM MoE `B > 1` Micro-Wave 0 Overlap (`materialize || Dense FFN tk-B`
;;;            + deferred `tk-B` reap) vs serial `wait(tk-B) -> materialize` (`0-ULP` + A/B).
;;;   G5 (V1/V2): Vyzo `26.02` split functional parity for `audit-chain-policy-reload` +
;;;               `audit-chain-codec` and `federated-bloom-inventory` + `federated-bloom-core`.

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u8-put-u64-le!
                 u32s->u8v-le f32->u32-bits
                 pack-gpu-dispatch-256b!
                 pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library
                 compose-graph-batch-msl-library)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/q4k-gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/types
        :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/objects
        :tao3k/kontinuum/runtime/wavefront/per-expert-sliced-driver
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/mcone-wave-driver
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/stratum-actuator
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-codec
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-core
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory)

(export q4k-concurrent-arena-gdn-pool-vq-bank-sliced-overlap-and-vyzo-pbt-test)

(def (%now-us) => :flonum (fl* (host-clock-now-s) 1000000.0))

(def (%host-work-us (dur-us : :flonum)) => :void
  (let ((end (fl+ (%now-us) dur-us)))
    (let lp ((acc 0))
      (if (fl>= (%now-us) end)
        (void)
        (lp (fx+ acc 1))))))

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

;; Generate deterministic valid Q4_K (`ggml_type = 12`, `144 B` per 256 weights) payload.
(def (%make-q4k-payload (N : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nb (fx* N (fxquotient K 256)))
         (u  (make-u8vector (fx* nb 144) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b nb) u)
      (let ((off (fx* b 144)))
        ;; d (fp16 ~0.25), dmin (fp16 ~0.0625), scales[12], qs[128]
        (u8vector-set! u off #x00)       (u8vector-set! u (fx+ off 1) #x34)
        (u8vector-set! u (fx+ off 2) #x00) (u8vector-set! u (fx+ off 3) #x2C)
        (do ((j 4 (fx+ j 1))) ((fx>= j 144))
          (u8vector-set! u (fx+ off j) (fxmodulo (fx+ (fx* b 17) (fx* j 31) seed) 256)))))))

;; Legacy 16-chunk serial sync Q4_K packer (pre-T1 baseline).
(def (%legacy-pack-q4k-16cb! prog (p-pack : :fixnum) (jobs : :list))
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

;; Legacy per-call 10x alloc+free `vocab-quotient-demon-gpu-eval!` reference (pre-T3 baseline).
(def (%legacy-vq-demon-alloc10! (ctx : latent-depth-loop-gpu-ctx)
                                (w-f32 : :f32vector) (x-f32 : :f32vector) (hot-ids : :u32vector)
                                (c-mu : :f32vector) (c-rad : :f32vector)
                                (H : :fixnum) (K-hot : :fixnum) (G : :fixnum))
  (using (c ctx :- latent-depth-loop-gpu-ctx)
    (let* ((bw   (gpu-prog-alloc-buf! c.prog (fxmax 64 (fx* (f32vector-length w-f32) 4)) 0))
           (bx   (gpu-prog-alloc-buf! c.prog (fxmax 64 (fx* H 4)) 0))
           (bhid (gpu-prog-alloc-buf! c.prog (fxmax 64 (fx* K-hot 4)) 0))
           (bot  (gpu-prog-alloc-buf! c.prog 64 0))
           (bov  (gpu-prog-alloc-buf! c.prog 64 0))
           (bsc  (gpu-prog-alloc-buf! c.prog 64 0))
           (bcmu (gpu-prog-alloc-buf! c.prog (fxmax 64 (fx* (fxmax 1 (fx* G H)) 4)) 0))
           (bcrd (gpu-prog-alloc-buf! c.prog (fxmax 64 (fx* (fxmax 1 G) 4)) 0))
           (bsur (gpu-prog-alloc-buf! c.prog (fxmax 64 (fx* (fxmax 1 G) 4)) 0))
           (bind (gpu-prog-alloc-buf! c.prog 64 0))
           (tape c.tape-u8)
           (ot   (make-u32vector 1 #xFFFFFFFF))
           (ov   (make-f32vector 1 0.0))
           (sc   (make-u32vector 1 0)))
      (gpu-prog-write-f32! c.prog bw 0 w-f32 (f32vector-length w-f32))
      (gpu-prog-write-f32! c.prog bx 0 x-f32 H)
      (gpu-prog-write-u32! c.prog bhid 0 hot-ids K-hot)
      (gpu-prog-write-f32! c.prog bcmu 0 c-mu (fx* G H))
      (gpu-prog-write-f32! c.prog bcrd 0 c-rad G)
      (pack-gpu-dispatch-256b!
        tape 0 +dev-disp-tg+ c.pso-vq-hot 1 1 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ bw))
              (list 1 (bitwise-ior +dev-buf-device+ bx))
              (list 2 (bitwise-ior +dev-buf-device+ bhid))
              (list 3 (bitwise-ior +dev-buf-device+ bot))
              (list 4 (bitwise-ior +dev-buf-device+ bov))
              (list 5 (bitwise-ior +dev-buf-device+ bsc)))
        (list (list 6 K-hot) (list 7 H)))
      (pack-gpu-dispatch-256b!
        tape 1 +dev-disp-tg+ c.pso-vq-demon 1 1 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ bcmu))
              (list 1 (bitwise-ior +dev-buf-device+ bcrd))
              (list 2 (bitwise-ior +dev-buf-device+ bx))
              (list 3 (bitwise-ior +dev-buf-device+ bov))
              (list 4 (bitwise-ior +dev-buf-device+ bsur))
              (list 5 (bitwise-ior +dev-buf-device+ bsc))
              (list 6 (bitwise-ior +dev-buf-device+ bind)))
        (list (list 7 G) (list 8 H)))
      (let* ((tk (gpu-prog-submit-tape! c.prog tape 2))
             (_w (when (fx>= tk 0) (gpu-prog-wait-ticket! c.prog tk))))
        (gpu-prog-release-tickets! c.prog)
        (gpu-prog-read-u32! c.prog bot 0 ot 1)
        (gpu-prog-read-f32! c.prog bov 0 ov 1)
        (gpu-prog-read-u32! c.prog bsc 0 sc 1))
      (for-each (lambda (bid) (gpu-prog-free-buf! c.prog bid))
                (list bw bx bhid bot bov bsc bcmu bcrd bsur bind))
      (let* ((raw-tok (u32vector-ref ot 0))
             (tok-id  (if (fx>= raw-tok #x80000000) -1 raw-tok)))
        (values tok-id (f32vector-ref ov 0) (u32vector-ref sc 0))))))

(def q4k-concurrent-arena-gdn-pool-vq-bank-sliced-overlap-and-vyzo-pbt-test
  (test-suite "Q4_K 1-CB Concurrent Arena, GDN Pool Conc-Copy, Persistent VQ Bank, MoE Overlap & Vyzo Splits"

    (test-case "G1 (T1): 1-CB Concurrent-DAG Q4_K_GPU Weight Arena Packing (64 matrices, 0-ULP + A/B)"
      (let* ((tmp-gguf "/tmp/kont-g1-q4k-arena-pack.gguf")
             (n-mats 64) (N 256) (K 256)
             (nt32 (fxquotient N 32)) (nk64 (fxquotient K 64))
             (tile-nb (* nt32 nk64 +q4kgpu-tile-bytes+))
             (specs (let lp ((i 0) (acc '()))
                      (if (fx>= i n-mats) (reverse acc)
                        (lp (fx+ i 1)
                            (cons (vector (string-append "blk." (number->string i) ".w")
                                          12 K N (%make-q4k-payload N K (fx+ 11 (fx* i 5))))
                                  acc))))))
        (%write-multi-gguf! tmp-gguf specs)
        (let* ((store (gguf-mmap-store-open tmp-gguf))
               (prog  (gpu-prog-create store 64)))
          (dynamic-wind
            void
            (lambda ()
              (%load-metal-libs! prog)
              (let* ((p-pack (gpu-prog-resolve-pso! prog 1 "mg_pack_q4k_gpu_tile" -1 0 0 0 0))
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
                ;; 1. 0-ULP byte-for-byte identity across ALL 64 packed Q4_K_GPU weight matrices
                (%legacy-pack-q4k-16cb! prog p-pack ref-jobs)
                (check (q4kgpu-pack-jobs-concurrent! prog p-pack conc-jobs) => #t)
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
                      (let* ((t0 (%now-us)) (_ (%legacy-pack-q4k-16cb! prog p-pack ref-jobs)) (d0 (fl- (%now-us) t0))
                             (t1 (%now-us)) (_ (q4kgpu-pack-jobs-concurrent! prog p-pack conc-jobs)) (d1 (fl- (%now-us) t1)))
                        (set! ref-ts (cons d0 ref-ts)) (set! conc-ts (cons d1 conc-ts)))
                      (let* ((t1 (%now-us)) (_ (q4kgpu-pack-jobs-concurrent! prog p-pack conc-jobs)) (d1 (fl- (%now-us) t1))
                             (t0 (%now-us)) (_ (%legacy-pack-q4k-16cb! prog p-pack ref-jobs)) (d0 (fl- (%now-us) t0)))
                        (set! ref-ts (cons d0 ref-ts)) (set! conc-ts (cons d1 conc-ts)))))
                  (let* ((mr (%median-fl ref-ts))
                         (mc (%median-fl conc-ts))
                         (sp (fl/ mr (flmax 1.0 mc))))
                    (displayln "[G1] q4k_arena_pack_64mats legacy_serial=" (inexact->exact (round mr))
                               "us conc_1cb=" (inexact->exact (round mc))
                               "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                    (check (fl>= sp 1.25) => #t)))))
            (lambda ()
              (gpu-prog-close! prog)
              (gguf-mmap-store-close! store)
              (with-catch void (lambda () (delete-file tmp-gguf))))))))

    (test-case "G2 (T2): Hybrid GDN 24L (48-buf) Lineage Pool Cached Blit + LIFO Drain & Ticket Release (0-ULP)"
      (let* ((prog (parameterize ((current-gpu-prog-initial-batch-cap 4)) (gpu-prog-create #f 64)))
             (n-gdn 24) (nk 2) (nv 4) (dk 128)
             (qkv-f (+ (* 2 nk dk) (* nv dk)))
             (s-bytes (* nv dk dk 4))     ;; 256 KiB per layer
             (c-bytes (* 4 qkv-f 4)))     ;;  16 KiB per layer
        (dynamic-wind
          void
          (lambda ()
            (%load-metal-libs! prog)
            (let ((b-qkv (gpu-prog-alloc-buf! prog (* qkv-f 4) 0))
                  (b-ba  (gpu-prog-alloc-buf! prog (* 2 nv 4) 0))
                  (b-y   (gpu-prog-alloc-buf! prog (* nv dk 4) 0))
                  (s-bufs (make-vector n-gdn -1))
                  (c-bufs (make-vector n-gdn -1)))
              (do ((g 0 (fx+ g 1))) ((fx>= g n-gdn))
                (let ((cb (gpu-prog-alloc-buf! prog c-bytes 1))
                      (sb (gpu-prog-alloc-buf! prog s-bytes 1)))
                  (vector-set! c-bufs g cb) (vector-set! s-bufs g sb)
                  (gpu-prog-append-op! prog +mg-op-gdn-conv-silu+ (list b-qkv cb) '() (list qkv-f) '())
                  (gpu-prog-append-op! prog +mg-op-gdn-recurrence+ (list b-qkv b-ba sb b-y) '() (list nk nv dk 0) '())))
              ;; Fill all 48 live GDN buffers with deterministic non-zero patterns
              (let ((s-orig (make-u8vector s-bytes 0))
                    (c-orig (make-u8vector c-bytes 0))
                    (s-zero (make-u8vector s-bytes 0))
                    (c-zero (make-u8vector c-bytes 0))
                    (s-read (make-u8vector s-bytes 0))
                    (c-read (make-u8vector c-bytes 0)))
                (do ((i 0 (fx+ i 1))) ((fx>= i s-bytes)) (u8vector-set! s-orig i (fxmodulo (fx+ (fx* i 13) 7) 251)))
                (do ((i 0 (fx+ i 1))) ((fx>= i c-bytes)) (u8vector-set! c-orig i (fxmodulo (fx+ (fx* i 19) 3) 251)))
                (do ((g 0 (fx+ g 1))) ((fx>= g n-gdn))
                  (gpu-prog-write-u8! prog (vector-ref s-bufs g) 0 s-orig s-bytes)
                  (gpu-prog-write-u8! prog (vector-ref c-bufs g) 0 c-orig c-bytes))
                (gpu-prog-set-pos! prog 12)
                (let ((pool (make-gdn-lineage-pool prog 4)))
                  ;; 1. Verify slot 0 cached hardware blit DMA round-trip (0-ULP across all 48 buffers)
                  (check (gdn-pool-snapshot-slot! pool 0 -1 1 42) => 0)
                  ;; Wipe all 48 live buffers and restore from slot 0
                  (do ((g 0 (fx+ g 1))) ((fx>= g n-gdn))
                    (gpu-prog-write-u8! prog (vector-ref s-bufs g) 0 s-zero s-bytes)
                    (gpu-prog-write-u8! prog (vector-ref c-bufs g) 0 c-zero c-bytes))
                  (gpu-prog-set-pos! prog 32)
                  (let-values (((rc rpos rep rtok) (gdn-pool-restore-slot! pool 0 0 1)))
                    (check rc => 0) (check rpos => 12) (check rep => 1) (check rtok => 42))
                  (do ((g 0 (fx+ g 1))) ((fx>= g n-gdn))
                    (gpu-prog-read-u8! prog (vector-ref s-bufs g) 0 s-read s-bytes)
                    (gpu-prog-read-u8! prog (vector-ref c-bufs g) 0 c-read c-bytes)
                    (check (%u8-eq? s-orig s-read) => #t)
                    (check (%u8-eq? c-orig c-read) => #t))
                  ;; 2. Verify multi-burst async snapshots + newest-first LIFO drain + ticket release closure
                  (gdn-pool-release-slot! pool 0)
                  (do ((k 0 (fx+ k 1))) ((fx>= k 3))
                    (check (gdn-pool-snapshot-slot-async! pool 1 0 (fx+ 2 k) (fx+ 90 k)) => 0)
                    (check (gdn-pool-snapshot-slot-async! pool 2 1 (fx+ 10 k) (fx+ 100 k)) => 0)
                    (check (gdn-pool-snapshot-slot-async! pool 3 2 (fx+ 20 k) (fx+ 110 k)) => 0)
                    (check (gdn-pool-drain-tickets! pool) => 0)
                    (gdn-pool-release-slot! pool 1)
                    (gdn-pool-release-slot! pool 2)
                    (gdn-pool-release-slot! pool 3))
                  ;; 3. Warm median latency of 4-slot burst: 4 async submits + 1 LIFO drain vs 4 sync waits
                  (let ((run-burst!
                          (lambda (async?)
                            (let ((t0 (%now-us)))
                              (if async?
                                (begin
                                  (gdn-pool-snapshot-slot-async! pool 0 -1 30 1)
                                  (gdn-pool-snapshot-slot-async! pool 1 0 31 2)
                                  (gdn-pool-snapshot-slot-async! pool 2 1 32 3)
                                  (gdn-pool-snapshot-slot-async! pool 3 2 33 4)
                                  (gdn-pool-drain-tickets! pool))
                                (begin
                                  (gdn-pool-snapshot-slot! pool 0 -1 30 1)
                                  (gdn-pool-snapshot-slot! pool 1 0 31 2)
                                  (gdn-pool-snapshot-slot! pool 2 1 32 3)
                                  (gdn-pool-snapshot-slot! pool 3 2 33 4)))
                              (let ((dt (fl- (%now-us) t0)))
                                (gdn-pool-release-slot! pool 0)
                                (gdn-pool-release-slot! pool 1)
                                (gdn-pool-release-slot! pool 2)
                                (gdn-pool-release-slot! pool 3)
                                dt))))
                        (ts '()) (ta '()))
                    (run-burst! #f) (run-burst! #t)
                    (do ((r 0 (fx+ r 1))) ((fx>= r 9))
                      (if (fx= (fxmodulo r 2) 0)
                        (begin (set! ts (cons (run-burst! #f) ts)) (set! ta (cons (run-burst! #t) ta)))
                        (begin (set! ta (cons (run-burst! #t) ta)) (set! ts (cons (run-burst! #f) ts)))))
                    (let* ((ms (%median-fl ts)) (ma (%median-fl ta)) (sp (fl/ ms (flmax 1.0 ma))))
                      (displayln "[G2] gdn_pool_24L_4slot_burst sync_4waits=" (inexact->exact (round ms))
                                 "us async_lifo_1wait=" (inexact->exact (round ma))
                                 "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                      (check (fl>= sp 1.15) => #t)))))))
          (lambda () (gpu-prog-close! prog)))))

    (test-case "G3 (T3): Persistent GPU Scratch Bank for vocab-quotient-demon-gpu-eval! (0-ULP + A/B)"
      (let ((prog (gpu-prog-create #f 64)))
        (dynamic-wind
          void
          (lambda ()
            (%load-metal-libs! prog)
            (let* ((H 256) (K-hot 64) (G 32)
                   (ctx (latent-depth-loop-attach! prog H))
                   (w   (make-f32vector (* K-hot H) 0.0))
                   (x   (make-f32vector H 0.0))
                   (hid (make-u32vector K-hot 0))
                   (cmu (make-f32vector (* G H) 0.0))
                   (crd (make-f32vector G 0.05)))
              (dynamic-wind
                void
                (lambda ()
                  (do ((i 0 (fx+ i 1))) ((fx>= i H))
                    (f32vector-set! x i (fl* 0.05 (exact->inexact (fx- (fxmodulo i 17) 8)))))
                  (do ((k 0 (fx+ k 1))) ((fx>= k K-hot))
                    (u32vector-set! hid k (fx+ 100 k))
                    (do ((j 0 (fx+ j 1))) ((fx>= j H))
                      (f32vector-set! w (fx+ (fx* k H) j)
                        (if (fx= k 19)
                          (fl* 0.5 (f32vector-ref x j))
                          (fl* 0.01 (exact->inexact (fx- (fxmodulo (fx+ k j) 11) 5)))))))
                  (do ((g 0 (fx+ g 1))) ((fx>= g G))
                    (do ((j 0 (fx+ j 1))) ((fx>= j H))
                      (f32vector-set! cmu (fx+ (fx* g H) j)
                        (fl* 0.005 (exact->inexact (fx- (fxmodulo (fx+ g j) 9) 4))))))
                  ;; 1. 0-ULP exact parity between legacy 10x alloc/free & persistent bank
                  (let-values (((t0 v0 s0) (%legacy-vq-demon-alloc10! ctx w x hid cmu crd H K-hot G))
                               ((t1 v1 s1) (vocab-quotient-demon-gpu-eval! ctx w x hid cmu crd H K-hot G)))
                    (check t0 => t1)
                    (check (f32->u32-bits v0) => (f32->u32-bits v1))
                    (check s0 => s1))
                  ;; 2. Auto-grow check (`G = 32 -> 64`) preserves 0-ULP
                  (let* ((G2 64)
                         (cmu2 (make-f32vector (* G2 H) 0.01))
                         (crd2 (make-f32vector G2 0.05)))
                    (let-values (((t0 v0 s0) (%legacy-vq-demon-alloc10! ctx w x hid cmu2 crd2 H K-hot G2))
                                 ((t1 v1 s1) (vocab-quotient-demon-gpu-eval! ctx w x hid cmu2 crd2 H K-hot G2)))
                      (check t0 => t1)
                      (check (f32->u32-bits v0) => (f32->u32-bits v1))
                      (check s0 => s1)))
                  ;; 3. Warm interleaved A/B timing (`10x alloc+free` vs `0 alloc` persistent bank)
                  (let ((tl '()) (tp '()))
                    (do ((r 0 (fx+ r 1))) ((fx>= r 9))
                      (if (fx= (fxmodulo r 2) 0)
                        (let* ((a0 (%now-us)) (_ (%legacy-vq-demon-alloc10! ctx w x hid cmu crd H K-hot G)) (da (fl- (%now-us) a0))
                               (b0 (%now-us)) (_ (vocab-quotient-demon-gpu-eval! ctx w x hid cmu crd H K-hot G)) (db (fl- (%now-us) b0)))
                          (set! tl (cons da tl)) (set! tp (cons db tp)))
                        (let* ((b0 (%now-us)) (_ (vocab-quotient-demon-gpu-eval! ctx w x hid cmu crd H K-hot G)) (db (fl- (%now-us) b0))
                               (a0 (%now-us)) (_ (%legacy-vq-demon-alloc10! ctx w x hid cmu crd H K-hot G)) (da (fl- (%now-us) a0)))
                          (set! tl (cons da tl)) (set! tp (cons db tp)))))
                    (let* ((ml (%median-fl tl)) (mp (%median-fl tp)) (sp (fl/ ml (flmax 1.0 mp))))
                      (displayln "[G3] vq_demon_gpu alloc10=" (inexact->exact (round ml))
                                 "us persistent_bank=" (inexact->exact (round mp))
                                 "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                      (check (fl>= sp 1.25) => #t))))
                (lambda () (latent-depth-loop-close! ctx)))))
          (lambda () (gpu-prog-close! prog)))))

    (test-case "G4 (T4): Over-RAM MoE B>1 Micro-Wave 0 Overlap behind Dense FFN tk-B (0-ULP + A/B)"
      (let* ((prog (gpu-prog-create #f 64)))
        (dynamic-wind
          void
          (lambda ()
            (%load-metal-libs! prog)
            (let* ((p-cp (gpu-prog-resolve-pso! prog 1 "mg_oopp_copy_rows_b" -1 0 0 0 0))
                   (nb   (* 262144 4)) ;; 1 MiB dense FFN stand-in work
                   (src  (gpu-prog-alloc-raw-buf! prog nb 0))
                   (dstB (gpu-prog-alloc-raw-buf! prog nb 0))
                   (dstC (gpu-prog-alloc-raw-buf! prog nb 0))
                   (tapeB (make-u8vector (* 8 +dev-disp-bytes+) 0))
                   (tapeC (make-u8vector (* 8 +dev-disp-bytes+) 0))
                   (u-in  (make-u8vector nb 0)))
              (check (fx>= p-cp 0) => #t)
              (do ((i 0 (fx+ i 1))) ((fx>= i nb)) (u8vector-set! u-in i (fxmodulo (fx+ i 7) 251)))
              (gpu-prog-write-u8! prog src 0 u-in nb)
              ;; 8x 1-MiB copies per CB to emulate Dense FFN (`tk-B`) & MoE wave (`tk-C`)
              (do ((r 0 (fx+ r 1))) ((fx>= r 8))
                (pack-gpu-dispatch-256b! tapeB r +dev-disp-tg+ p-cp 16 1 1 256 1 1
                  `((0 ,(bitwise-ior +dev-buf-device+ src)) (1 ,(bitwise-ior +dev-buf-device+ dstB)))
                  `((2 ,(u32s->u8v-le '(16384)))))
                (pack-gpu-dispatch-256b! tapeC r +dev-disp-tg+ p-cp 16 1 1 256 1 1
                  `((0 ,(bitwise-ior +dev-buf-device+ dstB)) (1 ,(bitwise-ior +dev-buf-device+ dstC)))
                  `((2 ,(u32s->u8v-le '(16384))))))
              (let ((run-4layers!
                      (lambda (overlap?)
                        (let ((t0 (%now-us)) (prev-B -1))
                          (do ((l 0 (fx+ l 1))) ((fx>= l 4))
                            (let ((tk-B (gpu-prog-submit-tape! prog tapeB 8 0)))
                              (when (not overlap?) (gpu-prog-wait-ticket! prog tk-B))
                              ;; Simulated CPU expert slice materialization + `pairs-buf` pack (400 us)
                              (%host-work-us 400.0)
                              (let ((tk-C (gpu-prog-submit-tape! prog tapeC 8 0)))
                                (when (fx>= prev-B 0) (gpu-prog-wait-ticket! prog prev-B))
                                (gpu-prog-wait-ticket! prog tk-C)
                                (set! prev-B (if overlap? tk-B -1)))))
                          (when (fx>= prev-B 0) (gpu-prog-wait-ticket! prog prev-B))
                          (gpu-prog-release-tickets! prog)
                          (fl- (%now-us) t0))))
                    (u-ref (make-u8vector nb 0))
                    (u-ov  (make-u8vector nb 0)))
                ;; 1. 0-ULP parity
                (run-4layers! #f) (gpu-prog-read-u8! prog dstC 0 u-ref nb)
                (run-4layers! #t) (gpu-prog-read-u8! prog dstC 0 u-ov nb)
                (check (%u8-eq? u-ref u-ov) => #t)
                ;; 2. Warm interleaved A/B timing (`serial wait(tk-B)->materialize` vs `overlap`)
                (let ((ts '()) (to '()))
                  (do ((r 0 (fx+ r 1))) ((fx>= r 7))
                    (if (fx= (fxmodulo r 2) 0)
                      (begin (set! ts (cons (run-4layers! #f) ts))
                             (set! to (cons (run-4layers! #t) to)))
                      (begin (set! to (cons (run-4layers! #t) to))
                             (set! ts (cons (run-4layers! #f) ts)))))
                  (let* ((ms (%median-fl ts)) (mo (%median-fl to)) (sp (fl/ ms (flmax 1.0 mo))))
                    (displayln "[G4] moe_b_gt1_4L serial=" (inexact->exact (round ms))
                               "us overlapped=" (inexact->exact (round mo))
                               "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                    (check (fl>= sp 1.15) => #t))))))
          (lambda () (gpu-prog-close! prog)))))

    (test-case "G5 (V1/V2): Vyzo 26.02 split parity (audit-chain-policy-reload & federated-bloom-inventory)"
      ;; V1: audit-chain-codec + audit-chain-policy-reload
      (check (audit-chain-policy-reload-sealed?) => #t)
      (check (emmu-has-audit-chain-policy-reload?) => #t)
      (check (audit-chain-event-kind-valid? 'policy-reload) => #t)
      (check (audit-chain-policy-limits-valid? 4 67108864 16384 4096) => #t)
      (let* ((dir "/tmp/kont-g5-vyzo-audit-test")
             (ctl (make-audit-chain-policy-controller dir)))
        (dynamic-wind
          void
          (lambda ()
            (let ((r1 (append-emmu-audit-entry! ctl 1 'operator-note 200 "boot-ok")))
              (check (cdr (assq 'seq r1)) => 1)
              (check (cdr (assq 'http-status r1)) => 200))
            (let ((r2 (apply-emmu-policy-reload! ctl 1 2 8 134217728 32768 8192 detail: "upgrade")))
              (check (cdr (assq 'applied? r2)) => #t)
              (check (cdr (assq 'policy-epoch r2)) => 2))
            (let ((vr (verify-emmu-audit-chain ctl)))
              (check (cdr (assq 'valid? vr)) => #t)
              (check (fx>= (cdr (assq 'entries-verified vr)) 2) => #t)))
          (lambda ()
            (with-catch void (lambda () (delete-file (string-append dir "/emmu-audit.jsonl"))))
            (with-catch void (lambda () (delete-file (string-append dir "/emmu-audit.jsonl.1"))))
            (with-catch void (lambda () (delete-directory dir))))))
      ;; V2: federated-bloom-core + federated-bloom-inventory
      (check (substrate-has-federated-bloom-inventory?) => #t)
      (check (federated-bloom-inventory-sealed?) => #t)
      (let* ((b0 (emmu-bloom-empty-hex))
             (b1 (emmu-bloom-insert-prefix b0 12345 67890))
             (b2 (emmu-bloom-insert-prefix b0 54321 98765))
             (bm (emmu-bloom-merge-or b1 b2))
             (sl (compute-emmu-gossip-seal "c1" "n1" 1 1 2 60000 1000 bm)))
        (check (emmu-bloom-contains-prefix? b1 12345 67890) => #t)
        (check (emmu-bloom-contains-prefix? bm 54321 98765) => #t)
        (check (fx>= (emmu-bloom-popcount-bits bm) (emmu-bloom-popcount-bits b1)) => #t)
        (check (verify-emmu-gossip-seal? "c1" "n1" 1 1 2 60000 1000 bm sl) => #t)
        (check (verify-emmu-gossip-seal? "c1" "n1" 1 2 2 60000 1000 bm sl) => #f)
        (let ((adm (emmu-admit-gossip-digest 1 1 0 2 60000 1000 2000 #t b0 bm)))
          (check (cdr (assq 'admitted adm)) => #t))))))
