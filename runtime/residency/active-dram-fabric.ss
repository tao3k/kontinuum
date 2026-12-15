;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Active Epistemic DRAM Fabric (`runtime/residency/active-dram-fabric.ss`,
;;; `REQ-DELC-38`).
;;;
;;; Shatters the passive "DRAM = dumb swap bucket" shackle (ShadowKV x MagicPIG x
;;; NEO x Ada-KV x InstInfer) natively on `:clan/poo`, `:std/sync/mutex-guard`,
;;; and SRFI-230 `:std/sync/atomic` (ZERO new C/FFI, ZERO raw mutexes,
;;; `RUNTIME_IMPORTS_SERVER=0`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/vector/u8vector
        (only-in :clan/poo/object .o .mix .call .has? object?)
        :tao3k/kontinuum/runtime/residency/hadamard-subbit-codec
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/runtime/residency/dram-double-buffer-streamer
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export +dram-landmark-bytes-per-slab+
        +dram-default-gpu-crossover-batch+
        AdaKvHeadBudgetPolicy.
        DramDoubleBufferStreamerProto.
        ActiveDramFabricProto.
        allocate-ada-kv-head-budgets
        flash-lse-merge
        make-dram-double-buffer-streamer
        make-active-dram-fabric)

(def +dram-landmark-bytes-per-slab+     128)
(def +dram-default-gpu-crossover-batch+ 8)

(def (%f32-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (if (fx>= i n)
        #t
        (let ((x (f32vector-ref v i)))
          (if (or (nan? x) (infinite? x))
            #f
            (lp (fx+ i 1))))))))

(def (%f32-dot (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n)
        acc
        (lp (fx+ i 1) (fl+ acc (fl* (f32vector-ref a i) (f32vector-ref b i))))))))

(def (%f32-minmax-bounds (v : :f32vector))
  (let ((n (f32vector-length v)))
    (if (fx<= n 0)
      (values 0.0 0.0)
      (let lp ((i 1) (lo (f32vector-ref v 0)) (hi (f32vector-ref v 0)))
        (if (fx>= i n)
          (values lo hi)
          (let ((x (f32vector-ref v i)))
            (lp (fx+ i 1) (flmin lo x) (flmax hi x))))))))

