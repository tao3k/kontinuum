;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1. End-to-End 1-CB Speculative Tree Commit (`emmu-kv-verify-tree-on-actuator!`, `3 CB -> 1 CB`)
;;;   G2. 1-CB Dual-Plan Concurrent Mid-Layer KV Commit (`gpu-prog-compact-emuu-kv-dual-plan!`, `2 CB -> 1 CB`)
;;;   G3. 2-Slot Double-Buffered Async Flat/Dense Prefill (`oopp-run-prefill-chunks-async!`)
;;;   G4. Zero-Alloc Cached `gdn-lineage-pool` Blit Tapes & Persistent Grow-Only SGPT Scratch Bank
;;;   G5. Simultaneous Vyzo `26.02` Split Parity (`lazy-model-extents`, `eagle-self-distiller`)

(import :std/test
        (only-in :clan/poo/object .has? .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u8v-le f32->u32-bits u8-put-u32-le! pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-alloc-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-write-u8! gpu-prog-read-u8!
                 gpu-prog-write-u32! gpu-prog-read-u32!
                 gpu-prog-copy-buf! gpu-prog-blit-pairs!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 gpu-prog-op-count gpu-prog-read-op gpu-prog-wave-state!
                 gpu-prog-runtime-bufs gpu-prog-pos gpu-prog-set-pos!
                 gpu-prog-set-stage-slot! gpu-prog-layer-emuu-kv-pos
                 gpu-prog-bind-file-slice! gpu-prog-record-weight-dtype!
                 gpu-program-stage-slot gpu-program-recur-gdn-qkv gpu-program-recur-gdn-ba
                 gpu-program-recur-inputs-saved?-set! gpu-program-recur-wave-B-set!
                 gpu-program-recur-snap-pos0-set! gpu-program-wave-gdn-readonly?-set!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave!
                 gpu-prog-compact-emuu-kv-plan!
                 gpu-prog-compact-emuu-kv-dual-plan!
                 gpu-prog-recur-snapshot!
                 gpu-prog-recur-restore!
                 gpu-prog-recur-replay!
                 gpu-prog-commit-wave-1cb!
                 gpu-prog-advance-ple-host!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 make-metal-wave-actuator)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy. new-graph-tape-encoder)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled? set-oopp-prefill-enabled!
                 current-oopp-post-chunk-hook current-oopp-post-chunk-tail-window
                 oopp-run-prefill-chunks-async!)
        (only-in :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
                 make-gdn-lineage-pool
                 gdn-pool-alloc-and-snapshot!
                 gdn-pool-alloc-and-snapshot-async!
                 gdn-pool-snapshot-slot!
                 gdn-pool-restore-slot!
                 gdn-pool-restore-slot-async!
                 gdn-pool-release-slot!
                 gdn-pool-blit-copy-async!
                 gdn-pool-drain-tickets!
                 gdn-pool-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/types
                 quaternary-gpu-manifold-pso-sgpt
                 sgpt-gpu-gate-result-mode
                 sgpt-gpu-gate-result-fault-count
                 sgpt-gpu-gate-result-fault-page-ids
                 sgpt-gpu-gate-result-indir-y
                 sgpt-gpu-gate-result-indir-z)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/objects
                 quaternary-gpu-manifold-create
                 quaternary-gpu-sgpt-eval-gate!
                 quaternary-gpu-manifold-stats
                 quaternary-gpu-manifold-close!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/tree
                 make-emmu-kv-tree
                 emmu-kv-verify-tree-on-actuator!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents
                 lazy-model-slot-bounds-valid?
                 lazy-model-floor-budget-valid?
                 lazy-model-extents-sealed?
                 gguf-index-model-extents
                 lazy-model-physical-floor-report
                 lazy-model-attach-ctx
                 lazy-model-extents-fault-count
                 reset-lazy-model-extents-fault-count!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/eagle-self-distiller
                 make-eagle-distill-chunk
                 eagle-distill-chunk-len
                 eagle-distiller-workspace-bytes
                 eagle-distiller-build-freq-table
                 EagleSelfDistiller.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/eagle-self-distiller-codec
                 %eagle-init-uniform-f32!
                 %eagle-init-fc-residual-prior!)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-alloc-scratch! mg-alloc-decode-scratch! mg-emit!
                 +mg-op-embed+ +mg-op-rmsnorm+ +mg-op-qkv-prep+
                 +mg-op-gdn-conv-silu+ +mg-op-gdn-l2norm-qk+ +mg-op-gdn-recurrence+))

(export spec-1cb-dual-kv-async-flat-pool-sgpt-and-vyzo-pbt-test)

(def (%now-us) => :flonum (fl* 1e6 (host-clock-now-s)))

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

(def (%fill-f32 (n : :fixnum) (seed : :fixnum) (scale : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (let ((r (fxand (fx+ (fx* i 1103515245) (fx* seed 12345)) #xFFFF)))
        (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact r) 32768.0) 1.0) scale))))))

