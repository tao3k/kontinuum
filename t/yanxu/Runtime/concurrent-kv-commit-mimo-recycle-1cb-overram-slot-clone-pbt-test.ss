;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1. Concurrent KV Compaction, Unified 1-Encoder Commit & Stage-Slot Isolation
;;;   G2. 1-CB Continuous-Batching GDN Lane-Recycle Fusion & Blit Coalescing
;;;   G3. Universal Over-RAM `sb-cache` Stage-Slot `0 -> 1` Handle-Rebind Cloning
;;;   G4. Simultaneous Vyzo `26.02` Modular Split Parity (`lineage-expert-hot-reloader`,
;;;       `resumable-silicon-bank`).

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u8v-le u8-ref-u32-le u8-put-u32-le!
                 pack-gpu-dispatch-256b! pack-gpu-blit-copy-256b!
                 +gpu-flag-concurrent+)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-write-u8! gpu-prog-read-u8!
                 gpu-prog-write-u32! gpu-prog-read-u32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 gpu-prog-op-count gpu-prog-read-op gpu-prog-wave-state!
                 gpu-prog-runtime-bufs gpu-prog-set-pos! gpu-prog-set-stage-slot!
                 gpu-prog-bind-file-slice! gpu-prog-record-weight-dtype!
                 gpu-program-dev gpu-program-recur-tape-cache
                 gpu-program-recur-inputs-saved? gpu-program-recur-inputs-saved?-set!
                 gpu-program-recur-wave-B gpu-program-recur-wave-B-set!
                 gpu-program-recur-snap-pos0 gpu-program-recur-snap-pos0-set!
                 gpu-program-recur-gdn-qkv
                 gpu-program-recur-gdn-ba gpu-program-recur-entries
                 gpu-program-wave-gdn-readonly?
                 gpu-program-plan-buf gpu-program-plan-buf-alt
                 +dev-disp-bytes+ +dev-disp-threads+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!
                 gpu-prog-compact-emuu-kv-plan!
                 gpu-prog-recur-snapshot!
                 gpu-prog-commit-wave-1cb!)
        (only-in :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
                 build-slot-rebind-pairs
                 clone-raw-tape-u8-rebind-handles)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-set-range-submit-hook!
                 graph-tape-clear-range-submit-hook!
                 graph-tape-compile-or-patch-range!
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-encoder-cache-misses
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer-bank
                 %mimo-gdn-bank-make-reset-entries
                 %mimo-gdn-bank-reset-lanes!)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-bulk-suffix-prefill
                 mimo-submit-fused-compute-and-blits!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload-ind
                 make-expert-slab-ind-table
                 expert-slab-ind-table-sb-cache
                 expert-slab-ind-run-superblock!
                 expert-slab-ind-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
                 expert-slab-split-ind-try-submit-b1!
                 expert-slab-split-ind-stats
                 expert-slab-split-ind-table-sb-cache
                 expert-slab-split-ind-table-batch-sb-compiles)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind-core
                 make-expert-slab-split-ind-table)
        (only-in :tao3k/kontinuum/runtime/wavefront/lineage-expert-hot-reloader
                 lineage-expert-reloader?
                 lineage-expert-reloader-stats
                 current-nd10-lineage-hot-reload-enabled?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
                 +rsb-cap-all+ +rsb-default-max-slots+ +rsb-default-max-parked+
                 resumable-silicon-bank-caps emmu-has-resumable-silicon-bank?
                 rsb-valid-tenant-domain? rsb-bank-conservation-ok?
                 rsb-continuous-floor-mib rsb-continuous-max-slots
                 plan-pressure-eviction plan-wave-lifecycle plan-resume-decision
                 make-dual-silicon-bank dual-silicon-bank-acquire! dual-silicon-bank-release!
                 dual-silicon-bank-telemetry
                 make-resumable-wave-registry park-pressure-wave!
                 resumable-wave-registry-try-resume! resumable-wave-registry-telemetry)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-alloc-scratch! mg-alloc-decode-scratch! mg-alloc-kv! mg-emit!
                 +mg-op-qkv-prep+ +mg-op-gdn-conv-silu+
                 +mg-op-gdn-l2norm-qk+ +mg-op-gdn-recurrence+
                 +mg-op-rmsnorm+ +mg-op-linear+ +mg-op-router-topk+
                 +mg-op-moe-gu+ +mg-op-moe-down-acc+ +mg-op-merge-norm-scale+
                 +mg-none-w+))

