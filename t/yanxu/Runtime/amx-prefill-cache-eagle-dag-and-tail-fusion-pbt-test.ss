;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Encoder-Switch Audit & PBT Suite:
;;;   1. Cached SMP Concurrent-DAG In-RAM AMX MoE Prefill Template (`B >= 17`):
;;;      `expert-slab-coal-ind-compile-pf-template!` cold miss vs warm `O(L)` `pos0` patch,
;;;      byte-exact `0-ULP` parity against fresh cold compile, revision invalidation, &
;;;      `B = 1..16` 1-CB LM-head pruner tail unification.
;;;   2. Slice-Aware Concurrent-DAG EAGLE-3 Speculative Tree Rollout & Multi-Pair KV
;;;      Grounding (`eagle-dag-compiler.ss` / `eagle-tree-draft-engine.ss`):
;;;      Real Live Metal 3 `mg_eagle_*` + `mg_gemv_q4_0` + `mg_glu_q4_0` execution with
;;;      literal `0-ULP` bit-exact parity, `> 20%` barrier elimination (`FR-Spec ∥ Branch`),
;;;      `O(n-steps)` cached rollout patching across advancing `draft-kv-len`, & warm A/B timing.
;;;   3. Empirical Apple Silicon Metal 3 Audit: `1` Concurrent->Serial Encoder Switch vs
;;;      `0` Encoder Switches (`Concurrent + 7 Explicit Barriers`) on 30L Body + 7-Dispatch Tail.
;;;   4. Vyzo `26.02` Modular Split Export & ABI Parity (`mimo-wave-coalescer`,
;;;      `certified-super32-driver`, `expert-slab-coalesced-ind`, `eagle-tree-draft-engine`).

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u32s->u8v-le f32->u8v-le
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b!
                 tape-record-set-concurrent! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-tape-concurrent? dag-fuse-adaptive-tapes!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-u8! gpu-prog-write-u32! gpu-prog-read-u32!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-invalidate-tapes!
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-coalesced-ind
                 make-expert-slab-coal-ind-state
                 expert-slab-coal-ind-compile-pf-template!
                 expert-slab-coal-ind-pf-cache-stats
                 expert-slab-coal-ind-close!)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
                 +mimo-coalescer-max-streams+
                 +mimo-coalescer-max-streams-non-recurrent+
                 mimo-discover-min-kv-cap
                 mimo-gdn-bank-bytes
                 mimo-coalesce-plan-admissible?
                 mimo-live-root-reuse-admissible?
                 mimo-normalize-gdn-mask
                 mimo-coalescer-prewarm-tapes!
                 MimoWaveCoalescer.)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 +gqa-certified-super32-lib-slot+
                 +certified-super32-max-batch+
                 certified-super32-bank-discover!
                 certified-super32-bank-free!
                 certified-super32-bank-install-rewriter!
                 certified-super32-bank-restore-rewriter!
                 certified-super32-bank-stats
                 CertifiedSuper32AttentionBank.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/eagle-keg3-codec
                 +eagle-draft-kv-max-seq+ +eagle-draft-kv-tree-slots+)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/eagle-dag-compiler
                 eagle-record-ground-pair-dag!
                 eagle-compile-ground-dag-tape!
                 eagle-record-rollout-step-dag!
                 eagle-compile-rollout-dag-tape!
                 eagle-pack-and-compile-rollout!
                 eagle-rollout-cache-get-or-compile!
                 eagle-rollout-cache-clear!
                 eagle-rollout-dag-stats)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/eagle-tree-draft-engine
                 eagle-engine-create eagle-engine-stats Eagle3FrSpecTreeEngine.))

(export amx-prefill-cache-eagle-dag-and-tail-fusion-pbt-test)

