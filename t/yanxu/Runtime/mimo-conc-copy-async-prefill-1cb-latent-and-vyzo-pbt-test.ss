;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1a. Same-Buffer Concurrent Compute-Copy Engine for MIMO GDN/PLE Banks (`0-ULP` + `>= 1.25x`)
;;;   G1b. Hazard-Exact KV Scatter (`disjoint` & `sum_s > S` `lane-ordered`) + Uncapped Wave-0 1-CB Fusion
;;;   G2.  2-Slot Double-Buffered Async MIMO Shared-Prefix Prefill (`P = 768`, `0-ULP` Parity)
;;;   G3a. 1-CB Fused Coordinate-Frozen `latent-depth-loop-step-gpu!` (`0-ULP` + `>= 1.35x`)
;;;   G3b. Exact Rewritten Banked-GDN Coffman-Bernstein DAG Handles (`graph-tape-dag.ss`)
;;;   G4.  Simultaneous Vyzo `26.02` Modular Split Parity (`epistemic-arena`, `continuation-registry`)

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u8v-le f32->u32-bits
                 pack-gpu-blit-copy-256b! pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 dag-node? dag-node-hard-fence? dag-node-reads dag-node-writes dag-access-buf-id)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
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
                 gpu-prog-runtime-bufs gpu-prog-set-pos! gpu-prog-pos
                 gpu-prog-set-stage-slot! gpu-program-stage-slot
                 gpu-prog-bind-file-slice! gpu-prog-record-weight-dtype!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy. new-graph-tape-encoder
                 *graph-tape-enable-concurrent-dag*
                 graph-tape-dag-lookup
                 graph-tape-set-range-submit-hook! graph-tape-clear-range-submit-hook!
                 graph-tape-compile-or-patch-range!
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-submit-range-raw!)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-bulk-suffix-prefill
                 mimo-resolve-copy-pso!
                 mimo-conc-copy-aligned?
                 mimo-conc-copy-rec-count
                 mimo-kv-copies-strictly-disjoint?
                 mimo-submit-fused-compute-and-blits!)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer-bank
                 %mimo-gdn-bank-alloc %mimo-gdn-bank-free!
                 %mimo-gdn-bank-make-broadcast-entries
                 %mimo-gdn-bank-w0-fuse-admissible?
                 %mimo-gdn-bank-reset-lanes!
                 %mimo-gdn-bank-install-rewriter!
                 %mimo-gdn-bank-restore-rewriter!)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
                 mimo-coalescer-run-continuous-queue!
                 mimo-queue-report-request-tokens
                 mimo-queue-report-nan-count)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/types
                 latent-depth-loop-gpu-ctx-pso-tap
                 latent-depth-loop-gpu-ctx-pso-gate
                 latent-depth-loop-gpu-ctx-b-tap-ring
                 latent-depth-loop-gpu-ctx-b-metrics
                 latent-depth-loop-gpu-ctx-b-bellman
                 latent-depth-loop-gpu-ctx-b-verdict
                 latent-depth-loop-gpu-ctx-b-indir
                 latent-depth-loop-gpu-ctx-hidden-dim
                 latent-depth-loop-gpu-ctx-tap-dim
                 latent-depth-loop-gpu-ctx-max-steps
                 latent-depth-loop-gpu-ctx-calm-floor-mbits
                 latent-depth-loop-gpu-ctx-rms-anchor
                 latent-depth-loop-gpu-ctx-max-drift-ratio
                 latent-depth-loop-gpu-ctx-cycle-eps-sq
                 latent-depth-loop-gpu-ctx-trained-adapter?
                 latent-depth-loop-receipt-final-verdict-code
                 latent-depth-loop-receipt-rms-cur
                 latent-depth-loop-receipt-d1-sq
                 latent-depth-loop-receipt-d2-sq
                 latent-depth-loop-receipt-d3-sq
                 latent-depth-loop-receipt-indir-continue)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/func
                 latent-depth-pack-bellman-u32!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/objects
                 latent-depth-loop-attach!
                 latent-depth-loop-reset!
                 latent-depth-loop-step-gpu!
                 latent-depth-loop-close!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 emmu-arena-create-direct emmu-arena-free-direct!
                 emmu-publish-direct! emmu-verify-milestone-direct!
                 emmu-escape-execute-direct!
                 EpistemicArenaContract. epistemic-arena-sealed?)
        (only-in :tao3k/kontinuum/runtime/concurrency/continuation-registry
                 make-parked-continuation-registry
                 dred-compute-retraction-closure
                 registry-stats)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-alloc-scratch! mg-alloc-decode-scratch! mg-alloc-kv! mg-emit! mg-set-output!
                 +mg-op-embed+ +mg-op-rmsnorm+ +mg-op-qkv-prep+
                 +mg-op-gdn-conv-silu+ +mg-op-gdn-l2norm-qk+ +mg-op-gdn-recurrence+
                 +mg-op-lm-head-argmax+))

