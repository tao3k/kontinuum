;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Pure PBT Suite for:
;;;   1. Universal Profitability-Gated Fused-GU Over-RAM 1-CB `Concurrent-DAG`
;;;      (`expert-slab-hot-reload-ind.ss` / `expert-slab-hot-reload.ss`):
;;;      Mode-A/Mode-B (`cap < E`, `surge-1cb? = #f`) concurrent compilation,
;;;      `10%` profitability fallback on serial chains, and `ind-dag-*` stats
;;;   2. Two-Tier Concurrent Multi-Group MoE (`pre-wired-two-tier-pack-concurrent-grouped-moe!`)
;;;      & In-RAM Indirect 1-CB Tail-Barrier / Profitability Invariants
;;;   3. Live Apple Silicon Metal 3 Execution (`0-ULP` Parity + Warm Interleaved A/B
;;;      Benchmark for Multi-Group Concurrent MoE + Unified Single-Encoder Tail AND
;;;      30-Layer Fused-GU Over-RAM Parallel-MoE `Concurrent-DAG` vs Serial)
;;;   4. Vyzo `26.02` Modular Split Parity (`expert-slab-hot-reload`,
;;;      `pre-wired-transient-staging`, `execution-engine`)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? pack-gpu-dispatch-256b! pack-gpu-barrier-256b!
                 tape-record-set-concurrent! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-tape-concurrent? dag-concurrent-profitable?
                 dag-compile-segmented-concurrent-tape!)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 create-pre-wired-pool-state pre-wired-pool-state?)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload
                 make-expert-slab-ind-table
                 expert-slab-ind-assemble-superblock!
                 expert-slab-ind-stats
                 create-expert-slab-hot-reload-state
                 expert-slab-hot-reload-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 make-pre-wired-transient-staging
                 pre-wired-transient-plan-layer-wave!
                 pre-wired-transient-stage-chunk!
                 pre-wired-transient-snapshot-affinity)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver-core
                 pre-wired-two-tier-pack-concurrent-grouped-moe!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine
                 engine-instance? engine-gpu-cmd-count
                 engine-gpu-active-ms-total engine-mmap-extent-kb
                 mincore-last-chunks-probed mincore-last-chunks-total))

(export fused-overram-dag-and-twotier-concurrent-moe-pbt-test)