(def (%f32-bits (x : :flonum)) => :fixnum
  (cond ((fl= x 0.0) 0) ((fl= x 1.0) #x3F800000) (else #x358637BD)))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))

(def (%u8-bit-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((na (u8vector-length a)))
    (and (fx= na (u8vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i na) #t)
                 ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32v-bit-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (f32-bit-equal? a b))

(def (%u32v-equal? (a : :u32vector) (b : :u32vector)) => :boolean
  (let ((na (u32vector-length a)))
    (and (fx= na (u32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i na) #t)
                 ((fx= (u32vector-ref a i) (u32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%count-barriers (tape : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd) c
      (lp (fx+ i 1)
          (if (fx= (u8-ref-u32-le tape (fx* i +dev-disp-bytes+)) 6) (fx+ c 1) c)))))

(def (%run-live-tape-timed! prog (tape : :u8vector) (nd : :fixnum)) => :flonum
  (let ((t0 (host-clock-now-s)))
    (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
      (when (fx< tk 0) (error "live Metal tape submit failed" tk))
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (when (not (fx= rc 0)) (error "live Metal tape wait failed" rc))))
    (gpu-prog-release-tickets! prog)
    (* (- (host-clock-now-s) t0) 1e6)))

(def (%median-fl (xs : :list)) => :flonum
  (let* ((v (list->vector xs)) (n (vector-length v)))
    (do ((i 1 (fx+ i 1))) ((fx>= i n))
      (let ((x (vector-ref v i)))
        (let lp ((j (fx- i 1)))
          (if (and (fx>= j 0) (fl> (vector-ref v j) x))
            (begin (vector-set! v (fx+ j 1) (vector-ref v j)) (lp (fx- j 1)))
            (vector-set! v (fx+ j 1) x)))))
    (vector-ref v (fxquotient n 2))))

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

;; Build a synthetic 30-layer Parallel-MoE graph with Q||K||V + QKV_PREP (`pos0` patch!) + MoE
;; for testing `expert-slab-coal-ind-compile-pf-template!` (`B = 64`).
(def (%build-30l-amx-prefill-env (n-layers : :fixnum))
  (def H 2048) (def ff-e 704) (def E 128) (def K 8) (def eps (%f32-bits 1e-6))
  (def b-x 0) (def b-h 1) (def b-q 2) (def b-k 3) (def b-v 4) (def b-kvk 5) (def b-kvv 6)
  (def b-hm 7) (def b-ids 8) (def b-tw 9) (def b-ma 10) (def b-ym 11) (def b-o 12)
  (def ops-l '()) (def lvec (make-vector n-layers #f)) (def op-i 0)
  (def (emit! v) (set! ops-l (cons v ops-l)) (let ((idx op-i)) (set! op-i (fx+ op-i 1)) idx))
  (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
    (emit! (%mk-op 1 (list b-x b-h) (list 1) (list H) (list eps)))
    ;; 3-way parallel Q || K || V projections
    (emit! (%mk-op 4 (list b-h b-q) (list 2) (list H H 0) '()))
    (emit! (%mk-op 4 (list b-h b-k) (list 3) (list 512 H 0) '()))
    (emit! (%mk-op 4 (list b-h b-v) (list 4) (list 512 H 0) '()))
    ;; QKV_PREP (emits real `pos0` patch offset!)
    (emit! (%mk-op 6 (list b-q b-k b-v b-kvk b-kvv) (list 5 6) (list 16 4 128 0 4096) (list eps #x49742400)))
    (emit! (%mk-op 7 (list b-q b-kvk b-kvv b-o) '() (list 16 4 128 4096 0 0) (list (%f32-bits 0.088388))))
    (emit! (%mk-op 2 (list b-o b-x) (list 7) (list H) (list eps)))
    (emit! (%mk-op 1 (list b-x b-hm) (list 8) (list H) (list eps)))
    (let ((gu-op (emit! (%mk-op 9 (list b-hm b-ids b-ma) (list 9) (list H ff-e K 0) '())))
          (dn-op (emit! (%mk-op 10 (list b-ma b-ids b-tw b-ym) (list 10) (list H ff-e K) '())))
          (rs-op (emit! (%mk-op 21 (list b-x b-ym) '() (list H) (list (%f32-bits 1.0))))))
      (vector-set! lvec l (vector l gu-op rs-op b-hm b-ids b-tw b-ma b-ym H ff-e E K 0))))
  (def ops-v (list->vector (reverse ops-l)))
  (def nops  (vector-length ops-v))
  (def enc
    (new-graph-tape-encoder
      nops
      (lambda (i dst)
        (let ((src (vector-ref ops-v i)))
          (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
            (u32vector-set! dst k (u32vector-ref src k)))))
      (lambda (_slot _name _a _b _c _d _e) 7)
      (lambda (_tape _nd _mark) 0)
      (lambda (ws4)
        (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0)
        (u32vector-set! ws4 2 0) (u32vector-set! ws4 3 0))
      DispatchPolicy.
      (lambda () (vector 20 21 22 23 24 25 26 '() 28))))
  (def znl (make-s32vector n-layers 1))
  (def st
    (make-expert-slab-coal-ind-state
      n-layers 30 31 1 znl znl znl znl znl znl znl znl znl znl znl znl znl znl znl znl znl
      -1 -1 -1 -1 -1 -1 'w4 #f 2 32 65536 3 4 znl znl #t (make-u8vector (fx* 768 +dev-disp-bytes+) 0) 768 #t))
  (values st enc lvec nops (make-s32vector n-layers 40) (make-s32vector n-layers 41)))

(def (%make-q4-0-weights (rows : :fixnum) (cols : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nb-row (fxquotient cols 32))
         (rbytes (fx* nb-row 18))
         (u      (make-u8vector (fx* rows rbytes) 0)))
    (do ((r 0 (fx+ r 1))) ((fx>= r rows))
      (do ((b 0 (fx+ b 1))) ((fx>= b nb-row))
        (let ((off (fx+ (fx* r rbytes) (fx* b 18)))
              (pat (fxand (fx+ (fx* r 13) (fx* b 7) seed) 255)))
          ;; FP16 scale `0x2800` (~0.03125) keeps activations bounded & finite across 8 steps
          (u8vector-set! u off #x00)
          (u8vector-set! u (fx+ off 1) #x28)
          (do ((k 2 (fx+ k 1))) ((fx>= k 18))
            (u8vector-set! u (fx+ off k) (fxand (fx+ pat (fx* k 19)) 255))))))
    u))

(def (%pack-d! tape ci pso gx bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx 1 1 bx 1 1 bufs imms))

(def amx-prefill-cache-eagle-dag-and-tail-fusion-pbt-test
  (test-suite "amx-prefill-cache-eagle-dag-and-tail-fusion-pbt-test"

    ;; ========================================================================
    ;; G1: Cached SMP Concurrent-DAG AMX MoE Prefill (`B = 64`, 30 layers)
    ;; ========================================================================
    (test-case "G1: AMX MoE prefill concurrent-DAG cache, O(L) pos0 patch 0-ULP parity, & revision invalidation"
      (let-values (((st enc lvec nops gbufs dbufs) (%build-30l-amx-prefill-env 30)))
        (let* ((run-tpl!
                 (lambda (pos0)
                   (expert-slab-coal-ind-compile-pf-template!
                     st gbufs dbufs enc lvec 64 0 nops pos0 #f 0 50 51 52
                     (lambda (x) (vector-ref x 0)) (lambda (x) (vector-ref x 1))
                     (lambda (x) (vector-ref x 2)) (lambda (x) (vector-ref x 3))
                     (lambda (x) (vector-ref x 4)) (lambda (x) (vector-ref x 5))
                     (lambda (x) (vector-ref x 6)) (lambda (x) (vector-ref x 7))
                     (lambda (x) (vector-ref x 8)) (lambda (x) (vector-ref x 9))
                     (lambda (x) (vector-ref x 10)) (lambda (x) (vector-ref x 11))
                     (lambda (x) (vector-ref x 12)))))
               (t0 (host-clock-now-s)))
          (let-values (((u0 nd0 c0? h0?) (run-tpl! 0)))
            (let ((cold-us (* (- (host-clock-now-s) t0) 1e6)))
              (check c0? => #t)
              (check h0? => #f)
              (check (fx> nd0 200) => #t)
              ;; 10 warm prefill chunks (`pos0 = 64, 128, ..., 640`)
              (let ((warm-us-list '())
                    (u256-warm #f))
                (do ((k 1 (fx+ k 1))) ((fx> k 10))
                  (let* ((p0 (fx* k 64))
                         (tw0 (host-clock-now-s)))
                    (let-values (((uk ndk ck? hk?) (run-tpl! p0)))
                      (let ((dt (* (- (host-clock-now-s) tw0) 1e6)))
                        (check ck? => #t)
                        (check hk? => #t)
                        (check ndk => nd0)
                        (set! warm-us-list (cons dt warm-us-list))
                        (when (fx= p0 256)
                          (let ((cp (make-u8vector (u8vector-length uk) 0)))
                            (subu8vector-move! uk 0 (u8vector-length uk) cp 0)
                            (set! u256-warm cp)))))))
                (let* ((warm-med (%median-fl warm-us-list))
                       (speedup  (/ cold-us (max 0.5 warm-med)))
                       (stats1   (expert-slab-coal-ind-pf-cache-stats st))
                       (saved    (cdr (assq 'pf-dag-bars-saved stats1))))
                  ;; Invalidate `enc` revision -> must miss & recompile byte-identically for `pos0 = 256`!
                  (graph-tape-invalidate-tapes! enc)
                  (let-values (((u256-cold nd256 c256? h256?) (run-tpl! 256)))
                    (check c256? => #t)
                    (check h256? => #f)
                    (check nd256 => nd0)
                    (check (%u8-bit-equal? u256-warm u256-cold) => #t)
                    (let ((stats2 (expert-slab-coal-ind-pf-cache-stats st)))
                      (check (cdr (assq 'pf-cache-hits stats2)) => 10)
                      (check (cdr (assq 'pf-cache-misses stats2)) => 2)
                      (check (fx>= saved 50) => #t)
                      (displayln (string-append
                        "G1_AMX_PREFILL_CACHE_OK"
                        " cold_us=" (number->string (inexact->exact (round cold-us)))
                        " warm_med_us=" (number->string (inexact->exact (round warm-med)))
                        " speedup_x=" (number->string (/ (round (* speedup 10.0)) 10.0))
                        " bars_saved=" (number->string saved)
                        " pos256_byte_exact=#t"))
                      (check (> speedup 10.0) => #t))))))
            (expert-slab-coal-ind-close! st #f)))))

    ;; ========================================================================
    ;; G2: Live Apple Silicon Metal 3 EAGLE-3 Slice-Aware Concurrent-DAG
    ;;     (Multi-Pair KV Grounding + 8-Step Branching Tree Rollout + Cache Patch)
    ;; ========================================================================
    (test-case "G2: Live Metal 3 EAGLE-3 concurrent-DAG grounding & 8-step branching rollout 0-ULP parity + speedup"
      (let ((prog (gpu-prog-create 256 256)))
        (when prog
          (try
            (let* ((msl0 (compose-graph-base-msl-library))
                   (msl1 (compose-graph-batch-msl-library))
                   (rc0  (gpu-prog-load-library! prog 0 msl0 1))
                   (rc   (gpu-prog-load-library! prog 1 msl1 1)))
              (check (and (fx>= rc0 0) (fx>= rc 0)) => #t)
              (let* ((p-cat  (gpu-prog-resolve-pso! prog 1 "mg_eagle_concat_norm_b1" -1 0 0 0 0))
                     (p-mix  (gpu-prog-resolve-pso! prog 1 "mg_eagle_fuse_mix_b1" -1 0 0 0 0))
                     (p-c2   (gpu-prog-resolve-pso! prog 1 "mg_eagle_concat2_norm_b1" -1 0 0 0 0))
                     (p-rms  (gpu-prog-resolve-pso! prog 1 "mg_eagle_rmsnorm_b1" -1 0 0 0 0))
                     (p-rn   (gpu-prog-resolve-pso! prog 1 "mg_eagle_res_rmsnorm_b1" -1 0 0 0 0))
                     (p-ns   (gpu-prog-resolve-pso! prog 1 "mg_eagle_norm_store_b1" -1 0 0 0 0))
                     (p-kvw  (gpu-prog-resolve-pso! prog 1 "mg_eagle_draft_kv_write_b1" -1 0 0 0 0))
                     (p-att  (gpu-prog-resolve-pso! prog 1 "mg_eagle_draft_gqa_attn_b1" -1 0 0 0 0))
                     (p-sel  (gpu-prog-resolve-pso! prog 1 "mg_eagle_select_tok_b1" -1 0 0 0 0))
                     (p-fr   (gpu-prog-resolve-pso! prog 1 "mg_eagle_frspec_q4_0_b1" -1 0 0 0 0))
                     (p-red  (gpu-prog-resolve-pso! prog 1 "mg_eagle_frspec_topk_entropy_b1" -1 0 0 0 0))
                     (p-gemv (gpu-prog-resolve-pso! prog 0 "mg_gemv_q4_0" -1 0 0 0 0))
                     (p-glu  (gpu-prog-resolve-pso! prog 0 "mg_glu_q4_0" -1 0 0 0 0))
                     (p-emb  (gpu-prog-resolve-pso! prog 0 "mg_embed_gather" -1 0 0 0 0))
                     (p-embb (gpu-prog-resolve-pso! prog 1 "mg_embed_gather_b" -1 0 0 0 0)))
                (check (and (fx>= p-cat 0) (fx>= p-mix 0) (fx>= p-c2 0) (fx>= p-rms 0)
                            (fx>= p-rn 0) (fx>= p-ns 0) (fx>= p-kvw 0) (fx>= p-att 0)
                            (fx>= p-sel 0) (fx>= p-fr 0) (fx>= p-red 0)
                            (fx>= p-gemv 0) (fx>= p-glu 0) (fx>= p-emb 0) (fx>= p-embb 0)) => #t)
                (let* ((H 512) (R 256) (n-q 4) (n-kv 2) (hd 64) (kv-dim (fx* n-kv hd))
                       (qkv-dim (fx+ R (fx* 2 kv-dim))) (I-d 512) (k-fr 2048) (V 4096)
                       (eps-u32 #x358637BD) (rope-u32 #x49742400)
                       (H-u8 (u32s->u8v-le (list H))) (R-u8 (u32s->u8v-le (list R)))
                       (Id-u8 (u32s->u8v-le (list I-d))) (eps-u8 (u32s->u8v-le (list eps-u32)))
                       (u0-u8 (u32s->u8v-le '(0))) (u1-u8 (u32s->u8v-le '(1)))
                       (mk  (lambda (nb) (gpu-prog-alloc-raw-buf! prog nb 0)))
                       (up-u8! (lambda (u) (let ((b (mk (u8vector-length u)))) (gpu-prog-write-u8! prog b 0 u (u8vector-length u)) b)))
                       (up-f32! (lambda (n val-fn)
                                  (let ((b (mk (fx* n 4))) (v (make-f32vector n 0.0)))
                                    (do ((i 0 (fx+ i 1))) ((fx>= i n)) (f32vector-set! v i (val-fn i)))
                                    (gpu-prog-write-f32! prog b 0 v n) b)))
                       ;; Buffers (taps, weights, scratch, KV cache, outputs)
                       (b-lo   (up-f32! (fx* 16 H) (lambda (i) (fl* 0.01 (exact->inexact (fx- (fxmodulo i 17) 8))))))
                       (b-md   (up-f32! (fx* 16 H) (lambda (i) (fl* 0.01 (exact->inexact (fx- (fxmodulo i 13) 6))))))
                       (b-hi   (up-f32! (fx* 16 H) (lambda (i) (fl* 0.01 (exact->inexact (fx- (fxmodulo i 19) 9))))))
                       (b-gfc  (up-f32! (fx* 4 H)  (lambda (i) (if (fx< i (fx* 3 H)) 0.33 0.0))))
                       (b-embw (up-u8! (%make-q4-0-weights V H 11)))
                       (b-lmw  (up-u8! (%make-q4-0-weights V H 23)))
                       (b-win  (up-u8! (%make-q4-0-weights R (fx* 2 H) 31)))
                       (b-wnz0 (up-f32! R (lambda (_) 1.0)))
                       (b-wqkv (up-u8! (%make-q4-0-weights qkv-dim R 41)))
                       (b-wo   (up-u8! (%make-q4-0-weights R R 53)))
                       (b-wnff (up-f32! R (lambda (_) 1.0)))
                       (b-wg   (up-u8! (%make-q4-0-weights I-d R 61)))
                       (b-wu   (up-u8! (%make-q4-0-weights I-d R 71)))
                       (b-wd   (up-u8! (%make-q4-0-weights R I-d 83)))
                       (b-wnup (up-f32! R (lambda (_) 1.0)))
                       (b-wout (up-u8! (%make-q4-0-weights H R 97)))
                       (b-wno  (up-f32! H (lambda (_) 1.0)))
                       (b-frs  (let ((b (mk (fx* k-fr 4))) (v (make-u32vector k-fr 0)))
                                 (do ((i 0 (fx+ i 1))) ((fx>= i k-fr)) (u32vector-set! v i (fxmodulo (fx* i 3) V)))
                                 (gpu-prog-write-u32! prog b 0 v k-fr) b))
                       (b-3h   (mk (fx* 3 H 4))) (b-sp  (mk (fx* 16 H 4)))
                       (b-ct   (mk 16))          (b-em  (mk (fx* H 4)))
                       (b-2h   (mk (fx* 2 H 4))) (b-z   (mk (fx* R 4)))
                       (b-zn   (mk (fx* R 4)))   (b-qk  (mk (fx* qkv-dim 4)))
                       (b-at   (mk (fx* R 4)))   (b-ff  (mk (fx* I-d 4)))
                       (b-h1   (mk (fx* H 4)))   (b-lm  (mk (fx* H 4)))
                       (b-log  (mk (fx* k-fr 4)))
                       (b-ot   (mk (fx* 16 16))) (b-om  (mk (fx* 16 24)))
                       (kv-slots (fx+ +eagle-draft-kv-max-seq+ +eagle-draft-kv-tree-slots+))
                       (b-kvk  (mk (fx* kv-slots kv-dim 4)))
                       (b-kvv  (mk (fx* kv-slots kv-dim 4))))
                  ;; --- 2A. Multi-Pair KV Grounding (`15` pairs = `120` dispatches) ---
                  (let* ((n-pairs 15)
                         (raw-g  (make-u8vector (fx* 128 +dev-disp-bytes+) 0))
                         (dn-g   (make-vector 128 #f))
                         (ci-g   0))
                    (do ((p 0 (fx+ p 1))) ((fx>= p n-pairs))
                      (let ((tid (fx+ 10 (fx* p 7))))
                        (%pack-d! raw-g ci-g p-cat 1 256
                          `((0 ,(%h-dev b-lo)) (1 ,(%h-dev b-md)) (2 ,(%h-dev b-hi)) (3 ,(%h-dev b-3h)))
                          `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list p)))))
                        (%pack-d! raw-g (fx+ ci-g 1) p-mix (%cdiv H 256) 256
                          `((0 ,(%h-dev b-3h) 0) (1 ,(%h-dev b-3h) ,(fx* H 4))
                            (2 ,(%h-dev b-3h) ,(fx* 2 H 4)) (3 ,(%h-dev b-3h) 0)
                            (4 ,(%h-dev b-gfc)) (5 ,(%h-dev b-sp)))
                          `((6 ,H-u8)))
                        (%pack-d! raw-g (fx+ ci-g 2) p-emb (%cdiv H 256) 256
                          `((0 ,(%h-dev b-embw)) (1 ,(%h-dev b-em)))
                          `((2 ,(u32s->u8v-le (list tid))) (3 ,H-u8) (4 ,(u32s->u8v-le '(2)))
                            (5 ,u1-u8) (6 ,(u32s->u8v-le '(#x3F800000)))))
                        (%pack-d! raw-g (fx+ ci-g 3) p-c2 1 256
                          `((0 ,(%h-dev b-sp)) (1 ,(%h-dev b-em)) (2 ,(%h-dev b-2h)))
                          `((3 ,H-u8) (4 ,eps-u8) (5 ,u0-u8)))
                        (%pack-d! raw-g (fx+ ci-g 4) p-gemv (%cdiv R 16) 128
                          `((0 ,(%h-dev b-win)) (1 ,(%h-dev b-2h)) (2 ,(%h-dev b-z)))
                          `((3 ,R-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                        (%pack-d! raw-g (fx+ ci-g 5) p-rms 1 256
                          `((0 ,(%h-dev b-z)) (1 ,(%h-dev b-wnz0)) (2 ,(%h-dev b-zn)))
                          `((3 ,R-u8) (4 ,eps-u8)))
                        (%pack-d! raw-g (fx+ ci-g 6) p-gemv (%cdiv qkv-dim 16) 128
                          `((0 ,(%h-dev b-wqkv)) (1 ,(%h-dev b-zn)) (2 ,(%h-dev b-qk)))
                          `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,R-u8) (5 ,u0-u8)))
                        (%pack-d! raw-g (fx+ ci-g 7) p-kvw n-kv 128
                          `((0 ,(%h-dev b-qk)) (1 ,(%h-dev b-kvk)) (2 ,(%h-dev b-kvv)))
                          `((3 ,R-u8) (4 ,(u32s->u8v-le (list kv-dim))) (5 ,(u32s->u8v-le (list hd)))
                            (6 ,(u32s->u8v-le (list p))) (7 ,(u32s->u8v-le (list p))) (8 ,(u32s->u8v-le (list rope-u32)))))
                        (set! ci-g
                          (eagle-record-ground-pair-dag!
                            dn-g ci-g #t #f b-lo b-md b-hi b-3h b-sp b-em b-2h -1 -1 b-z b-zn b-qk b-kvk b-kvv p))))
                    (let-values (((dag-g dnd-g gbars gsav gconc?)
                                  (eagle-compile-ground-dag-tape! #f raw-g dn-g ci-g)))
                      (check gconc? => #t)
                      (check (fx>= gsav 28) => #t)
                      ;; 0-ULP Parity on KV cache (`15 * kv-dim` floats)
                      (let ((kvk-ser (make-f32vector (fx* n-pairs kv-dim) 0.0))
                            (kvv-ser (make-f32vector (fx* n-pairs kv-dim) 0.0))
                            (kvk-dag (make-f32vector (fx* n-pairs kv-dim) 0.0))
                            (kvv-dag (make-f32vector (fx* n-pairs kv-dim) 0.0)))
                        (%run-live-tape-timed! prog raw-g ci-g)
                        (gpu-prog-read-f32! prog b-kvk 0 kvk-ser (fx* n-pairs kv-dim))
                        (gpu-prog-read-f32! prog b-kvv 0 kvv-ser (fx* n-pairs kv-dim))
                        (%run-live-tape-timed! prog dag-g dnd-g)
                        (gpu-prog-read-f32! prog b-kvk 0 kvk-dag (fx* n-pairs kv-dim))
                        (gpu-prog-read-f32! prog b-kvv 0 kvv-dag (fx* n-pairs kv-dim))
                        (check (%f32v-bit-equal? kvk-ser kvk-dag) => #t)
                        (check (%f32v-bit-equal? kvv-ser kvv-dag) => #t))
                      ;; Warm interleaved A/B timing (`20` rounds)
                      (do ((w 0 (fx+ w 1))) ((fx>= w 4))
                        (%run-live-tape-timed! prog raw-g ci-g)
                        (%run-live-tape-timed! prog dag-g dnd-g))
                      (let ((t-ser '()) (t-dag '()))
                        (do ((r 0 (fx+ r 1))) ((fx>= r 20))
                          (if (fx= (fxand r 1) 0)
                            (begin (set! t-ser (cons (%run-live-tape-timed! prog raw-g ci-g) t-ser))
                                   (set! t-dag (cons (%run-live-tape-timed! prog dag-g dnd-g) t-dag)))
                            (begin (set! t-dag (cons (%run-live-tape-timed! prog dag-g dnd-g) t-dag))
                                   (set! t-ser (cons (%run-live-tape-timed! prog raw-g ci-g) t-ser)))))
                        (let* ((ms (%median-fl t-ser)) (md (%median-fl t-dag)) (sp (/ ms (max 1.0 md))))
                          (displayln (string-append
                            "G2A_EAGLE_GROUND_15P_OK"
                            " ser_us=" (number->string (inexact->exact (round ms)))
                            " dag_us=" (number->string (inexact->exact (round md)))
                            " speedup_x=" (number->string (/ (round (* sp 100.0)) 100.0))
                            " bars_emit=" (number->string gbars)
                            " bars_saved=" (number->string gsav)
                            " zero_ulp=#t"))))))

                  ;; --- 2B. 8-Step Branching Tree Rollout (`FR-Spec ∥ Sibling Branch` + Cache Patch) ---
                  (let* (;; Branching tree plan:
                         ;; Step 0: root (slot 0 -> dst 1)
                         ;; Step 1: pick 0 (step 0 tok 0), parent 1 -> dst 2 (anc=[1])
                         ;; Step 2: pick 1 (step 0 tok 1), parent 1 -> dst 3 (anc=[1])  [SIBLING OF STEP 1!]
                         ;; Step 3: pick 2 (step 0 tok 2), parent 1 -> dst 4 (anc=[1])  [SIBLING OF STEP 2!]
                         ;; Step 4: pick 4 (step 1 tok 0), parent 2 -> dst 5 (anc=[1,2]) [DISJOINT FROM STEP 3!]
                         ;; Step 5: pick 8 (step 2 tok 0), parent 3 -> dst 6 (anc=[1,3]) [DISJOINT FROM STEP 4!]
                         ;; Step 6: pick 12 (step 3 tok 0), parent 4 -> dst 7 (anc=[1,4]) [DISJOINT FROM STEP 5!]
                         ;; Step 7: pick 16 (step 4 tok 0), parent 5 -> dst 8 (anc=[1,2,5]) [DISJOINT FROM STEP 6!]
                         (plan (vector
                                 (vector 0  1 2 #x00000001 1 0 0 2 #t)
                                 (vector 1  1 3 #x00000001 1 0 1 2 #t)
                                 (vector 2  1 4 #x00000001 1 0 2 2 #t)
                                 (vector 4  2 5 #x00000201 2 1 0 3 #t)
                                 (vector 8  3 6 #x00000301 2 2 0 3 #f)
                                 (vector 12 4 7 #x00000401 2 3 0 3 #f)
                                 (vector 16 5 8 #x00050201 3 4 0 4 #f)))
                         (n-steps 8)
                         (head-meta (fxior n-q (fxior (fxarithmetic-shift-left n-kv 8)
                                                      (fxarithmetic-shift-left hd 16))))
                         (pack-step-fn
                           (lambda (draft-kv-len)
                             (lambda (tp ci tok pidx psl dsl fr? hd0? it ancp nanc si st?)
                               (let ((pref (if fr? draft-kv-len (fx+ draft-kv-len (if hd0? 1 0))))
                                     (dstk (if (and fr? (fx< draft-kv-len +eagle-draft-kv-max-seq+))
                                             draft-kv-len (fx+ +eagle-draft-kv-max-seq+ (fxmodulo dsl +eagle-draft-kv-tree-slots+))))
                                     (am   (fxior +eagle-draft-kv-max-seq+ (fxarithmetic-shift-left nanc 16))))
                                 (when fr?
                                   (%pack-d! tp ci p-cat 1 256
                                     `((0 ,(%h-dev b-lo)) (1 ,(%h-dev b-md)) (2 ,(%h-dev b-hi)) (3 ,(%h-dev b-3h)))
                                     `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le '(2)))))
                                   (%pack-d! tp (fx+ ci 1) p-mix (%cdiv H 256) 256
                                     `((0 ,(%h-dev b-3h) 0) (1 ,(%h-dev b-3h) ,(fx* H 4))
                                       (2 ,(%h-dev b-3h) ,(fx* 2 H 4)) (3 ,(%h-dev b-3h) 0)
                                       (4 ,(%h-dev b-gfc)) (5 ,(%h-dev b-sp)))
                                     `((6 ,H-u8)))
                                   (set! ci (fx+ ci 2)))
                                 (if pidx
                                   (begin
                                     (%pack-d! tp ci p-sel 1 32
                                       `((0 ,(%h-dev b-ot)) (1 ,(%h-dev b-ct))) `((2 ,(u32s->u8v-le (list pidx)))))
                                     (pack-gpu-dispatch-256b! tp (fx+ ci 1) 0 p-embb H 1 1 256 1 1
                                       `((0 ,(%h-dev b-embw)) (1 ,(%h-dev b-em)) (2 ,(%h-dev b-ct)))
                                       `((3 ,u1-u8) (4 ,H-u8) (5 ,(u32s->u8v-le '(2))) (6 ,u1-u8) (7 ,(u32s->u8v-le '(#x3F800000)))))
                                     (set! ci (fx+ ci 2)))
                                   (begin
                                     (%pack-d! tp ci p-emb (%cdiv H 256) 256
                                       `((0 ,(%h-dev b-embw)) (1 ,(%h-dev b-em)))
                                       `((2 ,(u32s->u8v-le (list tok))) (3 ,H-u8) (4 ,(u32s->u8v-le '(2)))
                                         (5 ,u1-u8) (6 ,(u32s->u8v-le '(#x3F800000)))))
                                     (set! ci (fx+ ci 1))))
                                 (%pack-d! tp ci p-c2 1 256
                                   `((0 ,(%h-dev b-sp)) (1 ,(%h-dev b-em)) (2 ,(%h-dev b-2h)))
                                   `((3 ,H-u8) (4 ,eps-u8) (5 ,(u32s->u8v-le (list psl)))))
                                 (%pack-d! tp (fx+ ci 1) p-gemv (%cdiv R 16) 128
                                   `((0 ,(%h-dev b-win)) (1 ,(%h-dev b-2h)) (2 ,(%h-dev b-z)))
                                   `((3 ,R-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                                 (%pack-d! tp (fx+ ci 2) p-rms 1 256
                                   `((0 ,(%h-dev b-z)) (1 ,(%h-dev b-wnz0)) (2 ,(%h-dev b-zn)))
                                   `((3 ,R-u8) (4 ,eps-u8)))
                                 (%pack-d! tp (fx+ ci 3) p-gemv (%cdiv qkv-dim 16) 128
                                   `((0 ,(%h-dev b-wqkv)) (1 ,(%h-dev b-zn)) (2 ,(%h-dev b-qk)))
                                   `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,R-u8) (5 ,u0-u8)))
                                 (%pack-d! tp (fx+ ci 4) p-att n-q 128
                                   `((0 ,(%h-dev b-qk)) (1 ,(%h-dev b-kvk)) (2 ,(%h-dev b-kvv)) (3 ,(%h-dev b-at)))
                                   `((4 ,(u32s->u8v-le (list head-meta))) (5 ,(u32s->u8v-le (list pref)))
                                     (6 ,(u32s->u8v-le (list dstk))) (7 ,(u32s->u8v-le (list (fx+ pref nanc))))
                                     (8 ,(u32s->u8v-le (list rope-u32))) (9 ,(u32s->u8v-le (list ancp)))
                                     (10 ,(u32s->u8v-le (list am)))))
                                 (%pack-d! tp (fx+ ci 5) p-gemv (%cdiv R 16) 128
                                   `((0 ,(%h-dev b-wo)) (1 ,(%h-dev b-at)) (2 ,(%h-dev b-z)))
                                   `((3 ,R-u8) (4 ,R-u8) (5 ,u1-u8)))
                                 (%pack-d! tp (fx+ ci 6) p-rms 1 256
                                   `((0 ,(%h-dev b-z)) (1 ,(%h-dev b-wnff)) (2 ,(%h-dev b-zn)))
                                   `((3 ,R-u8) (4 ,eps-u8)))
                                 (%pack-d! tp (fx+ ci 7) p-glu (%cdiv I-d 16) 128
                                   `((0 ,(%h-dev b-wg)) (1 ,(%h-dev b-wu)) (2 ,(%h-dev b-zn)) (3 ,(%h-dev b-ff)))
                                   `((4 ,Id-u8) (5 ,R-u8) (6 ,u1-u8)))
                                 (%pack-d! tp (fx+ ci 8) p-gemv (%cdiv R 16) 128
                                   `((0 ,(%h-dev b-wd)) (1 ,(%h-dev b-ff)) (2 ,(%h-dev b-z)))
                                   `((3 ,R-u8) (4 ,Id-u8) (5 ,u1-u8)))
                                 (%pack-d! tp (fx+ ci 9) p-rms 1 256
                                   `((0 ,(%h-dev b-z)) (1 ,(%h-dev b-wnup)) (2 ,(%h-dev b-zn)))
                                   `((3 ,R-u8) (4 ,eps-u8)))
                                 (%pack-d! tp (fx+ ci 10) p-gemv (%cdiv H 16) 128
                                   `((0 ,(%h-dev b-wout)) (1 ,(%h-dev b-zn)) (2 ,(%h-dev b-h1)))
                                   `((3 ,H-u8) (4 ,R-u8) (5 ,u0-u8)))
                                 (%pack-d! tp (fx+ ci 11) p-rn 1 256
                                   `((0 ,(%h-dev b-sp)) (1 ,(%h-dev b-h1)) (2 ,(%h-dev b-wno)) (3 ,(%h-dev b-lm)))
                                   `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list psl)))))
                                 (let ((c-lm (if st?
                                               (begin
                                                 (%pack-d! tp (fx+ ci 12) p-ns 1 256
                                                   `((0 ,(%h-dev b-h1)) (1 ,(%h-dev b-wno)) (2 ,(%h-dev b-sp)) (3 ,(%h-dev b-lm)))
                                                   `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list dsl)))))
                                                 (fx+ ci 13))
                                               (fx+ ci 12))))
                                   (%pack-d! tp c-lm p-fr (%cdiv k-fr 4) 128
                                     `((0 ,(%h-dev b-lmw)) (1 ,(%h-dev b-lm)) (2 ,(%h-dev b-frs)) (3 ,(%h-dev b-log)))
                                     `((4 ,(u32s->u8v-le (list k-fr))) (5 ,H-u8) (6 ,u0-u8)))
                                   (%pack-d! tp (fx+ c-lm 1) p-red 1 256
                                     `((0 ,(%h-dev b-log)) (1 ,(%h-dev b-frs)) (2 ,(%h-dev b-ot)) (3 ,(%h-dev b-om)))
                                     `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(f32->u8v-le it)) (6 ,(u32s->u8v-le (list si)))))
                                   (fx+ c-lm 2))))))
                         (fake-eng (vector 'eagle-test-eng))
                         (raw-buf  (make-u8vector (fx* 200 +dev-disp-bytes+) 0))
                         (pack-at!
                           (lambda (kv-len anchor-tok)
                             (eagle-pack-and-compile-rollout!
                               raw-buf plan n-steps anchor-tok kv-len #t #t #f
                               b-lo b-md b-hi b-3h b-sp b-ct b-em b-2h b-h1 -1 b-z b-zn
                               b-qk b-at b-ff b-lm b-kvk b-kvv b-frs b-log b-ot b-om
                               (pack-step-fn kv-len)))))
                    ;; Wave 1 (`draft-kv-len = 4`, cache MISS)
                    (let-values (((dag-u4 dag-n4 conc4? hit4?)
                                  (eagle-rollout-cache-get-or-compile!
                                    fake-eng 'tree8 plan n-steps 2 42 4 #t
                                    (lambda () (pack-at! 4 42)))))
                      (check conc4? => #t)
                      (check hit4? => #f)
                      ;; Compare 0-ULP vs serial at `kv-len = 4`
                      (let-values (((ser-u4 _dn4 ser-n4 _po4) (pack-at! 4 42)))
                        (let ((ot-s (make-u32vector (fx* n-steps 4) 0)) (om-s (make-f32vector (fx* n-steps 6) 0.0))
                              (ot-d (make-u32vector (fx* n-steps 4) 0)) (om-d (make-f32vector (fx* n-steps 6) 0.0)))
                          (%run-live-tape-timed! prog ser-u4 ser-n4)
                          (gpu-prog-read-u32! prog b-ot 0 ot-s (fx* n-steps 4))
                          (gpu-prog-read-f32! prog b-om 0 om-s (fx* n-steps 6))
                          (%run-live-tape-timed! prog dag-u4 dag-n4)
                          (gpu-prog-read-u32! prog b-ot 0 ot-d (fx* n-steps 4))
                          (gpu-prog-read-f32! prog b-om 0 om-d (fx* n-steps 6))
                          (check (%u32v-equal? ot-s ot-d) => #t)
                          (check (%f32v-bit-equal? om-s om-d) => #t)))
                      ;; Wave 2 (`draft-kv-len = 14`, new `anchor-tok = 99`, cache HIT with `O(n-steps)` patch!)
                      (let-values (((dag-u14 dag-n14 conc14? hit14?)
                                    (eagle-rollout-cache-get-or-compile!
                                      fake-eng 'tree8 plan n-steps 2 99 14 #t
                                      (lambda () (error "must hit rollout cache!")))))
                        (check conc14? => #t)
                        (check hit14? => #t)
                        (let-values (((ser-u14 _dn14 ser-n14 _po14) (pack-at! 14 99)))
                          (let ((ot-s (make-u32vector (fx* n-steps 4) 0)) (om-s (make-f32vector (fx* n-steps 6) 0.0))
                                (ot-d (make-u32vector (fx* n-steps 4) 0)) (om-d (make-f32vector (fx* n-steps 6) 0.0)))
                            (%run-live-tape-timed! prog ser-u14 ser-n14)
                            (gpu-prog-read-u32! prog b-ot 0 ot-s (fx* n-steps 4))
                            (gpu-prog-read-f32! prog b-om 0 om-s (fx* n-steps 6))
                            (%run-live-tape-timed! prog dag-u14 dag-n14)
                            (gpu-prog-read-u32! prog b-ot 0 ot-d (fx* n-steps 4))
                            (gpu-prog-read-f32! prog b-om 0 om-d (fx* n-steps 6))
                            (check (%u32v-equal? ot-s ot-d) => #t)
                            (check (%f32v-bit-equal? om-s om-d) => #t))
                          ;; Warm interleaved A/B timing (`24` rounds)
                          (do ((w 0 (fx+ w 1))) ((fx>= w 4))
                            (%run-live-tape-timed! prog ser-u14 ser-n14)
                            (%run-live-tape-timed! prog dag-u14 dag-n14))
                          (let ((t-ser '()) (t-dag '()))
                            (do ((r 0 (fx+ r 1))) ((fx>= r 24))
                              (if (fx= (fxand r 1) 0)
                                (begin (set! t-ser (cons (%run-live-tape-timed! prog ser-u14 ser-n14) t-ser))
                                       (set! t-dag (cons (%run-live-tape-timed! prog dag-u14 dag-n14) t-dag)))
                                (begin (set! t-dag (cons (%run-live-tape-timed! prog dag-u14 dag-n14) t-dag))
                                       (set! t-ser (cons (%run-live-tape-timed! prog ser-u14 ser-n14) t-ser)))))
                            (let* ((ms (%median-fl t-ser)) (md (%median-fl t-dag)) (sp (/ ms (max 1.0 md)))
                                   (st (eagle-rollout-dag-stats fake-eng))
                                   (bs (cdr (assq 'rollout-dag-bars-saved st)))
                                   (be (cdr (assq 'rollout-dag-bars-emit st))))
                              (check (fx>= bs 20) => #t)
                              (check (cdr (assq 'rollout-cache-hits st)) => 1)
                              (displayln (string-append
                                "G2B_EAGLE_ROLLOUT_8STEP_OK"
                                " ser_us=" (number->string (inexact->exact (round ms)))
                                " dag_us=" (number->string (inexact->exact (round md)))
                                " speedup_x=" (number->string (/ (round (* sp 100.0)) 100.0))
                                " bars_emit=" (number->string be)
                                " bars_saved=" (number->string bs)
                                " zero_ulp=#t"))))))
                      (eagle-rollout-cache-clear! fake-eng))))))
            (finally (gpu-prog-close! prog))))))

    ;; ========================================================================
    ;; G3: Empirical Live Metal 3 Audit — `1` Conc->Serial Encoder Switch vs
    ;;     `0` Encoder Switches (`Conc + 7 Explicit Barriers`) on 30L + 7-Op Tail
    ;; ========================================================================
    (test-case "G3: Empirical live Metal 3 audit of conc->serial encoder switch vs conc+7bar tail"
      (let ((prog (gpu-prog-create 64 64)))
        (when prog
          (try
            (let* ((msl0 (compose-graph-base-msl-library))
                   (msl1 (compose-graph-batch-msl-library))
                   (rc0  (gpu-prog-load-library! prog 0 msl0 1))
                   (rc   (gpu-prog-load-library! prog 1 msl1 1)))
              (check (and (fx>= rc0 0) (fx>= rc 0)) => #t)
              (let* ((p-rms (gpu-prog-resolve-pso! prog 1 "mg_eagle_rmsnorm_b1" -1 0 0 0 0))
                     (H 512) (eps-u8 (u32s->u8v-le '(#x358637BD))) (H-u8 (u32s->u8v-le (list H)))
                     (mk (lambda () (let ((b (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                                          (v (make-f32vector H 0.25)))
                                      (gpu-prog-write-f32! prog b 0 v H) b)))
                     (b-x (mk)) (b-w (mk)) (b-y0 (mk)) (b-y1 (mk)) (b-y2 (mk))
                     ;; 30L concurrent body (`3` parallel rmsnorm + `1` barrier per layer = 120 recs)
                     (body-nd (fx* 30 4))
                     (body-u8 (make-u8vector (fx* body-nd +dev-disp-bytes+) 0))
                     ;; 7-dispatch serial tail (`b-y0 -> b-y1 -> b-y0 -> ...`)
                     (tail-nd 7)
                     (tail-ser (make-u8vector (fx* tail-nd +dev-disp-bytes+) 0))
                     (tail-cnc (make-u8vector (fx* (fx* 2 tail-nd) +dev-disp-bytes+) 0))
                     (f-sw  (make-u8vector (fx* (fx+ body-nd 20) +dev-disp-bytes+) 0))
                     (f-bar (make-u8vector (fx* (fx+ body-nd 20) +dev-disp-bytes+) 0)))
                (do ((l 0 (fx+ l 1))) ((fx>= l 30))
                  (let ((base (fx* l 4)))
                    (%pack-d! body-u8 base p-rms 1 256 `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-w)) (2 ,(%h-dev b-y0))) `((3 ,H-u8) (4 ,eps-u8)))
                    (tape-record-set-concurrent! body-u8 base #t)
                    (%pack-d! body-u8 (fx+ base 1) p-rms 1 256 `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-w)) (2 ,(%h-dev b-y1))) `((3 ,H-u8) (4 ,eps-u8)))
                    (tape-record-set-concurrent! body-u8 (fx+ base 1) #t)
                    (%pack-d! body-u8 (fx+ base 2) p-rms 1 256 `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-w)) (2 ,(%h-dev b-y2))) `((3 ,H-u8) (4 ,eps-u8)))
                    (tape-record-set-concurrent! body-u8 (fx+ base 2) #t)
                    (pack-gpu-barrier-256b! body-u8 (fx+ base 3))))
                (let ((tc 0))
                  (do ((k 0 (fx+ k 1))) ((fx>= k tail-nd))
                    (let ((src (if (fx= (fxand k 1) 0) b-y0 b-y1))
                          (dst (if (fx= (fxand k 1) 0) b-y1 b-y0)))
                      (%pack-d! tail-ser k p-rms 1 256 `((0 ,(%h-dev src)) (1 ,(%h-dev b-w)) (2 ,(%h-dev dst))) `((3 ,H-u8) (4 ,eps-u8)))
                      (when (fx> k 0) (pack-gpu-barrier-256b! tail-cnc tc) (set! tc (fx+ tc 1)))
                      (%pack-d! tail-cnc tc p-rms 1 256 `((0 ,(%h-dev src)) (1 ,(%h-dev b-w)) (2 ,(%h-dev dst))) `((3 ,H-u8) (4 ,eps-u8)))
                      (tape-record-set-concurrent! tail-cnc tc #t)
                      (set! tc (fx+ tc 1))))
                  (let ((n-sw  (dag-fuse-adaptive-tapes! f-sw body-u8 body-nd #t tail-ser tail-nd #f))
                        (n-bar (dag-fuse-adaptive-tapes! f-bar body-u8 body-nd #t tail-cnc tc #t)))
                    (do ((w 0 (fx+ w 1))) ((fx>= w 6))
                      (%run-live-tape-timed! prog f-sw n-sw)
                      (%run-live-tape-timed! prog f-bar n-bar))
                    (let ((t-sw '()) (t-bar '()))
                      (do ((r 0 (fx+ r 1))) ((fx>= r 30))
                        (if (fx= (fxand r 1) 0)
                          (begin (set! t-sw  (cons (%run-live-tape-timed! prog f-sw n-sw) t-sw))
                                 (set! t-bar (cons (%run-live-tape-timed! prog f-bar n-bar) t-bar)))
                          (begin (set! t-bar (cons (%run-live-tape-timed! prog f-bar n-bar) t-bar))
                                 (set! t-sw  (cons (%run-live-tape-timed! prog f-sw n-sw) t-sw)))))
                      (let* ((msw (%median-fl t-sw)) (mbar (%median-fl t-bar))
                             (ratio (/ msw (max 1.0 mbar))))
                        (displayln (string-append
                          "G3_ENCODER_SWITCH_AUDIT"
                          " conc_to_serial_us=" (number->string (inexact->exact (round msw)))
                          " conc_plus_7bar_us=" (number->string (inexact->exact (round mbar)))
                          " speedup_x=" (number->string (/ (round (* ratio 1000.0)) 1000.0))))
                        (check (and (> msw 0.0) (> mbar 0.0)) => #t)))))))
            (finally (gpu-prog-close! prog))))))

    ;; ========================================================================
    ;; G4: Vyzo 26.02 Export & Contract Parity (`mimo-wave-coalescer`,
    ;;     `certified-super32-driver`, `eagle-tree-draft-engine`)
    ;; ========================================================================
    (test-case "G4: Vyzo 26.02 modular split export & ABI parity"
      (check +mimo-coalescer-max-streams+ => 8)
      (check +mimo-coalescer-max-streams-non-recurrent+ => 64)
      (check (mimo-coalesce-plan-admissible? #f 16 128 64 2048) => #t)
      (check (mimo-coalesce-plan-admissible? #t 8 128 64 2048 gdn-banked?: #t) => #t)
      (check (mimo-live-root-reuse-admissible? 128 128 #f #f 8 64 2048) => #t)
      (check (mimo-normalize-gdn-mask #x03 2) => #xFF)
      (check +gqa-certified-super32-lib-slot+ => 2)
      (check +certified-super32-max-batch+ => 16)
      (check (procedure? certified-super32-bank-discover!) => #t)
      (check (procedure? eagle-engine-create) => #t)
      (check (and MimoWaveCoalescer. CertifiedSuper32AttentionBank. Eagle3FrSpecTreeEngine. #t) => #t))
  ))
