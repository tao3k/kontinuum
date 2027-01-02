;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Pure PBT Suite for:
;;;   1. Universal Blit-Exact Profitability Gate in `dag-compile-segmented-concurrent-template!`
;;;   2. Split-GU Two-Tier Concurrent Multi-Group MoE (`pre-wired-split-pack-concurrent-grouped-moe!`)
;;;      + Live Apple Silicon Metal 3 40-Layer Warm Interleaved A/B & 0-ULP Parity
;;;   3. Barrier-Free Concurrent-DAG Multi-Expert Lumi Q2/Q3 Requantization
;;;      (`lumi-nocache-slab-pack-concurrent-requant-batch!`): duplicate-slot fail-closed guard
;;;      + Live Apple Silicon Metal 3 Real `mg_requant_q4_0_to_q2_0` / `mg_requant_q4_0_to_q3_nu32`
;;;      Byte-Exact 0-ULP Parity & Warm Interleaved A/B Benchmark
;;;   4. Vyzo `26.02` Split Export & Contract Parity (`device-program`, `lumi-nocache-slab`,
;;;      `pre-wired-split-moe-ops`, `pre-wired-expert-slab-driver`)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? pack-gpu-dispatch-256b! pack-gpu-blit-copy-256b!
                 u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-tape-concurrent? dag-concurrent-profitable?
                 dag-compile-segmented-concurrent-tape!
                 dag-compile-segmented-concurrent-template!)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 create-pre-wired-pool-state)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-program? gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-u8! gpu-prog-read-u8!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab? lumi-nocache-slab-create!
                 lumi-nocache-slab-pack-concurrent-requant-batch!
                 lumi-nocache-slab-stats lumi-nocache-slab-close!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 make-pre-wired-transient-staging)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
                 make-pre-wired-split-up-staging
                 pre-wired-split-pack-concurrent-grouped-moe!
                 pre-wired-split-pack-grouped-dispatches!
                 pre-wired-split-resolve-layer-psos)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-create
                 pre-wired-expert-slab-driver-finalize!
                 pre-wired-expert-slab-driver-close!
                 pre-wired-expert-slab-driver-stats))

(export split-gu-concurrent-moe-and-lumi-requant-dag-pbt-test)