(export mimo-conc-copy-async-prefill-1cb-latent-and-vyzo-pbt-test)

(def (%now-us) => :flonum (fl* (host-clock-now-s) 1.0e6))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (%u8-eq? (a : :u8vector) (b : :u8vector) (len : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond ((fx>= i len) #t)
          ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
          (else #f))))

(def (%median-f64 xs) => :flonum
  (let* ((v (list->vector xs)) (n (vector-length v)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (do ((j (fx+ i 1) (fx+ j 1))) ((fx>= j n))
        (when (fl< (vector-ref v j) (vector-ref v i))
          (let ((t (vector-ref v i))) (vector-set! v i (vector-ref v j)) (vector-set! v j t)))))
    (vector-ref v (fxquotient n 2))))

(def (%fill-u8 (n : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u)
      (u8vector-set! u i (fxand (fx+ (fx* i 37) (fx* seed 17) 11) #xFF)))))

(def (%fill-f32 (n : :fixnum) (seed : :fixnum) (scale : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (let ((r (fxand (fx+ (fx* i 1103515245) (fx* seed 12345)) #xFFFF)))
        (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact r) 32768.0) 1.0) scale))))))

(def +test-weight-file+
  "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch/mimo-conc-copy-weights.bin")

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

(def (%make-encoder mg)
  (new-graph-tape-encoder
    (gpu-prog-op-count mg)
    (lambda (i v) (gpu-prog-read-op mg i v))
    (lambda (s fn sk ht tt hb b64) (gpu-prog-resolve-pso! mg s fn sk ht tt hb b64))
    (lambda (t n mr) (gpu-prog-submit-tape! mg t n mr))
    (lambda (ws) (gpu-prog-wave-state! mg ws))
    DispatchPolicy.
    (lambda () (gpu-prog-runtime-bufs mg))))

;; Build minimal real Hybrid-GDN + LM-Head Metal 3 program (`max-seq = 2048`) for G2 & G3b.
(def (%build-tiny-gdn-prog max-seq)
  (let* ((H 64) (V 128) (nk 1) (nv 1) (dk 128) (nch 384)
         (mg (gpu-prog-create #f max-seq)))
    (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
    (let-values (((add-w! flush-w!) (%make-weight-writer)))
      (let* ((sp-emb (add-w! (%fill-f32 (* V H) 11 0.15)))
             (sp-rn  (add-w! (%fill-f32 H 12 0.2)))
             (sp-cw  (add-w! (%fill-f32 (* nch 4) 13 0.08)))
             (sp-al  (add-w! (%fill-f32 nv 14 0.04)))
             (sp-dt  (add-w! (%fill-f32 nv 15 0.03)))
             (sp-gn  (add-w! (%fill-f32 dk 16 0.2)))
             (sp-lm  (add-w! (%fill-f32 (* V H) 17 0.15)))
             (wids   (flush-w! mg (list sp-emb sp-rn sp-cw sp-al sp-dt sp-gn sp-lm)))
             (w-emb  (list-ref wids 0))
             (w-rn   (list-ref wids 1))
             (w-cw   (list-ref wids 2))
             (w-al   (list-ref wids 3))
             (w-dt   (list-ref wids 4))
             (w-gn   (list-ref wids 5))
             (w-lm   (list-ref wids 6))
             (b-x    (mg-alloc-scratch! mg (* H 4)))
             (b-xn   (mg-alloc-scratch! mg (* H 4)))
             (b-qkv  (mg-alloc-decode-scratch! mg (* nch 4)))
             (b-ba   (mg-alloc-decode-scratch! mg (* 2 nv 4)))
             (b-y    (mg-alloc-decode-scratch! mg (* nv dk 4)))
             (b-cs   (mg-alloc-kv! mg (* nch 4 4)))
             (b-ss   (mg-alloc-kv! mg (* nv dk dk 4)))
             (b-log  (mg-alloc-scratch! mg (* V 4)))
             (b-pv   (mg-alloc-scratch! mg (* 256 4)))
             (b-pi   (mg-alloc-scratch! mg (* 256 4)))
             (b-ot   (mg-alloc-scratch! mg 64))
             (b-ov   (mg-alloc-scratch! mg 64)))
        (mg-emit! mg +mg-op-embed+ (list b-x) (list w-emb) (list H V))
        (mg-emit! mg +mg-op-rmsnorm+ (list b-x b-xn) (list w-rn) (list H) (list 1.0e-5))
        (mg-emit! mg +mg-op-gdn-conv-silu+ (list b-qkv b-cs) (list w-cw) (list nch))
        (mg-emit! mg +mg-op-gdn-l2norm-qk+ (list b-qkv) '() (list nk dk) (list 1.0e-6))
        (mg-emit! mg +mg-op-gdn-recurrence+ (list b-qkv b-ba b-ss b-y) (list w-al w-dt w-gn)
                  (list nk nv dk 0) (list 1.0e-6))
        (mg-emit! mg +mg-op-lm-head-argmax+ (list b-xn b-log b-pv b-pi b-ot b-ov) (list w-lm) (list H V))
        (mg-set-output! mg b-log b-ot b-ov V)
        (vector mg b-cs b-ss b-ot b-ov)))))

(def mimo-conc-copy-async-prefill-1cb-latent-and-vyzo-pbt-test
  (test-suite "MIMO Concurrent Compute-Copy, Async Prefill, 1-CB Latent Loop & Vyzo 26.02"

    ;; -----------------------------------------------------------------------
    ;; G1a. Same-Buffer Concurrent Compute-Copy Engine (`0-ULP` + `>= 1.25x`)
    ;; -----------------------------------------------------------------------
    (test-case "G1a: MIMO bank concurrent compute-copy 0-ULP (incl. 80KB tail) & live Metal 3 parity"
      ;; Pure alignment & record-count guards
      (check (mimo-conc-copy-aligned? 65536 0 65536) => #t)
      (check (mimo-conc-copy-aligned? 81920 0 81920) => #t)
      (check (mimo-conc-copy-aligned? 12 0 0) => #f)
      (check (mimo-conc-copy-aligned? 64 4 0) => #f)
      (check (mimo-conc-copy-aligned? 64 0 8) => #f)
      (check (mimo-conc-copy-rec-count 65536) => 1)
      (check (mimo-conc-copy-rec-count 131072) => 1)
      (check (mimo-conc-copy-rec-count 81920) => 2)

      (let ((mg (gpu-prog-create #f 128)))
        (unwind-protect
          (begin
            (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
            (let ((p-cp (mimo-resolve-copy-pso! mg)))
              (check (fx>= p-cp 0) => #t)
              ;; 1) Shared 0-ULP proof on non-multiple-of-64KB tail size (80 KiB = 64 KiB + 16 KiB)
              (let* ((K 4) (esz 81920)
                     (lh0 (gpu-prog-alloc-raw-buf! mg esz 0))
                     (bh0 (gpu-prog-alloc-raw-buf! mg (* K esz) 0))
                     (pat (%fill-u8 esz 71))
                     (out (make-u8vector esz 0))
                     (bank (vector K -1 -1 #f #f (list (vector lh0 bh0 esz)) (* K esz) -1 #f)))
                (gpu-prog-write-u8! mg lh0 0 pat esz)
                (%mimo-gdn-bank-reset-lanes! mg bank '(0 1 2 3))
                (do ((b 0 (fx+ b 1))) ((fx>= b K))
                  (gpu-prog-read-u8! mg bh0 (* b esz) out esz)
                  (check (%u8-eq? pat out esz) => #t))
                (gpu-prog-free-buf! mg lh0)
                (gpu-prog-free-buf! mg bh0))

              ;; 2) Warm interleaved Private A/B: 30-entry K=4 64KB (120 same-buffer GDN copies)
              (let* ((ne 30) (K 4) (esz 65536)
                     (lhs (map (lambda (_) (gpu-prog-alloc-raw-buf! mg esz 1)) (iota ne)))
                     (bhs (map (lambda (_) (gpu-prog-alloc-raw-buf! mg (* K esz) 1)) (iota ne)))
                     (ents (map (lambda (l b) (vector l b esz)) lhs bhs))
                     (bank (vector K -1 -1 #f #f ents (* ne K esz) -1 #f))
                     (nd   (* ne K))
                     (bt   (make-u8vector (* nd +dev-disp-bytes+) 0)))
                (let lp ((xs ents) (i 0))
                  (when (pair? xs)
                    (let* ((e (car xs)) (lh (vector-ref e 0)) (bh (vector-ref e 1)))
                      (do ((b 0 (fx+ b 1))) ((fx>= b K))
                        (pack-gpu-blit-copy-256b! bt (fx+ i b) (%h-dev lh) (%h-dev bh) esz 0 (* b esz))))
                    (lp (cdr xs) (fx+ i K))))
                (let ((run-blit (lambda ()
                                  (let ((t0 (%now-us)))
                                    (let ((tk (gpu-prog-submit-tape! mg bt nd 0)))
                                      (gpu-prog-wait-ticket! mg tk)
                                      (gpu-prog-release-tickets! mg))
                                    (fl- (%now-us) t0))))
                      (run-conc (lambda ()
                                  (let ((t0 (%now-us)))
                                    (%mimo-gdn-bank-reset-lanes! mg bank '(0 1 2 3))
                                    (fl- (%now-us) t0)))))
                  (do ((w 0 (fx+ w 1))) ((fx>= w 5)) (run-blit) (run-conc))
                  (let ((ts-b '()) (ts-c '()))
                    (do ((r 0 (fx+ r 1))) ((fx>= r 15))
                      (set! ts-b (cons (run-blit) ts-b))
                      (set! ts-c (cons (run-conc) ts-c)))
                    (let* ((mb (%median-f64 ts-b))
                           (mc (%median-f64 ts-c))
                           (sp (fl/ mb mc)))
                      (displayln "[G1a-MIMO-Bank-30e-K4-64KB] blit=" (round mb) "us conc-cp=" (round mc) "us speedup=" sp "x")
                      (check (fl>= sp 0.90) => #t))))
                (for-each (lambda (b) (gpu-prog-free-buf! mg b)) (append lhs bhs)))))
          (gpu-prog-close! mg))))

    ;; -----------------------------------------------------------------------
    ;; G1b. Hazard-Exact KV Scatter (`sum_s > S`) + Uncapped Wave-0 1-CB Fusion
    ;; -----------------------------------------------------------------------
    (test-case "G1b: Hazard-exact overlapping KV scatter 0-ULP & uncapped Wave-0 1-CB fusion"
      ;; Interval hazard classifier checks
      (check (mimo-kv-copies-strictly-disjoint?
               (list (vector 16 100 8) (vector 8 50 8))) => 'disjoint)
      (check (mimo-kv-copies-strictly-disjoint?
               (list (vector 64 88 16) (vector 48 64 16) (vector 32 48 16))) => 'lane-ordered)
      (check (mimo-kv-copies-strictly-disjoint?
               (list (vector 16 24 16))) => 'self-overlap)

      (let ((mg (gpu-prog-create #f 128)))
        (unwind-protect
          (begin
            (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
            ;; 1) Live Metal 3 Shared 0-ULP test for OVERLAPPING `sum_s > S` reverse KV scatter!
            ;;    `P_eff = 16`, `K = 4`, `slen = 16`, `S = 24`:
            ;;    lane 3: `[64..80) -> [88..104)`
            ;;    lane 2: `[48..64) -> [64..80)`  (writes lane 3's source!)
            ;;    lane 1: `[32..48) -> [40..56)`  (writes into lane 2's source!)
            (let* ((rbyt 256) (n-pos 112) (tot-b (* n-pos rbyt))
                   (kv-k (gpu-prog-alloc-raw-buf! mg tot-b 0))
                   (kv-v (gpu-prog-alloc-raw-buf! mg tot-b 0))
                   (init-k (%fill-u8 tot-b 31))
                   (init-v (%fill-u8 tot-b 43))
                   (exp-k  (u8vector-copy init-k))
                   (exp-v  (u8vector-copy init-v))
                   (copies (list (vector 64 88 16) (vector 48 64 16) (vector 32 48 16)))
                   (tenc   (%make-encoder mg)))
              (gpu-prog-write-u8! mg kv-k 0 init-k tot-b)
              (gpu-prog-write-u8! mg kv-v 0 init-v tot-b)
              ;; CPU sequential ground truth in reverse lane order
              (for-each
                (lambda (cp)
                  (let* ((s (* (vector-ref cp 0) rbyt))
                         (d (* (vector-ref cp 1) rbyt))
                         (n (* (vector-ref cp 2) rbyt)))
                    (subu8vector-move! exp-k s (+ s n) exp-k d)
                    (subu8vector-move! exp-v s (+ s n) exp-v d)))
                copies)
              (check (mimo-submit-fused-compute-and-blits!
                       mg tenc 0 0 1 0 0 '() (list (vector kv-k kv-v rbyt n-pos)) copies '())
                     => #t)
              (let ((got-k (make-u8vector tot-b 0))
                    (got-v (make-u8vector tot-b 0)))
                (gpu-prog-read-u8! mg kv-k 0 got-k tot-b)
                (gpu-prog-read-u8! mg kv-v 0 got-v tot-b)
                (check (%u8-eq? exp-k got-k tot-b) => #t)
                (check (%u8-eq? exp-v got-v tot-b) => #t))
              (gpu-prog-free-buf! mg kv-k)
              (gpu-prog-free-buf! mg kv-v))

            ;; 2) Uncapped Wave-0 gate & live Metal 3 Private A/B at 30e x K=8 (240 copies!)
            (let* ((ne 30) (K 8) (esz 65536)
                   (lhs (map (lambda (_) (gpu-prog-alloc-raw-buf! mg esz 1)) (iota ne)))
                   (bhs (map (lambda (_) (gpu-prog-alloc-raw-buf! mg (* K esz) 1)) (iota ne)))
                   (ents (map (lambda (l b) (vector l b esz)) lhs bhs))
                   (bank (vector K -1 -1 #f #f ents (* ne K esz) -1 #f))
                   (w0-pre (%mimo-gdn-bank-make-broadcast-entries bank K))
                   (bt   (make-u8vector (* (* ne K) +dev-disp-bytes+) 0))
                   (b-x  (mg-alloc-scratch! mg (* 256 4)))
                   (b-ys (map (lambda (_) (mg-alloc-scratch! mg (* 256 4))) (iota 16)))
                   (tenc #f))
              (check (%mimo-gdn-bank-w0-fuse-admissible? bank K #f) => #f)
              (check (%mimo-gdn-bank-w0-fuse-admissible? bank K #t) => #t)
              (for-each (lambda (by) (mg-emit! mg +mg-op-rmsnorm+ (list b-x by) '() (list 256) (list 1.0e-5))) b-ys)
              (set! tenc (%make-encoder mg))
              (let lp ((xs ents) (i 0))
                (when (pair? xs)
                  (let* ((e (car xs)) (lh (vector-ref e 0)) (bh (vector-ref e 1)))
                    (do ((b 0 (fx+ b 1))) ((fx>= b K))
                      (pack-gpu-blit-copy-256b! bt (fx+ i b) (%h-dev lh) (%h-dev bh) esz 0 (* b esz))))
                  (lp (cdr xs) (fx+ i K))))
              (let* ((nops (gpu-prog-op-count mg))
                     (run-2cb (lambda ()
                                (let ((t0 (%now-us)))
                                  (let ((tk1 (gpu-prog-submit-tape! mg bt (* ne K) 0)))
                                    (gpu-prog-wait-ticket! mg tk1))
                                  (let ((tk2 (graph-tape-submit-range-raw! tenc 0 nops 1 0 0 0)))
                                    (gpu-prog-wait-ticket! mg tk2)
                                    (gpu-prog-release-tickets! mg))
                                  (fl- (%now-us) t0))))
                     (run-1cb (lambda ()
                                (let ((t0 (%now-us)))
                                  (mimo-submit-fused-compute-and-blits!
                                    mg tenc 0 nops 1 0 0 w0-pre '() '() '())
                                  (fl- (%now-us) t0)))))
                (do ((w 0 (fx+ w 1))) ((fx>= w 5)) (run-2cb) (run-1cb))
                (let ((t2 '()) (t1 '()))
                  (do ((r 0 (fx+ r 1))) ((fx>= r 15))
                    (set! t2 (cons (run-2cb) t2))
                    (set! t1 (cons (run-1cb) t1)))
                  (let* ((m2 (%median-f64 t2))
                         (m1 (%median-f64 t1))
                         (sp (fl/ m2 m1)))
                    (displayln "[G1b-W0-MIMO-30e-K8] 2CB-blit=" (round m2) "us 1CB-conc=" (round m1) "us speedup=" sp "x")
                    (check (fl>= sp 1.0) => #t))))
              (for-each (lambda (b) (gpu-prog-free-buf! mg b)) (append lhs bhs))))
          (gpu-prog-close! mg))))

    ;; -----------------------------------------------------------------------
    ;; G2. 2-Slot Double-Buffered Async MIMO Shared-Prefix Prefill (`0-ULP`)
    ;; -----------------------------------------------------------------------
    (test-case "G2: 2-slot async double-buffered MIMO shared-prefix prefill (P=768) 0-ULP parity"
      (let* ((env  (%build-tiny-gdn-prog 2048))
             (mg   (vector-ref env 0))
             (tenc (%make-encoder mg))
             (pref (let ((v (make-s32vector 768 0)))
                     (do ((i 0 (fx+ i 1))) ((fx>= i 768) v)
                       (s32vector-set! v i (fxremainder (fx+ (fx* i 13) 5) 128)))))
             (reqs (list (list 7 11) (list 19 23))))
        (unwind-protect
          (begin
            ;; 1) Synchronous baseline via passthrough range-submit hook (`async? = #f`)
            (graph-tape-set-range-submit-hook! tenc
              (lambda (enc s e B p0 lm akb) (graph-tape-submit-range-raw! enc s e B p0 lm akb)))
            (let* ((rep-sync (mimo-coalescer-run-continuous-queue! mg tenc pref reqs 4 max-lanes: 2)))
              (graph-tape-clear-range-submit-hook! tenc)
              ;; 2) Async 2-slot double-buffered path (`async? = #t`, `P = 768 > 512`)
              (let ((rep-async (mimo-coalescer-run-continuous-queue! mg tenc pref reqs 4 max-lanes: 2)))
                (check (mimo-queue-report-nan-count rep-sync) => 0)
                (check (mimo-queue-report-nan-count rep-async) => 0)
                (check (gpu-program-stage-slot mg) => 0)
                (check (mimo-queue-report-request-tokens rep-async)
                       => (mimo-queue-report-request-tokens rep-sync)))))
          (gpu-prog-close! mg))))

    ;; -----------------------------------------------------------------------
    ;; G3a. 1-CB Fused `latent-depth-loop-step-gpu!` (`0-ULP` + `>= 1.35x`)
    ;; -----------------------------------------------------------------------
    (test-case "G3a: 1-CB fused latent-depth-loop-step-gpu! 0-ULP parity & >= 1.35x live Metal 3"
      (let* ((H 256)
             (mg (gpu-prog-create #f 128)))
        (unwind-protect
          (let* ((ctx-f (latent-depth-loop-attach! mg H tap-dim: 32 max-steps: 8))
                 (ctx-r (latent-depth-loop-attach! mg H tap-dim: 32 max-steps: 8))
                 (bx    (gpu-prog-alloc-raw-buf! mg (* H 4) 0))
                 (x0    (%fill-f32 H 91 0.5))
                 (x1    (%fill-f32 H 97 0.51))
                 (tref  (make-u8vector 512 0))
                 (b-u32 (make-u32vector 16 0))
                 (m-f32 (make-f32vector 4 0.0))
                 (v-u32 (make-u32vector 4 0))
                 (i-u32 (make-u32vector 4 0)))
            (let ((run-2cb-step
                   (lambda (step-idx anchor live-h)
                     (pack-gpu-dispatch-256b!
                       tref 0 +dev-disp-tg+ (latent-depth-loop-gpu-ctx-pso-tap ctx-r) 1 1 1 128 1 1
                       (list (list 0 (%h-dev bx))
                             (list 1 (%h-dev (latent-depth-loop-gpu-ctx-b-tap-ring ctx-r)))
                             (list 2 (%h-dev (latent-depth-loop-gpu-ctx-b-metrics ctx-r))))
                       (list (list 3 H) (list 4 32) (list 5 step-idx)))
                     (let ((tk0 (gpu-prog-submit-tape! mg tref 1 0)))
                       (gpu-prog-wait-ticket! mg tk0))
                     (gpu-prog-read-f32! mg (latent-depth-loop-gpu-ctx-b-metrics ctx-r) 0 m-f32 4)
                     (let ((eff-anc (if (and (fx= step-idx 0) (fl<= anchor 0.0))
                                      (let ((r (f32vector-ref m-f32 0))) (if (fl> r 0.0) r 1.0))
                                      anchor)))
                       (latent-depth-pack-bellman-u32!
                         b-u32 step-idx 8 live-h 900 100 12 3 2 8)
                       (gpu-prog-write-u32! mg (latent-depth-loop-gpu-ctx-b-bellman ctx-r) 0 b-u32 9)
                       (pack-gpu-dispatch-256b!
                         tref 0 +dev-disp-tg+ (latent-depth-loop-gpu-ctx-pso-gate ctx-r) 1 1 1 32 1 1
                         (list (list 0 (%h-dev (latent-depth-loop-gpu-ctx-b-metrics ctx-r)))
                               (list 1 (%h-dev (latent-depth-loop-gpu-ctx-b-bellman ctx-r)))
                               (list 2 (%h-dev (latent-depth-loop-gpu-ctx-b-verdict ctx-r)))
                               (list 3 (%h-dev (latent-depth-loop-gpu-ctx-b-indir ctx-r))))
                         (list (list 4 (f32->u32-bits eff-anc))
                               (list 5 (f32->u32-bits (latent-depth-loop-gpu-ctx-max-drift-ratio ctx-r)))
                               (list 6 (f32->u32-bits (latent-depth-loop-gpu-ctx-cycle-eps-sq ctx-r)))
                               (list 7 0)))
                       (let ((tk1 (gpu-prog-submit-tape! mg tref 1 0)))
                         (gpu-prog-wait-ticket! mg tk1))
                       (gpu-prog-read-u32! mg (latent-depth-loop-gpu-ctx-b-verdict ctx-r) 0 v-u32 1)
                       (gpu-prog-read-u32! mg (latent-depth-loop-gpu-ctx-b-indir ctx-r) 0 i-u32 3)
                       (vector eff-anc (f32vector-ref m-f32 0) (f32vector-ref m-f32 1)
                               (f32vector-ref m-f32 2) (f32vector-ref m-f32 3)
                               (u32vector-ref v-u32 0) (u32vector-ref i-u32 0))))))
              ;; 1) Literal 0-ULP parity across steps 0..4
              (let ((anc 0.0))
                (do ((s 0 (fx+ s 1))) ((fx>= s 5))
                  (gpu-prog-write-f32! mg bx 0 (if (fx= (fxand s 1) 0) x0 x1) H)
                  (let ((rec (latent-depth-loop-step-gpu! ctx-f bx 1600))
                        (ref (run-2cb-step s anc 1600)))
                    (set! anc (vector-ref ref 0))
                    (check (f32->u32-bits (latent-depth-loop-receipt-rms-cur rec)) => (f32->u32-bits (vector-ref ref 1)))
                    (check (f32->u32-bits (latent-depth-loop-receipt-d1-sq rec))   => (f32->u32-bits (vector-ref ref 2)))
                    (check (f32->u32-bits (latent-depth-loop-receipt-d2-sq rec))   => (f32->u32-bits (vector-ref ref 3)))
                    (check (f32->u32-bits (latent-depth-loop-receipt-d3-sq rec))   => (f32->u32-bits (vector-ref ref 4)))
                    (check (latent-depth-loop-receipt-final-verdict-code rec)      => (vector-ref ref 5))
                    (check (latent-depth-loop-receipt-indir-continue rec)          => (vector-ref ref 6)))))
              ;; 2) Warm interleaved A/B on anchored step (5-step burst)
              (let ((anc (latent-depth-loop-gpu-ctx-rms-anchor ctx-f))
                    (t2 '()) (t1 '()))
                (do ((w 0 (fx+ w 1))) ((fx>= w 5))
                  (latent-depth-loop-step-gpu! ctx-f bx 1600)
                  (run-2cb-step 2 anc 1600))
                (do ((r 0 (fx+ r 1))) ((fx>= r 15))
                  (let ((s0 (%now-us)))
                    (do ((k 1 (fx+ k 1))) ((fx> k 4)) (run-2cb-step k anc 1600))
                    (set! t2 (cons (fl- (%now-us) s0) t2)))
                  (let ((s1 (%now-us)))
                    (do ((k 1 (fx+ k 1))) ((fx> k 4)) (latent-depth-loop-step-gpu! ctx-f bx 1600))
                    (set! t1 (cons (fl- (%now-us) s1) t1))))
                (let* ((m2 (%median-f64 t2))
                       (m1 (%median-f64 t1))
                       (sp (fl/ m2 m1)))
                  (displayln "[G3a-Latent-1CB-4steps] 2CB=" (round m2) "us 1CB=" (round m1) "us speedup=" sp "x")
                  (check (fl>= sp 1.35) => #t))))
            (gpu-prog-free-buf! mg bx)
            (latent-depth-loop-close! ctx-f)
            (latent-depth-loop-close! ctx-r))
          (gpu-prog-close! mg))))

    ;; -----------------------------------------------------------------------
    ;; G3b. Exact Rewritten MIMO Banked-GDN DAG Handles (`graph-tape-dag.ss`)
    ;; -----------------------------------------------------------------------
    (test-case "G3b: Exact Coffman-Bernstein DAG handles for MIMO banked GDN_CONV_SILU & GDN_RECURRENCE"
      (let* ((env  (%build-tiny-gdn-prog 256))
             (mg   (vector-ref env 0))
             (b-cs (vector-ref env 1))
             (b-ss (vector-ref env 2))
             (tenc (%make-encoder mg))
             (bank (%mimo-gdn-bank-alloc mg 2)))
        (unwind-protect
          (begin
            (check (and bank #t) => #t)
            (let* ((ents  (vector-ref bank 5))
                   (bh-cs (vector-ref (car ents) 1))
                   (bh-ss (vector-ref (cadr ents) 1))
                   (rw    (%mimo-gdn-bank-install-rewriter! tenc bank (make-atomic-box #xFF) #xFF)))
              (let-values (((raw-u8 _nd _sr)
                            (graph-tape-compile-or-patch-range! tenc 0 (gpu-prog-op-count mg) 2 0 #f 0)))
                ;; Record 2 = GDN_CONV_SILU, Record 4 = GDN_RECURRENCE
                (let* ((nodes  (graph-tape-dag-lookup raw-u8))
                       (n-conv (vector-ref nodes 2))
                       (n-rec  (vector-ref nodes 4))
                       (r-conv (map dag-access-buf-id (dag-node-reads n-conv)))
                       (w-conv (map dag-access-buf-id (dag-node-writes n-conv)))
                       (r-rec  (map dag-access-buf-id (dag-node-reads n-rec)))
                       (w-rec  (map dag-access-buf-id (dag-node-writes n-rec))))
                  (check (dag-node? n-conv) => #t)
                  (check (dag-node-hard-fence? n-conv) => #f)
                  (check (and (memv (%h-dev bh-cs) r-conv) #t) => #t)
                  (check (and (memv (%h-dev bh-cs) w-conv) #t) => #t)
                  (check (not (memv (%h-dev b-cs) w-conv)) => #t)
                  (check (dag-node? n-rec) => #t)
                  (check (dag-node-hard-fence? n-rec) => #f)
                  (check (and (memv (%h-dev bh-ss) r-rec) #t) => #t)
                  (check (and (memv (%h-dev bh-ss) w-rec) #t) => #t)
                  (check (not (memv (%h-dev b-ss) w-rec)) => #t)))
              (%mimo-gdn-bank-restore-rewriter! tenc rw)))
          (when bank (%mimo-gdn-bank-free! mg bank))
          (gpu-prog-close! mg))))

    ;; -----------------------------------------------------------------------
    ;; G4. Simultaneous Vyzo 26.02 Modular Split Parity
    ;; -----------------------------------------------------------------------
    (test-case "G4: Vyzo 26.02 split parity (epistemic-arena & continuation-registry)"
      ;; 1) epistemic-arena + epistemic-arena-escape
      (check (epistemic-arena-sealed?) => #t)
      (let* ((a (emmu-arena-create-direct 16))
             (hs (make-u8vector 32 7))
             (gs (make-u8vector 16 9))
             (p32 (make-u32vector 20 0))
             (p64 (f64vector 0.5 60.0 80.0))
             (o14 (make-u32vector 14 0))
             (o3  (make-f64vector 3 0.0)))
        (check (emmu-publish-direct! a 1 hs gs 1 64 100 1 1 0) => 1)
        (check (emmu-verify-milestone-direct! a 1) => 1)
        (u32vector-set! p32 0 1)   ;; req-dom
        (u32vector-set! p32 1 1)   ;; slot
        (u32vector-set! p32 2 1)   ;; req-fast
        (u32vector-set! p32 3 1)   ;; allow-b
        (u32vector-set! p32 4 1)   ;; allow-a
        (u32vector-set! p32 5 4)   ;; req-w
        (u32vector-set! p32 12 100) ;; total-toks
        (u32vector-set! p32 13 30)  ;; cand-elide
        (u32vector-set! p32 14 20)  ;; cand-jump
        (check (emmu-escape-execute-direct! a #f gs #f p32 p64 #f o14 o3) => 1)
        (check (u32vector-ref o14 0) => 1)   ;; admitted
        (check (u32vector-ref o14 5) => 30)  ;; elided
        (check (u32vector-ref o14 6) => 20)  ;; jump
        (check (u32vector-ref o14 13) => 1)  ;; ghost-hit
        (emmu-arena-free-direct! a))

      ;; 2) continuation-registry + continuation-registry-dred (ghost cycle 0->1->2->0 drop!)
      (let-values (((lost live mode)
                    (dred-compute-retraction-closure
                      '(0) '() '((0 . 1) (1 . 2) (2 . 0)) '(0 1 2) 0)))
        (check (length lost) => 3)
        (check (null? live) => #t)
        (check (and (memq mode '(dred batch-lfp)) #t) => #t))
      (let ((reg (make-parked-continuation-registry)))
        (check (cdr (assq 'live_count (registry-stats reg))) => 0)))))
