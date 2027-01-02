;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Pure PBT Suite for:
;;;   1. Universal Over-RAM 1-CB Superblock `Concurrent-DAG` Unification across ALL 4 Modes
;;;      (`use-gg? x use-ig?`), cross-layer `al-post(prev-li)` anti-hoist gate safety,
;;;      and unified `10%` profitability adoption on post-superstage-fusion superblocks
;;;   2. Zero-Cold-Miss `Concurrent-DAG` Prewarm (`+0` cold `conc-compiles` on Wave 0),
;;;      O(1) `stage-slot = 0 -> 1` Clone Propagation (`graph-tape-clone-template-with-dag!`),
;;;      and Gambit SMP `ws-steal-pool` Parallel vs Serial Bit-Exact Template Parity
;;;   3. Live Apple Silicon Metal 3 Execution (`0-ULP` Parity + Warm Interleaved A/B Benchmark
;;;      for Concurrent-DAG vs Serial & Prewarmed vs Cold Wave 0 Compile Latency)
;;;   4. Vyzo `26.02` Split Parity Checks (`quant-dequant`, `full-rt-rpc`, `dflash-block-drafter`)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? pack-gpu-dispatch-256b! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node dag-node-reads dag-node-writes dag-node-hard-fence?
                 dag-tape-concurrent? dag-compile-segmented-concurrent-template!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/quant-dequant
                 emit-quant-dequant-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 GraphKernelPipelineBase. kmsl-required-batch-symbols kmsl-symbol-seal-admissible?)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 gpu-program-moe-buckets-buf gpu-program-moe-buckets-buf-set!
                 gpu-program-moe-tmp-buf gpu-program-moe-tmp-buf-set!
                 gpu-program-moe-tmp-bytes gpu-program-moe-tmp-bytes-set!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-disp-indirect+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
                 compiled-tape-template? compiled-tape-template-tape-u8
                 compiled-tape-template-n-dispatches
                 compiled-tape-template-pos0-offs compiled-tape-template-pos0p1-offs
                 compiled-tape-template-batch-quads)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-tape-core
                 graph-tape-dag-lookup graph-tape-conc-tpl-lookup)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-encoder-tape-cache
                 graph-tape-compile-or-patch-range!
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-submit-range-raw!
                 graph-tape-clone-template-with-dag!
                 graph-tape-dag-stats
                 graph-tape-dag-reset-stats!
                 *graph-tape-enable-concurrent-dag*
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
                 superstage-fusion-bank-discover!)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 create-c4-rewriter-stack
                 c4-rewriter-stack-attach-superstage!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind-core
                 make-expert-slab-split-ind-table
                 expert-slab-split-ind-table-conc-dag-tapes
                 expert-slab-split-ind-table-conc-dag-bars-saved)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind-assemble
                 %assemble-sb-core!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 DFlashBlockDrafter.
                 dflash-engine-peek-frontier-anchors
                 dflash-engine-prefetch-hit?))

(export overram-1cb-dag-prewarm-and-slot-clone-pbt-test)