(def (%f32-bits (x : :flonum)) => :fixnum
  (cond
    ((fl= x 0.0) 0)
    ((fl= x 1.0) #x3F800000)
    (else        #x358637BD)))

(def (%mk-op kind bufs ws us fs (s0 0))
  (let ((v (make-u32vector +gpu-op-meta-u32s+ #xFFFFFFFF)))
    (u32vector-set! v 0 kind)
    (let lp ((xs bufs) (i 1)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs ws)   (i 9)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (do ((i 17 (fx+ i 1))) ((fx>= i 25)) (u32vector-set! v i 0))
    (let lp ((xs us)   (i 25)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs fs)   (i 33)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (u32vector-set! v 37 s0)
    v))

;; Build a synthetic `n-layers` Parallel-MoE graph (Gemma-4-style `Q||K||V` + `Dense||MoE`)
;; and mock `graph-tape-encoder` + `expert-slab-ind-table` (`cap < E`, Over-RAM Mode-A/B).
(def (%build-synthetic-fused-overram-env (n-layers : :fixnum) (cap : :fixnum) (E : :fixnum) (serial-only? : :boolean))
  (def H 2048) (def ff-d 4096) (def ff-e 704) (def K 8) (def eps (%f32-bits 1e-6))
  (def b-x 0) (def b-h 1) (def b-q 2) (def b-k 3) (def b-v 4) (def b-o 5)
  (def b-hm 6) (def b-ff 7) (def b-yd 8) (def b-ydn 9)
  (def b-ids 10) (def b-tw 11) (def b-ma 12) (def b-ym 13) (def b-ymn 14)
  (def ops-l '())
  (def lvec (make-vector n-layers #f))
  (def ends (make-s32vector n-layers -1))
  (def op-i 0)
  (def (emit! v) (set! ops-l (cons v ops-l)) (let ((idx op-i)) (set! op-i (fx+ op-i 1)) idx))
  (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
    (if serial-only?
      (begin
        (emit! (%mk-op 1 (list b-x b-h) (list 1) (list H) (list eps)))
        (let ((gu-op (emit! (%mk-op 9 (list b-h b-ids b-ma) (list 2) (list H ff-e K 0) '())))
              (dn-op (emit! (%mk-op 10 (list b-ma b-ids b-tw b-ym) (list 3) (list H ff-e K) '())))
              (mg-op (emit! (%mk-op 21 (list b-x b-ym) '() (list H) (list (%f32-bits 1.0))))))
          (s32vector-set! ends l (fx+ mg-op 1))
          (vector-set! lvec l (vector l gu-op mg-op b-h b-ids b-tw b-ma b-ym H ff-e E K 0))))
      (begin
        ;; Attention Q || K || V (3-way parallel) + Dense FFN || MoE (2-way parallel)
        (emit! (%mk-op 1 (list b-x b-h) (list 1) (list H) (list eps)))
        (emit! (%mk-op 4 (list b-h b-q) (list 2) (list H H 0) '()))
        (emit! (%mk-op 4 (list b-h b-k) (list 3) (list 512 H 0) '()))
        (emit! (%mk-op 4 (list b-h b-v) (list 4) (list 512 H 0) '()))
        (emit! (%mk-op 2 (list b-q b-x) (list 5) (list H) (list eps)))
        (emit! (%mk-op 1 (list b-x b-hm) (list 6) (list H) (list eps)))
        (emit! (%mk-op 1 (list b-x b-h)  (list 7) (list H) (list eps)))
        (emit! (%mk-op 5 (list b-h b-ff) (list 8 9) (list ff-d H 0) '()))
        (emit! (%mk-op 4 (list b-ff b-yd) (list 10) (list H ff-d 0) '()))
        (emit! (%mk-op 1 (list b-yd b-ydn) (list 11) (list H) (list eps)))
        (let ((gu-op (emit! (%mk-op 9 (list b-hm b-ids b-ma) (list 12) (list H ff-e K 0) '())))
              (dn-op (emit! (%mk-op 10 (list b-ma b-ids b-tw b-ym) (list 13) (list H ff-e K) '())))
              (rn-op (emit! (%mk-op 1 (list b-ym b-ymn) (list 14) (list H) (list eps))))
              (mg-op (emit! (%mk-op 3 (list b-ydn b-ymn b-x) (list 15 16) (list H) (list eps)))))
          (s32vector-set! ends l (fx+ mg-op 1))
          (vector-set! lvec l (vector l gu-op rn-op b-hm b-ids b-tw b-ma b-ym H ff-e E K 0))))))
  (def ops-v (list->vector (reverse ops-l)))
  (def nops  (vector-length ops-v))
  (def enc
    (new-graph-tape-encoder
      nops
      (lambda (idx out)
        (let ((src (vector-ref ops-v idx)))
          (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
            (u32vector-set! out k (u32vector-ref src k)))))
      (lambda (_slot _name _c0 _c1 _c2 _c3 _c4) 7)
      (lambda (_u _nd _save) 0)
      (lambda (ws4)
        (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0)
        (u32vector-set! ws4 2 0) (u32vector-set! ws4 3 0))
      DispatchPolicy.
      (lambda () (vector 20 21 22 23 24 25 26 '() 28))))
  (def tbl
    (make-expert-slab-ind-table
      n-layers E K cap H b-x 30 ends
      (make-s32vector n-layers 11) (make-s32vector n-layers 12)
      (make-s32vector n-layers 40) (make-s32vector n-layers 41) (make-s32vector n-layers 42)
      (make-vector n-layers (make-s32vector E -1)) 43
      (make-u32vector 1 0) (make-u32vector 1 0) (make-u32vector K 0)
      (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
      (make-hash-table) #f -1
      0 0 0 0 2 8 0 -1 #f #f
      #f 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0) 0 0 0
      0 0 0))
  (values tbl enc lvec nops))

(def (%count-barriers (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd) c
      (lp (fx+ i 1) (if (fx= (u8-ref-u32-le tape (fx* i +dev-disp-bytes+)) 6) (fx+ c 1) c)))))

(def (%record-is-concurrent-compute? (tape : :u8vector) (idx : :fixnum)) => :boolean
  (let* ((base (fx* idx +dev-disp-bytes+))
         (k0   (u8-ref-u32-le tape base))
         (fl   (u8vector-ref tape (fx+ base 42))))
    (and (or (fx= k0 0) (fx= k0 1) (fx= k0 2))
         (not (fx= (fxand fl 1) 0)))))

(def (%run-live-tape-timed! prog (tape : :u8vector) (nd : :fixnum) (iters : :fixnum)) => :flonum
  (let ((t0 (host-clock-now-s)))
    (do ((i 0 (fx+ i 1))) ((fx>= i iters))
      (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
        (gpu-prog-wait-ticket! prog tk)
        (gpu-prog-release-tickets! prog)))
    (/ (* (- (host-clock-now-s) t0) 1000000.0) (exact->inexact iters))))

(def fused-overram-dag-and-twotier-concurrent-moe-pbt-test
  (test-suite "Universal Fused-GU Over-RAM Concurrent-DAG, Two-Tier Concurrent MoE & Vyzo Splits"

    (test-case "G1: Fused-GU Over-RAM Mode-A/Mode-B (cap < E, surge-1cb? = #f) compiles Concurrent-DAG & gates <10% serial chains"
      (let-values (((tbl enc lvec nops) (%build-synthetic-fused-overram-env 6 4 16 #f)))
        (let-values (((du8 dnd _p0 _p1 ok-tpl? conc?)
                      (expert-slab-ind-assemble-superblock!
                        tbl enc lvec 0 5 1 0 nops 0 #f 0 65536 65536 #f
                        (lambda (v) (vector-ref v 0)) (lambda (v) (vector-ref v 1))
                        (lambda (v) (vector-ref v 2)) (lambda (v) (vector-ref v 3))
                        (lambda (v) (vector-ref v 4)) (lambda (v) (vector-ref v 5))
                        (lambda (v) (vector-ref v 6)) (lambda (v) (vector-ref v 7))
                        (lambda (v) (vector-ref v 8)) (lambda (v) (vector-ref v 9))
                        (lambda (v) (vector-ref v 10)) (lambda (v) (vector-ref v 11))
                        (lambda (v) (vector-ref v 12))
                        0 #f)))
          (check ok-tpl? => #t)
          (check conc? => #t)
          (check (dag-tape-concurrent? du8 dnd) => #t)
          (let ((st (expert-slab-ind-stats tbl)))
            (check (cdr (assq 'ind-dag-tapes st)) => 1)
            (check (fx> (cdr (assq 'ind-dag-bars-saved st)) 0) => #t)
            (displayln "G1_FUSED_OVERRAM_DAG: nd=" dnd
                       " bars_emit=" (cdr (assq 'ind-dag-bars-emit st))
                       " bars_saved=" (cdr (assq 'ind-dag-bars-saved st))))))
      ;; Degenerate strictly sequential chain (< 10% barrier savings) must cleanly stay serial!
      (let-values (((tbl-s enc-s lvec-s nops-s) (%build-synthetic-fused-overram-env 2 4 16 #t)))
        (let-values (((su8 snd _p0 _p1 _ok conc-s?)
                      (expert-slab-ind-assemble-superblock!
                        tbl-s enc-s lvec-s 0 1 1 0 nops-s 0 #f 0 65536 65536 #f
                        (lambda (v) (vector-ref v 0)) (lambda (v) (vector-ref v 1))
                        (lambda (v) (vector-ref v 2)) (lambda (v) (vector-ref v 3))
                        (lambda (v) (vector-ref v 4)) (lambda (v) (vector-ref v 5))
                        (lambda (v) (vector-ref v 6)) (lambda (v) (vector-ref v 7))
                        (lambda (v) (vector-ref v 8)) (lambda (v) (vector-ref v 9))
                        (lambda (v) (vector-ref v 10)) (lambda (v) (vector-ref v 11))
                        (lambda (v) (vector-ref v 12))
                        0 #f)))
          (check conc-s? => #f)
          (check (dag-tape-concurrent? su8 snd) => #f)
          (check (cdr (assq 'ind-dag-tapes (expert-slab-ind-stats tbl-s))) => 0))))

    (test-case "G2: Two-Tier Concurrent Multi-Group MoE emits exact GU_all || -> BAR -> DN_all || -> BAR -> redk across act-ng={2,4,8}"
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
             (sgu  (make-s32vector 8 100))
             (sdn  (make-s32vector 8 200))
             (e2s  (make-s32vector 64 0)))
        (for-each
          (lambda (ng)
            (let* ((groups  (let lp ((g 0) (acc '()))
                              (if (fx>= g ng) (reverse acc)
                                (lp (fx+ g 1) (cons (list (fx* g 8) (fx+ (fx* g 8) 1)) acc)))))
                   (nt-list (let lp ((g 0) (acc '())) (if (fx>= g ng) acc (lp (fx+ g 1) (cons 4 acc)))))
                   (tape    (make-u8vector (fx* (fx+ (fx* 2 ng) 6) +dev-disp-bytes+) 0))
                   (mnd-t   (pre-wired-two-tier-pack-concurrent-grouped-moe!
                              tape pool stg 0 sgu sdn e2s groups nt-list ng
                              10 11 12 64 64 8 8 2048 704 8 0 64
                              (bitwise-ior +dev-buf-device+ 1) (bitwise-ior +dev-buf-device+ 2)
                              (bitwise-ior +dev-buf-device+ 3) (bitwise-ior +dev-buf-device+ 4)
                              (bitwise-ior +dev-buf-device+ 5) (bitwise-ior +dev-buf-device+ 6) #t))
                   (mnd-f   (pre-wired-two-tier-pack-concurrent-grouped-moe!
                              (make-u8vector (fx* (fx+ (fx* 2 ng) 6) +dev-disp-bytes+) 0)
                              pool stg 0 sgu sdn e2s groups nt-list ng
                              10 11 12 64 64 8 8 2048 704 8 0 64
                              (bitwise-ior +dev-buf-device+ 1) (bitwise-ior +dev-buf-device+ 2)
                              (bitwise-ior +dev-buf-device+ 3) (bitwise-ior +dev-buf-device+ 4)
                              (bitwise-ior +dev-buf-device+ 5) (bitwise-ior +dev-buf-device+ 6) #f)))
              (check mnd-t => (fx+ (fx* 2 ng) 3))
              (check mnd-f => (fx+ (fx* 2 ng) 1))
              (check (%count-barriers tape mnd-t) => 2)
              (check (u8-ref-u32-le tape (fx* ng +dev-disp-bytes+)) => 6)
              (check (u8-ref-u32-le tape (fx* (fx+ (fx* 2 ng) 1) +dev-disp-bytes+)) => 6)
              (do ((k 0 (fx+ k 1))) ((fx>= k ng))
                (check (%record-is-concurrent-compute? tape k) => #t)
                (check (%record-is-concurrent-compute? tape (fx+ ng 1 k)) => #t))
              (check (%record-is-concurrent-compute? tape (fx+ (fx* 2 ng) 2)) => #t)))
          '(2 4 8))))

    (test-case "G3: Live Apple Silicon Metal 3 0-ULP Parity & Warm Interleaved A/B Benchmark (Two-Tier Multi-Group + 30L Fused-GU DAG)"
      (let* ((prog (gpu-prog-create #f 64))
             (msl  (compose-graph-batch-msl-library))
             (rc   (gpu-prog-load-library! prog 1 msl)))
        (check rc => 0)
        (let ((p-rms (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
              (p-add (gpu-prog-resolve-pso! prog 1 "mg_residual_add_rmsnorm_b" -1 0 0 0 0)))
          (check (fx>= p-rms 0) => #t)
          (check (fx>= p-add 0) => #t)
          (let* ((H 2048) (B 8) (BH (fx* B H)) (bytes (fx* BH 4)) (eps-b (%f32-bits 1e-6))
                 (one-b (%f32-bits 1.0))
                 (b-in  (gpu-prog-alloc-raw-buf! prog bytes 0))
                 (b-w   (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                 (g-a   (vector (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)))
                 (g-b   (vector (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)
                                (gpu-prog-alloc-raw-buf! prog bytes 0)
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
                 (zero  (make-f32vector BH 0.0))
                 (nL    30))
            (do ((i 0 (fx+ i 1))) ((fx>= i BH))
              (f32vector-set! xin i (* 0.001 (exact->inexact (+ 1 (fxmodulo i 97))))))
            (do ((i 0 (fx+ i 1))) ((fx>= i H))
              (f32vector-set! wvec i (+ 0.5 (* 0.0005 (exact->inexact (fxmodulo i 53))))))
            (gpu-prog-write-f32! prog b-in 0 xin BH)
            (gpu-prog-write-f32! prog b-w  0 wvec H)
            ;; Build 30-layer Two-Tier Multi-Group MoE (`4` GU || `4` DN || `1` reduce+norm + `3`-way Q||K||V tail)
            ;; Raw serial tape: 30 * (4 + 4 + 1 + 3) = 360 compute dispatches!
            (let* ((raw-nd (fx* nL 12))
                   (raw-u8 (make-u8vector (fx* raw-nd +dev-disp-bytes+) 0))
                   (dnodes (make-vector raw-nd #f))
                   (ci 0))
              (do ((l 0 (fx+ l 1))) ((fx>= l nL))
                ;; Stage 1: 4 independent group GU dispatches
                (do ((g 0 (fx+ g 1))) ((fx>= g 4))
                  (let ((ha (bitwise-ior +dev-buf-device+ (vector-ref g-a g))))
                    (pack-gpu-dispatch-256b! raw-u8 ci +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,h-in) (1 ,h-w) (2 ,ha)) `((3 ,H) (4 ,eps-b) (5 1)))
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access h-in 'all))
                                     (list (make-dag-access ha 'all)) #f))
                    (set! ci (fx+ ci 1))))
                ;; Stage 2: 4 independent group DN dispatches
                (do ((g 0 (fx+ g 1))) ((fx>= g 4))
                  (let ((ha (bitwise-ior +dev-buf-device+ (vector-ref g-a g)))
                        (hb (bitwise-ior +dev-buf-device+ (vector-ref g-b g))))
                    (pack-gpu-dispatch-256b! raw-u8 ci +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,ha) (1 ,h-w) (2 ,hb)) `((3 ,H) (4 ,eps-b) (5 1)))
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access ha 'all))
                                     (list (make-dag-access hb 'all)) #f))
                    (set! ci (fx+ ci 1))))
                ;; Stage 3: fused residual-add + rmsnorm join (reads g-b[0..3], writes b-acc & b-nrm)
                (let ((hb0 (bitwise-ior +dev-buf-device+ (vector-ref g-b 0))))
                  (pack-gpu-dispatch-256b! raw-u8 ci +dev-disp-tg+ p-add B 1 1 256 1 1
                    `((0 ,h-acc) (1 ,hb0) (2 ,h-w) (3 ,h-nrm)) `((4 ,H) (5 ,one-b) (6 ,eps-b) (7 1)))
                  (vector-set! dnodes ci
                    (make-dag-node (list (make-dag-access h-acc 'all)
                                         (make-dag-access (bitwise-ior +dev-buf-device+ (vector-ref g-b 0)) 'all)
                                         (make-dag-access (bitwise-ior +dev-buf-device+ (vector-ref g-b 1)) 'all)
                                         (make-dag-access (bitwise-ior +dev-buf-device+ (vector-ref g-b 2)) 'all)
                                         (make-dag-access (bitwise-ior +dev-buf-device+ (vector-ref g-b 3)) 'all))
                                   (list (make-dag-access h-acc 'all) (make-dag-access h-nrm 'all)) #t))
                  (set! ci (fx+ ci 1)))
                ;; Stage 4: 3-way parallel Q || K || V next-layer tail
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
                (check (dag-concurrent-profitable? raw-nd nbars 10) => #t)
                (check (dag-tape-concurrent? conc-u8 conc-nd) => #t)
                ;; 0-ULP Bit-Exact Verification
                (gpu-prog-write-f32! prog b-acc 0 zero BH)
                (let ((tk0 (gpu-prog-submit-tape! prog raw-u8 raw-nd 0)))
                  (gpu-prog-wait-ticket! prog tk0)
                  (gpu-prog-release-tickets! prog))
                (let ((ref-acc (make-f32vector BH 0.0))
                      (ref-q0  (make-f32vector BH 0.0))
                      (ref-q1  (make-f32vector BH 0.0))
                      (ref-q2  (make-f32vector BH 0.0))
                      (got-acc (make-f32vector BH 0.0))
                      (got-q0  (make-f32vector BH 0.0))
                      (got-q1  (make-f32vector BH 0.0))
                      (got-q2  (make-f32vector BH 0.0)))
                  (gpu-prog-read-f32! prog b-acc 0 ref-acc BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 0) 0 ref-q0 BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 1) 0 ref-q1 BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 2) 0 ref-q2 BH)
                  (gpu-prog-write-f32! prog b-acc 0 zero BH)
                  (let ((tk1 (gpu-prog-submit-tape! prog conc-u8 conc-nd 0)))
                    (gpu-prog-wait-ticket! prog tk1)
                    (gpu-prog-release-tickets! prog))
                  (gpu-prog-read-f32! prog b-acc 0 got-acc BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 0) 0 got-q0 BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 1) 0 got-q1 BH)
                  (gpu-prog-read-f32! prog (vector-ref t-out 2) 0 got-q2 BH)
                  (check (f32-bit-equal? ref-acc got-acc) => #t)
                  (check (f32-bit-equal? ref-q0 got-q0) => #t)
                  (check (f32-bit-equal? ref-q1 got-q1) => #t)
                  (check (f32-bit-equal? ref-q2 got-q2) => #t))
                ;; Warm Interleaved A/B Benchmark (5 warmup + 10 interleaved pairs)
                (do ((w 0 (fx+ w 1))) ((fx>= w 5))
                  (%run-live-tape-timed! prog raw-u8 raw-nd 1)
                  (%run-live-tape-timed! prog conc-u8 conc-nd 1))
                (let ((ser-sum 0.0) (con-sum 0.0) (pairs 10))
                  (do ((p 0 (fx+ p 1))) ((fx>= p pairs))
                    (if (fx= (fxand p 1) 0)
                      (begin
                        (set! ser-sum (+ ser-sum (%run-live-tape-timed! prog raw-u8 raw-nd 1)))
                        (set! con-sum (+ con-sum (%run-live-tape-timed! prog conc-u8 conc-nd 1))))
                      (begin
                        (set! con-sum (+ con-sum (%run-live-tape-timed! prog conc-u8 conc-nd 1)))
                        (set! ser-sum (+ ser-sum (%run-live-tape-timed! prog raw-u8 raw-nd 1))))))
                  (let* ((ser-us (/ ser-sum (exact->inexact pairs)))
                         (con-us (/ con-sum (exact->inexact pairs)))
                         (spd    (/ ser-us (max 1.0 con-us))))
                    (displayln "G3_LIVE_METAL3_30L_TWOTIER_MOE_AB: serial_us=" ser-us
                               " conc_us=" con-us " speedup=" spd "x"
                               " bars_emit=" nbars " bars_saved=" nsav)
                    (check (> spd 1.05) => #t)))))
            (gpu-prog-free-buf! prog b-in)
            (gpu-prog-free-buf! prog b-w)
            (do ((g 0 (fx+ g 1))) ((fx>= g 4))
              (gpu-prog-free-buf! prog (vector-ref g-a g))
              (gpu-prog-free-buf! prog (vector-ref g-b g)))
            (gpu-prog-free-buf! prog b-acc)
            (gpu-prog-free-buf! prog b-nrm)
            (do ((q 0 (fx+ q 1))) ((fx>= q 3))
              (gpu-prog-free-buf! prog (vector-ref t-out q)))))
        (gpu-prog-close! prog)))

    (test-case "G4: Vyzo 26.02 Split Export & Contract Parity (expert-slab-hot-reload, pre-wired-transient-staging, execution-engine)"
      (let ((hr (create-expert-slab-hot-reload-state 4)))
        (check (pair? (expert-slab-hot-reload-stats hr)) => #t))
      (check (procedure? pre-wired-transient-plan-layer-wave!) => #t)
      (check (procedure? pre-wired-transient-stage-chunk!) => #t)
      (check (procedure? pre-wired-transient-snapshot-affinity) => #t)
      (check (engine-instance? #f) => #f)
      (check (engine-gpu-cmd-count #f) => 0)
      (check (engine-gpu-active-ms-total #f) => 0.0)
      (check (engine-mmap-extent-kb #f) => 0)
      (check (fixnum? (mincore-last-chunks-probed)) => #t)
      (check (fixnum? (mincore-last-chunks-total)) => #t))))