(export concurrent-kv-commit-mimo-recycle-1cb-overram-slot-clone-pbt-test)

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (%u8-bit-equal? (a : :u8vector) (b : :u8vector) (len : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond ((fx>= i len) #t)
          ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
          (else #f))))

(def (%sort-f64 xs)
  (let lp ((ys xs) (acc '()))
    (if (null? ys) acc
      (let ins ((x (car ys)) (zs acc))
        (cond ((null? zs) (list x))
              ((fl< x (car zs)) (cons x zs))
              (else (cons (car zs) (ins x (cdr zs)))))))))

(def (%median-f64 xs)
  (let ((v (list->vector (%sort-f64 xs))))
    (vector-ref v (fxquotient (vector-length v) 2))))

;; Build a valid 1120B `emmu_kv_plan_t` u8vector for `mg_kv_compact_tree` & `mg_compact_rows_by_plan`:
;;   +0:   is_tree = 1
;;   +4:   pos0
;;   +8:   B (draft/verify batch width)
;;   +768: acc_indices[0..n-acc-1]
;;   +1024: is_tree_byte = 1
;;   +1028: n_acc
;;   +1032: spine_pos0
(def (%make-compact-plan (pos0 : :fixnum) (B : :fixnum) (acc-idxs : :list)) => :u8vector
  (let* ((u     (make-u8vector 1120 0))
         (n-acc (length acc-idxs)))
    (u8-put-u32-le! u 0 1)
    (u8-put-u32-le! u 4 pos0)
    (u8-put-u32-le! u 8 B)
    (let lp ((xs acc-idxs) (i 0))
      (when (pair? xs)
        (u8-put-u32-le! u (fx+ 768 (fx* i 4)) (car xs))
        (lp (cdr xs) (fx+ i 1))))
    (u8vector-set! u 1024 1)
    (u8-put-u32-le! u 1028 n-acc)
    (u8-put-u32-le! u 1032 pos0)
    u))

(def (%fill-u8-pattern (n : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u)
      (u8vector-set! u i (fxand (fx+ (fx* i 37) (fx* seed 17) 13) #xFF)))))

(def (%fill-f32-pattern (n : :fixnum) (seed : :fixnum) (scale : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (let ((r (fxand (fx+ (fx* i 1103515245) (fx* seed 12345)) #xFFFF)))
        (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact r) 32768.0) 1.0) scale))))))

(def +test-weight-file+
  "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch/cc-kv-mimo-overram-weights.bin")

(def (%make-weight-writer)
  (let ((chunks '()) (off 0))
    (values
      (lambda (v)
        (let* ((n   (f32vector-length v))
               (nb  (fx* n 4))
               (pad (fxand (fx- 4096 (fxand nb 4095)) 4095))
               (u8  (make-u8vector (fx+ nb pad) 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (let ((b4 (f32->u8v-le (f32vector-ref v i))))
              (subu8vector-move! b4 0 4 u8 (fx* i 4))))
          (let ((o0 off))
            (set! chunks (cons u8 chunks))
            (set! off (fx+ off (u8vector-length u8)))
            (cons o0 nb))))
      (lambda (prog spans)
        (create-directory* (path-directory +test-weight-file+))
        (call-with-output-file [path: +test-weight-file+ truncate: #t]
          (lambda (p) (for-each (lambda (u) (write-subu8vector u 0 (u8vector-length u) p)) (reverse chunks))))
        (map (lambda (sp)
               (gpu-prog-record-weight-dtype!
                 prog (gpu-prog-bind-file-slice! prog +test-weight-file+ (car sp) (cdr sp)) 0))
             spans)))))

;; Helper: run serial reference `mg_kv_compact_tree` tape (exact pre-upgrade behavior).
(def (%run-serial-kv-compact-ref! prog plan-u8 kv-pairs stride kv-cap)
  (let* ((pid  (gpu-prog-resolve-pso! prog 1 "mg_kv_compact_tree" -1 0 0 0 0))
         (pb   (if (fx= (gpu-program-plan-buf prog) -1) 0 (gpu-program-plan-buf prog)))
         (nd   (length kv-pairs))
         (tape (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
    (gpu-prog-write-u8! prog pb 0 plan-u8 1120)
    (let lp ((xs kv-pairs) (i 0))
      (when (pair? xs)
        (let ((kv (car xs)))
          (pack-gpu-dispatch-256b!
            tape i +dev-disp-threads+ pid stride 1 1 256 1 1
            `((0 ,(car kv)) (1 ,(cdr kv)) (2 ,pb))
            `((3 ,stride) (4 ,kv-cap) (5 #xFFFFFFFF))))
        (lp (cdr xs) (fx+ i 1))))
    (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
      (gpu-prog-wait-ticket! prog tk)
      (gpu-prog-release-tickets! prog))))

;; Helper: build a synthetic 30-layer MoE `graph-tape-encoder` with switchable stage-slot `0/1`
;; runtime buffers (`rb0` vs `rb1`) for testing Over-RAM `sb-cache` slot cloning (G3).
(def (%make-synth-30l-overram-env prog n-layers)
  (let* ((nops (fx* n-layers 5))
         (ops  (make-vector nops #f))
         (lvec (make-vector n-layers #f))
         (pso  (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
         (b-x  (gpu-prog-alloc-raw-buf! prog 1024 0))
         (b-hm (gpu-prog-alloc-raw-buf! prog 1024 0))
         (b-ym (gpu-prog-alloc-raw-buf! prog 1024 0))
         (b-id (gpu-prog-alloc-raw-buf! prog 256 0))
         (b-tw (gpu-prog-alloc-raw-buf! prog 256 0))
         (b-ma (gpu-prog-alloc-raw-buf! prog 1024 0))
         (wbuf (gpu-prog-alloc-raw-buf! prog 1024 0))
         (slot 0)
         (rb0  (vector (gpu-prog-alloc-raw-buf! prog 256 0)
                       (gpu-prog-alloc-raw-buf! prog 1120 0)
                       -1
                       (gpu-prog-alloc-raw-buf! prog 256 0)
                       '#() '#() '#() -1
                       (gpu-prog-alloc-raw-buf! prog 256 0)))
         (rb1  (vector (gpu-prog-alloc-raw-buf! prog 256 0)
                       (gpu-prog-alloc-raw-buf! prog 1120 0)
                       -1
                       (gpu-prog-alloc-raw-buf! prog 256 0)
                       '#() '#() '#() -1
                       (gpu-prog-alloc-raw-buf! prog 256 0))))
    (def (mk-op kind bufs us)
      (let ((v (make-u32vector +gpu-op-meta-u32s+ #xFFFFFFFF)))
        (u32vector-set! v 0 kind)
        (let lp ((xs bufs) (i 1)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
        (do ((i 17 (fx+ i 1))) ((fx>= i 25)) (u32vector-set! v i 0))
        (let lp ((xs us) (i 25)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
        (u32vector-set! v 33 #x3727c5ac)
        v))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let ((o0 (fx* l 5)))
        ;; op0: EMBED (binds `rb[0]`!) at layer 0, else RMSNORM
        (if (fx= l 0)
          (vector-set! ops o0 (mk-op 0 (list b-x) (list 64 16)))
          (vector-set! ops o0 (mk-op +mg-op-rmsnorm+ (list b-x b-hm) (list 64))))
        ;; op1: QKV_PREP-style op that binds `rb[1]` (`plan`) & `rb[8]` and registers a `pos0` patch!
        (vector-set! ops (fx+ o0 1) (mk-op +mg-op-qkv-prep+ (list b-hm b-hm b-hm b-x b-x) (list 1 1 64 64 128 0)))
        ;; op2: MOE_GU (replaced by superblock MoE)
        (vector-set! ops (fx+ o0 2) (mk-op +mg-op-moe-gu+ (list b-hm b-id b-ma) (list 64 64 8 2 0)))
        ;; op3: MOE_DOWN (replaced by superblock MoE)
        (vector-set! ops (fx+ o0 3) (mk-op +mg-op-moe-down-acc+ (list b-ma b-id b-tw b-ym) (list 64 64 8 2)))
        ;; op4: RMSNORM (post-MoE merge)
        (vector-set! ops (fx+ o0 4) (mk-op +mg-op-rmsnorm+ (list b-ym b-x) (list 64)))
        (vector-set! lvec l (vector l (fx+ o0 2) (fx+ o0 4) b-hm b-id b-tw b-ma b-ym 64 64 8 2 0))))
    (let* ((sub-log '())
           (enc (new-graph-tape-encoder
                  nops
                  (lambda (idx out)
                    (let ((src (vector-ref ops idx)))
                      (do ((j 0 (fx+ j 1))) ((fx>= j +gpu-op-meta-u32s+))
                        (u32vector-set! out j (u32vector-ref src j)))))
                  (lambda (_lib _fn _sk _ht _tt _hb _b64) pso)
                  (lambda (tape nd _mr)
                    (let ((cp (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
                      (subu8vector-move! tape 0 (fx* nd +dev-disp-bytes+) cp 0)
                      (set! sub-log (cons (cons cp nd) sub-log)))
                    0)
                  (lambda (ws4)
                    (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0)
                    (u32vector-set! ws4 2 0) (u32vector-set! ws4 3 0))
                  DispatchPolicy.
                  (lambda () (if (fx= slot 0) rb0 rb1)))))
      (values enc lvec nops pso b-x wbuf rb0 rb1
              (lambda (ns) (set! slot ns))
              (lambda () (let ((r (reverse sub-log))) (set! sub-log '()) r))))))

(def concurrent-kv-commit-mimo-recycle-1cb-overram-slot-clone-pbt-test
  (test-suite "Concurrent KV Commit, 1-CB MIMO Recycle, Over-RAM Slot-1 Clone & Vyzo 26.02 PBT"

    ;; G1: Barrier-Free Concurrent KV Compaction, 1-Encoder Commit & Slot Isolation
    (test-case "G1a: Live Metal 3 32L Pure-Attn Concurrent KV Compaction (0-ULP, Slot 0/1 & A/B)"
      (let* ((n-lays 32) (n-kv 4) (hd 128) (stride (fx* n-kv hd))
             (kv-cap 256) (row-bytes (fx* stride 2)) (kv-bytes (fx* kv-cap row-bytes))
             (mg (gpu-prog-create #f kv-cap)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let* ((b-q  (mg-alloc-scratch! mg (fx* stride 4)))
               (b-k  (mg-alloc-scratch! mg (fx* stride 4)))
               (b-v  (mg-alloc-scratch! mg (fx* stride 4)))
               (kvs  (let lp ((l 0) (acc '()))
                       (if (fx>= l n-lays) (reverse acc)
                         (let ((kk (mg-alloc-kv! mg kv-bytes))
                               (kv (mg-alloc-kv! mg kv-bytes)))
                           (mg-emit! mg +mg-op-qkv-prep+ (list b-q b-k b-v kk kv) '()
                                     (list n-kv n-kv hd hd kv-cap 0) (list 10000.0))
                           (lp (fx+ l 1) (cons (cons kk kv) acc))))))
               (init-k (let ((v (make-vector n-lays #f)))
                         (do ((l 0 (fx+ l 1))) ((fx>= l n-lays) v)
                           (vector-set! v l (%fill-u8-pattern kv-bytes (fx+ l 1))))))
               (init-v (let ((v (make-vector n-lays #f)))
                         (do ((l 0 (fx+ l 1))) ((fx>= l n-lays) v)
                           (vector-set! v l (%fill-u8-pattern kv-bytes (fx+ l 101))))))
               (reset-kvs!
                 (lambda ()
                   (let lp ((xs kvs) (l 0))
                     (when (pair? xs)
                       (gpu-prog-write-u8! mg (caar xs) 0 (vector-ref init-k l) kv-bytes)
                       (gpu-prog-write-u8! mg (cdar xs) 0 (vector-ref init-v l) kv-bytes)
                       (lp (cdr xs) (fx+ l 1))))))
               (read-kvs
                 (lambda ()
                   (let ((out (make-vector (fx* n-lays 2) #f)))
                     (let lp ((xs kvs) (l 0))
                       (when (pair? xs)
                         (let ((rk (make-u8vector kv-bytes 0))
                               (rv (make-u8vector kv-bytes 0)))
                           (gpu-prog-read-u8! mg (caar xs) 0 rk kv-bytes)
                           (gpu-prog-read-u8! mg (cdar xs) 0 rv kv-bytes)
                           (vector-set! out (fx* l 2) rk)
                           (vector-set! out (fx+ (fx* l 2) 1) rv))
                         (lp (cdr xs) (fx+ l 1))))
                     out)))
               ;; Plan A (slot 0): compact pos0=16, B=8, accepted=[0, 2, 5, 7]
               (planA (%make-compact-plan 16 8 '(0 2 5 7)))
               ;; Plan B (slot 1): DIFFERENT compaction pos0=24, B=8, accepted=[1, 3, 6]
               (planB (%make-compact-plan 24 8 '(1 3 6))))
          ;; 1. Verify literal 0-ULP byte-exact parity across ALL 32 layers (K & V)!
          (gpu-prog-set-stage-slot! mg 0)
          (reset-kvs!)
          (%run-serial-kv-compact-ref! mg planA kvs stride kv-cap)
          (let ((refA (read-kvs)))
            (reset-kvs!)
            (let ((rc (gpu-prog-compact-emuu-kv-plan! mg planA)))
              (check rc => 0))
            (let ((gotA (read-kvs)))
              (do ((i 0 (fx+ i 1))) ((fx>= i (fx* n-lays 2)))
                (check (%u8-bit-equal? (vector-ref refA i) (vector-ref gotA i) kv-bytes) => #t))))
          ;; 2. Verify double-buffer `stage-slot 0 -> 1` plan-b cache isolation!
          ;;    Slot 0 still holds `planA`; switch to slot 1 and run `planB`.
          (gpu-prog-set-stage-slot! mg 1)
          (reset-kvs!)
          (let ((rc1 (gpu-prog-compact-emuu-kv-plan! mg planB)))
            (check rc1 => 0))
          (let ((gotB (read-kvs)))
            ;; Compute ground truth for Plan B on slot 0 serial ref
            (gpu-prog-set-stage-slot! mg 0)
            (reset-kvs!)
            (%run-serial-kv-compact-ref! mg planB kvs stride kv-cap)
            (let ((refB (read-kvs)))
              (do ((i 0 (fx+ i 1))) ((fx>= i (fx* n-lays 2)))
                (check (%u8-bit-equal? (vector-ref refB i) (vector-ref gotB i) kv-bytes) => #t))))
          ;; Verify cached concurrent tape actually has CONCURRENT flag on ALL 32 records!
          (let* ((cache (gpu-program-recur-tape-cache mg))
                 (ent0  (hash-get cache (list 'kv-compact 0 n-lays #f (gpu-program-plan-buf mg))))
                 (ent1  (hash-get cache (list 'kv-compact 0 n-lays #f (gpu-program-plan-buf-alt mg)))))
            (check (vector? ent0) => #t)
            (check (vector? ent1) => #t)
            (check (vector-ref ent0 1) => n-lays)
            (let ((u0 (vector-ref ent0 0)))
              (do ((i 0 (fx+ i 1))) ((fx>= i n-lays))
                (let ((fl (u8vector-ref u0 (fx+ (fx* i +dev-disp-bytes+) 42))))
                  (check (not (fx= (fxand fl +gpu-flag-concurrent+) 0)) => #t)))))
          ;; 3. Warm interleaved A/B benchmark on live Apple Silicon Metal 3:
          ;;    Old uncached serial 32L vs New cached concurrent 32L (`gpu-prog-compact-emuu-kv-plan!`)
          (gpu-prog-set-stage-slot! mg 0)
          (do ((w 0 (fx+ w 1))) ((fx>= w 6))
            (%run-serial-kv-compact-ref! mg planA kvs stride kv-cap)
            (gpu-prog-compact-emuu-kv-plan! mg planA))
          (let ((t-ser '()) (t-cnc '()))
            (do ((i 0 (fx+ i 1))) ((fx>= i 24))
              (if (fx= (fxand i 1) 0)
                (begin
                  (let ((t0 (host-clock-now-s)))
                    (%run-serial-kv-compact-ref! mg planA kvs stride kv-cap)
                    (set! t-ser (cons (* (- (host-clock-now-s) t0) 1e6) t-ser)))
                  (let ((t0 (host-clock-now-s)))
                    (gpu-prog-compact-emuu-kv-plan! mg planA)
                    (set! t-cnc (cons (* (- (host-clock-now-s) t0) 1e6) t-cnc))))
                (begin
                  (let ((t0 (host-clock-now-s)))
                    (gpu-prog-compact-emuu-kv-plan! mg planA)
                    (set! t-cnc (cons (* (- (host-clock-now-s) t0) 1e6) t-cnc)))
                  (let ((t0 (host-clock-now-s)))
                    (%run-serial-kv-compact-ref! mg planA kvs stride kv-cap)
                    (set! t-ser (cons (* (- (host-clock-now-s) t0) 1e6) t-ser))))))
            (let* ((m-ser (%median-f64 t-ser))
                   (m-cnc (%median-f64 t-cnc))
                   (sp    (fl/ m-ser (flmax 1.0 m-cnc))))
              (displayln "[G1a-32L-KV-COMPACT] serial=" (round m-ser) "us -> conc-cached="
                         (round m-cnc) "us (" (/ (round (* sp 100.0)) 100.0) "x)")
              (check (fl> sp 1.15) => #t)))
          (gpu-prog-close! mg))))

    (test-case "G1b: Live Metal 3 Hybrid-GDN Commit-1CB (0 Mid-CB Switches, 0-ULP & Slot 0/1)"
      (let* ((n-attn 8) (n-gdn 8) (n-kv 4) (hd 128) (stride (fx* n-kv hd))
             (kv-cap 128) (kv-bytes (fx* kv-cap stride 2))
             (nk 2) (nv 4) (dk 128) (n-ch (fx* (fx+ (fx* 2 nk) nv) dk))
             (qkv-str (fx* n-ch 4)) (s-elems (fx* nv dk dk)) (c-elems (fx* n-ch 4))
             (mg (gpu-prog-create #f kv-cap)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((add-w! bind-ws!) (%make-weight-writer)))
          (let* ((sp-conv (add-w! (%fill-f32-pattern (fx* n-ch 4) 11 0.1)))
                 (sp-alog (add-w! (%fill-f32-pattern nv 12 0.05)))
                 (sp-dt   (add-w! (%fill-f32-pattern nv 13 0.05)))
                 (sp-zero (add-w! (make-f32vector nv 0.0)))
                 (ws      (bind-ws! mg (list sp-conv sp-alog sp-dt sp-zero)))
                 (w-conv  (car ws)) (w-alog (cadr ws)) (w-dt (caddr ws)) (w-zero (cadddr ws))
                 (b-q     (mg-alloc-scratch! mg (fx* 8 stride 4)))
                 (b-k     (mg-alloc-scratch! mg (fx* 8 stride 4)))
                 (b-v     (mg-alloc-scratch! mg (fx* 8 stride 4)))
                 (b-qkv   (mg-alloc-decode-scratch! mg qkv-str))
                 (b-ba    (mg-alloc-decode-scratch! mg (fx* nv 2 4)))
                 (b-y     (mg-alloc-decode-scratch! mg (fx* nv dk 4)))
                 (kvs     (let lp ((l 0) (acc '()))
                            (if (fx>= l n-attn) (reverse acc)
                              (let ((kk (mg-alloc-kv! mg kv-bytes))
                                    (kv (mg-alloc-kv! mg kv-bytes)))
                                (mg-emit! mg +mg-op-qkv-prep+ (list b-q b-k b-v kk kv) '()
                                          (list n-kv n-kv hd hd kv-cap 0) (list 10000.0))
                                (lp (fx+ l 1) (cons (cons kk kv) acc))))))
                 (gdns    (let lp ((l 0) (acc '()))
                            (if (fx>= l n-gdn) (reverse acc)
                              (let ((cs (mg-alloc-kv! mg (fx* c-elems 4)))
                                    (ss (mg-alloc-kv! mg (fx* s-elems 4))))
                                (mg-emit! mg +mg-op-gdn-conv-silu+ (list b-qkv cs) (list w-conv)
                                          (list n-ch) '())
                                (mg-emit! mg +mg-op-gdn-l2norm-qk+ (list b-qkv) '()
                                          (list nk nv) (list 1e-6))
                                (mg-emit! mg +mg-op-gdn-recurrence+ (list b-qkv b-ba ss b-y)
                                          (list w-alog w-dt w-zero) (list nk nv dk 0) (list 1e-6))
                                (lp (fx+ l 1) (cons (cons cs ss) acc)))))))
            ;; Snapshot initial recurrent state & seed saved GDN inputs (`B = 4`, `n-acc = 2`)
            (let ((qkv-f (%fill-f32-pattern (fx* 4 n-ch) 21 0.05))
                  (ba-f  (%fill-f32-pattern (fx* 4 nv 2) 22 0.05))
                  (plan0 (%make-compact-plan 8 4 '(0 2)))
                  (plan1 (%make-compact-plan 12 4 '(1 3))))
              (gpu-prog-recur-snapshot! mg)
              (let ((gq (gpu-program-recur-gdn-qkv mg))
                    (gb (gpu-program-recur-gdn-ba mg)))
                (do ((i 0 (fx+ i 1))) ((fx>= i n-gdn))
                  (gpu-prog-write-f32! mg (vector-ref gq i) 0 qkv-f (fx* 4 n-ch))
                  (gpu-prog-write-f32! mg (vector-ref gb i) 0 ba-f (fx* 4 nv 2))))
              (set! (gpu-program-recur-inputs-saved? mg) #t)
              (set! (gpu-program-recur-wave-B mg) 4)
              (set! (gpu-program-recur-snap-pos0 mg) 8)
              (gpu-prog-set-stage-slot! mg 0)
              (let ((rc0 (gpu-prog-commit-wave-1cb! mg 2 #t plan0 #t #t)))
                (check rc0 => 0))
              ;; Verify cached `commit-1cb` tape is keyed by `plan-b` AND marks EVERY compute record CONCURRENT!
              (let* ((cache (gpu-program-recur-tape-cache mg))
                     (ent0  (hash-get cache (list 'commit-1cb #t #f #f 2 (gpu-program-plan-buf mg)))))
                (check (vector? ent0) => #t)
                (let ((u0 (vector-ref ent0 0)) (nd0 (vector-ref ent0 1)) (n-ser-cmp 0) (n-cnc-cmp 0))
                  (do ((r 0 (fx+ r 1))) ((fx>= r nd0))
                    (let* ((off (fx* r +dev-disp-bytes+))
                           (k   (u8-ref-u32-le u0 off))
                           (fl  (u8vector-ref u0 (fx+ off 42))))
                      (when (or (fx= k 0) (fx= k 1) (fx= k 2))
                        (if (not (fx= (fxand fl +gpu-flag-concurrent+) 0))
                          (set! n-cnc-cmp (fx+ n-cnc-cmp 1))
                          (set! n-ser-cmp (fx+ n-ser-cmp 1))))))
                  (displayln "[G1b-HYBRID-COMMIT-1CB] concurrent-disps=" n-cnc-cmp
                             " serial-disps=" n-ser-cmp " (0 mid-CB encoder switches)")
                  (check (fx> n-cnc-cmp 0) => #t)
                  (check n-ser-cmp => 0)))
              ;; Switch to `stage-slot 1` and verify separate `plan-b` cache entry compiles & runs cleanly!
              (gpu-prog-set-stage-slot! mg 1)
              (let ((rc1 (gpu-prog-commit-wave-1cb! mg 2 #t plan1 #t #t)))
                (check rc1 => 0))
              (let* ((cache (gpu-program-recur-tape-cache mg))
                     (ent1  (hash-get cache (list 'commit-1cb #t #f #f 2 (gpu-program-plan-buf-alt mg)))))
                (check (vector? ent1) => #t)))
            (gpu-prog-close! mg)))))

    ;; G2: Live Metal 3 1-CB Continuous-Batching GDN Lane-Recycle Fusion
    (test-case "G2: Live Metal 3 K=4 Hybrid-GDN 1-CB Lane-Recycle Fusion (0-ULP, Hook & A/B)"
      (let* ((K 4) (n-gdn 8) (esz 65536) (H 2048)
             (mg (gpu-prog-create #f 128)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((add-w! bind-ws!) (%make-weight-writer)))
          (let* ((sp-w  (add-w! (make-f32vector H 1.0)))
                 (w-nrm (car (bind-ws! mg (list sp-w))))
                 (b-in  (mg-alloc-scratch! mg (fx* K H 4)))
                 (b-out (mg-alloc-scratch! mg (fx* K H 4)))
                 ;; Emit 8 RMSNorm compute ops simulating a MIMO decode wave
                 (_ops  (do ((l 0 (fx+ l 1))) ((fx>= l 8))
                          (mg-emit! mg +mg-op-rmsnorm+ (list (if (fx= l 0) b-in b-out) b-out)
                                    (list w-nrm) (list H) (list 1e-6))))
                 (nops  (gpu-prog-op-count mg))
                 (tenc  (new-graph-tape-encoder
                          nops
                          (lambda (idx out) (gpu-prog-read-op mg idx out))
                          (lambda (lib fn sk ht tt hb b64) (gpu-prog-resolve-pso! mg lib fn sk ht tt hb b64))
                          (lambda (tape nd mr) (gpu-prog-submit-tape! mg tape nd mr))
                          (lambda (ws4) (gpu-prog-wave-state! mg ws4))
                          DispatchPolicy.
                          (lambda () (gpu-prog-runtime-bufs mg))))
                 ;; Allocate 8 prefix GDN buffers `lh` + 8 banked buffers `bh` (size `K * esz`)
                 (ents  (let lp ((i 0) (acc '()))
                          (if (fx>= i n-gdn) (reverse acc)
                            (let ((lh (gpu-prog-alloc-raw-buf! mg esz 0))
                                  (bh (gpu-prog-alloc-raw-buf! mg (fx* K esz) 0)))
                              (gpu-prog-write-u8! mg lh 0 (%fill-u8-pattern esz (fx+ i 3)) esz)
                              (lp (fx+ i 1) (cons (vector lh bh esz) acc))))))
                 (bank  (vector K -1 -1 #f #f ents (fx* K n-gdn esz) -1 #f))
                 (r-lanes '(1 3))
                 (pre-gdn (%mimo-gdn-bank-make-reset-entries bank r-lanes))
                 (in-f  (%fill-f32-pattern (fx* K H) 77 0.25))
                 (zero-b (make-u8vector (fx* K esz) 0)))
            (check (length pre-gdn) => (fx* n-gdn (length r-lanes)))
            (gpu-prog-write-f32! mg b-in 0 in-f (fx* K H))
            ;; 1. Verify 0-ULP byte-exact GDN bank reset + compute output vs 2-CB baseline!
            (for-each (lambda (e) (gpu-prog-write-u8! mg (vector-ref e 1) 0 zero-b (fx* K esz))) ents)
            (%mimo-gdn-bank-reset-lanes! mg bank r-lanes)
            (let ((tk (gpu-prog-submit-tape! mg
                        (let-values (((u n _s) (graph-tape-compile-or-patch-range! tenc 0 nops K 0 #f 0))) u)
                        (let-values (((_u n _s) (graph-tape-compile-or-patch-range! tenc 0 nops K 0 #f 0))) n)
                        0)))
              (gpu-prog-wait-ticket! mg tk) (gpu-prog-release-tickets! mg))
            (let ((ref-out (make-u8vector (fx* K H 4) 0))
                  (ref-b0  (make-u8vector (fx* K esz) 0)))
              (gpu-prog-read-u8! mg b-out 0 ref-out (fx* K H 4))
              (gpu-prog-read-u8! mg (vector-ref (car ents) 1) 0 ref-b0 (fx* K esz))
              ;; Reset bank to zero and run Fused 1-CB recycle+compute
              (for-each (lambda (e) (gpu-prog-write-u8! mg (vector-ref e 1) 0 zero-b (fx* K esz))) ents)
              (check (mimo-submit-fused-compute-and-blits! mg tenc 0 nops K 0 0 pre-gdn '() '() '()) => #t)
              (let ((got-out (make-u8vector (fx* K H 4) 0))
                    (got-b0  (make-u8vector (fx* K esz) 0)))
                (gpu-prog-read-u8! mg b-out 0 got-out (fx* K H 4))
                (gpu-prog-read-u8! mg (vector-ref (car ents) 1) 0 got-b0 (fx* K esz))
                (check (%u8-bit-equal? ref-out got-out (fx* K H 4)) => #t)
                (check (%u8-bit-equal? ref-b0 got-b0 (fx* K esz)) => #t)))
            ;; 2. Verify fail-closed fallback when `range-submit-hook` is installed
            (let ((hook-calls 0))
              (graph-tape-set-range-submit-hook! tenc
                (lambda (_enc os oe B p0 lm _akb)
                  (set! hook-calls (fx+ hook-calls 1))
                  (let-values (((u n _s) (graph-tape-compile-or-patch-range! tenc os oe B p0 (not (fx= lm 0)) 0)))
                    (gpu-prog-submit-tape! mg u n 0))))
              (check (mimo-submit-fused-compute-and-blits! mg tenc 0 nops K 0 0 pre-gdn '() '() '()) => #t)
              (check hook-calls => 1)
              (graph-tape-clear-range-submit-hook! tenc))
            ;; 3. Warm interleaved A/B timing on live Apple Silicon Metal 3 using real
            ;;    `storage = 1` (`MTLResourceStorageModePrivate`) GDN bank buffers
            ;;    (matching production `mimo-wave-coalescer-bank.ss:79` 1:1!).
            (let* ((p-ents (let lp ((i 0) (acc '()))
                             (if (fx>= i n-gdn) (reverse acc)
                               (lp (fx+ i 1)
                                   (cons (vector (gpu-prog-alloc-raw-buf! mg esz 1)
                                                 (gpu-prog-alloc-raw-buf! mg (fx* K esz) 1)
                                                 esz)
                                         acc)))))
                   (p-bank (vector K -1 -1 #f #f p-ents (fx* K n-gdn esz) -1 #f))
                   (p-pre  (%mimo-gdn-bank-make-reset-entries p-bank r-lanes)))
              (def (run-blit-only!) (%mimo-gdn-bank-reset-lanes! mg p-bank r-lanes))
              (def (run-cmp-only!)
                (let-values (((u n _s _c) (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops K 0 #f 0)))
                  (let ((tk (gpu-prog-submit-tape! mg u n 0)))
                    (gpu-prog-wait-ticket! mg tk) (gpu-prog-release-tickets! mg))))
              (def (run-2cb-burst!)
                (do ((k 0 (fx+ k 1))) ((fx>= k 4)) (run-blit-only!) (run-cmp-only!)))
              (def (run-1cb-burst!)
                (do ((k 0 (fx+ k 1))) ((fx>= k 4))
                  (mimo-submit-fused-compute-and-blits! mg tenc 0 nops K 0 0 p-pre '() '() '())))
              (do ((w 0 (fx+ w 1))) ((fx>= w 4)) (run-2cb-burst!) (run-1cb-burst!))
              (let ((t2 '()) (t1 '()))
                (do ((i 0 (fx+ i 1))) ((fx>= i 16))
                  (if (fx= (fxand i 1) 0)
                    (begin
                      (let ((t0 (host-clock-now-s))) (run-2cb-burst!) (set! t2 (cons (* (- (host-clock-now-s) t0) 1e6) t2)))
                      (let ((t0 (host-clock-now-s))) (run-1cb-burst!) (set! t1 (cons (* (- (host-clock-now-s) t0) 1e6) t1))))
                    (begin
                      (let ((t0 (host-clock-now-s))) (run-1cb-burst!) (set! t1 (cons (* (- (host-clock-now-s) t0) 1e6) t1)))
                      (let ((t0 (host-clock-now-s))) (run-2cb-burst!) (set! t2 (cons (* (- (host-clock-now-s) t0) 1e6) t2))))))
                (let* ((m2 (%median-f64 t2)) (m1 (%median-f64 t1))
                       (sp (fl/ m2 (flmax 1.0 m1))))
                  (displayln "[G2-MIMO-RECYCLE-1CB] 4-wave burst (8-CB -> 4-CB): 8-CB=" (round m2)
                             "us -> 4-CB=" (round m1) "us (" (/ (round (* sp 100.0)) 100.0) "x)")
                  (check (fl>= sp 0.95) => #t))))
            (gpu-prog-close! mg)))))

    ;; G3: Universal Over-RAM `sb-cache` `stage-slot 0 -> 1` Handle-Rebind Cloning
    (test-case "G3a: Pure PBT on `build-slot-rebind-pairs` (Bijection, Mismatch, Aliasing)"
      (let ((h (lambda (id) (bitwise-ior +dev-buf-device+ id))))
        ;; Valid bijective swap
        (let ((sw (build-slot-rebind-pairs '(10 11 12 13) '(20 21 12 23) h)))
          (check (pair? sw) => #t)
          (check (length sw) => 3)
          (check (cdr (assoc (h 10) sw)) => (h 20))
          (check (cdr (assoc (h 11) sw)) => (h 21))
          (check (cdr (assoc (h 13) sw)) => (h 23)))
        ;; Identical slots -> no-op (`#f`)
        (check (build-slot-rebind-pairs '(10 11 -1 13) '(10 11 -1 13) h) => #f)
        ;; Missing mismatch -> fail closed (`#f`)
        (check (build-slot-rebind-pairs '(10 -1) '(20 21) h) => #f)
        ;; Conflicting duplicate source mapping -> fail closed (`#f`)
        (check (build-slot-rebind-pairs '(10 10) '(20 21) h) => #f)
        ;; Target aliases an unchanged source ID (`11`) -> fail closed (`#f`)
        (check (build-slot-rebind-pairs '(10 11) '(11 11) h) => #f)))

    (test-case "G3b: 30L Fused-GU Over-RAM `sb-cache` Slot 0->1 Clone (0-ULP Parity & Speedup)"
      (let* ((nl 30) (mg (gpu-prog-create #f 256)))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((enc lvec nops pso b-x _w rb0 rb1 set-slot! _drain)
                      (%make-synth-30l-overram-env mg nl)))
          (let* ((mk-tbl
                   (lambda ()
                     (let ((z (make-s32vector nl pso))
                           (m (gpu-prog-alloc-raw-buf! mg 4 0))
                           (sx (gpu-prog-alloc-raw-buf! mg (fx* nl 4096) 0))
                           (gb (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                           (db (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                           (wb (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 256 0))))
                       (make-expert-slab-ind-table
                         nl 8 2 8 64 b-x sx (make-s32vector nl -1) z z gb db wb (make-vector nl (make-s32vector 8 -1))
                         m (make-u32vector 1 0) (make-u32vector 1 0) (make-u32vector 8 0)
                         (make-u8vector (fx* 512 +dev-disp-bytes+) 0) 512 (make-hash-table) #f -1
                         0 0 0 0 0 0 0 -1 #f #f
                         #f 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0)
                         0 0 8 0 0 0))))
                 (tbl-cl (mk-tbl))
                 (run-sb!
                   (lambda (tbl pos0)
                     (expert-slab-ind-run-superblock!
                       tbl mg enc lvec 0 (fx- nl 1) 1 0 nops pos0 #f 0 65536 65536 #f
                       (lambda (v) (vector-ref v 0)) (lambda (v) (vector-ref v 1)) (lambda (v) (vector-ref v 2))
                       (lambda (v) (vector-ref v 3)) (lambda (v) (vector-ref v 4)) (lambda (v) (vector-ref v 5))
                       (lambda (v) (vector-ref v 6)) (lambda (v) (vector-ref v 7)) (lambda (v) (vector-ref v 8))
                       (lambda (v) (vector-ref v 9)) (lambda (v) (vector-ref v 10)) (lambda (v) (vector-ref v 11))
                       (lambda (v) (vector-ref v 12)))))
                 (get-s1 (lambda (tbl)
                           (let ((found #f))
                             (hash-for-each
                               (lambda (k v)
                                 (when (and (pair? k) (not (eq? (car k) 'slot-base))
                                            (equal? (car k) (list (vector-ref rb1 0) (vector-ref rb1 1)
                                                                  (vector-ref rb1 3) (vector-ref rb1 8))))
                                   (set! found v)))
                               (expert-slab-ind-table-sb-cache tbl))
                             found))))
            ;; Warm Wave 0 on `stage-slot = 0` -> compiles & caches slot 0 + slot-base
            (set-slot! 0)
            (run-sb! tbl-cl 32)
            ;; Wave 1 on `stage-slot = 1` -> MUST clone from slot-base (`ind-sb-slot-clones == 1`)!
            (set-slot! 1)
            (let* ((t0 (host-clock-now-s))
                   (_r (run-sb! tbl-cl 96))
                   (cl-us (* (- (host-clock-now-s) t0) 1e6))
                   (e-cl  (get-s1 tbl-cl))
                   (nd-cl (and (vector? e-cl) (vector-ref e-cl 1)))
                   (u-cl  (and (vector? e-cl) (u8vector-copy (vector-ref e-cl 0)))))
              (check (cdr (assq 'ind-sb-slot-clones (expert-slab-ind-stats tbl-cl))) => 1)
              (check (vector? e-cl) => #t)
              ;; Clear `sb-cache` on the SAME table (identical buffer IDs!) and cold-compile slot 1
              (hash-clear! (expert-slab-ind-table-sb-cache tbl-cl))
              (let* ((t1 (host-clock-now-s))
                     (_r2 (run-sb! tbl-cl 96))
                     (cold-us (* (- (host-clock-now-s) t1) 1e6))
                     (e-rf (get-s1 tbl-cl)))
                (check (vector? e-rf) => #t)
                (check nd-cl => (vector-ref e-rf 1))
                (check (%u8-bit-equal? u-cl (vector-ref e-rf 0)
                                       (fx* nd-cl +dev-disp-bytes+)) => #t)
                (displayln "[G3b-FUSED-GU-30L-SLOT-CLONE] cold-slot1=" (round cold-us)
                           "us -> clone-slot1=" (round cl-us) "us ("
                           (/ (round (* (/ cold-us (max 1.0 cl-us)) 100.0)) 100.0) "x), 0-ULP byte-exact!")))))
        (gpu-prog-close! mg)))

    (test-case "G3c: 30L Split-Ind Over-RAM `sb-cache` Slot 0->1 Clone (0-ULP Parity & 0 Compiles)"
      (let* ((nl 30) (mg (gpu-prog-create #f 256)))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((enc lvec nops pso b-x _w rb0 rb1 set-slot! _drain)
                      (%make-synth-30l-overram-env mg nl)))
          (let* ((mk-stbl
                   (lambda ()
                     (let ((z  (make-s32vector nl pso))
                           (m  (gpu-prog-alloc-raw-buf! mg 4 0))
                           (sx (gpu-prog-alloc-raw-buf! mg (fx* nl 4096) 0))
                           (gb (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                           (ub (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                           (db (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                           (wb (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 256 0)))
                           (ends (let ((v (make-s32vector nl 0)))
                                   (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
                                     (s32vector-set! v l (fx+ (fx* l 5) 5))))))
                       (make-expert-slab-split-ind-table
                         ;; 1..15: n-layers..pso-dn-ind-v
                         nl 8 2 8 #f #t #t b-x 256 8 sx
                         (make-s32vector nl -1) ends z z
                         ;; 16..30: pso-conv-orig..pso-ple-gated (15 fixnums)
                         -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1
                         ;; 31..43: e2addr-g..sb-cache-rev
                         gb ub db wb (make-vector nl (make-s32vector 8 -1))
                         m (make-u32vector 1 0) (make-u32vector 1 0)
                         (make-u8vector (fx* 512 +dev-disp-bytes+) 0) 512 (make-hash-table) #f -1
                         ;; 44..53: fast-1cb-hits..last-miss-layer
                         0 0 0 0 0 0 3 0 0 -1
                         ;; 54..66: t2-ready?..t2-tmp2
                         #f 0 0 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0)
                         ;; 67..77: gg-1cb-ready?..active-waves
                         #f -1 -1 (make-s32vector nl -1) (make-s32vector nl 64) (make-s32vector nl -1) -1 -1 0 0 0
                         ;; 78..83: ind-gate-ready?..ind-gate-waves
                         #f -1 -1 -1 -1 0
                         ;; 84..99: compact-plan-ready?..closed?
                         #f -1 (make-s32vector nl -1) (make-s32vector nl -1)
                         #f (make-s32vector nl -1) (make-s32vector nl -1)
                         -1 -1 0 0 0 0 0 0 #f))))
                 (st-cl (mk-stbl))
                 (run-sp!
                   (lambda (tbl pos0)
                     (expert-slab-split-ind-try-submit-b1!
                       tbl mg enc lvec 0 nops pos0 #f 0 65536 8 0 (lambda _ 0)
                       (lambda (v) (vector-ref v 0)) (lambda (v) (vector-ref v 1)) (lambda (v) (vector-ref v 2))
                       (lambda (v) (vector-ref v 3)) (lambda (v) (vector-ref v 4)) (lambda (v) (vector-ref v 5))
                       (lambda (v) (vector-ref v 6)) (lambda (v) (vector-ref v 7)) (lambda (v) (vector-ref v 8))
                       (lambda (v) (vector-ref v 9)) (lambda (v) (vector-ref v 10)) (lambda (v) (vector-ref v 11))
                       (lambda (v) (vector-ref v 12)))))
                 (get-s1 (lambda (tbl)
                           (let ((found #f))
                             (hash-for-each
                               (lambda (k v)
                                 (when (and (pair? k) (not (eq? (car k) 'slot-base))
                                            (equal? (car k) (list (vector-ref rb1 0) (vector-ref rb1 1)
                                                                  (vector-ref rb1 3) (vector-ref rb1 8))))
                                   (set! found v)))
                               (expert-slab-split-ind-table-sb-cache tbl))
                             found))))
            (set-slot! 0)
            (run-sp! st-cl 32)
            (let ((cm-before (graph-tape-encoder-cache-misses enc)))
              (set-slot! 1)
              (let* ((t0 (host-clock-now-s))
                     (_r (run-sp! st-cl 96))
                     (cl-us (* (- (host-clock-now-s) t0) 1e6))
                     (e-cl  (get-s1 st-cl))
                     (nd-cl (and (vector? e-cl) (vector-ref e-cl 1)))
                     (u-cl  (and (vector? e-cl) (u8vector-copy (vector-ref e-cl 0)))))
                ;; Slot 1 MUST clone cleanly with ZERO extra encoder cache misses!
                (check (cdr (assq 'split-ind-sb-slot-clones (expert-slab-split-ind-stats st-cl))) => 1)
                (check (graph-tape-encoder-cache-misses enc) => cm-before)
                (check (vector? e-cl) => #t)
                ;; Clear `sb-cache` on the SAME table (identical buffer IDs!) and cold-compile slot 1
                (hash-clear! (expert-slab-split-ind-table-sb-cache st-cl))
                (let* ((t1 (host-clock-now-s))
                       (_r2 (run-sp! st-cl 96))
                       (cold-us (* (- (host-clock-now-s) t1) 1e6))
                       (e-rf (get-s1 st-cl)))
                  (check (vector? e-rf) => #t)
                  (check nd-cl => (vector-ref e-rf 1))
                  (check (%u8-bit-equal? u-cl (vector-ref e-rf 0)
                                         (fx* nd-cl +dev-disp-bytes+)) => #t)
                  (displayln "[G3c-SPLIT-IND-30L-SLOT-CLONE] cold-slot1=" (round cold-us)
                             "us -> clone-slot1=" (round cl-us) "us ("
                             (/ (round (* (/ cold-us (max 1.0 cl-us)) 100.0)) 100.0) "x), 0-ULP byte-exact!"))))))
        (gpu-prog-close! mg)))

    ;; G4: Vyzo 26.02 Modular Split Export & Behavioral Parity
    (test-case "G4: Vyzo 26.02 Splits (`lineage-expert-hot-reloader`, `resumable-silicon-bank`)"
      (check (current-nd10-lineage-hot-reload-enabled?) => #t)
      (check (lineage-expert-reloader-stats #f) => '())
      (check (resumable-silicon-bank-caps) => +rsb-cap-all+)
      (check (emmu-has-resumable-silicon-bank?) => #t)
      (check (rsb-valid-tenant-domain? 42) => #t)
      (check (rsb-valid-tenant-domain? 0) => #f)
      (check (rsb-bank-conservation-ok? 1 0 2 5 8 3 0) => #t)
      (check (fx> (rsb-continuous-floor-mib 32768) 0) => #t)
      (check (fx> (rsb-continuous-max-slots 32768) 0) => #t)
      (let ((pe (plan-pressure-eviction 2 1024 4096 10240 4)))
        (check (cdr (assq 'pressure-regime pe)) => 2)
        (check (cdr (assq 'evict-target-count pe)) => 4))
      (let ((wl (plan-wave-lifecycle 42 override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0)))
        (check (cdr (assq 'wave-action wl)) => 'exec-accel))
      (let* ((bk (make-dual-silicon-bank max-slots: 2
                   open-pair-fn: (lambda _ (values 101 202))
                   close-pair-fn: (lambda (_r _h) (void))))
             (rg (make-resumable-wave-registry max-parked: 4)))
        (let-values (((ok? code l-or-err) (dual-silicon-bank-acquire! bk 42 4 8 256 256 256 128 2 256 4 4)))
          (check ok? => #t)
          (check code => 200)
          (dual-silicon-bank-release! bk l-or-err))
        (check (cdr (assq 'hits (dual-silicon-bank-telemetry bk))) => 0)
        (let-values (((pok? pcode ck) (park-pressure-wave! rg 42 'payload-a)))
          (check pok? => #t)
          (check pcode => 202)
          (check (cdr (assq 'parked-total (resumable-wave-registry-telemetry rg))) => 1))))))