(def (%fill-u8 (n : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u)
      (u8vector-set! u i (fxand (fx+ (fx* i 37) (fx* seed 23) 11) #xFF)))))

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

(def +test-wfile+
  "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch/spec-1cb-dual-kv-weights.bin")

(def (%make-w-writer)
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
        (create-directory* (path-directory +test-wfile+))
        (call-with-output-file [path: +test-wfile+ truncate: #t]
          (lambda (p) (for-each (lambda (u) (write-subu8vector u 0 (u8vector-length u) p)) (reverse chunks))))
        (map (lambda (sp)
               (gpu-prog-record-weight-dtype!
                 prog (gpu-prog-bind-file-slice! prog +test-wfile+ (car sp) (cdr sp)) 0))
             spans)))))

(def (%make-hybrid-gdn-gqa-prog (n-gdn : :fixnum) (n-attn : :fixnum) (private-state? : :boolean))
  (let* ((nk 2) (nv 4) (dk 128) (n-ch (fx* (fx+ (fx* 2 nk) nv) dk))
         (qkv-str (fx* n-ch 4)) (ba-str (fx* nv 2 4))
         (s-elems (fx* nv dk dk)) (c-elems (fx* n-ch 4))
         (kv-heads 4) (hd 128) (kv-stride (fx* kv-heads hd))
         (kv-cap 64) (kv-bytes (fx* kv-cap kv-stride 2))
         (storage (if private-state? 1 0))
         (mg (gpu-prog-create #f 128)))
    (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
    (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
    (let-values (((add-w! bind-ws!) (%make-w-writer)))
      (let* ((sp-conv (add-w! (%fill-f32 (fx* n-ch 4) 17 0.06)))
             (sp-alog (add-w! (%fill-f32 nv 19 0.04)))
             (sp-dt   (add-w! (%fill-f32 nv 21 0.04)))
             (sp-zero (add-w! (make-f32vector nv 0.0)))
             (ws      (bind-ws! mg (list sp-conv sp-alog sp-dt sp-zero)))
             (w-conv (car ws)) (w-alog (cadr ws)) (w-dt (caddr ws)) (w-zero (cadddr ws))
             (b-q (mg-alloc-scratch! mg (fx* kv-stride 4)))
             (b-k (mg-alloc-scratch! mg (fx* kv-stride 4)))
             (b-v (mg-alloc-scratch! mg (fx* kv-stride 4)))
             (gdn-bufs
               (let lp ((l 0) (acc '()))
                 (if (fx>= l n-gdn) (reverse acc)
                   (let ((bqkv (mg-alloc-decode-scratch! mg qkv-str))
                         (bba  (mg-alloc-decode-scratch! mg ba-str))
                         (by   (mg-alloc-decode-scratch! mg (fx* nv dk 4)))
                         (cs   (gpu-prog-alloc-raw-buf! mg (fx* c-elems 4) storage))
                         (ss   (gpu-prog-alloc-raw-buf! mg (fx* s-elems 4) storage)))
                     (mg-emit! mg +mg-op-gdn-conv-silu+ (list bqkv cs) (list w-conv) (list n-ch) '())
                     (mg-emit! mg +mg-op-gdn-l2norm-qk+ (list bqkv) '() (list nk nv) (list 1e-6))
                     (mg-emit! mg +mg-op-gdn-recurrence+ (list bqkv bba ss by)
                               (list w-alog w-dt w-zero) (list nk nv dk 0) (list 1e-6))
                     (lp (fx+ l 1) (cons (cons cs ss) acc))))))
             (kv-bufs
               (let lp ((l 0) (acc '()))
                 (if (fx>= l n-attn) (reverse acc)
                   (let ((kk (gpu-prog-alloc-raw-buf! mg kv-bytes storage))
                         (kv (gpu-prog-alloc-raw-buf! mg kv-bytes storage)))
                     (mg-emit! mg +mg-op-qkv-prep+ (list b-q b-k b-v kk kv) '()
                               (list kv-heads kv-heads hd 0 kv-cap 0) (list 10000.0 1e-6))
                     (lp (fx+ l 1) (cons (cons kk kv) acc)))))))
        (values mg gdn-bufs kv-bufs n-ch nv c-elems s-elems kv-bytes)))))

(def spec-1cb-dual-kv-async-flat-pool-sgpt-and-vyzo-pbt-test
  (test-suite "1-CB Spec Commit, 1-CB Dual-Plan KV, 2-Slot Async Flat Prefill, Pool/SGPT Cache & Vyzo PBT"

    ;; G1: End-to-End 1-CB Speculative Tree Commit via `emmu-kv-verify-tree-on-actuator!` (`3 CB -> 1 CB`)
    (test-case "G1: Live Metal 3 1-CB Speculative Tree Commit (0-ULP & Warm A/B)"
      ;; 1a. Verify `make-metal-wave-actuator` exposes `.commit-wave-1cb!` & `.advance-ple-host!`
      (let-values (((mg gdn-s kv-s n-ch nv c-elems s-elems kv-bytes)
                    (%make-hybrid-gdn-gqa-prog 12 6 #f)))
        (unwind-protect
          (let* ((nops (gpu-prog-op-count mg))
                 (tenc (new-graph-tape-encoder
                         nops
                         (lambda (i out) (gpu-prog-read-op mg i out))
                         (lambda (ls fn sk ht tt hb b64) (gpu-prog-resolve-pso! mg ls fn sk ht tt hb b64))
                         (lambda (tp nd mr) (gpu-prog-submit-tape! mg tp nd mr))
                         (lambda (ws4) (gpu-prog-wave-state! mg ws4))
                         DispatchPolicy.
                         (lambda () (gpu-prog-runtime-bufs mg))))
                 (act  (make-metal-wave-actuator mg)))
            (check (.has? act .commit-wave-1cb!) => #t)
            (check (.has? act .advance-ple-host!) => #t)
            ;; Prepare branching tree (`B = 6`: root 0 -> [1->2, 3->4->5], accept path [0, 3, 4] => `ncmp? = #t`)
            (let* ((B 6) (pos0 4)
                   (toks  (s32vector 10 11 12 20 21 22))
                   (pars  (s32vector -1  0  1  0  3  4))
                   (out-a (make-s32vector 8 0))
                   (out-b (make-s32vector 8 0))
                   (meta4 (make-u32vector 4 0))
                   (qkv-p (%fill-f32 (fx* B n-ch) 51 0.05))
                   (ba-p  (%fill-f32 (fx* B nv 2) 52 0.05))
                   (stg-q (gpu-prog-alloc-raw-buf! mg (fx* B n-ch 4) 0))
                   (stg-b (gpu-prog-alloc-raw-buf! mg (fx* B nv 2 4) 0))
                   (_stg  (begin
                            (gpu-prog-write-f32! mg stg-q 0 qkv-p (fx* B n-ch))
                            (gpu-prog-write-f32! mg stg-b 0 ba-p  (fx* B nv 2))))
                   (kv-p  (%fill-u8 kv-bytes 53))
                   (cs-p  (%fill-u8 (fx* c-elems 4) 54))
                   (ss-p  (%fill-u8 (fx* s-elems 4) 55))
                   (seed-all!
                     (lambda ()
                       (gpu-prog-set-pos! mg pos0)
                       (gpu-prog-begin-wave! mg toks B 1 #f)
                       (let ((gdn-qkv (gpu-program-recur-gdn-qkv mg))
                             (gdn-ba  (gpu-program-recur-gdn-ba mg)))
                         (for-each (lambda (p)
                                     (gpu-prog-write-u8! mg (car p) 0 cs-p (fx* c-elems 4))
                                     (gpu-prog-write-u8! mg (cdr p) 0 ss-p (fx* s-elems 4)))
                                   gdn-s)
                         (for-each (lambda (p)
                                     (gpu-prog-write-u8! mg (car p) 0 kv-p kv-bytes)
                                     (gpu-prog-write-u8! mg (cdr p) 0 kv-p kv-bytes))
                                   kv-s)
                         (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length gdn-qkv)))
                           (gpu-prog-copy-buf! mg stg-q 0 mg (vector-ref gdn-qkv i) 0 (fx* B n-ch 4))
                           (gpu-prog-copy-buf! mg stg-b 0 mg (vector-ref gdn-ba  i) 0 (fx* B nv 2 4)))
                         (set! (gpu-program-recur-inputs-saved? mg) #t)
                         (set! (gpu-program-recur-wave-B mg) B)
                         (set! (gpu-program-recur-snap-pos0 mg) pos0)
                         (set! (gpu-program-wave-gdn-readonly? mg) 2))))
                   (read-snap
                     (lambda ()
                       (append
                         (map (lambda (p)
                                (let ((u1 (make-u8vector (fx* c-elems 4) 0))
                                      (u2 (make-u8vector (fx* s-elems 4) 0)))
                                  (gpu-prog-read-u8! mg (car p) 0 u1 (fx* c-elems 4))
                                  (gpu-prog-read-u8! mg (cdr p) 0 u2 (fx* s-elems 4))
                                  (cons u1 u2)))
                              gdn-s)
                         (map (lambda (p)
                                (let ((u1 (make-u8vector kv-bytes 0))
                                      (u2 (make-u8vector kv-bytes 0)))
                                  (gpu-prog-read-u8! mg (car p) 0 u1 kv-bytes)
                                  (gpu-prog-read-u8! mg (cdr p) 0 u2 kv-bytes)
                                  (cons u1 u2)))
                              kv-s))))
                   ;; Mock forward pass returning predictions that match branch `[0 -> 3 -> 4]` (`n-acc = 3`, `ncmp? = #t`)
                   (fwd-fn
                     (lambda (_toks _n _lm _akb _plan preds m4)
                       (u32vector-set! m4 0 0)
                       (s32vector-set! preds 0 20) ;; matches node 3 (parent 0)
                       (s32vector-set! preds 3 21) ;; matches node 4 (parent 3)
                       (s32vector-set! preds 4 99) ;; mismatch vs node 5 (22) -> accepts 3 tokens [20, 21, 99]
                       0))
                   (st-a (make-emmu-kv-tree 128))
                   (st-b (make-emmu-kv-tree 128))
                   (multi-cbs 0) (one-cbs 0))
              (seed-all!)
              (let-values (((na1 nf1)
                            (emmu-kv-verify-tree-on-actuator!
                              st-a toks pars #f B 0 0.0 1 out-a meta4
                              fwd-fn
                              (lambda (pl) (set! multi-cbs (fx+ multi-cbs 1)) (gpu-prog-compact-emuu-kv-plan! mg pl))
                              (lambda (p) (gpu-prog-set-pos! mg p))
                              (lambda () (gpu-prog-pos mg))
                              (lambda () #t)
                              (lambda () (gpu-prog-recur-snapshot! mg))
                              (lambda () (gpu-prog-recur-restore! mg))
                              (lambda (na . rest)
                                (set! multi-cbs (fx+ multi-cbs 1))
                                (if (pair? rest)
                                  (gpu-prog-recur-replay! mg na (car rest) (cadr rest))
                                  (gpu-prog-recur-replay! mg na)))
                              (lambda (_t _te _se) (values 0 0))
                              #f #f #f #f #f #f #f)))
                (let ((snap-multi (read-snap))
                      (pos-multi  (gpu-prog-pos mg)))
                  (seed-all!)
                  (let-values (((na2 nf2)
                                (emmu-kv-verify-tree-on-actuator!
                                  st-b toks pars #f B 0 0.0 1 out-b meta4
                                  fwd-fn
                                  (lambda (pl) (error "should-not-call-separate-compact" pl))
                                  (lambda (p) (gpu-prog-set-pos! mg p))
                                  (lambda () (gpu-prog-pos mg))
                                  (lambda () #t)
                                  (lambda () (gpu-prog-recur-snapshot! mg))
                                  (lambda () (gpu-prog-recur-restore! mg))
                                  (lambda (_na . _rest) (error "should-not-call-separate-replay"))
                                  (lambda (_t _te _se) (values 0 0))
                                  #f #f #f #f #f
                                  (lambda (na inc-r? pl nc? rr?)
                                    (set! one-cbs (fx+ one-cbs 1))
                                    (gpu-prog-commit-wave-1cb! mg na inc-r? pl nc? rr?))
                                  (lambda () (gpu-prog-advance-ple-host! mg)))))
                    (let ((snap-1cb (read-snap))
                          (pos-1cb  (gpu-prog-pos mg)))
                      (check nf1 => 0)
                      (check nf2 => 0)
                      (check na1 => 3)
                      (check na2 => 3)
                      (check pos-multi => pos-1cb)
                      (check multi-cbs => 2)
                      (check one-cbs   => 1)
                      (check (equal? (s32vector->list out-a) (s32vector->list out-b)) => #t)
                      (let ((eq-all?
                              (let lp ((xs snap-multi) (ys snap-1cb))
                                (if (null? xs) #t
                                  (and (%u8-bit-equal? (caar xs) (caar ys) (u8vector-length (caar xs)))
                                       (%u8-bit-equal? (cdar xs) (cdar ys) (u8vector-length (cdar xs)))
                                       (lp (cdr xs) (cdr ys)))))))
                        (check eq-all? => #t))))))))
          (gpu-prog-close! mg)))
      ;; 1b. Warm Interleaved A/B Timing on `Private` GPU Buffers (12 GDN + 6 Attn)
      (let-values (((mg _gdn _kv n-ch nv _ce _se _kvb)
                    (%make-hybrid-gdn-gqa-prog 12 6 #t)))
        (unwind-protect
          (let* ((B 6) (pos0 4)
                 (toks (s32vector 10 11 12 20 21 22))
                 (plan (%make-compact-plan pos0 B '(0 3 4)))
                 (run-2cb!
                   (lambda ()
                     (set! (gpu-program-wave-gdn-readonly? mg) 2)
                     (let ((t0 (%now-us)))
                       (gpu-prog-compact-emuu-kv-plan! mg plan)
                       (gpu-prog-recur-replay! mg 3 plan #t)
                       (fl- (%now-us) t0))))
                 (run-1cb!
                   (lambda ()
                     (set! (gpu-program-wave-gdn-readonly? mg) 2)
                     (let ((t0 (%now-us)))
                       (gpu-prog-commit-wave-1cb! mg 3 #f plan #t #t)
                       (fl- (%now-us) t0)))))
            (gpu-prog-set-pos! mg pos0)
            (gpu-prog-begin-wave! mg toks B 1 #f)
            (set! (gpu-program-recur-inputs-saved? mg) #t)
            (set! (gpu-program-recur-wave-B mg) B)
            (set! (gpu-program-recur-snap-pos0 mg) pos0)
            (do ((w 0 (fx+ w 1))) ((fx>= w 4)) (run-2cb!) (run-1cb!))
            (let ((ts2 '()) (ts1 '()))
              (do ((i 0 (fx+ i 1))) ((fx>= i 15))
                (if (fx= (fxand i 1) 0)
                  (begin (set! ts2 (cons (run-2cb!) ts2)) (set! ts1 (cons (run-1cb!) ts1)))
                  (begin (set! ts1 (cons (run-1cb!) ts1)) (set! ts2 (cons (run-2cb!) ts2)))))
              (let* ((m2 (%median-f64 ts2))
                     (m1 (%median-f64 ts1))
                     (sp (fl/ m2 (flmax 1.0 m1))))
                (displayln "G1_SPEC_1CB_COMMIT: multi-cb=" (round m2) "us 1-cb=" (round m1)
                           "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                (check (fl>= sp 1.25) => #t))))
          (gpu-prog-close! mg))))

    ;; G2: 1-CB Dual-Plan Concurrent Mid-Layer KV Compaction (`2 CB -> 1 CB`, 0 barriers)
    (test-case "G2: Live Metal 3 1-CB Dual-Plan Mid-Layer KV Commit (0-ULP & Warm A/B)"
      ;; 2a. 0-ULP Parity on `Shared` 16-Layer KV Buffers (8 prefix + 8 tail)
      (let-values (((mg _gdn kv-s _nch _nv _ce _se kv-bytes)
                    (%make-hybrid-gdn-gqa-prog 0 16 #f)))
        (unwind-protect
          (let* ((exit-op 8) (nops (gpu-prog-op-count mg))
                 (pl-pre  (%make-compact-plan 4 8 '(0 2 5 7)))
                 (pl-tail (%make-compact-plan 4 4 '(0 1 3)))
                 (init-u8 (%fill-u8 kv-bytes 71))
                 (seed!   (lambda ()
                            (for-each (lambda (p)
                                        (gpu-prog-write-u8! mg (car p) 0 init-u8 kv-bytes)
                                        (gpu-prog-write-u8! mg (cdr p) 0 init-u8 kv-bytes))
                                      kv-s)))
                 (read-kv (lambda ()
                            (map (lambda (p)
                                   (let ((u1 (make-u8vector kv-bytes 0))
                                         (u2 (make-u8vector kv-bytes 0)))
                                     (gpu-prog-read-u8! mg (car p) 0 u1 kv-bytes)
                                     (gpu-prog-read-u8! mg (cdr p) 0 u2 kv-bytes)
                                     (cons u1 u2)))
                                 kv-s))))
            (seed!)
            (let ((r1 (gpu-prog-compact-emuu-kv-plan! mg pl-pre 0 exit-op))
                  (r2 (gpu-prog-compact-emuu-kv-plan! mg pl-tail exit-op nops))
                  (ref (read-kv)))
              (check r1 => 0)
              (check r2 => 0)
              (seed!)
              (let ((rd (gpu-prog-compact-emuu-kv-dual-plan! mg pl-pre pl-tail exit-op))
                    (got (read-kv)))
                (check rd => 0)
                (let ((ok? (let lp ((xs ref) (ys got))
                             (if (null? xs) #t
                               (and (%u8-bit-equal? (caar xs) (caar ys) kv-bytes)
                                    (%u8-bit-equal? (cdar xs) (cdar ys) kv-bytes)
                                    (lp (cdr xs) (cdr ys)))))))
                  (check ok? => #t)))))
          (gpu-prog-close! mg)))
      ;; 2b. Warm Interleaved A/B Timing on `Private` 24-Layer KV Buffers
      (let-values (((mg _gdn _kv _nch _nv _ce _se _kvb)
                    (%make-hybrid-gdn-gqa-prog 0 24 #t)))
        (unwind-protect
          (let* ((exit-op 12) (nops (gpu-prog-op-count mg))
                 (pl-pre  (%make-compact-plan 4 8 '(0 2 5 7)))
                 (pl-tail (%make-compact-plan 4 4 '(0 1 3)))
                 (run-2!  (lambda ()
                            (let ((t0 (%now-us)))
                              (gpu-prog-compact-emuu-kv-plan! mg pl-pre 0 exit-op)
                              (gpu-prog-compact-emuu-kv-plan! mg pl-tail exit-op nops)
                              (fl- (%now-us) t0))))
                 (run-1!  (lambda ()
                            (let ((t0 (%now-us)))
                              (gpu-prog-compact-emuu-kv-dual-plan! mg pl-pre pl-tail exit-op)
                              (fl- (%now-us) t0)))))
            (do ((w 0 (fx+ w 1))) ((fx>= w 4)) (run-2!) (run-1!))
            (let ((ts2 '()) (ts1 '()))
              (do ((i 0 (fx+ i 1))) ((fx>= i 15))
                (if (fx= (fxand i 1) 0)
                  (begin (set! ts2 (cons (run-2!) ts2)) (set! ts1 (cons (run-1!) ts1)))
                  (begin (set! ts1 (cons (run-1!) ts1)) (set! ts2 (cons (run-2!) ts2)))))
              (let* ((m2 (%median-f64 ts2))
                     (m1 (%median-f64 ts1))
                     (sp (fl/ m2 (flmax 1.0 m1))))
                (displayln "G2_DUAL_PLAN_KV_1CB: 2-cb=" (round m2) "us 1-cb=" (round m1)
                           "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                (check (fl>= sp 1.25) => #t))))
          (gpu-prog-close! mg))))

    ;; G3: 2-Slot Double-Buffered Async Flat/Dense Prefill (`oopp-run-prefill-chunks-async!`)
    (test-case "G3: Live Metal 3 2-Slot Async Flat Prefill (0-ULP & Slot Alternation)"
      (let* ((V 64) (H 64) (nh 2) (hd 32) (kv-cap 512) (kv-bytes (fx* kv-cap nh hd 2))
             (mg (gpu-prog-create #f kv-cap)))
        (unwind-protect
          (begin
            (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
            (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
            (let-values (((add-w! bind-ws!) (%make-w-writer)))
              (let* ((sp-emb (add-w! (%fill-f32 (fx* V H) 81 0.1)))
                     (sp-rms (add-w! (%fill-f32 H 82 1.0)))
                     (ws     (bind-ws! mg (list sp-emb sp-rms)))
                     (w-emb  (car ws)) (w-rms (cadr ws))
                     (b-x    (mg-alloc-scratch! mg (fx* H 4)))
                     (b-q    (mg-alloc-scratch! mg (fx* H 4)))
                     (b-k    (mg-alloc-scratch! mg (fx* H 4)))
                     (b-v    (mg-alloc-scratch! mg (fx* H 4)))
                     (kk     (gpu-prog-alloc-raw-buf! mg kv-bytes 0))
                     (kv     (gpu-prog-alloc-raw-buf! mg kv-bytes 0)))
                (mg-emit! mg +mg-op-embed+ (list b-x) (list w-emb) (list H V) '())
                (mg-emit! mg +mg-op-rmsnorm+ (list b-x b-q) (list w-rms) (list H) (list 1e-6))
                (mg-emit! mg +mg-op-rmsnorm+ (list b-x b-k) (list w-rms) (list H) (list 1e-6))
                (mg-emit! mg +mg-op-rmsnorm+ (list b-x b-v) (list w-rms) (list H) (list 1e-6))
                (mg-emit! mg +mg-op-qkv-prep+ (list b-q b-k b-v kk kv) '()
                          (list nh nh hd 0 kv-cap 0) (list 10000.0 1e-6))
                (let* ((nops (gpu-prog-op-count mg))
                       (slots-seen '())
                       (tenc (new-graph-tape-encoder
                               nops
                               (lambda (i out) (gpu-prog-read-op mg i out))
                               (lambda (ls fn sk ht tt hb b64) (gpu-prog-resolve-pso! mg ls fn sk ht tt hb b64))
                               (lambda (tp nd mr)
                                 (set! slots-seen (cons (gpu-program-stage-slot mg) slots-seen))
                                 (gpu-prog-submit-tape! mg tp nd mr))
                               (lambda (ws4) (gpu-prog-wave-state! mg ws4))
                               DispatchPolicy.
                               (lambda () (gpu-prog-runtime-bufs mg))))
                       (P 384)
                       (toks (let ((v (make-s32vector P 0)))
                               (do ((i 0 (fx+ i 1))) ((fx>= i P) v)
                                 (s32vector-set! v i (fxmodulo (fx+ (fx* i 7) 3) V)))))
                       (chunks '(64 64 64 64 64 64))
                       (z-kv (make-u8vector kv-bytes 0))
                       (old-en (oopp-prefill-enabled?)))
                  (unwind-protect
                    (begin
                      (set-oopp-prefill-enabled! #f)
                      ;; Baseline: force sync via post-chunk hook over full window
                      (gpu-prog-set-pos! mg 0)
                      (gpu-prog-write-u8! mg kk 0 z-kv kv-bytes)
                      (gpu-prog-write-u8! mg kv 0 z-kv kv-bytes)
                      (let ((hook-calls 0))
                        (let ((rc-sync
                                (parameterize ((current-oopp-post-chunk-hook
                                                 (lambda (_p _c0 _cb _tot) (set! hook-calls (fx+ hook-calls 1))))
                                               (current-oopp-post-chunk-tail-window P))
                                  (oopp-run-prefill-chunks-async! mg tenc toks 0 chunks P #f)))
                              (ref-k (make-u8vector kv-bytes 0))
                              (ref-v (make-u8vector kv-bytes 0)))
                          (check rc-sync => 0)
                          (check hook-calls => 6)
                          (gpu-prog-read-u8! mg kk 0 ref-k kv-bytes)
                          (gpu-prog-read-u8! mg kv 0 ref-v kv-bytes)
                          ;; 2-slot double-buffered async flat prefill
                          (set! slots-seen '())
                          (gpu-prog-set-pos! mg 0)
                          (gpu-prog-write-u8! mg kk 0 z-kv kv-bytes)
                          (gpu-prog-write-u8! mg kv 0 z-kv kv-bytes)
                          (let ((rc-async (oopp-run-prefill-chunks-async! mg tenc toks 0 chunks P #f))
                                (got-k (make-u8vector kv-bytes 0))
                                (got-v (make-u8vector kv-bytes 0)))
                            (check rc-async => 0)
                            (check (gpu-prog-pos mg) => P)
                            (check (gpu-program-stage-slot mg) => 0)
                            (check (reverse slots-seen) => '(0 1 0 1 0 1))
                            (gpu-prog-read-u8! mg kk 0 got-k kv-bytes)
                            (gpu-prog-read-u8! mg kv 0 got-v kv-bytes)
                            (unless (%u8-bit-equal? ref-k got-k kv-bytes)
                              (let lp ((i 0))
                                (when (fx< i kv-bytes)
                                  (if (not (fx= (u8vector-ref ref-k i) (u8vector-ref got-k i)))
                                    (displayln "G3_DIFF_K: byte=" i " tok=" (fxquotient i (fx* nh hd 2))
                                               " ref=" (u8vector-ref ref-k i) " got=" (u8vector-ref got-k i))
                                    (lp (fx+ i 1))))))
                            (check (%u8-bit-equal? ref-k got-k kv-bytes) => #t)
                            (check (%u8-bit-equal? ref-v got-v kv-bytes) => #t)
                            (displayln "G3_ASYNC_FLAT_PREFILL: 0-ULP=PASS slots=" (reverse slots-seen))))))
                    (set-oopp-prefill-enabled! old-en))))))
          (gpu-prog-close! mg))))

    ;; G4: Cached `gdn-lineage-pool` Blit Tapes & Persistent Grow-Only SGPT Scratch Bank
    (test-case "G4: Live Metal 3 Cached GDN Pool Tapes & Persistent SGPT Bank (0-ULP & Warm A/B)"
      ;; G4a: `gdn-lineage-pool` 0-ULP + zero-alloc cached tape parity
      (let-values (((mg gdn-s _kv _nch _nv c-elems s-elems _kvb)
                    (%make-hybrid-gdn-gqa-prog 16 0 #f)))
        (unwind-protect
          (let* ((pool (make-gdn-lineage-pool mg 4))
                 (cbytes (fx* c-elems 4))
                 (sbytes (fx* s-elems 4))
                 (cs0 (%fill-u8 cbytes 91))
                 (ss0 (%fill-u8 sbytes 92))
                 (cs1 (%fill-u8 cbytes 93))
                 (ss1 (%fill-u8 sbytes 94)))
            (gpu-prog-set-pos! mg 12)
            (for-each (lambda (p)
                        (gpu-prog-write-u8! mg (car p) 0 cs0 cbytes)
                        (gpu-prog-write-u8! mg (cdr p) 0 ss0 sbytes))
                      gdn-s)
            (let ((s0 (gdn-pool-alloc-and-snapshot! pool -1 7 42)))
              (check (fx>= s0 0) => #t)
              ;; Mutate live GDN buffers
              (for-each (lambda (p)
                          (gpu-prog-write-u8! mg (car p) 0 cs1 cbytes)
                          (gpu-prog-write-u8! mg (cdr p) 0 ss1 sbytes))
                        gdn-s)
              ;; Async restore + drain -> 0-ULP identical to `cs0`/`ss0`
              (let-values (((rc rpos rep rtok) (gdn-pool-restore-slot-async! pool s0 0 7)))
                (check rc => 0)
                (check rpos => 12)
                (check rep => 7)
                (check rtok => 42)
                (gdn-pool-drain-tickets! pool)
                (let ((ok? (let lp ((xs gdn-s))
                             (if (null? xs) #t
                               (let ((u1 (make-u8vector cbytes 0))
                                     (u2 (make-u8vector sbytes 0)))
                                 (gpu-prog-read-u8! mg (caar xs) 0 u1 cbytes)
                                 (gpu-prog-read-u8! mg (cdar xs) 0 u2 sbytes)
                                 (and (%u8-bit-equal? u1 cs0 cbytes)
                                      (%u8-bit-equal? u2 ss0 sbytes)
                                      (lp (cdr xs))))))))
                  (check ok? => #t)))
              ;; Also verify reusable 256B `gdn-pool-blit-copy-async!`
              (check (gdn-pool-blit-copy-async! pool (caar gdn-s) 0 (caar (cdr gdn-s)) 0 cbytes) => 0)
              (gdn-pool-drain-tickets! pool)
              ;; Release + re-snapshot into same slot (reuses cached pre-packed tape!)
              (check (gdn-pool-release-slot! pool s0) => #t)
              (check (gdn-pool-snapshot-slot! pool s0 -1 8 43) => 0)
              (let-values (((rc2 _p _e _t) (gdn-pool-restore-slot! pool s0 0 8)))
                (check rc2 => 0))
              (check (gdn-pool-release-slot! pool s0) => #t)))
          (gpu-prog-close! mg)))
      ;; G4b: `quaternary-gpu-sgpt-eval-gate!` Persistent Grow-Only Scratch Bank (0-ULP + Warm A/B)
      (let ((mg (gpu-prog-create #f 64)))
        (unwind-protect
          (let* ((mf (quaternary-gpu-manifold-create mg))
                 (pso (quaternary-gpu-manifold-pso-sgpt mf))
                 (tape (make-u8vector +dev-disp-bytes+ 0))
                 ;; Reference baseline replicating old 7-buffer per-call alloc+free path
                 (eval-alloc-baseline!
                   (lambda (q kmin kmax flg ep nb dh fcap)
                     (let* ((bq    (gpu-prog-alloc-buf! mg (fxmax 64 (fx* dh 4)) 0))
                            (bkmin (gpu-prog-alloc-buf! mg (fxmax 64 (fx* (fx* nb dh) 4)) 0))
                            (bkmax (gpu-prog-alloc-buf! mg (fxmax 64 (fx* (fx* nb dh) 4)) 0))
                            (bflg  (gpu-prog-alloc-buf! mg (fxmax 64 (fx* nb 4)) 0))
                            (bep   (gpu-prog-alloc-buf! mg (fxmax 64 (fx* nb 4)) 0))
                            (bfid  (gpu-prog-alloc-buf! mg (fxmax 64 (fx* fcap 4)) 0))
                            (bind  (gpu-prog-alloc-buf! mg 64 0)))
                       (unwind-protect
                         (begin
                           (gpu-prog-write-f32! mg bq 0 q dh)
                           (gpu-prog-write-f32! mg bkmin 0 kmin (fx* nb dh))
                           (gpu-prog-write-f32! mg bkmax 0 kmax (fx* nb dh))
                           (gpu-prog-write-u32! mg bflg 0 flg nb)
                           (gpu-prog-write-u32! mg bep  0 ep  nb)
                           (pack-gpu-dispatch-256b!
                             tape 0 +dev-disp-tg+ pso 1 1 1 128 1 1
                             (list (list 0 (bitwise-ior +dev-buf-device+ bq))
                                   (list 1 (bitwise-ior +dev-buf-device+ bkmin))
                                   (list 2 (bitwise-ior +dev-buf-device+ bkmax))
                                   (list 3 (bitwise-ior +dev-buf-device+ bflg))
                                   (list 4 (bitwise-ior +dev-buf-device+ bep))
                                   (list 5 (bitwise-ior +dev-buf-device+ bfid))
                                   (list 6 (bitwise-ior +dev-buf-device+ bind)))
                             (list (list 7 nb) (list 8 dh)
                                   (list 9 500) (list 10 100) (list 11 100)
                                   (list 12 2) (list 13 (f32->u32-bits 0.1))
                                   (list 14 fcap)))
                           (let ((tk (gpu-prog-submit-tape! mg tape 1)))
                             (gpu-prog-wait-ticket! mg tk)
                             (let ((iv (make-u32vector 4 0)))
                               (gpu-prog-read-u32! mg bind 0 iv 3)
                               (let* ((cnt (u32vector-ref iv 0))
                                      (fv  (make-u32vector (fxmax 1 cnt) 0)))
                                 (when (fx> cnt 0) (gpu-prog-read-u32! mg bfid 0 fv cnt))
                                 (let lp ((i 0) (acc '()))
                                   (if (fx>= i cnt) (values cnt (reverse acc))
                                     (lp (fx+ i 1) (cons (u32vector-ref fv i) acc))))))))
                         (for-each (lambda (b) (when (fx>= b 0) (gpu-prog-free-buf! mg b)))
                                   (list bq bkmin bkmax bflg bep bfid bind)))))))
            (unwind-protect
              (begin
                ;; 0-ULP Check across TWO different geometries (triggers grow-only resize!)
                (for-each
                  (lambda (cfg)
                    (let* ((nb (car cfg)) (dh (cadr cfg)) (fcap (caddr cfg))
                           (q    (%fill-f32 dh 101 0.5))
                           (kmin (%fill-f32 (fx* nb dh) 102 0.25))
                           (kmax (let ((v (make-f32vector (fx* nb dh) 0.0)))
                                   (do ((i 0 (fx+ i 1))) ((fx>= i (fx* nb dh)) v)
                                     (f32vector-set! v i (fl+ (f32vector-ref kmin i) 0.5)))))
                           (flg  (make-u32vector nb 1))
                           (ep   (make-u32vector nb 2)))
                      (let-values (((ref-cnt ref-ids) (eval-alloc-baseline! q kmin kmax flg ep nb dh fcap)))
                        (let ((res (quaternary-gpu-sgpt-eval-gate!
                                     mf q kmin kmax flg ep nb dh 500 100 100 2 0.1 fcap)))
                          (check (sgpt-gpu-gate-result-fault-count res) => ref-cnt)
                          (check (sgpt-gpu-gate-result-fault-page-ids res) => ref-ids)))))
                  '((8 64 8) (32 128 16)))
                ;; Warm Interleaved A/B Timing (32 blocks x 128 d_head)
                (let* ((nb 32) (dh 128) (fcap 16)
                       (q    (%fill-f32 dh 111 0.5))
                       (kmin (%fill-f32 (fx* nb dh) 112 0.25))
                       (kmax (let ((v (make-f32vector (fx* nb dh) 0.0)))
                               (do ((i 0 (fx+ i 1))) ((fx>= i (fx* nb dh)) v)
                                 (f32vector-set! v i (fl+ (f32vector-ref kmin i) 0.5)))))
                       (flg  (make-u32vector nb 1))
                       (ep   (make-u32vector nb 2))
                       (run-base! (lambda ()
                                    (let ((t0 (%now-us)))
                                      (eval-alloc-baseline! q kmin kmax flg ep nb dh fcap)
                                      (fl- (%now-us) t0))))
                       (run-bank! (lambda ()
                                    (let ((t0 (%now-us)))
                                      (quaternary-gpu-sgpt-eval-gate!
                                        mf q kmin kmax flg ep nb dh 500 100 100 2 0.1 fcap)
                                      (fl- (%now-us) t0)))))
                  (do ((w 0 (fx+ w 1))) ((fx>= w 5)) (run-base!) (run-bank!))
                  (let ((tb '()) (tp '()))
                    (do ((i 0 (fx+ i 1))) ((fx>= i 25))
                      (if (fx= (fxand i 1) 0)
                        (begin (set! tb (cons (run-base!) tb)) (set! tp (cons (run-bank!) tp)))
                        (begin (set! tp (cons (run-bank!) tp)) (set! tb (cons (run-base!) tb)))))
                    (let* ((mb (%median-f64 tb))
                           (mp (%median-f64 tp))
                           (sp (fl/ mb (flmax 1.0 mp))))
                      (displayln "G4_SGPT_PERSISTENT_BANK: alloc7=" (round mb) "us bank=" (round mp)
                                 "us speedup=" (/ (round (* sp 100.0)) 100.0) "x")
                      (check (fl>= sp 1.30) => #t)))))
              (quaternary-gpu-manifold-close! mf)))
          (gpu-prog-close! mg))))

    ;; G5: Simultaneous Vyzo `26.02` Modular Split Parity (`lazy-model-extents` & `eagle-self-distiller`)
    (test-case "G5: Vyzo 26.02 Split Parity (lazy-model-extents & eagle-self-distiller)"
      (reset-lazy-model-extents-fault-count!)
      (check (lazy-model-extents-fault-count) => 0)
      (check (lazy-model-extents-sealed?) => #t)
      (check (lazy-model-slot-bounds-valid? 0 0 8 16) => #t)
      (check (lazy-model-slot-bounds-valid? -1 0 8 16) => #f)
      (check (lazy-model-floor-budget-valid? 1024 256 2048) => #t)
      (check (gguf-index-model-extents "/nonexistent/path/model.gguf") => #f)
      (let ((rep (lazy-model-physical-floor-report #f 8 256 1024 16 4096 0 4 1)))
        (check (> (hash-ref rep "emergent_floor_bytes") 0) => #t)
        (check (hash-ref rep "resident_spine_layers") => 4)
        (check (hash-ref rep "total_layers") => 8))
      ;; EAGLE-3 self-distiller facade + codec helper parity
      (check (> (eagle-distiller-workspace-bytes 256 128 4 2 64 16 256) 0) => #t)
      (let* ((ch   (make-eagle-distill-chunk 4 8 (u32vector 5 2 5 7)
                     (make-f32vector 32 0.0) (make-f32vector 32 0.0)
                     (make-f32vector 32 0.0) (make-f32vector 32 0.0)))
             (ftbl (eagle-distiller-build-freq-table (list ch) 16 8))
             (fv   (make-f32vector 16 0.0))
             (pr   (%eagle-init-fc-residual-prior! 4 0.0 123)))
        (check (eagle-distill-chunk-len ch) => 4)
        (check (u32vector-ref ftbl 0) => 5)
        (check (u32vector-length ftbl) => 8)
        (check (> (%eagle-init-uniform-f32! fv 0.1 42) 0) => #t)
        (check (fl< (flabs (fl- (f32vector-ref pr 0) 0.15)) 1e-5) => #t)
        (check (fl< (flabs (fl- (f32vector-ref pr 4) 0.25)) 1e-5) => #t)
        (check (fl< (flabs (fl- (f32vector-ref pr 8) 0.60)) 1e-5) => #t)
        (check (.@ EagleSelfDistiller. zero-ulp-exact?) => #t)))))
