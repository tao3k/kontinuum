;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF conformance, attack-replay, boundary, and 8-thread SMP
;;; concurrency oracle for `kernel/substrate/objects.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/std/contracts/substrate-capability
        :tao3k/kontinuum/kernel/substrate/objects)

(include "itf-harness.ss")

(def (itf-not-unsafe st)
  (let ((u (jref st "unsafeObserved")))
    (when (eq? u #t)
      (error "ITF unsafeObserved=true"))))

(def (itf-assert-true label v)
  (unless v (error (string-append "assertion failed: " label))))

(def (itf-assert-false label v)
  (when v (error (string-append "assertion failed (expected #f): " label))))

(def (itf-assert-eq label a b)
  (unless (equal? a b)
    (error (string-append "assertion failed: " label) a b)))

(def (itf-rejects-error? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (with-mock-substrate backend-code thunk)
  (let* ((live-box (make-atomic-fxbox 0))
         (peak-box (make-atomic-fxbox 0))
         (next-blk (make-atomic-fxbox 1))
         (tier-box (make-atomic-fxbox 0))
         (kind-box (make-atomic-fxbox 0))
         (ep-box   (make-atomic-fxbox 0))
         (host-cap
          (make-substrate-host-capability
            'itf-mock-host
            (lambda () backend-code)
            (lambda () 8)
            (lambda () 4)
            (lambda () 12)
            (lambda () 32768)
            (lambda () 128)
            (lambda () 16384)
            (lambda () 4096)))
         (arena-cap
          (make-substrate-arena-capability
            'itf-mock-arena
            (lambda (x) (and (vector? x) (eq? (vector-ref x 0) 'mock-arena)))
            (lambda (x) (and (vector? x) (eq? (vector-ref x 0) 'mock-seq)))
            (lambda (mb bpb) (vector 'mock-arena mb bpb))
            (lambda (_a) 0)
            (lambda (_a)
              (let ((cur (fx+ 1 (atomic-fxbox-fetch-add! live-box 1 (memory-order acquire-release)))))
                (when (fx> cur (atomic-fxbox-ref peak-box (memory-order acquire)))
                  (atomic-fxbox-set! peak-box cur (memory-order release)))
                (atomic-fxbox-fetch-add! next-blk 1 (memory-order acquire-release))))
            (lambda (_a bid) (fx+ bid 1))
            (lambda (_a _bid)
              (let ((prev (atomic-fxbox-fetch-sub! live-box 1 (memory-order acquire-release))))
                (fxmax 0 (fx- prev 1))))
            (lambda (_a _bid tc) (atomic-fxbox-set! tier-box tc (memory-order release)) tc)
            (lambda (_a _bid) (atomic-fxbox-ref tier-box (memory-order acquire)))
            (lambda (_a _bid sk) (atomic-fxbox-set! kind-box sk (memory-order release)) sk)
            (lambda (_a _bid) (atomic-fxbox-ref kind-box (memory-order acquire)))
            (lambda (_a) (atomic-fxbox-ref live-box (memory-order acquire)))
            (lambda (_a) (atomic-fxbox-ref peak-box (memory-order acquire)))
            (lambda (_a) 1)
            (lambda (_a) 256)
            (lambda (a mb) (vector 'mock-seq a mb (make-atomic-fxbox 0)))
            (lambda (sq) (vector 'mock-seq (vector-ref sq 1) (vector-ref sq 2) (make-atomic-fxbox 1)))
            (lambda (sq) (atomic-fxbox-ref (vector-ref sq 3) (memory-order acquire)))
            (lambda (sq)
              (let ((cnt (atomic-fxbox-swap! (vector-ref sq 3) 0 (memory-order acquire-release))))
                (when (fx> cnt 0)
                  (let ((prev (atomic-fxbox-ref live-box (memory-order acquire))))
                    (atomic-fxbox-set! live-box (fxmax 0 (fx- prev cnt)) (memory-order release))))
                cnt))
            (lambda (sq)
              (atomic-fxbox-fetch-add! (vector-ref sq 3) 1 (memory-order acquire-release))
              (atomic-fxbox-fetch-add! live-box 1 (memory-order acquire-release))
              (atomic-fxbox-fetch-add! next-blk 1 (memory-order acquire-release)))
            (lambda (sq _idx)
              (atomic-fxbox-fetch-add! (vector-ref sq 3) 1 (memory-order acquire-release))
              (atomic-fxbox-fetch-add! live-box 1 (memory-order acquire-release))
              (atomic-fxbox-fetch-add! next-blk 1 (memory-order acquire-release)))
            (lambda (ops) (fx+ ops 1))))
         (ring-cap
          (make-substrate-ring-capability
            'itf-mock-ring
            (lambda (x) (and (vector? x) (eq? (vector-ref x 0) 'mock-ring)))
            (lambda (cap) (vector 'mock-ring cap))
            (lambda (_r) 0)
            (lambda (_r _op _cid _bid) 1)
            (lambda (_r) 42)
            (lambda (_r) (fx+ 1 (atomic-fxbox-fetch-add! ep-box 1 (memory-order acquire-release))))
            (lambda (_r) (atomic-fxbox-ref ep-box (memory-order acquire)))
            (lambda (ops) (fx+ ops 7))))
         (eng-cap
          (make-substrate-engine-capability
            'itf-mock-engine
            (lambda (name) (if (or (string=? name "cpu") (string=? name "metal")) 1 0))
            (lambda (nl hd nh nkv ffn vs tpb seed) (vector 'mock-model nl hd nh nkv ffn vs tpb seed))
            (lambda (_m) 0)
            (lambda (_m) 256)
            (lambda (m msl) (vector 'mock-ctx m msl))
            (lambda (_c) 0)
            (lambda (_m _c _sq pos tok _mask) (fx+ pos tok))))
         (plas-cap
          (make-substrate-plas-capability
            'itf-mock-plas
            (lambda (nm ns bud) (fx+ 100 (fxquotient (fx* (fx+ nm ns) 10) (fxmax 1 bud)))))))
    (with-substrate-host-capability host-cap
      (lambda ()
        (with-substrate-arena-capability arena-cap
          (lambda ()
            (with-substrate-ring-capability ring-cap
              (lambda ()
                (with-substrate-engine-capability eng-cap
                  (lambda ()
                    (with-substrate-plas-capability plas-cap thunk)))))))))))

(def (check-boundary-guards!)
  ;; 1. Host backend-symbol mapping (0..5 + fallback) & hardware topology (metal 3/4 vs non-metal full RAM)
  (for-each
    (lambda (pair)
      (with-mock-substrate (car pair)
        (lambda ()
          (itf-assert-eq "backend-sym" (backend-symbol) (cdr pair))
          (let ((topo (hardware-topology)))
            (itf-assert-eq "topo-ram" (cdr (assq 'ram-mb topo)) 32768)
            (itf-assert-eq "topo-ws"
              (cdr (assq 'device-working-set-mb topo))
              (if (= (car pair) 1) 24576 32768)))
          (itf-assert-eq "rss-kb" (process-rss-kb) 4096))))
    '((0 . cpu) (1 . metal) (2 . cuda) (3 . rocm) (4 . vulkan) (5 . ascend) (99 . cpu)))

  ;; 2. Arena, slab, seq, ring, verify-*, model/decode boundaries, plas, and benchmarks
  (with-mock-substrate 1
    (lambda ()
      (let* ((a (arena-create 32 256))
             (b1 (slab-alloc! a))
             (r1 (slab-retain! a b1))
             (tc (slab-set-tier! a b1 2))
             (sk (slab-set-state-kind! a b1 3)))
        (itf-assert-true "slab-b1-pos" (fx>= b1 1))
        (itf-assert-true "slab-retain-ok" (fx> r1 b1))
        (itf-assert-eq "slab-tier" (slab-get-tier a b1) tc)
        (itf-assert-eq "slab-kind" (slab-get-state-kind a b1) sk)
        (itf-assert-eq "arena-live-1" (arena-live-blocks a) 1)
        (itf-assert-eq "arena-cow-stats-live" (cdr (assq 'live-blocks (arena-cow-stats a))) 1)
        (slab-release! a b1)
        (itf-assert-eq "arena-live-0" (arena-live-blocks a) 0)
        (let* ((sq (seq-create a 8))
               (ch (seq-fork sq)))
          (itf-assert-eq "seq-count-0" (seq-block-count sq) 0)
          (itf-assert-eq "seq-fork-count-1" (seq-block-count ch) 1)
          (seq-release-all! ch)
          (seq-release-all! sq))
        (itf-assert-true "arena-destroy" (arena-destroy! a)))

      ;; Arena/slab/seq boundary rejections
      (itf-assert-true "arena-0-blocks-rej" (itf-rejects-error? (lambda () (arena-create 0 256))))
      (itf-assert-true "arena-0-bytes-rej" (itf-rejects-error? (lambda () (arena-create 16 0))))
      (itf-assert-true "slab-retain-neg-rej" (itf-rejects-error? (lambda () (slab-retain! 'a -1))))
      (itf-assert-true "slab-release-neg-rej" (itf-rejects-error? (lambda () (slab-release! 'a -1))))
      (itf-assert-true "slab-tier-neg-rej" (itf-rejects-error? (lambda () (slab-set-tier! 'a 0 -1))))
      (itf-assert-true "slab-get-tier-neg-rej" (itf-rejects-error? (lambda () (slab-get-tier 'a -1))))
      (itf-assert-true "slab-kind-neg-rej" (itf-rejects-error? (lambda () (slab-set-state-kind! 'a 0 -1))))
      (itf-assert-true "slab-get-kind-neg-rej" (itf-rejects-error? (lambda () (slab-get-state-kind 'a -1))))
      (itf-assert-true "seq-0-blocks-rej" (itf-rejects-error? (lambda () (seq-create 'a 0))))

      ;; Ring lifecycle & invalid handle / negative arg rejections
      (let ((r (ring-create 64)))
        (itf-assert-true "ring-enq-ok" (ring-enqueue! r 1 2 3))
        (itf-assert-eq "ring-deq-ok" (ring-dequeue-checksum! r) 42)
        (itf-assert-eq "ring-fence-1" (ring-fence-epoch! r) 1)
        (itf-assert-eq "ring-epoch-1" (ring-current-epoch r) 1)
        (itf-assert-true "ring-destroy" (ring-destroy! r)))
      (itf-assert-true "ring-0-cap-rej" (itf-rejects-error? (lambda () (ring-create 0))))
      (itf-assert-true "ring-bad-handle-destroy" (itf-rejects-error? (lambda () (ring-destroy! 'bad))))
      (itf-assert-true "ring-bad-handle-enq" (itf-rejects-error? (lambda () (ring-enqueue! 'bad 1 2 3))))
      (itf-assert-true "ring-neg-op-rej" (itf-rejects-error? (lambda () (ring-enqueue! (ring-create 8) -1 0 0))))
      (itf-assert-true "ring-bad-handle-deq" (itf-rejects-error? (lambda () (ring-dequeue-checksum! 'bad))))
      (itf-assert-true "ring-bad-handle-fence" (itf-rejects-error? (lambda () (ring-fence-epoch! 'bad))))
      (itf-assert-true "ring-bad-handle-epoch" (itf-rejects-error? (lambda () (ring-current-epoch 'bad))))

      ;; Verify predicates + safetensors NUL guard
      (itf-assert-true "v-batch-ok" (verify-batch-invariance? 64 16))
      (itf-assert-false "v-batch-0" (verify-batch-invariance? 0 16))
      (itf-assert-true "v-gemm-ok" (verify-batch-gemm-invariance? 64 16))
      (itf-assert-false "v-gemm-0" (verify-batch-gemm-invariance? 64 0))
      (itf-assert-true "v-0ulp-ok" (verify-0ulp-gemm-f16? 64 16))
      (itf-assert-false "v-0ulp-0" (verify-0ulp-gemm-f16? 0 16))
      (itf-assert-true "v-st-ok" (verify-safetensors-roundtrip? "/tmp/model.safetensors"))
      (itf-assert-false "v-st-empty" (verify-safetensors-roundtrip? ""))
      (itf-assert-false "v-st-nul" (verify-safetensors-roundtrip? (string-append "a" (string #\nul) "b")))

      ;; Model geometry / decode / COW verification boundaries
      (itf-assert-true "model-ok" (vector? (model-create 2 64 4 2 128 64 4 1)))
      (itf-assert-true "model-bad-gqa-rej" (itf-rejects-error? (lambda () (model-create 2 64 5 2 128 64 4 1))))
      (itf-assert-true "model-bad-hd-rej" (itf-rejects-error? (lambda () (model-create 2 63 4 2 128 64 4 1))))
      (itf-assert-true "model-neg-hd-rej" (itf-rejects-error? (lambda () (model-create 2 -64 4 2 128 64 4 1))))
      (itf-assert-true "model-neg-ffn-rej" (itf-rejects-error? (lambda () (model-create 2 64 4 2 -128 64 4 1))))
      (itf-assert-true "model-0-layers-rej" (itf-rejects-error? (lambda () (model-create 0 64 4 2 128 64 4 1))))
      (itf-assert-eq "model-kv-bytes" (model-kv-block-bytes 'm) 256)
      (itf-assert-true "model-destroy" (model-destroy! 'm))
      (itf-assert-true "ctx-ok" (vector? (decode-ctx-create 'm 16)))
      (itf-assert-true "ctx-0-len-rej" (itf-rejects-error? (lambda () (decode-ctx-create 'm 0))))
      (itf-assert-true "ctx-neg-len-rej" (itf-rejects-error? (lambda () (decode-ctx-create 'm -8))))
      (itf-assert-true "ctx-destroy" (decode-ctx-destroy! 'c))
      (itf-assert-eq "decode-step-ok" (model-decode-step! 'm 'c 's 2 5 255) 7)
      (itf-assert-true "decode-neg-pos-rej" (itf-rejects-error? (lambda () (model-decode-step! 'm 'c 's -1 5 255))))
      (itf-assert-true "decode-neg-tok-rej" (itf-rejects-error? (lambda () (model-decode-step! 'm 'c 's 0 -1 255))))
      (itf-assert-true "cow-tree-decode-ok" (verify-cow-tree-decode? 2 64 64))
      (itf-assert-false "cow-tree-bad-hd" (verify-cow-tree-decode? 2 63 64))
      (itf-assert-false "cow-tree-0-layers" (verify-cow-tree-decode? 0 64 64))
      (itf-assert-true "partial-cow-iso-ok" (verify-partial-block-cow-isolation?))

      ;; PLAS & C11 benchmarks (zero-ops div0 closed!)
      (itf-assert-true "plas-ok" (> (plas-speedup-x100 4 8 2) 100))
      (itf-assert-true "plas-0-budget-rej" (itf-rejects-error? (lambda () (plas-speedup-x100 4 8 0))))
      (itf-assert-true "plas-neg-mono-rej" (itf-rejects-error? (lambda () (plas-speedup-x100 -1 8 2))))
      (let ((rb (benchmark-c11-ring 100))
            (cb (benchmark-c11-cow 100)))
        (itf-assert-eq "rb-ops" (cdr (assq 'ops rb)) 100)
        (itf-assert-true "rb-chk" (cdr (assq 'checksum-positive? rb)))
        (itf-assert-eq "cb-ops" (cdr (assq 'ops cb)) 100)
        (itf-assert-true "cb-zero-leak" (cdr (assq 'zero-leak-verified? cb))))
      (itf-assert-true "bench-ring-0-rej" (itf-rejects-error? (lambda () (benchmark-c11-ring 0))))
      (itf-assert-true "bench-cow-0-rej" (itf-rejects-error? (lambda () (benchmark-c11-cow 0))))))

  (emit-refute-probe! "boundary"
    "substrate-arena-ring-and-model-boundary-safety:arena-slab-ring-geometry-and-bench-bounds"))

(def (check-concurrency-storm!)
  (let ((threads
         (let lp ((tid 0) (acc '()))
           (if (fx>= tid 8)
             acc
             (let ((t (spawn
                        (lambda ()
                          (with-mock-substrate (fxmodulo tid 6)
                            (lambda ()
                              (let iter ((k 0))
                                (when (fx< k 10)
                                  (let* ((a (arena-create 16 256))
                                         (b (slab-alloc! a))
                                         (r (ring-create 32)))
                                    (ring-enqueue! r 1 tid b)
                                    (ring-fence-epoch! r)
                                    (slab-release! a b)
                                    (ring-destroy! r)
                                    (arena-destroy! a)
                                    (unless (and (verify-batch-invariance? 64 8)
                                                 (verify-cow-tree-decode? 1 64 32))
                                      (error "concurrent substrate invariant failed" tid k)))
                                  (iter (fx+ k 1))))))))))
               (lp (fx+ tid 1) (cons t acc)))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency"
    "substrate-arena-ring-and-model-boundary-safety:concurrent-8thread-mock-substrate-dispatch-storm"))

(def (replay-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jref doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true "trace-nonempty" (pair? states))
        (with-mock-substrate 1
          (lambda ()
            (for-each
              (lambda (st)
                (itf-not-unsafe st)
                (let* ((mb (jint (jref st "maxBlocks")))
                       (bpb (jint (jref st "bytesPerBlock")))
                       (rcap (jint (jref st "ringCapacity")))
                       (hd (jint (jref st "hiddenDim")))
                       (nh (jint (jref st "nHeads")))
                       (nkv (jint (jref st "nKvHeads")))
                       (ops (jint (jref st "benchOps"))))
                  (let ((a (arena-create mb bpb))
                        (r (ring-create rcap)))
                    (arena-destroy! a)
                    (ring-destroy! r))
                  (itf-assert-true "trace-geom-div" (and (fx> nh 0) (fx> nkv 0) (fx= (fxmodulo nh nkv) 0) (fx= (fxmodulo hd nh) 0)))
                  (benchmark-c11-ring ops)))
              states)))))))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state")))
    (itf-assert-true "attack-final-unsafe" (eq? (jref final-st "unsafeObserved") #t))
    (with-mock-substrate 1
      (lambda ()
        (itf-assert-true "attack-bad-gqa-blocked"
          (itf-rejects-error? (lambda () (model-create 2 63 5 2 128 64 4 1))))
        (itf-assert-true "attack-zero-ops-blocked"
          (itf-rejects-error? (lambda () (benchmark-c11-ring 0))))
        (itf-assert-true "attack-neg-slab-blocked"
          (itf-rejects-error? (lambda () (slab-retain! 'a -1))))))
    (emit-refute-probe! "backward-refute"
      "substrate-arena-ring-and-model-boundary-safety:attack:invalid-geometry-negative-slab-or-zero-ops-bench-bypass")
    (displayln "[ATTACK-REJECTED] substrate-arena-ring-and-model-boundary-safety")
    (exit 1)))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
     (for-each replay-trace! (cdr args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK substrate-arena-ring-and-model-boundary-safety"))
    ((pair? args)
     (replay-trace! (car args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK substrate-arena-ring-and-model-boundary-safety"))
    (else
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK substrate-arena-ring-and-model-boundary-safety"))))