(def (%f32-bits (x : :flonum)) => :fixnum
  (cond ((fl= x 0.0) 0) ((fl= x 1.0) #x3F800000) (else #x358637BD)))

(def (%count-barriers (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd) c
      (lp (fx+ i 1)
          (if (fx= (u8-ref-u32-le tape (fx* i +dev-disp-bytes+)) 6) (fx+ c 1) c)))))

(def (%record-is-concurrent-compute? (tape : :u8vector) (idx : :fixnum)) => :boolean
  (let* ((off (fx* idx +dev-disp-bytes+))
         (k   (u8-ref-u32-le tape off))
         (flg (u8vector-ref tape (fx+ off 42))))
    (and (or (fx= k 0) (fx= k 1) (fx= k 2))
         (not (fx= (fxand flg 1) 0)))))

(def (%run-live-tape-timed! prog (tape : :u8vector) (nd : :fixnum)) => :flonum
  (let ((t0 (host-clock-now-s)))
    (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
      (when (fx< tk 0) (error "live Metal tape submit failed" tk))
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (when (not (fx= rc 0)) (error "live Metal tape wait failed" rc))))
    (gpu-prog-release-tickets! prog)
    (* (- (host-clock-now-s) t0) 1e6)))

(def (%u8-bit-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((na (u8vector-length a)))
    (and (fx= na (u8vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i na) #t)
                 ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

;; Seed deterministic Q4_0 blocks (`18 B` per 32-weight block: fp16 scale `0x3800` = 0.5 + nibble pattern).
(def (%make-synthetic-q4-0-u8 (nblks : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector (fx* nblks 18) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b nblks))
      (let ((off (fx* b 18))
            (v   (fxand (fx+ (fx* b 7) seed) 255)))
        ;; fp16 scale in [0.25 .. 1.0]: 0x3400 + ((b+seed)&7)*0x0100
        (u8vector-set! u off (fxand (fx* v 13) 255))
        (u8vector-set! u (fx+ off 1) (fx+ #x34 (fxand (fx+ b seed) 3)))
        (do ((k 2 (fx+ k 1))) ((fx>= k 18))
          (u8vector-set! u (fx+ off k) (fxand (fx+ (fx* k 19) v) 255)))))
    u))

(def split-gu-concurrent-moe-and-lumi-requant-dag-pbt-test
  (test-suite "Split-GU Two-Tier Concurrent MoE, Lumi Q2/Q3 Requant DAG, Blit-Exact Profitability & Vyzo 26.02 Splits"

    (test-case "G1: Blit-exact profitability gate in dag-compile-segmented-concurrent-template!"
      ;; 1a. Purely serial compute chain with 2 blit boundaries (`tot-sav = 0`):
      ;; MUST reject concurrent promotion (`conc? = #f`, `bars-saved = 0`).
      (let* ((n    6)
             (tape (make-u8vector (fx* n +dev-disp-bytes+) 0))
             (nds  (make-vector n #f)))
        ;; 0: compute(b0 -> b1), 1: compute(b1 -> b2), 2: blit(b2 -> b3, hard-fence),
        ;; 3: compute(b3 -> b4), 4: blit(b4 -> b5, hard-fence), 5: compute(b5 -> b6)
        (pack-gpu-dispatch-256b! tape 0 +dev-disp-tg+ 1 1 1 1 32 1 1 '((0 0) (1 1)) '())
        (vector-set! nds 0 (make-dag-node (list (make-dag-access 0 'all)) (list (make-dag-access 1 'all)) #f))
        (pack-gpu-dispatch-256b! tape 1 +dev-disp-tg+ 1 1 1 1 32 1 1 '((0 1) (1 2)) '())
        (vector-set! nds 1 (make-dag-node (list (make-dag-access 1 'all)) (list (make-dag-access 2 'all)) #f))
        (pack-gpu-blit-copy-256b! tape 2 2 3 64 0 0)
        (vector-set! nds 2 (make-dag-node (list (make-dag-access 2 'all)) (list (make-dag-access 3 'all)) #t))
        (pack-gpu-dispatch-256b! tape 3 +dev-disp-tg+ 1 1 1 1 32 1 1 '((0 3) (1 4)) '())
        (vector-set! nds 3 (make-dag-node (list (make-dag-access 3 'all)) (list (make-dag-access 4 'all)) #f))
        (pack-gpu-blit-copy-256b! tape 4 4 5 64 0 0)
        (vector-set! nds 4 (make-dag-node (list (make-dag-access 4 'all)) (list (make-dag-access 5 'all)) #t))
        (pack-gpu-dispatch-256b! tape 5 +dev-disp-tg+ 1 1 1 1 32 1 1 '((0 5) (1 6)) '())
        (vector-set! nds 5 (make-dag-node (list (make-dag-access 5 'all)) (list (make-dag-access 6 'all)) #f))
        (let-values (((ou ond _p0 _p1 _bt nb ns conc?)
                      (dag-compile-segmented-concurrent-template!
                        tape nds (make-u32vector 0) (make-u32vector 0) (make-u32vector 0) 10 #f)))
          (check conc? => #f)
          (check nb => 0)
          (check ns => 0)
          (check ond => n)
          (check (dag-tape-concurrent? ou ond) => #f)))
      ;; 1b. Parallel 3-way Q||K||V + blit + parallel 3-way Q||K||V (`tot-sav = 4`):
      ;; MUST promote (`conc? = #t`, `ns = 4`).
      (let* ((n    7)
             (tape (make-u8vector (fx* n +dev-disp-bytes+) 0))
             (nds  (make-vector n #f)))
        (do ((q 0 (fx+ q 1))) ((fx>= q 3))
          (pack-gpu-dispatch-256b! tape q +dev-disp-tg+ 1 1 1 1 32 1 1 `((0 0) (1 ,(fx+ 1 q))) '())
          (vector-set! nds q (make-dag-node (list (make-dag-access 0 'all)) (list (make-dag-access (fx+ 1 q) 'all)) #f)))
        (pack-gpu-blit-copy-256b! tape 3 1 10 64 0 0)
        (vector-set! nds 3 (make-dag-node (list (make-dag-access 1 'all)) (list (make-dag-access 10 'all)) #t))
        (do ((q 0 (fx+ q 1))) ((fx>= q 3))
          (let ((idx (fx+ 4 q)))
            (pack-gpu-dispatch-256b! tape idx +dev-disp-tg+ 1 1 1 1 32 1 1 `((0 10) (1 ,(fx+ 11 q))) '())
            (vector-set! nds idx (make-dag-node (list (make-dag-access 10 'all)) (list (make-dag-access (fx+ 11 q) 'all)) #f))))
        (let-values (((ou ond _p0 _p1 _bt nb ns conc?)
                      (dag-compile-segmented-concurrent-template!
                        tape nds (make-u32vector 0) (make-u32vector 0) (make-u32vector 0) 10 #f)))
          (check conc? => #t)
          (check ns => 4)
          (check nb => 0)
          (check (dag-tape-concurrent? ou ond) => #t))))

    (test-case "G2: Split-GU Two-Tier Concurrent Multi-Group MoE structure & Live Metal 3 40L 0-ULP A/B"
      ;; 2a. Structural PBT across `(ng4, ng8)` pairs `((2 . 1) (4 . 2) (8 . 4))`
      (let* ((pool (create-pre-wired-pool-state 2 64 8 cap-per-layer: 16))
             (stg  (make-pre-wired-transient-staging
                     #f 2 64 8 4096 4096 (make-vector 2 4096) (make-vector 2 4096)
                     1 0 10 11 4 4 0
                     (make-s32vector 2 0)
                     (make-vector 2 (make-s32vector 64 0))
                     (make-vector 2 (make-s32vector 64 0))
                     (make-vector 2 (make-s32vector 64 0))
                     (make-vector 2 (make-s32vector 64 0))
                     0 0 8 0 #f #f
                     (make-vector 2 (make-s32vector 64 0))
                     (make-s32vector 64 -1)
                     0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                     (make-s32vector 8 -1) (make-s32vector 8 -1)
                     (make-s32vector 8 0) (make-s32vector 8 0)
                     (make-vector 2 (make-s32vector 64 -1))
                     (make-u8vector 8 0) (make-vector 8 #f)
                     0 (make-s32vector 8 -1) 0 (make-u8vector 128 0)
                     #f #f #f #f 0 #f #f #f (make-vector 2 '()) 0 0))
             (sup  (make-pre-wired-split-up-staging #f 2 8 4096 (make-vector 2 4096) 1 12 #f #f))
             (sg   (make-s32vector 16 100))
             (su   (make-s32vector 16 200))
             (sd   (make-s32vector 16 300))
             (e2s  (make-s32vector 64 0)))
        (for-each
          (lambda (pr)
            (let* ((ng4    (car pr))
                   (ng8    (cdr pr))
                   (g4s    (let lp ((g 0) (a '()))
                             (if (fx>= g ng4) (reverse a)
                               (lp (fx+ g 1) (cons (list (fx* g 4) (fx+ (fx* g 4) 1)) a)))))
                   (g8s    (let lp ((g 0) (a '()))
                             (if (fx>= g ng8) (reverse a)
                               (lp (fx+ g 1) (cons (list (fx* g 8) (fx+ (fx* g 8) 1)) a)))))
                   (all-gs (append g4s g8s))
                   (nts    (make-list (fx+ ng4 ng8) 4))
                   (tape-t (make-u8vector (fx* (fx+ ng4 ng8 6) +dev-disp-bytes+) 0))
                   (tape-f (make-u8vector (fx* (fx+ ng4 ng8 6) +dev-disp-bytes+) 0))
                   (mnd-t  (pre-wired-split-pack-concurrent-grouped-moe!
                             tape-t pool stg sup 0 sg su sd e2s all-gs nts ng4
                             10 11 12 64 64 8 32 8 2048 768 8 0 64
                             (bitwise-ior +dev-buf-device+ 1) (bitwise-ior +dev-buf-device+ 2)
                             (bitwise-ior +dev-buf-device+ 3) (bitwise-ior +dev-buf-device+ 4)
                             (bitwise-ior +dev-buf-device+ 5) (bitwise-ior +dev-buf-device+ 6) #t))
                   (mnd-f  (pre-wired-split-pack-concurrent-grouped-moe!
                             tape-f pool stg sup 0 sg su sd e2s all-gs nts ng4
                             10 11 12 64 64 8 32 8 2048 768 8 0 64
                             (bitwise-ior +dev-buf-device+ 1) (bitwise-ior +dev-buf-device+ 2)
                             (bitwise-ior +dev-buf-device+ 3) (bitwise-ior +dev-buf-device+ 4)
                             (bitwise-ior +dev-buf-device+ 5) (bitwise-ior +dev-buf-device+ 6) #f)))
              (check mnd-t => (fx+ ng4 ng8 3))
              (check mnd-f => (fx+ ng4 ng8 1))
              (check (%count-barriers tape-t mnd-t) => 2)
              (check (%count-barriers tape-f mnd-f) => 1)
              (check (u8-ref-u32-le tape-t (fx* ng4 +dev-disp-bytes+)) => 6)
              (check (u8-ref-u32-le tape-t (fx* (fx+ ng4 ng8 1) +dev-disp-bytes+)) => 6)
              (do ((k 0 (fx+ k 1))) ((fx>= k ng4))
                (check (%record-is-concurrent-compute? tape-t k) => #t))
              (do ((k 0 (fx+ k 1))) ((fx>= k ng8))
                (check (%record-is-concurrent-compute? tape-t (fx+ ng4 1 k)) => #t))
              (check (%record-is-concurrent-compute? tape-t (fx+ ng4 ng8 2)) => #t)))
          '((2 . 1) (4 . 2) (8 . 4))))

      ;; 2b. Live Apple Silicon Metal 3 40-Layer Split-GU Two-Tier MoE (`4x GU || -> BAR -> 2x DN || -> BAR -> redk -> BAR -> 3-way Q||K||V tail`)
      (let* ((prog (gpu-prog-create #f 64))
             (msl  (compose-graph-batch-msl-library))
             (rc   (gpu-prog-load-library! prog 1 msl)))
        (check rc => 0)
        (let ((p-rms (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
              (p-add (gpu-prog-resolve-pso! prog 1 "mg_residual_add_rmsnorm_b" -1 0 0 0 0)))
          (check (and (fx>= p-rms 0) (fx>= p-add 0)) => #t)
          (let* ((H 2048) (B 8) (BH (fx* B H)) (bytes (fx* BH 4))
                 (eps-b (%f32-bits 1e-6)) (one-b (%f32-bits 1.0)) (nL 40)
                 (b-in  (gpu-prog-alloc-raw-buf! prog bytes 0))
                 (b-w   (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                 (gu-b  (vector (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)))
                 (dn-b  (vector (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)))
                 (b-acc (gpu-prog-alloc-raw-buf! prog bytes 0))
                 (b-nrm (gpu-prog-alloc-raw-buf! prog bytes 0))
                 (t-out (vector (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)))
                 (h-in  (bitwise-ior +dev-buf-device+ b-in))
                 (h-w   (bitwise-ior +dev-buf-device+ b-w))
                 (h-acc (bitwise-ior +dev-buf-device+ b-acc))
                 (h-nrm (bitwise-ior +dev-buf-device+ b-nrm))
                 (xin   (make-f32vector BH 0.0))
                 (wvec  (make-f32vector H 1.0))
                 (zero  (make-f32vector BH 0.0)))
            (do ((i 0 (fx+ i 1))) ((fx>= i BH))
              (f32vector-set! xin i (* 0.001 (exact->inexact (+ 1 (fxmodulo i 89))))))
            (do ((i 0 (fx+ i 1))) ((fx>= i H))
              (f32vector-set! wvec i (+ 0.5 (* 0.0005 (exact->inexact (fxmodulo i 47))))))
            (gpu-prog-write-f32! prog b-in 0 xin BH)
            (gpu-prog-write-f32! prog b-w  0 wvec H)
            ;; 40 layers * (4 GU + 2 DN + 1 reduce + 3 QKV tail) = 400 compute dispatches!
            (let* ((raw-nd (fx* nL 10))
                   (raw-u8 (make-u8vector (fx* raw-nd +dev-disp-bytes+) 0))
                   (dnodes (make-vector raw-nd #f))
                   (ci 0))
              (do ((l 0 (fx+ l 1))) ((fx>= l nL))
                (do ((g 0 (fx+ g 1))) ((fx>= g 4))
                  (let ((hg (bitwise-ior +dev-buf-device+ (vector-ref gu-b g))))
                    (pack-gpu-dispatch-256b! raw-u8 ci +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,h-in) (1 ,h-w) (2 ,hg)) `((3 ,H) (4 ,eps-b) (5 1)))
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access h-in 'all))
                                     (list (make-dag-access hg 'all)) #f))
                    (set! ci (fx+ ci 1))))
                (do ((g 0 (fx+ g 1))) ((fx>= g 2))
                  (let ((hg0 (bitwise-ior +dev-buf-device+ (vector-ref gu-b (fx* g 2))))
                        (hg1 (bitwise-ior +dev-buf-device+ (vector-ref gu-b (fx+ (fx* g 2) 1))))
                        (hd  (bitwise-ior +dev-buf-device+ (vector-ref dn-b g))))
                    (pack-gpu-dispatch-256b! raw-u8 ci +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,hg0) (1 ,h-w) (2 ,hd)) `((3 ,H) (4 ,eps-b) (5 1)))
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access hg0 'all) (make-dag-access hg1 'all))
                                     (list (make-dag-access hd 'all)) #f))
                    (set! ci (fx+ ci 1))))
                (let ((hd0 (bitwise-ior +dev-buf-device+ (vector-ref dn-b 0)))
                      (hd1 (bitwise-ior +dev-buf-device+ (vector-ref dn-b 1))))
                  (pack-gpu-dispatch-256b! raw-u8 ci +dev-disp-tg+ p-add B 1 1 256 1 1
                    `((0 ,h-acc) (1 ,hd0) (2 ,h-w) (3 ,h-nrm)) `((4 ,H) (5 ,one-b) (6 ,eps-b) (7 1)))
                  (vector-set! dnodes ci
                    (make-dag-node (list (make-dag-access h-acc 'all) (make-dag-access hd0 'all) (make-dag-access hd1 'all))
                                   (list (make-dag-access h-acc 'all) (make-dag-access h-nrm 'all)) #t))
                  (set! ci (fx+ ci 1)))
                (do ((q 0 (fx+ q 1))) ((fx>= q 3))
                  (let ((ht (bitwise-ior +dev-buf-device+ (vector-ref t-out q))))
                    (pack-gpu-dispatch-256b! raw-u8 ci +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,h-nrm) (1 ,h-w) (2 ,ht)) `((3 ,H) (4 ,eps-b) (5 1)))
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access h-nrm 'all))
                                     (list (make-dag-access ht 'all)) #f))
                    (set! ci (fx+ ci 1)))))
              (let-values (((conc-u8 conc-nd _p0 _p1 nbars nsav)
                            (dag-compile-segmented-concurrent-tape!
                              raw-u8 dnodes (make-u32vector 0) (make-u32vector 0) #f)))
                (check (dag-tape-concurrent? conc-u8 conc-nd) => #t)
                (gpu-prog-write-f32! prog b-acc 0 zero BH)
                (let ((tk0 (gpu-prog-submit-tape! prog raw-u8 raw-nd 0)))
                  (gpu-prog-wait-ticket! prog tk0)
                  (gpu-prog-release-tickets! prog))
                (let ((ref-acc (make-f32vector BH 0.0)) (got-acc (make-f32vector BH 0.0))
                      (ref-q0  (make-f32vector BH 0.0)) (got-q0  (make-f32vector BH 0.0))
                      (ref-q2  (make-f32vector BH 0.0)) (got-q2  (make-f32vector BH 0.0)))
                  (gpu-prog-read-f32! prog b-acc 0 ref-acc BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 0) 0 ref-q0 BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 2) 0 ref-q2 BH)
                  (gpu-prog-write-f32! prog b-acc 0 zero BH)
                  (let ((tk1 (gpu-prog-submit-tape! prog conc-u8 conc-nd 0)))
                    (gpu-prog-wait-ticket! prog tk1)
                    (gpu-prog-release-tickets! prog))
                  (gpu-prog-read-f32! prog b-acc 0 got-acc BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 0) 0 got-q0 BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 2) 0 got-q2 BH)
                  (check (f32-bit-equal? ref-acc got-acc) => #t)
                  (check (f32-bit-equal? ref-q0 got-q0) => #t)
                  (check (f32-bit-equal? ref-q2 got-q2) => #t))
                ;; Warm Interleaved A/B Benchmark (4 warmup + 10 interleaved pairs)
                (do ((w 0 (fx+ w 1))) ((fx>= w 4))
                  (%run-live-tape-timed! prog raw-u8 raw-nd)
                  (%run-live-tape-timed! prog conc-u8 conc-nd))
                (let ((ser-sum 0.0) (con-sum 0.0) (pairs 10))
                  (do ((p 0 (fx+ p 1))) ((fx>= p pairs))
                    (if (fx= (fxand p 1) 0)
                      (begin
                        (set! ser-sum (+ ser-sum (%run-live-tape-timed! prog raw-u8 raw-nd)))
                        (set! con-sum (+ con-sum (%run-live-tape-timed! prog conc-u8 conc-nd))))
                      (begin
                        (set! con-sum (+ con-sum (%run-live-tape-timed! prog conc-u8 conc-nd)))
                        (set! ser-sum (+ ser-sum (%run-live-tape-timed! prog raw-u8 raw-nd))))))
                  (let* ((ser-us (/ ser-sum (exact->inexact pairs)))
                         (con-us (/ con-sum (exact->inexact pairs)))
                         (spd    (/ ser-us (max 1.0 con-us))))
                    (displayln "G2_LIVE_METAL3_40L_SPLITGU_TWOTIER_MOE_AB: serial_us=" ser-us
                               " conc_us=" con-us " speedup=" spd "x"
                               " bars_emit=" nbars " bars_saved=" nsav)
                    (check (> spd 1.35) => #t)))))
            (gpu-prog-free-buf! prog b-in) (gpu-prog-free-buf! prog b-w)
            (do ((g 0 (fx+ g 1))) ((fx>= g 4)) (gpu-prog-free-buf! prog (vector-ref gu-b g)))
            (do ((g 0 (fx+ g 1))) ((fx>= g 2)) (gpu-prog-free-buf! prog (vector-ref dn-b g)))
            (gpu-prog-free-buf! prog b-acc) (gpu-prog-free-buf! prog b-nrm)
            (do ((q 0 (fx+ q 1))) ((fx>= q 3)) (gpu-prog-free-buf! prog (vector-ref t-out q)))))
        (gpu-prog-close! prog)))

    (test-case "G3: Lumi Concurrent-DAG Q2/Q3 Online Requantization (Duplicate-Slot Guard + Live Metal 3 Byte-Exact 0-ULP A/B)"
      ;; 3a. Structural & fail-closed duplicate-slot guard
      (let ((tape (make-u8vector (fx* 16 +dev-disp-bytes+) 0)))
        ;; Duplicate destination slot `1` -> MUST fail closed to serial!
        (let-values (((n-ops conc? bsav)
                      (lumi-nocache-slab-pack-concurrent-requant-batch!
                        tape #t 10 11 1024 1024 1 2 3 18432 18432 18432 4 5 6 10240 10240 10240
                        '((0 . 1) (5 . 2) (9 . 1)) #t)))
          (check n-ops => 9)
          (check conc? => #f)
          (check bsav => 0)
          (check (dag-tape-concurrent? tape n-ops) => #f))
        ;; Distinct 4-expert Split-GU -> `12` barrier-free concurrent kernels (`11` barriers saved)
        (let-values (((n-ops conc? bsav)
                      (lumi-nocache-slab-pack-concurrent-requant-batch!
                        tape #t 10 11 1024 1024 1 2 3 18432 18432 18432 4 5 6 10240 10240 10240
                        '((0 . 0) (3 . 1) (7 . 2) (11 . 3)) #t)))
          (check n-ops => 12)
          (check conc? => #t)
          (check bsav => 11)
          (check (%count-barriers tape n-ops) => 0)
          (check (dag-tape-concurrent? tape n-ops) => #t))
        ;; Distinct 4-expert Fused-GU -> `8` barrier-free concurrent kernels (`7` barriers saved)
        (let-values (((n-ops conc? bsav)
                      (lumi-nocache-slab-pack-concurrent-requant-batch!
                        tape #f 10 11 2048 1024 1 -1 3 36864 0 18432 4 -1 6 20480 0 10240
                        '((0 . 0) (1 . 1) (2 . 2) (3 . 3)) #t)))
          (check n-ops => 8)
          (check conc? => #t)
          (check bsav => 7)
          (check (%count-barriers tape n-ops) => 0)
          (check (dag-tape-concurrent? tape n-ops) => #t)))

      ;; 3b. Live Apple Silicon Metal 3 Real `mg_requant_q4_0_to_q2_0` & `mg_requant_q4_0_to_q3_nu32`
      ;; 4-expert Split-GU batch (`12` real Lloyd-Max GPU kernels): Byte-Exact 0-ULP + Warm Interleaved A/B!
      (let* ((prog (gpu-prog-create #f 64))
             (msl  (compose-graph-batch-msl-library))
             (rc   (gpu-prog-load-library! prog 1 msl)))
        (check rc => 0)
        (let ((p-q2 (gpu-prog-resolve-pso! prog 1 "mg_requant_q4_0_to_q2_0" -1 0 0 0 0))
              (p-q3 (gpu-prog-resolve-pso! prog 1 "mg_requant_q4_0_to_q3_nu32" -1 0 0 0 0)))
          (check (and (fx>= p-q2 0) (fx>= p-q3 0)) => #t)
          ;; Each expert tensor has `nblks = 4096` Q4_0 blocks (`73728 B` src, `40960 B` Q2 / `57344 B` Q3 dst).
          ;; 4 experts × 3 tensors = `12` disjoint Lloyd-Max kernels per CB.
          (let* ((cn 4) (nblks 4096) (src-st (fx* nblks 18))
                 (ch '((0 . 0) (1 . 1) (2 . 2) (3 . 3)))
                 (tgu (gpu-prog-alloc-raw-buf! prog (fx* cn src-st) 0))
                 (tup (gpu-prog-alloc-raw-buf! prog (fx* cn src-st) 0))
                 (tdn (gpu-prog-alloc-raw-buf! prog (fx* cn src-st) 0)))
            (do ((j 0 (fx+ j 1))) ((fx>= j cn))
              (gpu-prog-write-u8! prog tgu (fx* j src-st) (%make-synthetic-q4-0-u8 nblks (fx+ 11 (fx* j 3))) src-st)
              (gpu-prog-write-u8! prog tup (fx* j src-st) (%make-synthetic-q4-0-u8 nblks (fx+ 29 (fx* j 5))) src-st)
              (gpu-prog-write-u8! prog tdn (fx* j src-st) (%make-synthetic-q4-0-u8 nblks (fx+ 47 (fx* j 7))) src-st))
            (for-each
              (lambda (spec)
                (let* ((tag    (car spec))
                       (pso    (cadr spec))
                       (bpb    (caddr spec))
                       (dst-st (fx* nblks bpb))
                       (tot-db (fx* cn dst-st))
                       (dg     (gpu-prog-alloc-raw-buf! prog tot-db 0))
                       (du     (gpu-prog-alloc-raw-buf! prog tot-db 0))
                       (dd     (gpu-prog-alloc-raw-buf! prog tot-db 0))
                       (ser-t  (make-u8vector (fx* 12 +dev-disp-bytes+) 0))
                       (con-t  (make-u8vector (fx* 12 +dev-disp-bytes+) 0))
                       (zbuf   (make-u8vector tot-db 0)))
                  (let-values (((n-ser c-ser _bs)
                                (lumi-nocache-slab-pack-concurrent-requant-batch!
                                  ser-t #t pso pso nblks nblks tgu tup tdn src-st src-st src-st
                                  dg du dd dst-st dst-st dst-st ch #f))
                               ((n-con c-con bsav)
                                (lumi-nocache-slab-pack-concurrent-requant-batch!
                                  con-t #t pso pso nblks nblks tgu tup tdn src-st src-st src-st
                                  dg du dd dst-st dst-st dst-st ch #t)))
                    (check (and (fx= n-ser 12) (not c-ser) (fx= n-con 12) c-con (fx= bsav 11)) => #t)
                    ;; Byte-Exact 0-ULP Verification across all 3 destination slabs (all 4 experts!)
                    (gpu-prog-write-u8! prog dg 0 zbuf tot-db)
                    (gpu-prog-write-u8! prog du 0 zbuf tot-db)
                    (gpu-prog-write-u8! prog dd 0 zbuf tot-db)
                    (%run-live-tape-timed! prog ser-t n-ser)
                    (let ((rg (make-u8vector tot-db 0)) (ru (make-u8vector tot-db 0)) (rd (make-u8vector tot-db 0))
                          (cg (make-u8vector tot-db 0)) (cu (make-u8vector tot-db 0)) (cd (make-u8vector tot-db 0)))
                      (gpu-prog-read-u8! prog dg 0 rg tot-db)
                      (gpu-prog-read-u8! prog du 0 ru tot-db)
                      (gpu-prog-read-u8! prog dd 0 rd tot-db)
                      (gpu-prog-write-u8! prog dg 0 zbuf tot-db)
                      (gpu-prog-write-u8! prog du 0 zbuf tot-db)
                      (gpu-prog-write-u8! prog dd 0 zbuf tot-db)
                      (%run-live-tape-timed! prog con-t n-con)
                      (gpu-prog-read-u8! prog dg 0 cg tot-db)
                      (gpu-prog-read-u8! prog du 0 cu tot-db)
                      (gpu-prog-read-u8! prog dd 0 cd tot-db)
                      (check (%u8-bit-equal? rg cg) => #t)
                      (check (%u8-bit-equal? ru cu) => #t)
                      (check (%u8-bit-equal? rd cd) => #t))
                    ;; Warm Interleaved A/B Benchmark (5 warmup + 12 interleaved pairs)
                    (do ((w 0 (fx+ w 1))) ((fx>= w 5))
                      (%run-live-tape-timed! prog ser-t n-ser)
                      (%run-live-tape-timed! prog con-t n-con))
                    (let ((ser-sum 0.0) (con-sum 0.0) (pairs 12))
                      (do ((p 0 (fx+ p 1))) ((fx>= p pairs))
                        (if (fx= (fxand p 1) 0)
                          (begin
                            (set! ser-sum (+ ser-sum (%run-live-tape-timed! prog ser-t n-ser)))
                            (set! con-sum (+ con-sum (%run-live-tape-timed! prog con-t n-con))))
                          (begin
                            (set! con-sum (+ con-sum (%run-live-tape-timed! prog con-t n-con)))
                            (set! ser-sum (+ ser-sum (%run-live-tape-timed! prog ser-t n-ser))))))
                      (let* ((ser-us (/ ser-sum (exact->inexact pairs)))
                             (con-us (/ con-sum (exact->inexact pairs)))
                             (spd    (/ ser-us (max 1.0 con-us))))
                        (displayln "G3_LIVE_METAL3_LUMI_REQUANT_" tag "_AB: serial_us=" ser-us
                                   " conc_us=" con-us " speedup=" spd "x bars_saved=" bsav)
                        (check (> spd 1.05) => #t))))
                  (gpu-prog-free-buf! prog dg)
                  (gpu-prog-free-buf! prog du)
                  (gpu-prog-free-buf! prog dd)))
              (list (list "Q2_0_OPT" p-q2 10)
                    (list "Q3_NU32"  p-q3 14)))
            (gpu-prog-free-buf! prog tgu)
            (gpu-prog-free-buf! prog tup)
            (gpu-prog-free-buf! prog tdn)))
        (gpu-prog-close! prog)))

    (test-case "G4: Vyzo 26.02 Split Export & Contract Parity (device-program, lumi-nocache-slab, split-moe-ops, slab-driver)"
      (check (procedure? gpu-program?) => #t)
      (check (procedure? lumi-nocache-slab?) => #t)
      (check (procedure? lumi-nocache-slab-create!) => #t)
      (check (procedure? lumi-nocache-slab-close!) => #t)
      (check (pair? (lumi-nocache-slab-stats #f)) => #t)
      (check (procedure? pre-wired-split-resolve-layer-psos) => #t)
      (check (procedure? pre-wired-split-pack-grouped-dispatches!) => #t)
      (check (procedure? pre-wired-expert-slab-driver-create) => #t)
      (check (procedure? pre-wired-expert-slab-driver-finalize!) => #t)
      (check (procedure? pre-wired-expert-slab-driver-close!) => #t)
      (check (null? (pre-wired-expert-slab-driver-stats #f)) => #t))))