(defstruct dram-active-slab
  ((slab-id          : :t)
   (token-pos        : :fixnum)
   (is-sink?         : :boolean)
   (slab-gen         : :fixnum)
   (codec-epoch      : :fixnum)
   (codec-mode       : :symbol)     ;; 'raw | 'qjl-3bit | 'hadamard-ternary
   (dim              : :fixnum)
   (seed             : :fixnum)
   (orig-bytes       : :integer)
   (resident-bytes   : :integer)
   (key-raw          : :t)          ;; f32vector when 'raw, #f when compacted
   (key-packed       : :t)          ;; u8vector when compacted, #f when 'raw
   (val-vec          : :f32vector)
   (landmark-min     : :flonum)
   (landmark-max     : :flonum)
   (landmark-sketch  : :u8vector)   ;; tiny QJL sketch for SRAM/HBM-adjacent pre-filter
   (cow-refs         : :fixnum)
   (active-readers   : :fixnum)
   (pending-reclaim? : :boolean))
  final: #t)

(def ActiveDramFabricProto.
  (.o (:: @ [])
      engine-id: 'active-dram-fabric
      sink-count: 4
      gpu-crossover-batch: +dram-default-gpu-crossover-batch+
      landmark-bytes-per-slab: +dram-landmark-bytes-per-slab+))

(def (make-active-dram-fabric
       floor-budget-bytes: (floor-bytes (* 256 1048576))
       double-buffer-bank-bytes: (db-bank-bytes (* 8 1048576))
       sink-count: (default-sinks 4)
       gpu-crossover-batch: (crossover-batch +dram-default-gpu-crossover-batch+)
       arbitrator: (arb #f))
  (let* ((eff-floor   (max (* 64 1024) floor-bytes))
         (eff-db-bank (max 4096 (min db-bank-bytes (quotient eff-floor 4))))
         (streamer    (make-dram-double-buffer-streamer eff-db-bank))
         (mu          (make-completion-fifo-gate 'active-dram-fabric))
         (closed-b    (make-atomic-fxbox 0))
         (arb-box     (make-atomic-box arb))
         (slabs-ht    (make-hash-table))
         (sinks-eff   (fxmax 1 default-sinks))
         (xover-eff   (fxmax 1 crossover-batch))
         (gen-seq-b   (make-atomic-fxbox 0))
         (slab-bytes-b (make-atomic-box 0))
         (idx-bytes-b  (make-atomic-box 0))
         (direct-hits-b   (make-atomic-fxbox 0))
         (sparse-hits-b   (make-atomic-fxbox 0))
         (saved-copies-b  (make-atomic-fxbox 0))
         (stale-rejects-b (make-atomic-fxbox 0))
         (cow-forks-b     (make-atomic-fxbox 0))
         (compactions-b   (make-atomic-fxbox 0))
         (deferred-recl-b (make-atomic-fxbox 0)))

    (def (%closed?) (not (fx= (atomic-fxbox-ref closed-b (memory-order acquire)) 0)))

    (def (%total-used-locked)
      (+ (atomic-box-ref slab-bytes-b)
         (atomic-box-ref idx-bytes-b)
         (* 2 eff-db-bank)))

    (def (%reclaim-slab-locked! slab)
      (when (and (fx= (dram-active-slab-cow-refs slab) 0)
                 (fx= (dram-active-slab-active-readers slab) 0))
        (let ((sid (dram-active-slab-slab-id slab)))
          (when (eq? (hash-get slabs-ht sid) slab)
            (hash-remove! slabs-ht sid)
            (atomic-box-update! slab-bytes-b (lambda (cur) (max 0 (- cur (dram-active-slab-resident-bytes slab)))))
            (atomic-box-update! idx-bytes-b (lambda (cur) (max 0 (- cur +dram-landmark-bytes-per-slab+))))))))

    (def (%score-slab-payload (q : :f32vector) mode seed dim key-raw key-packed)
      (cond
        ((and (eq? mode 'raw) (f32vector? key-raw))
         (values (%f32-dot q key-raw) #t))
        ((and (eq? mode 'qjl-3bit) (u8vector? key-packed)
              (verify-hadamard-subbit-slab key-packed expected-seed: seed expected-dim: dim))
         (let-values (((sc st) (turboquant-qjl-inner-product q key-packed seed)))
           (if (eq? st 'ok) (values sc #t) (values 0.0 #f))))
        ((and (eq? mode 'hadamard-ternary) (u8vector? key-packed)
              (verify-hadamard-subbit-slab key-packed expected-seed: seed expected-dim: dim))
         (let-values (((unpacked st) (unpack-hadamard-ternary-slab key-packed seed)))
           (if (and (eq? st 'ok) (f32vector? unpacked))
             (values (%f32-dot q unpacked) #t)
             (values 0.0 #f))))
        (else (values 0.0 #f))))

    (def (%compact-one-locked! slab (pressure-level : :fixnum))
      (cond
        ((or (dram-active-slab-is-sink? slab)
             (fx< (dram-active-slab-token-pos slab) sinks-eff))
         (values 'sink-protected 0))
        ((not (eq? (dram-active-slab-codec-mode slab) 'raw))
         (values 'already-compacted 0))
        ((not (f32vector? (dram-active-slab-key-raw slab)))
         (values 'no-raw-key 0))
        (else
         (let* ((kvec (dram-active-slab-key-raw slab))
                (seed (dram-active-slab-seed slab))
                (orig (dram-active-slab-resident-bytes slab))
                (use-tern? (fx>= pressure-level 2)))
           (let-values (((packed st)
                         (if use-tern?
                           (pack-hadamard-ternary-slab kvec seed)
                           (pack-turboquant-qjl-slab kvec seed))))
             (if (not (and (eq? st 'ok) (u8vector? packed)))
               (values 'codec-failed 0)
               (let* ((val-bytes (* (f32vector-length (dram-active-slab-val-vec slab)) 2))
                      (new-bytes (+ (u8vector-length packed) val-bytes)))
                 (if (>= new-bytes orig)
                   (values 'no-savings 0)
                   (let ((freed (- orig new-bytes)))
                     (set! (dram-active-slab-key-raw slab) #f)
                     (set! (dram-active-slab-key-packed slab) packed)
                     (set! (dram-active-slab-codec-mode slab)
                           (if use-tern? 'hadamard-ternary 'qjl-3bit))
                     (set! (dram-active-slab-codec-epoch slab)
                           (fx+ (dram-active-slab-codec-epoch slab) 1))
                     (set! (dram-active-slab-resident-bytes slab) new-bytes)
                     (atomic-box-update! slab-bytes-b (lambda (cur) (max 0 (- cur freed))))
                     (atomic-fxbox-fetch-add! compactions-b 1 (memory-order relaxed))
                     (values 'compacted freed))))))))))

    (.mix (.o
            .streamer: (lambda () streamer)
            .floor-budget-bytes: (lambda () eff-floor)
            .set-arbitrator!:
              (lambda (new-arb)
                (atomic-box-set! arb-box new-arb (memory-order release))
                (void))

            .register-slab!:
              (lambda (slab-id (token-pos : :fixnum) (key-vec : :f32vector) (val-vec : :f32vector)
                               orig-bytes: (orig-bytes #f)
                               seed: (seed 1337)
                               explicit-sink?: (explicit-sink? #f))
                (cond
                  ((%closed?) (values #f 'closed 0))
                  ((or (fx< token-pos 0)
                       (not (f32vector? key-vec))
                       (not (f32vector? val-vec))
                       (fx<= (f32vector-length key-vec) 0)
                       (fx<= (f32vector-length val-vec) 0)
                       (not (%f32-finite? key-vec))
                       (not (%f32-finite? val-vec)))
                   (values #f 'invalid-slab 0))
                  (else
                   (let* ((dim (f32vector-length key-vec))
                          (eff-orig (if (and (integer? orig-bytes) (> orig-bytes 0))
                                      orig-bytes
                                      (+ (* dim 2) (* (f32vector-length val-vec) 2))))
                          (is-sink? (or explicit-sink? (fx< token-pos sinks-eff))))
                     (let-values (((lo hi) (%f32-minmax-bounds key-vec))
                                  ((sketch sk-st) (pack-turboquant-qjl-slab key-vec seed)))
                       (if (not (and (eq? sk-st 'ok) (u8vector? sketch)))
                         (values #f 'sketch-failed 0)
                         (with-completion-fifo-gate mu
                           (if (%closed?)
                             (values #f 'closed 0)
                             (let* ((old (hash-get slabs-ht slab-id))
                                    (old-b (if old (dram-active-slab-resident-bytes old) 0))
                                    (old-i (if old +dram-landmark-bytes-per-slab+ 0))
                                    (projected (+ (- (%total-used-locked) old-b old-i)
                                                  eff-orig +dram-landmark-bytes-per-slab+)))
                               (cond
                                 ((and old (fx> (dram-active-slab-active-readers old) 0))
                                  (values #f 'readers-active 0))
                                 ((> projected eff-floor)
                                  (values #f 'floor-budget-exceeded 0))
                                 (else
                                  (let* ((ngen (fx+ (atomic-fxbox-fetch-add! gen-seq-b 1 (memory-order acquire-release)) 1))
                                         (s (make-dram-active-slab
                                              slab-id token-pos is-sink? ngen 0 'raw dim seed
                                              eff-orig eff-orig key-vec #f val-vec lo hi sketch
                                              1 0 #f)))
                                    (hash-put! slabs-ht slab-id s)
                                    (atomic-box-update! slab-bytes-b (lambda (cur) (+ (- cur old-b) eff-orig)))
                                    (atomic-box-update! idx-bytes-b (lambda (cur) (+ (- cur old-i) +dram-landmark-bytes-per-slab+)))
                                    (values #t 'registered ngen)))))))))))))

            .fork-cow!:
              (lambda (slab-id)
                (if (%closed?)
                  (values #f 'closed)
                  (with-completion-fifo-gate mu
                    (let ((s (hash-get slabs-ht slab-id)))
                      (if (or (not s) (dram-active-slab-pending-reclaim? s) (fx<= (dram-active-slab-cow-refs s) 0))
                        (values #f 'not-found)
                        (begin
                          (set! (dram-active-slab-cow-refs s) (fx+ (dram-active-slab-cow-refs s) 1))
                          (atomic-fxbox-fetch-add! cow-forks-b 1 (memory-order relaxed))
                          (values #t (dram-active-slab-cow-refs s))))))))

            .release-cow!:
              (lambda (slab-id)
                (with-completion-fifo-gate mu
                  (let ((s (hash-get slabs-ht slab-id)))
                    (if (or (not s) (fx<= (dram-active-slab-cow-refs s) 0))
                      'not-found
                      (let ((nxt (fx- (dram-active-slab-cow-refs s) 1)))
                        (set! (dram-active-slab-cow-refs s) nxt)
                        (cond
                          ((fx> nxt 0) 'decremented)
                          ((fx> (dram-active-slab-active-readers s) 0)
                           (set! (dram-active-slab-pending-reclaim? s) #t)
                           (atomic-fxbox-fetch-add! deferred-recl-b 1 (memory-order relaxed))
                           'deferred-until-readers-drain)
                          (else
                           (%reclaim-slab-locked! s)
                           'reclaimed)))))))

            .compact-cold-slab!:
              (lambda (slab-id (pressure-level : :fixnum))
                (if (%closed?)
                  (values 'closed 0)
                  (with-completion-fifo-gate mu
                    (let ((s (hash-get slabs-ht slab-id)))
                      (if (or (not s) (dram-active-slab-pending-reclaim? s))
                        (values 'not-found 0)
                        (%compact-one-locked! s pressure-level))))))

            .compact-under-pressure!:
              (lambda ((target-free-bytes : :integer) (pressure-level : :fixnum))
                (if (or (%closed?) (<= target-free-bytes 0))
                  (values 'noop 0)
                  (let ((freed-total
                         (with-completion-fifo-gate mu
                           (let ((cands '()))
                             (hash-for-each
                               (lambda (_id s)
                                 (when (and (not (dram-active-slab-is-sink? s))
                                            (not (dram-active-slab-pending-reclaim? s))
                                            (eq? (dram-active-slab-codec-mode s) 'raw))
                                   (set! cands (cons s cands))))
                               slabs-ht)
                             (let lp ((xs (list-sort (lambda (a b)
                                                       (fx< (dram-active-slab-token-pos a)
                                                            (dram-active-slab-token-pos b)))
                                                     cands))
                                      (acc 0))
                               (if (or (null? xs) (>= acc target-free-bytes))
                                 acc
                                 (let-values (((_st f) (%compact-one-locked! (car xs) pressure-level)))
                                   (lp (cdr xs) (+ acc f)))))))))
                    (let ((a (atomic-box-ref arb-box (memory-order acquire))))
                      (when (and (object? a) (.has? a .arbitrage-kv-to-experts!) (> freed-total 0))
                        (.call a .arbitrage-kv-to-experts!
                               freed-total (if (fx>= pressure-level 2) 8000 4000)
                               hysteresis-us-per-mib: 500)))
                    (values (if (> freed-total 0) 'compacted 'noop) freed-total))))

            .slab-gen-info:
              (lambda (slab-id)
                (with-completion-fifo-gate mu
                  (let ((s (hash-get slabs-ht slab-id)))
                    (if (and s (not (dram-active-slab-pending-reclaim? s)))
                      (cons (dram-active-slab-slab-gen s)
                            (dram-active-slab-codec-epoch s))
                      #f))))

            .route-and-attend!:
              (lambda ((query-vec : :f32vector)
                       head-weights
                       (total-sparse-budget : :fixnum)
                       (batch-tokens : :fixnum)
                       (hbm-free-slabs : :fixnum)
                       (hbm-out-vec : :f32vector)
                       (hbm-lse : :flonum)
                       expected-gens: (expected-gens #f))
                (cond
                  ((%closed?) (hash ("status" 'closed)))
                  ((or (not (f32vector? query-vec))
                       (fx<= (f32vector-length query-vec) 0)
                       (not (%f32-finite? query-vec)))
                   (hash ("status" 'invalid-query)))
                  (else
                   (let-values (((st total-n head-b pinned-snaps)
                                 (with-completion-fifo-gate mu
                                   (let ((all-slabs '())
                                         (stale? #f))
                                     (hash-for-each
                                       (lambda (_id s)
                                         (when (and (not (dram-active-slab-pending-reclaim? s))
                                                    (fx> (dram-active-slab-cow-refs s) 0))
                                           (set! all-slabs (cons s all-slabs))))
                                       slabs-ht)
                                     (when (list? expected-gens)
                                       (for-each
                                         (lambda (eg)
                                           (when (and (pair? eg) (pair? (cdr eg)))
                                             (let* ((sid (car eg))
                                                    (eg-gen (cadr eg))
                                                    (eg-ep  (cddr eg))
                                                    (cur (hash-get slabs-ht sid)))
                                               (when (or (not cur)
                                                         (dram-active-slab-pending-reclaim? cur)
                                                         (not (fx= (dram-active-slab-slab-gen cur) eg-gen))
                                                         (not (fx= (dram-active-slab-codec-epoch cur) eg-ep)))
                                                 (set! stale? #t)))))
                                         expected-gens))
                                     (cond
                                       (stale?
                                        (atomic-fxbox-fetch-add! stale-rejects-b 1 (memory-order relaxed))
                                        (values 'stale-landmark (length all-slabs) '#() '()))
                                       ((null? all-slabs)
                                        (values 'empty 0 '#() '()))
                                       (else
                                        (let* ((n-pages (length all-slabs))
                                               (n-heads (cond
                                                          ((vector? head-weights) (vector-length head-weights))
                                                          ((list? head-weights) (length head-weights))
                                                          (else 1)))
                                               (hb (allocate-ada-kv-head-budgets
                                                     (fxmax 1 n-heads) total-sparse-budget sinks-eff n-pages head-weights))
                                               (max-head-k (let lp ((i 0) (mx 0))
                                                             (if (fx>= i (vector-length hb))
                                                               mx
                                                               (lp (fx+ i 1) (fxmax mx (vector-ref hb i))))))
                                               (scored
                                                (map (lambda (s)
                                                       (let-values (((sk-sc _ok)
                                                                     (turboquant-qjl-inner-product
                                                                       query-vec
                                                                       (dram-active-slab-landmark-sketch s)
                                                                       (dram-active-slab-seed s))))
                                                         (cons s (if (or (nan? sk-sc) (infinite? sk-sc)) 0.0 sk-sc))))
                                                     all-slabs))
                                               (sinks (filter (lambda (p) (dram-active-slab-is-sink? (car p))) scored))
                                               (non-sinks (list-sort (lambda (a b) (fl> (cdr a) (cdr b)))
                                                                     (filter (lambda (p) (not (dram-active-slab-is-sink? (car p)))) scored)))
                                               (take-non (fxmax 0 (fx- max-head-k (length sinks))))
                                               (chosen-non
                                                (let tk ((xs non-sinks) (k take-non) (acc '()))
                                                  (if (or (null? xs) (fx<= k 0))
                                                    (reverse acc)
                                                    (tk (cdr xs) (fx- k 1) (cons (car xs) acc)))))
                                               (chosen (append sinks chosen-non))
                                               (snaps
                                                (map (lambda (p)
                                                       (let ((s (car p)))
                                                         (set! (dram-active-slab-active-readers s)
                                                               (fx+ (dram-active-slab-active-readers s) 1))
                                                         (vector s
                                                                 (dram-active-slab-slab-id s)
                                                                 (dram-active-slab-slab-gen s)
                                                                 (dram-active-slab-codec-epoch s)
                                                                 (dram-active-slab-codec-mode s)
                                                                 (dram-active-slab-seed s)
                                                                 (dram-active-slab-dim s)
                                                                 (dram-active-slab-key-raw s)
                                                                 (dram-active-slab-key-packed s)
                                                                 (dram-active-slab-val-vec s))))
                                                     chosen)))
                                          (values 'ok n-pages hb snaps))))))))
                     (if (not (eq? st 'ok))
                       (hash ("status" st) ("total_slabs" total-n))
                       (unwind-protect
                         (let* ((sel-n (length pinned-snaps))
                                (sel-ids (map (lambda (v) (vector-ref v 1)) pinned-snaps))
                                (use-dram-direct? (or (fx< batch-tokens xover-eff)
                                                      (fx< hbm-free-slabs sel-n))))
                           (if (not use-dram-direct?)
                             (begin
                               (atomic-fxbox-fetch-add! sparse-hits-b 1 (memory-order relaxed))
                               (atomic-fxbox-fetch-add! saved-copies-b (fxmax 0 (fx- total-n sel-n)) (memory-order relaxed))
                               (hash ("status" 'ok)
                                     ("route" 'sparse-page-in)
                                     ("total_slabs" total-n)
                                     ("selected_slabs" sel-ids)
                                     ("selected_count" sel-n)
                                     ("hbm_copy_slabs" sel-n)
                                     ("saved_copy_slabs" (fxmax 0 (fx- total-n sel-n)))
                                     ("head_budgets" head-b)))
                             (let* ((vdim (f32vector-length (vector-ref (car pinned-snaps) 9)))
                                    (scores (make-f32vector sel-n 0.0))
                                    (max-sc -inf.0)
                                    (all-ok? #t))
                               (let lp ((xs pinned-snaps) (i 0))
                                 (when (and (pair? xs) all-ok?)
                                   (let ((v (car xs)))
                                     (let-values (((sc ok?)
                                                   (%score-slab-payload query-vec
                                                     (vector-ref v 4) (vector-ref v 5) (vector-ref v 6)
                                                     (vector-ref v 7) (vector-ref v 8))))
                                       (if (not ok?)
                                         (set! all-ok? #f)
                                         (begin
                                           (f32vector-set! scores i sc)
                                           (when (fl> sc max-sc) (set! max-sc sc))
                                           (lp (cdr xs) (fx+ i 1))))))))
                               (if (not all-ok?)
                                 (hash ("status" 'codec-error))
                                 (let ((acc-out (make-f32vector vdim 0.0))
                                       (sum-w 0.0))
                                   (let lp ((xs pinned-snaps) (i 0))
                                     (when (pair? xs)
                                       (let* ((w (flexp (fl- (f32vector-ref scores i) max-sc)))
                                              (vv (:- (vector-ref (car xs) 9) :f32vector)))
                                         (set! sum-w (fl+ sum-w w))
                                         (let jlp ((j 0))
                                           (when (fx< j vdim)
                                             (f32vector-set! acc-out j
                                               (fl+ (f32vector-ref acc-out j)
                                                    (fl* w (f32vector-ref vv j))))
                                             (jlp (fx+ j 1)))))
                                       (lp (cdr xs) (fx+ i 1))))
                                   (let ((inv (if (fl> sum-w 0.0) (fl/ 1.0 sum-w) 0.0)))
                                     (let jlp ((j 0))
                                       (when (fx< j vdim)
                                         (f32vector-set! acc-out j (fl* (f32vector-ref acc-out j) inv))
                                         (jlp (fx+ j 1)))))
                                   (let ((dram-lse (fl+ max-sc (fllog (flmax 1e-30 sum-w)))))
                                     (let-values (((merged-o merged-lse)
                                                   (flash-lse-merge hbm-out-vec hbm-lse acc-out dram-lse)))
                                       (atomic-fxbox-fetch-add! direct-hits-b 1 (memory-order relaxed))
                                       (atomic-fxbox-fetch-add! saved-copies-b total-n (memory-order relaxed))
                                       (hash ("status" 'ok)
                                             ("route" 'dram-direct-lse)
                                             ("total_slabs" total-n)
                                             ("selected_slabs" sel-ids)
                                             ("selected_count" sel-n)
                                             ("hbm_copy_slabs" 0)
                                             ("saved_copy_slabs" total-n)
                                             ("head_budgets" head-b)
                                             ("dram_lse" dram-lse)
                                             ("merged_lse" merged-lse)
                                             ("merged_out" merged-o)))))))))
                         (with-completion-fifo-gate mu
                           (for-each
                             (lambda (v)
                               (let ((s (vector-ref v 0)))
                                 (set! (dram-active-slab-active-readers s)
                                       (fxmax 0 (fx- (dram-active-slab-active-readers s) 1)))
                                 (when (dram-active-slab-pending-reclaim? s)
                                   (%reclaim-slab-locked! s))))
                             pinned-snaps))))))))

            .close!:
              (lambda ()
                (atomic-fxbox-set! closed-b 1 (memory-order release))
                (atomic-box-set! arb-box #f (memory-order release))
                (.call streamer .close!)
                (with-completion-fifo-gate mu
                  (hash-clear! slabs-ht)
                  (atomic-box-set! slab-bytes-b 0)
                  (atomic-box-set! idx-bytes-b 0))
                'closed)

            .snapshot:
              (lambda ()
                (let ((st-snap (.call streamer .snapshot)))
                  (with-completion-fifo-gate mu
                    (hash ("closed" (%closed?))
                          ("floor_budget_bytes" eff-floor)
                          ("slab_bytes" (atomic-box-ref slab-bytes-b))
                          ("index_bytes" (atomic-box-ref idx-bytes-b))
                          ("double_buffer_bytes" (* 2 eff-db-bank))
                          ("total_used_bytes" (%total-used-locked))
                          ("within_floor" (<= (%total-used-locked) eff-floor))
                          ("slab_count" (hash-length slabs-ht))
                          ("dram_direct_hits" (atomic-fxbox-ref direct-hits-b (memory-order acquire)))
                          ("sparse_page_in_hits" (atomic-fxbox-ref sparse-hits-b (memory-order acquire)))
                          ("saved_hbm_copy_slabs" (atomic-fxbox-ref saved-copies-b (memory-order acquire)))
                          ("stale_landmark_rejects" (atomic-fxbox-ref stale-rejects-b (memory-order acquire)))
                          ("cow_forks" (atomic-fxbox-ref cow-forks-b (memory-order acquire)))
                          ("in_place_compactions" (atomic-fxbox-ref compactions-b (memory-order acquire)))
                          ("deferred_cow_reclaims" (atomic-fxbox-ref deferred-recl-b (memory-order acquire)))
                          ("streamer" st-snap))))))
          ActiveDramFabricProto.)))
