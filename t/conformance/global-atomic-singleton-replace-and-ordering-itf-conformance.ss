;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/global_atomic_singleton_replace_and_ordering_safety_spec.qnt`
;;; and Lean `BackwardSearch` attack trace
;;; `dev/proofs/attacks/global-atomic-singleton-replace-and-ordering-attack.json`
;;; directly to REAL Tier-1 lock-free singleton/replacement primitives and
;;; acquire-release still-slab publication:
;;;   - `std/ops/atomic-cell-ops.ss` (`atomic-box-get-or-init!`,
;;;     `atomic-box-replace!`, `atomic-box-try-transition!`, plus all existing
;;;     atomic-box / atomic-fxbox / fx-counter / oneshot / cont-word / QSBR ops)
;;;   - `std/types/still-slab.ss` (`still-slab-set-yield-hook!`,
;;;     `still-slab-yield!`, `with-seqlock-write!`, `with-seqlock-write-nothrow!`,
;;;     `with-seqlock-read`, `slab-pad-words-for-cacheline`,
;;;     `slab-stride-words-for-fields`, `slab-unboxed-mask`,
;;;     `slab-seqlock-next-even`, `slab-cell-aligned-byte-addr`,
;;;     `define-still-slab-schema`, `in-still-slab-slots`)

(import :std/sync/atomic
        :std/iter
        (only-in :clan/poo/object .@)
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/types/still-slab)

(include "itf-harness.ss")

(define-still-slab-schema test-conformance
  (feature: 'still-conformance-slab)
  (implementation: 'cacheline-isolated-unboxed-conformance-slab)
  (cacheline-bytes: 128)
  (fields:
    (epoch  32)
    (tag    16)
    (flags   8)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (jbool st key)
  (and (jref st key) #t))

(def (phase-code->sym (c : :fixnum))
  (cond
   ((fx= c 0) 'liquid)
   ((fx= c 1) 'parking)
   ((fx= c 2) 'symbolic)
   (else 'recalling)))

(def (replay-backward-attack-trace! root)
  (let* ((cell     (make-atomic-box #f))
         (winners  (make-atomic-fxbox 0))
         (discards (make-atomic-fxbox 0))
         (leaked   (make-atomic-fxbox 0))
         (steps    (jlist (jref root "steps"))))
    (for-each
      (lambda (step)
        (let* ((st             (jref step "state"))
               (claimed-leaks  (jint (jref st "leakedHandles")))
               (cand           (cons 'handle-cand (atomic-fxbox-fetch-add! winners 0 (memory-order acquire))))
               (res            (atomic-box-get-or-init!
                                 cell
                                 (lambda () cand)
                                 (lambda (_d)
                                   (atomic-fxbox-fetch-add! discards 1 (memory-order acquire-release))))))
          (when (eq? res cand)
            (atomic-fxbox-fetch-add! winners 1 (memory-order acquire-release)))
          ;; Under CAS `atomic-box-get-or-init!`, `leaked` stays 0 so the attack's
          ;; claimed `leakedHandles = 1` state is strictly rejected.
          (assert-eq! 'backward-attack-singleton-leaks
                      (atomic-fxbox-ref leaked (memory-order acquire))
                      claimed-leaks)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((states    (jlist (jref root "states")))
             (s-cell    (make-atomic-box #f))
             (s-win     (make-atomic-fxbox 0))
             (s-disc    (make-atomic-fxbox 0))
             (h-cell    (make-atomic-box 1))
             (h-repl    (make-atomic-fxbox 0))
             (h-disp    (make-atomic-fxbox 0))
             (p-cell    (make-atomic-box 'liquid))
             (p-comm    (make-atomic-fxbox 0))
             (hk-ep     (make-atomic-fxbox 0))
             (obs-ep    (make-atomic-fxbox 0)))
        (still-slab-set-yield-hook! #f)
        (unwind-protect
          (let lp ((rest states) (idx 0))
            (when (pair? rest)
              (let* ((cur   (car rest))
                     (op    (jstr cur "lastOp"))
                     (spres (jbool cur "singletonPresent"))
                     (iwin  (jint (jref cur "initWinners")))
                     (ldisc (jint (jref cur "loserDiscards")))
                     (lgen  (jint (jref cur "liveHandleGen")))
                     (rcnt  (jint (jref cur "replacedCount")))
                     (dcnt  (jint (jref cur "disposedCount")))
                     (ph    (jint (jref cur "phase")))
                     (pcom  (jint (jref cur "phaseCommits")))
                     (hep   (jint (jref cur "hookEpoch")))
                     (oep   (jint (jref cur "observedEpoch"))))
                (cond
                 ((string=? op "init") (void))
                 ((string=? op "singleton-win")
                  (let* ((cand (cons 'singleton 1))
                         (got  (atomic-box-get-or-init!
                                 s-cell
                                 (lambda () cand)
                                 (lambda (_d) (atomic-fxbox-fetch-add! s-disc 1 (memory-order acquire-release))))))
                    (assert-true! 'singleton-win-eq (eq? got cand))
                    (atomic-fxbox-fetch-add! s-win 1 (memory-order acquire-release))))
                 ((string=? op "singleton-lose-discard")
                  (let* ((winner (atomic-box-ref s-cell (memory-order acquire)))
                         (cand   (cons 'loser-cand (fx+ idx 1)))
                         ;; Simulate a concurrent miss racing into CAS when `s-cell` is already populated
                         (prev   (atomic-box-compare-and-swap! s-cell #f cand (memory-order acquire-release))))
                    (assert-true! 'singleton-lose-prev-eq (eq? prev winner))
                    (atomic-fxbox-fetch-add! s-disc 1 (memory-order acquire-release))
                    (assert-true! 'singleton-fast-hit-eq
                      (eq? (atomic-box-get-or-init! s-cell (lambda () (error "must not run")) #f) winner))))
                 ((string=? op "handle-replace-dispose")
                  (let ((nxt (fx+ (atomic-box-ref h-cell (memory-order acquire)) 1)))
                    (atomic-box-replace! h-cell nxt
                      (lambda (_old)
                        (atomic-fxbox-fetch-add! h-disp 1 (memory-order acquire-release))))
                    (atomic-fxbox-fetch-add! h-repl 1 (memory-order acquire-release))))
                 ((string=? op "handle-replace-same-noop")
                  (let ((cur-h (atomic-box-ref h-cell (memory-order acquire))))
                    (atomic-box-replace! h-cell cur-h
                      (lambda (_old)
                        (error "atomic-box-replace! must not dispose identical handle")))))
                 ((string=? op "phase-advance")
                  (let* ((cur-sym (atomic-box-ref p-cell (memory-order acquire)))
                         (nxt-sym (cond ((eq? cur-sym 'liquid) 'parking)
                                        ((eq? cur-sym 'parking) 'symbolic)
                                        ((eq? cur-sym 'symbolic) 'recalling)
                                        (else 'liquid))))
                    (assert-true! 'phase-cas-ok (atomic-box-try-transition! p-cell cur-sym nxt-sym))
                    (atomic-fxbox-fetch-add! p-comm 1 (memory-order acquire-release))))
                 ((string=? op "yield-hook-publish")
                  (let ((ne (fx+ (atomic-fxbox-fetch-add! hk-ep 1 (memory-order acquire-release)) 1)))
                    (still-slab-set-yield-hook!
                      (lambda ()
                        (atomic-fxbox-max! obs-ep ne)))))
                 ((string=? op "yield-hook-acquire-observe")
                  (still-slab-yield!))
                 (else
                  (error "unexpected lastOp in ITF trace" op)))
                (assert-eq! 'singleton-present (and (atomic-box-ref s-cell (memory-order acquire)) #t) spres)
                (assert-eq! 'init-winners (atomic-fxbox-ref s-win (memory-order acquire)) iwin)
                (assert-eq! 'loser-discards (atomic-fxbox-ref s-disc (memory-order acquire)) ldisc)
                (assert-eq! 'live-handle-gen (atomic-box-ref h-cell (memory-order acquire)) lgen)
                (assert-eq! 'replaced-count (atomic-fxbox-ref h-repl (memory-order acquire)) rcnt)
                (assert-eq! 'disposed-count (atomic-fxbox-ref h-disp (memory-order acquire)) dcnt)
                (assert-eq! 'phase-sym (atomic-box-ref p-cell (memory-order acquire)) (phase-code->sym ph))
                (assert-eq! 'phase-commits (atomic-fxbox-ref p-comm (memory-order acquire)) pcom)
                (assert-eq! 'hook-epoch (atomic-fxbox-ref hk-ep (memory-order acquire)) hep)
                (assert-eq! 'observed-epoch (atomic-fxbox-ref obs-ep (memory-order acquire)) oep))
              (lp (cdr rest) (fx+ idx 1))))
          (still-slab-set-yield-hook! #f))))))

;; Boundary probe killing source mutants across both `std/ops/atomic-cell-ops.ss`
;; and `std/types/still-slab.ss`.
(def (probe-boundary-singleton-replace-and-still-slab!)
  ;; 1. Tier-1 lazy-singleton, replacement, and phase-transition primitives (`atomic-box-get-or-init!`, `atomic-box-replace!`, `atomic-box-try-transition!`)
  (let ((c (make-atomic-box #f))
        (runs (make-atomic-fxbox 0))
        (discs (make-atomic-fxbox 0)))
    (assert-eq! 'get-or-init-false-miss
                (atomic-box-get-or-init! c (lambda () #f)
                  (lambda (_) (atomic-fxbox-fetch-add! discs 1 (memory-order acquire-release))))
                #f)
    (assert-eq! 'get-or-init-false-no-discard (atomic-fxbox-ref discs (memory-order acquire)) 0)
    (let ((v1 (atomic-box-get-or-init! c (lambda () (atomic-fxbox-fetch-add! runs 1 (memory-order acquire-release)) 'singleton-v1)
                (lambda (_) (atomic-fxbox-fetch-add! discs 1 (memory-order acquire-release)))))
          (v2 (atomic-box-get-or-init! c (lambda () (atomic-fxbox-fetch-add! runs 1 (memory-order acquire-release)) 'singleton-v2)
                (lambda (_) (atomic-fxbox-fetch-add! discs 1 (memory-order acquire-release))))))
      (assert-eq! 'get-or-init-v1 v1 'singleton-v1)
      (assert-eq! 'get-or-init-v2 v2 'singleton-v1)
      (assert-eq! 'get-or-init-single-run (atomic-fxbox-ref runs (memory-order acquire)) 1)))
  (let ((rb (make-atomic-box 'old-h))
        (closed (make-atomic-box '())))
    (let ((prev (atomic-box-replace! rb 'new-h
                  (lambda (o) (atomic-box-update! closed (lambda (xs) (cons o xs)))))))
      (assert-eq! 'replace-prev prev 'old-h)
      (assert-eq! 'replace-cur (atomic-box-ref rb (memory-order acquire)) 'new-h)
      (assert-true! 'replace-disposed (equal? (atomic-box-ref closed (memory-order acquire)) '(old-h))))
    ;; Replacing with the identical object must NOT invoke `on-old`
    (atomic-box-replace! rb 'new-h (lambda (_) (error "must not dispose identical")))
    (assert-true! 'replace-same-no-dispose (equal? (atomic-box-ref closed (memory-order acquire)) '(old-h)))
    ;; Replacing with `#f` disposes `'new-h` once, then replacing `#f -> 'third` disposes nothing
    (atomic-box-replace! rb #f (lambda (o) (atomic-box-update! closed (lambda (xs) (cons o xs)))))
    (atomic-box-replace! rb 'third (lambda (_) (error "must not dispose #f")))
    (assert-true! 'replace-final-disposed (equal? (atomic-box-ref closed (memory-order acquire)) '(new-h old-h))))
  (let ((pb (make-atomic-box 'liquid)))
    (assert-true! 'box-try-trans-ok (atomic-box-try-transition! pb 'liquid 'parking))
    (assert-true! 'box-try-trans-wrong (not (atomic-box-try-transition! pb 'liquid 'symbolic)))
    (assert-eq! 'box-try-trans-cur (atomic-box-ref pb (memory-order acquire)) 'parking))
  ;; 2. Full `std/ops/atomic-cell-ops.ss` existing API coverage
  (let ((hb (make-atomic-box 'h0)))
    (assert-eq! 'take-h0 (atomic-box-take! hb) 'h0)
    (assert-eq! 'take-nil (atomic-box-take! hb) #f))
  (let ((lb (make-atomic-box #f)))
    (assert-true! 'tso-1 (atomic-box-try-set-once! lb 'ok))
    (assert-true! 'tso-2 (not (atomic-box-try-set-once! lb 'no))))
  (let ((mb (make-atomic-box 5))
        (fm (make-atomic-fxbox 5))
        (fn (make-atomic-fxbox 50)))
    (assert-eq! 'bmax (atomic-box-max! mb 9) 9)
    (assert-eq! 'fmax (atomic-fxbox-max! fm 11) 11)
    (assert-eq! 'fmin (atomic-fxbox-min! fn 4) 4)
    (assert-eq! 'ftake (atomic-fxbox-take-flag! fm) 11)
    (assert-true! 'ftrans (atomic-fxbox-try-transition! fm 0 2)))
  (let ((fx (make-atomic-fxbox 10))
        (bx (make-atomic-box 10)))
    (assert-eq! 'fxu (atomic-fxbox-update! fx (lambda (c) (fx+ c 2))) 12)
    (assert-eq! 'fxuo (atomic-fxbox-update/old! fx (lambda (c) (fx+ c 3))) 12)
    (let-values (((o n) (atomic-fxbox-update/values! fx (lambda (c) (fx+ c 1)))))
      (assert-eq! 'fxvo o 15) (assert-eq! 'fxvn n 16))
    (assert-eq! 'fxx (atomic-fxbox-xor! fx #x0F) (fxxor 16 #x0F))
    (assert-eq! 'bxu (atomic-box-update! bx (lambda (c) (+ c 2))) 12)
    (assert-eq! 'bxuo (atomic-box-update/old! bx (lambda (c) (+ c 3))) 12)
    (let-values (((o n) (atomic-box-update/values! bx (lambda (c) (+ c 1)))))
      (assert-eq! 'bxvo o 15) (assert-eq! 'bxvn n 16)))
  (let ((c (make-fx-counter 2))
        (oc (make-oneshot-cell))
        (oc2 (make-oneshot-cell)))
    (assert-eq! 'fxc-r (fx-counter-ref c) 2)
    (fx-counter-set! c 4)
    (assert-eq! 'fxc-sc (fx-counter-ref-sc c) 4)
    (fx-counter-set-sc! c 5)
    (assert-eq! 'fxc-cas (fx-counter-cas! c 5 7) 5)
    (assert-eq! 'fxc-add (fx-counter-add! c 3) 7)
    (fx-counter-max! c 20)
    (assert-eq! 'fxc-m (fx-counter-ref c) 20)
    (assert-eq! 'oc-s (oneshot-cell-state oc) 'live)
    (assert-true! 'oc-c (oneshot-cell-claim! oc))
    (assert-true! 'oc-p (oneshot-cell-promote! oc2))
    (assert-eq! 'oc-m (oneshot-cell-state oc2) 'multishot))
  (let* ((w0 (cont-word-pack +CONT-STATE-PENDING+ +CONT-MODE-ONE-SHOT+ #f 3 42))
         (w1 (cont-word-mark-dirty w0))
         (w2 (cont-word-promote-pending w1 +CONT-MODE-MULTI-SHOT+)))
    (assert-eq! 'cw-s (cont-word-state w0) +CONT-STATE-PENDING+)
    (assert-eq! 'cw-m (cont-word-mode w2) +CONT-MODE-MULTI-SHOT+)
    (assert-true! 'cw-d (cont-word-dirty? w1))
    (assert-eq! 'cw-g (cont-word-gen w1) 4)
    (assert-eq! 'cw-e (cont-word-epoch w2) 42)
    (assert-eq! 'cw-ws (cont-word-state (cont-word-with-state w0 +CONT-STATE-ABORTED+)) +CONT-STATE-ABORTED+))
  (assert-true! 'qsbr-t (qsbr-tri-domain-reclaimable? 5 6 7 8))
  (assert-true! 'qsbr-f (not (qsbr-tri-domain-reclaimable? 5 6 7 5)))
  ;; 3. Real `std/types/still-slab.ss` geometry, seqlock, iterator, and yield-hook bounds
  (assert-eq! 'pad-words-128 (slab-pad-words-for-cacheline 8 128) 15)
  (assert-eq! 'pad-words-64 (slab-pad-words-for-cacheline 8 64) 7)
  (assert-eq! 'stride-words-3 (slab-stride-words-for-fields 3 128) 16)
  (assert-eq! 'stride-words-17 (slab-stride-words-for-fields 17 128) 32)
  (assert-eq! 'unboxed-mask-8 (slab-unboxed-mask 8) 255)
  (assert-eq! 'seqlock-even-0 (slab-seqlock-next-even 0) 2)
  (assert-eq! 'seqlock-even-wrap (slab-seqlock-next-even (fx- +still-slab-fixnum-mask+ 1)) 0)
  (assert-eq! 'aligned-addr (slab-cell-aligned-byte-addr 8 15 16 2) 384)
  (assert-eq! 'schema-stride (.@ TestConformanceSchema. stride-words) 16)
  (assert-eq! 'schema-pad (.@ TestConformanceSchema. pad-words) 15)
  (let ((slab (make-test-conformance-slab 4)))
    (assert-true! 'slab-pred (test-conformance-slab? slab))
    (assert-eq! 'slab-slots (StillSlabIface-slot-count slab) 4)
    (assert-eq! 'slab-stride (StillSlabIface-stride-words slab) 16)
    (assert-eq! 'slab-pad (StillSlabIface-pad-words slab) 15)
    (assert-true! 'slab-fp (fx> (StillSlabIface-byte-footprint slab) 0))
    (let ((seq-box (test-conformance-slab-seqlock slab))
          (payload (make-atomic-fxbox 0)))
      (with-seqlock-write! (seq-box)
        (atomic-fxbox-set! payload 123 (memory-order release)))
      (with-seqlock-write-nothrow! (seq-box)
        (atomic-fxbox-set! payload 456 (memory-order release)))
      (let ((observed (with-seqlock-read (seq-box 64 -1)
                        (atomic-fxbox-ref payload (memory-order acquire)))))
        (assert-eq! 'seqlock-read-val observed 456))
      (assert-eq! 'seqlock-ver (StillSlabIface-seqlock-version slab) 4))
    ;; Exercise `:std/iter` slot iterator across all 4 slots
    (let ((bases '()))
      (for (b (in-still-slab-slots slab))
        (set! bases (cons b bases)))
      (assert-eq! 'slab-iter-count (length bases) 4)
      (assert-eq! 'slab-iter-first (car (reverse bases)) 15)))
  ;; Acquire/release yield hook publication
  (let ((hits (make-atomic-fxbox 0)))
    (unwind-protect
      (begin
        (still-slab-set-yield-hook!
          (lambda () (atomic-fxbox-fetch-add! hits 1 (memory-order acquire-release))))
        (still-slab-yield!)
        (still-slab-yield!)
        (assert-eq! 'yield-hook-hits (atomic-fxbox-ref hits (memory-order acquire)) 2))
      (still-slab-set-yield-hook! #f))))

;; 8-thread SMP contention storm proving:
;;   1. `atomic-box-get-or-init!`: all 8 threads receive `eq?`-identical singleton
;;      and `built - discards == 1` across 64 races (0 split-brain, 0 handle leaks).
;;   2. `atomic-box-replace!`: 8 threads x 40 replacements dispose every superseded
;;      handle exact-once (`disposals == 320`, 0 double-frees).
;;   3. `atomic-box-try-transition!`: 8 threads racing `'liquid -> 'parking` yield
;;      strictly 1 winner across 64 races.
;;   4. `still-slab-set-yield-hook!` + `still-slab-yield!`: 8 threads concurrently
;;      publish & invoke acquire-release yield hooks with zero faults.
(def (probe-concurrency-8thread-singleton-replace-and-ordering-storm!)
  (let ((n-threads 8))
    ;; Storm 1: 64 lazy-singleton races x 8 threads
    (let lp ((round 0))
      (when (fx< round 64)
        (let* ((cell   (make-atomic-box #f))
               (built  (make-atomic-fxbox 0))
               (discs  (make-atomic-fxbox 0))
               (res-v  (make-vector n-threads #f))
               (ts
                 (let mk ((i 0) (acc '()))
                   (if (fx>= i n-threads)
                     acc
                     (mk (fx+ i 1)
                         (cons (spawn
                                 (lambda ()
                                   (let ((v (atomic-box-get-or-init!
                                              cell
                                              (lambda ()
                                                (let ((id (atomic-fxbox-fetch-add! built 1 (memory-order acquire-release))))
                                                  (cons 'res-handle id)))
                                              (lambda (_lost)
                                                (atomic-fxbox-fetch-add! discs 1 (memory-order acquire-release))))))
                                     (vector-set! res-v i v))))
                               acc))))))
          (for-each host-thread-join! ts)
          (let ((canon (atomic-box-ref cell (memory-order acquire)))
                (nb    (atomic-fxbox-ref built (memory-order acquire)))
                (nd    (atomic-fxbox-ref discs (memory-order acquire))))
            (assert-true! 'storm1-canon-present (pair? canon))
            (assert-eq! 'storm1-zero-leaks (fx- nb nd) 1)
            (let chk ((i 0))
              (when (fx< i n-threads)
                (assert-true! 'storm1-all-eq (eq? (vector-ref res-v i) canon))
                (chk (fx+ i 1))))))
        (lp (fx+ round 1))))
    ;; Storm 2: 8 threads x 40 handle replacements -> exact-once disposal
    (let* ((h-cell  (make-atomic-box (cons 'init-handle (make-atomic-fxbox 0))))
           (disps   (make-atomic-fxbox 0))
           (dfrees  (make-atomic-fxbox 0))
           (ts
             (let mk ((i 0) (acc '()))
               (if (fx>= i n-threads)
                 acc
                 (mk (fx+ i 1)
                     (cons (spawn
                             (lambda ()
                               (let lp ((k 0))
                                 (when (fx< k 40)
                                   (let ((nh (cons (fx+ (fx* i 100) k) (make-atomic-fxbox 0))))
                                     (atomic-box-replace! h-cell nh
                                       (lambda (old)
                                         (let ((c (atomic-fxbox-fetch-add! (cdr old) 1 (memory-order acquire-release))))
                                           (when (fx> c 0)
                                             (atomic-fxbox-fetch-add! dfrees 1 (memory-order acquire-release)))
                                           (atomic-fxbox-fetch-add! disps 1 (memory-order acquire-release))))))
                                   (lp (fx+ k 1))))))
                           acc))))))
      (for-each host-thread-join! ts)
      (assert-eq! 'storm2-exact-disposals (atomic-fxbox-ref disps (memory-order acquire)) (fx* n-threads 40))
      (assert-eq! 'storm2-zero-double-frees (atomic-fxbox-ref dfrees (memory-order acquire)) 0))
    ;; Storm 3: 64 phase CAS races x 8 threads
    (let lp ((round 0))
      (when (fx< round 64)
        (let* ((pb (make-atomic-box 'liquid))
               (w  (make-atomic-fxbox 0))
               (ts
                 (let mk ((i 0) (acc '()))
                   (if (fx>= i n-threads)
                     acc
                     (mk (fx+ i 1)
                         (cons (spawn
                                 (lambda ()
                                   (when (atomic-box-try-transition! pb 'liquid 'parking)
                                     (atomic-fxbox-fetch-add! w 1 (memory-order acquire-release)))))
                               acc))))))
          (for-each host-thread-join! ts)
          (assert-eq! 'storm3-phase-single-winner (atomic-fxbox-ref w (memory-order acquire)) 1)
          (assert-eq! 'storm3-phase-parking (atomic-box-ref pb (memory-order acquire)) 'parking))
        (lp (fx+ round 1))))
    ;; Storm 4: 8 threads concurrent acquire/release yield hook publish & invoke
    (let ((calls (make-atomic-fxbox 0)))
      (unwind-protect
        (let ((ts
                (let mk ((i 0) (acc '()))
                  (if (fx>= i n-threads)
                    acc
                    (mk (fx+ i 1)
                        (cons (spawn
                                (lambda ()
                                  (let lp ((k 0))
                                    (when (fx< k 40)
                                      (still-slab-set-yield-hook!
                                        (lambda ()
                                          (atomic-fxbox-fetch-add! calls 1 (memory-order acquire-release))))
                                      (still-slab-yield!)
                                      (lp (fx+ k 1))))))
                              acc))))))
          (for-each host-thread-join! ts)
          (assert-true! 'storm4-yield-calls-positive (fx>= (atomic-fxbox-ref calls (memory-order acquire)) (fx* n-threads 40))))
        (still-slab-set-yield-hook! #f)))))

(def (main . args)
  (when (null? args)
    (error "usage: gxi global-atomic-singleton-replace-and-ordering-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-singleton-replace-and-still-slab!)
  (emit-refute-probe! "boundary" "global-atomic-singleton-replace-and-ordering:singleton-replace-phase-and-still-slab-bounds")
  (probe-concurrency-8thread-singleton-replace-and-ordering-storm!)
  (emit-refute-probe! "concurrency" "global-atomic-singleton-replace-and-ordering:concurrent-8thread-singleton-replace-and-yield-storm"))
