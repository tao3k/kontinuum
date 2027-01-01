;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1a. Exact Coffman-Bernstein Concurrent-DAG for `save_recur_in` (`mg_oopp_copy_rows_b`)
;;;   G1b. Fused 1-CB Open-Span `save-snap-before-replay?` Commit & 0-ULP Rewind (`2 CB -> 1 CB`)
;;;   G2.  Wave-0 MIMO Prefix Broadcast Fusion (`2 CB -> 1 CB`) & Lane `K-1` Blit Pruning
;;;   G3.  Over-RAM Boot-Time `sb-cache` Prewarm & `stage-slot 0 -> 1` Clone Parity (Fused-GU & Split-GU)
;;;   G4.  Simultaneous Vyzo `26.02` Modular Split Parity (`delc-graph-session`, `epistemic-collapse/engine`)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u8v-le u8-ref-u32-le u8-put-u32-le!
                 pack-gpu-dispatch-256b! +gpu-flag-concurrent+)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 dag-node? dag-node-hard-fence? dag-node-reads dag-node-writes)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-write-u8! gpu-prog-read-u8!
                 gpu-prog-write-u32! gpu-prog-read-u32!
                 gpu-prog-copy-buf!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 gpu-prog-op-count gpu-prog-read-op gpu-prog-wave-state!
                 gpu-prog-runtime-bufs gpu-prog-set-pos! gpu-prog-set-stage-slot!
                 gpu-prog-bind-file-slice! gpu-prog-record-weight-dtype!
                 gpu-program-recur-tape-cache
                 gpu-program-recur-inputs-saved? gpu-program-recur-inputs-saved?-set!
                 gpu-program-recur-wave-B gpu-program-recur-wave-B-set!
                 gpu-program-recur-snap-pos0 gpu-program-recur-snap-pos0-set!
                 gpu-program-recur-gdn-qkv gpu-program-recur-gdn-ba
                 gpu-program-wave-save-recur-in?-set!
                 gpu-program-wave-gdn-readonly?-set!
                 gpu-program-plan-buf
                 +dev-disp-bytes+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave!
                 gpu-prog-recur-snapshot!
                 gpu-prog-recur-restore-and-replay!
                 gpu-prog-commit-wave-1cb!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy. new-graph-tape-encoder
                 *graph-tape-enable-concurrent-dag*
                 graph-tape-dag-lookup graph-tape-dag-stats graph-tape-dag-reset-stats!
                 graph-tape-set-range-submit-hook! graph-tape-clear-range-submit-hook!
                 graph-tape-compile-or-patch-range!
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-encoder-cache-misses
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer-bank
                 %mimo-gdn-bank-make-broadcast-entries
                 %mimo-gdn-bank-w0-fuse-admissible?
                 %mimo-gdn-bank-broadcast-prefix!)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-bulk-suffix-prefill
                 mimo-submit-fused-compute-and-blits!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload-ind
                 make-expert-slab-ind-table
                 expert-slab-ind-table-sb-cache
                 expert-slab-ind-prewarm-sb-cache!
                 expert-slab-ind-run-superblock!
                 expert-slab-ind-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
                 expert-slab-split-ind-prewarm-sb-cache!
                 expert-slab-split-ind-try-submit-b1!
                 expert-slab-split-ind-stats
                 expert-slab-split-ind-table-sb-cache
                 expert-slab-split-ind-table-batch-sb-compiles)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind-core
                 make-expert-slab-split-ind-table)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 create-jacobi-device-driver
                 jacobi-device-set-save-snap-on-commit!
                 jacobi-device-save-snap-on-commit?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
                 emmu-dram-slice-state-active?
                 emmu-dram-slice-ownership-exclusive?
                 emmu-dram-slice-can-begin-offload?
                 emmu-dram-slice-can-begin-restore?
                 emmu-dram-slice-cursor-advance
                 EmmuKvTierDramBankEngine.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/engine
                 DecodeBase. B1BaselineDecode. EntropyCascadedDecode.
                 LosslessSpecDecode. MtpHybridDecode. TreeSpecDecode.
                 registered-decode-strategies resolve-decode-strategy
                 clamp-gamma next-governor-gamma)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-alloc-scratch! mg-alloc-decode-scratch! mg-alloc-kv! mg-emit!
                 +mg-op-qkv-prep+ +mg-op-gdn-conv-silu+
                 +mg-op-gdn-l2norm-qk+ +mg-op-gdn-recurrence+
                 +mg-op-rmsnorm+ +mg-op-moe-gu+ +mg-op-moe-down-acc+))

(export spec-save-dag-1cb-snap-mimo-wave0-overram-prewarm-pbt-test)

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

(def (%fill-f32-pattern (n : :fixnum) (seed : :fixnum) (scale : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (let ((r (fxand (fx+ (fx* i 1103515245) (fx* seed 12345)) #xFFFF)))
        (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact r) 32768.0) 1.0) scale))))))