(def (%f32-bits (x : :flonum)) => :fixnum
  (cond
    ((fl= x 0.0)        0)
    ((fl= x 1.0)        #x3F800000)
    ((fl= x 0.5)        #x3F000000)
    ((fl= x 0.0625)     #x3D800000)
    ((fl= x 10000000.0) #x4B189680)
    (else               #x358637BD)))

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

;; Build a synthetic multi-layer HC-4stream (Qwen4) graph with PLE + Q/K/V + GDN + MoE + shexp.
;; Returns `(values ops-vec layer-meta-vec)` where each layer-meta is
;; `(vector li gu-op merge-lo b-hm b-ids b-w b-act b-ym H ffe E K act end-op)`.
(def (%build-hc4-graph (n-layers : :fixnum))
  (let* ((H 2048) (ns 4) (CH (* H ns)) (lr 64) (dil 4)
         (E 64) (K 8) (ffe 512) (sh-ffn 512)
         (nq 16) (nkv 2) (hd 256) (qd (* nq hd)) (kvd (* nkv hd))
         (eps (%f32-bits 1e-6)) (rbase (%f32-bits 10000000.0)) (sc (%f32-bits 0.0625))
         (b-h4 10) (b-hh 11) (b-act 12) (b-alp 13) (b-x 14) (b-y 15)
         (b-ple-e 16) (b-ple-k 17) (b-ple-v 18) (b-ple-h 19)
         (b-qg 20) (b-k 21) (b-v 22) (b-ao 23)
         (b-ids 24) (b-tw 25) (b-shg 26) (b-mact 27) (b-shact 28)
         (b-log 29) (b-bv 30) (b-bi 31) (b-ot 32) (b-ov 33)
         (ops '()) (lmetas (make-vector n-layers #f))
         (emit! (lambda (op)
                  (let ((idx (length ops)))
                    (set! ops (cons op ops))
                    idx))))
    (emit! (%mk-op 0 (list b-h4) '(0) (list H ns) (list (%f32-bits 1.0))))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let ((w0 (fx+ 10 (fx* l 40)))
            (kvk (fx+ 50 (fx* l 2)))
            (kvv (fx+ 51 (fx* l 2))))
        (emit! (%mk-op 4  (list b-ple-e b-ple-k) (list (fx+ w0 0)) (list CH H 0 0) '()))
        (emit! (%mk-op 4  (list b-ple-e b-ple-v) (list (fx+ w0 1)) (list H H 0 0) '()))
        (emit! (%mk-op 16 (list b-h4 b-ple-k b-ple-v b-ple-h)
                       (list (fx+ w0 2) (fx+ w0 3) (fx+ w0 4) (fx+ w0 5))
                       (list H ns dil) (list eps)))
        (emit! (%mk-op 12 (list b-h4 b-hh) (list (fx+ w0 6)) (list H ns) (list eps)))
        (emit! (%mk-op 13 (list b-hh b-act b-alp) (list (fx+ w0 7)) (list (fx+ lr ns) CH lr) (list (%f32-bits 0.5))))
        (emit! (%mk-op 14 (list b-act b-hh b-x) (list (fx+ w0 8)) (list H lr ns) '()))
        ;; Q || K || V parallel projections
        (emit! (%mk-op 4  (list b-x b-qg) (list (fx+ w0 9))  (list (* 2 qd) H 0 0) '()))
        (emit! (%mk-op 4  (list b-x b-k)  (list (fx+ w0 10)) (list kvd H 0 0) '()))
        (emit! (%mk-op 4  (list b-x b-v)  (list (fx+ w0 11)) (list kvd H 0 0) '()))
        (emit! (%mk-op 6  (list b-qg b-k b-v kvk kvv) (list (fx+ w0 12) (fx+ w0 13) #xFFFFFFFF)
                       (list nq nkv hd 64 0 21) (list rbase eps)))
        (emit! (%mk-op 7  (list b-qg kvk kvv b-ao) '() (list nq nkv hd 0 1) (list sc)))
        (emit! (%mk-op 4  (list b-ao b-y) (list (fx+ w0 14)) (list H qd 0 0) '()))
        (emit! (%mk-op 15 (list b-h4 b-y b-alp) '() (list H ns) '()))
        (emit! (%mk-op 12 (list b-h4 b-hh) (list (fx+ w0 15)) (list H ns) (list eps)))
        (emit! (%mk-op 13 (list b-hh b-act b-alp) (list (fx+ w0 16)) (list (fx+ lr ns) CH lr) (list (%f32-bits 0.5))))
        (emit! (%mk-op 14 (list b-act b-hh b-x) (list (fx+ w0 17)) (list H lr ns) '()))
        (emit! (%mk-op 8  (list b-x b-ids b-tw b-shg) (list (fx+ w0 18) #xFFFFFFFF #xFFFFFFFF (fx+ w0 19))
                       (list H E K 4) (list eps)))
        (emit! (%mk-op 5  (list b-x b-shact) (list (fx+ w0 20) (fx+ w0 21)) (list sh-ffn H 1) '()))
        (let* ((gu-op (emit! (%mk-op 9  (list b-x b-ids b-mact) (list (fx+ w0 22) (fx+ w0 23)) (list H ffe K 1) '())))
               (_dn   (emit! (%mk-op 10 (list b-mact b-ids b-tw b-y) (list (fx+ w0 24)) (list H ffe K) '())))
               (mlo   (emit! (%mk-op 11 (list b-shact b-shg b-y) (list (fx+ w0 25)) (list H sh-ffn) '())))
               (end-o (fx+ (emit! (%mk-op 15 (list b-h4 b-y b-alp) '() (list H ns) '())) 1)))
          (vector-set! lmetas l (vector l gu-op mlo b-x b-ids b-tw b-mact b-y H ffe E K 1 end-o)))))
    (emit! (%mk-op 12 (list b-h4 b-hh) '(990) (list H ns) (list eps)))
    (emit! (%mk-op 13 (list b-hh b-act b-alp) '(991) (list (fx+ lr ns) CH lr) (list (%f32-bits 0.5))))
    (emit! (%mk-op 14 (list b-act b-hh b-x) '(992) (list H lr ns) '()))
    (emit! (%mk-op 20 (list b-x b-log b-bv b-bi b-ot b-ov) '(993) (list 32768 H) (list (%f32-bits 0.0))))
    (values (list->vector (reverse ops)) lmetas)))

(def (%make-synth-encoder ops (tok-slot 1) (plan-slot 2) (mtmp-slot 3) (oopp-slot 8))
  (let* ((nops  (vector-length ops))
         (pso-ht (make-hash-table))
         (next-p 100)
         (rb     (vector tok-slot plan-slot 4 mtmp-slot 5 6 7 '() oopp-slot))
         (subs   '())
         (enc    (new-graph-tape-encoder
                   nops
                   (lambda (idx out)
                     (let ((src (vector-ref ops idx)))
                       (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
                         (u32vector-set! out k (u32vector-ref src k)))))
                   (lambda (lib fn sk ht tt hb b64)
                     (let ((k (list lib fn sk ht tt hb b64)))
                       (or (hash-get pso-ht k)
                           (let ((id next-p))
                             (set! next-p (fx+ next-p 1))
                             (hash-put! pso-ht k id)
                             id))))
                   (lambda (tape nd mr)
                     (set! subs (cons (vector tape nd mr) subs))
                     0)
                   (lambda (ws4)
                     (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0)
                     (u32vector-set! ws4 2 0) (u32vector-set! ws4 3 0))
                   DispatchPolicy.
                   (lambda () rb)))
         (stk    (create-c4-rewriter-stack)))
    (c4-rewriter-stack-attach-superstage! stk enc)
    (values enc (lambda () subs) (lambda () (set! subs '())))))

(def (%make-split-ind-tbl (n-layers : :fixnum) (lmetas : :vector) (gg-ready? : :boolean) (ig-ready? : :boolean) (cmp-ready? : :boolean))
  (let ((entries (make-s32vector n-layers 0))
        (ends    (make-s32vector n-layers 0))
        (p-gu    (make-s32vector n-layers 500))
        (p-dn    (make-s32vector n-layers 501))
        (p-guc   (make-s32vector n-layers 502))
        (p-dnc   (make-s32vector n-layers 503))
        (p-gugg  (make-s32vector n-layers 504))
        (tg-gugg (make-s32vector n-layers 128))
        (p-dngg  (make-s32vector n-layers 505))
        (gbufs   (make-s32vector n-layers 200))
        (ubufs   (make-s32vector n-layers 201))
        (dbufs   (make-s32vector n-layers 202))
        (wbufs   (make-s32vector n-layers 203)))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let ((lm (vector-ref lmetas l)))
        (s32vector-set! entries l (fx- (vector-ref lm 1) 2))
        (s32vector-set! ends    l (vector-ref lm 13))
        (s32vector-set! gbufs   l (fx+ 200 (fx* l 4)))
        (s32vector-set! ubufs   l (fx+ 201 (fx* l 4)))
        (s32vector-set! dbufs   l (fx+ 202 (fx* l 4)))
        (s32vector-set! wbufs   l (fx+ 203 (fx* l 4)))))
    (make-expert-slab-split-ind-table
      n-layers 64 8 32 #f #f #f
      10 (* 2048 4 4) 64 400
      entries ends p-gu p-dn
      -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1
      gbufs ubufs dbufs wbufs
      (make-vector n-layers #f) 401
      (make-u32vector 4 0) (make-u32vector 4 0)
      (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
      (make-hash-table) #f 0
      0 0 0 0 0 0 0 0 0 -1
      #f 0 0 0 0 0 0 0 (make-s32vector 1 -1) (make-s32vector 1 -1) 0 0 (make-u32vector 2 0)
      gg-ready? 601 602 p-gugg tg-gugg p-dngg 402 403
      0 0 0
      ig-ready? 603 604 404 405 0
      cmp-ready? 605 p-guc p-dnc #f p-guc p-dnc 406 407 0 0 0 0
      0 0 #f)))

(def overram-1cb-dag-prewarm-and-slot-clone-pbt-test
  (test-suite "overram-1cb-dag-prewarm-and-slot-clone-pbt-test"

    ;; G1: Universal Over-RAM 1-CB Superblock Concurrent-DAG across ALL 4 modes
    ;; (`use-gg? x use-ig?`), cross-layer anti-hoist gate safety, and `10%` profitability
    (test-case "G1: Over-RAM 1-CB Superblock Concurrent-DAG across all 4 modes + anti-hoist safety"
      (let-values (((ops lmetas) (%build-hc4-graph 4)))
        (let-values (((enc _get-subs _clr) (%make-synth-encoder ops)))
          (let* ((prog (gpu-prog-create #f 4096))
                 (nops (vector-length ops))
                 (lm0  (lambda (v) (vector-ref v 0)))  (lm1  (lambda (v) (vector-ref v 1)))
                 (lm2  (lambda (v) (vector-ref v 2)))  (lm3  (lambda (v) (vector-ref v 3)))
                 (lm4  (lambda (v) (vector-ref v 4)))  (lm5  (lambda (v) (vector-ref v 5)))
                 (lm6  (lambda (v) (vector-ref v 6)))  (lm7  (lambda (v) (vector-ref v 7)))
                 (lm8  (lambda (v) (vector-ref v 8)))  (lm9  (lambda (v) (vector-ref v 9)))
                 (lm10 (lambda (v) (vector-ref v 10))) (lm11 (lambda (v) (vector-ref v 11)))
                 (lm12 (lambda (v) (vector-ref v 12))))
            (set! (gpu-program-moe-buckets-buf prog) 410)
            (set! (gpu-program-moe-tmp-buf prog) 411)
            (set! (gpu-program-moe-tmp-bytes prog) (* 64 8 2048 4))
            (try
              ;; Mode 1: `use-gg? = #t, use-ig? = #t` (`B = 16` Grouped-GEMM Over-RAM prefill/verify)
              (let ((tbl1 (%make-split-ind-tbl 4 lmetas #t #t #f)))
                (let-values (((ok? tape nd _p0 _p1 ok-t? sd-v fl-v use-gg? src-u32 conc? ig-gg?)
                              (%assemble-sb-core! tbl1 prog enc lmetas 0 3 16 0 nops 12 #t 0
                                                  65536 65536 8 1 #t
                                                  lm0 lm1 lm2 lm3 lm4 lm5 lm6 lm7 lm8 lm9 lm10 lm11 lm12)))
                  (check ok? => #t)
                  (check ok-t? => #t)
                  (check use-gg? => #t)
                  (check ig-gg? => #t)
                  (check conc? => #t)
                  (check (dag-tape-concurrent? tape nd) => #t)
                  (check (> (expert-slab-split-ind-table-conc-dag-bars-saved tbl1) 0) => #t)
                  (check (u32vector? src-u32) => #t)
                  ;; Verify all 4 `fl-v` offsets point to `coal-1cb` (`pso == 601`) after DAG reordering
                  (check (u32vector-length fl-v) => 4)
                  (do ((j 0 (fx+ j 1))) ((fx>= j 4))
                    (let ((bo (u32vector-ref fl-v j)))
                      (check (u8-ref-u32-le tape (fx+ bo 4)) => 601)))
                  ;; Verify `p-ag` (`pso == 604`) ordering: 4 `p-ag` records strictly monotonic,
                  ;; and `gu-gg` (504) / `dn-gg` (505) stay indirect on `h-bkt` (410),
                  ;; while `redk-renorm` (602) is converted to indirect on `h-alive` (405) AFTER its `p-ag`!
                  (let ((pag-recs '()) (redk-recs '()) (gugg-recs '()))
                    (do ((r 0 (fx+ r 1))) ((fx>= r nd))
                      (let* ((bo   (fx* r +dev-disp-bytes+))
                             (kind (u8-ref-u32-le tape bo))
                             (pso  (u8-ref-u32-le tape (fx+ bo 4)))
                             (ibuf (u8-ref-u32-le tape (fx+ bo 32))))
                        (cond
                          ((fx= pso 604) (set! pag-recs (cons r pag-recs)))
                          ((fx= pso 504)
                           (check kind => +dev-disp-indirect+)
                           (check ibuf => 410)
                           (set! gugg-recs (cons r gugg-recs)))
                          ((fx= pso 602)
                           (check kind => +dev-disp-indirect+)
                           (check ibuf => 405)
                           (set! redk-recs (cons r redk-recs))))))
                    (let ((pags  (reverse pag-recs))
                          (redks (reverse redk-recs))
                          (guggs (reverse gugg-recs)))
                      (check (length pags) => 4)
                      (check (length guggs) => 4)
                      (check (length redks) => 4)
                      ;; Every layer's `gu-gg` and `redk-renorm` strictly follow its own `p-ag`,
                      ;; and every layer `l > 0`'s `p-ag(l)` strictly follows layer `l-1`'s `redk(l-1)`!
                      (do ((l 0 (fx+ l 1))) ((fx>= l 4))
                        (check (> (list-ref guggs l) (list-ref pags l)) => #t)
                        (check (> (list-ref redks l) (list-ref guggs l)) => #t)
                        (when (fx> l 0)
                          (check (> (list-ref pags l) (list-ref redks (fx- l 1))) => #t)))))))

              ;; Mode 2: `use-gg? = #t, use-ig? = #f` (`B = 32` fail-closed Grouped-GEMM)
              (let ((tbl2 (%make-split-ind-tbl 4 lmetas #t #f #f)))
                (let-values (((ok? tape nd _p0 _p1 ok-t? _sd fl-v use-gg? _su conc? _ig)
                              (%assemble-sb-core! tbl2 prog enc lmetas 0 3 32 0 nops 12 #t 0
                                                  65536 65536 8 1 #f
                                                  lm0 lm1 lm2 lm3 lm4 lm5 lm6 lm7 lm8 lm9 lm10 lm11 lm12)))
                  (check ok? => #t)
                  (check ok-t? => #t)
                  (check use-gg? => #t)
                  (check conc? => #t)
                  (check (dag-tape-concurrent? tape nd) => #t)
                  (check (> (expert-slab-split-ind-table-conc-dag-bars-saved tbl2) 0) => #t)
                  (check (u32vector-length fl-v) => 4)))

              ;; Mode 3: `use-gg? = #f, use-ig? = #t, use-cmp? = #t` (`B = 4` compact post-fusion)
              (let ((tbl3 (%make-split-ind-tbl 4 lmetas #f #t #t)))
                (let-values (((ok? tape nd _p0 _p1 ok-t? _sd _fl use-gg? _su conc? _ig)
                              (%assemble-sb-core! tbl3 prog enc lmetas 0 3 4 0 nops 12 #t 0
                                                  65536 65536 8 1 #t
                                                  lm0 lm1 lm2 lm3 lm4 lm5 lm6 lm7 lm8 lm9 lm10 lm11 lm12)))
                  (check ok? => #t)
                  (check ok-t? => #t)
                  (check use-gg? => #f)
                  (check conc? => #t)
                  (check (dag-tape-concurrent? tape nd) => #t)
                  (check (> (expert-slab-split-ind-table-conc-dag-bars-saved tbl3) 0) => #t)))

              ;; Mode 4: `use-gg? = #f, use-ig? = #f` (`B = 4` fail-closed direct 2-rec MoE)
              (let ((tbl4 (%make-split-ind-tbl 4 lmetas #f #f #f)))
                (let-values (((ok? tape nd _p0 _p1 ok-t? _sd _fl use-gg? _su conc? _ig)
                              (%assemble-sb-core! tbl4 prog enc lmetas 0 3 4 0 nops 12 #t 0
                                                  65536 65536 8 1 #f
                                                  lm0 lm1 lm2 lm3 lm4 lm5 lm6 lm7 lm8 lm9 lm10 lm11 lm12)))
                  (check ok? => #t)
                  (check ok-t? => #t)
                  (check use-gg? => #f)
                  (check conc? => #t)
                  (check (dag-tape-concurrent? tape nd) => #t)
                  (check (> (expert-slab-split-ind-table-conc-dag-bars-saved tbl4) 0) => #t)))
              (finally (gpu-prog-close! prog)))))))

    ;; G2: Zero-Cold-Miss Prewarm (`+0` cold compiles on Wave 0), `stage-slot = 0 -> 1`
    ;; Concurrent-DAG Clone Propagation, & Parallel SMP vs Serial Bit-Exact Parity
    (test-case "G2: Zero-cold-miss prewarm, stage-slot=1 clone propagation, & SMP parallel parity"
      (let-values (((ops _lmetas) (%build-hc4-graph 41)))
        (let ((nops (vector-length ops)))
          (let-values (((enc get-subs clr-subs!) (%make-synth-encoder ops 1 2 3 8)))
            (graph-tape-dag-reset-stats! enc)
            ;; Cold prewarm via `graph-tape-compile-or-patch-concurrent-range!` (with SMP parallel mapper)
            (let ((t-cold0 (host-clock-now-s)))
              (let-values (((ct1 nd1 _sr1 conc1?)
                            (graph-tape-compile-or-patch-concurrent-range! enc 0 nops 16 0 #f 0)))
                (let ((cold-ms (fl* (fl- (host-clock-now-s) t-cold0) 1000.0)))
                  (check conc1? => #t)
                  (check (dag-tape-concurrent? ct1 nd1) => #t)
                  (let* ((st-pre   (graph-tape-dag-stats enc))
                         (cmp-pre  (cdr (assq 'conc-compiles st-pre)))
                         (hits-pre (cdr (assq 'conc-hits st-pre)))
                         (sav-pre  (cdr (assq 'barriers-saved st-pre))))
                    (check cmp-pre => 1)
                    (check (> sav-pre 150) => #t)
                    ;; Wave 0 live submission (`graph-tape-submit-range-raw!`) MUST hit prewarmed
                    ;; concurrent template with `+0` new `conc-compiles` and `+1` `conc-hits`!
                    (clr-subs!)
                    (let ((t-w0 (host-clock-now-s)))
                      (graph-tape-submit-range-raw! enc 0 nops 16 32 0 0)
                      (let* ((w0-ms   (fl* (fl- (host-clock-now-s) t-w0) 1000.0))
                             (st-post (graph-tape-dag-stats enc))
                             (subs    (get-subs))
                             (sub-u8  (vector-ref (car subs) 0))
                             (sub-nd  (vector-ref (car subs) 1)))
                        (check (cdr (assq 'conc-compiles st-post)) => cmp-pre)
                        (check (cdr (assq 'conc-hits st-post)) => (fx+ hits-pre 1))
                        (check (dag-tape-concurrent? sub-u8 sub-nd) => #t)
                        (displayln "PREWARM_WAVE0_AUDIT cold_dag_ms=" cold-ms
                                   " prewarmed_wave0_ms=" w0-ms
                                   " bars_saved_41L=" sav-pre)))

                    ;; Stage-slot 0 -> 1 clone propagation via `graph-tape-clone-template-with-dag!`
                    (let* ((ht    (graph-tape-encoder-tape-cache enc))
                           (k0    #f)
                           (tpl0  #f))
                      (hash-for-each (lambda (k v) (unless tpl0 (set! k0 k) (set! tpl0 v))) ht)
                      (check (compiled-tape-template? tpl0) => #t)
                      (let* ((swaps   '((1 . 901) (2 . 902) (8 . 908)))
                             (tpl1    (graph-tape-clone-template-with-dag! tpl0 swaps))
                             (u0      (compiled-tape-template-tape-u8 tpl0))
                             (u1      (compiled-tape-template-tape-u8 tpl1))
                             (ct0     (graph-tape-conc-tpl-lookup u0))
                             (ct1-c   (graph-tape-conc-tpl-lookup u1))
                             (dn1     (graph-tape-dag-lookup u1)))
                        (check (compiled-tape-template? ct0) => #t)
                        (check (compiled-tape-template? ct1-c) => #t)
                        (check (vector? dn1) => #t)
                        (check (dag-tape-concurrent? (compiled-tape-template-tape-u8 ct1-c)
                                                     (compiled-tape-template-n-dispatches ct1-c)) => #t)
                        ;; Verify rebound device handle `901` (`tok1`) appears in BOTH `dn1` and `ct1-c`
                        ;; while `1` (`tok0`) is completely replaced!
                        (let ((has-901? #f) (has-old-1? #f)
                              (cu1 (compiled-tape-template-tape-u8 ct1-c))
                              (cn1 (compiled-tape-template-n-dispatches ct1-c)))
                          (do ((r 0 (fx+ r 1))) ((fx>= r cn1))
                            (let* ((base (fx* r +dev-disp-bytes+))
                                   (nb   (fxmin 12 (u8vector-ref cu1 (fx+ base 40)))))
                              (do ((j 0 (fx+ j 1))) ((fx>= j nb))
                                (let ((h (u8-ref-u32-le cu1 (fx+ base (fx+ 44 (fx* j 4))))))
                                  (when (fx= h 901) (set! has-901? #t))
                                  (when (fx= h 1)   (set! has-old-1? #t))))))
                          (check has-901? => #t)
                          (check has-old-1? => #f))

                        ;; Parallel SMP vs single-threaded bit-exact tape parity check
                        (let* ((nodes0 (graph-tape-dag-lookup u0))
                               (p0     (compiled-tape-template-pos0-offs tpl0))
                               (p1     (compiled-tape-template-pos0p1-offs tpl0))
                               (bq     (compiled-tape-template-batch-quads tpl0))
                               (cu-par (compiled-tape-template-tape-u8 ct0))
                               (cn-par (compiled-tape-template-n-dispatches ct0)))
                          (let-values (((cu-ser cn-ser _sp0 _sp1 _sbq _nb _ns sc?)
                                        (dag-compile-segmented-concurrent-template! u0 nodes0 p0 p1 bq 10 #f)))
                            (check sc? => #t)
                            (check cn-par => cn-ser)
                            (check (equal? (subu8vector cu-par 0 (fx* cn-par +dev-disp-bytes+))
                                           (subu8vector cu-ser 0 (fx* cn-ser +dev-disp-bytes+)))
                                   => #t)))))))))))))

    ;; G3: Live Apple Silicon Metal 3 Execution (0-ULP Parity + Warm Interleaved A/B Benchmark
    ;; on 41-layer independent-branch Q/K/V + Dense/MoE-style RMSNorm/Add workload, proving
    ;; `quant-dequant.ss` Vyzo split compiles cleanly on Metal 3 and measuring live Concurrent-DAG gain)
    (test-case "G3: Live Metal 3 0-ULP parity & warm interleaved A/B Concurrent-DAG benchmark"
      (let* ((prog (gpu-prog-create #f 256))
             (msl  (compose-graph-batch-msl-library)))
        (try
          (check (gpu-prog-load-library! prog 1 msl) => 0)
          (let ((p-rms (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0)))
            (check (>= p-rms 0) => #t)
            ;; 41 layers x 3 independent branches per layer (`Q_norm || K_norm || V_norm`) + join
            ;; Models the exact 3-way parallel structure unlocked by Concurrent-DAG at `B = 16`.
            (let* ((B 16) (H 2048) (NL 41) (n-elem (* B H)) (bytes (* n-elem 4))
                   (b-in  (gpu-prog-alloc-raw-buf! prog bytes 0))
                   (b-w0  (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                   (b-w1  (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                   (b-w2  (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                   (b-o0s (gpu-prog-alloc-raw-buf! prog bytes 0))
                   (b-o1s (gpu-prog-alloc-raw-buf! prog bytes 0))
                   (b-o2s (gpu-prog-alloc-raw-buf! prog bytes 0))
                   (b-o0c (gpu-prog-alloc-raw-buf! prog bytes 0))
                   (b-o1c (gpu-prog-alloc-raw-buf! prog bytes 0))
                   (b-o2c (gpu-prog-alloc-raw-buf! prog bytes 0))
                   (x-f32 (make-f32vector n-elem 0.0))
                   (w-f32 (make-f32vector H 1.0))
                   (eps-b (%f32-bits 1e-6)))
              (do ((i 0 (fx+ i 1))) ((fx>= i n-elem))
                (f32vector-set! x-f32 i (fl* 0.01 (exact->inexact (fx- (fxmodulo i 251) 125)))))
              (gpu-prog-write-f32! prog b-in 0 x-f32 n-elem)
              (gpu-prog-write-f32! prog b-w0 0 w-f32 H)
              (gpu-prog-write-f32! prog b-w1 0 w-f32 H)
              (gpu-prog-write-f32! prog b-w2 0 w-f32 H)
              ;; Build raw serial tape (3*NL dispatches) + exact DAG nodes
              (let* ((raw-nd (fx* NL 3))
                     (stape  (make-u8vector (fx* raw-nd +dev-disp-bytes+) 0))
                     (rtape  (make-u8vector (fx* raw-nd +dev-disp-bytes+) 0))
                     (nodes  (make-vector raw-nd #f))
                     (pack3! (lambda (tape o0 o1 o2)
                               (do ((l 0 (fx+ l 1))) ((fx>= l NL))
                                 (let ((r (fx* l 3)))
                                   (pack-gpu-dispatch-256b! tape r +dev-disp-tg+ p-rms B 1 1 256 1 1
                                     (list (list 0 b-in) (list 1 b-w0) (list 2 o0))
                                     (list (list 3 H) (list 4 eps-b) (list 5 1)))
                                   (pack-gpu-dispatch-256b! tape (fx+ r 1) +dev-disp-tg+ p-rms B 1 1 256 1 1
                                     (list (list 0 b-in) (list 1 b-w1) (list 2 o1))
                                     (list (list 3 H) (list 4 eps-b) (list 5 1)))
                                   (pack-gpu-dispatch-256b! tape (fx+ r 2) +dev-disp-tg+ p-rms B 1 1 256 1 1
                                     (list (list 0 b-in) (list 1 b-w2) (list 2 o2))
                                     (list (list 3 H) (list 4 eps-b) (list 5 1))))))))
                (pack3! stape b-o0s b-o1s b-o2s)
                (pack3! rtape b-o0c b-o1c b-o2c)
                (do ((l 0 (fx+ l 1))) ((fx>= l NL))
                  (let ((r (fx* l 3)))
                    (vector-set! nodes r          (make-dag-node (list (make-dag-access b-in 'all)) (list (make-dag-access b-o0c 'all)) #f))
                    (vector-set! nodes (fx+ r 1)  (make-dag-node (list (make-dag-access b-in 'all)) (list (make-dag-access b-o1c 'all)) #f))
                    (vector-set! nodes (fx+ r 2)  (make-dag-node (list (make-dag-access b-in 'all)) (list (make-dag-access b-o2c 'all)) #f))))
                (let-values (((ctape cnd _p0 _p1 _bq nbars nsav conc?)
                              (dag-compile-segmented-concurrent-template!
                                rtape nodes (make-u32vector 0) (make-u32vector 0) (make-u32vector 0) 10 #f)))
                  (check conc? => #t)
                  (check (> nsav 80) => #t)
                  ;; Correctness: 0-ULP bit-exact across all 3 output buffers
                  (let ((t1 (gpu-prog-submit-tape! prog stape raw-nd 0)))
                    (gpu-prog-wait-ticket! prog t1) (gpu-prog-release-tickets! prog))
                  (let ((t2 (gpu-prog-submit-tape! prog ctape cnd 0)))
                    (gpu-prog-wait-ticket! prog t2) (gpu-prog-release-tickets! prog))
                  (let ((r0s (make-f32vector n-elem 0.0)) (r0c (make-f32vector n-elem 0.0))
                        (r1s (make-f32vector n-elem 0.0)) (r1c (make-f32vector n-elem 0.0))
                        (r2s (make-f32vector n-elem 0.0)) (r2c (make-f32vector n-elem 0.0)))
                    (gpu-prog-read-f32! prog b-o0s 0 r0s n-elem) (gpu-prog-read-f32! prog b-o0c 0 r0c n-elem)
                    (gpu-prog-read-f32! prog b-o1s 0 r1s n-elem) (gpu-prog-read-f32! prog b-o1c 0 r1c n-elem)
                    (gpu-prog-read-f32! prog b-o2s 0 r2s n-elem) (gpu-prog-read-f32! prog b-o2c 0 r2c n-elem)
                    (check (f32-bit-equal? r0s r0c) => #t)
                    (check (f32-bit-equal? r1s r1c) => #t)
                    (check (f32-bit-equal? r2s r2c) => #t))
                  ;; Warm interleaved A/B benchmark (3 warmups + 10 interleaved pairs)
                  (let ((run1! (lambda (tp nd)
                                 (let* ((t0 (host-clock-now-s))
                                        (tk (gpu-prog-submit-tape! prog tp nd 0)))
                                   (gpu-prog-wait-ticket! prog tk)
                                   (gpu-prog-release-tickets! prog)
                                   (fl* (fl- (host-clock-now-s) t0) 1000000.0))))
                        (sum-s 0.0) (sum-c 0.0))
                    (do ((w 0 (fx+ w 1))) ((fx>= w 3))
                      (run1! stape raw-nd) (run1! ctape cnd))
                    (do ((it 0 (fx+ it 1))) ((fx>= it 10))
                      (if (fx= (fxand it 1) 0)
                        (begin (set! sum-s (fl+ sum-s (run1! stape raw-nd)))
                               (set! sum-c (fl+ sum-c (run1! ctape cnd))))
                        (begin (set! sum-c (fl+ sum-c (run1! ctape cnd)))
                               (set! sum-s (fl+ sum-s (run1! stape raw-nd))))))
                    (let* ((avg-s (fl/ sum-s 10.0))
                           (avg-c (fl/ sum-c 10.0))
                           (sp    (fl/ avg-s (flmax 1.0 avg-c))))
                      (displayln "LIVE_METAL3_DAG_BENCH_41L_B16 serial_us=" avg-s
                                 " conc_us=" avg-c " speedup=" sp "x"
                                 " bars_emitted=" nbars " bars_saved=" nsav)
                      (check (fl> sp 1.05) => #t)))))
              (for-each (lambda (b) (when (fx>= b 0) (gpu-prog-free-buf! prog b)))
                        (list b-in b-w0 b-w1 b-w2 b-o0s b-o1s b-o2s b-o0c b-o1c b-o2c))))
          (finally (gpu-prog-close! prog)))))

    ;; G4: Vyzo `26.02` Split Parity Checks
    (test-case "G4: Vyzo 26.02 split smoke & export parity"
      (let ((qast (emit-quant-dequant-ast)))
        (check (pair? qast) => #t)
        (check (> (length qast) 30) => #t))
      (check (> (length (kmsl-required-batch-symbols)) 100) => #t)
      (check (kmsl-symbol-seal-admissible? 42 42 99 99) => #t)
      (check (kmsl-symbol-seal-admissible? 42 42 0 99) => #f)
      (check (not (not GraphKernelPipelineBase.)) => #t)
      (check (procedure? dflash-engine-peek-frontier-anchors) => #t)
      (check (procedure? dflash-engine-prefetch-hit?) => #t)
      (check (not (not DFlashBlockDrafter.)) => #t))))
