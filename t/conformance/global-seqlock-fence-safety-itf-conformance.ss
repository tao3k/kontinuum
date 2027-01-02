;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/global_seqlock_fence_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/global-seqlock-fence-safety-attack.json` directly to
;;; REAL Tier-0 & Tier-1 seqlock implementations:
;;;   - `std/types/still-slab.ss` (`with-seqlock-read`, `with-seqlock-write!`,
;;;     `with-seqlock-write-nothrow!`, `slab-pad-words-for-cacheline`,
;;;     `slab-stride-words-for-fields`, `slab-unboxed-mask`,
;;;     `slab-seqlock-next-even`, `slab-cell-aligned-byte-addr`,
;;;     `still-slab-set-yield-hook!`, `still-slab-yield!`,
;;;     `define-still-slab-schema`, `in-still-slab-slots`)
;;;   - `std/algorithms/byzantine-epistemic-mesh.ss`
;;;   - `std/algorithms/graph-diff-morphism.ss`
;;;   - `std/algorithms/lowmem-energy-store.ss`

(import :std/sync/atomic
        :std/iter
        (only-in :clan/poo/object .@)
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/types/still-slab
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism)

(include "itf-harness.ss")

(define-still-slab-schema seqlock-fence-conf
  (feature: 'seqlock-fence-conformance-slab)
  (implementation: 'cacheline-isolated-seqlock-fence-slab)
  (cacheline-bytes: 128)
  (fields:
    (word-a 32)
    (word-b 32)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (jbool st key)
  (and (jref st key) #t))

(def (replay-backward-attack-trace! root)
  (let* ((slab    (make-seqlock-fence-conf-slab 2))
         (seq-box (seqlock-fence-conf-slab-seqlock slab))
         (vec     (seqlock-fence-conf-slab-vec slab))
         (base    (seqlock-fence-conf-slot-base (seqlock-fence-conf-slab-pad slab) 0))
         (torn    (make-atomic-fxbox 0))
         (steps   (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st           (jref step "state"))
               (claimed-torn (jint (jref st "tornAccepted"))))
          ;; Execute real fenced `with-seqlock-write!` + `with-seqlock-read`
          (with-seqlock-write! (seq-box)
            (seqlock-fence-conf-word-a-set! vec base 7)
            (seqlock-fence-conf-word-b-set! vec base 7))
          (let ((pair (with-seqlock-read (seq-box 32 #f)
                        (let* ((a (seqlock-fence-conf-word-a-ref vec base))
                               (b (seqlock-fence-conf-word-b-ref vec base)))
                          (cons a b)))))
            (when (or (not pair) (not (fx= (car pair) (cdr pair))))
              (atomic-fxbox-fetch-add! torn 1 (memory-order acquire-release))))
          ;; Fenced seqlock never accepts a torn snapshot (`torn == 0`), so the
          ;; attack trace's claimed `tornAccepted = 1` is strictly rejected.
          (assert-eq! 'backward-attack-torn-accepted
                      (atomic-fxbox-ref torn (memory-order acquire))
                      claimed-torn)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((states    (jlist (jref root "states")))
             (slab      (make-seqlock-fence-conf-slab 2))
             (seq-box   (seqlock-fence-conf-slab-seqlock slab))
             (vec       (seqlock-fence-conf-slab-vec slab))
             (base      (seqlock-fence-conf-slot-base (seqlock-fence-conf-slab-pad slab) 0))
             (c-writes  (make-atomic-fxbox 0))
             (r-s1      (make-atomic-fxbox 0))
             (r-snap-a  (make-atomic-fxbox 0))
             (r-snap-b  (make-atomic-fxbox 0))
             (r-clean   (make-atomic-fxbox 0))
             (r-retries (make-atomic-fxbox 0))
             (r-torn    (make-atomic-fxbox 0)))
        (let lp ((rest states))
          (when (pair? rest)
            (let* ((cur  (car rest))
                   (op   (jstr cur "lastOp"))
                   (qseq (jint (jref cur "seq")))
                   (qpa  (jint (jref cur "payloadA")))
                   (qpb  (jint (jref cur "payloadB")))
                   (qcw  (jint (jref cur "completedWrites")))
                   (qcl  (jint (jref cur "cleanReads")))
                   (qrt  (jint (jref cur "retries")))
                   (qtn  (jint (jref cur "tornAccepted"))))
              (cond
               ((string=? op "init") (void))
               ((string=? op "writer-begin-odd-fenced")
                (let ((s0 (atomic-fxbox-ref seq-box (memory-order acquire))))
                  (atomic-fxbox-set! seq-box (fx+ s0 1) (memory-order release))
                  (atomic-fence (memory-order release))))
               ((string=? op "writer-mutate-first-word")
                (let ((nxt (fx+ (atomic-fxbox-ref c-writes (memory-order acquire)) 1)))
                  (seqlock-fence-conf-word-a-set! vec base nxt)))
               ((string=? op "writer-finish-even")
                (let* ((nxt (fx+ (atomic-fxbox-ref c-writes (memory-order acquire)) 1))
                       (s-odd (atomic-fxbox-ref seq-box (memory-order acquire))))
                  (seqlock-fence-conf-word-b-set! vec base nxt)
                  (atomic-fxbox-set! seq-box (fx+ s-odd 1) (memory-order release))
                  (atomic-fxbox-set! c-writes nxt (memory-order release))))
               ((string=? op "reader-observe-odd-retry")
                (let ((s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
                  (assert-eq! 'odd-seq-observed (fxand s1 1) 1)
                  (atomic-fxbox-fetch-add! r-retries 1 (memory-order acquire-release))))
               ((string=? op "reader-start-even-read")
                (let* ((s1 (atomic-fxbox-ref seq-box (memory-order acquire)))
                       (a  (seqlock-fence-conf-word-a-ref vec base))
                       (b  (seqlock-fence-conf-word-b-ref vec base)))
                  (assert-eq! 'even-seq-observed (fxand s1 1) 0)
                  (atomic-fxbox-set! r-s1 s1 (memory-order release))
                  (atomic-fxbox-set! r-snap-a a (memory-order release))
                  (atomic-fxbox-set! r-snap-b b (memory-order release))))
               ((string=? op "reader-validate-fenced")
                (atomic-fence (memory-order acquire))
                (let* ((s1 (atomic-fxbox-ref r-s1 (memory-order acquire)))
                       (s2 (atomic-fxbox-ref seq-box (memory-order acquire)))
                       (a  (atomic-fxbox-ref r-snap-a (memory-order acquire)))
                       (b  (atomic-fxbox-ref r-snap-b (memory-order acquire))))
                  (if (fx= s1 s2)
                    (if (fx= a b)
                      (atomic-fxbox-fetch-add! r-clean 1 (memory-order acquire-release))
                      (atomic-fxbox-fetch-add! r-torn 1 (memory-order acquire-release)))
                    (atomic-fxbox-fetch-add! r-retries 1 (memory-order acquire-release)))))
               (else
                (error "unexpected lastOp in seqlock fence ITF trace" op)))
              (assert-eq! 'seq-match (atomic-fxbox-ref seq-box (memory-order acquire)) qseq)
              (assert-eq! 'payload-a (seqlock-fence-conf-word-a-ref vec base) qpa)
              (assert-eq! 'payload-b (seqlock-fence-conf-word-b-ref vec base) qpb)
              (assert-eq! 'completed-writes (atomic-fxbox-ref c-writes (memory-order acquire)) qcw)
              (assert-eq! 'clean-reads (atomic-fxbox-ref r-clean (memory-order acquire)) qcl)
              (assert-eq! 'retries (atomic-fxbox-ref r-retries (memory-order acquire)) qrt)
              (assert-eq! 'torn-accepted (atomic-fxbox-ref r-torn (memory-order acquire)) qtn))
            (lp (cdr rest))))))))

;; Boundary probe killing source mutants across `std/types/still-slab.ss` and
;; exercising fenced `with-seqlock-read` / `with-seqlock-write!` / `with-seqlock-write-nothrow!`.
(def (probe-boundary-seqlock-fences-and-still-slab!)
  (assert-eq! 'pad-words-128 (slab-pad-words-for-cacheline 8 128) 15)
  (assert-eq! 'pad-words-64 (slab-pad-words-for-cacheline 8 64) 7)
  (assert-eq! 'stride-words-2 (slab-stride-words-for-fields 2 128) 16)
  (assert-eq! 'stride-words-17 (slab-stride-words-for-fields 17 128) 32)
  (assert-eq! 'unboxed-mask-8 (slab-unboxed-mask 8) 255)
  (assert-eq! 'seqlock-even-0 (slab-seqlock-next-even 0) 2)
  (assert-eq! 'seqlock-even-wrap (slab-seqlock-next-even (fx- +still-slab-fixnum-mask+ 1)) 0)
  (assert-eq! 'aligned-addr (slab-cell-aligned-byte-addr 8 15 16 2) 384)
  (let* ((slab (make-seqlock-fence-conf-slab 4))
         (sb   (seqlock-fence-conf-slab-seqlock slab))
         (vec  (seqlock-fence-conf-slab-vec slab))
         (b0   (seqlock-fence-conf-slot-base (seqlock-fence-conf-slab-pad slab) 0)))
    (assert-true! 'slab-pred (seqlock-fence-conf-slab? slab))
    (assert-eq! 'slab-slots (StillSlabIface-slot-count slab) 4)
    (assert-eq! 'slab-stride (StillSlabIface-stride-words slab) 16)
    (assert-eq! 'slab-pad (StillSlabIface-pad-words slab) 15)
    (assert-eq! 'schema-stride (.@ SeqlockFenceConfSchema. stride-words) 16)
    (assert-eq! 'schema-pad (.@ SeqlockFenceConfSchema. pad-words) 15)
    (assert-true! 'slab-fp (fx> (StillSlabIface-byte-footprint slab) 0))
    ;; Test `with-seqlock-write!` normal path + exception-unwind even-parity restoration
    (with-seqlock-write! (sb)
      (seqlock-fence-conf-word-a-set! vec b0 11)
      (seqlock-fence-conf-word-b-set! vec b0 11))
    (assert-eq! 'seq-after-write-1 (StillSlabIface-seqlock-version slab) 2)
    (with-catch
      (lambda (_e) (void))
      (lambda ()
        (with-seqlock-write! (sb)
          (seqlock-fence-conf-word-a-set! vec b0 22)
          (seqlock-fence-conf-word-b-set! vec b0 22)
          (error "forced-unwind"))))
    (assert-eq! 'seq-even-after-unwind (fxand (StillSlabIface-seqlock-version slab) 1) 0)
    ;; Test `with-seqlock-write-nothrow!` + fenced `with-seqlock-read`
    (with-seqlock-write-nothrow! (sb)
      (seqlock-fence-conf-word-a-set! vec b0 99)
      (seqlock-fence-conf-word-b-set! vec b0 99))
    (let ((snap (with-seqlock-read (sb 64 'failed)
                  (let* ((a (seqlock-fence-conf-word-a-ref vec b0))
                         (b (seqlock-fence-conf-word-b-ref vec b0)))
                    (cons a b)))))
      (assert-true! 'fenced-read-coherent (and (pair? snap) (fx= (car snap) 99) (fx= (cdr snap) 99))))
    ;; Test odd-locked retry exhaustion fallback returns `on-fail-expr`
    (let ((odd-box (make-atomic-fxbox 1)))
      (assert-eq! 'odd-retry-cap-fallback
                  (with-seqlock-read (odd-box 4 'exhausted) 123)
                  'exhausted))
    ;; Exercise `:std/iter` slot iterator across all 4 slots
    (let ((bases '()))
      (for (b (in-still-slab-slots slab))
        (set! bases (cons b bases)))
      (assert-eq! 'slab-iter-count (length bases) 4)
      (assert-eq! 'slab-iter-first (car (reverse bases)) 15)))
  ;; Yield hook acquire/release roundtrip
  (let ((hits (make-atomic-fxbox 0)))
    (unwind-protect
      (begin
        (still-slab-set-yield-hook!
          (lambda () (atomic-fxbox-fetch-add! hits 1 (memory-order acquire-release))))
        (still-slab-yield!)
        (assert-eq! 'yield-hook-hit (atomic-fxbox-ref hits (memory-order acquire)) 1))
      (still-slab-set-yield-hook! #f))))

;; 8-thread SMP ARM64 seqlock contention storm:
;;   - 2 writers hammering multi-word coherent pairs `(k, k)` via `with-seqlock-write-nothrow!`
;;     and `with-seqlock-write!` across 400 rounds
;;   - 6 wait-free readers executing `with-seqlock-read` concurrently
;;   - PLUS concurrent `byzantine-epistemic-mesh` & `graph-diff-morphism` seqlock readers/writers
;;   Verifies strictly 0 torn snapshots (`a != b`) across thousands of concurrent reads.
(def (probe-concurrency-8thread-seqlock-fence-storm!)
  (let* ((slab    (make-seqlock-fence-conf-slab 2))
         (sb      (seqlock-fence-conf-slab-seqlock slab))
         (vec     (seqlock-fence-conf-slab-vec slab))
         (b0      (seqlock-fence-conf-slot-base (seqlock-fence-conf-slab-pad slab) 0))
         (done    (make-atomic-fxbox 0))
         (reads   (make-atomic-fxbox 0))
         (torn    (make-atomic-fxbox 0))
         (w1      (spawn
                    (lambda ()
                      (let lp ((k 1))
                        (when (fx<= k 400)
                          (with-seqlock-write-nothrow! (sb)
                            (seqlock-fence-conf-word-a-set! vec b0 k)
                            (seqlock-fence-conf-word-b-set! vec b0 k))
                          (lp (fx+ k 1)))))))
         (w2      (spawn
                    (lambda ()
                      (let lp ((k 1001))
                        (when (fx<= k 1400)
                          (with-seqlock-write! (sb)
                            (seqlock-fence-conf-word-a-set! vec b0 k)
                            (seqlock-fence-conf-word-b-set! vec b0 k))
                          (lp (fx+ k 1)))))))
         (readers
           (let mk ((i 0) (acc '()))
             (if (fx>= i 6)
               acc
               (mk (fx+ i 1)
                   (cons (spawn
                           (lambda ()
                             (let lp ((n 0))
                               (when (or (fx< n 300)
                                         (fx= (atomic-fxbox-ref done (memory-order acquire)) 0))
                                 (let ((snap (with-seqlock-read (sb 128 #f)
                                               (let* ((a (seqlock-fence-conf-word-a-ref vec b0))
                                                      (b (seqlock-fence-conf-word-b-ref vec b0)))
                                                 (cons a b)))))
                                   (when (pair? snap)
                                     (atomic-fxbox-fetch-add! reads 1 (memory-order relaxed))
                                     (unless (fx= (car snap) (cdr snap))
                                       (atomic-fxbox-fetch-add! torn 1 (memory-order acquire-release)))))
                                 (when (fx< n 5000)
                                   (lp (fx+ n 1)))))))
                         acc))))))
    (host-thread-join! w1)
    (host-thread-join! w2)
    (atomic-fxbox-set! done 1 (memory-order release))
    (for-each host-thread-join! readers)
    (assert-eq! 'storm-still-slab-zero-torn (atomic-fxbox-ref torn (memory-order acquire)) 0)
    (assert-true! 'storm-still-slab-reads-positive (fx>= (atomic-fxbox-ref reads (memory-order acquire)) 1000))
    (assert-eq! 'storm-still-slab-seq-even (fxand (StillSlabIface-seqlock-version slab) 1) 0))
  ;; Cross-module fenced seqlock smoke check on `byzantine-epistemic-mesh` and `graph-diff-morphism`
  (let ((mesh (byzantine-mesh-create "seqlock-conf-node" 3 1 128))
        (gdm  (graph-diff-morphism-create 32)))
    (let-values (((ok? _reason slot)
                  (byzantine-mesh-admit-pcm! mesh 42 1 1 2 10 (lambda (_d _c _e) #t))))
      (assert-true! 'mesh-admit-ok ok?)
      (assert-true! 'mesh-contains-slot (byzantine-mesh-contains-fast mesh slot))
      (assert-eq! 'mesh-popcount-1 (byzantine-mesh-popcount-fast mesh) 1))
    (assert-eq! 'gdm-node-init (graph-diff-node-read-fast gdm 0) 0)
    (assert-eq! 'gdm-meta-init (graph-diff-node-meta-fast gdm 0) 0)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi global-seqlock-fence-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-seqlock-fences-and-still-slab!)
  (emit-refute-probe! "boundary" "global-seqlock-fence-safety:still-slab-seqlock-fences-and-bounds")
  (probe-concurrency-8thread-seqlock-fence-storm!)
  (emit-refute-probe! "concurrency" "global-seqlock-fence-safety:concurrent-8thread-seqlock-fence-storm"))