(def (%fill-u8-pattern (n : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u)
      (u8vector-set! u i (fxand (fx+ (fx* i 41) (fx* seed 19) 7) #xFF)))))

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

(def +test-weight-file+
  "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch/spec-save-dag-weights.bin")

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
                       (gpu-prog-alloc-raw-buf! prog 256 0)))
         (sub-cnt 0)
         (sub-log '()))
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
        (if (fx= l 0)
          (vector-set! ops o0 (mk-op 0 (list b-x) (list 64 16)))
          (vector-set! ops o0 (mk-op +mg-op-rmsnorm+ (list b-x b-hm) (list 64))))
        (vector-set! ops (fx+ o0 1) (mk-op +mg-op-qkv-prep+ (list b-hm b-hm b-hm b-x b-x) (list 1 1 64 64 128 0)))
        (vector-set! ops (fx+ o0 2) (mk-op +mg-op-moe-gu+ (list b-hm b-id b-ma) (list 64 64 8 2 0)))
        (vector-set! ops (fx+ o0 3) (mk-op +mg-op-moe-down-acc+ (list b-ma b-id b-tw b-ym) (list 64 64 8 2)))
        (vector-set! ops (fx+ o0 4) (mk-op +mg-op-rmsnorm+ (list b-ym b-x) (list 64)))
        (vector-set! lvec l (vector l (fx+ o0 2) (fx+ o0 4) b-hm b-id b-tw b-ma b-ym 64 64 8 2 0))))
    (let ((enc (new-graph-tape-encoder
                 nops
                 (lambda (idx out)
                   (let ((src (vector-ref ops idx)))
                     (do ((j 0 (fx+ j 1))) ((fx>= j +gpu-op-meta-u32s+))
                       (u32vector-set! out j (u32vector-ref src j)))))
                 (lambda (_lib _fn _sk _ht _tt _hb _b64) pso)
                 (lambda (tape nd _mr)
                   (set! sub-cnt (fx+ sub-cnt 1))
                   (let ((cp (make-u8vector (fx* nd +dev-disp-bytes+) 0)))
                     (subu8vector-move! tape 0 (fx* nd +dev-disp-bytes+) cp 0)
                     (set! sub-log (cons (cons cp nd) sub-log)))
                   0)
                 (lambda (ws4)
                   (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0)
                   (u32vector-set! ws4 2 0) (u32vector-set! ws4 3 0))
                 DispatchPolicy.
                 (lambda () (let ((rb (gpu-prog-runtime-bufs prog)))
                              ;; Map prog's stage-slot 0/1 cleanly onto our isolated rb0/rb1!
                              (if (fx= (vector-ref rb 0) (vector-ref (begin (gpu-prog-set-stage-slot! prog 0)
                                                                            (let ((r (gpu-prog-runtime-bufs prog)))
                                                                              (gpu-prog-set-stage-slot! prog
                                                                                (if (fx= (vector-ref rb 0) (vector-ref r 0)) 0 1))
                                                                              r)) 0))
                                rb0 rb1))))))
      (values enc lvec nops pso b-x wbuf rb0 rb1
              (lambda () sub-cnt)
              (lambda () (let ((r (reverse sub-log))) (set! sub-log '()) r))))))

(def spec-save-dag-1cb-snap-mimo-wave0-overram-prewarm-pbt-test
  (test-suite "Speculative Save-DAG, 1-CB Snapshot Fusion, MIMO Wave-0 & Over-RAM Prewarm PBT"

    ;; G1a: Live Metal 3 30L Hybrid-GDN `save_recur_in` Exact Coffman-Bernstein Concurrent-DAG
    (test-case "G1a: Live Metal 3 30L Hybrid-GDN save_recur_in Concurrent-DAG (0-ULP & Barriers)"
      (let* ((n-gdn 30) (B 4) (nk 2) (nv 4) (dk 128) (n-ch (fx* (fx+ (fx* 2 nk) nv) dk))
             (qkv-str (fx* n-ch 4)) (ba-str (fx* nv 2 4))
             (s-elems (fx* nv dk dk)) (c-elems (fx* n-ch 4))
             (mg (gpu-prog-create #f 128)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((add-w! bind-ws!) (%make-weight-writer)))
          (let* ((sp-conv (add-w! (%fill-f32-pattern (fx* n-ch 4) 31 0.08)))
                 (sp-alog (add-w! (%fill-f32-pattern nv 32 0.04)))
                 (sp-dt   (add-w! (%fill-f32-pattern nv 33 0.04)))
                 (sp-zero (add-w! (make-f32vector nv 0.0)))
                 (ws      (bind-ws! mg (list sp-conv sp-alog sp-dt sp-zero)))
                 (w-conv  (car ws)) (w-alog (cadr ws)) (w-dt (caddr ws)) (w-zero (cadddr ws))
                 ;; Disjoint per-layer scratch `(qkv, ba, y)` plus shared layer inputs ->
                 ;; `copy_qkv[l] || copy_ba[l]`, and `copy_ba[l] || gdn_conv[l] || gdn_l2[l]`!
                 (layers
                   (let lp ((l 0) (acc '()))
                     (if (fx>= l n-gdn) (reverse acc)
                       (let ((b-qkv (mg-alloc-decode-scratch! mg qkv-str))
                             (b-ba  (mg-alloc-decode-scratch! mg ba-str))
                             (b-y   (mg-alloc-decode-scratch! mg (fx* nv dk 4)))
                             (cs    (gpu-prog-alloc-raw-buf! mg (fx* c-elems 4) 0))
                             (ss    (gpu-prog-alloc-raw-buf! mg (fx* s-elems 4) 0)))
                         (mg-emit! mg +mg-op-gdn-conv-silu+ (list b-qkv cs) (list w-conv) (list n-ch) '())
                         (mg-emit! mg +mg-op-gdn-l2norm-qk+ (list b-qkv) '() (list nk nv) (list 1e-6))
                         (mg-emit! mg +mg-op-gdn-recurrence+ (list b-qkv b-ba ss b-y)
                                   (list w-alog w-dt w-zero) (list nk nv dk 0) (list 1e-6))
                         (lp (fx+ l 1) (cons (vector b-qkv b-ba b-y cs ss) acc))))))
                 (nops (gpu-prog-op-count mg))
                 (enc  (new-graph-tape-encoder
                         nops
                         (lambda (i out) (gpu-prog-read-op mg i out))
                         (lambda (ls fn sk ht tt hb b64) (gpu-prog-resolve-pso! mg ls fn sk ht tt hb b64))
                         (lambda (tp nd mr) (gpu-prog-submit-tape! mg tp nd mr))
                         (lambda (ws4) (gpu-prog-wave-state! mg ws4))
                         DispatchPolicy.
                         (lambda () (gpu-prog-runtime-bufs mg))))
                 (p-cp (gpu-prog-resolve-pso! mg 1 "mg_oopp_copy_rows_b" -1 0 0 0 0))
                 (toks (make-s32vector B 1))
                 (qkv0 (%fill-f32-pattern (fx* B n-ch) 41 0.05))
                 (ba0  (%fill-f32-pattern (fx* B nv 2) 42 0.05))
                 (stg-q (gpu-prog-alloc-raw-buf! mg (fx* B qkv-str) 0))
                 (stg-b (gpu-prog-alloc-raw-buf! mg (fx* B ba-str) 0))
                 (z-cs (make-u8vector (fx* c-elems 4) 0))
                 (z-ss (make-u8vector (fx* s-elems 4) 0))
                 (_init-stg (begin
                              (gpu-prog-write-f32! mg stg-q 0 qkv0 (fx* B n-ch))
                              (gpu-prog-write-f32! mg stg-b 0 ba0 (fx* B nv 2))))
                 (reset-state!
                   (lambda ()
                     (for-each
                       (lambda (lv)
                         ;; `b-qkv`/`b-ba` are `Private` (`mg-alloc-decode-scratch!`); copy from `Shared`
                         ;; staging buffers so `raw-u` and `conc-u` start from bit-identical inputs!
                         (gpu-prog-copy-buf! mg stg-q 0 mg (vector-ref lv 0) 0 (fx* B qkv-str))
                         (gpu-prog-copy-buf! mg stg-b 0 mg (vector-ref lv 1) 0 (fx* B ba-str))
                         (gpu-prog-write-u8!  mg (vector-ref lv 3) 0 z-cs (fx* c-elems 4))
                         (gpu-prog-write-u8!  mg (vector-ref lv 4) 0 z-ss (fx* s-elems 4)))
                       layers)))
                 (read-all
                   (lambda ()
                     (let ((gq (gpu-program-recur-gdn-qkv mg))
                           (gb (gpu-program-recur-gdn-ba mg))
                           (out '()))
                       (let lp ((xs layers) (l 0))
                         (when (pair? xs)
                           (let* ((lv (car xs))
                                  (rq (make-u8vector (fx* B qkv-str) 0))
                                  (rb (make-u8vector (fx* B ba-str) 0))
                                  (rc (make-u8vector (fx* c-elems 4) 0))
                                  (rs (make-u8vector (fx* s-elems 4) 0)))
                             (gpu-prog-read-u8! mg (vector-ref gq l) 0 rq (fx* B qkv-str))
                             (gpu-prog-read-u8! mg (vector-ref gb l) 0 rb (fx* B ba-str))
                             (gpu-prog-read-u8! mg (vector-ref lv 3) 0 rc (fx* c-elems 4))
                             (gpu-prog-read-u8! mg (vector-ref lv 4) 0 rs (fx* s-elems 4))
                             (set! out (cons (vector rq rb rc rs) out)))
                           (lp (cdr xs) (fx+ l 1))))
                       (list->vector (reverse out))))))
            (gpu-prog-begin-wave! mg toks B 1 #f)
            (graph-tape-dag-reset-stats! enc)
            ;; 1. Verify exact non-fence Coffman-Bernstein DAG nodes on ALL `2 * 30 = 60` `mg_oopp_copy_rows_b` records!
            (let-values (((raw-u raw-nd _sr) (graph-tape-compile-or-patch-range! enc 0 nops B 0 #f 0)))
              (let ((nodes (graph-tape-dag-lookup raw-u))
                    (cp-exact 0))
                (check (vector? nodes) => #t)
                (do ((r 0 (fx+ r 1))) ((fx>= r raw-nd))
                  (let* ((off (fx* r +dev-disp-bytes+))
                         (k   (u8-ref-u32-le raw-u off))
                         (pid (u8-ref-u32-le raw-u (fx+ off 4))))
                    (when (and (fx= k 0) (fx= pid p-cp))
                      (let ((dn (vector-ref nodes r)))
                        (check (dag-node? dn) => #t)
                        (check (dag-node-hard-fence? dn) => #f)
                        (check (length (dag-node-reads dn)) => 1)
                        (check (length (dag-node-writes dn)) => 1)
                        (set! cp-exact (fx+ cp-exact 1))))))
                (check cp-exact => (fx* 2 n-gdn)))
              ;; 2. Compile Concurrent-DAG and verify >= 60 barriers eliminated!
              (let-values (((conc-u conc-nd _sr2 conc?)
                            (graph-tape-compile-or-patch-concurrent-range! enc 0 nops B 0 #f 0)))
                (let* ((st   (graph-tape-dag-stats enc))
                       (bsav (cdr (assq 'barriers-saved st))))
                  (displayln "[G1a-30L-SAVE-RECUR-DAG] conc?=" conc? " raw-nd=" raw-nd
                             " conc-nd=" conc-nd " barriers-saved=" bsav)
                  (check conc? => #t)
                  (check (fx>= bsav 60) => #t)
                  ;; 3. Live Metal 3 `0-ULP` byte-exact parity (serial vs Concurrent-DAG)!
                  (reset-state!)
                  (let ((tk (gpu-prog-submit-tape! mg raw-u raw-nd 1)))
                    (check (gpu-prog-wait-ticket! mg tk) => 0)
                    (gpu-prog-release-tickets! mg))
                  (let ((ref (read-all)))
                    (reset-state!)
                    (let ((tk (gpu-prog-submit-tape! mg conc-u conc-nd 1)))
                      (check (gpu-prog-wait-ticket! mg tk) => 0)
                      (gpu-prog-release-tickets! mg))
                    (let ((got (read-all)))
                      (do ((l 0 (fx+ l 1))) ((fx>= l n-gdn))
                        (let ((rv (vector-ref ref l)) (gv (vector-ref got l)))
                          (check (%u8-bit-equal? (vector-ref rv 0) (vector-ref gv 0) (fx* B qkv-str)) => #t)
                          (check (%u8-bit-equal? (vector-ref rv 1) (vector-ref gv 1) (fx* B ba-str)) => #t)
                          (check (%u8-bit-equal? (vector-ref rv 2) (vector-ref gv 2) (fx* c-elems 4)) => #t)
                          (check (%u8-bit-equal? (vector-ref rv 3) (vector-ref gv 3) (fx* s-elems 4)) => #t)))))
                  ;; 4. Warm interleaved A/B timing on live Apple Silicon Metal 3
                  (do ((w 0 (fx+ w 1))) ((fx>= w 6))
                    (gpu-prog-wait-ticket! mg (gpu-prog-submit-tape! mg raw-u raw-nd 0))
                    (gpu-prog-wait-ticket! mg (gpu-prog-submit-tape! mg conc-u conc-nd 0)))
                  (let ((ts-raw '()) (ts-cnc '()))
                    (do ((i 0 (fx+ i 1))) ((fx>= i 20))
                      (if (fx= (fxand i 1) 0)
                        (begin
                          (let ((t0 (host-clock-now-s)))
                            (gpu-prog-wait-ticket! mg (gpu-prog-submit-tape! mg raw-u raw-nd 0))
                            (set! ts-raw (cons (* (- (host-clock-now-s) t0) 1e6) ts-raw)))
                          (let ((t0 (host-clock-now-s)))
                            (gpu-prog-wait-ticket! mg (gpu-prog-submit-tape! mg conc-u conc-nd 0))
                            (set! ts-cnc (cons (* (- (host-clock-now-s) t0) 1e6) ts-cnc))))
                        (begin
                          (let ((t0 (host-clock-now-s)))
                            (gpu-prog-wait-ticket! mg (gpu-prog-submit-tape! mg conc-u conc-nd 0))
                            (set! ts-cnc (cons (* (- (host-clock-now-s) t0) 1e6) ts-cnc)))
                          (let ((t0 (host-clock-now-s)))
                            (gpu-prog-wait-ticket! mg (gpu-prog-submit-tape! mg raw-u raw-nd 0))
                            (set! ts-raw (cons (* (- (host-clock-now-s) t0) 1e6) ts-raw))))))
                    (let* ((m-raw (%median-f64 ts-raw))
                           (m-cnc (%median-f64 ts-cnc))
                           (sp    (fl/ m-raw (flmax 1.0 m-cnc))))
                      (displayln "[G1a-30L-SAVE-RECUR-AB] serial=" (round m-raw) "us -> conc-dag="
                                 (round m-cnc) "us (" (/ (round (* sp 100.0)) 100.0) "x)")
                      (check (fl>= sp 0.90) => #t))))))
            (gpu-prog-close! mg)))))

    ;; G1b: Live Metal 3 Fused 1-CB `save-snap-before-replay?` Commit & 0-ULP Open-Span Rewind
    (test-case "G1b: Live Metal 3 12L Fused 1-CB Open-Span Snapshot+Commit (0-ULP Rewind & 2CB->1CB A/B)"
      (let* ((n-gdn 12) (B 4) (nk 2) (nv 4) (dk 128) (n-ch (fx* (fx+ (fx* 2 nk) nv) dk))
             (qkv-str (fx* n-ch 4)) (s-elems (fx* nv dk dk)) (c-elems (fx* n-ch 4))
             (mg (gpu-prog-create #f 128)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((add-w! bind-ws!) (%make-weight-writer)))
          (let* ((sp-conv (add-w! (%fill-f32-pattern (fx* n-ch 4) 51 0.09)))
                 (sp-alog (add-w! (%fill-f32-pattern nv 52 0.05)))
                 (sp-dt   (add-w! (%fill-f32-pattern nv 53 0.05)))
                 (sp-zero (add-w! (make-f32vector nv 0.0)))
                 (ws      (bind-ws! mg (list sp-conv sp-alog sp-dt sp-zero)))
                 (w-conv  (car ws)) (w-alog (cadr ws)) (w-dt (caddr ws)) (w-zero (cadddr ws))
                 (b-qkv   (mg-alloc-decode-scratch! mg qkv-str))
                 (b-ba    (mg-alloc-decode-scratch! mg (fx* nv 2 4)))
                 (b-y     (mg-alloc-decode-scratch! mg (fx* nv dk 4)))
                 (gdns    (let lp ((l 0) (acc '()))
                            (if (fx>= l n-gdn) (reverse acc)
                              (let ((cs (gpu-prog-alloc-raw-buf! mg (fx* c-elems 4) 0))
                                    (ss (gpu-prog-alloc-raw-buf! mg (fx* s-elems 4) 0)))
                                (mg-emit! mg +mg-op-gdn-conv-silu+ (list b-qkv cs) (list w-conv) (list n-ch) '())
                                (mg-emit! mg +mg-op-gdn-l2norm-qk+ (list b-qkv) '() (list nk nv) (list 1e-6))
                                (mg-emit! mg +mg-op-gdn-recurrence+ (list b-qkv b-ba ss b-y)
                                          (list w-alog w-dt w-zero) (list nk nv dk 0) (list 1e-6))
                                (lp (fx+ l 1) (cons (cons cs ss) acc))))))
                 (init-cs (let ((v (make-vector n-gdn #f)))
                            (do ((l 0 (fx+ l 1))) ((fx>= l n-gdn) v)
                              (vector-set! v l (%fill-f32-pattern c-elems (fx+ 70 l) 0.03)))))
                 (init-ss (let ((v (make-vector n-gdn #f)))
                            (do ((l 0 (fx+ l 1))) ((fx>= l n-gdn) v)
                              (vector-set! v l (%fill-f32-pattern s-elems (fx+ 110 l) 0.02)))))
                 (qkv-f   (%fill-f32-pattern (fx* B n-ch) 61 0.05))
                 (ba-f    (%fill-f32-pattern (fx* B nv 2) 62 0.05))
                 (reset-live!
                   (lambda ()
                     (let lp ((xs gdns) (l 0))
                       (when (pair? xs)
                         (gpu-prog-write-f32! mg (caar xs) 0 (vector-ref init-cs l) c-elems)
                         (gpu-prog-write-f32! mg (cdar xs) 0 (vector-ref init-ss l) s-elems)
                         (lp (cdr xs) (fx+ l 1))))))
                 (read-live
                   (lambda ()
                     (let ((out (make-vector (fx* n-gdn 2) #f)))
                       (let lp ((xs gdns) (l 0))
                         (when (pair? xs)
                           (let ((rc (make-u8vector (fx* c-elems 4) 0))
                                 (rs (make-u8vector (fx* s-elems 4) 0)))
                             (gpu-prog-read-u8! mg (caar xs) 0 rc (fx* c-elems 4))
                             (gpu-prog-read-u8! mg (cdar xs) 0 rs (fx* s-elems 4))
                             (vector-set! out (fx* l 2) rc)
                             (vector-set! out (fx+ (fx* l 2) 1) rs))
                           (lp (cdr xs) (fx+ l 1))))
                       out))))
            ;; Initialize saved GDN inputs (`B = 4`) and poison `snap` buffers to prove fused 1-CB overwrote them!
            (gpu-prog-recur-snapshot! mg)
            (let ((gq (gpu-program-recur-gdn-qkv mg))
                  (gb (gpu-program-recur-gdn-ba mg)))
              (do ((i 0 (fx+ i 1))) ((fx>= i n-gdn))
                (gpu-prog-write-f32! mg (vector-ref gq i) 0 qkv-f (fx* B n-ch))
                (gpu-prog-write-f32! mg (vector-ref gb i) 0 ba-f (fx* B nv 2))))
            (set! (gpu-program-recur-inputs-saved? mg) #t)
            (set! (gpu-program-recur-wave-B mg) B)
            (set! (gpu-program-recur-snap-pos0 mg) 8)
            ;; 1. Ground truth: start from `init`, commit `n-acc = 2` directly!
            (reset-live!)
            (set! (gpu-program-wave-gdn-readonly? mg) 1)
            (check (gpu-prog-commit-wave-1cb! mg 2 #t #f #f #t #f) => 0)
            (let ((ref2 (read-live)))
              ;; 2. Fused 1-CB Open-Span test: start from `init`, commit `n-acc = 4` with `save-snap-before-replay? = #t`
              ;;    (in 1 CB!), then rewind to `n-acc = 2` via `gpu-prog-recur-restore-and-replay!`!
              (reset-live!)
              (set! (gpu-program-wave-gdn-readonly? mg) 1)
              (check (gpu-prog-commit-wave-1cb! mg 4 #t #f #f #t #t) => 0)
              (let ((live4 (read-live)))
                ;; Confirm `live` actually advanced past `ref2` before rewind
                (check (%u8-bit-equal? (vector-ref ref2 1) (vector-ref live4 1) (fx* s-elems 4)) => #f))
              ;; Now rewind via `restore-and-replay! 2` -> MUST match `ref2` literal `0-ULP` across all 12 layers!
              (check (gpu-prog-recur-restore-and-replay! mg 2) => 0)
              (let ((got2 (read-live)))
                (do ((i 0 (fx+ i 1))) ((fx>= i (fx* n-gdn 2)))
                  (let ((nb (if (fx= (fxand i 1) 0) (fx* c-elems 4) (fx* s-elems 4))))
                    (check (%u8-bit-equal? (vector-ref ref2 i) (vector-ref got2 i) nb) => #t)))))
            ;; 3. Verify `jacobi-device-set-save-snap-on-commit!` identity flag (0 `.o1` ABI change!)
            (let* ((enc (new-graph-tape-encoder
                          (gpu-prog-op-count mg) (lambda (i o) (gpu-prog-read-op mg i o))
                          (lambda (ls fn sk ht tt hb b64) (gpu-prog-resolve-pso! mg ls fn sk ht tt hb b64))
                          (lambda (tp nd mr) (gpu-prog-submit-tape! mg tp nd mr))
                          (lambda (ws4) (gpu-prog-wave-state! mg ws4))))
                   (jdrv (create-jacobi-device-driver mg enc)))
              (check (jacobi-device-save-snap-on-commit? jdrv) => #f)
              (jacobi-device-set-save-snap-on-commit! jdrv #t)
              (check (jacobi-device-save-snap-on-commit? jdrv) => #t)
              (jacobi-device-set-save-snap-on-commit! jdrv #f)
              (check (jacobi-device-save-snap-on-commit? jdrv) => #f))
            ;; 4. Warm interleaved A/B on production `Private` (`storage = 1`) GDN KV buffers:
            ;;    Old 2-CB (`snapshot!` + `commit! #f`) vs New 1-CB (`commit! #t`)
            (let ((mg-pr (gpu-prog-create #f 128)))
              (gpu-prog-load-library! mg-pr 0 (compose-graph-base-msl-library))
              (gpu-prog-load-library! mg-pr 1 (compose-graph-batch-msl-library))
              (let* ((ws-p   (bind-ws! mg-pr (list sp-conv sp-alog sp-dt sp-zero)))
                     (pqkv   (mg-alloc-decode-scratch! mg-pr qkv-str))
                     (pba    (mg-alloc-decode-scratch! mg-pr (fx* nv 2 4)))
                     (py     (mg-alloc-decode-scratch! mg-pr (fx* nv dk 4))))
                (do ((l 0 (fx+ l 1))) ((fx>= l n-gdn))
                  (let ((pcs (mg-alloc-kv! mg-pr (fx* c-elems 4)))
                        (pss (mg-alloc-kv! mg-pr (fx* s-elems 4))))
                    (mg-emit! mg-pr +mg-op-gdn-conv-silu+ (list pqkv pcs) (list (car ws-p)) (list n-ch) '())
                    (mg-emit! mg-pr +mg-op-gdn-l2norm-qk+ (list pqkv) '() (list nk nv) (list 1e-6))
                    (mg-emit! mg-pr +mg-op-gdn-recurrence+ (list pqkv pba pss py)
                              (list (cadr ws-p) (caddr ws-p) (cadddr ws-p)) (list nk nv dk 0) (list 1e-6))))
                (gpu-prog-recur-snapshot! mg-pr)
                (set! (gpu-program-recur-inputs-saved? mg-pr) #t)
                (set! (gpu-program-recur-wave-B mg-pr) B)
                (set! (gpu-program-recur-snap-pos0 mg-pr) 8)
                (let ((run-2cb! (lambda ()
                                  (gpu-prog-recur-snapshot! mg-pr)
                                  (set! (gpu-program-wave-gdn-readonly? mg-pr) 1)
                                  (gpu-prog-commit-wave-1cb! mg-pr 4 #t #f #f #t #f)))
                      (run-1cb! (lambda ()
                                  (set! (gpu-program-wave-gdn-readonly? mg-pr) 1)
                                  (gpu-prog-commit-wave-1cb! mg-pr 4 #t #f #f #t #t))))
                  (do ((w 0 (fx+ w 1))) ((fx>= w 6)) (run-2cb!) (run-1cb!))
                  (let ((t-2cb '()) (t-1cb '()))
                    (do ((i 0 (fx+ i 1))) ((fx>= i 24))
                      (if (fx= (fxand i 1) 0)
                        (begin
                          (let ((t0 (host-clock-now-s))) (run-2cb!) (set! t-2cb (cons (* (- (host-clock-now-s) t0) 1e6) t-2cb)))
                          (let ((t0 (host-clock-now-s))) (run-1cb!) (set! t-1cb (cons (* (- (host-clock-now-s) t0) 1e6) t-1cb))))
                        (begin
                          (let ((t0 (host-clock-now-s))) (run-1cb!) (set! t-1cb (cons (* (- (host-clock-now-s) t0) 1e6) t-1cb)))
                          (let ((t0 (host-clock-now-s))) (run-2cb!) (set! t-2cb (cons (* (- (host-clock-now-s) t0) 1e6) t-2cb))))))
                    (let* ((m-2cb (%median-f64 t-2cb))
                           (m-1cb (%median-f64 t-1cb))
                           (sp    (fl/ m-2cb (flmax 1.0 m-1cb))))
                      (displayln "[G1b-12L-OPENSPAN-SNAP-COMMIT] 2-CB=" (round m-2cb) "us -> 1-CB="
                                 (round m-1cb) "us (" (/ (round (* sp 100.0)) 100.0) "x)")
                      (check (fl> sp 1.10) => #t))))
                (gpu-prog-close! mg-pr)))
            (gpu-prog-close! mg)))))

    ;; G2: Wave-0 MIMO Prefix Broadcast Fusion (`2 CB -> 1 CB`) & Lane `K-1` Pruning
    (test-case "G2: Live Metal 3 K=4 Wave-0 MIMO Broadcast Fusion (0-ULP, Lane K-1 Prune & A/B)"
      (let* ((K 4) (n-gdn 8) (esz 65536) (H 2048)
             (mg (gpu-prog-create #f 128)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((add-w! bind-ws!) (%make-weight-writer)))
          (let* ((sp-w  (add-w! (make-f32vector H 1.0)))
                 (w-nrm (car (bind-ws! mg (list sp-w))))
                 (b-in  (mg-alloc-scratch! mg (fx* K H 4)))
                 (b-out (mg-alloc-scratch! mg (fx* K H 4))))
            (do ((l 0 (fx+ l 1))) ((fx>= l 8))
              (mg-emit! mg +mg-op-rmsnorm+ (list b-in b-out) (list w-nrm) (list H) (list 1e-6)))
            (let* ((nops (gpu-prog-op-count mg))
                   (enc  (new-graph-tape-encoder
                           nops (lambda (i o) (gpu-prog-read-op mg i o))
                           (lambda (ls fn sk ht tt hb b64) (gpu-prog-resolve-pso! mg ls fn sk ht tt hb b64))
                           (lambda (tp nd mr) (gpu-prog-submit-tape! mg tp nd mr))
                           (lambda (ws4) (gpu-prog-wave-state! mg ws4))))
                   (mk-ents (lambda (storage)
                              (let lp ((l 0) (acc '()))
                                (if (fx>= l n-gdn) (reverse acc)
                                  (let ((lh (gpu-prog-alloc-raw-buf! mg esz storage))
                                        (bh (gpu-prog-alloc-raw-buf! mg (fx* K esz) storage)))
                                    (lp (fx+ l 1) (cons (vector lh bh esz) acc)))))))
                   (ents-sh (mk-ents 0))
                   (ents-pr (mk-ents 1))
                   (bank-sh (vector K -1 -1 #f #f ents-sh (fx* K n-gdn esz) -1 #f))
                   (bank-pr (vector K -1 -1 #f #f ents-pr (fx* K n-gdn esz) -1 #f))
                   (in-f    (%fill-f32-pattern (fx* K H) 77 0.25))
                   (zero-bk (make-u8vector (fx* K esz) 0)))
              (gpu-prog-write-f32! mg b-in 0 in-f (fx* K H))
              (let lp ((xs ents-sh) (l 0))
                (when (pair? xs)
                  (gpu-prog-write-u8! mg (vector-ref (car xs) 0) 0 (%fill-u8-pattern esz (fx+ l 15)) esz)
                  (lp (cdr xs) (fx+ l 1))))
              ;; 1. Verify `%mimo-gdn-bank-make-broadcast-entries`, `K-1` pruning, and silicon-calibrated `<= 8` blit gate!
              (let ((b-all (%mimo-gdn-bank-make-broadcast-entries bank-sh K))
                    (b-km1 (%mimo-gdn-bank-make-broadcast-entries bank-sh (fx- K 1))))
                (check (length b-all) => (fx* K n-gdn))
                (check (length b-km1) => (fx* (fx- K 1) n-gdn))
                (check (%mimo-gdn-bank-w0-fuse-admissible? bank-sh 1) => #t)
                (check (%mimo-gdn-bank-w0-fuse-admissible? bank-sh 2) => #f)
                (check (%mimo-gdn-bank-w0-fuse-admissible? bank-sh 4) => #f)
                ;; Confirm no entry targets lane `K-1` in `b-km1`!
                (for-each (lambda (e) (check (fx< (vector-ref e 3) (fx- K 1)) => #t)) b-km1))
              ;; 2. Verify literal `0-ULP` parity between 2-CB (`broadcast-prefix!` + compute) and 1-CB fused!
              (for-each (lambda (e) (gpu-prog-write-u8! mg (vector-ref e 1) 0 zero-bk (fx* K esz))) ents-sh)
              (%mimo-gdn-bank-broadcast-prefix! mg bank-sh K)
              (check (mimo-submit-fused-compute-and-blits! mg enc 0 nops K 0 0 '() '() '() '()) => #t)
              (let ((ref-out (make-u8vector (fx* K H 4) 0))
                    (ref-bks (map (lambda (e) (let ((u (make-u8vector (fx* K esz) 0)))
                                                (gpu-prog-read-u8! mg (vector-ref e 1) 0 u (fx* K esz)) u))
                                  ents-sh)))
                (gpu-prog-read-u8! mg b-out 0 ref-out (fx* K H 4))
                (for-each (lambda (e) (gpu-prog-write-u8! mg (vector-ref e 1) 0 zero-bk (fx* K esz))) ents-sh)
                (let ((pre (%mimo-gdn-bank-make-broadcast-entries bank-sh K)))
                  (check (mimo-submit-fused-compute-and-blits! mg enc 0 nops K 0 0 pre '() '() '()) => #t))
                (let ((got-out (make-u8vector (fx* K H 4) 0))
                      (got-bks (map (lambda (e) (let ((u (make-u8vector (fx* K esz) 0)))
                                                  (gpu-prog-read-u8! mg (vector-ref e 1) 0 u (fx* K esz)) u))
                                    ents-sh)))
                  (gpu-prog-read-u8! mg b-out 0 got-out (fx* K H 4))
                  (check (%u8-bit-equal? ref-out got-out (fx* K H 4)) => #t)
                  (for-each (lambda (r g) (check (%u8-bit-equal? r g (fx* K esz)) => #t)) ref-bks got-bks)))
              ;; 3. Fail-closed under `range-submit-hook`
              (let ((hk-hits 0) (pre (%mimo-gdn-bank-make-broadcast-entries bank-sh K)))
                (graph-tape-set-range-submit-hook! enc
                  (lambda (e os oe bw p0 rl ak)
                    (set! hk-hits (fx+ hk-hits 1))
                    (let-values (((u nd _sr) (graph-tape-compile-or-patch-range! e os oe bw p0 (not (fx= rl 0)) ak)))
                      (gpu-prog-submit-tape! mg u nd 0))))
                (check (mimo-submit-fused-compute-and-blits! mg enc 0 nops K 0 0 pre '() '() '()) => #t)
                (graph-tape-clear-range-submit-hook! enc)
                (check hk-hits => 1))
              ;; 4. Warm interleaved A/B on `Private` (`storage = 1`) bank within admitted `<= 8`-blit envelope (`K=1`, 4x burst: `8-CB -> 4-CB`)
              (let* ((k-fuse 1)
                     (pre-pr (%mimo-gdn-bank-make-broadcast-entries bank-pr k-fuse))
                     (run-8cb! (lambda ()
                                 (do ((r 0 (fx+ r 1))) ((fx>= r 4))
                                   (%mimo-gdn-bank-broadcast-prefix! mg bank-pr k-fuse)
                                   (mimo-submit-fused-compute-and-blits! mg enc 0 nops k-fuse 0 0 '() '() '() '()))))
                     (run-4cb! (lambda ()
                                 (do ((r 0 (fx+ r 1))) ((fx>= r 4))
                                   (mimo-submit-fused-compute-and-blits! mg enc 0 nops k-fuse 0 0 pre-pr '() '() '())))))
                (do ((w 0 (fx+ w 1))) ((fx>= w 5)) (run-8cb!) (run-4cb!))
                (let ((t-8 '()) (t-4 '()))
                  (do ((i 0 (fx+ i 1))) ((fx>= i 16))
                    (if (fx= (fxand i 1) 0)
                      (begin
                        (let ((t0 (host-clock-now-s))) (run-8cb!) (set! t-8 (cons (* (- (host-clock-now-s) t0) 1e6) t-8)))
                        (let ((t0 (host-clock-now-s))) (run-4cb!) (set! t-4 (cons (* (- (host-clock-now-s) t0) 1e6) t-4))))
                      (begin
                        (let ((t0 (host-clock-now-s))) (run-4cb!) (set! t-4 (cons (* (- (host-clock-now-s) t0) 1e6) t-4)))
                        (let ((t0 (host-clock-now-s))) (run-8cb!) (set! t-8 (cons (* (- (host-clock-now-s) t0) 1e6) t-8))))))
                  (let* ((m8 (%median-f64 t-8))
                         (m4 (%median-f64 t-4))
                         (sp (fl/ m8 (flmax 1.0 m4))))
                    (displayln "[G2-MIMO-WAVE0-BCAST-K1-4X] 8-CB=" (round m8) "us -> 4-CB="
                               (round m4) "us (" (/ (round (* sp 100.0)) 100.0) "x)")
                    (check (fl>= sp 1.0) => #t))))
              (gpu-prog-close! mg))))))

    ;; G3: Over-RAM Boot-Time `sb-cache` Prewarm & `stage-slot 0 -> 1` Clone Parity
    (test-case "G3a: 30L Over-RAM Fused-GU Boot Prewarm (0 GPU Submits, Slot 0/1 & >=10x Turn-1)"
      (let* ((nl 30) (mg (gpu-prog-create #f 128)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((enc lvec nops pso b-x wbuf _rb0 _rb1 get-sub-cnt _drain)
                      (%make-synth-30l-overram-env mg nl)))
          (let* ((lends (let ((v (make-s32vector nl 0)))
                          (do ((l 0 (fx+ l 1))) ((fx>= l nl) v) (s32vector-set! v l (fx* (fx+ l 1) 5)))))
                 (tbl (make-expert-slab-ind-table
                        nl 8 2 4 64 b-x -1 lends
                        (make-s32vector nl pso) (make-s32vector nl pso)
                        (make-s32vector nl wbuf) (make-s32vector nl wbuf) (make-s32vector nl wbuf)
                        (make-vector nl '#s32()) (gpu-prog-alloc-raw-buf! mg 16 0)
                        (make-u32vector 1 0) (make-u32vector 1 0) (make-u32vector 16 0)
                        (make-u8vector (fx* 64 +dev-disp-bytes+) 0) 64
                        (make-hash-table) #f -1
                        0 0 0 0 0 0 0 -1 #f #f
                        #f 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1)
                        0 0 (make-u32vector 2 0) 0 0 0 0 0 0))
                 (f0 (lambda (v) (vector-ref v 0))) (f1 (lambda (v) (vector-ref v 1)))
                 (f2 (lambda (v) (vector-ref v 2))) (f3 (lambda (v) (vector-ref v 3)))
                 (f4 (lambda (v) (vector-ref v 4))) (f5 (lambda (v) (vector-ref v 5)))
                 (f6 (lambda (v) (vector-ref v 6))) (f7 (lambda (v) (vector-ref v 7)))
                 (f8 (lambda (v) (vector-ref v 8))) (f9 (lambda (v) (vector-ref v 9)))
                 (f10 (lambda (v) (vector-ref v 10))) (f11 (lambda (v) (vector-ref v 11)))
                 (f12 (lambda (v) (vector-ref v 12))))
            ;; 1. Measure cold Wave-0 compile latency first, then clear `sb-cache`
            (gpu-prog-set-stage-slot! mg 0)
            (let* ((t0 (host-clock-now-s))
                   (w-cold (expert-slab-ind-prewarm-sb-cache!
                             tbl mg enc lvec '(1) 0 nops 0 #t 0 65536 65536 #f
                             f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12))
                   (cold-us (* (- (host-clock-now-s) t0) 1e6)))
              (check w-cold => 2)
              ;; ZERO GPU submissions during compile-only prewarm!
              (check (get-sub-cnt) => 0)
              ;; Verify both slot-0 and slot-1 entries are cached and slot-1 clone counter incremented!
              (check (cdr (assq 'ind-sb-slot-clones (expert-slab-ind-stats tbl))) => 1)
              ;; 2. Prewarm `(1 2)` cleanly from empty cache and verify Turn-1 Wave-0 & Wave-1 hit cache!
              (hash-clear! (expert-slab-ind-table-sb-cache tbl))
              (let ((w2 (expert-slab-ind-prewarm-sb-cache!
                          tbl mg enc lvec '(1 2) 0 nops 0 #t 0 65536 65536 #f
                          f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12)))
                (check w2 => 4)
                (check (get-sub-cnt) => 0)
                (let ((cm-before (graph-tape-encoder-cache-misses enc))
                      (t1 (host-clock-now-s)))
                  (gpu-prog-set-stage-slot! mg 0)
                  (check (expert-slab-ind-prewarm-sb-cache!
                           tbl mg enc lvec '(1) 0 nops 0 #t 0 65536 65536 #f
                           f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12) => 2)
                  (let* ((warm-us (* (- (host-clock-now-s) t1) 1e6))
                         (sp      (fl/ cold-us (flmax 1.0 warm-us))))
                    (check (graph-tape-encoder-cache-misses enc) => cm-before)
                    (displayln "[G3a-30L-FUSED-PREWARM] cold=" (round cold-us) "us -> prewarmed-hit="
                               (round warm-us) "us (" (/ (round (* sp 100.0)) 100.0) "x, 0 GPU submits)")
                    (check (fl> sp 10.0) => #t)))))
            (gpu-prog-close! mg)))))

    (test-case "G3b: 30L Over-RAM Split-Ind Boot Prewarm (0 GPU Submits, Slot 0/1 & >=10x Turn-1)"
      (let* ((nl 30) (mg (gpu-prog-create #f 128)))
        (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
        (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
        (let-values (((enc lvec nops pso b-x wbuf _rb0 _rb1 get-sub-cnt _drain)
                      (%make-synth-30l-overram-env mg nl)))
          (let* ((z    (make-s32vector nl pso))
                 (m    (gpu-prog-alloc-raw-buf! mg 4 0))
                 (sx   (gpu-prog-alloc-raw-buf! mg (fx* nl 4096) 0))
                 (gb   (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                 (ub   (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                 (db   (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 64 0)))
                 (wb   (make-s32vector nl (gpu-prog-alloc-raw-buf! mg 256 0)))
                 (ends (let ((v (make-s32vector nl 0)))
                         (do ((l 0 (fx+ l 1))) ((fx>= l nl) v) (s32vector-set! v l (fx* (fx+ l 1) 5)))))
                 (tbl  (make-expert-slab-split-ind-table
                         nl 8 2 8 #f #t #t b-x 256 8 sx
                         (make-s32vector nl -1) ends z z
                         -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1
                         gb ub db wb (make-vector nl (make-s32vector 8 -1))
                         m (make-u32vector 1 0) (make-u32vector 1 0)
                         (make-u8vector (fx* 512 +dev-disp-bytes+) 0) 512 (make-hash-table) #f -1
                         0 0 0 0 0 0 3 0 0 -1
                         #f 0 0 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0)
                         #f -1 -1 (make-s32vector nl -1) (make-s32vector nl 64) (make-s32vector nl -1) -1 -1 0 0 0
                         #f -1 -1 -1 -1 0
                         #f -1 (make-s32vector nl -1) (make-s32vector nl -1)
                         #f (make-s32vector nl -1) (make-s32vector nl -1)
                         -1 -1 0 0 0 0 0 0 #f))
                 (f0 (lambda (v) (vector-ref v 0))) (f1 (lambda (v) (vector-ref v 1)))
                 (f2 (lambda (v) (vector-ref v 2))) (f3 (lambda (v) (vector-ref v 3)))
                 (f4 (lambda (v) (vector-ref v 4))) (f5 (lambda (v) (vector-ref v 5)))
                 (f6 (lambda (v) (vector-ref v 6))) (f7 (lambda (v) (vector-ref v 7)))
                 (f8 (lambda (v) (vector-ref v 8))) (f9 (lambda (v) (vector-ref v 9)))
                 (f10 (lambda (v) (vector-ref v 10))) (f11 (lambda (v) (vector-ref v 11)))
                 (f12 (lambda (v) (vector-ref v 12))))
            (gpu-prog-set-stage-slot! mg 0)
            (let* ((t0 (host-clock-now-s))
                   (w-cold (expert-slab-split-ind-prewarm-sb-cache!
                             tbl mg enc lvec '(1) 0 nops 0 #t 0 65536 65536 1
                             f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12))
                   (cold-us (* (- (host-clock-now-s) t0) 1e6)))
              (check w-cold => 2)
              (check (get-sub-cnt) => 0)
              (check (cdr (assq 'split-ind-sb-slot-clones (expert-slab-split-ind-stats tbl))) => 1)
              (let ((cm-before (graph-tape-encoder-cache-misses enc))
                    (t1 (host-clock-now-s)))
                (check (expert-slab-split-ind-prewarm-sb-cache!
                         tbl mg enc lvec '(1) 0 nops 0 #t 0 65536 65536 1
                         f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12) => 2)
                (let* ((warm-us (* (- (host-clock-now-s) t1) 1e6))
                       (sp      (fl/ cold-us (flmax 1.0 warm-us))))
                  (check (graph-tape-encoder-cache-misses enc) => cm-before)
                  (displayln "[G3b-30L-SPLIT-PREWARM] cold=" (round cold-us) "us -> prewarmed-hit="
                             (round warm-us) "us (" (/ (round (* sp 100.0)) 100.0) "x, 0 GPU submits)")
                  (check (fl> sp 10.0) => #t))))
            (gpu-prog-close! mg)))))

    ;; G4: Simultaneous Vyzo `26.02` Modular Split Parity
    (test-case "G4: Vyzo 26.02 Split Parity (tier-dram-bank & epistemic-collapse/engine)"
      ;; 1. `tier-dram-bank` + `tier-dram-bank-policy`
      (check (emmu-dram-slice-state-active? 1) => #t)
      (check (emmu-dram-slice-state-active? 4) => #t)
      (check (emmu-dram-slice-state-active? 0) => #f)
      (check (emmu-dram-slice-ownership-exclusive? 1 1) => #f)
      (check (emmu-dram-slice-ownership-exclusive? 1 0) => #t)
      (check (emmu-dram-slice-can-begin-offload? #f 0 0) => #t)
      (check (emmu-dram-slice-can-begin-offload? #t 0 0) => #f)
      (check (emmu-dram-slice-can-begin-offload? #f 0 1) => #f)
      (check (emmu-dram-slice-can-begin-restore? #f 0 0) => #t)
      (check (emmu-dram-slice-can-begin-restore? #f 1 0) => #f)
      (check (emmu-dram-slice-cursor-advance 2 5 6) => 6)
      (check (emmu-dram-slice-cursor-advance 2 3 10) => 5)
      (check (not (eq? EmmuKvTierDramBankEngine. #f)) => #t)
      ;; 2. `epistemic-collapse/engine` + `engine-strategies`
      (let ((keys (registered-decode-strategies)))
        (check (pair? keys) => #t)
        (for-each (lambda (nm) (check (not (eq? (resolve-decode-strategy nm) #f)) => #t)) keys))
      (check (clamp-gamma 8 15 10 128) => 8)
      (check (clamp-gamma 20 15 10 128) => 15)
      (check (clamp-gamma 8 15 125 128) => 1)
      (check (clamp-gamma 8 15 127 128) => 0)
      (check (next-governor-gamma 2 4 4 15) => 4)
      (check (next-governor-gamma 4 1 4 15) => 1)
      (check (next-governor-gamma 4 3 4 15) => 5))))
